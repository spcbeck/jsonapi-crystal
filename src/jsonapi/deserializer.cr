require "http"
require "json"
require "./error"

module JSONAPI
  # Parsed JSON:API resource identifier (`type` + `id`/`lid`) from relationship linkage.
  record ResourceIdentifier, type : String, id : String, lid : String? = nil

  # Parsed relationship entry from an incoming `POST`/`PATCH` document or linkage payload.
  struct RelationshipInput
    # Returns `true` for a to-one relationship, `false` for to-many.
    getter? single : Bool

    # Parsed identifier for to-one relationships.
    getter identifier : ResourceIdentifier?

    # Parsed identifiers for to-many relationships.
    getter identifiers : Array(ResourceIdentifier)

    def initialize(
      @single : Bool,
      @identifier : ResourceIdentifier? = nil,
      @identifiers : Array(ResourceIdentifier) = [] of ResourceIdentifier,
    )
    end

    def id : String?
      @identifier.try(&.id)
    end

    def ids : Array(String)
      @identifiers.map(&.id)
    end

    def lid : String?
      @identifier.try(&.lid)
    end
  end

  private class LazyAttributes
    def initialize(
      @raw : String? = nil,
      @parsed : Hash(String, JSON::Any)? = nil,
    )
    end

    def to_hash : Hash(String, JSON::Any)
      if cached = @parsed
        return cached
      end

      result = if raw = @raw
                 JSON.parse(raw).as_h
               else
                 Hash(String, JSON::Any).new
               end
      @parsed = result
      result
    end
  end

  # Validated input resource extracted from an incoming JSON:API request body.
  struct ResourceInput
    # Incoming resource `type` string.
    getter type : String

    # Incoming resource `id` string, if supplied.
    getter id : String?

    # Incoming v1.1 local identifier (`lid`), if supplied.
    getter lid : String?

    # Parsed incoming relationships keyed by relationship name.
    getter relationships : Hash(String, RelationshipInput)

    # Raw JSON object slice captured for `"attributes"` during single-pass pull parsing.
    getter raw_attributes : String?

    @attributes_store : LazyAttributes

    def initialize(
      @type : String,
      @id : String? = nil,
      attributes : Hash(String, JSON::Any) = Hash(String, JSON::Any).new,
      @relationships : Hash(String, RelationshipInput) = Hash(String, RelationshipInput).new,
      @lid : String? = nil,
      @raw_attributes : String? = nil,
    )
      initial_hash = @raw_attributes && attributes.empty? ? nil : attributes
      @attributes_store = LazyAttributes.new(raw: @raw_attributes, parsed: initial_hash)
    end

    # Returns parsed `attributes` hash (lazily parsed on demand when streaming).
    def attributes : Hash(String, JSON::Any)
      @attributes_store.to_hash
    end

    def attribute?(name : String) : JSON::Any?
      attributes[name]?
    end

    def attribute(name : String) : JSON::Any
      attributes[name]? || raise DeserializationError.new(
        "Missing required attribute '#{name}'",
        pointer: "/data/attributes/#{name}",
        code: "missing_attribute",
        title: "Missing Attribute",
      )
    end

    def relationship_id(name : String) : String?
      @relationships[name]?.try(&.id)
    end

    def relationship_ids(name : String) : Array(String)
      @relationships[name]?.try(&.ids) || [] of String
    end

    # Maps `#attributes` directly from raw JSON into a `JSON::Serializable` struct or class
    # without intermediate `JSON::Any` allocation or double parsing.
    def attributes_as(klass : T.class) : T forall T
      source = @raw_attributes || @attributes_store.to_hash.to_json
      T.from_json(source)
    rescue ex : JSON::SerializableError
      pointer = if (attr = ex.attribute) && !attr.empty?
                  escaped = attr.gsub('~', "~0").gsub('/', "~1")
                  "/data/attributes/#{escaped}"
                else
                  "/data/attributes"
                end
      raise DeserializationError.new(
        ex.message || "Invalid attributes payload",
        pointer: pointer,
        http_status: HTTP::Status::UNPROCESSABLE_ENTITY,
        code: "invalid_attributes",
        title: "Invalid Attributes",
      )
    end
  end

  # Single-pass streaming validator and deserializer for JSON:API `POST`/`PATCH` payloads.
  module Deserializer
    private record ParsedResourceFields,
      type : String,
      id : String?,
      lid : String?,
      raw_attributes : String?,
      relationships : Hash(String, RelationshipInput)

    def self.parse(
      request : HTTP::Request,
      expected_type : String? = nil,
      require_id : Bool = false,
      expected_id : (String | Int)? = nil,
      require_attributes : Bool = false,
      max_body_bytes : Int64? = nil,
    ) : ResourceInput
      parse(
        read_request_body(request, max_body_bytes: max_body_bytes),
        expected_type: expected_type,
        require_id: require_id,
        expected_id: expected_id,
        require_attributes: require_attributes,
      )
    end

    def self.parse(
      body : String | IO,
      expected_type : String? = nil,
      require_id : Bool = false,
      expected_id : (String | Int)? = nil,
      require_attributes : Bool = false,
      max_body_bytes : Int64? = nil,
    ) : ResourceInput
      source = apply_body_limit(body, max_body_bytes)
      pull = JSON::PullParser.new(source)
      unless pull.kind.begin_object?
        raise DeserializationError.new("Top-level document must be a JSON object", pointer: "")
      end

      expected_id_str = expected_id.try(&.to_s)
      fields : ParsedResourceFields? = nil
      pull.read_object do |key|
        if key == "data"
          fields = read_primary_resource(
            pull,
            expected_type,
            require_id,
            expected_id_str,
            require_attributes,
          )
        else
          pull.skip
        end
      end

      if parsed = fields
        return ResourceInput.new(
          type: parsed.type,
          id: parsed.id,
          relationships: parsed.relationships,
          lid: parsed.lid,
          raw_attributes: parsed.raw_attributes,
        )
      end

      raise DeserializationError.new("Missing top-level 'data' member", pointer: "/data")
    rescue ex : JSON::ParseException
      raise DeserializationError.new(
        "Malformed JSON request body: #{ex.message}",
        code: "invalid_json",
        title: "Invalid JSON",
      )
    end

    # Parses a top-level relationship linkage document (`/relationships/*`) from an `HTTP::Request`.
    def self.parse_linkage(
      request : HTTP::Request,
      expected_type : String? = nil,
      max_body_bytes : Int64? = nil,
    ) : RelationshipInput
      parse_linkage(read_request_body(request, max_body_bytes: max_body_bytes), expected_type: expected_type)
    end

    # Parses a top-level relationship linkage document (`/relationships/*`).
    def self.parse_linkage(
      body : String | IO,
      expected_type : String? = nil,
      max_body_bytes : Int64? = nil,
    ) : RelationshipInput
      source = apply_body_limit(body, max_body_bytes)
      pull = JSON::PullParser.new(source)
      unless pull.kind.begin_object?
        raise DeserializationError.new("Top-level document must be a JSON object", pointer: "")
      end

      linkage : RelationshipInput? = nil
      pull.read_object do |key|
        if key == "data"
          linkage = read_linkage_value(pull, "/data", expected_type)
        else
          pull.skip
        end
      end

      linkage || raise DeserializationError.new("Missing top-level 'data' member", pointer: "/data")
    rescue ex : JSON::ParseException
      raise DeserializationError.new(
        "Malformed JSON request body: #{ex.message}",
        code: "invalid_json",
        title: "Invalid JSON",
      )
    end

    private BODY_READ_CHUNK_SIZE = 8192

    private def self.read_request_body(
      request : HTTP::Request,
      max_body_bytes : Int64? = nil,
    ) : String
      if limit = max_body_bytes
        validate_max_body_bytes!(limit)
        if content_length = request.headers["Content-Length"]?.try(&.strip.to_i64?)
          raise payload_too_large_error(limit) if content_length > limit
        end
      end

      body_io = request.body
      unless body_io
        raise DeserializationError.new(
          "Request body is required",
          code: "invalid_json",
          title: "Invalid JSON",
        )
      end

      raw = if limit = max_body_bytes
              read_io_bounded(body_io, limit)
            else
              body_io.gets_to_end
            end
      if raw.blank?
        raise DeserializationError.new(
          "Request body must not be blank",
          code: "invalid_json",
          title: "Invalid JSON",
        )
      end
      raw
    end

    private def self.apply_body_limit(body : String | IO, max_body_bytes : Int64?) : String | IO
      return body unless limit = max_body_bytes

      validate_max_body_bytes!(limit)
      if body.is_a?(String)
        raise payload_too_large_error(limit) if body.bytesize.to_i64 > limit
        body
      else
        read_io_bounded(body, limit)
      end
    end

    private def self.validate_max_body_bytes!(limit : Int64) : Nil
      raise ArgumentError.new("max_body_bytes must be non-negative") if limit < 0
    end

    private def self.read_io_bounded(io : IO, limit : Int64) : String
      output = IO::Memory.new
      buffer = Bytes.new(BODY_READ_CHUNK_SIZE)
      total = 0_i64

      loop do
        to_read = if total >= limit
                    1
                  else
                    remaining = limit - total
                    remaining < buffer.size ? remaining.to_i32 + 1 : buffer.size
                  end
        read_bytes = io.read(buffer[0, to_read])
        break if read_bytes == 0

        total += read_bytes
        raise payload_too_large_error(limit) if total > limit

        output.write(buffer[0, read_bytes])
      end

      output.to_s
    end

    private def self.payload_too_large_error(limit : Int64) : DeserializationError
      DeserializationError.new(
        "Request body exceeds maximum allowed size of #{limit} bytes",
        http_status: HTTP::Status::PAYLOAD_TOO_LARGE,
        code: "payload_too_large",
        title: "Payload Too Large",
      )
    end

    private def self.read_primary_resource(
      pull : JSON::PullParser,
      expected_type : String?,
      require_id : Bool,
      expected_id : String?,
      require_attributes : Bool,
    ) : ParsedResourceFields
      unless pull.kind.begin_object?
        raise DeserializationError.new("Top-level 'data' member must be a resource object", pointer: "/data")
      end

      type_val : String? = nil
      id_val : String? = nil
      lid_val : String? = nil
      raw_attributes : String? = nil
      relationships = Hash(String, RelationshipInput).new

      pull.read_object do |key|
        case key
        when "type"
          type_val = read_type_field(pull, expected_type)
        when "id"
          id_val = read_optional_identifier_field(pull, "/data/id", "id")
        when "lid"
          lid_val = read_optional_identifier_field(pull, "/data/lid", "lid")
        when "attributes"
          raw_attributes = read_raw_attributes(pull)
        when "relationships"
          relationships = read_relationships_map(pull)
        else
          pull.skip
        end
      end

      resolved_type = type_val || raise DeserializationError.new(
        "Resource 'type' must be a non-empty string",
        pointer: "/data/type",
      )
      validate_primary_id(id_val, require_id, expected_id)
      if require_attributes && raw_attributes.nil?
        raise DeserializationError.new(
          "Resource 'attributes' is required",
          pointer: "/data/attributes",
          code: "missing_attributes",
          title: "Missing Attributes",
        )
      end

      ParsedResourceFields.new(
        type: resolved_type,
        id: id_val,
        lid: lid_val,
        raw_attributes: raw_attributes,
        relationships: relationships,
      )
    end

    private def self.validate_primary_id(
      id_val : String?,
      require_id : Bool,
      expected_id : String?,
    ) : Nil
      if (require_id || expected_id) && id_val.nil?
        raise DeserializationError.new("Resource 'id' is required", pointer: "/data/id")
      end

      if expected_id && id_val != expected_id
        raise DeserializationError.new(
          "Expected resource id '#{expected_id}', got '#{id_val}'",
          pointer: "/data/id",
          http_status: HTTP::Status::CONFLICT,
          code: "id_mismatch",
          title: "Resource ID Mismatch",
        )
      end
    end

    private def self.read_type_field(pull : JSON::PullParser, expected_type : String?) : String
      unless pull.kind.string?
        raise DeserializationError.new("Resource 'type' must be a non-empty string", pointer: "/data/type")
      end

      type_val = pull.read_string
      if type_val.empty?
        raise DeserializationError.new("Resource 'type' must be a non-empty string", pointer: "/data/type")
      end

      if expected_type && type_val != expected_type
        raise DeserializationError.new(
          "Expected resource type '#{expected_type}', got '#{type_val}'",
          pointer: "/data/type",
          http_status: HTTP::Status::CONFLICT,
          code: "type_mismatch",
          title: "Resource Type Mismatch",
        )
      end

      type_val
    end

    private def self.read_optional_identifier_field(
      pull : JSON::PullParser,
      pointer : String,
      label : String,
    ) : String?
      if pull.kind.null?
        pull.read_null
        return
      end

      unless pull.kind.string?
        raise DeserializationError.new("Resource '#{label}' must be a non-empty string", pointer: pointer)
      end

      value = pull.read_string
      if value.empty?
        raise DeserializationError.new("Resource '#{label}' must be a non-empty string", pointer: pointer)
      end
      value
    end

    private def self.read_raw_attributes(pull : JSON::PullParser) : String?
      if pull.kind.null?
        pull.read_null
        return
      end

      unless pull.kind.begin_object?
        raise DeserializationError.new("Member 'attributes' must be an object", pointer: "/data/attributes")
      end

      pull.read_raw
    end

    private def self.read_relationships_map(pull : JSON::PullParser) : Hash(String, RelationshipInput)
      result = Hash(String, RelationshipInput).new
      if pull.kind.null?
        pull.read_null
        return result
      end

      unless pull.kind.begin_object?
        raise DeserializationError.new("Member 'relationships' must be an object", pointer: "/data/relationships")
      end

      pull.read_object do |name|
        result[name] = read_relationship(pull, name)
      end
      result
    end

    private def self.read_relationship(pull : JSON::PullParser, name : String) : RelationshipInput
      pointer = "/data/relationships/#{name}"
      unless pull.kind.begin_object?
        raise DeserializationError.new("Relationship '#{name}' must be an object", pointer: pointer)
      end

      linkage : RelationshipInput? = nil
      pull.read_object do |field|
        if field == "data"
          linkage = read_linkage_value(pull, "#{pointer}/data")
        else
          pull.skip
        end
      end

      linkage || raise DeserializationError.new(
        "Relationship '#{name}' must include 'data'",
        pointer: "#{pointer}/data",
      )
    end

    private def self.read_linkage_value(
      pull : JSON::PullParser,
      pointer : String,
      expected_type : String? = nil,
    ) : RelationshipInput
      if pull.kind.null?
        pull.read_null
        return RelationshipInput.new(single: true, identifier: nil)
      end

      if pull.kind.begin_array?
        identifiers = [] of ResourceIdentifier
        idx = 0
        pull.read_array do
          identifiers << read_identifier(pull, "#{pointer}/#{idx}", expected_type)
          idx += 1
        end
        return RelationshipInput.new(single: false, identifiers: identifiers)
      end

      RelationshipInput.new(single: true, identifier: read_identifier(pull, pointer, expected_type))
    end

    private def self.read_identifier(
      pull : JSON::PullParser,
      pointer : String,
      expected_type : String? = nil,
    ) : ResourceIdentifier
      unless pull.kind.begin_object?
        raise DeserializationError.new("Resource identifier must be an object", pointer: pointer)
      end

      type_val : String? = nil
      id_val : String? = nil
      lid_val : String? = nil

      pull.read_object do |key|
        case key
        when "type"
          type_val = read_identifier_type(pull, "#{pointer}/type", expected_type)
        when "id"
          id_val = read_identifier_scalar(pull, "#{pointer}/id", "id")
        when "lid"
          lid_val = read_identifier_scalar(pull, "#{pointer}/lid", "lid")
        else
          pull.skip
        end
      end

      resolved_type = type_val || raise DeserializationError.new(
        "Resource identifier 'type' must be a non-empty string",
        pointer: "#{pointer}/type",
      )
      if id_val.nil? && lid_val.nil?
        raise DeserializationError.new(
          "Resource identifier 'id' must be a non-empty string",
          pointer: "#{pointer}/id",
        )
      end

      ResourceIdentifier.new(resolved_type, id_val || "", lid_val)
    end

    private def self.read_identifier_type(
      pull : JSON::PullParser,
      pointer : String,
      expected_type : String?,
    ) : String
      unless pull.kind.string?
        raise DeserializationError.new("Resource identifier 'type' must be a non-empty string", pointer: pointer)
      end

      type_val = pull.read_string
      if type_val.empty?
        raise DeserializationError.new("Resource identifier 'type' must be a non-empty string", pointer: pointer)
      end

      if expected_type && type_val != expected_type
        raise DeserializationError.new(
          "Expected resource type '#{expected_type}', got '#{type_val}'",
          pointer: pointer,
          http_status: HTTP::Status::CONFLICT,
          code: "type_mismatch",
          title: "Resource Type Mismatch",
        )
      end

      type_val
    end

    private def self.read_identifier_scalar(
      pull : JSON::PullParser,
      pointer : String,
      label : String,
    ) : String?
      if pull.kind.null?
        pull.read_null
        return
      end

      unless pull.kind.string?
        raise DeserializationError.new("Resource identifier '#{label}' must be a non-empty string", pointer: pointer)
      end

      value = pull.read_string
      if value.empty?
        raise DeserializationError.new("Resource identifier '#{label}' must be a non-empty string", pointer: pointer)
      end
      value
    end
  end
end
