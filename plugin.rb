# frozen_string_literal: true

# name: discourse-ark-wiki
# about: Expose ARK encyclopedia first-post contributor stats, watch contributors, review co-signatures and public body-revision meta.
# version: 0.4.0
# authors: UM-ARK
# url: https://github.com/UM-ARK/discourse-ark-wiki

module ::DiscourseArkWiki
end

require_relative "lib/discourse_ark_wiki"
require_relative "lib/discourse_ark_wiki/anonymous_revisions"
require_relative "lib/discourse_ark_wiki/engine"

after_initialize do
  register_topic_custom_field_type(DiscourseArkWiki::LEGACY_FIELD, :string)
  register_topic_custom_field_type(DiscourseArkWiki::SOURCE_FIELD, :string)
  register_topic_custom_field_type(DiscourseArkWiki::REVISION_FIELD, :string)
  register_topic_custom_field_type(DiscourseArkWiki::ReviewEdits::FIELD, :json)
  User.register_custom_field_type(DiscourseArkWiki::AnonymousRevisions::PROXY_MARKER, :boolean)

  add_to_serializer(
    :post,
    :ark_wiki_contributors,
    include_condition: -> { DiscourseArkWiki::Contributors.encyclopedia_first_post?(object) },
  ) { DiscourseArkWiki::Contributors.payload(object) }

  add_to_serializer(
    :post,
    :ark_wiki_meta,
    include_condition: -> { DiscourseArkWiki::Contributors.encyclopedia_first_post?(object) },
  ) { DiscourseArkWiki::Meta.for_post(object) }

  add_to_serializer(
    :post,
    :ark_wiki_can_edit_anonymously,
    include_condition: -> { DiscourseArkWiki::Contributors.encyclopedia_first_post?(object) },
  ) { DiscourseArkWiki::AnonymousRevisions.can_edit?(scope, object) }

  add_to_serializer(
    :topic_list_item,
    :ark_wiki_meta,
    include_condition: -> { DiscourseArkWiki::Meta.for_topic(object).present? },
  ) { DiscourseArkWiki::Meta.for_topic(object) }

  TopicList.on_preload { |topics, _| DiscourseArkWiki::Meta.preload_topics(topics) }
end

require_relative "lib/discourse_ark_wiki/recognition"

after_initialize do
  Guardian.prepend(DiscourseArkWiki::Collaboration)
  add_to_serializer(:user_summary, :ark_wiki_articles,
                    include_condition: -> { scope&.can_see_user_actions?(object.user) }) do
    DiscourseArkWiki::Recognition.profile(object.user)
  end
  add_to_serializer(
    :post, :ark_wiki_monthly,
    include_condition: -> {
      object.post_number == 1 && object.topic&.external_id == DiscourseArkWiki.index_external_id
    },
  ) { DiscourseArkWiki::Recognition.monthly }

  on(:post_created) { |post, *_| DiscourseArkWiki::Recognition.record(post, created: true) }
  on(:post_edited) { |post, *_| DiscourseArkWiki::Recognition.record(post, created: false) }
end

# 待審正文合併到首版，從原生審核歷史取得共同署名。
after_initialize do
  on(:reviewable_transitioned_to) do |status, reviewable, **_kwargs|
    if status.to_s == "approved"
      DiscourseArkWiki::ReviewEdits.record_approval(reviewable, watch: true)
    end
  end
end

# Rebuild the public category payload after the transaction, including manual links.
after_initialize do
  notify_index = lambda do |topic|
    next unless topic.category&.slug == DiscourseArkWiki.category_slug
    category_id = topic.category_id
    DB.after_commit do
      category = Category.find_by(id: category_id)
      next unless category
      Site.clear_cache
      Site.clear_anon_cache!
      category.publish_category
    end
  end

  on(:topic_trashed) { |topic, *_| notify_index.call(topic) }
  on(:topic_recovered) { |topic, *_| notify_index.call(topic) }
  on(:post_edited) do |post, _, revisor|
    notify_index.call(post.topic) if post.is_first_post? && revisor.topic_diff.key?("title")
  end
  on(:post_destroyed) do |post, *_|
    notify_index.call(post.topic) if post.is_first_post? && post.user_deleted?
  end
end

# 百科 API：管理員分區設定與登入使用者的匿名正文修訂。
after_initialize do
  require_relative "app/models/discourse_ark_wiki/anonymous_revision"
  require_relative "app/models/reviewable_ark_wiki_image"
  register_reviewable_type ::ReviewableArkWikiImage
  ::PostValidator.prepend(DiscourseArkWiki::AnonymousRevisions::MediaReview)
  require_relative "app/controllers/discourse_ark_wiki/sections_controller"
  require_relative "app/controllers/discourse_ark_wiki/anonymous_revisions_controller"
  Discourse::Application.routes.append { mount DiscourseArkWiki::Engine, at: "/ark-wiki" }
end
