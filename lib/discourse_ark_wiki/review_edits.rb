# frozen_string_literal: true

module DiscourseArkWiki
  module ReviewEdits
    FIELD = "ark_wiki_review_editors"

    module_function

    # 與批准共用交易。只保存有改動正文的帳號 ID，不複製待審內容。
    # `watch: true` 時同步把共同署名的站務設為該話題的 Watching；補登署名
    # 的 ReviewEdits.backfill! 不帶此參數，維持原有補錄範圍。
    def record_approval(reviewable, watch: false)
      return unless reviewable.is_a?(ReviewableQueuedPost) && reviewable.approved?
      post = reviewable.target
      return unless post.is_a?(Post) && Contributors.encyclopedia_first_post?(post)
      return unless Meta.encyclopedia_topic?(post.topic)

      histories = ReviewableHistory.where(
        reviewable_id: reviewable.id,
        reviewable_history_type: ReviewableHistory.types[:edited],
      ).order(:created_at, :id).includes(:created_by)

      baseline = nil
      ids = []
      histories.each do |history|
        change = history.edited&.dig("payload")
        next unless change.is_a?(Array) && change.size == 2 && change.all?(Hash)

        before, after = change.map { |payload| payload["raw"] }
        next unless before.is_a?(String) && after.is_a?(String) && before != after

        baseline ||= before
        user = history.created_by
        next if Contributors.skip_user?(user) || !user.staff? || user.id == post.user_id

        ids << user.id
      end

      # 完全還原原稿不計。同一人多次儲存只計一次，按最後修改次序排列。
      raw = reviewable.payload&.dig("raw")
      return if ids.empty? || raw.blank? || raw == baseline

      if watch && Recognition.articles.exists?(id: post.id)
        Watching.watch(post, *User.where(id: ids))
      end

      topic = post.topic
      data = { "ids" => ids.reverse.uniq.reverse }
      return data if topic.custom_fields[FIELD] == data

      topic.custom_fields[FIELD] = data
      topic.save_custom_fields(true)
      data
    end

    def ids_for(topic)
      data = topic.custom_fields[FIELD]
      data.is_a?(Hash) ? Array(data["ids"]) : []
    end

    def contributors(post)
      User.where(id: ids_for(post.topic)).reject { |user| Contributors.skip_user?(user) }
    end

    def usernames_for_topics(topics)
      ids = topics.flat_map { |topic| ids_for(topic) }.uniq
      User.where(id: ids).each_with_object({}) do |user, result|
        result[user.id] = user.username unless Contributors.skip_user?(user)
      end
    end

    def latest_username(topic, usernames: nil)
      ids = ids_for(topic)
      return if ids.empty?

      usernames ||= usernames_for_topics([topic])
      ids.reverse_each { |id| return usernames[id] if usernames[id] }
      nil
    end

    def backfill!(topic_id)
      post = Topic.find(topic_id).first_post
      reviewable = ReviewableQueuedPost.find_by!(target: post, topic_id: topic_id)
      record_approval(reviewable)
    end
  end
end
