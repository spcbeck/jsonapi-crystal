require "../spec_helper"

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
end
