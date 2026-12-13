# frozen_string_literal: true

desc "補登既有百科條目貢獻者的預設 Watching（只使用 Harbor 站內可驗證身分，可選 TOPIC_ID）"
task "ark_wiki:watch_backfill", [:topic_id] => [:environment] do |_, args|
  topic_id = args[:topic_id].presence || ENV["TOPIC_ID"].presence
  changed = DiscourseArkWiki::Watching.backfill!(topic_id: topic_id)

  scope = topic_id ? "話題 #{topic_id}" : "全部公開百科條目"
  puts "已為#{scope}的 #{changed} 筆話題通知設定補上 Watching（原有人手設定不變）。"
end
