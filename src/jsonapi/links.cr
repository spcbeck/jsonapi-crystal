require "json"
require "uri"

module JSONAPI
  alias Meta = Hash(String, JSON::Any)

  # Full JSON:API v1.1 link object with optional metadata attributes.
  struct LinkObject
    getter href : String
    getter rel : String?
    getter describedby : String?
    getter title : String?
    getter type : String?
    getter hreflang : String?
    getter meta : Meta?

    def initialize(
      @href : String,
      @rel : String? = nil,
      @describedby : String? = nil,
      @title : String? = nil,
      @type : String? = nil,
      @hreflang : String? = nil,
      @meta : Meta? = nil,
    )
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        json.field "href", @href
        write_optional(json, "rel", @rel)
        write_optional(json, "describedby", @describedby)
        write_optional(json, "title", @title)
        write_optional(json, "type", @type)
        write_optional(json, "hreflang", @hreflang)
        if meta = @meta
          json.field "meta" { meta.to_json(json) }
        end
      end
    end

    private def write_optional(json : JSON::Builder, key : String, value : String?) : Nil
      json.field(key, value) if value
    end
  end

  alias Link = String | LinkObject
  alias Links = Hash(String, Link)

  # :nodoc:
  module LinksWriter
    def self.write(json : JSON::Builder, links : Links) : Nil
      json.object do
        links.each do |key, link|
          json.field(key) do
            case link
            when String     then json.string(link)
            when LinkObject then link.to_json(json)
            end
          end
        end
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
    ) : Links
      raise ArgumentError.new("page must be >= 1") if page < 1
      raise ArgumentError.new("per_page must be >= 1") if per_page < 1

      total_pages = Math.max(1, ((total_count.to_i64 + per_page - 1) // per_page).to_i32)
      links = Links.new
      links["self"] = page_url(base_url, page, per_page, query)
      links["first"] = page_url(base_url, 1, per_page, query)
      links["prev"] = page_url(base_url, page - 1, per_page, query) if page > 1
      links["next"] = page_url(base_url, page + 1, per_page, query) if page < total_pages
      links["last"] = page_url(base_url, total_pages, per_page, query)
      links
    end

    private def self.page_url(
      base_url : String,
      page_num : Int32,
      per_page : Int32,
      query : URI::Params?,
    ) : String
      params = query ? query.dup : URI::Params.new
      params["page[number]"] = page_num.to_s
      params["page[size]"] = per_page.to_s
      encoded = params.to_s
      encoded.empty? ? base_url : "#{base_url}?#{encoded}"
    end
  end
end
