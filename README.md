# jsonapi-crystal

[![CI](https://github.com/spcbeck/jsonapi-crystal/actions/workflows/ci.yml/badge.svg)](https://github.com/spcbeck/jsonapi-crystal/actions/workflows/ci.yml)
[![Docs](https://img.shields.io/badge/docs-github%20pages-blue)](https://spcbeck.github.io/jsonapi-crystal/)
[![License](https://img.shields.io/github/license/spcbeck/jsonapi-crystal)](LICENSE)

Zero-dependency [**JSON:API v1.1**](https://jsonapi.org/format/) (`application/vnd.api+json`) serializer, single-pass deserializer, query validator, and `HTTP::Handler` toolkit for Crystal (`>= 1.16.0`), built without requiring an ORM.

Pairs cleanly with [`vite-crystal`](https://github.com/spcbeck/vite-crystal), [`static-assets`](https://github.com/spcbeck/static-assets), [`http-security`](https://github.com/spcbeck/http-security), and [`@spbeck/fetch-jsonapi`](https://github.com/spcbeck/fetch-jsonapi).

## Quick Start

Add `jsonapi` to your `shard.yml`:

```yaml
dependencies:
  jsonapi:
    github: spcbeck/jsonapi-crystal
    version: ~> 0.6.0
```

Run `shards install`, then define a resource and render a response:

```crystal
require "jsonapi"

struct AuthorResource
  include JSONAPI::Resource

  jsonapi_type "people"
  jsonapi_attributes :name, :twitter

  getter id : Int32
  getter name : String
  getter twitter : String?

  def initialize(@id : Int32, @name : String, @twitter : String? = nil)
  end
end

struct ArticleResource
  include JSONAPI::Resource

  jsonapi_type "articles"
  jsonapi_attributes :title, :status
  jsonapi_has_one :author

  getter id : Int32
  getter title : String
  getter status : String
  getter author : AuthorResource | JSONAPI::ResourceRef

  def initialize(@id : Int32, @title : String, @status : String, @author : AuthorResource | JSONAPI::ResourceRef)
  end
end
```

## Features

- **Declarative `JSONAPI::Resource` DSL:** `jsonapi_type` (with `JSONAPI_TYPE` and `self.jsonapi_type`), class-level field metadata (`self.jsonapi_attribute_names`, `self.jsonapi_relationship_names`, `self.jsonapi_field_names`), `jsonapi_id`, `jsonapi_lid`, `jsonapi_attributes` (with automatic `getter?` boolean fallback), `jsonapi_attribute` (`key:`/`method:`/block), `jsonapi_has_one`, `jsonapi_has_many`, `JSONAPI::Relationship` (`links`/`meta`/links-only), and override hooks (`jsonapi_links`, `jsonapi_meta`, `jsonapi_relationship_links`, `jsonapi_relationship_meta`). Works on both `struct` and `class` resources.
- **High-throughput byte-scanning serializer (`FastWriter`):** Emits JSON:API v1.1 documents (`jsonapi` object with `version`, `ext`, `profile`, `meta`), compound `included` documents deduplicated by `{type, id}` or `{type, lid}`, cycle-safe nested `include` trees, O(1) sparse fieldsets (`fields[...]`), page-number, cursor, and offset pagination `links` (with optional `null` boundary links), ergonomic `meta` values (`JSON::Serializable`, `NamedTuple`, `Hash`, or `JSONAPI.meta`), optional SHA-256 `ETag` / `304 Not Modified` handling (`etag: true`), meta-only responses (`serialize_meta`/`render_meta`), and relationship-only linkage endpoints (`serialize_linkage`/`render_linkage`).
- **Typed `QueryParams` parser & allowlist validator:** Parses `include`, `fields[...]`, `sort`, `filter[...]`, and `page[...]` directly from `HTTP::Request`, with `allowed_page_params` validation and optional `strict_params: true` rejection for unknown §9.5 reserved query parameters.
- **Streaming `Deserializer` & structured `Error` helpers:** Single-pass `JSON::PullParser` parsing incoming JSON:API `POST`/`PATCH` bodies (from `String`, `IO`, or `HTTP::Request`) and `/relationships/*` linkage (`deserialize_linkage`), including optional `max_body_bytes` caps (`413 Payload Too Large`), `require_attributes: true`, v1.1 `lid` local identifiers, zero-double-parse `attributes_as(T)`, and convenience constructors (`JSONAPI::Error.not_found`, `.unauthorized`, `.forbidden`, `.conflict`, `.unprocessable`, `.too_many_requests`, `.internal_error`).
- **JSON:API §6.2 `MediaTypeHandler`:** Enforces `415 Unsupported Media Type` and `406 Not Acceptable` content negotiation (allowing `ext` and `profile` parameters per v1.1) and sets `Content-Type: application/vnd.api+json`.
- **Opt-in `jsonapi/spec_helpers`:** Validates documents, responses, compound-document uniqueness and full linkage, `406`/`415` negotiation, and query-parameter error responses in Crystal specs.

## Usage

### 1. Query Parsing, Pagination & Errors

```crystal
query = JSONAPI.parse_query(context.request).validate!(
  allowed_includes: ["author"],
  allowed_sorts: ["title", "created_at"],
  allowed_filters: ["status"],
  allowed_fields: {"articles" => ArticleResource.jsonapi_field_names, "people" => ["name"]},
  allowed_page_params: ["number", "size"],
)

links = JSONAPI::PaginationLinks.build(
  "https://example.com/api/articles",
  page: query.page_number || 1,
  per_page: query.page_size || 20,
  total_count: total_articles,
  query: context.request.query_params,
)

# Or use cursor or offset pagination links:
# links = JSONAPI::PaginationLinks.cursor(
#   "https://example.com/api/articles",
#   current_cursor: query.page_cursor,
#   next_cursor: next_cursor,
#   size: query.page_size || 20,
#   query: context.request.query_params,
# )
# links = JSONAPI::PaginationLinks.offset(
#   "https://example.com/api/articles",
#   offset: query.page_offset || 0,
#   limit: query.page_limit || 20,
#   total_count: total_articles,
#   query: context.request.query_params,
# )

JSONAPI.render(context, articles, query: query, links: links, meta: {total: total_articles}, etag: true)
```

Handle errors cleanly with `JSONAPI.render_error` and convenience constructors:

```crystal
  raise JSONAPI::Error.not_found("Article not found") unless article
rescue ex : JSONAPI::Error
  JSONAPI.render_error(context, ex)
end
```

### 2. Deserializing Requests

```crystal
private struct ArticleAttrs
  include JSON::Serializable
  getter title : String
  getter status : String?
end

input = JSONAPI.deserialize(
  context.request,
  expected_type: "articles",
  require_attributes: true,
  max_body_bytes: 1_048_576,
)
# For PATCH /articles/:id, also enforce JSON:API §10.2 ID matching (409 Conflict on mismatch):
# input = JSONAPI.deserialize(context.request, expected_type: "articles", expected_id: article_id)
attrs = input.attributes_as(ArticleAttrs)
author_id = input.relationship_id("author")
```

Passing `max_body_bytes` rejects oversized `Content-Length` headers before reading `request.body` and caps streamed reads across `String`, `IO`, and `HTTP::Request` inputs (including `deserialize_linkage`), raising `JSONAPI::DeserializationError` with `413 Payload Too Large` and code `"payload_too_large"`.

### 3. No-ORM Relationship Linkage (`JSONAPI::ResourceRef`)

Emit `relationships` linkage (`{"type": "people", "id": "9"}`) from foreign-key columns without joining or loading the full target row unless `?include=` requests it:

```crystal
author = query.include?("author") ? load_author(row.author_id) : JSONAPI.ref("people", row.author_id)
article = ArticleResource.new(row.id, row.title, row.status, author: author)
JSONAPI.render(context, article, query: query)
```

`JSONAPI::ResourceRef` satisfies `JSONAPI::Resource`, emits `{type, id}` or `{type, lid}` via `JSONAPI.local_ref` (plus optional `meta`) in `relationships`, and is skipped by `included` deduplication so full resources are never shadowed.

### 4. Relationship Links, Meta-Only & Linkage Endpoints

Return `JSONAPI::Relationship` from relationship methods or override `jsonapi_relationship_links` / `jsonapi_relationship_meta` to emit `links` and `meta` alongside (or instead of) `data`:

```crystal
jsonapi_has_one :author do
  JSONAPI::Relationship.to_one(@author, links: {
    "self"    => "/api/articles/#{@id}/relationships/author",
    "related" => "/api/articles/#{@id}/author",
  })
end

# Meta-only response (no "data" key)
JSONAPI.render_meta(context, JSONAPI.meta(deleted: true))

# Relationship linkage endpoint (/articles/1/relationships/tags)
tags_input = JSONAPI.deserialize_linkage(context.request.body.not_nil!, expected_type: "tags")
JSONAPI.render_linkage(context, current_tag_refs)
```

### 5. Full-Stack `HTTP::Server` (Vite + StaticAssets + JSON:API)

See [examples/articles_server.cr](examples/articles_server.cr) for a runnable standalone JSON:API server (`crystal run examples/articles_server.cr`), or pair `MediaTypeHandler` with frontend middleware:

```crystal
require "http/server"
require "jsonapi"
require "static_assets"
require "vite"

server = HTTP::Server.new([
  StaticAssets.handler("public"),
  JSONAPI::MediaTypeHandler.new(prefix: "/api"),
]) do |context|
  case {context.request.method, context.request.path}
  when {"GET", "/api/articles"}
    # render JSON:API v1.1 response
  else
    context.response.content_type = "text/html; charset=utf-8"
    context.response.print(<<-HTML)
      <!doctype html>
      <html>
        <head>#{Vite.tags("src/main.ts")}</head>
        <body><div id="app"></div></body>
      </html>
      HTML
  end
end
```

### 6. Spec Conformance Helpers (Opt-In)

Require `jsonapi/spec_helpers` in your specs to validate JSON:API v1.1 responses, documents, compound-document `{type, id}` uniqueness, full linkage, and HTTP protocol rules (`415`, `406`, and invalid query parameters):

```crystal
require "jsonapi/spec_helpers"

# Validate a parsed JSON::Any or raw JSON String document
violations = JSONAPI::SpecHelpers.validate_document(json_body, require_full_linkage: true)
JSONAPI::SpecHelpers.assert_document_compliant!(json_body, require_full_linkage: true)

# Validate an HTTP::Client::Response (or any object with #status, #headers, #body)
res_violations = JSONAPI::SpecHelpers.validate_response(response, require_full_linkage: true)
JSONAPI::SpecHelpers.assert_jsonapi_compliant!(response, require_full_linkage: true)

# Reusable HTTP protocol conformance checks
JSONAPI::SpecHelpers.assert_unsupported_media_type!("/api/articles") do |method, path, headers, body|
  dispatch(app, method, path, headers: headers, body: body)
end

JSONAPI::SpecHelpers.assert_not_acceptable!("/api/articles") do |method, path, headers, body|
  dispatch(app, method, path, headers: headers, body: body)
end

JSONAPI::SpecHelpers.assert_invalid_query_params!([
  {"/api/articles?foo=bar", "foo"},
  {"/api/articles?include=bogus", "include"},
]) do |method, path, headers, body|
  dispatch(app, method, path, headers: headers, body: body)
end
```

## Development & Testing

```sh
shards install
crystal spec --order=random
crystal tool format --check
ameba
```

## Contributing

Contributions and questions are welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, JSON:API v1.1 conventions, and pull request guidelines, read our [Code of Conduct](CODE_OF_CONDUCT.md), or join [GitHub Discussions](https://github.com/spcbeck/jsonapi-crystal/discussions).

## License

[MIT](LICENSE)
