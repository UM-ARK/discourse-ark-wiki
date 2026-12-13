# frozen_string_literal: true

module DiscourseArkWiki
  class SectionsController < ::ApplicationController
    requires_plugin PLUGIN_NAME

    before_action :ensure_admin
    before_action :find_topic
    before_action :ensure_manageable_topic

    def show
      render json: Sections.payload(@topic)
    end

    def update
      payload =
        Sections.update(
          topic: @topic,
          section_id: params[:section_id],
          new_section_name: params[:new_section_name],
        )
      render json: payload
    rescue Sections::Error => e
      render_json_error(e.message, status: e.status)
    end

    private

    def find_topic
      @topic = ::Topic.find_by(id: params[:topic_id])
      raise Discourse::NotFound if @topic.nil?
    end

    # 非百科分類與目錄主題一律當作不存在，避免管理員誤設其他主題。
    def ensure_manageable_topic
      raise Discourse::NotFound unless Sections.manageable_topic?(@topic)
    end
  end
end
