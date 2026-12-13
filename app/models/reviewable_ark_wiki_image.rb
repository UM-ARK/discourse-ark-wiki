# frozen_string_literal: true

class ReviewableArkWikiImage < Reviewable
  include ReviewableActionBuilder

  def self.enqueue!(post, operator, proxy, raw, version, updated_at, image_ids)
    system = Discourse.system_user
    item = needs_review!(
      topic: post.topic,
      created_by: system,
      target_created_by: proxy,
      potential_spam: false,
      reviewable_by_moderator: true,
      payload: {
        post_id: post.id, operator_id: operator.id, raw: raw,
        version: version, base_updated_at: updated_at, image_ids: image_ids,
      },
    )
    UploadReference.ensure_exist!(upload_ids: image_ids, target: item)
    item.add_score(system, ReviewableScore.types[:needs_approval], force_review: true)
  end

  def build_combined_actions(actions, guardian, args)
    return unless pending? && guardian.is_staff?
    build_action(actions, :approve_post, icon: "check", source: "core")
    build_action(actions, :reject_post, icon: "xmark", source: "core")
  end

  # 只可核准原稿，不接受審核介面修改稽核欄位或替換已驗證的圖片。
  def update_fields(params, performed_by, version: nil)
    raise Discourse::InvalidAccess if params.present?
    true
  end

  def perform_approve_post(performed_by, args)
    operator = User.find_by(id: payload.fetch("operator_id"))
    post = Post.find_by(id: payload.fetch("post_id"), topic_id: topic_id)
    raise Discourse::InvalidAccess unless performed_by.staff? && operator && post
    DiscourseArkWiki::AnonymousRevisions.revise!(
      post: post, operator: operator, raw: payload.fetch("raw"),
      expected_version: payload.fetch("version"),
      base_updated_at: payload.fetch("base_updated_at"),
      approved_ids: payload.fetch("image_ids"),
    )
    create_result(:success, :approved)
  rescue DiscourseArkWiki::AnonymousRevisions::Error => e
    errors.add(:base, e.message)
    create_result(:failure) { |result| result.errors = errors }
  end

  def perform_reject_post(performed_by, args)
    create_result(:success, :rejected)
  end
end

class ReviewableArkWikiImageSerializer < ReviewableSerializer
  payload_attributes :raw
  attributes :ark_wiki_images

  def ark_wiki_images
    Upload.where(id: object.payload.fetch("image_ids")).map(&:url)
  end
end
