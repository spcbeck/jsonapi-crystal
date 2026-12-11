require "json"
require "uri"
require "./version"

module JSONAPI
  alias Meta = Hash(String, JSON::Any)
  alias Link = (String | LinkObject)?
  alias Links = Hash(String, Link)

  # Top-level JSON:API v1.1 implementation metadata (`version`, `ext`, `profile`, `meta`).
  struct JsonApiObject
    getter version : String?
    getter ext : Array(String)?
    getter profile : Array(String)?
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

    private def blank?(list : Array(String)?) : Bool
      list.nil? || list.empty?
    end
  end

  # Full JSON:API v1.1 link object with optional metadata attributes.
  class LinkObject
    getter href : String
    getter rel : String?
    getter describedby : Link
    getter title : String?
    getter type : String?
    getter hreflang : (String | Array(String))?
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
      return "#{base_url}?" if query.nil? || query.empty?

      encoded = URI::Params.build do |form|
        query.each do |key, value|
          next if key == "page[number]" || key == "page[size]"
          form.add(key, value)
        end
      end

      encoded.empty? ? "#{base_url}?" : "#{base_url}?#{encoded}&"
    end

    private def self.page_url(base_prefix : String, page_num : Int32, per_page : Int32) : String
      "#{base_prefix}page%5Bnumber%5D=#{page_num}&page%5Bsize%5D=#{per_page}"
    end
  end
end
