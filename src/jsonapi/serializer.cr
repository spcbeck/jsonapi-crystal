require "json"
require "./fast_writer"
require "./include_tree"
require "./links"
require "./query_params"
require "./resource"
require "./version"

module JSONAPI
  # Streaming JSON:API v1.1 serializer backed by `JSONAPI::FastWriter`.
  module Serializer
    def self.serialize(
      data : (Resource | Enumerable(Resource))?,
      includes : Enumerable(String)? = nil,
      fields : Hash(String, Array(String))? = nil,
      query : QueryParams? = nil,
      links : LinksInput? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : String
      String.build(512) do |io|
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
      links : LinksInput? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : Nil
      resolved_includes = includes || query.try(&.includes)
      resolved_fields = to_field_sets(fields || query.try(&.fields))
      include_tree = IncludeTree.parse(resolved_includes)
      collector = include_tree.empty? ? nil : IncludeCollector.new

      writer = FastWriter.new(io)
      writer.write_byte('{'.ord.to_u8)
      wrote = write_jsonapi_member(writer, jsonapi, include_version)
      writer.write_byte(','.ord.to_u8) if wrote
      write_primary_data(writer, data, resolved_fields, include_tree, collector)
      if collector && !collector.empty?
        write_included(writer, resolved_fields, collector)
      end
      write_envelope_extras(writer, links, meta)
      writer.write_byte('}'.ord.to_u8)
    end

    def self.serialize_meta(
      meta : Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue,
      links : LinksInput? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : String
      String.build(256) do |io|
        serialize_meta(io, meta, links: links, include_version: include_version, jsonapi: jsonapi)
      end
    end

    def self.serialize_meta(
      io : IO,
      meta : Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue,
      links : LinksInput? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : Nil
      writer = FastWriter.new(io)
      writer.write_byte('{'.ord.to_u8)
      wrote = write_jsonapi_member(writer, jsonapi, include_version)
      if links && !links.empty?
        writer.write_byte(','.ord.to_u8) if wrote
        writer.write_raw(%("links":))
        LinksWriter.write_fast(writer, links)
        wrote = true
      end
      writer.write_byte(','.ord.to_u8) if wrote
      writer.write_raw(%("meta":))
      writer.write_meta(meta)
      writer.write_byte('}'.ord.to_u8)
    end

    def self.serialize_linkage(
      data : (Resource | Enumerable(Resource))?,
      links : LinksInput? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : String
      String.build(256) do |io|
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
      links : LinksInput? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      include_version : Bool = true,
      jsonapi : JsonApiObject? = nil,
    ) : Nil
      writer = FastWriter.new(io)
      writer.write_byte('{'.ord.to_u8)
      wrote = write_jsonapi_member(writer, jsonapi, include_version)
      writer.write_byte(','.ord.to_u8) if wrote
      writer.write_raw(%("data":))
      case data
      when Nil
        writer.write_raw("null")
      when Resource
        RelationshipWriter.write_identifier(writer, data)
      else
        writer.write_byte('['.ord.to_u8)
        data.each_with_index do |item, idx|
          writer.write_byte(','.ord.to_u8) if idx > 0
          RelationshipWriter.write_identifier(writer, item)
        end
        writer.write_byte(']'.ord.to_u8)
      end
      write_envelope_extras(writer, links, meta)
      writer.write_byte('}'.ord.to_u8)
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
      writer : FastWriter,
      jsonapi : JsonApiObject?,
      include_version : Bool,
    ) : Bool
      if obj = jsonapi
        return false if obj.empty?
        writer.write_raw(%("jsonapi":))
        obj.write_fast(writer)
        true
      elsif include_version
        writer.write_raw(%("jsonapi":{"version":"#{SPEC_VERSION}"}))
        true
      else
        false
      end
    end

    private def self.write_envelope_extras(
      writer : FastWriter,
      links : LinksInput?,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)?,
    ) : Nil
      if links && !links.empty?
        writer.write_raw(%(,"links":))
        LinksWriter.write_fast(writer, links)
      end
      if meta && !empty_meta?(meta)
        writer.write_raw(%(,"meta":))
        writer.write_meta(meta)
      end
    end

    private def self.empty_meta?(meta) : Bool
      case meta
      when Hash, NamedTuple
        meta.empty?
      when JSON::Any
        (hash = meta.as_h?) ? hash.empty? : false
      else
        false
      end
    end

    private def self.write_primary_data(
      writer : FastWriter,
      data : (Resource | Enumerable(Resource))?,
      fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
      include_tree : IncludeTree,
      collector : IncludeCollector?,
    ) : Nil
      writer.write_raw(%("data":))
      case data
      when Nil
        writer.write_raw("null")
      when Resource
        collector.try(&.mark_primary(data))
        data.write_jsonapi_resource(writer, fields, include_tree, collector)
      else
        writer.write_byte('['.ord.to_u8)
        data.each_with_index do |resource, idx|
          writer.write_byte(','.ord.to_u8) if idx > 0
          collector.try(&.mark_primary(resource))
          resource.write_jsonapi_resource(writer, fields, include_tree, collector)
        end
        writer.write_byte(']'.ord.to_u8)
      end
    end

    private def self.write_included(
      writer : FastWriter,
      fields : (Hash(String, Array(String)) | Hash(String, Set(String)))?,
      collector : IncludeCollector,
    ) : Nil
      writer.write_raw(%(,"included":[))
      idx = 0
      collector.drain do |resource, subtree|
        writer.write_byte(','.ord.to_u8) if idx > 0
        resource.write_jsonapi_resource(writer, fields, subtree, collector)
        idx += 1
      end
      writer.write_byte(']'.ord.to_u8)
    end
  end
end
