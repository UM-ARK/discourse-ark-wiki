# frozen_string_literal: true

class CreateArkWikiAnonymousRevisions < ActiveRecord::Migration[8.0]
  def change
    create_table :ark_wiki_anonymous_revisions do |t|
      t.integer :post_id, null: false
      t.integer :topic_id, null: false
      t.integer :operator_user_id, null: false
      t.integer :proxy_user_id, null: false
      t.integer :expected_version, null: false
      t.integer :version, null: false
      t.bigint :post_revision_id, null: false

      t.timestamps
    end

    add_index :ark_wiki_anonymous_revisions, :post_id
    add_index :ark_wiki_anonymous_revisions, :operator_user_id
    add_index :ark_wiki_anonymous_revisions, %i[post_id version]
  end
end
