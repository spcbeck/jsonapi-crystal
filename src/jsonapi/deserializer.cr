require "json"
require "./error"

module JSONAPI
  # Parsed JSON:API resource identifier (`type` + `id`) from relationship linkage.
  record ResourceIdentifier, type : String, id : String

  # Parsed relationship entry from an incoming `POST`/`PATCH` document.
  struct RelationshipInput
    getter? single : Bool
    getter identifier : ResourceIdentifier?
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
  end

  # Validated input resource extracted from an incoming JSON:API request body.
  struct ResourceInput
    getter type : String
    getter id : String?
    getter attributes : Hash(String, JSON::Any)
    getter relationships : Hash(String, RelationshipInput)

    def initialize(
      @type : String,
      @id : String? = nil,
      @attributes : Hash(String, JSON::Any) = Hash(String, JSON::Any).new,
      @relationships : Hash(String, RelationshipInput) = Hash(String, RelationshipInput).new,
    )
    end

    def attribute?(name : String) : JSON::Any?
      @attributes[name]?
    end

    def attribute(name : String) : JSON::Any
      @attributes[name]? || raise DeserializationError.new(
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

    # Maps `#attributes` into a `JSON::Serializable` Crystal struct or class.
    def attributes_as(klass : T.class) : T forall T
      T.from_json(@attributes.to_json)
    rescue ex : JSON::SerializableError
      raise DeserializationError.new(
        ex.message || "Invalid attributes payload",
        pointer: "/data/attributes",
        http_status: HTTP::Status::UNPROCESSABLE_ENTITY,
        code: "invalid_attributes",
        title: "Invalid Attributes",
      )
    end
  end

  # Validates and deserializes incoming JSON:API `POST`/`PATCH` request documents.
  module Deserializer
    def self.parse(
      body : IO,
      expected_type : String? = nil,
      require_id : Bool = false,
    ) : ResourceInput
      parse(body.gets_to_end, expected_type: expected_type, require_id: require_id)
    end

    def self.parse(
      body : String,
      expected_type : String? = nil,
      require_id : Bool = false,
    ) : ResourceInput
      root = parse_json_object(body)
      data = extract_data_object(root)
      type_name = extract_type(data, expected_type)
      id_val = extract_id(data, require_id)
      attributes = extract_attributes(data)
      relationships = extract_relationships(data)

      ResourceInput.new(type_name, id_val, attributes, relationships)
    end

    private def self.parse_json_object(body : String) : Hash(String, JSON::Any)
      parsed = JSON.parse(body)
      obj = parsed.as_h?
      raise DeserializationError.new("Top-level document must be a JSON object", pointer: "") if obj.nil?
      obj
    rescue ex : JSON::ParseException
      raise DeserializationError.new(
        "Malformed JSON request body: #{ex.message}",
        code: "invalid_json",
        title: "Invalid JSON",
      )
    end

    private def self.extract_data_object(root : Hash(String, JSON::Any)) : Hash(String, JSON::Any)
      raw_data = root["data"]?
      if raw_data.nil?
        raise DeserializationError.new("Missing top-level 'data' member", pointer: "/data")
      end
      data_obj = raw_data.as_h?
      if data_obj.nil?
        raise DeserializationError.new("Top-level 'data' member must be a resource object", pointer: "/data")
      end
      data_obj
    end

    private def self.extract_type(data : Hash(String, JSON::Any), expected_type : String?) : String
      type_val = data["type"]?.try(&.as_s?)
      if type_val.nil? || type_val.empty?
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

    private def self.extract_id(data : Hash(String, JSON::Any), require_id : Bool) : String?
      raw_id = data["id"]?
      if raw_id.nil? || raw_id.raw.nil?
        if require_id
          raise DeserializationError.new("Resource 'id' is required", pointer: "/data/id")
        end
        return
      end

      id_str = raw_id.as_s?
      if id_str.nil? || id_str.empty?
        raise DeserializationError.new("Resource 'id' must be a non-empty string", pointer: "/data/id")
      end
      id_str
    end

    private def self.extract_attributes(data : Hash(String, JSON::Any)) : Hash(String, JSON::Any)
      raw_attrs = data["attributes"]?
      return Hash(String, JSON::Any).new if raw_attrs.nil? || raw_attrs.raw.nil?

      attrs = raw_attrs.as_h?
      if attrs.nil?
        raise DeserializationError.new("Member 'attributes' must be an object", pointer: "/data/attributes")
      end
      attrs
    end

    private def self.extract_relationships(data : Hash(String, JSON::Any)) : Hash(String, RelationshipInput)
      result = Hash(String, RelationshipInput).new
      raw_rels = data["relationships"]?
      return result if raw_rels.nil? || raw_rels.raw.nil?

      rels = raw_rels.as_h?
      if rels.nil?
        raise DeserializationError.new("Member 'relationships' must be an object", pointer: "/data/relationships")
      end

      rels.each do |name, rel_any|
        result[name] = parse_relationship(name, rel_any)
      end
      result
    end

    private def self.parse_relationship(name : String, rel_any : JSON::Any) : RelationshipInput
      pointer = "/data/relationships/#{name}"
      rel_obj = rel_any.as_h?
      if rel_obj.nil?
        raise DeserializationError.new("Relationship '#{name}' must be an object", pointer: pointer)
      end

      linkage = rel_obj["data"]?
      if linkage.nil?
        raise DeserializationError.new("Relationship '#{name}' must include 'data'", pointer: "#{pointer}/data")
      end

      if linkage.raw.nil?
        return RelationshipInput.new(single: true, identifier: nil)
      end

      if arr = linkage.as_a?
        identifiers = arr.map_with_index do |item, idx|
          parse_identifier(item, "#{pointer}/data/#{idx}")
        end
        return RelationshipInput.new(single: false, identifiers: identifiers)
      end

      RelationshipInput.new(single: true, identifier: parse_identifier(linkage, "#{pointer}/data"))
    end

    private def self.parse_identifier(any_val : JSON::Any, pointer : String) : ResourceIdentifier
      obj = any_val.as_h?
      raise DeserializationError.new("Resource identifier must be an object", pointer: pointer) if obj.nil?

      type_val = obj["type"]?.try(&.as_s?)
      if type_val.nil? || type_val.empty?
        raise DeserializationError.new("Resource identifier 'type' must be a non-empty string", pointer: "#{pointer}/type")
      end

      id_val = obj["id"]?.try(&.as_s?)
      if id_val.nil? || id_val.empty?
        raise DeserializationError.new("Resource identifier 'id' must be a non-empty string", pointer: "#{pointer}/id")
      end

      ResourceIdentifier.new(type_val, id_val)
    end
  end
end
