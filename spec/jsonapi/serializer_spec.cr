require "../spec_helper"

private struct FastEdgeCaseResource
  include JSONAPI::Resource

  jsonapi_type "widgets"
  jsonapi_attributes :title, :count, :ratio, :nothing, :tags, :extra, :created_at
  jsonapi_attribute :active { active? }

  getter id : String
  getter title : String
  getter count : Int32
  getter ratio : Float64
  getter? active : Bool
  getter nothing : Nil
  getter tags : Array(String)
  getter extra : Hash(String, Int32)
  getter created_at : Time

  def initialize(
    @id : String,
    @title : String,
    @count : Int32,
    @ratio : Float64,
    @active : Bool,
    @nothing : Nil,
    @tags : Array(String),
    @extra : Hash(String, Int32),
    @created_at : Time,
  )
  end

  def jsonapi_id : String
    @id
  end
end

private struct LocalItemResource
  include JSONAPI::Resource

  jsonapi_type "tags"
  jsonapi_attributes :name

  getter id : String
  getter lid : String
  getter name : String

  def initialize(@lid : String, @name : String, @id : String = "")
  end

  def jsonapi_lid : String?
    @lid
  end
end

private struct LocalPostResource
  include JSONAPI::Resource

  jsonapi_type "posts"
  jsonapi_attributes :title
  jsonapi_has_many :tags

  getter id : String
  getter title : String
  getter tags : Array(LocalItemResource)

  def initialize(@id : String, @title : String, @tags : Array(LocalItemResource))
  end
end

private struct DiamondOrgResource
  include JSONAPI::Resource

  jsonapi_type "orgs"
  jsonapi_attributes :name

  getter id : String
  getter name : String

  def initialize(@id : String, @name : String)
  end
end

private struct DiamondMemberResource
  include JSONAPI::Resource

  jsonapi_type "members"
  jsonapi_attributes :name
  jsonapi_has_one :org

  getter id : String
  getter name : String
  getter org : DiamondOrgResource

  def initialize(@id : String, @name : String, @org : DiamondOrgResource)
  end
end

private struct DiamondProjectResource
  include JSONAPI::Resource

  jsonapi_type "projects"
  jsonapi_attributes :title
  jsonapi_has_one :lead
  jsonapi_has_one :reviewer

  getter id : String
  getter title : String
  getter lead : DiamondMemberResource
  getter reviewer : DiamondMemberResource

  def initialize(@id : String, @title : String, @lead : DiamondMemberResource, @reviewer : DiamondMemberResource)
  end
end

private struct MacroLidDefaultResource
  include JSONAPI::Resource

  jsonapi_type "items"
  jsonapi_lid
  jsonapi_attributes :name

  getter id : String
  getter lid : String?
  getter name : String

  def initialize(@id : String, @lid : String?, @name : String)
  end

  def jsonapi_links : JSONAPI::LinksInput?
    {"self" => "/items/#{@id.empty? ? @lid : @id}"}
  end
end

private struct MacroLidCustomResource
  include JSONAPI::Resource

  jsonapi_type "items"
  jsonapi_lid :temp_id
  jsonapi_attributes :name

  getter id : String
  getter temp_id : String?
  getter name : String

  def initialize(@id : String, @temp_id : String?, @name : String)
  end
end

private struct MacroLidBlockResource
  include JSONAPI::Resource

  jsonapi_type "items"
  jsonapi_lid { "local-#{@seq}" }
  jsonapi_attributes :name

  getter id : String
  getter seq : Int32
  getter name : String

  def initialize(@id : String, @seq : Int32, @name : String)
  end
end

private module BoolFlagMixin
  getter? mixin_flag : Bool = true
end

private class BaseBoolResource
  include JSONAPI::Resource
  include BoolFlagMixin

  jsonapi_type "flags"
  jsonapi_attributes :title, :is_active, :mixin_flag, :override_me
  jsonapi_attribute :explicit_enabled, method: :is_enabled?
  jsonapi_attribute :archived, key: "is-archived", method: :archived?

  getter id : Int32
  getter title : String
  getter? is_active : Bool
  getter? is_enabled : Bool
  getter? archived : Bool
  getter override_me : String

  def initialize(
    @id : Int32,
    @title : String,
    @is_active : Bool,
    @is_enabled : Bool,
    @archived : Bool,
    @override_me : String = "exact",
  )
  end

  def override_me? : Bool
    false
  end
