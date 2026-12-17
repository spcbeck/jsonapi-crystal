require "../spec_helper"

private struct ArticlePayload
  include JSON::Serializable

  getter title : String
  getter status : String?
end

private struct TypedArticlePayload
  include JSON::Serializable

  getter title : String
  getter count : Int32
end

describe JSONAPI::Deserializer do
  it "parses valid resource attributes and to-one / to-many relationships" do
    body = <<-JSON
      {
        "data": {
          "type": "articles",
          "attributes": {
            "title": "Hello JSON:API",
            "status": "published"
          },
          "relationships": {
            "author": {
              "data": { "type": "people", "id": "9" }
            },
            "tags": {
              "data": [
                { "type": "tags", "id": "1" },
                { "type": "tags", "id": "2" }
              ]
            }
          }
        }
      }
      JSON

    input = JSONAPI.deserialize(body, expected_type: "articles")
    input.type.should eq("articles")
    input.id.should be_nil
    input.attribute("title").as_s.should eq("Hello JSON:API")
    input.relationship_id("author").should eq("9")
    input.relationship_ids("tags").should eq(["1", "2"])

    typed = input.attributes_as(ArticlePayload)
    typed.title.should eq("Hello JSON:API")
    typed.status.should eq("published")
  end

  it "returns 409 Conflict when expected_type mismatches" do
    err = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"photos"}}), expected_type: "articles")
    end
    err.http_status.should eq(HTTP::Status::CONFLICT)
    err.errors[0].source.try(&.pointer).should eq("/data/type")
  end

  it "validates malformed JSON, missing data/id, and invalid relationship linkage with JSON pointers" do
    expect_raises(JSONAPI::DeserializationError) { JSONAPI.deserialize("{bad json") }.http_status.should eq(HTTP::Status::BAD_REQUEST)

    missing_data = expect_raises(JSONAPI::DeserializationError) { JSONAPI.deserialize(%({"meta":{}})) }
    missing_data.errors[0].source.try(&.pointer).should eq("/data")

    missing_id = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles"}}), require_id: true)
    end
    missing_id.errors[0].source.try(&.pointer).should eq("/data/id")

    bad_rel = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles","relationships":{"author":{"data":{"type":""}}}}}))
    end
    bad_rel.errors[0].source.try(&.pointer).should eq("/data/relationships/author/data/type")

    bad_attrs = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles","attributes":{"status":"draft"}}}))
        .attributes_as(ArticlePayload)
    end
    bad_attrs.http_status.should eq(HTTP::Status::UNPROCESSABLE_ENTITY)
    bad_attrs.errors[0].source.try(&.pointer).should eq("/data/attributes/title")

    bad_type = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles","attributes":{"title":"ok","count":"bad"}}}))
        .attributes_as(TypedArticlePayload)
    end
    bad_type.http_status.should eq(HTTP::Status::UNPROCESSABLE_ENTITY)
    bad_type.errors[0].source.try(&.pointer).should eq("/data/attributes/count")
  end

  it "parses local lid identifiers, preserves raw_attributes for streaming attributes_as, and supports IO input" do
    body = <<-JSON
      {
        "data": {
          "type": "articles",
          "lid": "draft-1",
          "attributes": { "title": "Streamed", "status": "draft" },
          "relationships": {
            "author": { "data": { "type": "people", "lid": "local-person-1" } }
          }
        }
      }
      JSON

    input = JSONAPI.deserialize(IO::Memory.new(body), expected_type: "articles")
    input.lid.should eq("draft-1")
    input.raw_attributes.should_not be_nil
    input.relationships["author"].lid.should eq("local-person-1")

    typed = input.attributes_as(ArticlePayload)
    typed.title.should eq("Streamed")
    typed.status.should eq("draft")
    input.attribute("title").as_s.should eq("Streamed")
  end

  it "deserializes relationship-only linkage endpoints and validates expected_type" do
    to_many = JSONAPI.deserialize_linkage(
      %({"data":[{"type":"tags","id":"1"},{"type":"tags","lid":"tmp-2"}]}),
      expected_type: "tags",
    )
    to_many.single?.should be_false
    to_many.ids.should eq(["1", ""])
    to_many.identifiers[1].lid.should eq("tmp-2")

    cleared = JSONAPI.deserialize_linkage(%({"data":null}), expected_type: "people")
    cleared.single?.should be_true
    cleared.id.should be_nil

    conflict = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize_linkage(%({"data":{"type":"articles","id":"1"}}), expected_type: "tags")
    end
    conflict.http_status.should eq(HTTP::Status::CONFLICT)
    conflict.errors[0].source.try(&.pointer).should eq("/data/type")
  end

  it "validates expected_id on primary resource payloads" do
    ok_str = JSONAPI.deserialize(%({"data":{"type":"articles","id":"42"}}), expected_type: "articles", expected_id: "42")
    ok_str.id.should eq("42")

    ok_int = JSONAPI.deserialize(%({"data":{"type":"articles","id":"42"}}), expected_type: "articles", expected_id: 42)
    ok_int.id.should eq("42")

    mismatch = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles","id":"99"}}), expected_type: "articles", expected_id: 42)
    end
    mismatch.http_status.should eq(HTTP::Status::CONFLICT)
    mismatch.errors[0].code.should eq("id_mismatch")
    mismatch.errors[0].source.try(&.pointer).should eq("/data/id")

    missing = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles"}}), expected_type: "articles", expected_id: "42")
    end
    missing.http_status.should eq(HTTP::Status::BAD_REQUEST)
    missing.errors[0].source.try(&.pointer).should eq("/data/id")
  end

  it "enforces require_attributes when requested" do
    ok_default = JSONAPI.deserialize(%({"data":{"type":"articles"}}), expected_type: "articles")
    ok_default.attributes.should be_empty

    ok_empty_obj = JSONAPI.deserialize(
      %({"data":{"type":"articles","attributes":{}}}),
      expected_type: "articles",
      require_attributes: true,
    )
    ok_empty_obj.attributes.should be_empty

    missing_attrs = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles"}}), expected_type: "articles", require_attributes: true)
    end
    missing_attrs.http_status.should eq(HTTP::Status::BAD_REQUEST)
    missing_attrs.errors[0].code.should eq("missing_attributes")
    missing_attrs.errors[0].source.try(&.pointer).should eq("/data/attributes")

    null_attrs = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(%({"data":{"type":"articles","attributes":null}}), require_attributes: true)
    end
    null_attrs.errors[0].code.should eq("missing_attributes")
    null_attrs.errors[0].source.try(&.pointer).should eq("/data/attributes")
  end

  it "deserializes directly from HTTP::Request and handles missing or blank bodies cleanly" do
    req = HTTP::Request.new(
      "POST",
      "/api/articles",
      body: %({"data":{"type":"articles","attributes":{"title":"From Request"}}}),
    )
    input = JSONAPI.deserialize(req, expected_type: "articles", require_attributes: true)
    input.attributes_as(ArticlePayload).title.should eq("From Request")

    linkage_req = HTTP::Request.new(
      "PATCH",
      "/api/articles/1/relationships/author",
      body: %({"data":{"type":"people","id":"9"}}),
    )
    linkage = JSONAPI.deserialize_linkage(linkage_req, expected_type: "people")
    linkage.id.should eq("9")

    nil_body_req = HTTP::Request.new("POST", "/api/articles")
    nil_err = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(nil_body_req, expected_type: "articles")
    end
    nil_err.http_status.should eq(HTTP::Status::BAD_REQUEST)
    nil_err.errors[0].code.should eq("invalid_json")

    blank_body_req = HTTP::Request.new("POST", "/api/articles", body: "   \n  ")
    blank_err = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize(blank_body_req, expected_type: "articles")
    end
    blank_err.http_status.should eq(HTTP::Status::BAD_REQUEST)
    blank_err.errors[0].code.should eq("invalid_json")

    blank_linkage_req = HTTP::Request.new("PATCH", "/api/articles/1/relationships/tags", body: "")
    blank_linkage_err = expect_raises(JSONAPI::DeserializationError) do
      JSONAPI.deserialize_linkage(blank_linkage_req)
    end
    blank_linkage_err.errors[0].code.should eq("invalid_json")
  end
end
