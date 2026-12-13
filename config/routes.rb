# frozen_string_literal: true

DiscourseArkWiki::Engine.routes.draw do
  get "/topics/:topic_id/section" => "sections#show"
  put "/topics/:topic_id/section" => "sections#update"
  post "/posts/:post_id/anonymous-revisions" => "anonymous_revisions#create"
  post "/posts/:post_id/anonymous-images" => "anonymous_revisions#image"
end
