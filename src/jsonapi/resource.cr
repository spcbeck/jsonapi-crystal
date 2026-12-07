require "json"
require "./include_tree"
require "./links"

module JSONAPI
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

    macro included
      JSONAPI_ATTRS = [] of {String, String}
      JSONAPI_RELS  = [] of {String, String, Symbol}

      def jsonapi_id : String
        id.to_s
      end

      def jsonapi_links : JSONAPI::Links?
        nil
      end

      def jsonapi_meta : JSONAPI::Meta?
        nil
      end

      macro finished
        \{% unless @type.abstract? %}
          def write_jsonapi_attributes(json : JSON::Builder, allowed : Array(String)?) : Nil
            \{% for pair in JSONAPI_ATTRS %}
              \{% key = pair[0] %}
              \{% getter_name = pair[1] %}
              if allowed.nil? || allowed.includes?(\{{ key }})
                json.field(\{{ key }}) do
                  \{{ getter_name.id }}.to_json(json)
                end
              end
            \{% end %}
          end

          def has_jsonapi_attributes?(allowed : Array(String)?) : Bool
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
            allowed : Array(String)?,
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector,
          ) : Nil
            \{% for rel in JSONAPI_RELS %}
              \{% key = rel[0] %}
              \{% getter_name = rel[1] %}
              \{% kind = rel[2] %}
              \{% if kind == :one %}
                target = \{{ getter_name.id }}
                show_rel = allowed.nil? || allowed.includes?(\{{ key }})
                if show_rel
                  json.field(\{{ key }}) do
                    JSONAPI::RelationshipWriter.write_to_one(json, target)
                  end
                end
                if target && include_tree.includes?(\{{ key }})
                  collector.enqueue(target, include_tree.subtree(\{{ key }}))
                end
              \{% else %}
                targets = \{{ getter_name.id }}
                show_rel = allowed.nil? || allowed.includes?(\{{ key }})
                if show_rel
                  json.field(\{{ key }}) do
                    JSONAPI::RelationshipWriter.write_to_many(json, targets)
                  end
                end
                if targets && include_tree.includes?(\{{ key }})
                  sub = include_tree.subtree(\{{ key }})
                  targets.each { |item| collector.enqueue(item, sub) }
                end
              \{% end %}
            \{% end %}
          end

          def has_jsonapi_relationships?(allowed : Array(String)?) : Bool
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
            collector : JSONAPI::IncludeCollector,
          ) : Nil
            return if include_tree.empty?
            \{% for rel in JSONAPI_RELS %}
              \{% key = rel[0] %}
              \{% getter_name = rel[1] %}
              \{% kind = rel[2] %}
              if include_tree.includes?(\{{ key }})
                sub = include_tree.subtree(\{{ key }})
                \{% if kind == :one %}
                  if target = \{{ getter_name.id }}
                    collector.enqueue(target, sub)
                  end
                \{% else %}
                  if targets = \{{ getter_name.id }}
                    targets.each { |item| collector.enqueue(item, sub) }
                  end
                \{% end %}
              end
            \{% end %}
          end

          def write_jsonapi_resource(
            json : JSON::Builder,
            fields : Hash(String, Array(String))?,
            include_tree : JSONAPI::IncludeTree,
            collector : JSONAPI::IncludeCollector,
          ) : Nil
            type_name = jsonapi_type
            allowed = fields.try(&.[type_name]?)

            json.object do
              json.field("type", type_name)
              json.field("id", jsonapi_id)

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
        \{% end %}
      end
    end

    # Declares the JSON:API `type` string for this resource class.
    macro jsonapi_type(name)
      def jsonapi_type : String
        {{ name.id.stringify }}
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

    # Exposes one or more methods/properties as JSON:API `attributes`.
    macro jsonapi_attributes(*names)
      {% for name in names %}
        {% JSONAPI_ATTRS << {name.id.stringify, name.id.stringify} %}
      {% end %}
    end

    # Exposes a single attribute with an optional serialized `key` or value block.
    macro jsonapi_attribute(name, key = nil, &block)
      {% key_name = key ? key.id.stringify : name.id.stringify %}
      {% if block %}
        def _jsonapi_attr_{{ name.id }}
          {{ block.body }}
        end
        {% JSONAPI_ATTRS << {key_name, "_jsonapi_attr_#{name.id}"} %}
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

  # Lightweight resource identifier (`type` + `id` + optional `meta`) for emitting
  # JSON:API relationship linkage without loading or joining the target resource.
  #
  # When included in a relationship (`has_one` / `has_many`), it writes `{ "type": ..., "id": ... }`
  # linkage while `IncludeCollector` skips it from top-level `"included"` unless a full
  # `Resource` with the same `{type, id}` is also present.
  struct ResourceRef
    include Resource

    getter jsonapi_type : String
    getter jsonapi_id : String
    getter jsonapi_meta : Meta?

    def initialize(@jsonapi_type : String, id : String | Int, @jsonapi_meta : Meta? = nil)
      @jsonapi_id = id.to_s
    end

    def jsonapi_includable? : Bool
      false
    end
  end

  # :nodoc:
  module RelationshipWriter
    def self.write_to_one(json : JSON::Builder, target : Resource?) : Nil
      json.object do
        json.field("data") do
          if target
            write_identifier(json, target)
          else
            json.null
          end
        end
      end
    end

    def self.write_to_many(json : JSON::Builder, targets : Enumerable(Resource)?) : Nil
      json.object do
        json.field("data") do
          json.array do
            targets.try(&.each { |item| write_identifier(json, item) })
          end
        end
      end
    end

    private def self.write_identifier(json : JSON::Builder, target : Resource) : Nil
      json.object do
        json.field("type", target.jsonapi_type)
        json.field("id", target.jsonapi_id)
        if target.is_a?(ResourceRef)
          if meta = target.jsonapi_meta
            json.field("meta") { meta.to_json(json) } unless meta.empty?
          end
        end
      end
    end
  end
end
