require "json"
require "uri"
require "./version"

module JSONAPI
  alias Meta = Hash(String, JSON::Any)
  alias Link = (String | LinkObject)?
  alias Links = Hash(String, Link)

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
    def self.write(json : JSON::Builder, links : Links) : Nil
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

    def self.write_fast(writer : FastWriter, links : Links) : Nil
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
      base_prefix = build_base_prefix(base_url, query)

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

    private def self.build_base_prefix(base_url : String, query : URI::Params?) : String
      clean_base, existing_query = split_base_url(base_url)
      return "#{clean_base}?" if existing_query.nil? && (query.nil? || query.empty?)

      encoded = URI::Params.build do |form|
        append_preserved_params(form, existing_query, query)
        append_preserved_params(form, query)
      end

      encoded.empty? ? "#{clean_base}?" : "#{clean_base}?#{encoded}&"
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
      override : URI::Params? = nil,
    ) : Nil
      return unless params

      params.each do |key, value|
        next if key == "page[number]" || key == "page[size]"
        next if override && override.has_key?(key)
        form.add(key, value)
      end
    end

    private def self.page_url(base_prefix : String, page_num : Int32, per_page : Int32) : String
      "#{base_prefix}page%5Bnumber%5D=#{page_num}&page%5Bsize%5D=#{per_page}"
    end
  end
end
