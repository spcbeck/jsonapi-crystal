require "digest/sha256"
require "./jsonapi/version"
require "./jsonapi/fast_writer"
require "./jsonapi/links"
require "./jsonapi/error"
require "./jsonapi/query_params"
require "./jsonapi/include_tree"
require "./jsonapi/resource"
require "./jsonapi/serializer"
require "./jsonapi/deserializer"
require "./jsonapi/media_type_handler"

# Framework-agnostic JSON:API v1.1 (`application/vnd.api+json`) toolkit for Crystal.
module JSONAPI
  # Builds a `JSONAPI::Meta` hash from keyword arguments, wrapping values in `JSON::Any`.
  def self.meta(**values) : Meta
    MetaNormalizer.from_named_tuple(values)
  end

  # Builds a `JSONAPI::Meta` hash from a `Hash`, wrapping values in `JSON::Any`.
  def self.meta(values : Hash) : Meta
    MetaNormalizer.from_hash(values)
  end

  # Builds a `JSONAPI::Meta` hash from a `NamedTuple`, wrapping values in `JSON::Any`.
  def self.meta(values : NamedTuple) : Meta
    MetaNormalizer.from_named_tuple(values)
  end

  # Builds a `JSONAPI::Meta` hash from a `JSON::Serializable` or `MetaValue` object.
  def self.meta(value : JSON::Serializable | MetaValue) : Meta
    MetaNormalizer.from_serializable(value)
  end

  # Creates a lightweight `ResourceRef` for relationship linkage without loading the full target resource.
  def self.ref(
    type : String,
    id : String | Int,
    meta : Meta? = nil,
    lid : String? = nil,
  ) : ResourceRef
    ResourceRef.new(type, id, meta, lid)
  end

  # Creates a local-identifier `ResourceRef` (`type` + `lid`) for client-generated relationships.
  def self.local_ref(type : String, lid : String, meta : Meta? = nil) : ResourceRef
    ResourceRef.local(type, lid, meta)
  end

  # Serializes a `Resource`, collection, or `nil` into a JSON:API v1.1 `String`.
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
    Serializer.serialize(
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

  # Streams a JSON:API v1.1 document directly to `io`.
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
    Serializer.serialize(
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

  # Serializes a meta-only JSON:API v1.1 document (`meta`, without a `data` member).
  def self.serialize_meta(
    meta : Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue,
    links : LinksInput? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : String
    Serializer.serialize_meta(meta, links: links, include_version: include_version, jsonapi: jsonapi)
  end

  # Streams a meta-only JSON:API v1.1 document directly to `io`.
  def self.serialize_meta(
    io : IO,
    meta : Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue,
    links : LinksInput? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    Serializer.serialize_meta(io, meta, links: links, include_version: include_version, jsonapi: jsonapi)
  end

  # Serializes a top-level relationship linkage document for relationship endpoints.
  def self.serialize_linkage(
    data : (Resource | Enumerable(Resource))?,
    links : LinksInput? = nil,
    meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : String
    Serializer.serialize_linkage(
      data,
      links: links,
      meta: meta,
      include_version: include_version,
      jsonapi: jsonapi,
    )
  end

  # Streams a top-level relationship linkage document directly to `io`.
  def self.serialize_linkage(
    io : IO,
    data : (Resource | Enumerable(Resource))?,
    links : LinksInput? = nil,
    meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    Serializer.serialize_linkage(
      io,
      data,
      links: links,
      meta: meta,
      include_version: include_version,
      jsonapi: jsonapi,
    )
  end

  # Parses and validates an incoming JSON:API request body.
  def self.deserialize(
    body : String | IO,
    expected_type : String? = nil,
    require_id : Bool = false,
    expected_id : (String | Int)? = nil,
    require_attributes : Bool = false,
    max_body_bytes : Int64? = nil,
  ) : ResourceInput
    Deserializer.parse(
      body,
      expected_type: expected_type,
      require_id: require_id,
      expected_id: expected_id,
      require_attributes: require_attributes,
      max_body_bytes: max_body_bytes,
    )
  end

  # Parses and validates an incoming JSON:API request body from an `HTTP::Request`.
  def self.deserialize(
    request : HTTP::Request,
    expected_type : String? = nil,
    require_id : Bool = false,
    expected_id : (String | Int)? = nil,
    require_attributes : Bool = false,
    max_body_bytes : Int64? = nil,
  ) : ResourceInput
    Deserializer.parse(
      request,
      expected_type: expected_type,
      require_id: require_id,
      expected_id: expected_id,
      require_attributes: require_attributes,
      max_body_bytes: max_body_bytes,
    )
  end

  # Parses and validates a top-level relationship linkage payload (`/relationships/*`).
  def self.deserialize_linkage(
    body : String | IO,
    expected_type : String? = nil,
    max_body_bytes : Int64? = nil,
  ) : RelationshipInput
    Deserializer.parse_linkage(body, expected_type: expected_type, max_body_bytes: max_body_bytes)
  end

  # Parses and validates a top-level relationship linkage payload (`/relationships/*`) from an `HTTP::Request`.
  def self.deserialize_linkage(
    request : HTTP::Request,
    expected_type : String? = nil,
    max_body_bytes : Int64? = nil,
  ) : RelationshipInput
    Deserializer.parse_linkage(request, expected_type: expected_type, max_body_bytes: max_body_bytes)
  end

  # Parses JSON:API query parameters from an `HTTP::Request`, `URI::Params`, or query string.
  def self.parse_query(source : HTTP::Request) : QueryParams
    QueryParams.from_request(source)
  end

  # :ditto:
  def self.parse_query(source : URI::Params | String?) : QueryParams
    QueryParams.parse(source)
  end

  # Writes a JSON:API response document with `application/vnd.api+json` and explicit
  # `Content-Length` to `context.response`, with optional SHA-256 `ETag` / `304 Not Modified`.
  def self.render(
    context : HTTP::Server::Context,
    data : (Resource | Enumerable(Resource))?,
    status : HTTP::Status = HTTP::Status::OK,
    includes : Enumerable(String)? = nil,
    fields : Hash(String, Array(String))? = nil,
    query : QueryParams? = nil,
    links : LinksInput? = nil,
    meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
    etag : Bool = false,
  ) : Nil
    has_includes = !(includes.nil? || includes.empty?) || !(query.nil? || query.includes.empty?)
    cap = estimate_response_capacity(data, has_includes)
    write_jsonapi_response(context, status, cap, etag: etag) do |buffer|
      Serializer.serialize(
        buffer,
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

  # Writes a meta-only JSON:API response document directly to `context.response`.
  def self.render_meta(
    context : HTTP::Server::Context,
    meta : Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue,
    status : HTTP::Status = HTTP::Status::OK,
    links : LinksInput? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
    etag : Bool = false,
  ) : Nil
    write_jsonapi_response(context, status, etag: etag) do |buffer|
      Serializer.serialize_meta(
        buffer,
        meta,
        links: links,
        include_version: include_version,
        jsonapi: jsonapi,
      )
    end
  end

  # Writes a relationship linkage document directly to `context.response`.
  def self.render_linkage(
    context : HTTP::Server::Context,
    data : (Resource | Enumerable(Resource))?,
    status : HTTP::Status = HTTP::Status::OK,
    links : LinksInput? = nil,
    meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
    etag : Bool = false,
  ) : Nil
    write_jsonapi_response(context, status, etag: etag) do |buffer|
      Serializer.serialize_linkage(
        buffer,
        data,
        links: links,
        meta: meta,
        include_version: include_version,
        jsonapi: jsonapi,
      )
    end
  end

  # Writes a `JSONAPI::Error` exception as a JSON:API error response document.
  def self.render_error(
    context : HTTP::Server::Context,
    error : JSONAPI::Error,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    render_errors(
      context,
      error.errors,
      error.http_status,
      include_version: include_version,
      jsonapi: jsonapi,
    )
  end

  # Writes one or more `ErrorObject`s as a JSON:API error response document.
  def self.render_errors(
    context : HTTP::Server::Context,
    errors : Array(ErrorObject),
    status : HTTP::Status = HTTP::Status::BAD_REQUEST,
    include_version : Bool = true,
    links : LinksInput? = nil,
    meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    write_jsonapi_response(context, status) do |buffer|
      ErrorDocument.new(
        errors,
        include_version: include_version,
        links: links,
        meta: meta,
        jsonapi: jsonapi,
      ).to_json(buffer)
    end
  end

  private def self.estimate_response_capacity(
    data : (Resource | Enumerable(Resource))?,
    has_includes : Bool,
  ) : Int32
    if data.is_a?(Enumerable) && data.responds_to?(:size)
      per_item = has_includes ? 400 : 200
      Math.min(65_536, Math.max(512, data.size * per_item + 512))
    else
      1024
    end
  end

  private def self.write_jsonapi_response(
    context : HTTP::Server::Context,
    status : HTTP::Status,
    initial_capacity : Int32 = 512,
    etag : Bool = false,
    & : IO::Memory -> Nil
  ) : Nil
    buffer = IO::Memory.new(initial_capacity)
    yield buffer
    slice = buffer.to_slice
    response = context.response

    if etag
      tag = compute_etag(slice)
      response.headers["ETag"] = tag
      method = context.request.method
      if status.success? && (method == "GET" || method == "HEAD") && etag_matches?(context.request.headers["If-None-Match"]?, tag)
        response.status = HTTP::Status::NOT_MODIFIED
        response.headers.delete("Content-Length")
        return
      end
    end

    response.status = status
    response.content_type = MEDIA_TYPE
    response.content_length = slice.bytesize
    response.write(slice)
  end

  private def self.compute_etag(slice : Bytes) : String
    %("#{Digest::SHA256.hexdigest(slice)}")
  end

  private def self.etag_matches?(if_none_match : String?, etag : String) : Bool
    return false unless if_none_match

    if_none_match.split(',') do |part|
      candidate = part.strip
      next if candidate.empty?
      return true if candidate == "*"

      normalized = candidate.starts_with?("W/") ? candidate[2..].lstrip : candidate
      return true if normalized == etag
    end
    false
  end
end
