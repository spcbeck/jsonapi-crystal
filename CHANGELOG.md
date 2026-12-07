# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
