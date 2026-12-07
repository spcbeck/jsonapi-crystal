require "./jsonapi/version"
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
  # Creates a lightweight `ResourceRef` for relationship linkage without loading the full target resource.
  def self.ref(type : String, id : String | Int, meta : Meta? = nil) : ResourceRef
    ResourceRef.new(type, id, meta)
  end

  # Serializes a `Resource`, collection, or `nil` into a JSON:API v1.1 `String`.
  def self.serialize(
    data : (Resource | Enumerable(Resource))?,
    includes : Enumerable(String)? = nil,
    fields : Hash(String, Array(String))? = nil,
    query : QueryParams? = nil,
    links : Links? = nil,
    meta : Meta? = nil,
    include_version : Bool = true,
  ) : String
    Serializer.serialize(
      data,
      includes: includes,
      fields: fields,
      query: query,
      links: links,
      meta: meta,
      include_version: include_version,
    )
  end

  # Streams a JSON:API v1.1 document directly to `io`.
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
    Serializer.serialize(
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

  # Parses and validates an incoming JSON:API request body.
  def self.deserialize(
    body : String | IO,
    expected_type : String? = nil,
    require_id : Bool = false,
  ) : ResourceInput
    Deserializer.parse(body, expected_type: expected_type, require_id: require_id)
  end

  # Parses JSON:API query parameters from an `HTTP::Request`, `URI::Params`, or query string.
  def self.parse_query(source : HTTP::Request) : QueryParams
    QueryParams.from_request(source)
  end

  # :ditto:
  def self.parse_query(source : URI::Params | String?) : QueryParams
    QueryParams.parse(source)
  end

  # Writes a JSON:API response document with `application/vnd.api+json` directly to `context.response`.
  def self.render(
    context : HTTP::Server::Context,
    data : (Resource | Enumerable(Resource))?,
    status : HTTP::Status = HTTP::Status::OK,
    includes : Enumerable(String)? = nil,
    fields : Hash(String, Array(String))? = nil,
    query : QueryParams? = nil,
    links : Links? = nil,
    meta : Meta? = nil,
    include_version : Bool = true,
  ) : Nil
    context.response.status = status
    context.response.content_type = MEDIA_TYPE
    Serializer.serialize(
      context.response,
      data,
      includes: includes,
      fields: fields,
      query: query,
      links: links,
      meta: meta,
      include_version: include_version,
    )
  end

  # Writes a `JSONAPI::Error` exception as a JSON:API error response document.
  def self.render_error(
    context : HTTP::Server::Context,
    error : JSONAPI::Error,
    include_version : Bool = true,
  ) : Nil
    render_errors(context, error.errors, error.http_status, include_version: include_version)
  end

  # Writes one or more `ErrorObject`s as a JSON:API error response document.
  def self.render_errors(
    context : HTTP::Server::Context,
    errors : Array(ErrorObject),
    status : HTTP::Status = HTTP::Status::BAD_REQUEST,
    include_version : Bool = true,
    links : Links? = nil,
    meta : Meta? = nil,
  ) : Nil
    context.response.status = status
    context.response.content_type = MEDIA_TYPE
    ErrorDocument.new(errors, include_version: include_version, links: links, meta: meta).to_json(context.response)
  end
end
