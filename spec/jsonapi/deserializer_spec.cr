require "../spec_helper"

private struct ArticlePayload
  include JSON::Serializable

  getter title : String
  getter status : String?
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
    bad_attrs.errors[0].source.try(&.pointer).should eq("/data/attributes")
  end
end
