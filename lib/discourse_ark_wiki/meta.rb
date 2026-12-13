# frozen_string_literal: true

require "time"

module DiscourseArkWiki
  module Meta
    module_function

    IVAR = :@ark_wiki_meta_payload

    def encyclopedia_topic?(topic)
      return false if topic.blank? || !topic.regular?

      topic.category&.slug == DiscourseArkWiki.category_slug
    end

    def for_topic(topic)
      return unless encyclopedia_topic?(topic)

      cached(topic) { for_post(topic.first_post) }
    end

    def for_post(post)
      return unless post&.post_number == 1 && encyclopedia_topic?(post.topic)

      cached(post) { payload_from(post, public_revisions([post.id])) }
    end

    # TopicList already preloads category and first_post. Search uses a
    # different serializer and does not need to load article revisions.
    def preload_topics(topics)
      articles = topics.select { |topic| encyclopedia_topic?(topic) && topic.first_post }
      return if articles.empty?

      Topic.preload_custom_fields(
        articles,
        [
          DiscourseArkWiki::SOURCE_FIELD,
          DiscourseArkWiki::REVISION_FIELD,
          DiscourseArkWiki::ReviewEdits::FIELD,
        ],
      )
      usernames = DiscourseArkWiki::ReviewEdits.usernames_for_topics(articles)
      grouped = public_revisions(articles.map { |topic| topic.first_post.id }).group_by(&:post_id)
      articles.each do |topic|
        post = topic.first_post
        topic.instance_variable_set(
          IVAR,
          payload_from(post, grouped.fetch(post.id, []), topic, usernames),
        )
      end
    end

    def public_revisions(post_ids)
      PostRevision
        .where(post_id: post_ids, hidden: false, unlisted: false)
        .includes(:user)
        .order(created_at: :desc, number: :desc, id: :desc)
    end

    def payload_from(post, revisions, topic = nil, usernames = nil)
      revision =
        revisions.find do |row|
          (Contributors.anonymous_editor?(row.user) || !Contributors.skip_user?(row.user)) &&
            Contributors.body_changed?(row)
        end
      if revision
        return {
          updated_at: iso8601(revision.created_at),
          last_editor_username: public_username(revision.user),
          last_editor_anonymous: Contributors.anonymous_editor?(revision.user),
        }
      end

      # A later formal revision always wins. Only when there is no public
      # revision at all does the approval-time reviewer become the last editor.
      review_editor =
        DiscourseArkWiki::ReviewEdits.latest_username(
          topic || post.topic,
          usernames: usernames,
        )
      if review_editor.present?
        return { updated_at: iso8601(post.created_at), last_editor_username: review_editor }
      end

      fallback(post, topic)
    end

    # Machine maintenance (cleanup_wiki_footers.rb under `system`) must not
    # pretend an imported page was edited today, so keep the source timestamp.
    def fallback(post, topic = nil)
      { updated_at: iso8601(source_updated_at(topic || post.topic) || post.created_at),
        last_editor_username: nil }
    end

    def source_updated_at(topic)
      value = Contributors.source_metadata(topic)&.dig("updated_utc")
      return if value.blank?

      Time.iso8601(value.to_s).utc
    rescue ArgumentError, TypeError
      nil
    end

    def public_username(user)
      return user.username if Contributors.anonymous_editor?(user)
      return if Contributors.skip_user?(user)

      user.username.presence
    end

    def iso8601(time)
      time&.utc&.iso8601(3)
    end

    def cached(record)
      return record.instance_variable_get(IVAR) if record.instance_variable_defined?(IVAR)

      record.instance_variable_set(IVAR, yield)
    end
  end
end
