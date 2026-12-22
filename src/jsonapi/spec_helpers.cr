require "http"
require "json"
require "spec"
require "../jsonapi"

module JSONAPI
  # Opt-in JSON:API v1.1 document, response, and HTTP protocol conformance helpers for Crystal specs.
  #
  # Require explicitly with:
  #
  # ```
  # require "jsonapi/spec_helpers"
  # ```
  module SpecHelpers
    ALLOWED_MEDIA_PARAMS    = Set{"ext", "profile"}
    TOP_LEVEL_KEYS          = Set{"data", "errors", "meta", "jsonapi", "links", "included"}
    JSONAPI_OBJECT_KEYS     = Set{"version", "ext", "profile", "meta"}
    RESOURCE_KEYS           = Set{"id", "type", "lid", "attributes", "relationships", "links", "meta"}
    IDENTIFIER_KEYS         = Set{"id", "type", "lid", "meta"}
    RELATIONSHIP_KEYS       = Set{"links", "data", "meta"}
    LINK_OBJECT_KEYS        = Set{"href", "rel", "describedby", "title", "type", "hreflang", "meta"}
    ERROR_KEYS              = Set{"id", "links", "status", "code", "title", "detail", "source", "meta"}
    ERROR_STRING_KEYS       = {"id", "code", "title", "detail"}
    ERROR_SOURCE_KEYS       = Set{"pointer", "parameter", "header"}
    STATUS_CODE_REGEX       = /\A[1-5]\d{2}\z/
    MEMBER_NAME_REGEX       = /\A[A-Za-z0-9\x{80}-\x{10FFFF}](?:[A-Za-z0-9_\- \x{80}-\x{10FFFF}]*[A-Za-z0-9\x{80}-\x{10FFFF}])?\z/
    DEFAULT_INVALID_ACCEPTS = [
      "text/html",
      "#{MEDIA_TYPE}; charset=utf-8",
      "#{MEDIA_TYPE}; q=0",
    ]
    DEFAULT_VALID_ACCEPTS = [
      MEDIA_TYPE,
      %(#{MEDIA_TYPE}; profile="https://example.test/p"),
      "*/*",
      "application/*",
    ]

    alias ResourceKey = Tuple(String, String)

    # Validates an HTTP response against JSON:API v1.1 media-type and document rules.
    # Accepts `HTTP::Client::Response` or any response object implementing `#status`, `#headers`, and `#body`.
    def self.validate_response(response, require_full_linkage : Bool = false) : Array(String)
      validate_response(
        response.status,
        response.headers,
        response.body,
        require_full_linkage: require_full_linkage,
      )
    end

    # Validates raw HTTP response components against JSON:API v1.1 media-type and document rules.
    def self.validate_response(
      status : HTTP::Status,
      headers : HTTP::Headers,
      body : String,
      require_full_linkage : Bool = false,
    ) : Array(String)
      violations = [] of String
      if status == HTTP::Status::NO_CONTENT || status == HTTP::Status::NOT_MODIFIED
        unless body.empty?
          violations << "#{status.code} #{status} response must have an empty body"
        end
        return violations
      end

      validate_content_type(headers["Content-Type"]?, violations)
      doc = parse_json_body(body, violations)
      return violations unless doc

      violations.concat(
        validate_document(doc, expected_status: status, require_full_linkage: require_full_linkage)
      )
      violations
    end

    # Validates a raw JSON string against JSON:API v1.1 document rules.
    def self.validate_document(
      json : String,
      expected_status : HTTP::Status? = nil,
      require_full_linkage : Bool = false,
      linkage : Bool = false,
    ) : Array(String)
      violations = [] of String
      doc = parse_json_body(json, violations)
      return violations unless doc

      validate_document(
        doc,
        expected_status: expected_status,
        require_full_linkage: require_full_linkage,
        linkage: linkage,
      )
    end

    # Validates a parsed `JSON::Any` document against JSON:API v1.1 document rules.
    def self.validate_document(
      doc : JSON::Any,
      expected_status : HTTP::Status? = nil,
      require_full_linkage : Bool = false,
      linkage : Bool = false,
    ) : Array(String)
      violations = [] of String
      obj = doc.as_h?
      unless obj
        violations << "Top-level document must be a JSON object"
        return violations
      end

      validate_top_level_structure(obj, violations)
      validate_jsonapi_member(obj["jsonapi"], violations) if obj.has_key?("jsonapi")
      validate_meta_object(obj["meta"], "meta", violations) if obj.has_key?("meta")
      validate_links_object(obj["links"], "links", violations) if obj.has_key?("links")

      primary_keys = Set(ResourceKey).new
      included_keys = Set(ResourceKey).new
      targets_by_resource = Hash(ResourceKey, Set(ResourceKey)).new

      if obj.has_key?("data")
        if linkage
          validate_linkage_data(obj["data"], "data", primary_keys, violations)
        else
          validate_primary_data(obj["data"], primary_keys, targets_by_resource, violations)
        end
      end
      if obj.has_key?("included")
        validate_included(obj["included"], primary_keys, included_keys, targets_by_resource, violations)
        if require_full_linkage && !included_keys.empty?
          validate_full_linkage(primary_keys, included_keys, targets_by_resource, violations)
        end
      end
      if obj.has_key?("errors")
        validate_errors(obj["errors"], expected_status, violations)
      end

      violations
    end

    # Asserts that an HTTP response complies with JSON:API v1.1 rules.
    def self.assert_jsonapi_compliant!(
      response,
      require_full_linkage : Bool = false,
      file : String = __FILE__,
      line : Int32 = __LINE__,
    ) : Nil
      assert_jsonapi_compliant!(
        response.status,
        response.headers,
        response.body,
        require_full_linkage: require_full_linkage,
        file: file,
        line: line,
      )
    end

    # Asserts that raw HTTP response components comply with JSON:API v1.1 rules.
    def self.assert_jsonapi_compliant!(
      status : HTTP::Status,
      headers : HTTP::Headers,
      body : String,
      require_full_linkage : Bool = false,
      file : String = __FILE__,
      line : Int32 = __LINE__,
    ) : Nil
      violations = validate_response(status, headers, body, require_full_linkage: require_full_linkage)
      return if violations.empty?

      fail_with(
        "JSON:API v#{SPEC_VERSION} conformance failure (HTTP #{status.code}):\n  - #{violations.join("\n  - ")}",
        file,
        line,
      )
    end

    # Asserts that a `JSON::Any` or JSON `String` document complies with JSON:API v1.1 rules.
    def self.assert_document_compliant!(
      doc : JSON::Any | String,
      expected_status : HTTP::Status? = nil,
      require_full_linkage : Bool = false,
      linkage : Bool = false,
      file : String = __FILE__,
      line : Int32 = __LINE__,
    ) : Nil
      violations = validate_document(
        doc,
        expected_status: expected_status,
        require_full_linkage: require_full_linkage,
        linkage: linkage,
      )
      return if violations.empty?

      fail_with(
        "JSON:API v#{SPEC_VERSION} document conformance failure:\n  - #{violations.join("\n  - ")}",
        file,
        line,
      )
    end

    # Verifies JSON:API v1.1 §6.2 `415 Unsupported Media Type` handling for wrong media type,
    # disallowed media-type parameters (e.g. `charset`), and missing `Content-Type` on a non-empty body.
    # Yields `(method, path, headers, body)` and expects a response object with `#status`, `#headers`, and `#body`.
    def self.assert_unsupported_media_type!(
      path : String,
      method : String = "POST",
      body : String = %({"data":{}}),
      file : String = __FILE__,
      line : Int32 = __LINE__,
      &
    ) : Nil
      content_length = body.bytesize.to_s
      cases = [
        {
          "wrong media type",
          HTTP::Headers{
            "Content-Type"   => "application/json",
            "Content-Length" => content_length,
            "Accept"         => MEDIA_TYPE,
          },
        },
        {
          "disallowed media type parameter",
          HTTP::Headers{
            "Content-Type"   => "#{MEDIA_TYPE}; charset=utf-8",
            "Content-Length" => content_length,
            "Accept"         => MEDIA_TYPE,
          },
        },
        {
          "missing Content-Type",
          HTTP::Headers{
            "Content-Length" => content_length,
            "Accept"         => MEDIA_TYPE,
          },
        },
      ]

      cases.each do |label, headers|
        res = yield method, path, headers, body
        assert_error_status!(res, HTTP::Status::UNSUPPORTED_MEDIA_TYPE, "#{method} #{path} (#{label})", file, line)
      end
    end

    # Verifies JSON:API v1.1 §6.2 `406 Not Acceptable` negotiation for invalid `Accept` headers
    # and ensures valid `Accept` headers (including `profile` and wildcards) are not rejected with `406`.
    # Yields `(method, path, headers, body)` and expects a response object with `#status`, `#headers`, and `#body`.
    def self.assert_not_acceptable!(
      path : String,
      method : String = "GET",
      invalid_accepts : Enumerable(String) = DEFAULT_INVALID_ACCEPTS,
      valid_accepts : Enumerable(String) = DEFAULT_VALID_ACCEPTS,
      file : String = __FILE__,
      line : Int32 = __LINE__,
      &
    ) : Nil
      invalid_accepts.each do |accept|
        res = yield method, path, HTTP::Headers{"Accept" => accept}, nil
        assert_error_status!(res, HTTP::Status::NOT_ACCEPTABLE, "#{method} #{path} (Accept: #{accept})", file, line)
      end

      valid_accepts.each do |accept|
        res = yield method, path, HTTP::Headers{"Accept" => accept}, nil
        if res.status == HTTP::Status::NOT_ACCEPTABLE
          fail_with(
            "Expected #{method} #{path} with valid Accept '#{accept}' not to return 406 Not Acceptable",
            file,
            line,
          )
        end
        assert_jsonapi_compliant!(res, file: file, line: line)
      end
    end

    # Verifies that each `{path_with_query, expected_parameter}` case returns a compliant `400 Bad Request`
    # JSON:API error whose first error object has string `status: "400"` and `source.parameter == expected_parameter`.
    # Yields `(method, path, headers, body)` and expects a response object with `#status`, `#headers`, and `#body`.
    def self.assert_invalid_query_params!(
      cases : Enumerable(Tuple(String, String)),
      method : String = "GET",
      file : String = __FILE__,
      line : Int32 = __LINE__,
      &
    ) : Nil
      cases.each do |path, expected_param|
        res = yield method, path, HTTP::Headers{"Accept" => MEDIA_TYPE}, nil
        label = "#{method} #{path}"
        doc = assert_error_status!(res, HTTP::Status::BAD_REQUEST, label, file, line)
        actual_param = doc["errors"]?.try(&.as_a?.try(&.first?.try(&.as_h?.try(&.["source"]?.try(&.as_h?.try(&.["parameter"]?.try(&.as_s?)))))))
        if actual_param != expected_param
          fail_with(
            "Expected #{label} errors[0].source.parameter to equal '#{expected_param}', got #{actual_param.inspect}",
            file,
            line,
          )
        end
      end
    end

    private def self.assert_error_status!(
      res,
      expected : HTTP::Status,
      label : String,
      file : String,
      line : Int32,
    ) : JSON::Any
      if res.status != expected
        fail_with(
          "Expected #{label} to return #{expected.code} #{expected}, got #{res.status.code} #{res.status}",
          file,
          line,
        )
      end
      assert_jsonapi_compliant!(res, file: file, line: line)

      doc = JSON.parse(res.body)
      actual_status = doc["errors"]?.try(&.as_a?.try(&.first?.try(&.as_h?.try(&.["status"]?.try(&.as_s?)))))
      expected_code = expected.code.to_s
      if actual_status != expected_code
        fail_with(
          "Expected #{label} errors[0].status to equal '#{expected_code}', got #{actual_status.inspect}",
          file,
          line,
        )
      end
      doc
    end

    private def self.fail_with(message : String, file : String, line : Int32) : NoReturn
      raise Spec::AssertionFailed.new(message, file, line)
    end

    private def self.parse_json_body(body : String, violations : Array(String)) : JSON::Any?
      JSON.parse(body)
    rescue ex : JSON::ParseException
      violations << "Response body is not valid JSON: #{ex.message}"
      nil
    end

    private def self.validate_content_type(header : String?, violations : Array(String)) : Nil
      unless header
        violations << "Missing Content-Type header (expected #{MEDIA_TYPE})"
        return
      end

      segments = header.split(';')
      media_type = segments[0].strip.downcase
      if media_type != MEDIA_TYPE
        violations << "Invalid Content-Type '#{media_type}' (expected #{MEDIA_TYPE})"
      end

      segments[1..].each do |param|
        key = param.split('=', 2)[0].strip.downcase
        next if key.empty? || ALLOWED_MEDIA_PARAMS.includes?(key)
        violations << "Disallowed Content-Type media type parameter '#{key}'"
      end
    end

    private def self.validate_top_level_structure(
      obj : Hash(String, JSON::Any),
      violations : Array(String),
    ) : Nil
      obj.each_key do |key|
        next if TOP_LEVEL_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid top-level member '#{key}'"
      end

      has_data = obj.has_key?("data")
      has_errors = obj.has_key?("errors")
      has_meta = obj.has_key?("meta")

      unless has_data || has_errors || has_meta
        violations << "Top-level document must contain at least one of 'data', 'errors', or 'meta'"
      end
      if has_data && has_errors
        violations << "Top-level 'data' and 'errors' must not coexist"
      end
      if obj.has_key?("included") && !has_data
        violations << "Top-level 'included' must not be present without 'data'"
      end
    end

    private def self.validate_jsonapi_member(val : JSON::Any, violations : Array(String)) : Nil
      obj = val.as_h?
      unless obj
        violations << "'jsonapi' member must be an object"
        return
      end

      obj.each_key do |key|
        next if JSONAPI_OBJECT_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid jsonapi member 'jsonapi.#{key}'"
      end

      if ver = obj["version"]?
        violations << "'jsonapi.version' must be a string" unless ver.as_s?
      end
      validate_string_array(obj["ext"], "jsonapi.ext", violations) if obj.has_key?("ext")
      validate_string_array(obj["profile"], "jsonapi.profile", violations) if obj.has_key?("profile")
      validate_meta_object(obj["meta"], "jsonapi.meta", violations) if obj.has_key?("meta")
    end

    private def self.validate_string_array(
      val : JSON::Any,
      path : String,
      violations : Array(String),
    ) : Nil
      arr = val.as_a?
      unless arr && arr.all?(&.as_s?)
        violations << "'#{path}' must be an array of strings"
      end
    end

    private def self.validate_meta_object(
      val : JSON::Any,
      path : String,
      violations : Array(String),
    ) : Nil
      violations << "'#{path}' must be a JSON object" unless val.as_h?
    end

    private def self.validate_links_object(
      val : JSON::Any,
      path : String,
      violations : Array(String),
    ) : Nil
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be a JSON object"
        return
      end

      obj.each do |name, entry|
        next if entry.raw.nil? || entry.as_s?
        validate_link_object_entry(entry, "#{path}.#{name}", violations)
      end
    end

    private def self.validate_link_object_entry(
      entry : JSON::Any,
      path : String,
      violations : Array(String),
    ) : Nil
      link_obj = entry.as_h?
      unless link_obj
        violations << "'#{path}' must be null, a string URI, or a link object"
        return
      end

      href = link_obj["href"]?
      unless href && href.as_s?
        violations << "'#{path}.href' must be a string"
      end

      link_obj.each_key do |key|
        next if LINK_OBJECT_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid link object member '#{path}.#{key}'"
      end

      validate_meta_object(link_obj["meta"], "#{path}.meta", violations) if link_obj.has_key?("meta")
    end

    private def self.validate_primary_data(
      data : JSON::Any,
      primary_keys : Set(ResourceKey),
      targets_by_resource : Hash(ResourceKey, Set(ResourceKey)),
      violations : Array(String),
    ) : Nil
      return if data.raw.nil?

      if arr = data.as_a?
        arr.each_with_index do |item, idx|
          key = validate_resource(item, "data[#{idx}]", targets_by_resource, violations)
          record_unique_key(key, primary_keys, violations)
        end
      elsif data.as_h?
        key = validate_resource(data, "data", targets_by_resource, violations)
        primary_keys << key if key
      else
        violations << "'data' must be null, a resource object, or an array of resource objects"
      end
    end

    private def self.validate_included(
      included : JSON::Any,
      primary_keys : Set(ResourceKey),
      included_keys : Set(ResourceKey),
      targets_by_resource : Hash(ResourceKey, Set(ResourceKey)),
      violations : Array(String),
    ) : Nil
      arr = included.as_a?
      unless arr
        violations << "'included' must be an array of resource objects"
        return
      end

      seen = Set(ResourceKey).new
      seen.concat(primary_keys)

      arr.each_with_index do |item, idx|
        key = validate_resource(item, "included[#{idx}]", targets_by_resource, violations)
        next unless key

        included_keys << key
        record_unique_key(key, seen, violations)
      end
    end

    private def self.record_unique_key(
      key : ResourceKey?,
      seen : Set(ResourceKey),
      violations : Array(String),
    ) : Nil
      return unless key

      unless seen.add?(key)
        violations << "Duplicate resource '#{key[0]}:#{key[1]}' in compound document"
      end
    end

    private def self.validate_resource(
      val : JSON::Any,
      path : String,
      targets_by_resource : Hash(ResourceKey, Set(ResourceKey)),
      violations : Array(String),
    ) : ResourceKey?
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be a resource object"
        return
      end

      obj.each_key do |key|
        next if RESOURCE_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid resource member '#{path}.#{key}'"
      end

      type_str = non_empty_string(obj["type"]?)
      id_str = non_empty_string(obj["id"]?)
      violations << "'#{path}.type' must be a non-empty string" unless type_str
      violations << "'#{path}.id' must be a non-empty string" unless id_str
      if obj.has_key?("lid") && non_empty_string(obj["lid"]?).nil?
        violations << "'#{path}.lid' must be a non-empty string"
      end

      key = type_str && id_str ? {type_str, id_str} : nil
      targets = Set(ResourceKey).new
      validate_resource_fields(obj, path, targets, violations)
      targets_by_resource[key] = targets if key
      key
    end

    private def self.validate_resource_fields(
      obj : Hash(String, JSON::Any),
      path : String,
      targets : Set(ResourceKey),
      violations : Array(String),
    ) : Nil
      attr_keys = validate_attributes(obj["attributes"], "#{path}.attributes", violations) if obj.has_key?("attributes")
      if obj.has_key?("relationships")
        rel_keys = validate_relationships(obj["relationships"], "#{path}.relationships", targets, violations)
        if attr_keys && rel_keys
          (attr_keys & rel_keys).each do |dup|
            violations << "'#{path}' member '#{dup}' cannot appear in both attributes and relationships"
          end
        end
      end
      validate_links_object(obj["links"], "#{path}.links", violations) if obj.has_key?("links")
      validate_meta_object(obj["meta"], "#{path}.meta", violations) if obj.has_key?("meta")
    end

    private def self.validate_attributes(
      val : JSON::Any?,
      path : String,
      violations : Array(String),
    ) : Set(String)?
      obj = val.try(&.as_h?)
      unless obj
        violations << "'#{path}' must be a JSON object"
        return
      end

      obj.each_key do |name|
        if name == "id" || name == "type"
          violations << "'#{path}' must not contain '#{name}'"
        elsif !valid_member_name?(name)
          violations << "Invalid attribute member name '#{path}.#{name}'"
        end
      end
      obj.keys.to_set
    end

    private def self.validate_relationships(
      val : JSON::Any,
      path : String,
      targets : Set(ResourceKey),
      violations : Array(String),
    ) : Set(String)?
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be a JSON object"
        return
      end

      obj.each do |name, rel_val|
        violations << "Invalid relationship member name '#{path}.#{name}'" unless valid_member_name?(name)
        validate_relationship_object(rel_val, "#{path}.#{name}", targets, violations)
      end
      obj.keys.to_set
    end

    private def self.validate_relationship_object(
      val : JSON::Any,
      path : String,
      targets : Set(ResourceKey),
      violations : Array(String),
    ) : Nil
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be a JSON object"
        return
      end

      obj.each_key do |key|
        next if RELATIONSHIP_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid relationship object member '#{path}.#{key}'"
      end

      unless obj.has_key?("links") || obj.has_key?("data") || obj.has_key?("meta")
        violations << "'#{path}' must contain at least one of 'links', 'data', or 'meta'"
      end

      validate_links_object(obj["links"], "#{path}.links", violations) if obj.has_key?("links")
      validate_meta_object(obj["meta"], "#{path}.meta", violations) if obj.has_key?("meta")
      validate_linkage_data(obj["data"], "#{path}.data", targets, violations) if obj.has_key?("data")
    end

    private def self.validate_linkage_data(
      val : JSON::Any,
      path : String,
      targets : Set(ResourceKey),
      violations : Array(String),
    ) : Nil
      return if val.raw.nil?

      if arr = val.as_a?
        arr.each_with_index do |item, idx|
          validate_identifier(item, "#{path}[#{idx}]", targets, violations)
        end
      elsif val.as_h?
        validate_identifier(val, path, targets, violations)
      else
        violations << "'#{path}' must be null, a resource identifier object, or an array of them"
      end
    end

    private def self.validate_identifier(
      val : JSON::Any,
      path : String,
      targets : Set(ResourceKey),
      violations : Array(String),
    ) : Nil
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be a resource identifier object"
        return
      end

      obj.each_key do |key|
        next if IDENTIFIER_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid resource identifier member '#{path}.#{key}'"
      end

      type_str = non_empty_string(obj["type"]?)
      violations << "'#{path}.type' must be a non-empty string" unless type_str

      id_str = validate_identifier_id_and_lid(obj, path, violations)
      validate_meta_object(obj["meta"], "#{path}.meta", violations) if obj.has_key?("meta")
      targets << {type_str, id_str} if type_str && id_str
    end

    private def self.validate_identifier_id_and_lid(
      obj : Hash(String, JSON::Any),
      path : String,
      violations : Array(String),
    ) : String?
      has_id = obj.has_key?("id")
      has_lid = obj.has_key?("lid")
      id_str = has_id ? non_empty_string(obj["id"]?) : nil
      lid_str = has_lid ? non_empty_string(obj["lid"]?) : nil

      if has_id && id_str.nil?
        violations << "'#{path}.id' must be a non-empty string"
      end
      if has_lid && lid_str.nil?
        violations << "'#{path}.lid' must be a non-empty string"
      end
      if !has_id && !has_lid
        violations << "'#{path}.id' must be a non-empty string"
      end
      id_str
    end

    private def self.validate_full_linkage(
      primary_keys : Set(ResourceKey),
      included_keys : Set(ResourceKey),
      targets_by_resource : Hash(ResourceKey, Set(ResourceKey)),
      violations : Array(String),
    ) : Nil
      reachable = Set(ResourceKey).new
      queue = [] of ResourceKey

      primary_keys.each do |primary_key|
        targets_by_resource[primary_key]?.try &.each do |target|
          queue << target if reachable.add?(target)
        end
      end

      until queue.empty?
        curr = queue.shift
        next unless included_keys.includes?(curr)

        targets_by_resource[curr]?.try &.each do |nxt|
          queue << nxt if reachable.add?(nxt)
        end
      end

      included_keys.each do |inc_key|
        next if reachable.includes?(inc_key)
        violations << "Included resource '#{inc_key[0]}:#{inc_key[1]}' is not linked from primary data"
      end
    end

    private def self.validate_errors(
      errors : JSON::Any,
      expected_status : HTTP::Status?,
      violations : Array(String),
    ) : Nil
      if expected_status && expected_status.code < 400
        violations << "Error document returned with non-error HTTP status #{expected_status.code}"
      end

      arr = errors.as_a?
      if arr.nil? || arr.empty?
        violations << "'errors' must be a non-empty array of error objects"
        return
      end

      arr.each_with_index do |item, idx|
        validate_error_object(item, "errors[#{idx}]", violations)
      end
    end

    private def self.validate_error_object(
      val : JSON::Any,
      path : String,
      violations : Array(String),
    ) : Nil
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be an object"
        return
      end

      obj.each_key do |key|
        next if ERROR_KEYS.includes?(key) || extension_member?(key)
        violations << "Invalid error object member '#{path}.#{key}'"
      end

      if status = obj["status"]?
        status_str = status.as_s?
        unless status_str && STATUS_CODE_REGEX.matches?(status_str)
          violations << "'#{path}.status' must be an HTTP status code string"
        end
      end

      ERROR_STRING_KEYS.each do |key|
        if field = obj[key]?
          violations << "'#{path}.#{key}' must be a string" unless field.as_s?
        end
      end

      validate_error_source(obj["source"], "#{path}.source", violations) if obj.has_key?("source")
      validate_links_object(obj["links"], "#{path}.links", violations) if obj.has_key?("links")
      validate_meta_object(obj["meta"], "#{path}.meta", violations) if obj.has_key?("meta")
    end

    private def self.validate_error_source(
      val : JSON::Any,
      path : String,
      violations : Array(String),
    ) : Nil
      obj = val.as_h?
      unless obj
        violations << "'#{path}' must be a JSON object"
        return
      end

      obj.each do |key, entry|
        unless ERROR_SOURCE_KEYS.includes?(key)
          violations << "Invalid error source member '#{path}.#{key}'"
        end
        violations << "'#{path}.#{key}' must be a string" unless entry.as_s?
      end
    end

    private def self.non_empty_string(val : JSON::Any?) : String?
      str = val.try(&.as_s?)
      str unless str.nil? || str.empty?
    end

    private def self.valid_member_name?(name : String) : Bool
      return true if extension_member?(name)
      MEMBER_NAME_REGEX.matches?(name)
    end

    private def self.extension_member?(name : String) : Bool
      colon = name.index(':')
      !colon.nil? && colon > 0 && colon < name.size - 1
    end
  end
end
