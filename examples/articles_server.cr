require "http/server"
require "../src/jsonapi"

struct ExampleAuthor
  include JSONAPI::Resource

  jsonapi_type "people"
  jsonapi_attributes :name, :twitter

  getter id : Int32
  getter name : String
  getter twitter : String?

  def initialize(@id : Int32, @name : String, @twitter : String? = nil)
  end
end

struct ExampleArticle
  include JSONAPI::Resource

  jsonapi_type "articles"
  jsonapi_attributes :title, :status
  jsonapi_has_one :author

  getter id : Int32
  getter title : String
  getter status : String
  getter author : ExampleAuthor | JSONAPI::ResourceRef

  def initialize(
    @id : Int32,
    @title : String,
    @status : String,
    @author : ExampleAuthor | JSONAPI::ResourceRef,
  )
  end

  def jsonapi_links : JSONAPI::LinksInput?
    {"self" => "/api/articles/#{@id}"}
  end

  def jsonapi_relationship_links(name : String) : JSONAPI::LinksInput?
    return unless name == "author"

    {
      "self"    => "/api/articles/#{@id}/relationships/author",
      "related" => "/api/articles/#{@id}/author",
    }
  end
end

private struct CreateArticleAttrs
  include JSON::Serializable

  getter title : String
  getter status : String?
end

private struct UpdateArticleAttrs
  include JSON::Serializable

  getter title : String?
  getter status : String?
end

private record StoredArticle, id : Int32, title : String, status : String, author_id : Int32

class ArticlesDemoApp
  def initialize
    @authors = {
      1 => ExampleAuthor.new(1, "Dan Gebhardt", "@dgeb"),
      2 => ExampleAuthor.new(2, "Ada Lovelace", "@ada"),
    }
    @articles = [
      StoredArticle.new(1, "JSON:API v1.1 in Crystal", "published", 1),
      StoredArticle.new(2, "Zero-Allocation Streaming", "draft", 2),
    ]
    @next_id = 3
  end

  def call(context : HTTP::Server::Context) : Nil
    case {context.request.method, context.request.path}
    when {"GET", "/api/articles"}
      list_articles(context)
    when {"POST", "/api/articles"}
      create_article(context)
    else
      if id = patch_article_id(context.request)
        update_article(context, id)
      else
        render_not_found(context)
      end
    end
  rescue ex : JSONAPI::Error
    JSONAPI.render_error(context, ex)
  end

  private def list_articles(context : HTTP::Server::Context) : Nil
    query = JSONAPI.parse_query(context.request).validate!(
      allowed_includes: ["author"],
      allowed_sorts: ["title", "id"],
      allowed_filters: ["status"],
      allowed_fields: {"articles" => ["title", "status", "author"], "people" => ["name", "twitter"]},
      strict_params: true,
    )

    filtered = filter_articles(query.filter["status"]?)
    resources = filtered.map { |row| present_article(row, include_author: query.include?("author")) }
    links = JSONAPI::PaginationLinks.build(
      "/api/articles",
      page: query.page_number || 1,
      per_page: query.page_size || 20,
      total_count: resources.size,
      query: context.request.query_params,
    )

    JSONAPI.render(context, resources, query: query, links: links, meta: JSONAPI.meta(total: resources.size))
  end

  private def create_article(context : HTTP::Server::Context) : Nil
    body = context.request.body || raise JSONAPI::DeserializationError.new("Request body is required")
    input = JSONAPI.deserialize(body, expected_type: "articles")
    attrs = input.attributes_as(CreateArticleAttrs)
    author_id = input.relationship_id("author").try(&.to_i?) || 1

    stored = StoredArticle.new(@next_id, attrs.title, attrs.status || "draft", author_id)
    @next_id += 1
    @articles << stored

    JSONAPI.render(context, present_article(stored, include_author: false), status: HTTP::Status::CREATED)
  end

  private def update_article(context : HTTP::Server::Context, id : Int32) : Nil
    idx = @articles.index { |row| row.id == id }
    return render_not_found(context) unless idx

    body = context.request.body || raise JSONAPI::DeserializationError.new("Request body is required")
    input = JSONAPI.deserialize(body, expected_type: "articles", expected_id: id)
    attrs = input.attributes_as(UpdateArticleAttrs)

    existing = @articles[idx]
    updated = StoredArticle.new(
      id,
      attrs.title || existing.title,
      attrs.status || existing.status,
      input.relationship_id("author").try(&.to_i?) || existing.author_id,
    )
    @articles[idx] = updated

    JSONAPI.render(context, present_article(updated, include_author: false))
  end

  private def patch_article_id(request : HTTP::Request) : Int32?
    return unless request.method == "PATCH"
    return unless request.path.starts_with?("/api/articles/")

    request.path.lchop("/api/articles/").to_i?
  end

  private def filter_articles(status : String?) : Array(StoredArticle)
    return @articles unless status

    @articles.select { |row| row.status == status }
  end

  private def present_article(row : StoredArticle, include_author : Bool) : ExampleArticle
    author = if include_author
               @authors[row.author_id]? || JSONAPI.ref("people", row.author_id)
             else
               JSONAPI.ref("people", row.author_id)
             end
    ExampleArticle.new(row.id, row.title, row.status, author)
  end

  private def render_not_found(context : HTTP::Server::Context) : Nil
    err = JSONAPI::ErrorObject.new(
      status: HTTP::Status::NOT_FOUND,
      code: "not_found",
      title: "Not Found",
      detail: "Route '#{context.request.path}' was not found",
    )
    JSONAPI.render_errors(context, [err], status: HTTP::Status::NOT_FOUND)
  end
end

app = ArticlesDemoApp.new
server = HTTP::Server.new([JSONAPI::MediaTypeHandler.new(prefix: "/api")]) do |context|
  app.call(context)
end

address = server.bind_tcp("127.0.0.1", 8080)
puts "Listening on http://#{address}/api/articles"
server.listen
