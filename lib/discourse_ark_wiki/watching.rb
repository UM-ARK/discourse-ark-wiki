# frozen_string_literal: true

module DiscourseArkWiki
  # 百科貢獻者預設 Watching。
  #
  # 只調整原生 TopicUser 的話題通知級別，讓貢獻者沿用 Discourse 內建的
  # `:posted`（新回覆）與 `:edited`（首帖正文修訂）通知、電郵摘要及未讀計數，
  # 不建立自訂通知、不改動核心，也不另外維護一份訂閱清單。
  #
  # 觸發點一律沿用現有貢獻規則：Recognition 的公開條目判斷（可見、可列出、
  # 非種子匯入）與正文修訂判斷，以及 ReviewEdits 的審核共同署名。一般回覆、
  # 非百科主題與私訊都不會呼叫此模組。
  module Watching
    module_function

    # 由 Recognition 在已確認是公開百科條目後呼叫，傳入依現有貢獻規則得出的
    # 使用者（建立者、實際正文修改者、獲採納的建議者）；ReviewEdits 另傳入
    # 審核共同署名的站務。回傳實際寫入的筆數。
    def watch(post, *users)
      topic = post&.topic
      return 0 if topic.blank? || topic.deleted_at.present? || topic.private_message?

      targets = Array(users).flatten.compact.uniq(&:id)
      targets.count { |user| apply(topic, user) }
    end

    # 補登既有條目。只走 Harbor 站內可驗證的關聯：首帖作者、可見正文修訂
    # 作者、審核共同署名與獲採納回覆作者。遷移來源的署名（ark_wiki_legacy）
    # 永不參與，不按舊 Wiki 同名推斷帳號。
    #
    # 這是可選入口，不會自動執行；手動設定過的通知級別同樣保留。
    def backfill!(topic_id: nil)
      posts = Recognition.articles.includes(:topic)
      posts = posts.where(topic_id: topic_id.to_i) if topic_id.present?

      posts.find_each.sum do |post|
        revisions = Contributors.visible_body_revisions(post).to_a
        accepted =
          revisions.filter_map { |revision| Recognition.accepted_reply(revision, post)&.user }
        watch(post, post.user, revisions.map(&:user), accepted, ReviewEdits.contributors(post))
      end
    end

    def apply(topic, user)
      return false unless eligible?(user)
      return false if muted?(topic, user)

      # 鎖定現有設定，避免與用戶同時手動切換時覆蓋其選擇。
      TopicUser.transaction do
        current = TopicUser.lock.find_by(topic_id: topic.id, user_id: user.id)
        next false if current && keeps_choice?(current)
        next false if current && current.notification_level == levels[:watching]

        TopicUser.change(
          user.id,
          topic.id,
          notification_level: levels[:watching],
          notifications_reason_id: TopicUser.notification_reasons[:plugin_changed],
        )
        true
      end
    end

    # 一般、追蹤、靜音只要是人手設定過就保留；靜音一律不覆蓋，包括由分類或
    # 標籤自動帶入的靜音。
    def keeps_choice?(topic_user)
      topic_user.notification_level == levels[:muted] ||
        topic_user.notifications_reason_id.to_i == TopicUser.notification_reasons[:user_changed]
    end

    def muted?(topic, user)
      muted_category?(topic, user) || muted_tag?(topic, user)
    end

    def muted_category?(topic, user)
      return false if topic.category_id.blank?

      CategoryUser.muted_category_ids(user).include?(topic.category_id)
    end

    def muted_tag?(topic, user)
      tag_ids = topic.topic_tags.map(&:tag_id)
      return false if tag_ids.empty?

      TagUser.where(user_id: user.id, notification_level: levels[:muted], tag_id: tag_ids).exists?
    end

    # 系統、機器人、匿名影子帳號與 staged（只由電郵建立的）帳號不列入。
    def eligible?(user)
      return false if user.blank? || Contributors.skip_user?(user)
      return false if user.staged?

      !user.anonymous_shadow?
    end

    def levels
      TopicUser.notification_levels
    end
  end
end
