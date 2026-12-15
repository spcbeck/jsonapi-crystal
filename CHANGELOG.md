# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.4.0] - 2026-12-15

### Added

- `JSONAPI::LinksInput` union so plain `Hash(String, String)` (and nullable/mixed link hashes) work directly anywhere `links:` or `jsonapi_links` / `jsonapi_relationship_links` is expected without `of String => JSONAPI::Link`.
- `JSONAPI.meta(**values)` and `JSONAPI.meta(values : Hash(String, _))` helpers for building `JSONAPI::Meta` hashes without manual `JSON::Any.new` wrapping.
- `expected_id : (String | Int)?` option on `JSONAPI.deserialize` and `Deserializer.parse` to enforce JSON:API §10.2 `409 Conflict` (`id_mismatch`) checks on `PATCH` requests, plus field-level `/data/attributes/<field>` JSON Pointers when `attributes_as(T)` catches `JSON::SerializableError`.
- `jsonapi_lid` DSL macro on `JSONAPI::Resource` (supporting default `lid`, custom method name, and block form).
- `JSONAPI::PaginationLinks.cursor` helper for building `self`, `prev`, and `next` cursor pagination links.
- Runnable example server at `examples/articles_server.cr`.

### Fixed

- `IncludeCollector` now keys `lid`-only resources by `lid` instead of colliding on `{type, ""}` and continues traversing deeper nested include subtrees when an already-seen resource is reached again along a deeper path.
- `MediaTypeHandler` now enforces JSON:API §6.2 rules by rejecting `q` parameters on `Content-Type`, requiring `application/vnd.api+json` on `DELETE` requests with bodies, rejecting `Accept` headers where `application/vnd.api+json` is unusable (invalid parameters or `q=0`) even when a wildcard is present, and emitting `Content-Length` on `415`/`406` error responses.
- `PaginationLinks.build` now preserves and merges existing query parameters on `base_url` instead of appending a second `?`.

### Documentation

- Documented public getters, hid internal writer helpers from generated docs, fixed README usage numbering and code examples, and backfilled `0.3.0`–`0.3.2` changelog entries.

## [0.3.2] - 2026-12-10

### Changed

- Added byte-scanning `JSONAPI::FastWriter` and optimized `IncludeTree` / response buffer capacity sizing.

## [0.3.1] - 2026-12-10

### Changed

- Buffered `JSONAPI.render*` responses with explicit `Content-Length` headers and reduced allocations in `QueryParams` and `PaginationLinks`.

## [0.3.0] - 2026-12-10

### Added

- JSON:API v1.1 `JSONAPI::Relationship` (`to_one`, `to_many`, `links_only`, `meta_only`), `jsonapi_relationship_links` / `jsonapi_relationship_meta` hooks, `JsonApiObject` (`ext`, `profile`, `meta`), and `LinkObject`.
- Meta-only (`serialize_meta` / `render_meta`) and relationship linkage (`serialize_linkage` / `render_linkage` / `deserialize_linkage`) APIs.
- Local identifier (`lid`) support across `Resource`, `ResourceRef` (`JSONAPI.local_ref`), and `Deserializer`.
- Single-pass `JSON::PullParser` `Deserializer` with lazy `attributes` and `attributes_as(T)`, plus `QueryParams` `strict_params` / `allowed_params` validation.
- Community files (`CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, issue and PR templates).

## [0.2.0] - 2026-12-07

### Added

- `JSONAPI::ResourceRef` and `JSONAPI.ref(type, id, meta:)` for emitting relationship linkage without joining or loading target resources.
- `JSONAPI::Resource#jsonapi_includable?` hook so non-includable refs are omitted from compound `"included"` arrays without blocking full resources sharing the same `{type, id}`.

## [0.1.0] - 2026-12-06

### Added

- Initial release of `jsonapi-crystal` for JSON:API v1.1 (`application/vnd.api+json`) with zero runtime dependencies.
- Declarative `JSONAPI::Resource` macro DSL (`jsonapi_type`, `jsonapi_id`, `jsonapi_attributes`, `jsonapi_attribute`, `jsonapi_has_one`, `jsonapi_has_many`, `jsonapi_links`, `jsonapi_meta`).
- Streaming `JSON::Builder` `JSONAPI::Serializer` with deduplicated compound `included` documents, cycle-safe `IncludeTree`, sparse fieldsets, and `PaginationLinks`.
- `JSONAPI::QueryParams` parser and allowlist validator emitting structured `400 Bad Request` `QueryParamError` responses.
- `JSONAPI::Deserializer` validating `data.type` (`400`/`409`), `data.id`, `attributes`, `attributes_as`, and relationship linkage with JSON Pointer error sources.
- `JSONAPI::MediaTypeHandler` enforcing JSON:API v1.1 §6.2 `415 Unsupported Media Type` and `406 Not Acceptable` rules.
