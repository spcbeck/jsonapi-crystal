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
    result = Meta.new(initial_capacity: values.size)
    values.each do |key, value|
      result[key.to_s] = to_json_any(value)
    end
    result
  end

  # Builds a `JSONAPI::Meta` hash from a string-keyed `Hash`, wrapping values in `JSON::Any`.
  def self.meta(values : Hash(String, _)) : Meta
    result = Meta.new(initial_capacity: values.size)
    values.each do |key, value|
      result[key] = to_json_any(value)
    end
    result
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
    meta : Meta? = nil,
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
    meta : Meta? = nil,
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
    meta : Meta,
    links : LinksInput? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : String
    Serializer.serialize_meta(meta, links: links, include_version: include_version, jsonapi: jsonapi)
  end

  # Streams a meta-only JSON:API v1.1 document directly to `io`.
  def self.serialize_meta(
    io : IO,
    meta : Meta,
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
    meta : Meta? = nil,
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
    meta : Meta? = nil,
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
  ) : ResourceInput
    Deserializer.parse(
      body,
      expected_type: expected_type,
      require_id: require_id,
      expected_id: expected_id,
    )
  end

  # Parses and validates a top-level relationship linkage payload (`/relationships/*`).
  def self.deserialize_linkage(
    body : String | IO,
    expected_type : String? = nil,
  ) : RelationshipInput
    Deserializer.parse_linkage(body, expected_type: expected_type)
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
  # `Content-Length` to `context.response`.
  def self.render(
    context : HTTP::Server::Context,
    data : (Resource | Enumerable(Resource))?,
    status : HTTP::Status = HTTP::Status::OK,
    includes : Enumerable(String)? = nil,
    fields : Hash(String, Array(String))? = nil,
    query : QueryParams? = nil,
    links : LinksInput? = nil,
    meta : Meta? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    has_includes = !(includes.nil? || includes.empty?) || !(query.nil? || query.includes.empty?)
    cap = estimate_response_capacity(data, has_includes)
    write_jsonapi_response(context, status, cap) do |buffer|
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
    meta : Meta,
    status : HTTP::Status = HTTP::Status::OK,
    links : LinksInput? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    write_jsonapi_response(context, status) do |buffer|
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
    meta : Meta? = nil,
    include_version : Bool = true,
    jsonapi : JsonApiObject? = nil,
  ) : Nil
    write_jsonapi_response(context, status) do |buffer|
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
    meta : Meta? = nil,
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
    & : IO::Memory -> Nil
  ) : Nil
    buffer = IO::Memory.new(initial_capacity)
    yield buffer
    response = context.response
    response.status = status
    response.content_type = MEDIA_TYPE
    response.content_length = buffer.bytesize
    response.write(buffer.to_slice)
  end

  private def self.to_json_any(value : JSON::Any) : JSON::Any
    value
  end

  private def self.to_json_any(value : (Bool | String | Int64 | Float64)?) : JSON::Any
    JSON::Any.new(value)
  end

  private def self.to_json_any(value : Int) : JSON::Any
    JSON::Any.new(value.to_i64)
  end

  private def self.to_json_any(value : Float) : JSON::Any
    JSON::Any.new(value.to_f64)
  end

  private def self.to_json_any(value : Array) : JSON::Any
    items = Array(JSON::Any).new(value.size)
    value.each { |item| items << to_json_any(item) }
    JSON::Any.new(items)
  end

  private def self.to_json_any(value : Hash) : JSON::Any
    hash = Hash(String, JSON::Any).new(initial_capacity: value.size)
    value.each { |key, item| hash[key.to_s] = to_json_any(item) }
    JSON::Any.new(hash)
  end

  private def self.to_json_any(value : NamedTuple) : JSON::Any
    hash = Hash(String, JSON::Any).new(initial_capacity: value.size)
    value.each { |key, item| hash[key.to_s] = to_json_any(item) }
    JSON::Any.new(hash)
  end

  private def self.to_json_any(value) : JSON::Any
    JSON.parse(value.to_json)
  end
end
