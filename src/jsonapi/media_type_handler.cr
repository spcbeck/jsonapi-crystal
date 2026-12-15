require "http"
require "./error"
require "./version"

module JSONAPI
  # `HTTP::Handler` enforcing JSON:API v1.1 §6.2 `Content-Type` (`415`) and `Accept` (`406`)
  # content negotiation rules, and setting `Content-Type: application/vnd.api+json` on responses.
  class MediaTypeHandler
    include HTTP::Handler

    ALLOWED_PARAMETERS = Set{"ext", "profile"}
    BODY_METHODS       = Set{"POST", "PATCH", "PUT", "DELETE"}

    # Path prefix guarded by JSON:API content negotiation (defaults to `"/api"`).
    getter prefix : String

    # Whether responses automatically receive `Content-Type: application/vnd.api+json`. Defaults to `true`.
    getter? set_response_content_type : Bool

    def initialize(
      @prefix : String = "/api",
      @set_response_content_type : Bool = true,
    )
    end

    def call(context : HTTP::Server::Context) : Nil
      unless matches_prefix?(context.request.path)
        call_next(context)
        return
      end

      if error_doc = validate_request_headers(context.request)
        write_error_response(context, error_doc.http_status, error_doc.to_document)
        return
      end

      if @set_response_content_type
        context.response.content_type = MEDIA_TYPE
      end

      call_next(context)
    end

    private def matches_prefix?(path : String) : Bool
      stripped = @prefix.strip.rstrip('/')
      return true if stripped.empty?
      path == stripped || path.starts_with?("#{stripped}/")
    end

    private def validate_request_headers(request : HTTP::Request) : JSONAPI::Error?
      if ct = request.headers["Content-Type"]?
        unless valid_jsonapi_media_type?(ct)
          return MediaTypeError.new
        end
      elsif expects_jsonapi_content_type?(request)
        return MediaTypeError.new
      end

      if accept = request.headers["Accept"]?
        NotAcceptableError.new unless acceptable?(accept)
      end
    end

    private def expects_jsonapi_content_type?(request : HTTP::Request) : Bool
      return false unless BODY_METHODS.includes?(request.method)
      return true if request.headers.has_key?("Transfer-Encoding")

      content_length = request.headers["Content-Length"]?.try(&.to_i64?)
      !content_length.nil? && content_length > 0
    end

    private def valid_jsonapi_media_type?(header : String) : Bool
      segments = header.split(';')
      media_type = segments[0].strip.downcase
      return false unless media_type == MEDIA_TYPE

      allowed_parameters_only?(segments, allow_q: false)
    end

    private def acceptable?(header : String) : Bool
      trimmed = header.strip
      return true if trimmed.empty?

      saw_jsonapi = false
      valid_jsonapi = false
      valid_wildcard = false

      trimmed.split(',') do |part|
        segments = part.split(';')
        range = segments[0].strip.downcase
        next if range.empty?

        qvalue = extract_qvalue(segments)
        if range == MEDIA_TYPE
          saw_jsonapi = true
          valid_jsonapi = true if qvalue > 0.0 && allowed_parameters_only?(segments, allow_q: true)
        elsif qvalue > 0.0 && wildcard_range?(range)
          valid_wildcard = true
        end
      end

      return valid_jsonapi if saw_jsonapi
      valid_wildcard
    end

    private def wildcard_range?(range : String) : Bool
      range == "*/*" || range == "application/*"
    end

    private def allowed_parameters_only?(segments : Array(String), allow_q : Bool = false) : Bool
      segments.each_with_index do |param, idx|
        next if idx == 0
        key = param.split('=', 2)[0].strip.downcase
        next if key.empty?
        next if (allow_q && key == "q") || ALLOWED_PARAMETERS.includes?(key)
        return false
      end
      true
    end

    private def extract_qvalue(segments : Array(String)) : Float64
      segments.each_with_index do |param, idx|
        next if idx == 0
        stripped = param.strip.downcase
        next unless stripped.starts_with?("q=")

        parsed = stripped[2..].to_f64?
        return parsed if parsed
      end
      1.0
    end

    private def write_error_response(
      context : HTTP::Server::Context,
      status : HTTP::Status,
      doc : ErrorDocument,
    ) : Nil
      buffer = IO::Memory.new(256)
      doc.to_json(buffer)
      response = context.response
      response.status = status
      response.content_type = MEDIA_TYPE
      response.content_length = buffer.bytesize
      response.write(buffer.to_slice)
    end
  end
end
