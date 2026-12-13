# frozen_string_literal: true

module DiscourseArkWiki
  # 匿名修訂的私有稽核紀錄。不序列化、不加入任何 API，只供站務追溯。
  class AnonymousRevision < ActiveRecord::Base
    self.table_name = "ark_wiki_anonymous_revisions"
  end
end
