require "json"
require "./fast_writer"
require "./include_tree"
require "./links"

module JSONAPI
  # Represents an explicit JSON:API relationship object with optional `data`, `links`, and `meta`.
  #
  # Can be returned directly from `jsonapi_has_one` / `jsonapi_has_many` accessors or blocks
  # when a relationship needs custom `links` (`self`, `related`), `meta`, or links-only linkage.
  struct Relationship
    # Target resource or collection for this relationship (`nil` for empty or links/meta-only).
    getter data : (Resource | Enumerable(Resource))?

    # Whether to serialize `"data"` inside the relationship object.
    getter? include_data : Bool

    # Whether empty `"data"` serializes as `[]` (`true`) instead of `null` (`false`).
    getter? to_many : Bool

    # Optional relationship-level links (`"self"`, `"related"`, pagination links).
    getter links : Links?

    # Optional relationship-level meta object.
    getter meta : Meta?

    protected def initialize(
      @data : (Resource | Enumerable(Resource))?,
      @include_data : Bool,
      @to_many : Bool,
      links : LinksInput? = nil,
      @meta : Meta? = nil,
    )
      @links = LinksWriter.normalize(links)
    end

    def self.to_one(
      data : Resource?,
      links : LinksInput? = nil,
      meta : Meta? = nil,
    ) : self
      new(data: data, include_data: true, to_many: false, links: links, meta: meta)
    end

    def self.to_many(
      data : Enumerable(Resource)?,
      links : LinksInput? = nil,
      meta : Meta? = nil,
    ) : self
      new(data: data, include_data: true, to_many: true, links: links, meta: meta)
    end

    def self.links_only(links : LinksInput, meta : Meta? = nil) : self
      new(data: nil, include_data: false, to_many: false, links: links, meta: meta)
    end

    def self.meta_only(meta : Meta, links : LinksInput? = nil) : self
      new(data: nil, include_data: false, to_many: false, links: links, meta: meta)
    end
  end

  # Mixin providing a declarative DSL (`jsonapi_type`, `jsonapi_attributes`,
  # `jsonapi_has_one`, `jsonapi_has_many`) for JSON:API v1.1 resource serialization.
  module Resource
    abstract def jsonapi_type : String
    abstract def jsonapi_id : String

    # Returns `true` when this instance represents a full resource eligible for `included`
    # compound documents (overridden to `false` by `JSONAPI::ResourceRef`).
    def jsonapi_includable? : Bool
      true
    end

    # Optional JSON:API v1.1 local identifier (`lid`) for this resource.
    def jsonapi_lid : String?
      nil
    end

    def jsonapi_links : LinksInput?
      nil
    end

    def jsonapi_meta : Meta?
      nil
    end

    # Optional per-relationship `links` keyed by relationship name.
    def jsonapi_relationship_links(name : String) : LinksInput?
      nil
    end

    # Optional per-relationship `meta` keyed by relationship name.
    def jsonapi_relationship_meta(name : String) : Meta?
      nil
    end

    # Fallback streaming hook for custom `Resource` implementations without `macro finished`.
    def write_jsonapi_resource(
      writer : FastWriter,
      fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
      include_tree : IncludeTree,
      collector : IncludeCollector?,
    ) : Nil
      JSON.build(writer.io) do |json|
        write_jsonapi_resource(json, fields, include_tree, collector)
      end
    end

    # Traversal hook for nested includes on custom `Resource` implementations without `macro finished`.
    def enqueue_jsonapi_includes(
      include_tree : IncludeTree,
      collector : IncludeCollector?,
    ) : Nil
    end

    macro included
      JSONAPI_ATTRS = [] of {String, String}
      JSONAPI_RELS  = [] of {String, String, Symbol}

      def jsonapi_id : String
        id.to_s
      end

      macro finished
        \{% unless @type.abstract? %}
          def self.jsonapi_attribute_names : Array(String)
            \{% if JSONAPI_ATTRS.empty? %}
              [] of String
            \{% else %}
              [\{{ JSONAPI_ATTRS.map(&.[0]).splat }}]
            \{% end %}
          end

          def self.jsonapi_relationship_names : Array(String)
            \{% if JSONAPI_RELS.empty? %}
              [] of String
            \{% else %}
              [\{{ JSONAPI_RELS.map(&.[0]).splat }}]
            \{% end %}
          end

          def self.jsonapi_field_names : Array(String)
            \{% if JSONAPI_ATTRS.empty? && JSONAPI_RELS.empty? %}
              [] of String
            \{% else %}
              [\{{ (JSONAPI_ATTRS.map(&.[0]) + JSONAPI_RELS.map(&.[0])).splat }}]
            \{% end %}
          end

          def write_jsonapi_attributes(json : JSON::Builder, allowed : (Array(String) | Set(String))?) : Nil
            \{% for pair in JSONAPI_ATTRS %}
              \{% key = pair[0] %}
              \{% getter_name = pair[1] %}
              \{% has_exact = @type.has_method?(getter_name) || @type.ancestors.any?(&.has_method?(getter_name)) %}
              \{% pred_name = "#{getter_name.id}?" %}
              \{% has_pred = !getter_name.ends_with?("?") && (@type.has_method?(pred_name) || @type.ancestors.any?(&.has_method?(pred_name))) %}
              \{% call_name = (!has_exact && has_pred) ? pred_name : getter_name %}
              if allowed.nil? || allowed.includes?(\{{ key }})
                json.field(\{{ key }}) do
                  \{{ call_name.id }}.to_json(json)
                end
              end
            \{% end %}
          end

          def write_jsonapi_attributes(writer : JSONAPI::FastWriter, allowed : (Array(String) | Set(String))?) : Nil
            wrote_attr = false
            \{% for pair in JSONAPI_ATTRS %}
              \{% key = pair[0] %}
              \{% getter_name = pair[1] %}
              \{% has_exact = @type.has_method?(getter_name) || @type.ancestors.any?(&.has_method?(getter_name)) %}
              \{% pred_name = "#{getter_name.id}?" %}
              \{% has_pred = !getter_name.ends_with?("?") && (@type.has_method?(pred_name) || @type.ancestors.any?(&.has_method?(pred_name))) %}
              \{% call_name = (!has_exact && has_pred) ? pred_name : getter_name %}
              if allowed.nil? || allowed.includes?(\{{ key }})
                writer.write_byte(','.ord.to_u8) if wrote_attr
                writer.write_raw(\{{ "\"#{key.id}\":" }})
                writer.write_value(\{{ call_name.id }})
                wrote_attr = true
              end
            \{% end %}
          end

          def has_jsonapi_attributes?(allowed : (Array(String) | Set(String))?) : Bool
            \{% if JSONAPI_ATTRS.empty? %}
              false
            \{% else %}
              return true if allowed.nil?
              \{% for pair in JSONAPI_ATTRS %}
                return true if allowed.includes?(\{{ pair[0] }})
              \{% end %}
              false
            \{% end %}
          end

          def write_jsonapi_relationships(
            json : JSON::Builder,
            allowed : (Array(String) | Set(String))?,
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector?,
          ) : Nil
            \{% for rel in JSONAPI_RELS %}
              \{% key = rel[0] %}
              \{% getter_name = rel[1] %}
              \{% kind = rel[2] %}
              target = \{{ getter_name.id }}
              show_rel = allowed.nil? || allowed.includes?(\{{ key }})
              if show_rel
                rel_links = jsonapi_relationship_links(\{{ key }})
                rel_meta = jsonapi_relationship_meta(\{{ key }})
                json.field(\{{ key }}) do
                  \{% if kind == :one %}
                    JSONAPI::RelationshipWriter.write_to_one(json, target, rel_links, rel_meta)
                  \{% else %}
                    JSONAPI::RelationshipWriter.write_to_many(json, target, rel_links, rel_meta)
                  \{% end %}
                end
              end
              if collector && target && include_tree.includes?(\{{ key }})
                collector.enqueue_target(target, include_tree.subtree(\{{ key }}))
              end
            \{% end %}
          end

          def write_jsonapi_relationships(
            writer : JSONAPI::FastWriter,
            allowed : (Array(String) | Set(String))?,
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector?,
          ) : Nil
            wrote_rel = false
            \{% for rel in JSONAPI_RELS %}
              \{% key = rel[0] %}
              \{% getter_name = rel[1] %}
              \{% kind = rel[2] %}
              target = \{{ getter_name.id }}
              show_rel = allowed.nil? || allowed.includes?(\{{ key }})
              if show_rel
                writer.write_byte(','.ord.to_u8) if wrote_rel
                writer.write_raw(\{{ "\"#{key.id}\":" }})
                rel_links = jsonapi_relationship_links(\{{ key }})
                rel_meta = jsonapi_relationship_meta(\{{ key }})
                \{% if kind == :one %}
                  JSONAPI::RelationshipWriter.write_to_one(writer, target, rel_links, rel_meta)
                \{% else %}
                  JSONAPI::RelationshipWriter.write_to_many(writer, target, rel_links, rel_meta)
                \{% end %}
                wrote_rel = true
              end
              if collector && target && include_tree.includes?(\{{ key }})
                collector.enqueue_target(target, include_tree.subtree(\{{ key }}))
              end
            \{% end %}
          end

          def has_jsonapi_relationships?(allowed : (Array(String) | Set(String))?) : Bool
            \{% if JSONAPI_RELS.empty? %}
              false
            \{% else %}
              return true if allowed.nil?
              \{% for rel in JSONAPI_RELS %}
                return true if allowed.includes?(\{{ rel[0] }})
              \{% end %}
              false
            \{% end %}
          end

          def enqueue_jsonapi_includes(
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector?,
          ) : Nil
            return if collector.nil? || include_tree.empty?
            \{% for rel in JSONAPI_RELS %}
              \{% key = rel[0] %}
              \{% getter_name = rel[1] %}
              if include_tree.includes?(\{{ key }})
                sub = include_tree.subtree(\{{ key }})
                if target = \{{ getter_name.id }}
                  collector.enqueue_target(target, sub)
                end
              end
            \{% end %}
          end

          def write_jsonapi_resource(
            json : JSON::Builder,
            fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector?,
          ) : Nil
            type_name = self.jsonapi_type
            allowed = fields.try(&.[type_name]?)
            rid = self.jsonapi_id
            lid = self.jsonapi_lid

            json.object do
              json.field("type", type_name)
              json.field("id", rid) if !rid.empty? || lid.nil? || lid.empty?
              json.field("lid", lid) if lid && !lid.empty?

              if has_jsonapi_attributes?(allowed)
                json.field("attributes") do
                  json.object { write_jsonapi_attributes(json, allowed) }
                end
              end

              if has_jsonapi_relationships?(allowed)
                json.field("relationships") do
                  json.object { write_jsonapi_relationships(json, allowed, include_tree, collector) }
                end
              else
                enqueue_jsonapi_includes(include_tree, collector)
              end

              if links = jsonapi_links
                json.field("links") { JSONAPI::LinksWriter.write(json, links) } unless links.empty?
              end

              if meta = jsonapi_meta
                json.field("meta") { meta.to_json(json) } unless meta.empty?
              end
            end
          end

          def write_jsonapi_resource(
            writer : JSONAPI::FastWriter,
            fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector?,
          ) : Nil
            type_name = self.jsonapi_type
            allowed = fields.try(&.[type_name]?)
            rid = self.jsonapi_id
            lid = self.jsonapi_lid

            writer.write_raw(%({"type":))
            writer.write_string(type_name)
            if !rid.empty? || lid.nil? || lid.empty?
              writer.write_raw(%(,"id":))
              writer.write_string(rid)
            end
            if lid && !lid.empty?
              writer.write_raw(%(,"lid":))
              writer.write_string(lid)
            end

            if has_jsonapi_attributes?(allowed)
              writer.write_raw(%(,"attributes":{))
              write_jsonapi_attributes(writer, allowed)
              writer.write_byte('}'.ord.to_u8)
            end

            if has_jsonapi_relationships?(allowed)
              writer.write_raw(%(,"relationships":{))
              write_jsonapi_relationships(writer, allowed, include_tree, collector)
              writer.write_byte('}'.ord.to_u8)
            else
              enqueue_jsonapi_includes(include_tree, collector)
            end

            if (links = jsonapi_links) && !links.empty?
              writer.write_raw(%(,"links":))
              JSONAPI::LinksWriter.write_fast(writer, links)
            end

            if (meta = jsonapi_meta) && !meta.empty?
              writer.write_raw(%(,"meta":))
              writer.write_meta(meta)
            end

            writer.write_byte('}'.ord.to_u8)
          end
        \{% end %}
      end
    end

    # Declares the JSON:API `type` string for this resource class.
    macro jsonapi_type(name)
      JSONAPI_TYPE = {{ name.id.stringify }}

      def self.jsonapi_type : String
        JSONAPI_TYPE
      end

      def jsonapi_type : String
        JSONAPI_TYPE
      end
    end

    # Customizes the JSON:API `id` accessor (defaults to `#id.to_s`).
    macro jsonapi_id(method_name = nil, &block)
      def jsonapi_id : String
        {% if block %}
          ({{ block.body }}).to_s
        {% elsif method_name %}
          {{ method_name.id }}.to_s
        {% else %}
          id.to_s
        {% end %}
      end
    end

    # Customizes the JSON:API v1.1 local identifier (`lid`) accessor (defaults to `nil`).
    macro jsonapi_lid(method_name = nil, &block)
      def jsonapi_lid : String?
        {% if block %}
          ({{ block.body }}).try(&.to_s)
        {% elsif method_name %}
          {{ method_name.id }}.try(&.to_s)
        {% else %}
          lid.try(&.to_s)
        {% end %}
      end
    end

    # Exposes one or more methods/properties as JSON:API `attributes`.
    macro jsonapi_attributes(*names)
      {% for name in names %}
        {% JSONAPI_ATTRS << {name.id.stringify, name.id.stringify} %}
      {% end %}
    end

    # Exposes a single attribute with an optional serialized `key`, `method`, or value block.
    macro jsonapi_attribute(name, key = nil, method = nil, &block)
      {% key_name = key ? key.id.stringify : name.id.stringify %}
      {% if block %}
        def _jsonapi_attr_{{ name.id }}
          {{ block.body }}
        end
        {% JSONAPI_ATTRS << {key_name, "_jsonapi_attr_#{name.id}"} %}
      {% elsif method %}
        {% JSONAPI_ATTRS << {key_name, method.id.stringify} %}
      {% else %}
        {% JSONAPI_ATTRS << {key_name, name.id.stringify} %}
      {% end %}
    end

    # Declares a to-one relationship (`has_one`).
    macro jsonapi_has_one(name, key = nil, &block)
      {% key_name = key ? key.id.stringify : name.id.stringify %}
      {% if block %}
        def _jsonapi_rel_{{ name.id }}
          {{ block.body }}
        end
        {% JSONAPI_RELS << {key_name, "_jsonapi_rel_#{name.id}", :one} %}
      {% else %}
        {% JSONAPI_RELS << {key_name, name.id.stringify, :one} %}
      {% end %}
    end

    # Declares a to-many relationship (`has_many`).
    macro jsonapi_has_many(name, key = nil, &block)
      {% key_name = key ? key.id.stringify : name.id.stringify %}
      {% if block %}
        def _jsonapi_rel_{{ name.id }}
          {{ block.body }}
        end
        {% JSONAPI_RELS << {key_name, "_jsonapi_rel_#{name.id}", :many} %}
      {% else %}
        {% JSONAPI_RELS << {key_name, name.id.stringify, :many} %}
      {% end %}
    end
  end

  # Lightweight resource identifier (`type` + `id`/`lid` + optional `meta`) for emitting
  # JSON:API relationship linkage without loading or joining the target resource.
  struct ResourceRef
    include Resource

    getter jsonapi_type : String
    getter jsonapi_id : String
    getter jsonapi_meta : Meta?
    getter jsonapi_lid : String?

    def initialize(
      @jsonapi_type : String,
      id : String | Int = "",
      @jsonapi_meta : Meta? = nil,
      @jsonapi_lid : String? = nil,
    )
      @jsonapi_id = id.to_s
    end

    def self.local(type : String, lid : String, meta : Meta? = nil) : self
      new(type, "", meta, lid)
    end

    def jsonapi_includable? : Bool
      false
    end
  end

  # :nodoc:
  module RelationshipWriter
    def self.write_to_one(
      json : JSON::Builder,
      target : (Resource | Relationship)?,
      links : LinksInput? = nil,
      meta : Meta? = nil,
    ) : Nil
      case target
      when Relationship
        write_relationship(json, target, links, meta)
      else
        write_envelope(json, links, meta) do
          json.field("data") do
            if target
              write_identifier(json, target)
            else
              json.null
            end
          end
        end
      end
    end

    def self.write_to_many(
      json : JSON::Builder,
      targets,
      links : LinksInput? = nil,
      meta : Meta? = nil,
    ) : Nil
      case targets
      when Relationship
        write_relationship(json, targets, links, meta)
      else
        write_envelope(json, links, meta) do
          json.field("data") do
            json.array do
              targets.try(&.each { |item| write_identifier(json, item) })
            end
          end
        end
      end
    end

    def self.write_relationship(
      json : JSON::Builder,
      rel : Relationship,
      extra_links : LinksInput? = nil,
      extra_meta : Meta? = nil,
    ) : Nil
      merged_links = rel.links || extra_links
      merged_meta = rel.meta || extra_meta

      write_envelope(json, merged_links, merged_meta) do
        if rel.include_data?
          write_relationship_data(json, rel.data, rel.to_many?)
        end
      end
    end

    def self.write_identifier(json : JSON::Builder, target : Resource) : Nil
      rid = target.jsonapi_id
      lid = target.jsonapi_lid

      json.object do
        json.field("type", target.jsonapi_type)
        json.field("id", rid) if !rid.empty? || lid.nil? || lid.empty?
        json.field("lid", lid) if lid && !lid.empty?
        if target.is_a?(ResourceRef)
          if meta = target.jsonapi_meta
            json.field("meta") { meta.to_json(json) } unless meta.empty?
          end
        end
      end
    end

    private def self.write_envelope(json : JSON::Builder, links : LinksInput?, meta : Meta?, &) : Nil
      json.object do
        if links
          json.field("links") { LinksWriter.write(json, links) } unless links.empty?
        end
        yield
        if meta
          json.field("meta") { meta.to_json(json) } unless meta.empty?
        end
      end
    end

    private def self.write_relationship_data(
      json : JSON::Builder,
      data : (Resource | Enumerable(Resource))?,
      to_many : Bool,
    ) : Nil
      json.field("data") do
        case data
        when Nil
          to_many ? json.array { } : json.null
        when Resource
          write_identifier(json, data)
        else
          json.array do
            data.each { |item| write_identifier(json, item) }
          end
        end
      end
    end

    def self.write_to_one(
      writer : FastWriter,
      target : (Resource | Relationship)?,
      links : LinksInput? = nil,
      meta : Meta? = nil,
    ) : Nil
      case target
      when Relationship
        write_relationship(writer, target, links, meta)
      else
        write_envelope(writer, links, meta) do
          writer.write_raw(%("data":))
          if target
            write_identifier(writer, target)
          else
            writer.write_raw("null")
          end
        end
      end
    end

    def self.write_to_many(
      writer : FastWriter,
      targets,
      links : LinksInput? = nil,
      meta : Meta? = nil,
    ) : Nil
      case targets
      when Relationship
        write_relationship(writer, targets, links, meta)
      else
        write_envelope(writer, links, meta) do
          writer.write_raw(%("data":[))
          if targets
            targets.each_with_index do |item, idx|
              writer.write_byte(','.ord.to_u8) if idx > 0
              write_identifier(writer, item)
            end
          end
          writer.write_byte(']'.ord.to_u8)
        end
      end
    end

    def self.write_relationship(
      writer : FastWriter,
      rel : Relationship,
      extra_links : LinksInput? = nil,
      extra_meta : Meta? = nil,
    ) : Nil
      merged_links = rel.links || extra_links
      merged_meta = rel.meta || extra_meta

      write_envelope(writer, merged_links, merged_meta, writes_body: rel.include_data?) do
        write_relationship_data(writer, rel.data, rel.to_many?)
      end
    end

    def self.write_identifier(writer : FastWriter, target : Resource) : Nil
      rid = target.jsonapi_id
      lid = target.jsonapi_lid

      writer.write_raw(%({"type":))
      writer.write_string(target.jsonapi_type)
      if !rid.empty? || lid.nil? || lid.empty?
        writer.write_raw(%(,"id":))
        writer.write_string(rid)
      end
      if lid && !lid.empty?
        writer.write_raw(%(,"lid":))
        writer.write_string(lid)
      end
      if target.is_a?(ResourceRef)
        if (meta = target.jsonapi_meta) && !meta.empty?
          writer.write_raw(%(,"meta":))
          writer.write_meta(meta)
        end
      end
      writer.write_byte('}'.ord.to_u8)
    end

    private def self.write_envelope(
      writer : FastWriter,
      links : LinksInput?,
      meta : Meta?,
      writes_body : Bool = true,
      &
    ) : Nil
      writer.write_byte('{'.ord.to_u8)
      wrote = false
      if links && !links.empty?
        writer.write_raw(%("links":))
        LinksWriter.write_fast(writer, links)
        wrote = true
      end
      if writes_body
        writer.write_byte(','.ord.to_u8) if wrote
        yield
        wrote = true
      end
      if meta && !meta.empty?
        writer.write_byte(','.ord.to_u8) if wrote
        writer.write_raw(%("meta":))
        writer.write_meta(meta)
      end
      writer.write_byte('}'.ord.to_u8)
    end

    private def self.write_relationship_data(
      writer : FastWriter,
      data : (Resource | Enumerable(Resource))?,
      to_many : Bool,
    ) : Nil
      writer.write_raw(%("data":))
      case data
      when Nil
        writer.write_raw(to_many ? "[]" : "null")
      when Resource
        write_identifier(writer, data)
      else
        writer.write_byte('['.ord.to_u8)
        data.each_with_index do |item, idx|
          writer.write_byte(','.ord.to_u8) if idx > 0
          write_identifier(writer, item)
        end
        writer.write_byte(']'.ord.to_u8)
      end
    end
  end
end