end

private struct EmptyMetaResource
  include JSONAPI::Resource

  jsonapi_type "empties"
  getter id : Int32

  def initialize(@id : Int32)
  end
end

private struct StructuredPageMeta
  include JSON::Serializable

  getter total : Int32
  getter page : Int32
  getter? empty : Bool

  def initialize(@total : Int32, @page : Int32, @empty : Bool = true)
  end
end

private struct CustomMetaValue
  include JSONAPI::MetaValue

  getter source : String

  def initialize(@source : String)
  end

  def to_json(json : JSON::Builder) : Nil
    json.object do
      json.field("source", @source)
    end
  end
end

private def capture_rendered_response(
  method : String = "GET",
  headers : HTTP::Headers = HTTP::Headers.new,
  & : HTTP::Server::Context ->
) : HTTP::Client::Response
  io = IO::Memory.new
  request = HTTP::Request.new(method, "/api/test", headers)
  response = HTTP::Server::Response.new(io)
  context = HTTP::Server::Context.new(request, response)
  yield context
  response.close
  io.rewind
  HTTP::Client::Response.from_io(io)
end

describe JSONAPI::Serializer do
  it "serializes a single resource with jsonapi 1.1 version, attributes, relationships, and links" do
    author = AuthorResource.new(9, "Dan", "Gebhardt", "@dgeb")
    article = ArticleResource.new(1, "JSON:API paints my bikeshed!", author: author, self_link: "https://example.com/articles/1")

    doc = JSON.parse(JSONAPI.serialize(article))
    doc["jsonapi"]["version"].as_s.should eq("1.1")
    data = doc["data"]
    data["type"].as_s.should eq("articles")
    data["id"].as_s.should eq("1")
    data["attributes"]["title"].as_s.should eq("JSON:API paints my bikeshed!")
    data["relationships"]["author"]["data"].should eq(JSON.parse(%({"type":"people","id":"9"})))
    data["links"]["self"].as_s.should eq("https://example.com/articles/1")
    doc["included"]?.should be_nil
  end

  it "serializes compound documents with nested includes and deduplicates shared resources" do
    author = AuthorResource.new(9, "Dan", "Gebhardt")
    c1 = CommentResource.new(5, "First!", author)
    c2 = CommentResource.new(12, "I like XML better", author)
    article = ArticleResource.new(1, "JSON:API v1.1", author: author, comments: [c1, c2])

    doc = JSON.parse(JSONAPI.serialize(article, includes: ["author", "comments.author"]))
    included = doc["included"].as_a

    # Author(9) is referenced by article AND both comments, so it appears once in included alongside comments 5 & 12
    included.size.should eq(3)
    keys = included.map { |item| {item["type"].as_s, item["id"].as_s} }
    keys.should eq([{"people", "9"}, {"comments", "5"}, {"comments", "12"}])

    author_entry = included.first
    author_entry["attributes"]["full-name"].as_s.should eq("Dan Gebhardt")
  end

  it "guards against circular relationships in included resources" do
    a = CyclicNodeResource.new("1", "Node A")
    b = CyclicNodeResource.new("2", "Node B", parent: a)
    a.parent = b

    doc = JSON.parse(JSONAPI.serialize(a, includes: ["parent.parent.parent"]))
    included = doc["included"].as_a
    included.size.should eq(1)
    included[0]["id"].as_s.should eq("2")
  end

  it "applies sparse fieldsets to attributes and relationships while preserving requested includes" do
    author = AuthorResource.new(9, "Dan", "Gebhardt", "@dgeb")
    article = ArticleResource.new(1, "Title Only", status: "published", author: author)

    query = JSONAPI.parse_query("include=author&fields[articles]=title&fields[people]=full-name")
    doc = JSON.parse(JSONAPI.serialize(article, query: query))

    doc["data"]["attributes"].as_h.keys.should eq(["title"])
    doc["data"]["relationships"]?.should be_nil
    doc["included"][0]["attributes"].as_h.keys.should eq(["full-name"])
  end

  it "serializes collections, null primary data, pagination links, and streams to IO" do
    links = JSONAPI::PaginationLinks.build(
      "https://api.example.com/articles",
      page: 2,
      per_page: 10,
      total_count: 25,
      query: URI::Params{"filter[status]" => "published"},
    )
    meta = {"total" => JSON::Any.new(25_i64)}

    io = IO::Memory.new
    JSONAPI.serialize(io, [] of ArticleResource, links: links, meta: meta)
    doc = JSON.parse(io.to_s)
    doc["data"].as_a.should be_empty
    doc["meta"]["total"].as_i64.should eq(25_i64)
    doc["links"]["self"].as_s.should contain("page%5Bnumber%5D=2")
    doc["links"]["prev"].as_s.should contain("page%5Bnumber%5D=1")
    doc["links"]["next"].as_s.should contain("page%5Bnumber%5D=3")
    doc["links"]["last"].as_s.should contain("page%5Bnumber%5D=3")

    null_doc = JSON.parse(JSONAPI.serialize(nil))
    null_doc["data"].raw.should be_nil

    a1 = ArticleResource.new(1, "First Post")
    a2 = ArticleResource.new(2, "Second Post")
    coll_doc = JSON.parse(JSONAPI.serialize([a1, a2]))
    coll_doc["data"].as_a.map(&.["id"].as_s).should eq(["1", "2"])
  end

  it "emits linkage via JSONAPI::ResourceRef without including hollow stubs or poisoning deduplication" do
    ref_author = JSONAPI.ref("people", 9)
    ref_tag = JSONAPI.ref("tags", 42, meta: {"weight" => JSON::Any.new(1_i64)})
    article = ArticleResource.new(
      1,
      "No-Join Linkage",
      author: ref_author,
      comments: [ref_tag] of JSONAPI::Resource,
    )

    doc = JSON.parse(JSONAPI.serialize(article, includes: ["author", "comments"]))
    doc["data"]["relationships"]["author"]["data"].should eq(JSON.parse(%({"type":"people","id":"9"})))
    doc["data"]["relationships"]["comments"]["data"].should eq(JSON.parse(%([{"type":"tags","id":"42","meta":{"weight":1}}])))
    doc["included"]?.should be_nil

    # ResourceRef for people:9 on article 1 must not block full AuthorResource(9) on article 2
    full_author = AuthorResource.new(9, "Dan", "Gebhardt")
    article_with_full = ArticleResource.new(2, "With Author", author: full_author)
    mixed = JSON.parse(JSONAPI.serialize([article, article_with_full], includes: ["author"]))
    mixed["included"].as_a.size.should eq(1)
    mixed["included"][0]["attributes"]["full-name"].as_s.should eq("Dan Gebhardt")

    # Serializing ResourceRef directly as primary data (e.g. /relationships/*)
    rel_doc = JSON.parse(JSONAPI.serialize(ref_tag))
    rel_doc["data"].should eq(JSON.parse(%({"type":"tags","id":"42","meta":{"weight":1}})))
  end

  it "supports relationship links/meta, links-only relationships, local lid, and Relationship union types" do
    author = AuthorResource.new(9, "Dan", "Gebhardt")
    c1 = CommentResource.new(5, "Great post", author)
    local_ref = JSONAPI.local_ref("tags", "tmp-tag-1", meta: {"new" => JSON::Any.new(true)})

    article = RichArticleResource.new(
      10,
      "Rich Relationships",
      author: JSONAPI::Relationship.to_one(author, meta: {"verified" => JSON::Any.new(true)}),
      comments: [c1],
      lid: "tmp-article-1",
    )

    doc = JSON.parse(JSONAPI.serialize(article, includes: ["author", "comments"]))
    data = doc["data"]
    data["lid"].as_s.should eq("tmp-article-1")
    data["relationships"]["author"]["links"]["related"].as_s.should eq("/articles/10/author")
    data["relationships"]["author"]["meta"]["verified"].as_bool.should be_true
    data["relationships"]["author"]["data"]["id"].as_s.should eq("9")

    data["relationships"]["editor"].as_h.has_key?("data").should be_false
    data["relationships"]["editor"]["links"]["related"].as_s.should eq("/articles/10/editor")

    data["relationships"]["comments"]["meta"]["count"].as_i64.should eq(1)
    doc["included"].as_a.size.should eq(2)

    local_doc = JSON.parse(JSONAPI.serialize(local_ref))
    local_doc["data"]["type"].as_s.should eq("tags")
    local_doc["data"]["lid"].as_s.should eq("tmp-tag-1")
    local_doc["data"].as_h.has_key?("id").should be_false
  end

  it "serializes meta-only docs, top-level linkage docs, JsonApiObject, LinkObject variants, and null pagination links" do
    meta_doc = JSON.parse(
      JSONAPI.serialize_meta(
        {"deleted" => JSON::Any.new(true)},
        links: {"self" => "https://example.com/jobs/1"} of String => JSONAPI::Link,
        jsonapi: JSONAPI::JsonApiObject.new(
          version: "1.1",
          ext: ["https://jsonapi.org/ext/atomic"],
          profile: ["https://example.com/profiles/custom"],
          meta: {"build" => JSON::Any.new("v0.3.0")},
        ),
      )
    )
    meta_doc.as_h.has_key?("data").should be_false
    meta_doc["meta"]["deleted"].as_bool.should be_true
    meta_doc["jsonapi"]["ext"].as_a.map(&.as_s).should eq(["https://jsonapi.org/ext/atomic"])
    meta_doc["jsonapi"]["profile"].as_a.map(&.as_s).should eq(["https://example.com/profiles/custom"])
    meta_doc["jsonapi"]["meta"]["build"].as_s.should eq("v0.3.0")

    link_obj = JSONAPI::LinkObject.new(
      href: "https://example.com/articles/1",
      rel: "item",
      describedby: JSONAPI::LinkObject.new(href: "https://example.com/schema"),
      hreflang: ["en-US", "fr"],
    )
    null_links = JSONAPI::PaginationLinks.build(
      "https://api.example.com/articles",
      page: 1,
      per_page: 10,
      total_count: 5,
      include_null_links: true,
    )
    null_links["about"] = link_obj
    linkage_doc = JSON.parse(
      JSONAPI.serialize_linkage(
        [JSONAPI.ref("tags", 1), JSONAPI.local_ref("tags", "new-1")],
        links: null_links,
      )
    )
    linkage_doc["data"].as_a.size.should eq(2)
    linkage_doc["data"][1]["lid"].as_s.should eq("new-1")
    linkage_doc["links"]["prev"].raw.should be_nil
    linkage_doc["links"]["next"].raw.should be_nil
    linkage_doc["links"]["about"]["describedby"]["href"].as_s.should eq("https://example.com/schema")
    linkage_doc["links"]["about"]["hreflang"].as_a.map(&.as_s).should eq(["en-US", "fr"])
  end

  it "escapes control characters, quotes, backslashes, UTF-8, and mixed value types cleanly via FastWriter" do
    tricky = "Quote:\" Slash:\\ Tab:\t Newline:\n CR:\r BS:\b FF:\f Nul:\u0000 UnitSep:\u001f UTF8: café 日本語 🚀"
    ts = Time.utc(2026, 12, 11, 3, 30, 0)
    widget = FastEdgeCaseResource.new(
      id: "w-1",
      title: tricky,
      count: 42,
      ratio: 3.14,
      active: true,
      nothing: nil,
      tags: ["a\"b", "c\\d"],
      extra: {"alpha" => 1, "beta" => 2},
      created_at: ts,
    )

    raw = JSONAPI.serialize(widget)
    parsed = JSON.parse(raw)
    attrs = parsed["data"]["attributes"]
    attrs["title"].as_s.should eq(tricky)
    attrs["count"].as_i.should eq(42)
    attrs["ratio"].as_f.should be_close(3.14, 0.0001)
    attrs["active"].as_bool.should be_true
    attrs["nothing"].raw.should be_nil
    attrs["tags"].as_a.map(&.as_s).should eq(["a\"b", "c\\d"])
    attrs["extra"]["alpha"].as_i.should eq(1)
    attrs["created_at"].as_s.should eq("2026-12-11T03:30:00Z")
  end

  it "deduplicates lid-only included resources by lid and traverses diamond include graphs" do
    t1 = LocalItemResource.new("tmp-1", "crystal")
    t2 = LocalItemResource.new("tmp-2", "jsonapi")
    post = LocalPostResource.new("p-1", "Local IDs", [t1, t2])

    lid_doc = JSON.parse(JSONAPI.serialize(post, includes: ["tags"]))
    included_lids = lid_doc["included"].as_a.map(&.["lid"].as_s)
    included_lids.should eq(["tmp-1", "tmp-2"])

    shared = DiamondMemberResource.new("m-1", "Ada", DiamondOrgResource.new("o-1", "Acme"))
    project = DiamondProjectResource.new("proj-1", "Core", lead: shared, reviewer: shared)
    diamond_doc = JSON.parse(JSONAPI.serialize(project, includes: ["lead", "reviewer.org"]))
    keys = diamond_doc["included"].as_a.map { |item| {item["type"].as_s, item["id"].as_s} }
    keys.should eq([{"members", "m-1"}, {"orgs", "o-1"}])
  end

  it "preserves and merges base_url query parameters in PaginationLinks.build" do
    links = JSONAPI::PaginationLinks.build(
      "https://api.example.com/articles?filter[status]=draft&page[number]=99&sort=-created_at",
      page: 2,
      per_page: 10,
      total_count: 25,
      query: URI::Params{"filter[status]" => "published"},
    )
    self_url = links["self"].as(String)
    self_url.count('?').should eq(1)
    self_url.should contain("sort=-created_at")
    self_url.should contain("filter%5Bstatus%5D=published")
    self_url.should_not contain("draft")
    self_url.should contain("page%5Bnumber%5D=2")
    self_url.should contain("page%5Bsize%5D=10")

    trailing_q = JSONAPI::PaginationLinks.build(
      "https://api.example.com/articles?",
      page: 1,
      per_page: 10,
      total_count: 5,
    )
    trailing_q["self"].should eq("https://api.example.com/articles?page%5Bnumber%5D=1&page%5Bsize%5D=10")
  end

  it "writes Content-Type, Content-Length, and status across render, render_meta, render_linkage, and render_errors" do
    res = capture_rendered_response do |ctx|
      JSONAPI.render(ctx, ArticleResource.new(1, "Rendered"), status: HTTP::Status::CREATED)
    end
    res.status.should eq(HTTP::Status::CREATED)
    res.headers["Content-Type"].should eq(JSONAPI::MEDIA_TYPE)
    res.headers["Content-Length"].should eq(res.body.bytesize.to_s)
    JSON.parse(res.body)["data"]["attributes"]["title"].as_s.should eq("Rendered")

    meta_res = capture_rendered_response do |ctx|
      JSONAPI.render_meta(ctx, {"ok" => JSON::Any.new(true)})
    end
    meta_res.headers["Content-Length"].should eq(meta_res.body.bytesize.to_s)
    JSON.parse(meta_res.body)["meta"]["ok"].as_bool.should be_true

    linkage_res = capture_rendered_response do |ctx|
      JSONAPI.render_linkage(ctx, [JSONAPI.ref("tags", 7)])
    end
    linkage_res.headers["Content-Length"].should eq(linkage_res.body.bytesize.to_s)
    JSON.parse(linkage_res.body)["data"][0]["id"].as_s.should eq("7")

    err_res = capture_rendered_response do |ctx|
      err = JSONAPI::ErrorObject.new(status: HTTP::Status::UNPROCESSABLE_ENTITY, title: "Invalid")
      JSONAPI.render_errors(ctx, [err], status: HTTP::Status::UNPROCESSABLE_ENTITY)
    end
    err_res.status.should eq(HTTP::Status::UNPROCESSABLE_ENTITY)
    err_res.headers["Content-Length"].should eq(err_res.body.bytesize.to_s)
    JSON.parse(err_res.body)["errors"][0]["title"].as_s.should eq("Invalid")
  end

  it "supports plain string link hashes, JSONAPI.meta, jsonapi_lid macro, and cursor pagination" do
    item = MacroLidDefaultResource.new("", "tmp-1", "Draft")
    custom = MacroLidCustomResource.new("9", "c-9", "Custom")
    blocked = MacroLidBlockResource.new("", 7, "Blocked")

    doc = JSON.parse(
      JSONAPI.serialize(
        [item, custom, blocked],
        links: {"self" => "/items", "docs" => "https://example.com/docs"},
        meta: JSONAPI.meta(
          total: 3,
          ok: true,
          tags: ["a", "b"],
          nested: {page: 1, label: "first"},
          extra: {"build-id" => "v0.4.0"},
        ),
      )
    )
    doc["links"]["self"].as_s.should eq("/items")
    doc["meta"]["total"].as_i.should eq(3)
    doc["meta"]["tags"].as_a.map(&.as_s).should eq(["a", "b"])
    doc["meta"]["nested"]["label"].as_s.should eq("first")
    doc["meta"]["extra"]["build-id"].as_s.should eq("v0.4.0")
    doc["data"][0]["lid"].as_s.should eq("tmp-1")
    doc["data"][0]["links"]["self"].as_s.should eq("/items/tmp-1")
    doc["data"][1]["lid"].as_s.should eq("c-9")
    doc["data"][2]["lid"].as_s.should eq("local-7")

    rel = JSONAPI::Relationship.to_one(custom, links: {"related" => "/items/9"})
    rel.links.try(&.["related"]).should eq("/items/9")
    links_only = JSONAPI::Relationship.links_only({"self" => nil, "about" => JSONAPI::LinkObject.new(href: "/about")})
    links_only.links.try(&.has_key?("self")).should be_true
    links_only.links.try(&.["self"]).should be_nil

    cursor_links = JSONAPI::PaginationLinks.cursor(
      "https://api.example.com/items?filter[active]=true&page[cursor]=old",
      current_cursor: "a+b/c=",
      next_cursor: "next=1",
      prev_cursor: nil,
      size: 25,
      include_null_links: true,
    )
    cursor_links["self"].as(String).should contain("filter%5Bactive%5D=true")
    cursor_links["self"].as(String).should contain("page%5Bcursor%5D=a%2Bb%2Fc%3D")
    cursor_links["self"].as(String).should contain("page%5Bsize%5D=25")
    cursor_links["next"].as(String).should contain("page%5Bcursor%5D=next%3D1")
    cursor_links["prev"].should be_nil

    bare_cursor = JSONAPI::PaginationLinks.cursor("https://api.example.com/items", next_cursor: "c2")
    bare_cursor["self"].should eq("https://api.example.com/items")
    bare_cursor["next"].should eq("https://api.example.com/items?page%5Bcursor%5D=c2")
    bare_cursor.has_key?("prev").should be_false
  end

  it "exposes class-level resource metadata constants and field name lists" do
    ArticleResource::JSONAPI_TYPE.should eq("articles")
    ArticleResource.jsonapi_type.should eq("articles")
    ArticleResource.jsonapi_attribute_names.should eq(["title", "status"])
    ArticleResource.jsonapi_relationship_names.should eq(["author", "comments"])
    ArticleResource.jsonapi_field_names.should eq(["title", "status", "author", "comments"])

    AuthorResource::JSONAPI_TYPE.should eq("people")
    AuthorResource.jsonapi_attribute_names.should eq(["first_name", "twitter", "full-name"])
    AuthorResource.jsonapi_relationship_names.should be_empty
    AuthorResource.jsonapi_field_names.should eq(["first_name", "twitter", "full-name"])

    EmptyMetaResource::JSONAPI_TYPE.should eq("empties")
    EmptyMetaResource.jsonapi_type.should eq("empties")
    EmptyMetaResource.jsonapi_attribute_names.should be_empty
    EmptyMetaResource.jsonapi_relationship_names.should be_empty
    EmptyMetaResource.jsonapi_field_names.should be_empty
  end

  it "resolves getter? boolean attributes and explicit method: options in both FastWriter and JSON::Builder" do
    res = BaseBoolResource.new(1, "Widget", is_active: true, is_enabled: false, archived: true)

    fast_doc = JSON.parse(JSONAPI.serialize(res))
    fast_attrs = fast_doc["data"]["attributes"]
    fast_attrs["title"].as_s.should eq("Widget")
    fast_attrs["is_active"].as_bool.should be_true
    fast_attrs["mixin_flag"].as_bool.should be_true
    fast_attrs["override_me"].as_s.should eq("exact")
    fast_attrs["explicit_enabled"].as_bool.should be_false
    fast_attrs["is-archived"].as_bool.should be_true

    builder_json = JSON.build do |json|
      res.write_jsonapi_resource(json, nil, JSONAPI::IncludeTree::EMPTY, nil)
    end
    builder_attrs = JSON.parse(builder_json)["attributes"]
    builder_attrs["is_active"].as_bool.should be_true
    builder_attrs["mixin_flag"].as_bool.should be_true
    builder_attrs["override_me"].as_s.should eq("exact")
    builder_attrs["explicit_enabled"].as_bool.should be_false
    builder_attrs["is-archived"].as_bool.should be_true
  end

  it "serializes structured meta values (JSON::Serializable, NamedTuple, Hash, MetaValue) and omits empty hashes" do
    article = ArticleResource.new(1, "Meta Ergonomics")

    struct_meta = StructuredPageMeta.new(total: 42, page: 2, empty: true)
    struct_doc = JSON.parse(JSONAPI.serialize(article, meta: struct_meta))
    struct_doc["meta"]["total"].as_i.should eq(42)
    struct_doc["meta"]["page"].as_i.should eq(2)
    struct_doc["meta"]["empty"].as_bool.should be_true

    nt_doc = JSON.parse(JSONAPI.serialize(article, meta: {total: 10, nested: {cursor: "abc", ok: true}}))
    nt_doc["meta"]["total"].as_i.should eq(10)
    nt_doc["meta"]["nested"]["cursor"].as_s.should eq("abc")
    nt_doc["meta"]["nested"]["ok"].as_bool.should be_true

    hash_doc = JSON.parse(JSONAPI.serialize(article, meta: {"count" => 5, "label" => "ok"}))
    hash_doc["meta"]["count"].as_i.should eq(5)
    hash_doc["meta"]["label"].as_s.should eq("ok")

    custom_doc = JSON.parse(JSONAPI.serialize_meta(CustomMetaValue.new("worker")))
    custom_doc["meta"]["source"].as_s.should eq("worker")

    meta_only_nt = JSON.parse(JSONAPI.serialize_meta({deleted: true, count: 3}))
    meta_only_nt["meta"]["deleted"].as_bool.should be_true
    meta_only_nt["meta"]["count"].as_i.should eq(3)

    empty_hash_doc = JSON.parse(JSONAPI.serialize(article, meta: {} of String => JSON::Any))
    empty_hash_doc.as_h.has_key?("meta").should be_false

    empty_prim_doc = JSON.parse(JSONAPI.serialize(article, meta: {} of String => String))
    empty_prim_doc.as_h.has_key?("meta").should be_false

    empty_nt_doc = JSON.parse(JSONAPI.serialize(article, meta: NamedTuple.new))
    empty_nt_doc.as_h.has_key?("meta").should be_false

    rendered = capture_rendered_response do |ctx|
      JSONAPI.render(ctx, article, meta: {total: 1, page: 1})
    end
    JSON.parse(rendered.body)["meta"]["total"].as_i.should eq(1)

    rendered_meta = capture_rendered_response do |ctx|
      JSONAPI.render_meta(ctx, struct_meta)
    end
    JSON.parse(rendered_meta.body)["meta"]["total"].as_i.should eq(42)

    linkage_doc = JSON.parse(JSONAPI.serialize_linkage([JSONAPI.ref("tags", 1)], meta: {total: 1}))
    linkage_doc["meta"]["total"].as_i.should eq(1)
  end

  it "builds offset pagination links and validates bounds" do
    mid = JSONAPI::PaginationLinks.offset(
      "https://api.example.com/articles?filter[status]=published&page[offset]=99&page[limit]=5",
      offset: 10,
      limit: 10,
      total_count: 35,
      query: URI::Params{"sort" => "-created_at"},
    )
    mid["self"].as(String).should contain("filter%5Bstatus%5D=published")
    mid["self"].as(String).should contain("sort=-created_at")
    mid["self"].as(String).should_not contain("page%5Boffset%5D=99")
    mid["self"].as(String).should contain("page%5Boffset%5D=10&page%5Blimit%5D=10")
    mid["first"].as(String).should contain("page%5Boffset%5D=0&page%5Blimit%5D=10")
    mid["prev"].as(String).should contain("page%5Boffset%5D=0&page%5Blimit%5D=10")
    mid["next"].as(String).should contain("page%5Boffset%5D=20&page%5Blimit%5D=10")
    mid["last"].as(String).should contain("page%5Boffset%5D=30&page%5Blimit%5D=10")

    unaligned = JSONAPI::PaginationLinks.offset(
      "https://api.example.com/articles",
      offset: 5,
      limit: 10,
      total_count: 20,
    )
    unaligned["prev"].should eq("https://api.example.com/articles?page%5Boffset%5D=0&page%5Blimit%5D=10")
    unaligned["next"].should eq("https://api.example.com/articles?page%5Boffset%5D=15&page%5Blimit%5D=10")
    unaligned["last"].should eq("https://api.example.com/articles?page%5Boffset%5D=10&page%5Blimit%5D=10")

    first_empty = JSONAPI::PaginationLinks.offset(
      "https://api.example.com/articles",
      offset: 0,
      limit: 10,
      total_count: 0,
      include_null_links: true,
    )
    first_empty["prev"].should be_nil
    first_empty["next"].should be_nil
    first_empty["last"].should eq("https://api.example.com/articles?page%5Boffset%5D=0&page%5Blimit%5D=10")

    has_more_only = JSONAPI::PaginationLinks.offset(
      "https://api.example.com/articles",
      offset: 0,
      limit: 25,
      has_more: true,
      include_null_links: true,
    )
    has_more_only["next"].should eq("https://api.example.com/articles?page%5Boffset%5D=25&page%5Blimit%5D=25")
    has_more_only["last"].should be_nil

    expect_raises(ArgumentError) { JSONAPI::PaginationLinks.offset("/articles", offset: -1, limit: 10) }
    expect_raises(ArgumentError) { JSONAPI::PaginationLinks.offset("/articles", offset: 0, limit: 0) }
    expect_raises(ArgumentError) { JSONAPI::PaginationLinks.offset("/articles", offset: 0, limit: 10, total_count: -1) }
  end

  it "supports optional SHA-256 ETag generation and 304 Not Modified responses in render helpers" do
    article = ArticleResource.new(1, "ETag Resource")

    without_etag = capture_rendered_response do |ctx|
      JSONAPI.render(ctx, article)
    end
    without_etag.headers["ETag"]?.should be_nil

    first = capture_rendered_response do |ctx|
      JSONAPI.render(ctx, article, etag: true)
    end
    first.status.should eq(HTTP::Status::OK)
    etag = first.headers["ETag"]
    etag.should match(/\A"[0-9a-f]{64}"\z/)
    first.body.should_not be_empty

    exact_match = capture_rendered_response(headers: HTTP::Headers{"If-None-Match" => etag}) do |ctx|
      JSONAPI.render(ctx, article, etag: true)
    end
    exact_match.status.should eq(HTTP::Status::NOT_MODIFIED)
    exact_match.headers["ETag"].should eq(etag)
    exact_match.body.should be_empty

    weak_match = capture_rendered_response(headers: HTTP::Headers{"If-None-Match" => %("other", W/#{etag})}) do |ctx|
      JSONAPI.render(ctx, article, etag: true)
    end
    weak_match.status.should eq(HTTP::Status::NOT_MODIFIED)

    wildcard_match = capture_rendered_response(method: "HEAD", headers: HTTP::Headers{"If-None-Match" => "*"}) do |ctx|
      JSONAPI.render(ctx, article, etag: true)
    end
    wildcard_match.status.should eq(HTTP::Status::NOT_MODIFIED)

    mismatch = capture_rendered_response(headers: HTTP::Headers{"If-None-Match" => %("stale")}) do |ctx|
      JSONAPI.render(ctx, article, etag: true)
    end
    mismatch.status.should eq(HTTP::Status::OK)
    mismatch.headers["ETag"].should eq(etag)
    mismatch.body.should_not be_empty

    post_req = capture_rendered_response(method: "POST", headers: HTTP::Headers{"If-None-Match" => etag}) do |ctx|
      JSONAPI.render(ctx, article, status: HTTP::Status::CREATED, etag: true)
    end
    post_req.status.should eq(HTTP::Status::CREATED)

    meta_first = capture_rendered_response do |ctx|
      JSONAPI.render_meta(ctx, {ok: true}, etag: true)
    end
    meta_304 = capture_rendered_response(headers: HTTP::Headers{"If-None-Match" => meta_first.headers["ETag"]}) do |ctx|
      JSONAPI.render_meta(ctx, {ok: true}, etag: true)
    end
    meta_304.status.should eq(HTTP::Status::NOT_MODIFIED)

    linkage_first = capture_rendered_response do |ctx|
      JSONAPI.render_linkage(ctx, [JSONAPI.ref("tags", 1)], etag: true)
    end
    linkage_304 = capture_rendered_response(headers: HTTP::Headers{"If-None-Match" => linkage_first.headers["ETag"]}) do |ctx|
      JSONAPI.render_linkage(ctx, [JSONAPI.ref("tags", 1)], etag: true)
    end
    linkage_304.status.should eq(HTTP::Status::NOT_MODIFIED)
  end
end
