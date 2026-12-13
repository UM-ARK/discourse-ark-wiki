# frozen_string_literal: true

module DiscourseArkWiki
  PLUGIN_NAME = "discourse-ark-wiki"
  LEGACY_FIELD = "ark_wiki_legacy"
  SOURCE_FIELD = "ark_wiki_source"
  REVISION_FIELD = "ark_wiki_revision"
  BOT_USERNAMES = %w[system discobot].freeze

  # Defaults reproduce the original harbor-local seed layout. A production
  # site can override every value below from Admin > Settings > Plugins.
  DEFAULT_CATEGORY_SLUG = "ark-encyclopedia"
  DEFAULT_INDEX_EXTERNAL_ID = "harbor-local-seed:encyclopedia-index"
  DEFAULT_EXCLUDED_EXTERNAL_ID_PREFIXES = "harbor-local-seed:"
  DEFAULT_TIME_ZONE = "Asia/Macau"

  def self.category_slug
    SiteSetting.ark_wiki_category_slug.presence || DEFAULT_CATEGORY_SLUG
  end

  def self.index_external_id
    SiteSetting.ark_wiki_index_external_id.presence || DEFAULT_INDEX_EXTERNAL_ID
  end

  # Topics created by a seed or import run are not encyclopedia articles.
  # Accepts both site setting shapes; an empty value disables filtering.
  def self.excluded_external_id_prefixes
    Array(SiteSetting.ark_wiki_excluded_external_id_prefixes)
      .flat_map { |value| value.to_s.split("|") }
      .map(&:strip)
      .reject(&:empty?)
      .uniq
  end

  def self.monthly_time_zone
    ActiveSupport::TimeZone[SiteSetting.ark_wiki_monthly_time_zone.to_s] ||
      ActiveSupport::TimeZone[DEFAULT_TIME_ZONE] ||
      ActiveSupport::TimeZone["UTC"]
  end
end

require_relative "discourse_ark_wiki/contributors"
require_relative "discourse_ark_wiki/meta"
require_relative "discourse_ark_wiki/review_edits"
require_relative "discourse_ark_wiki/sections"
require_relative "discourse_ark_wiki/watching"
