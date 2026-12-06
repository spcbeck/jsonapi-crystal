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
    ) : Nil
      resolved_includes = includes || query.try(&.includes)
      resolved_fields = fields || query.try(&.fields)
      include_tree = IncludeTree.parse(resolved_includes)
      collector = IncludeCollector.new

      JSON.build(io) do |json|
        json.object do
          write_version(json) if include_version
          write_primary_data(json, data, resolved_fields, include_tree, collector)
          write_included(json, resolved_fields, collector) unless collector.empty?
          if links
            json.field("links") { LinksWriter.write(json, links) } unless links.empty?
          end
          if meta
            json.field("meta") { meta.to_json(json) } unless meta.empty?
          end
        end
      end
    end

    private def self.write_version(json : JSON::Builder) : Nil
      json.field("jsonapi") do
        json.object { json.field("version", SPEC_VERSION) }
      end
    end

    private def self.write_primary_data(
      json : JSON::Builder,
      data : (Resource | Enumerable(Resource))?,
      fields : Hash(String, Array(String))?,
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
      fields : Hash(String, Array(String))?,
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
