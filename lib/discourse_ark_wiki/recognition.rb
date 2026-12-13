# frozen_string_literal: true

module DiscourseArkWiki
  module Collaboration
    def can_wiki?(post)
      return false if !is_staff? && post && Contributors.encyclopedia_first_post?(post)
      super
    end

    def can_edit_post?(post)
      if !is_staff? && post && Contributors.encyclopedia_first_post?(post)
        return false unless post.wiki? && authenticated? && user.trust_level >= 1
      end
      super
    end

    def can_delete_topic?(topic)
      return false if !is_staff? && topic.category&.slug == DiscourseArkWiki.category_slug &&
        topic.user_id != user&.id
      super
    end

    def can_delete_post?(post)
      return false if !is_staff? && post.user_id != user&.id &&
        post.topic&.category&.slug == DiscourseArkWiki.category_slug
      super
    end
  end

  module Recognition
    extend self
    BADGES = {
      created: ["百科開拓者", "首次建立公開的方舟百科條目"],
      edited: ["百科共筆人", "首次修訂其他人建立的公開百科正文"],
      accepted: ["百科好建議", "首次有公開回覆獲站務採納並寫入百科正文"],
    }.freeze
    SUMMARY_BATCH_SIZE = 100

    def articles
      category = Category.find_by(slug: DiscourseArkWiki.category_slug, read_restricted: false)
      return Post.none unless category
      topics =
        Topic
          .visible
          .listable_topics
          .where(category_id: category.id, archetype: Archetype.default)
          .where.not(id: SharedDraft.select(:topic_id))
      topics = without_excluded_external_ids(topics)
      topics = topics.where.not(id: category.topic_id) if category.topic_id
      Post.where(topic_id: topics.select(:id), post_number: 1, hidden: false, user_deleted: false,
                 post_type: Post.types[:regular])
    end

    # Seed and import runs prefix their topics so drafts never count as
    # encyclopedia articles. Clear the site setting to count every topic.
    def without_excluded_external_ids(topics)
      prefixes = DiscourseArkWiki.excluded_external_id_prefixes
      return topics if prefixes.empty?

      patterns = prefixes.map { |prefix| "#{ActiveRecord::Base.sanitize_sql_like(prefix)}%" }
      conditions = patterns.map { "topics.external_id NOT LIKE ?" }.join(" AND ")
      topics.where("topics.external_id IS NULL OR (#{conditions})", *patterns)
    end

    def revisions(posts)
      PostRevision.where(post_id: posts.select(:id), hidden: false, unlisted: false)
        .where("post_revisions.user_id > 0")
    end

    # Only a public, body-changing staff revision can credit a same-topic reply.
    def accepted_reply(revision, post)
      return unless revision.user&.staff? && Contributors.body_changed?(revision)
      reason = revision.modifications["edit_reason"]&.last.to_s
      number = reason[/\A採納\s*#(\d{1,8})(?:\s|$)/, 1].to_i
      return unless number > 1
      reply = Post.includes(:user).find_by(
        topic_id: post.topic_id, post_number: number, post_type: Post.types[:regular],
        hidden: false, user_deleted: false
      )
      return if !reply || reply.created_at > revision.created_at || reply.user_id == revision.user_id
      reply unless Contributors.skip_user?(reply.user)
    end

    def grant(kind, user)
      return if Contributors.skip_user?(user)
      badge = Badge.find_by(name: BADGES.fetch(kind).first, enabled: true)
      BadgeGranter.grant(badge, user) if badge
      expire_user_summary(user)
    end

    # 回傳這次修訂依貢獻規則記名的使用者，供 Watching 沿用同一份判斷。
    def credit(post, revision)
      return [] unless Contributors.body_changed?(revision)

      credited = []
      if revision.user_id != post.user_id
        grant(:edited, revision.user)
        credited << revision.user
      end
      reply = accepted_reply(revision, post)
      if reply
        grant(:accepted, reply.user)
        credited << reply.user
      end
      expire_user_summary(revision.user, reply&.user)
      credited
    end

    def record(post, created:)
      return unless Contributors.encyclopedia_first_post?(post) && articles.exists?(id: post.id)
      if created
        grant(:created, post.user)
        Watching.watch(post, post.user)
      else
        revision = revisions(articles.where(id: post.id)).find_by(number: post.version)
        Watching.watch(post, credit(post, revision)) if revision
        expire_user_summary(post.user, revision&.user)
      end
    end

    # UsersController#summary caches JSON for an hour per viewer, locale and
    # translation flag. Every signed-in viewer has its own key, so scan the
    # family instead of guessing viewer ids. Cache#delete_matched does not
    # exist, hence a non-blocking SCAN over the normalized pattern.
    def expire_user_summary(*users)
      users.flatten.compact.uniq.each do |user|
        next unless user.respond_to?(:id)
        pattern = Discourse.cache.normalize_key("user_summary:#{user.id}:*")
        Discourse.cache.redis.scan_each(match: pattern).each_slice(SUMMARY_BATCH_SIZE) do |keys|
          next if keys.empty?
          redis = Discourse.cache.redis
          if redis.respond_to?(:unlink)
            redis.unlink(*keys)
          else
            redis.del(*keys)
          end
        end
      end
    end

    def install!
      BADGES.each_value do |name, description|
        Badge.find_or_create_by!(name: name) do |badge|
          badge.assign_attributes(description: description, badge_type_id: BadgeType::Bronze,
                                  badge_grouping_id: BadgeGrouping::Community, icon: "book-open",
                                  multiple_grant: false, auto_revoke: false)
        end
      end
      articles.where("posts.user_id > 0").includes(:user).find_each { |p| grant(:created, p.user) }
      revisions(articles).includes(:post, :user).find_each { |r| credit(r.post, r) }
    end

    def profile(user)
      return [] if Contributors.skip_user?(user)
      posts = articles
      edits = revisions(posts).where(user_id: user.id).order(created_at: :desc)
      ids = edits.lazy.select { |r| Contributors.body_changed?(r) }.map(&:post_id).uniq.take(6).to_a
      posts.where(id: ids).or(posts.where(user_id: user.id)).includes(:topic)
        .order(updated_at: :desc).limit(6).map do |post|
          { title: post.topic.title, url: post.topic.relative_url, created: post.user_id == user.id }
        end
    end

    def acknowledgements(post)
      return [] unless articles.exists?(id: post.id)
      revisions(articles.where(id: post.id)).includes(:user).order(number: :desc).filter_map do |r|
        reply = accepted_reply(r, post)
        next unless reply
        { username: reply.user.username, number: reply.post_number,
          url: "/t/#{post.topic_id}/#{reply.post_number}" }
      end.uniq { |entry| entry[:number] }
    end

    def monthly
      start = Time.current.in_time_zone(DiscourseArkWiki.monthly_time_zone).beginning_of_month
      contributions = Hash.new { |hash, id| hash[id] = Set.new }
      posts = articles
      posts.where("posts.created_at >= ? AND posts.user_id > 0", start)
        .pluck(:user_id, :id).each { |id, post_id| contributions[id] << post_id }
      revisions(posts).where("post_revisions.created_at >= ?", start).find_each do |revision|
        contributions[revision.user_id] << revision.post_id if Contributors.body_changed?(revision)
      end
      User.real.includes(:user_option).where(id: contributions.keys, active: true).filter_map do |user|
        next if Contributors.skip_user?(user) || user.user_option&.hide_profile
        { username: user.username, articles: contributions[user.id].size }
      end.sort_by { |row| [-row[:articles], row[:username].downcase] }.first(8)
    end
  end
end
