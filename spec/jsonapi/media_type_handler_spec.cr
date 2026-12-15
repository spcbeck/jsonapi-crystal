require "../spec_helper"

describe JSONAPI::MediaTypeHandler do
  it "enforces 415 Unsupported Media Type on invalid or missing Content-Type for body requests" do
    handler = JSONAPI::MediaTypeHandler.new(prefix: "/api")

    res_json = dispatch_jsonapi(
      handler,
      "POST",
      "/api/articles",
      HTTP::Headers{"Content-Type" => "application/json"},
      %({"data":{"type":"articles"}}),
    ) do |context|
      context.response.print("should-not-reach")
    end
    res_json.status.should eq(HTTP::Status::UNSUPPORTED_MEDIA_TYPE)
    res_json.headers["Content-Type"].should eq(JSONAPI::MEDIA_TYPE)
    JSON.parse(res_json.body)["errors"][0]["status"].as_s.should eq("415")

    # Unknown media-type parameters are forbidden by JSON:API v1.1 §6.2
    res_param = dispatch_jsonapi(
      handler,
      "PATCH",
      "/api/articles/1",
      HTTP::Headers{"Content-Type" => "application/vnd.api+json; charset=utf-8"},
      %({"data":{"type":"articles","id":"1"}}),
    ) { }
    res_param.status.should eq(HTTP::Status::UNSUPPORTED_MEDIA_TYPE)

    # JSON:API v1.1 allows `ext` and `profile` parameters
    res_ext = dispatch_jsonapi(
      handler,
      "POST",
      "/api/articles",
      HTTP::Headers{"Content-Type" => %(application/vnd.api+json; ext="https://jsonapi.org/ext/atomic")},
      %({"data":{"type":"articles"}}),
    ) do |context|
      JSONAPI.render(context, ArticleResource.new(1, "Created"), status: HTTP::Status::CREATED)
    end
    res_ext.status.should eq(HTTP::Status::CREATED)
    res_ext.headers["Content-Type"].should eq(JSONAPI::MEDIA_TYPE)
  end

  it "enforces 406 Not Acceptable on incompatible Accept headers and permits wildcards" do
    handler = JSONAPI::MediaTypeHandler.new(prefix: "/api")

    res_html = dispatch_jsonapi(handler, "GET", "/api/articles", HTTP::Headers{"Accept" => "text/html"}) { }
    res_html.status.should eq(HTTP::Status::NOT_ACCEPTABLE)
    JSON.parse(res_html.body)["errors"][0]["source"]["header"].as_s.should eq("Accept")

    res_param = dispatch_jsonapi(
      handler,
      "GET",
      "/api/articles",
      HTTP::Headers{"Accept" => "application/vnd.api+json; version=1.0"},
    ) { }
    res_param.status.should eq(HTTP::Status::NOT_ACCEPTABLE)

    res_ok = dispatch_jsonapi(
      handler,
      "GET",
      "/api/articles",
      HTTP::Headers{"Accept" => "application/vnd.api+json, */*;q=0.8"},
    ) do |context|
      JSONAPI.render(context, ArticleResource.new(1, "OK"))
    end
    res_ok.status.should eq(HTTP::Status::OK)
    res_ok.headers["Content-Type"].should eq(JSONAPI::MEDIA_TYPE)
    JSON.parse(res_ok.body)["data"]["attributes"]["title"].as_s.should eq("OK")
  end

  it "ignores routes outside prefix and renders structured JSONAPI::Error exceptions" do
    handler = JSONAPI::MediaTypeHandler.new(prefix: "/api")

    res_html = dispatch_jsonapi(handler, "GET", "/dashboard", HTTP::Headers{"Accept" => "text/html"}) do |context|
      context.response.content_type = "text/html"
      context.response.print("<h1>Dashboard</h1>")
    end
    res_html.status.should eq(HTTP::Status::OK)
    res_html.headers["Content-Type"].should eq("text/html")

    res_err = dispatch_jsonapi(handler, "GET", "/api/articles?include=secret") do |context|
      JSONAPI.parse_query(context.request).validate!(allowed_includes: ["author"])
    rescue ex : JSONAPI::Error
      JSONAPI.render_error(context, ex)
    end
    res_err.status.should eq(HTTP::Status::BAD_REQUEST)
    JSON.parse(res_err.body)["errors"][0]["source"]["parameter"].as_s.should eq("include")
  end

  it "enforces JSON:API §6.2 parameter rules on Content-Type, DELETE bodies, and Accept wildcards" do
    handler = JSONAPI::MediaTypeHandler.new(prefix: "/api")

    res_ct_q = dispatch_jsonapi(
      handler,
      "POST",
      "/api/articles",
      HTTP::Headers{"Content-Type" => "application/vnd.api+json; q=0.5"},
      %({"data":{"type":"articles"}}),
    ) { }
    res_ct_q.status.should eq(HTTP::Status::UNSUPPORTED_MEDIA_TYPE)
    res_ct_q.headers["Content-Length"].should eq(res_ct_q.body.bytesize.to_s)

    res_del_body = dispatch_jsonapi(
      handler,
      "DELETE",
      "/api/articles/1/relationships/tags",
      HTTP::Headers.new,
      %({"data":[{"type":"tags","id":"1"}]}),
    ) { }
    res_del_body.status.should eq(HTTP::Status::UNSUPPORTED_MEDIA_TYPE)

    res_del_empty = dispatch_jsonapi(handler, "DELETE", "/api/articles/1") do |context|
      context.response.status = HTTP::Status::NO_CONTENT
    end
    res_del_empty.status.should eq(HTTP::Status::NO_CONTENT)

    res_accept_bad_with_wildcard = dispatch_jsonapi(
      handler,
      "GET",
      "/api/articles",
      HTTP::Headers{"Accept" => "application/vnd.api+json; charset=utf-8, */*"},
    ) { }
    res_accept_bad_with_wildcard.status.should eq(HTTP::Status::NOT_ACCEPTABLE)
    res_accept_bad_with_wildcard.headers["Content-Length"].should eq(res_accept_bad_with_wildcard.body.bytesize.to_s)

    res_accept_q_zero = dispatch_jsonapi(
      handler,
      "GET",
      "/api/articles",
      HTTP::Headers{"Accept" => "application/vnd.api+json; q=0, */*"},
    ) { }
    res_accept_q_zero.status.should eq(HTTP::Status::NOT_ACCEPTABLE)

    res_accept_fallback = dispatch_jsonapi(
      handler,
      "GET",
      "/api/articles",
      HTTP::Headers{"Accept" => "application/vnd.api+json; charset=utf-8, application/vnd.api+json"},
    ) do |context|
      JSONAPI.render(context, ArticleResource.new(1, "OK"))
    end
    res_accept_fallback.status.should eq(HTTP::Status::OK)
  end
end
