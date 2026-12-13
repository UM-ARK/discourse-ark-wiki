# frozen_string_literal: true

module DiscourseArkWiki
  class AnonymousRevisionsController < ::ApplicationController
    requires_plugin PLUGIN_NAME
    requires_login

    before_action :find_post
    before_action :ensure_supported_post
    before_action :ensure_can_edit
    before_action :read_params, only: :create

    def image
      upload = AnonymousRevisions.upload_image!(@post, current_user, params[:file])
      render json: { short_url: upload.short_url, width: upload.width, height: upload.height }
    rescue AnonymousRevisions::Error => e
      render_json_error(e.message, status: e.status)
    end

    def create
      version =
        AnonymousRevisions.revise!(
          post: @post,
          operator: current_user,
          raw: @raw,
          expected_version: @expected_version,
          base_updated_at: params[:base_updated_at],
        )

      if version == :pending
        render json: { success: true, pending_review: true }, status: :accepted
      else
        render json: { success: true, version: version }
      end
    rescue AnonymousRevisions::Error => e
      render_json_error(e.message, status: e.status)
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.error(
        "ark_wiki anonymous revision failed for post #{@post&.id}: #{e.class}",
      )
      render_json_error(
        I18n.t("ark_wiki.errors.anonymous_revision_failed"),
        status: :unprocessable_entity,
      )
    end

    private

    def find_post
      @post = ::Post.find_by(id: params[:post_id])
      raise Discourse::NotFound if @post.nil?
    end

    def ensure_supported_post
      raise Discourse::NotFound unless AnonymousRevisions.eligible_post?(@post)
    end

    def ensure_can_edit
      return if AnonymousRevisions.can_edit?(guardian, @post)

      render_json_error(
        I18n.t("ark_wiki.errors.anonymous_revision_forbidden"),
        status: :forbidden,
      )
    end

    def read_params
      raw = params[:raw]
      unless raw.is_a?(String)
        return render_json_error(
                 I18n.t("ark_wiki.errors.anonymous_revision_missing_raw"),
                 status: :unprocessable_entity,
               )
      end

      version = params[:version]
      parsed = version.is_a?(Integer) ? version : Integer(version.to_s, 10)
      if parsed <= 0
        return render_json_error(
                 I18n.t("ark_wiki.errors.anonymous_revision_invalid_version"),
                 status: :unprocessable_entity,
               )
      end

      @raw = raw
      @expected_version = parsed
    rescue ArgumentError, TypeError
      render_json_error(
        I18n.t("ark_wiki.errors.anonymous_revision_invalid_version"),
        status: :unprocessable_entity,
      )
    end
  end
end
