# frozen_string_literal: true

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

      grouped = public_revisions(articles.map { |topic| topic.first_post.id }).group_by(&:post_id)
      articles.each do |topic|
        post = topic.first_post
        topic.instance_variable_set(IVAR, payload_from(post, grouped.fetch(post.id, [])))
      end
    end

    def public_revisions(post_ids)
      PostRevision
        .where(post_id: post_ids, hidden: false, unlisted: false)
        .includes(:user)
        .order(created_at: :desc, number: :desc, id: :desc)
    end

    def payload_from(post, revisions)
      revision = revisions.find { |row| Contributors.body_changed?(row) }
      return fallback(post) unless revision

      {
        updated_at: iso8601(revision.created_at),
        last_editor_username: public_username(revision.user),
      }
    end

    def fallback(post)
      { updated_at: iso8601(post.created_at), last_editor_username: nil }
    end

    def public_username(user)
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
