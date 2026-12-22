require "../spec_helper"
require "../../src/jsonapi/spec_helpers"

private record CustomTestResponse, status : HTTP::Status, headers : HTTP::Headers, body : String

private def build_response(
  body : String,
  status : HTTP::Status = HTTP::Status::OK,
  content_type : String? = JSONAPI::MEDIA_TYPE,
) : CustomTestResponse
  headers = HTTP::Headers.new
  headers["Content-Type"] = content_type if content_type
  CustomTestResponse.new(status, headers, body)
end

private def dispatch_api(
  handler : HTTP::Handler,
  method : String,
  path : String,
  headers : HTTP::Headers,
  body : String?,
) : HTTP::Client::Response
  dispatch_jsonapi(handler, method, path, headers: headers, body: body) do |ctx|
    query = JSONAPI.parse_query(ctx.request)
    query.validate!(
      allowed_includes: ["author"],
      allowed_sorts: ["title"],
      allowed_filters: ["status"],
      allowed_fields: {"articles" => ["title", "author"]},
      allowed_page_params: ["number", "size"],
      strict_params: true,
    )
    JSONAPI.render_meta(ctx, {ok: true})
  rescue ex : JSONAPI::Error
    JSONAPI.render_error(ctx, ex)
  end
end

describe JSONAPI::SpecHelpers do
  it "accepts valid single, collection, null-data, meta-only, error, 204, 304, lid, and linked documents" do
    single = build_response(
      %({"jsonapi":{"version":"1.1","ext":["https://example.test/ext"],"profile":["https://example.test/p"],"meta":{"build":1}},"data":{"type":"articles","id":"a1","attributes":{"title":"Hello"},"links":{"self":{"href":"https://example.test/a1","meta":{"primary":true}}}}}),
      content_type: %(#{JSONAPI::MEDIA_TYPE}; profile="https://example.test/p"),
    )
    JSONAPI::SpecHelpers.validate_response(single).should be_empty
    JSONAPI::SpecHelpers.assert_jsonapi_compliant!(single)

    collection = build_response(%({"data":[{"type":"articles","id":"a1"}],"meta":{"count":1}}))
    JSONAPI::SpecHelpers.validate_response(collection).should be_empty

    null_data = build_response(%({"data":null}))
    JSONAPI::SpecHelpers.validate_response(null_data).should be_empty

    meta_only = build_response(%({"meta":{"status":"ok"}}))
    JSONAPI::SpecHelpers.validate_response(meta_only).should be_empty

    error_doc = build_response(
      %({"errors":[{"status":"422","code":"invalid","title":"Bad","detail":"Fix title","source":{"pointer":"/data/attributes/title"}}]}),
      status: HTTP::Status::UNPROCESSABLE_ENTITY,
    )
    JSONAPI::SpecHelpers.validate_response(error_doc).should be_empty

    no_content = CustomTestResponse.new(HTTP::Status::NO_CONTENT, HTTP::Headers.new, "")
    JSONAPI::SpecHelpers.validate_response(no_content).should be_empty

    not_modified = CustomTestResponse.new(HTTP::Status::NOT_MODIFIED, HTTP::Headers.new, "")
    JSONAPI::SpecHelpers.validate_response(not_modified).should be_empty

    compound = build_response(<<-JSON)
      {
        "data": {
          "type": "articles",
          "id": "a1",
          "lid": "local-a1",
          "relationships": {
            "comments": {
              "data": [{"type": "comments", "id": "c1"}]
            },
            "draft-author": {
              "data": {"type": "people", "lid": "local-p1"}
            }
          }
        },
        "included": [
          {
            "type": "comments",
            "id": "c1",
            "attributes": {"body": "Nice"},
            "relationships": {
              "author": {"data": {"type": "people", "id": "p1"}}
            }
          },
          {
            "type": "people",
            "id": "p1",
            "attributes": {"name": "Ada"}
          }
        ]
      }
      JSON
    JSONAPI::SpecHelpers.assert_jsonapi_compliant!(compound, require_full_linkage: true)
    JSONAPI::SpecHelpers.assert_document_compliant!(compound.body, require_full_linkage: true)
  end

  it "validates documents produced by JSONAPI.serialize, serialize_meta, serialize_linkage, and ErrorDocument" do
    author = AuthorResource.new(9, "Ada", "Lovelace")
    comment = CommentResource.new(2, "First!", author)
    article = ArticleResource.new(1, "Analytical Engine", author: author, comments: [comment], self_link: "/api/articles/1")

    doc_json = JSONAPI.serialize(article, includes: ["author", "comments.author"])
    JSONAPI::SpecHelpers.assert_document_compliant!(doc_json, require_full_linkage: true)
    JSONAPI::SpecHelpers.assert_document_compliant!(JSON.parse(doc_json), require_full_linkage: true)

    meta_json = JSONAPI.serialize_meta(JSONAPI.meta(deleted: true))
    JSONAPI::SpecHelpers.assert_document_compliant!(meta_json)

    linkage_json = JSONAPI.serialize_linkage([JSONAPI.ref("tags", "1"), JSONAPI.local_ref("tags", "tmp-2")])
    JSONAPI::SpecHelpers.assert_document_compliant!(linkage_json, linkage: true)
    JSONAPI::SpecHelpers.validate_document(linkage_json).any?(&.includes?("data[1].id")).should be_true

    err_json = JSONAPI::Error.unprocessable("Bad title", pointer: "/data/attributes/title").to_document.to_json
    JSONAPI::SpecHelpers.assert_document_compliant!(err_json, expected_status: HTTP::Status::UNPROCESSABLE_ENTITY)

    http_res = dispatch_jsonapi(JSONAPI::MediaTypeHandler.new(prefix: "/api"), "GET", "/api/articles/1") do |ctx|
      JSONAPI.render(ctx, article, includes: ["author", "comments.author"])
    end
    JSONAPI::SpecHelpers.assert_jsonapi_compliant!(http_res, require_full_linkage: true)
  end

  it "rejects invalid media types, bodies, structures, duplicates, linkage, and error objects" do
    missing_ct = build_response(%({"data":null}), content_type: nil)
    JSONAPI::SpecHelpers.validate_response(missing_ct).any?(&.includes?("Missing Content-Type")).should be_true

    bad_ct = build_response(%({"data":null}), content_type: "application/json")
    JSONAPI::SpecHelpers.validate_response(bad_ct).any?(&.includes?("Invalid Content-Type")).should be_true

    bad_param = build_response(%({"data":null}), content_type: "#{JSONAPI::MEDIA_TYPE}; charset=utf-8")
    JSONAPI::SpecHelpers.validate_response(bad_param).any?(&.includes?("charset")).should be_true

    non_empty_204 = CustomTestResponse.new(HTTP::Status::NO_CONTENT, HTTP::Headers.new, "{}")
    JSONAPI::SpecHelpers.validate_response(non_empty_204).any?(&.includes?("empty body")).should be_true

    non_empty_304 = CustomTestResponse.new(HTTP::Status::NOT_MODIFIED, HTTP::Headers.new, "{}")
    JSONAPI::SpecHelpers.validate_response(non_empty_304).any?(&.includes?("empty body")).should be_true

    bad_json = build_response("not-json")
    JSONAPI::SpecHelpers.validate_response(bad_json).any?(&.includes?("valid JSON")).should be_true

    JSONAPI::SpecHelpers.validate_document("[]").any?(&.includes?("JSON object")).should be_true

    missing_top = build_response(%({"links":{}}))
    JSONAPI::SpecHelpers.validate_response(missing_top).any?(&.includes?("at least one")).should be_true

    coexist = build_response(%({"data":null,"errors":[{"status":"400"}]}), status: HTTP::Status::BAD_REQUEST)
    JSONAPI::SpecHelpers.validate_response(coexist).any?(&.includes?("must not coexist")).should be_true

    inc_no_data = build_response(%({"meta":{},"included":[]}))
    JSONAPI::SpecHelpers.validate_response(inc_no_data).any?(&.includes?("without 'data'")).should be_true

    bad_jsonapi = build_response(%({"jsonapi":{"version":11,"ext":"not-array","unknown":true},"meta":{}}))
    jsonapi_violations = JSONAPI::SpecHelpers.validate_response(bad_jsonapi)
    jsonapi_violations.any?(&.includes?("jsonapi.version")).should be_true
    jsonapi_violations.any?(&.includes?("jsonapi.ext")).should be_true
    jsonapi_violations.any?(&.includes?("jsonapi.unknown")).should be_true

    bad_id = build_response(%({"data":{"type":"articles","id":123}}))
    JSONAPI::SpecHelpers.validate_response(bad_id).any?(&.includes?("data.id")).should be_true

    attr_id = build_response(%({"data":{"type":"articles","id":"a1","attributes":{"id":"x","type":"y"}}}))
    attr_violations = JSONAPI::SpecHelpers.validate_response(attr_id)
    attr_violations.any?(&.includes?("must not contain 'id'")).should be_true
    attr_violations.any?(&.includes?("must not contain 'type'")).should be_true

    collision = build_response(
      %({"data":{"type":"articles","id":"a1","attributes":{"author":"ada"},"relationships":{"author":{"data":null}}}})
    )
    JSONAPI::SpecHelpers.validate_response(collision).any?(&.includes?("both attributes and relationships")).should be_true

    dup_data = build_response(%({"data":[{"type":"articles","id":"a1"},{"type":"articles","id":"a1"}]}))
    JSONAPI::SpecHelpers.validate_response(dup_data).any?(&.includes?("Duplicate resource")).should be_true

    dup_inc = build_response(%({"data":{"type":"articles","id":"a1"},"included":[{"type":"articles","id":"a1"}]}))
    JSONAPI::SpecHelpers.validate_response(dup_inc).any?(&.includes?("Duplicate resource")).should be_true

    unlinked = build_response(%({"data":{"type":"articles","id":"a1"},"included":[{"type":"people","id":"p1"}]}))
    JSONAPI::SpecHelpers.validate_response(unlinked, require_full_linkage: true)
      .any?(&.includes?("not linked")).should be_true

    ok_status_error = build_response(%({"errors":[{"status":"400"}]}), status: HTTP::Status::OK)
    JSONAPI::SpecHelpers.validate_response(ok_status_error).any?(&.includes?("non-error HTTP status")).should be_true

    empty_errors = build_response(%({"errors":[]}), status: HTTP::Status::BAD_REQUEST)
    JSONAPI::SpecHelpers.validate_response(empty_errors).any?(&.includes?("non-empty array")).should be_true

    num_status = build_response(%({"errors":[{"status":400,"code":123}]}), status: HTTP::Status::BAD_REQUEST)
    err_violations = JSONAPI::SpecHelpers.validate_response(num_status)
    err_violations.any?(&.includes?("errors[0].status")).should be_true
    err_violations.any?(&.includes?("errors[0].code")).should be_true

    bad_source = build_response(%({"errors":[{"source":{"foo":"bar"}}]}), status: HTTP::Status::BAD_REQUEST)
    JSONAPI::SpecHelpers.validate_response(bad_source).any?(&.includes?("Invalid error source")).should be_true

    bad_link = build_response(%({"data":null,"links":{"self":{"title":"no href","meta":"bad"}}}))
    link_violations = JSONAPI::SpecHelpers.validate_response(bad_link)
    link_violations.any?(&.includes?("href")).should be_true
    link_violations.any?(&.includes?("meta")).should be_true

    bad_ident = build_response(%({"data":{"type":"articles","id":"a1","relationships":{"author":{"data":{"type":"people"}}}}}))
    JSONAPI::SpecHelpers.validate_response(bad_ident).any?(&.includes?("id")).should be_true

    expect_raises(Spec::AssertionFailed) { JSONAPI::SpecHelpers.assert_jsonapi_compliant!(bad_ct) }
    expect_raises(Spec::AssertionFailed) { JSONAPI::SpecHelpers.assert_document_compliant!(unlinked.body, require_full_linkage: true) }
  end

  it "runs reusable 415, 406, and invalid query-parameter protocol conformance helpers" do
    handler = JSONAPI::MediaTypeHandler.new(prefix: "/api")

    JSONAPI::SpecHelpers.assert_unsupported_media_type!("/api/articles") do |method, path, headers, body|
      dispatch_api(handler, method, path, headers, body)
    end

    JSONAPI::SpecHelpers.assert_not_acceptable!("/api/articles") do |method, path, headers, body|
      dispatch_api(handler, method, path, headers, body)
    end

    JSONAPI::SpecHelpers.assert_invalid_query_params!([
      {"/api/articles?foo=bar", "foo"},
      {"/api/articles?include=bogus", "include"},
      {"/api/articles?sort=-bogus", "sort"},
      {"/api/articles?filter[bogus]=1", "filter[bogus]"},
      {"/api/articles?fields[bogus]=id", "fields[bogus]"},
      {"/api/articles?fields[articles]=nonexistent", "fields[articles]"},
      {"/api/articles?page[bogus]=1", "page[bogus]"},
    ]) do |method, path, headers, body|
      dispatch_api(handler, method, path, headers, body)
    end

    expect_raises(Spec::AssertionFailed) do
      JSONAPI::SpecHelpers.assert_unsupported_media_type!("/api/articles") do |_method, _path, _headers, _body|
        build_response(%({"meta":{}}), status: HTTP::Status::OK)
      end
    end

    expect_raises(Spec::AssertionFailed) do
      JSONAPI::SpecHelpers.assert_not_acceptable!("/api/articles") do |_method, _path, _headers, _body|
        build_response(%({"meta":{}}), status: HTTP::Status::OK)
      end
    end

    expect_raises(Spec::AssertionFailed) do
      JSONAPI::SpecHelpers.assert_invalid_query_params!([{"/api/articles?foo=bar", "foo"}]) do |_method, _path, _headers, _body|
        build_response(
          %({"errors":[{"status":"400","source":{"parameter":"wrong"}}]}),
          status: HTTP::Status::BAD_REQUEST,
        )
      end
    end
  end
end
