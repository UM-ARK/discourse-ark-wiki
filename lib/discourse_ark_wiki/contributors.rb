# frozen_string_literal: true

module DiscourseArkWiki
  module Contributors
    module_function

    def payload(post)
      topic = post.topic
      {
        legacy: legacy_authors(topic),
        creator: skip_user?(post.user) ? nil : post.user.username,
        accepted: Recognition.acknowledgements(post),
        harbor: harbor_authors(post),
        revision_id: revision_id(topic),
        source: source_metadata(topic),
        page_id: topic.external_id.to_s[/\Aark-wiki-page-(\d+)\z/, 1]&.to_i,
        aliases: parse_legacy(topic.custom_fields["ark_wiki_aliases"]).grep(String),
      }
    end

    def encyclopedia_first_post?(post, topic = post&.topic)
      return false if post.blank? || post.post_number != 1

      topic&.category&.slug == DiscourseArkWiki.category_slug
    end

    def revision_id(topic)
      value = topic&.custom_fields&.[](REVISION_FIELD)
      value.nil? ? "" : value.to_s
    end

    def source_metadata(topic)
      value = topic.custom_fields[SOURCE_FIELD]
      return if value.blank?

      source = JSON.parse(value)
      return unless source.is_a?(Hash) && source["revision_id"].to_s == revision_id(topic)

      source.slice("first_edit_utc", "updated_utc", "oldid_url", "history_url", "license", "license_url")
    rescue JSON::ParserError, TypeError
      nil
    end

    def legacy_authors(topic)
      rows = parse_legacy(topic&.custom_fields&.[](LEGACY_FIELD))
        .filter_map { |row| sanitize_legacy_row(row) }
      anonymous, named = rows.partition { |row| row[:anonymous] }
      named.sort_by! { |row| [-row[:count], row[:name].downcase] }
      if anonymous.any?
        named << { name: "匿名編輯者", count: anonymous.sum { |r| r[:count] },
                   anonymous: true, avatar_template: nil }
      end
      named
    end

    def harbor_authors(post)
      counts = Hash.new { |h, id| h[id] = { user: nil, count: 0 } }

      visible_body_revisions(post).each do |revision|
        user = revision.user
        next if !anonymous_editor?(user) && skip_user?(user)

        entry = counts[user.id]
        entry[:user] = user
        entry[:count] += 1
      end

      # 同一位站務對首版的審核修改只計一次。
      ReviewEdits.contributors(post).each do |user|
        entry = counts[user.id]
        entry[:user] = user
        entry[:count] += 1
      end

      counts
        .values
        .filter_map { |entry| harbor_row(entry[:user], entry[:count]) }
        .sort_by { |row| [-row[:count], row[:name].downcase] }
    end

    def visible_body_revisions(post)
      PostRevision
        .where(post_id: post.id, hidden: false, unlisted: false)
        .where("user_id > 0")
        .includes(:user)
        .find_each(batch_size: 50).lazy
        .select { |revision| body_changed?(revision) }
    end

    def body_changed?(revision)
      modifications = revision.modifications
      return false unless modifications.is_a?(Hash)

      change = modifications["raw"] || modifications[:raw]
      return false unless change.is_a?(Array) && change.length >= 2

      change[0].to_s != change[1].to_s
    end

    def anonymous_editor?(user)
      user&.username_lower == AnonymousRevisions::PROXY_USERNAME && AnonymousRevisions.proxy_marked?(user)
    end

    def skip_user?(user)
      return true if user.blank?
      return true if anonymous_editor?(user)
      return true if user.bot? || !User.human_user_id?(user.id)

      BOT_USERNAMES.include?(user.username_lower.to_s)
    end

    def parse_legacy(value)
      case value
      when Array
        value
      when String
        return [] if value.blank?

        parsed = JSON.parse(value)
        parsed.is_a?(Array) ? parsed : []
      else
        []
      end
    rescue JSON::ParserError, TypeError
      []
    end

    def sanitize_legacy_row(row)
      return unless row.is_a?(Hash)

      name = public_text(row["name"] || row[:name])
      count = (row["count"] || row[:count]).to_i
      return if name.blank? || count <= 0

      anonymous = row["anonymous"] == true || name.match?(/\A匿名-A\d+\z/)
      { name: name, count: count, anonymous: anonymous, avatar_template: nil }
    end

    def harbor_row(user, count)
      if anonymous_editor?(user)
        return { name: "匿名編輯者", count: count, anonymous: true, username: nil, avatar_template: nil }
      end

      username = user&.username.to_s
      return if username.blank? || count.to_i <= 0

      { name: username, count: count.to_i, username: username, anonymous: false,
        avatar_template: user.avatar_template }
    end

    def public_text(value)
      value.to_s.gsub(/[\u0000-\u001f]/, "").strip[0, 120]
    end
  end
end
