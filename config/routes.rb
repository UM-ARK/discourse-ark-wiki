# frozen_string_literal: true

DiscourseArkWiki::Engine.routes.draw do
  get "/topics/:topic_id/section" => "sections#show"
  put "/topics/:topic_id/section" => "sections#update"
end
