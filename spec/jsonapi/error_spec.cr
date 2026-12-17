require "../spec_helper"

describe JSONAPI::ErrorDocument do
  it "serializes ErrorObject fields, ErrorSource, links, and meta per JSON:API v1.1" do
    error = JSONAPI::ErrorObject.new(
      id: "err-1",
      status: HTTP::Status::UNPROCESSABLE_ENTITY,
      code: "validation_failed",
      title: "Invalid Attribute",
      detail: "Title must be at least 3 characters.",
      source: JSONAPI::ErrorSource.new(pointer: "/data/attributes/title"),
      links: {"about" => JSONAPI::LinkObject.new(href: "https://api.example.com/docs/errors#validation", title: "Validation Docs")} of String => JSONAPI::Link,
      meta: {"field" => JSON::Any.new("title")},
    )

    doc = JSON.parse(JSONAPI::ErrorDocument.new([error]).to_json)
    doc["jsonapi"]["version"].as_s.should eq("1.1")

    serialized = doc["errors"][0]
    serialized["id"].as_s.should eq("err-1")
    serialized["status"].as_s.should eq("422")
    serialized["code"].as_s.should eq("validation_failed")
    serialized["title"].as_s.should eq("Invalid Attribute")
    serialized["detail"].as_s.should eq("Title must be at least 3 characters.")
    serialized["source"]["pointer"].as_s.should eq("/data/attributes/title")
    serialized["links"]["about"]["href"].as_s.should eq("https://api.example.com/docs/errors#validation")
    serialized["meta"]["field"].as_s.should eq("title")

    plain_err = JSONAPI::ErrorObject.new(
      status: 400,
      title: "Bad Request",
      links: {"about" => "https://api.example.com/errors/400"},
      meta: JSONAPI.meta(request_id: "req-1"),
    )
    plain_doc = JSON.parse(
      JSONAPI::ErrorDocument.new(
        [plain_err],
        links: {"self" => "/api/articles"},
        meta: JSONAPI.meta(count: 1),
      ).to_json
    )
    plain_doc["links"]["self"].as_s.should eq("/api/articles")
    plain_doc["meta"]["count"].as_i.should eq(1)
    plain_doc["errors"][0]["links"]["about"].as_s.should eq("https://api.example.com/errors/400")
    plain_doc["errors"][0]["meta"]["request_id"].as_s.should eq("req-1")
  end

  it "derives http_status from ErrorObject#status when omitted and supports convenience constructors" do
    derived = JSONAPI::Error.new(JSONAPI::ErrorObject.new(status: HTTP::Status::NOT_FOUND, title: "Missing"))
    derived.http_status.should eq(HTTP::Status::NOT_FOUND)

    unset_status = JSONAPI::Error.new(JSONAPI::ErrorObject.new(title: "Oops"))
    unset_status.http_status.should eq(HTTP::Status::BAD_REQUEST)

    invalid_status = JSONAPI::Error.new(JSONAPI::ErrorObject.new(status: "not-a-code", title: "Oops"))
    invalid_status.http_status.should eq(HTTP::Status::BAD_REQUEST)

    overridden = JSONAPI::Error.new(
      JSONAPI::ErrorObject.new(status: "404", title: "Missing"),
      http_status: HTTP::Status::GONE,
    )
    overridden.http_status.should eq(HTTP::Status::GONE)

    cases = [
      {JSONAPI::Error.not_found("Article missing"), HTTP::Status::NOT_FOUND, "not_found", "Not Found"},
      {JSONAPI::Error.unauthorized("Login required"), HTTP::Status::UNAUTHORIZED, "unauthorized", "Unauthorized"},
      {JSONAPI::Error.forbidden("Access denied"), HTTP::Status::FORBIDDEN, "forbidden", "Forbidden"},
      {JSONAPI::Error.conflict("Email taken"), HTTP::Status::CONFLICT, "conflict", "Conflict"},
      {JSONAPI::Error.unprocessable("Title too short"), HTTP::Status::UNPROCESSABLE_ENTITY, "unprocessable_entity", "Unprocessable Entity"},
      {JSONAPI::Error.too_many_requests("Slow down"), HTTP::Status::TOO_MANY_REQUESTS, "too_many_requests", "Too Many Requests"},
      {JSONAPI::Error.internal_error("Unexpected failure"), HTTP::Status::INTERNAL_SERVER_ERROR, "internal_server_error", "Internal Server Error"},
    ]

    cases.each do |err, expected_status, expected_code, expected_title|
      err.http_status.should eq(expected_status)
      obj = err.errors[0]
      obj.status.should eq(expected_status.code.to_s)
      obj.code.should eq(expected_code)
      obj.title.should eq(expected_title)
    end

    custom = JSONAPI::Error.unprocessable(
      detail: "Invalid email format",
      code: "invalid_email",
      title: "Validation Failed",
      pointer: "/data/attributes/email",
      parameter: "email",
      header: "X-Custom",
      meta: {field: "email", retryable: false},
      id: "err-42",
    )
    obj = custom.errors[0]
    obj.id.should eq("err-42")
    obj.code.should eq("invalid_email")
    obj.title.should eq("Validation Failed")
    obj.detail.should eq("Invalid email format")
    obj.source.try(&.pointer).should eq("/data/attributes/email")
    obj.source.try(&.parameter).should eq("email")
    obj.source.try(&.header).should eq("X-Custom")
    obj.meta.try(&.["field"].as_s).should eq("email")
    obj.meta.try(&.["retryable"].as_bool).should be_false
  end
end
