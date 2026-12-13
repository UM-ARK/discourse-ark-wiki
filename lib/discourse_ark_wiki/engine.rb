# frozen_string_literal: true

module DiscourseArkWiki
  class Engine < ::Rails::Engine
    engine_name PLUGIN_NAME
    isolate_namespace DiscourseArkWiki
  end
end
