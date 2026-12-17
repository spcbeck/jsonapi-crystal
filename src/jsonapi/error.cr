require "http"
require "json"
require "./links"
require "./version"

module JSONAPI
  # Identifies the request origin of an error (`pointer`, `parameter`, or `header`).
  struct ErrorSource
    # JSON Pointer (RFC 6901) to the offending entity in the request document (e.g. `"/data/attributes/title"`).
    getter pointer : String?

    # Query parameter name that caused the error (e.g. `"include"`).
    getter parameter : String?

    # HTTP request header name that caused the error (e.g. `"Content-Type"`).
    getter header : String?

    def initialize(
      @pointer : String? = nil,
      @parameter : String? = nil,
      @header : String? = nil,
    )
    end

    def empty? : Bool
      @pointer.nil? && @parameter.nil? && @header.nil?
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        if ptr = @pointer
          json.field("pointer", ptr)
        end
        if param = @parameter
          json.field("parameter", param)
        end
        if hdr = @header
          json.field("header", hdr)
        end
      end
    end
  end

  # Spec-compliant JSON:API v1.1 error object.
  struct ErrorObject
    # Unique identifier for this particular occurrence of the problem.
    getter id : String?

    # HTTP status code formatted as a string (e.g. `"422"`).
    getter status : String?

    # Application-specific error code.
    getter code : String?

    # Short, human-readable summary of the problem.
    getter title : String?

    # Human-readable explanation specific to this occurrence.
    getter detail : String?

    # Object referencing the source of the error (`pointer`, `parameter`, or `header`).
    getter source : ErrorSource?

    # Links relevant to this error (e.g. `"about"` or `"type"`).
    getter links : Links?

    # Non-standard meta information about this error.
    getter meta : Meta?

    def initialize(
      @id : String? = nil,
      status : (String | Int32 | HTTP::Status)? = nil,
      @code : String? = nil,
      @title : String? = nil,
      @detail : String? = nil,
      @source : ErrorSource? = nil,
      links : LinksInput? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
    )
      @links = LinksWriter.normalize(links)
      @meta = MetaNormalizer.normalize(meta)
      @status = case status
                when HTTP::Status then status.code.to_s
                when Int32        then status.to_s
                else                   status
                end
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        write_scalar_fields(json)
        write_structured_fields(json)
      end
    end

    private def write_scalar_fields(json : JSON::Builder) : Nil
      write_optional(json, "id", @id)
      write_optional(json, "status", @status)
      write_optional(json, "code", @code)
      write_optional(json, "title", @title)
      write_optional(json, "detail", @detail)
    end

    private def write_optional(json : JSON::Builder, key : String, value : String?) : Nil
      json.field(key, value) if value
    end

    private def write_structured_fields(json : JSON::Builder) : Nil
      if source = @source
        json.field("source") { source.to_json(json) } unless source.empty?
      end
      if links = @links
        json.field("links") { LinksWriter.write(json, links) } unless links.empty?
      end
      if meta = @meta
        json.field("meta") { meta.to_json(json) } unless meta.empty?
      end
    end
  end

  # Top-level JSON:API v1.1 error response document.
  struct ErrorDocument
    # List of `ErrorObject` entries serialized under top-level `"errors"`.
    getter errors : Array(ErrorObject)

    # Whether to include top-level `{"jsonapi":{"version":"1.1"}}` when `jsonapi` is `nil`.
    getter? include_version : Bool

    # Optional explicit top-level `jsonapi` implementation object.
    getter jsonapi : JsonApiObject?

    # Optional top-level links object.
    getter links : Links?

    # Optional top-level meta object.
    getter meta : Meta?

    def initialize(
      @errors : Array(ErrorObject),
      @include_version : Bool = true,
      links : LinksInput? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      @jsonapi : JsonApiObject? = nil,
    )
      @links = LinksWriter.normalize(links)
      @meta = MetaNormalizer.normalize(meta)
    end

    def to_json(json : JSON::Builder) : Nil
      json.object do
        if obj = @jsonapi
          json.field("jsonapi") { obj.to_json(json) } unless obj.empty?
        elsif @include_version
          json.field("jsonapi") do
            json.object { json.field("version", SPEC_VERSION) }
          end
        end
        json.field("errors") do
          json.array do
            @errors.each(&.to_json(json))
          end
        end
        if links = @links
          json.field("links") { LinksWriter.write(json, links) } unless links.empty?
        end
        if meta = @meta
          json.field("meta") { meta.to_json(json) } unless meta.empty?
        end
      end
    end

    def to_json(io : IO) : Nil
      JSON.build(io) { |builder| to_json(builder) }
    end

    def to_json : String
      String.build { |io| to_json(io) }
    end
  end

  # Base exception carrying structured JSON:API errors and an HTTP status code.
  class Error < Exception
    getter errors : Array(ErrorObject)
    getter http_status : HTTP::Status

    def initialize(
      @errors : Array(ErrorObject),
      @http_status : HTTP::Status = HTTP::Status::BAD_REQUEST,
      message : String? = nil,
    )
      super(message || @errors.first?.try { |err| err.detail || err.title } || "JSON:API error")
    end

    def initialize(
      error : ErrorObject,
      http_status : HTTP::Status? = nil,
    )
      resolved_status = http_status || Error.parse_http_status(error.status) || HTTP::Status::BAD_REQUEST
      initialize([error], resolved_status, error.detail || error.title)
    end

    def self.not_found(
      detail : String? = nil,
      code : String? = "not_found",
      title : String? = "Not Found",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::NOT_FOUND, detail, code, title, pointer, parameter, header, meta, id)
    end

    def self.unauthorized(
      detail : String? = nil,
      code : String? = "unauthorized",
      title : String? = "Unauthorized",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::UNAUTHORIZED, detail, code, title, pointer, parameter, header, meta, id)
    end

    def self.forbidden(
      detail : String? = nil,
      code : String? = "forbidden",
      title : String? = "Forbidden",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::FORBIDDEN, detail, code, title, pointer, parameter, header, meta, id)
    end

    def self.conflict(
      detail : String? = nil,
      code : String? = "conflict",
      title : String? = "Conflict",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::CONFLICT, detail, code, title, pointer, parameter, header, meta, id)
    end

    def self.unprocessable(
      detail : String? = nil,
      code : String? = "unprocessable_entity",
      title : String? = "Unprocessable Entity",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::UNPROCESSABLE_ENTITY, detail, code, title, pointer, parameter, header, meta, id)
    end

    def self.too_many_requests(
      detail : String? = nil,
      code : String? = "too_many_requests",
      title : String? = "Too Many Requests",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::TOO_MANY_REQUESTS, detail, code, title, pointer, parameter, header, meta, id)
    end

    def self.internal_error(
      detail : String? = nil,
      code : String? = "internal_server_error",
      title : String? = "Internal Server Error",
      pointer : String? = nil,
      parameter : String? = nil,
      header : String? = nil,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)? = nil,
      id : String? = nil,
    ) : self
      build(HTTP::Status::INTERNAL_SERVER_ERROR, detail, code, title, pointer, parameter, header, meta, id)
    end

    protected def self.parse_http_status(status : String?) : HTTP::Status?
      code = status.try(&.to_i32?)
      return unless code
      HTTP::Status.from_value?(code)
    end

    private def self.build(
      status : HTTP::Status,
      detail : String?,
      code : String?,
      title : String?,
      pointer : String?,
      parameter : String?,
      header : String?,
      meta : (Hash | NamedTuple | JSON::Serializable | JSON::Any | MetaValue)?,
      id : String?,
    ) : self
      source = if pointer || parameter || header
                 ErrorSource.new(pointer: pointer, parameter: parameter, header: header)
               end
      err = ErrorObject.new(
        id: id,
        status: status,
        code: code,
        title: title,
        detail: detail,
        source: source,
        meta: meta,
      )
      new([err], status, detail || title)
    end

    def to_document(include_version : Bool = true, jsonapi : JsonApiObject? = nil) : ErrorDocument
      ErrorDocument.new(@errors, include_version: include_version, jsonapi: jsonapi)
    end
  end

  # Raised when query parameter parsing or allowlist validation fails (`400 Bad Request`).
  class QueryParamError < Error
    def initialize(errors : Array(ErrorObject))
      super(errors, HTTP::Status::BAD_REQUEST)
    end

    def initialize(detail : String, parameter : String? = nil, code : String = "invalid_query_parameter")
      source = parameter ? ErrorSource.new(parameter: parameter) : nil
      err = ErrorObject.new(
        status: HTTP::Status::BAD_REQUEST,
        code: code,
        title: "Invalid Query Parameter",
        detail: detail,
        source: source,
      )
      super([err], HTTP::Status::BAD_REQUEST, detail)
    end
  end

  # Raised when request payload deserialization or schema validation fails (`400`, `409`, `422`).
  class DeserializationError < Error
    def initialize(
      detail : String,
      pointer : String? = nil,
      http_status : HTTP::Status = HTTP::Status::BAD_REQUEST,
      code : String = "invalid_payload",
      title : String = "Invalid Request Payload",
    )
      source = pointer ? ErrorSource.new(pointer: pointer) : nil
      err = ErrorObject.new(
        status: http_status,
        code: code,
        title: title,
        detail: detail,
        source: source,
      )
      super([err], http_status, detail)
    end
  end

  # Raised when a request `Content-Type` violates JSON:API v1.1 §6.2 (`415 Unsupported Media Type`).
  class MediaTypeError < Error
    def initialize(detail : String = "Content-Type must be #{MEDIA_TYPE} without unsupported parameters")
      err = ErrorObject.new(
        status: HTTP::Status::UNSUPPORTED_MEDIA_TYPE,
        code: "unsupported_media_type",
        title: "Unsupported Media Type",
        detail: detail,
        source: ErrorSource.new(header: "Content-Type"),
      )
      super([err], HTTP::Status::UNSUPPORTED_MEDIA_TYPE, detail)
    end
  end

  # Raised when an `Accept` header rejects `application/vnd.api+json` (`406 Not Acceptable`).
  class NotAcceptableError < Error
    def initialize(detail : String = "Accept header rejects #{MEDIA_TYPE}")
      err = ErrorObject.new(
        status: HTTP::Status::NOT_ACCEPTABLE,
        code: "not_acceptable",
        title: "Not Acceptable",
        detail: detail,
        source: ErrorSource.new(header: "Accept"),
      )
      super([err], HTTP::Status::NOT_ACCEPTABLE, detail)
    end
  end
end
