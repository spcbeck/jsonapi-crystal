require "http"
require "uri"
require "./error"

module JSONAPI
  # Direction of a JSON:API `sort` field.
  enum SortDirection
    Asc
    Desc
  end

  # Parsed sort clause from a `sort` query parameter.
  record SortField, name : String, direction : SortDirection do
    def asc? : Bool
      @direction == SortDirection::Asc
    end

    def desc? : Bool
      @direction == SortDirection::Desc
    end
  end

  # Parses and validates JSON:API query parameters: `include`, `fields[...]`, `sort`,
  # `filter[...]`, `page[...]`, and tracks non-standard/reserved top-level parameters.
  class QueryParams
    # Pattern matching JSON:API §9.5 reserved all-lowercase parameter names.
    RESERVED_PARAM_PATTERN = /\A[a-z]+\z/

    # Parsed comma-separated relationship paths from `?include=...`.
    getter includes : Array(String)

    # Parsed sparse fieldsets keyed by resource type from `?fields[type]=...`.
    getter fields : Hash(String, Array(String))

    # Parsed sort clauses in precedence order from `?sort=...`.
    getter sort : Array(SortField)

    # Parsed `?filter[key]=value` pairs.
    getter filter : Hash(String, String)

    # Parsed `?page[key]=value` pairs (e.g. `"number"`, `"size"`, `"cursor"`).
    getter page : Hash(String, String)

    # Non-standard top-level query parameter names present on the request.
    getter unknown_params : Array(String)

    def initialize(
      @includes : Array(String) = [] of String,
      @fields : Hash(String, Array(String)) = Hash(String, Array(String)).new,
      @sort : Array(SortField) = [] of SortField,
      @filter : Hash(String, String) = Hash(String, String).new,
      @page : Hash(String, String) = Hash(String, String).new,
      @unknown_params : Array(String) = [] of String,
    )
    end

    def self.from_request(request : HTTP::Request) : QueryParams
      parse(request.query_params)
    end

    def self.parse(query : String?) : QueryParams
      return new if query.nil? || query.empty?
      parse(URI::Params.parse(query))
    end

    def self.parse(params : URI::Params) : QueryParams
      includes = parse_csv(params["include"]?)
      sort = parse_sort(params["sort"]?)
      fields = Hash(String, Array(String)).new
      filter = Hash(String, String).new
      page = Hash(String, String).new
      unknown_params = [] of String

      params.each do |key, value|
        if subkey = bracket_key(key, "fields")
          fields[subkey] = parse_csv(value)
        elsif subkey = bracket_key(key, "filter")
          filter[subkey] = value
        elsif subkey = bracket_key(key, "page")
          page[subkey] = value
        elsif key != "include" && key != "sort"
          unknown_params << key unless unknown_params.includes?(key)
        end
      end

      new(includes, fields, sort, filter, page, unknown_params)
    end

    def include?(path : String) : Bool
      @includes.includes?(path)
    end

    def fieldset_for(type : String) : Array(String)?
      @fields[type]?
    end

    def page_number : Int32?
      @page["number"]?.try(&.to_i32?)
    end

    def page_size : Int32?
      @page["size"]?.try(&.to_i32?)
    end

    def page_cursor : String?
      @page["cursor"]?
    end

    def page_offset : Int32?
      @page["offset"]?.try(&.to_i32?)
    end

    def page_limit : Int32?
      @page["limit"]?.try(&.to_i32?)
    end

    # Returns query parameters matching JSON:API v1.1 §9.5 reserved all-lowercase names
    # that are not standard (`include`, `sort`, `fields[...]`, `filter[...]`, `page[...]`).
    def unknown_reserved_params : Array(String)
      @unknown_params.select(&.matches?(RESERVED_PARAM_PATTERN))
    end

    # Validates parsed parameters against endpoint allowlists, raising `QueryParamError`
    # with spec-compliant `source.parameter` pointers on any disallowed option.
    def validate!(
      allowed_includes : Enumerable(String)? = nil,
      allowed_sorts : Enumerable(String)? = nil,
      allowed_filters : Enumerable(String)? = nil,
      allowed_fields : Hash(String, Array(String))? = nil,
      strict_params : Bool = false,
      allowed_params : Enumerable(String)? = nil,
      allowed_page_params : Enumerable(String)? = nil,
    ) : self
      errors = [] of ErrorObject
      validate_includes(allowed_includes, errors) if allowed_includes
      validate_sorts(allowed_sorts, errors) if allowed_sorts
      validate_filters(allowed_filters, errors) if allowed_filters
      validate_fields(allowed_fields, errors) if allowed_fields
      validate_page_params(allowed_page_params, errors) if allowed_page_params
      validate_unknown_params(strict_params, allowed_params, errors)

      raise QueryParamError.new(errors) unless errors.empty?
      self
    end

    private def validate_unknown_params(
      strict_params : Bool,
      allowed_params : Enumerable(String)?,
      errors : Array(ErrorObject),
    ) : Nil
      return if @unknown_params.empty?

      if allowed = allowed_params
        allowed_set = fast_lookup_set(allowed)
        @unknown_params.each do |param|
          next if contains_allowed?(allowed, allowed_set, param)
          append_unknown_param_error(param, errors)
        end
      elsif strict_params
        unknown_reserved_params.each do |param|
          append_unknown_param_error(param, errors)
        end
      end
    end

    private def append_unknown_param_error(param : String, errors : Array(ErrorObject)) : Nil
      errors << ErrorObject.new(
        status: HTTP::Status::BAD_REQUEST,
        code: "invalid_query_parameter",
        title: "Unsupported Query Parameter",
        detail: "Query parameter '#{param}' is not supported",
        source: ErrorSource.new(parameter: param),
      )
    end

    private def validate_includes(allowed : Enumerable(String), errors : Array(ErrorObject)) : Nil
      return if @includes.empty?

      allowed_set = fast_lookup_set(allowed)
      @includes.each do |path|
        next if contains_allowed?(allowed, allowed_set, path)
        errors << ErrorObject.new(
          status: HTTP::Status::BAD_REQUEST,
          code: "invalid_include",
          title: "Unsupported Include Path",
          detail: "Include path '#{path}' is not supported",
          source: ErrorSource.new(parameter: "include"),
        )
      end
    end

    private def validate_sorts(allowed : Enumerable(String), errors : Array(ErrorObject)) : Nil
      return if @sort.empty?

      allowed_set = fast_lookup_set(allowed)
      @sort.each do |field|
        next if contains_allowed?(allowed, allowed_set, field.name)
        errors << ErrorObject.new(
          status: HTTP::Status::BAD_REQUEST,
          code: "invalid_sort",
          title: "Unsupported Sort Field",
          detail: "Sort field '#{field.name}' is not supported",
          source: ErrorSource.new(parameter: "sort"),
        )
      end
    end

    private def validate_filters(allowed : Enumerable(String), errors : Array(ErrorObject)) : Nil
      return if @filter.empty?

      allowed_set = fast_lookup_set(allowed)
      @filter.each_key do |name|
        next if contains_allowed?(allowed, allowed_set, name)
        errors << ErrorObject.new(
          status: HTTP::Status::BAD_REQUEST,
          code: "invalid_filter",
          title: "Unsupported Filter Parameter",
          detail: "Filter '#{name}' is not supported",
          source: ErrorSource.new(parameter: "filter[#{name}]"),
        )
      end
    end

    private def validate_page_params(allowed : Enumerable(String), errors : Array(ErrorObject)) : Nil
      return if @page.empty?

      allowed_set = fast_lookup_set(allowed)
      @page.each_key do |name|
        next if contains_allowed?(allowed, allowed_set, name)
        errors << ErrorObject.new(
          status: HTTP::Status::BAD_REQUEST,
          code: "invalid_page_parameter",
          title: "Unsupported Page Parameter",
          detail: "Page parameter '#{name}' is not supported",
          source: ErrorSource.new(parameter: "page[#{name}]"),
        )
      end
    end

    private def validate_fields(allowed : Hash(String, Array(String)), errors : Array(ErrorObject)) : Nil
      return if @fields.empty?

      @fields.each do |type_name, requested|
        permitted = allowed[type_name]?
        if permitted.nil?
          errors << ErrorObject.new(
            status: HTTP::Status::BAD_REQUEST,
            code: "invalid_fields",
            title: "Unsupported Sparse Fieldset",
            detail: "Sparse fieldsets are not supported for type '#{type_name}'",
            source: ErrorSource.new(parameter: "fields[#{type_name}]"),
          )
          next
        end

        permitted_set = fast_lookup_set(permitted)
        requested.each do |field_name|
          next if contains_allowed?(permitted, permitted_set, field_name)
          errors << ErrorObject.new(
            status: HTTP::Status::BAD_REQUEST,
            code: "invalid_fields",
            title: "Unsupported Sparse Field",
            detail: "Field '#{field_name}' is not valid for type '#{type_name}'",
            source: ErrorSource.new(parameter: "fields[#{type_name}]"),
          )
        end
      end
    end

    private def fast_lookup_set(allowed : Enumerable(String)) : Set(String)?
      return allowed if allowed.is_a?(Set(String))
      return if allowed.is_a?(Array(String)) && allowed.size <= 8

      allowed.to_set
    end

    private def contains_allowed?(
      allowed : Enumerable(String),
      allowed_set : Set(String)?,
      value : String,
    ) : Bool
      if allowed_set
        allowed_set.includes?(value)
      else
        allowed.includes?(value)
      end
    end

    private def self.parse_csv(raw : String?) : Array(String)
      return [] of String if raw.nil? || raw.empty?

      result = [] of String
      raw.split(',') do |part|
        trimmed = part.strip
        result << trimmed unless trimmed.empty?
      end
      result
    end

    private def self.parse_sort(raw : String?) : Array(SortField)
      parse_csv(raw).compact_map do |token|
        if token.starts_with?('-')
          name = token[1..]
          SortField.new(name, SortDirection::Desc) unless name.empty?
        else
          SortField.new(token, SortDirection::Asc)
        end
      end
    end

    private def self.bracket_key(key : String, prefix : String) : String?
      expected_start = "#{prefix}["
      return unless key.starts_with?(expected_start) && key.ends_with?(']')

      inner = key[expected_start.size...-1].strip
      inner unless inner.empty?
    end
  end
end
