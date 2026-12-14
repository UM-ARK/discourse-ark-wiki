# frozen_string_literal: true

require "cgi"
require "edit_rate_limiter"
require "securerandom"
require "vips"

module DiscourseArkWiki
  # 匿名正文修訂：以專用代理帳號寫入公開版本，操作者只留在私有稽核表。
  #
  # 對外一律以 `ark_wiki_anonymous` 作為 PostRevisor 編輯者，因此
  # PostRevision、last_editor、通知與公開 diff 都不會出現真正的操作者。
  module AnonymousRevisions
    PROXY_USERNAME = "ark_wiki_anonymous"
    PROXY_EMAIL = "ark_wiki_anonymous@discourse.invalid"
    PROXY_NAME = "匿名編輯者"
    PROXY_MARKER = "ark_wiki_anonymous_proxy"
    PROXY_MUTEX_KEY = "ark_wiki_anonymous_proxy_user"
    MINUTE_LIMIT_KEY = "ark_wiki_anonymous_revision"

    class Error < StandardError
      attr_reader :status

      def initialize(message, status: :unprocessable_entity)
        super(message)
        @status = status
      end
    end

    module_function

    # 只處理公開百科分類的 Wiki 首帖。訪客、私訊、刪除、隱藏與共享草稿
    # 一律不進入匿名修訂流程。
    def eligible_post?(post)
      return false unless post.is_a?(::Post)
      return false unless post.post_number == 1
      return false unless post.post_type == ::Post.types[:regular]
      return false unless post.wiki?
      return false if post.deleted_at.present? || post.hidden? || post.user_deleted

      topic = post.topic
      return false unless topic.is_a?(::Topic)
      return false unless topic.regular? && topic.visible?
      return false if topic.deleted_at.present? || topic.trashed? || topic.private_message?

      category = topic.category
      return false if category.nil? || category.slug != DiscourseArkWiki.category_slug
      return false if category.read_restricted? || category.topic_id == topic.id
      return false if topic.external_id == DiscourseArkWiki.index_external_id
      return false if SharedDraft.exists?(topic_id: topic.id)

      true
    end

    # 與一般編輯共用同一套 Guardian 判斷（外掛覆寫後會要求 Wiki 首帖與 TL1）。
    # 另外要求代理帳號可用，避免帳號被他人佔用時仍對前端顯示可編輯。
    def can_edit?(guardian, post)
      return false unless guardian&.respond_to?(:can_edit?)
      return false unless guardian.authenticated?
      return false if guardian.user.silenced? || guardian.user.suspended?
      return false unless guardian.can_see?(post)
      return false unless eligible_post?(post)
      return false unless proxy_available?

      guardian.can_edit?(post)
    end

    def proxy_available?
      user = ::User.find_by(username_lower: PROXY_USERNAME)
      return true if user.nil?

      proxy_usable?(user)
    end

    def proxy_user
      user = ::User.find_by(username_lower: PROXY_USERNAME)
      proxy_usable?(user) ? user : nil
    end

    def proxy_usable?(user)
      return false unless user.is_a?(::User)
      return false unless proxy_marked?(user)
      return false unless user.active?
      return false if user.staff? || user.suspended? || user.silenced? || user.trust_level != 0

      true
    end

    def proxy_marked?(user)
      value = user.custom_fields[PROXY_MARKER]
      value == true || %w[1 t true].include?(value.to_s)
    end

    # 建立代理帳號前先確認使用者名稱沒有被一般帳號佔用；已存在但被停用或
    # 升權時也不自動修復，交由管理員處理，避免悄悄提權。
    def ensure_proxy_user!
      user = proxy_user
      return user if user

      if ::User.exists?(username_lower: PROXY_USERNAME)
        raise proxy_unavailable_error
      end

      ::DistributedMutex.synchronize(PROXY_MUTEX_KEY) do
        user = ::User.find_by(username_lower: PROXY_USERNAME)
        next user if proxy_usable?(user)
        raise proxy_unavailable_error if user.present?

        begin
          ::User.transaction do
            created =
              ::User.create!(
                username: PROXY_USERNAME,
                email: PROXY_EMAIL,
                name: PROXY_NAME,
                password: SecureRandom.hex(32),
                active: true,
                approved: true,
                trust_level: 0,
              )
            created.custom_fields[PROXY_MARKER] = true
            created.save_custom_fields(true)
            created.user_option.update!(hide_profile: true, hide_presence: true, allow_private_messages: false)
            created
          end
        rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique
          raise proxy_unavailable_error
        end
      end
    end

    def revise!(post:, operator:, raw:, expected_version:, base_updated_at:, approved_ids: nil)
      post.with_lock do
        revise_locked!(post:, operator:, raw:, expected_version:, base_updated_at:, approved_ids:)
      end
    rescue ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout
      raise Error.new(I18n.t("ark_wiki.errors.anonymous_revision_conflict"), status: :conflict)
    end

    def revise_locked!(post:, operator:, raw:, expected_version:, base_updated_at:, approved_ids:)
      unless eligible_post?(post) && can_edit?(::Guardian.new(operator), post)
        raise Error.new(
          I18n.t("ark_wiki.errors.anonymous_revision_forbidden"),
          status: :forbidden,
        )
      end

      unless raw.is_a?(String) && raw.present?
        raise Error.new(
          I18n.t("ark_wiki.errors.anonymous_revision_missing_raw"),
          status: :unprocessable_entity,
        )
      end

      if (operator.staff? ? post.version : post.public_version) != expected_version ||
           post.updated_at.utc.iso8601(3) != base_updated_at
        raise Error.new(
          I18n.t("ark_wiki.errors.anonymous_revision_stale"),
          status: :conflict,
        )
      end

      raise failure_error(post) if raw == post.raw
      image_ids = ensure_allowed_uploads!(post, operator, raw, approved_ids)
      enforce_rate_limit!(operator) unless approved_ids
      internal_version = post.version

      proxy = ensure_proxy_user!
      if image_ids.present?
        raise Discourse::InvalidAccess unless operator.guardian.can_embed_media?
        if !approved_ids && !operator.in_any_groups?(SiteSetting.skip_review_media_groups_map)
          raise Error.new(I18n.t("ark_wiki.errors.anonymous_revision_failed")) if raw.length > SiteSetting.max_post_length
          ReviewableArkWikiImage.enqueue!(post, operator, proxy, raw, expected_version, base_updated_at, image_ids)
          return :pending
        end
        post.extend(ReviewedMedia)
        post.ark_wiki_reviewed_raw = raw
      end
      revisor = ::PostRevisor.new(post, post.topic)
      success =
        revisor.revise!(
          proxy,
          { raw: raw },
          bypass_rate_limiter: true,
          force_new_version: true,
          guardian: ::Guardian.new(operator),
          expected_raw: post.raw,
          skip_staff_log: true,
        ) do
          # 鎖內再核對一次版本，連只改標題的並行版本也會被判為過期。
          if post.version != internal_version + 1
            raise Error.new(
              I18n.t("ark_wiki.errors.anonymous_revision_stale"),
              status: :conflict,
            )
          end

          # 與 PostRevisor 的版本寫入同一個交易；稽核失敗會一併回滾正文。
          next unless revisor.post_revision&.persisted?
          AnonymousRevision.create!(
            post_id: post.id,
            topic_id: post.topic_id,
            operator_user_id: operator.id,
            proxy_user_id: proxy.id,
            expected_version: internal_version,
            version: post.version,
            post_revision_id: revisor.post_revision.id,
          )
        end

      return operator.staff? ? post.version : post.public_version if success && revisor.post_revision&.persisted?

      raise failure_error(post)
    ensure
      post.ark_wiki_reviewed_raw = nil if post.is_a?(ReviewedMedia)
    end

    module ReviewedMedia
      attr_accessor :ark_wiki_reviewed_raw
    end

    # 僅已核准的同一份正文毋須再送審，其他原生驗證照常執行。
    module MediaReview
      private

      def media_review_edit_validator(post)
        return if post.is_a?(ReviewedMedia) && post.ark_wiki_reviewed_raw == post.raw
        super
      end
    end

    def image_key(post, operator, upload)
      "ark-wiki:image:#{post.id}:#{operator.id}:#{upload.id}"
    end

    # 明確指定解碼器，不採用客戶端提供的檔名、格式或 EXIF。
    def upload_image!(post, operator, file)
      raise Discourse::InvalidAccess unless operator.guardian.can_embed_media?
      invalid = Error.new(I18n.t("ark_wiki.errors.anonymous_image_invalid"))
      raise invalid unless file.is_a?(ActionDispatch::Http::UploadedFile)
      raise invalid unless file.size.between?(1, SiteSetting.max_image_size_kb.kilobytes)

      ::RateLimiter.new(operator, "uploads-per-minute", SiteSetting.max_uploads_per_minute, 1.minute).performed!
      limit = SiteSetting.ark_wiki_anonymous_images_per_minute
      if limit.positive?
        ::RateLimiter.new(operator, "ark_wiki_anonymous_image", limit, 1.minute.to_i).performed!
      end
      header = file.read(12)
      image, ext =
        if header.start_with?("\xFF\xD8\xFF".b)
          [Vips::Image.jpegload(file.path), "jpg"]
        elsif header.start_with?("\x89PNG\r\n\x1A\n".b)
          [Vips::Image.pngload(file.path), "png"]
        elsif header.start_with?("RIFF") && header.byteslice(8, 4) == "WEBP"
          [Vips::Image.webpload(file.path), "webp"]
        else
          raise invalid
        end
      limit = SiteSetting.max_image_megapixels
      raise invalid if image.width * image.height > [limit.positive? ? limit : 32, 32].min * 1_000_000
      raise invalid if image.get_typeof("n-pages") != 0 && image.get("n-pages") > 1

      proxy = ensure_proxy_user!
      Tempfile.create(["ark-wiki", ".#{ext}"]) do |clean|
        image.autorot.colourspace(:srgb).write_to_file(clean.path, strip: true)
        clean.rewind
        upload = ::UploadCreator.new(clean, "image.#{ext}", type: "composer").create_for(proxy.id)
        # 核心會按內容去重，不能把另一位用戶的上傳當作匿名圖片。
        raise invalid unless upload&.persisted? && upload.errors.empty? &&
          upload.user_id == proxy.id && upload.original_filename == "image.#{ext}"

        Discourse.redis.setex(image_key(post, operator, upload), 24.hours.to_i, "1")
        upload
      end
    rescue Vips::Error
      raise invalid
    end

    # 只接受原有附件，或本人為本條目經匿名端點上傳的圖片。
    def ensure_allowed_uploads!(post, operator, raw, approved_ids)
      added = upload_ids(raw) - upload_ids(post.raw)
      uploads = %r{(?:upload://|/uploads/)[^\s)"'<>]+}i
      links = raw.scan(uploads) - post.raw.scan(uploads)
      return [] if added.empty? && links.empty? && !approved_ids

      images = ::Upload.where(id: added, user_id: proxy_user&.id).to_a
      if images.present? && images.size == added.size && (links - images.map(&:short_url)).empty?
        if approved_ids
          return added if approved_ids.sort == added.sort
        elsif images.all? { |image| Discourse.redis.get(image_key(post, operator, image)) == "1" }
          return added
        end
      end

      raise Error.new(
        I18n.t("ark_wiki.errors.anonymous_revision_new_upload"),
        status: :unprocessable_entity,
      )
    end

    # 同時掃描原文與百分比／HTML 實體解碼後的字串，避免用編碼路徑
    # 繞過新上傳檢查。只比對 Upload 實際存在的 id，不會誤認普通網址。
    def upload_ids(raw)
      text = raw.to_s
      decoded = CGI.unescapeHTML(CGI.unescape(text))
      (::Upload.extract_upload_ids(text) + ::Upload.extract_upload_ids(decoded)).uniq
    end

    # 以真正的操作者計入原生每日編輯限額，另加本接口的每分鐘上限。
    # PostRevisor 本身跳過代理帳號的限流，避免把名額算到匿名帳號身上。
    def enforce_rate_limit!(operator)
      ::EditRateLimiter.new(operator).performed!

      limit = SiteSetting.ark_wiki_anonymous_revisions_per_minute.to_i
      if limit > 0
        ::RateLimiter.new(operator, MINUTE_LIMIT_KEY, limit, 1.minute.to_i).performed!
      end
    end

    def failure_error(post)
      if post.errors.details[:base]&.any? { |detail| detail[:error] == :edit_conflict }
        return Error.new(
          I18n.t("ark_wiki.errors.anonymous_revision_stale"),
          status: :conflict,
        )
      end

      messages =
        (post.errors.full_messages + Array(post.topic&.errors&.full_messages)).uniq
      if messages.blank?
        return Error.new(
          I18n.t("ark_wiki.errors.anonymous_revision_no_change"),
          status: :unprocessable_entity,
        )
      end

      Error.new(messages.join("；"))
    end

    def proxy_unavailable_error
      Error.new(
        I18n.t("ark_wiki.errors.anonymous_revision_proxy_unavailable"),
        status: :service_unavailable,
      )
    end
  end
end
