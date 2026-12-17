require "json"
require "uri"
require "./version"

module JSONAPI
  alias Meta = Hash(String, JSON::Any)

  # Optional marker module for custom `to_json` structs/classes passed directly as `meta:`
  # without including `JSON::Serializable`.
  module MetaValue
  end

  # :nodoc:
  module MetaNormalizer
    def self.normalize(meta : Nil) : Meta?
      nil
    end

    def self.normalize(meta : Meta) : Meta?
      meta
    end

    def self.normalize(meta : Hash) : Meta?
      from_hash(meta)
    end

    def self.normalize(meta : NamedTuple) : Meta?
      from_named_tuple(meta)
    end

    def self.normalize(meta : JSON::Any) : Meta?
      meta.as_h? || raise ArgumentError.new("JSON:API meta must be a JSON object")
    end

    def self.normalize(meta : JSON::Serializable | MetaValue) : Meta?
      from_serializable(meta)
    end

    def self.from_hash(values : Hash) : Meta
      result = Meta.new(initial_capacity: values.size)
      values.each do |key, value|
        result[key.to_s] = to_json_any(value)
      end
      result
    end

    def self.from_named_tuple(values : NamedTuple) : Meta
      result = Meta.new(initial_capacity: values.size)
      values.each do |key, value|
        result[key.to_s] = to_json_any(value)
      end
      result
    end

    def self.from_serializable(value) : Meta
      parsed = JSON.parse(value.to_json)
      parsed.as_h? || raise ArgumentError.new("JSON:API meta must serialize to a JSON object")
    end

    def self.to_json_any(value : JSON::Any) : JSON::Any
      value
    end

    def self.to_json_any(value : (Bool | String | Int64 | Float64)?) : JSON::Any
      JSON::Any.new(value)
    end

    def self.to_json_any(value : Int) : JSON::Any
      JSON::Any.new(value.to_i64)
    end

    def self.to_json_any(value : Float) : JSON::Any
      JSON::Any.new(value.to_f64)
    end

    def self.to_json_any(value : Array) : JSON::Any
      items = Array(JSON::Any).new(value.size)
      value.each { |item| items << to_json_any(item) }
      JSON::Any.new(items)
    end

    def self.to_json_any(value : Hash) : JSON::Any
      JSON::Any.new(from_hash(value))
    end

    def self.to_json_any(value : NamedTuple) : JSON::Any
      JSON::Any.new(from_named_tuple(value))
    end

    def self.to_json_any(value) : JSON::Any
      JSON.parse(value.to_json)
    end
  end

  alias Link = (String | LinkObject)?
  alias Links = Hash(String, Link)
  alias LinksInput = Hash(String, Link) | Hash(String, String) | Hash(String, String?) | Hash(String, LinkObject) | Hash(String, LinkObject?) | Hash(String, String | LinkObject)

  # Top-level JSON:API v1.1 implementation metadata (`version`, `ext`, `profile`, `meta`).
  struct JsonApiObject
    # Implemented JSON:API specification version (defaults to `"1.1"`).
    getter version : String?

    # URIs of JSON:API extensions applied to the document.
    getter ext : Array(String)?

    # URIs of JSON:API profiles applied to the document.
    getter profile : Array(String)?

    # Non-standard meta information about the JSON:API implementation.
    getter meta : Meta?

    def initialize(
      @version : String? = SPEC_VERSION,
      @ext : Array(String)? = nil,
      @profile : Array(String)? = nil,
      @meta : Meta? = nil,
    )
    end

    def empty? : Bool
      @version.nil? && blank?(@ext) && blank?(@profile) && (@meta.nil? || @meta.try(&.empty?) == true)
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        if ver = @version
          json.field("version", ver)
        end
        if ext_uris = @ext
          json.field("ext") { ext_uris.to_json(json) } unless ext_uris.empty?
        end
        if profile_uris = @profile
          json.field("profile") { profile_uris.to_json(json) } unless profile_uris.empty?
        end
        if meta = @meta
          json.field("meta") { meta.to_json(json) } unless meta.empty?
        end
      end
    end

    def write_fast(writer : FastWriter) : Nil
      writer.write_byte('{'.ord.to_u8)
      wrote = false
      if ver = @version
        writer.write_raw(%("version":))
        writer.write_string(ver)
        wrote = true
      end
      if (ext_uris = @ext) && !ext_uris.empty?
        writer.write_byte(','.ord.to_u8) if wrote
        writer.write_raw(%("ext":))
        write_string_array_fast(writer, ext_uris)
        wrote = true
      end
      if (profile_uris = @profile) && !profile_uris.empty?
        writer.write_byte(','.ord.to_u8) if wrote
        writer.write_raw(%("profile":))
        write_string_array_fast(writer, profile_uris)
        wrote = true
      end
      if (meta = @meta) && !meta.empty?
        writer.write_byte(','.ord.to_u8) if wrote
        writer.write_raw(%("meta":))
        writer.write_meta(meta)
      end
      writer.write_byte('}'.ord.to_u8)
    end

    private def write_string_array_fast(writer : FastWriter, items : Array(String)) : Nil
      writer.write_byte('['.ord.to_u8)
      items.each_with_index do |item, idx|
        writer.write_byte(','.ord.to_u8) if idx > 0
        writer.write_string(item)
      end
      writer.write_byte(']'.ord.to_u8)
    end

    private def blank?(list : Array(String)?) : Bool
      list.nil? || list.empty?
    end
  end

  # Full JSON:API v1.1 link object with optional metadata attributes.
  class LinkObject
    # URI-reference target for this link.
    getter href : String

    # Link relation type.
    getter rel : String?

    # Link describing the target resource (string URI or nested `LinkObject`).
    getter describedby : Link

    # Human-readable label for the link destination.
    getter title : String?

    # Expected media type of the link target.
    getter type : String?

    # Language tag(s) of the link target.
    getter hreflang : (String | Array(String))?

    # Non-standard meta information for this link.
    getter meta : Meta?

    def initialize(
      @href : String,
      @rel : String? = nil,
      @describedby : Link = nil,
      @title : String? = nil,
      @type : String? = nil,
      @hreflang : (String | Array(String))? = nil,
      @meta : Meta? = nil,
    )
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "href", @href
        write_optional(json, "rel", @rel)
        if desc = @describedby
          json.field("describedby") { LinksWriter.write_value(json, desc) }
        end
        write_optional(json, "title", @title)
        write_optional(json, "type", @type)
        write_hreflang(json)
        if meta = @meta
          json.field "meta" { meta.to_json(json) } unless meta.empty?
        end
      end
    end

    def write_fast(writer : FastWriter) : Nil
      writer.write_raw(%({"href":))
      writer.write_string(@href)
      write_optional_fast(writer, "rel", @rel)
      write_fast_rest(writer)
      writer.write_byte('}'.ord.to_u8)
    end

    private def write_fast_rest(writer : FastWriter) : Nil
      if desc = @describedby
        writer.write_raw(%(,"describedby":))
        LinksWriter.write_value_fast(writer, desc)
      end
      write_optional_fast(writer, "title", @title)
      write_optional_fast(writer, "type", @type)
      write_hreflang_fast(writer)
      if (meta = @meta) && !meta.empty?
        writer.write_raw(%(,"meta":))
        writer.write_meta(meta)
      end
    end

    private def write_optional_fast(writer : FastWriter, key : String, value : String?) : Nil
      return unless value
      writer.write_byte(','.ord.to_u8)
      writer.write_key(key)
      writer.write_string(value)
    end

    private def write_hreflang_fast(writer : FastWriter) : Nil
      case lang = @hreflang
      when String
        writer.write_raw(%(,"hreflang":))
        writer.write_string(lang)
      when Array(String)
        return if lang.empty?
        writer.write_raw(%(,"hreflang":[))
        lang.each_with_index do |item, idx|
          writer.write_byte(','.ord.to_u8) if idx > 0
          writer.write_string(item)
        end
        writer.write_byte(']'.ord.to_u8)
      end
    end

    private def write_optional(json : JSON::Builder, key : String, value : String?) : Nil
      json.field(key, value) if value
    end

    private def write_hreflang(json : JSON::Builder) : Nil
      case lang = @hreflang
      when String
        json.field("hreflang", lang)
      when Array(String)
        json.field("hreflang") { lang.to_json(json) } unless lang.empty?
      end
    end
  end

  # :nodoc:
  module LinksWriter
    def self.normalize(links : LinksInput?) : Links?
      return unless links
      return links if links.is_a?(Links)

      normalized = Links.new(initial_capacity: links.size)
      links.each { |key, value| normalized[key] = value.as(Link) }
      normalized
    end

    def self.write(json : JSON::Builder, links : LinksInput) : Nil
      json.object do
        links.each do |key, link|
          json.field(key) do
            write_value(json, link)
          end
        end
      end
    end

    def self.write_value(json : JSON::Builder, link : Link) : Nil
      case link
      when Nil        then json.null
      when String     then json.string(link)
      when LinkObject then link.to_json(json)
      end
    end

    def self.write_fast(writer : FastWriter, links : LinksInput) : Nil
      writer.write_byte('{'.ord.to_u8)
      first = true
      links.each do |key, link|
        writer.write_byte(','.ord.to_u8) unless first
        first = false
        writer.write_key(key)
        write_value_fast(writer, link)
      end
      writer.write_byte('}'.ord.to_u8)
    end

    def self.write_value_fast(writer : FastWriter, link : Link) : Nil
      case link
      when Nil        then writer.write_raw("null")
      when String     then writer.write_string(link)
      when LinkObject then link.write_fast(writer)
      end
    end
  end

  # Builds standard JSON:API pagination links (`self`, `first`, `prev`, `next`, `last`)
  # while preserving any non-pagination query parameters.
  module PaginationLinks
    private PAGE_NUMBER_PARAMS = {"page[number]", "page[size]"}
    private CURSOR_PAGE_PARAMS = {"page[number]", "page[size]", "page[cursor]"}
    private OFFSET_PAGE_PARAMS = {"page[offset]", "page[limit]"}

    def self.build(
      base_url : String,
      page : Int32,
      per_page : Int32,
      total_count : Int64 | Int32,
      query : URI::Params? = nil,
      include_null_links : Bool = false,
    ) : Links
      raise ArgumentError.new("page must be >= 1") if page < 1
      raise ArgumentError.new("per_page must be >= 1") if per_page < 1

      total_pages = Math.max(1, ((total_count.to_i64 + per_page - 1) // per_page).to_i32)
      base_prefix = build_base_prefix(base_url, query, PAGE_NUMBER_PARAMS)

      links = Links.new(initial_capacity: 5)
      links["self"] = page_url(base_prefix, page, per_page)
      links["first"] = page_url(base_prefix, 1, per_page)
      if page > 1
        links["prev"] = page_url(base_prefix, page - 1, per_page)
      elsif include_null_links
        links["prev"] = nil
      end
      if page < total_pages
        links["next"] = page_url(base_prefix, page + 1, per_page)
      elsif include_null_links
        links["next"] = nil
      end
      links["last"] = page_url(base_prefix, total_pages, per_page)
      links
    end

    # Builds cursor-based JSON:API pagination links (`self`, `prev`, `next`) while preserving
    # non-pagination query parameters from `base_url` and `query`.
    def self.cursor(
      base_url : String,
      current_cursor : String? = nil,
      next_cursor : String? = nil,
      prev_cursor : String? = nil,
      size : Int32? = nil,
      query : URI::Params? = nil,
      include_null_links : Bool = false,
    ) : Links
      raise ArgumentError.new("size must be >= 1") if size && size < 1

      clean_base, existing_query = split_base_url(base_url)
      preserved = encode_preserved_params(existing_query, query, CURSOR_PAGE_PARAMS)

      links = Links.new(initial_capacity: 3)
      links["self"] = cursor_url(clean_base, preserved, current_cursor, size)
      assign_optional_cursor_link(links, "prev", clean_base, preserved, prev_cursor, size, include_null_links)
      assign_optional_cursor_link(links, "next", clean_base, preserved, next_cursor, size, include_null_links)
      links
    end

    # Builds offset-based JSON:API pagination links (`self`, `first`, `prev`, `next`, `last`)
    # using `page[offset]` and `page[limit]` while preserving non-pagination query parameters.
    def self.offset(
      base_url : String,
      offset : Int64 | Int32,
      limit : Int32,
      total_count : (Int64 | Int32)? = nil,
      has_more : Bool? = nil,
      query : URI::Params? = nil,
      include_null_links : Bool = false,
    ) : Links
      raise ArgumentError.new("offset must be >= 0") if offset < 0
      raise ArgumentError.new("limit must be >= 1") if limit < 1
      raise ArgumentError.new("total_count must be >= 0") if total_count && total_count < 0

      offset_i64 = offset.to_i64
      limit_i64 = limit.to_i64
      total_i64 = total_count.try(&.to_i64)
      base_prefix = build_base_prefix(base_url, query, OFFSET_PAGE_PARAMS)

      links = Links.new(initial_capacity: 5)
      links["self"] = offset_url(base_prefix, offset_i64, limit)
      links["first"] = offset_url(base_prefix, 0_i64, limit)
      assign_offset_prev_link(links, base_prefix, offset_i64, limit_i64, limit, include_null_links)
      assign_offset_next_link(links, base_prefix, offset_i64, limit_i64, limit, total_i64, has_more, include_null_links)
      assign_offset_last_link(links, base_prefix, limit_i64, limit, total_i64, include_null_links)
      links
    end

    private def self.build_base_prefix(
      base_url : String,
      query : URI::Params?,
      stripped_params,
    ) : String
      clean_base, existing_query = split_base_url(base_url)
      encoded = encode_preserved_params(existing_query, query, stripped_params)
      encoded.empty? ? "#{clean_base}?" : "#{clean_base}?#{encoded}&"
    end

    private def self.encode_preserved_params(
      existing_query : URI::Params?,
      query : URI::Params?,
      stripped_params,
    ) : String
      return "" if (existing_query.nil? || existing_query.empty?) && (query.nil? || query.empty?)

      URI::Params.build do |form|
        append_preserved_params(form, existing_query, stripped_params, query)
        append_preserved_params(form, query, stripped_params, nil)
      end
    end

    private def self.split_base_url(base_url : String) : {String, URI::Params?}
      idx = base_url.index('?')
      return {base_url, nil} unless idx

      clean_base = base_url[0...idx]
      raw_query = base_url[(idx + 1)..]
      return {clean_base, nil} if raw_query.empty?

      {clean_base, URI::Params.parse(raw_query)}
    end

    private def self.append_preserved_params(
      form : URI::Params::Builder,
      params : URI::Params?,
      stripped_params,
      override : URI::Params? = nil,
    ) : Nil
      return unless params

      params.each do |key, value|
        next if stripped_params.includes?(key)
        next if override && override.has_key?(key)
        form.add(key, value)
      end
    end

    private def self.assign_optional_cursor_link(
      links : Links,
      rel : String,
      clean_base : String,
      preserved : String,
      cursor : String?,
      size : Int32?,
      include_null_links : Bool,
    ) : Nil
      if cursor
        links[rel] = cursor_url(clean_base, preserved, cursor, size)
      elsif include_null_links
        links[rel] = nil
      end
    end

    private def self.assign_offset_prev_link(
      links : Links,
      base_prefix : String,
      offset_i64 : Int64,
      limit_i64 : Int64,
      limit : Int32,
      include_null_links : Bool,
    ) : Nil
      if offset_i64 > 0
        links["prev"] = offset_url(base_prefix, Math.max(0_i64, offset_i64 - limit_i64), limit)
      elsif include_null_links
        links["prev"] = nil
      end
    end

    private def self.assign_offset_next_link(
      links : Links,
      base_prefix : String,
      offset_i64 : Int64,
      limit_i64 : Int64,
      limit : Int32,
      total_i64 : Int64?,
      has_more : Bool?,
      include_null_links : Bool,
    ) : Nil
      show_next = !has_more.nil? ? has_more : (!total_i64.nil? && offset_i64 + limit_i64 < total_i64)
      if show_next
        links["next"] = offset_url(base_prefix, offset_i64 + limit_i64, limit)
      elsif include_null_links
        links["next"] = nil
      end
    end

    private def self.assign_offset_last_link(
      links : Links,
      base_prefix : String,
      limit_i64 : Int64,
      limit : Int32,
      total_i64 : Int64?,
      include_null_links : Bool,
    ) : Nil
      if total_i64
        last_offset = total_i64 == 0 ? 0_i64 : ((total_i64 - 1) // limit_i64) * limit_i64
        links["last"] = offset_url(base_prefix, last_offset, limit)
      elsif include_null_links
        links["last"] = nil
      end
    end

    private def self.cursor_url(
      clean_base : String,
      preserved : String,
      cursor : String?,
      size : Int32?,
    ) : String
      parts = Array(String).new(3)
      parts << preserved unless preserved.empty?
      parts << "page%5Bcursor%5D=#{URI.encode_www_form(cursor)}" if cursor
      parts << "page%5Bsize%5D=#{size}" if size
      parts.empty? ? clean_base : "#{clean_base}?#{parts.join('&')}"
    end

    private def self.offset_url(base_prefix : String, offset : Int64, limit : Int32) : String
      "#{base_prefix}page%5Boffset%5D=#{offset}&page%5Blimit%5D=#{limit}"
    end

    private def self.page_url(base_prefix : String, page_num : Int32, per_page : Int32) : String
      "#{base_prefix}page%5Bnumber%5D=#{page_num}&page%5Bsize%5D=#{per_page}"
    end
  end
end
