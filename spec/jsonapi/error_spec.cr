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
  end
end
