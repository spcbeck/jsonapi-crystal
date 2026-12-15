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
end
