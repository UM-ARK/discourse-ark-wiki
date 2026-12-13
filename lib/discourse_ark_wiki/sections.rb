# frozen_string_literal: true

module DiscourseArkWiki
  # 管理員替單篇百科條目選擇 Documentation 側欄分區。
  #
  # 只依賴官方 Documentation 外掛的模型方法（append_root_section!、place_topic!、
  # links_targeting）與 PublishSidebarChanges 廣播。整個移動在同一個分類鎖內完成，
  # 不重建側欄，因此其他條目的連結、自訂標題與隱藏連結都不受影響。
  module Sections
    MAX_TITLE_LENGTH = 255
    RETRYABLE_ERRORS = [
      ActiveRecord::Deadlocked,
      ActiveRecord::LockWaitTimeout,
      ActiveRecord::RecordNotUnique,
    ].freeze

    class Error < StandardError
      attr_reader :status

      def initialize(message, status: :unprocessable_entity)
        super(message)
        @status = status
      end
    end

    module_function

    def payload(topic)
      index = documentation_index(wiki_category)
      {
        sections: serialize_sections(index),
        current_section_id: current_section_id(index, topic),
      }
    end

    def manageable_topic?(topic)
      category = wiki_category
      return false if category.nil? || topic.nil?

      article_topic?(topic, category, documentation_index(category))
    end

    def update(topic:, section_id: nil, new_section_name: nil)
      section_id, new_section_name = normalize_input(section_id, new_section_name)

      attempts = 0
      begin
        category = wiki_category
        raise unavailable_error if category.nil?

        changed = false
        category.with_lock do
          current = ::Topic.find_by(id: topic.id)
          unless article_topic?(current, category, documentation_index(category))
            raise Error.new(I18n.t("ark_wiki.errors.topic_not_manageable"), status: :not_found)
          end

          index = documentation_index(category)
          ensure_editable_index!(index)
          target = resolve_section(index, section_id, new_section_name)
          changed = place_topic!(index, current, target)
          index.touch if changed
        end

        publish(category) if changed
      rescue *RETRYABLE_ERRORS
        attempts += 1
        retry if attempts < 2
        raise Error.new(I18n.t("ark_wiki.errors.concurrent_conflict"))
      rescue ActiveRecord::RecordInvalid => e
        message = e.record&.errors&.full_messages&.to_sentence
        raise Error.new(message.presence || I18n.t("ark_wiki.errors.update_failed"))
      end

      # 回傳與原生側欄相同的公開索引，毋須等候下一次廣播。
      payload(topic).merge(
        doc_category_index: documentation_index(wiki_category)&.sidebar_structure,
      )
    end

    # 只接受 section_id 或 new_section_name 其中一項；空白名稱不當作新分區。
    def normalize_input(section_id, new_section_name)
      if !new_section_name.nil? && !new_section_name.is_a?(String)
        raise Error.new(I18n.t("ark_wiki.errors.invalid_input"), status: :bad_request)
      end

      section_id = section_id.to_s.strip.presence
      new_section_name = new_section_name.to_s.strip.presence

      if section_id.present? && new_section_name.present?
        raise Error.new(I18n.t("ark_wiki.errors.both_inputs"), status: :bad_request)
      end
      if section_id.blank? && new_section_name.blank?
        raise Error.new(I18n.t("ark_wiki.errors.missing_input"), status: :bad_request)
      end
      if section_id.present? && !section_id.match?(/\A[1-9]\d*\z/)
        raise Error.new(I18n.t("ark_wiki.errors.invalid_section_id"), status: :bad_request)
      end
      if new_section_name.present? && new_section_name.length > MAX_TITLE_LENGTH
        raise Error.new(
          I18n.t("ark_wiki.errors.name_too_long", max: MAX_TITLE_LENGTH),
          status: :bad_request,
        )
      end

      [section_id, new_section_name]
    end

    def wiki_category
      ::Category.find_by(slug: DiscourseArkWiki.category_slug)
    end

    def documentation_available?
      defined?(::Documentation::Index).present? &&
        defined?(::Documentation::SidebarSection).present?
    end

    def documentation_index(category)
      return if category.nil? || !documentation_available?
      return unless category.respond_to?(:documentation_index)

      category.documentation_index
    end

    def article_topic?(topic, category, index)
      return false if topic.blank? || category.nil?
      return false unless topic.regular?
      return false unless topic.category_id == category.id
      return false if topic.deleted_at.present? || topic.trashed?
      return false if topic.private_message? || topic.shared_draft.present?
      return false unless topic.visible?

      !index_topic?(topic, index)
    end

    # 目錄主題不是條目，不可被放進側欄分區。
    def index_topic?(topic, index)
      configured_id = DiscourseArkWiki.index_external_id.to_s
      if configured_id.present? && topic.external_id.to_s == configured_id
        return true
      end

      index.present? && index.mode_topic? && index.index_topic_id == topic.id
    end

    def ensure_editable_index!(index)
      raise unavailable_error if index.nil?

      category = index.category
      editable =
        documentation_available? && SiteSetting.documentation_enabled && index.mode_direct? &&
          category.respond_to?(:documentation_visual_index_active?) &&
          category.documentation_visual_index_active?

      raise unavailable_error unless editable
    end

    def resolve_section(index, section_id, new_section_name)
      if section_id.present?
        section = index.sidebar_sections.find_by(id: section_id)
        if section.nil?
          raise Error.new(I18n.t("ark_wiki.errors.section_not_found"), status: :not_found)
        end
        return section
      end

      find_or_create_root_section(index, new_section_name)
    end

    # 與官方 FindOrCreateSection 一致：根分區名稱不分大小寫重用，否則加到最尾。
    def find_or_create_root_section(index, title)
      existing =
        index
          .sidebar_sections
          .where(parent_section_id: nil)
          .order(:position, :id)
          .find_by("LOWER(title) = LOWER(?)", title)
      return existing if existing

      max_sections = ::Documentation::Index::MAX_SECTIONS
      if index.sidebar_sections.count >= max_sections
        raise Error.new(I18n.t("ark_wiki.errors.too_many_sections", max: max_sections))
      end

      index.append_root_section!(title)
    end

    # 只移動這篇條目的連結；保留連結自訂標題，其他條目的連結概不觸碰。
    def place_topic!(index, topic, target)
      links = index.links_targeting(topic).includes(:sidebar_section).to_a
      # 同一篇可能另有章節錨點或自訂捷徑，避免誤刪其他目錄連結。
      if links.size > 1
        raise Error.new(I18n.t("ark_wiki.errors.multiple_links"))
      end

      link = links.first
      return false if link&.sidebar_section_id == target.id

      max = ::Documentation::Index::MAX_LINKS_PER_SECTION
      if target.sidebar_links.count >= max
        raise Error.new(I18n.t("ark_wiki.errors.section_full", max: max))
      end

      link ||= ::Documentation::SidebarLink.new(topic: topic, href: topic.relative_url)
      target.place_topic!(topic, link: link)
      link.update!(auto_indexed: true, topic: topic) if target.auto_index?
      true
    end

    def current_section_id(index, topic)
      return if index.nil? || topic.nil?

      links = index.links_targeting(topic).includes(:sidebar_section).to_a
      return if links.empty?

      links
        .min_by do |link|
          [link.sidebar_section&.position || Float::INFINITY, link.position, link.id]
        end
        &.sidebar_section_id
    end

    def serialize_sections(index)
      return [] if index.nil?

      by_parent = index.sidebar_sections.order(:position, :id).group_by(&:parent_section_id)
      result = []
      visit = lambda do |parent_id, path|
        by_parent.fetch(parent_id, []).each do |section|
          names = path + [section.title.presence || I18n.t("ark_wiki.errors.untitled")]
          result << { id: section.id, name: names.join(" / "), auto_index: section.auto_index? }
          visit.call(section.id, names)
        end
      end
      visit.call(nil, [])
      result
    end

    def publish(category)
      return if defined?(::Documentation::Action::PublishSidebarChanges).nil?

      Site.clear_anon_cache!
      ::Documentation::Action::PublishSidebarChanges.call(category_ids: [category.id])
    end

    def unavailable_error
      Error.new(I18n.t("ark_wiki.errors.unavailable"))
    end
  end
end
