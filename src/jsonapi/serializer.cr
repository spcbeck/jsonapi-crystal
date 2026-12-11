require "json"
require "./include_tree"
require "./links"
require "./query_params"
require "./resource"
require "./version"

module JSONAPI
  # Streaming JSON:API v1.1 serializer using `JSON::Builder`.
  module Serializer
    def self.serialize(
      data : (Resource | Enumerable(Resource))?,
      includes : Enumerable(String)? = nil,
      fields : Hash(String, Array(String))? = nil,
      query : QueryParams? = nil,
      links : Links? = nil,
      meta : Meta? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : String
      String.build do |io|
        serialize(
          io,
          data,
          includes: includes,
          fields: fields,
          query: query,
          links: links,
          meta: meta,
          include_version: include_version,
          jsonapi: jsonapi,
        )
      end
    end

    def self.serialize(
      io : IO,
      data : (Resource | Enumerable(Resource))?,
      includes : Enumerable(String)? = nil,
      fields : Hash(String, Array(String))? = nil,
      query : QueryParams? = nil,
      links : Links? = nil,
      meta : Meta? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : Nil
      resolved_includes = includes || query.try(&.includes)
      resolved_fields = to_field_sets(fields || query.try(&.fields))
      include_tree = IncludeTree.parse(resolved_includes)
      collector = IncludeCollector.new

      JSON.build(io) do |json|
        json.object do
          write_jsonapi_member(json, jsonapi, include_version)
          write_primary_data(json, data, resolved_fields, include_tree, collector)
          write_included(json, resolved_fields, collector) unless collector.empty?
          write_envelope_extras(json, links, meta)
        end
      end
    end

    def self.serialize_meta(
      meta : Meta,
      links : Links? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : String
      String.build do |io|
        serialize_meta(io, meta, links: links, include_version: include_version, jsonapi: jsonapi)
      end
    end

    def self.serialize_meta(
      io : IO,
      meta : Meta,
      links : Links? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : Nil
      JSON.build(io) do |json|
        json.object do
          write_jsonapi_member(json, jsonapi, include_version)
          if links
            json.field("links") { LinksWriter.write(json, links) } unless links.empty?
          end
          json.field("meta") { meta.to_json(json) }
        end
      end
    end

    def self.serialize_linkage(
      data : (Resource | Enumerable(Resource))?,
      links : Links? = nil,
      meta : Meta? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : String
      String.build do |io|
        serialize_linkage(
          io,
          data,
          links: links,
          meta: meta,
          include_version: include_version,
          jsonapi: jsonapi,
        )
      end
    end

    def self.serialize_linkage(
      io : IO,
      data : (Resource | Enumerable(Resource))?,
      links : Links? = nil,
      meta : Meta? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : Nil
      JSON.build(io) do |json|
        json.object do
          write_jsonapi_member(json, jsonapi, include_version)
          json.field("data") do
            case data
            when Nil
              json.null
            when Resource
              RelationshipWriter.write_identifier(json, data)
            else
              json.array do
                data.each { |item| RelationshipWriter.write_identifier(json, item) }
              end
            end
          end
          write_envelope_extras(json, links, meta)
        end
      end
    end

    private def self.to_field_sets(
      fields : Hash(String, Array(String))?,
    ) : (Hash(String, Array(String)) | Hash(String, Set(String)))?
      return if fields.nil? || fields.empty?
      return fields unless fields.each_value.any? { |names| names.size > 8 }

      result = Hash(String, Set(String)).new(initial_capacity: fields.size)
      fields.each do |type_name, names|
        result[type_name] = names.to_set
      end
      result
    end

    private def self.write_jsonapi_member(
      json : JSON::Builder,
      jsonapi : JsonApiObject?,
      include_version : Bool,
    ) : Nil
      if obj = jsonapi
        json.field("jsonapi") { obj.to_json(json) } unless obj.empty?
      elsif include_version
        json.field("jsonapi") do
          json.object { json.field("version", SPEC_VERSION) }
        end
      end
    end

    private def self.write_envelope_extras(
      json : JSON::Builder,
      links : Links?,
      meta : Meta?,
    ) : Nil
      if links
        json.field("links") { LinksWriter.write(json, links) } unless links.empty?
      end
      if meta
        json.field("meta") { meta.to_json(json) } unless meta.empty?
      end
    end

    private def self.write_primary_data(
      json : JSON::Builder,
      data : (Resource | Enumerable(Resource))?,
      fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
      include_tree : IncludeTree,
      collector : IncludeCollector,
    ) : Nil
      json.field("data") do
        case data
        when Nil
          json.null
        when Resource
          collector.mark_primary(data)
          data.write_jsonapi_resource(json, fields, include_tree, collector)
        else
          json.array do
            data.each do |resource|
              collector.mark_primary(resource)
              resource.write_jsonapi_resource(json, fields, include_tree, collector)
            end
          end
        end
      end
    end

    private def self.write_included(
      json : JSON::Builder,
      fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
      collector : IncludeCollector,
    ) : Nil
      json.field("included") do
        json.array do
          collector.drain do |resource, subtree|
            resource.write_jsonapi_resource(json, fields, subtree, collector)
          end
        end
      end
    end
  end
end
