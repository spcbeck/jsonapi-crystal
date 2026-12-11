require "http/client"
require "spec"
require "../src/jsonapi"

class AuthorResource
  include JSONAPI::Resource

  jsonapi_type "people"
  jsonapi_attributes :first_name, :twitter
  jsonapi_attribute :full_name, key: "full-name" do
    "#{first_name} #{last_name}"
  end

  getter id : Int32
  getter first_name : String
  getter last_name : String
  getter twitter : String?

  def initialize(@id : Int32, @first_name : String, @last_name : String, @twitter : String? = nil)
  end
end

class CommentResource
  include JSONAPI::Resource

  jsonapi_type "comments"
  jsonapi_attributes :body
  jsonapi_has_one :author

  getter id : Int32
  getter body : String
  getter author : AuthorResource

  def initialize(@id : Int32, @body : String, @author : AuthorResource)
  end
end

class ArticleResource
  include JSONAPI::Resource

  jsonapi_type "articles"
  jsonapi_attributes :title, :status
  jsonapi_has_one :author
  jsonapi_has_many :comments

  getter id : Int32
  getter title : String
  getter status : String
  getter author : JSONAPI::Resource?
  getter comments : Array(JSONAPI::Resource)
  getter self_link : String?

  def initialize(
    @id : Int32,
    @title : String,
    @status : String = "published",
    @author : JSONAPI::Resource? = nil,
    comments : Array(CommentResource) | Array(JSONAPI::Resource) = [] of JSONAPI::Resource,
    @self_link : String? = nil,
  )
    @comments = comments.map { |item| item.as(JSONAPI::Resource) }
  end

  def jsonapi_links : JSONAPI::Links?
    if link = @self_link
      {"self" => link} of String => JSONAPI::Link
    end
  end
end

class RichArticleResource
  include JSONAPI::Resource

  jsonapi_type "articles"
  jsonapi_attributes :title
  jsonapi_has_one :author
  jsonapi_has_one :editor
  jsonapi_has_many :comments

  getter id : Int32
  getter lid : String?
  getter title : String
  getter author : (JSONAPI::Resource | JSONAPI::Relationship)?
  getter editor : JSONAPI::Relationship
  getter comments : Array(CommentResource)

  def initialize(
    @id : Int32,
    @title : String,
    @author : (JSONAPI::Resource | JSONAPI::Relationship)? = nil,
    editor : JSONAPI::Relationship? = nil,
    @comments : Array(CommentResource) = [] of CommentResource,
    @lid : String? = nil,
  )
    @editor = editor || JSONAPI::Relationship.links_only(
      {"related" => "/articles/#{@id}/editor"} of String => JSONAPI::Link
    )
  end

  def jsonapi_lid : String?
    @lid
  end

  def jsonapi_relationship_links(name : String) : JSONAPI::Links?
    return unless name == "author"

    {
      "self"    => "/articles/#{@id}/relationships/author",
      "related" => "/articles/#{@id}/author",
    } of String => JSONAPI::Link
  end

  def jsonapi_relationship_meta(name : String) : JSONAPI::Meta?
    return unless name == "comments"

    {"count" => JSON::Any.new(@comments.size.to_i64)}
  end
end

class CyclicNodeResource
  include JSONAPI::Resource

  jsonapi_type "nodes"
  jsonapi_attributes :label
  jsonapi_has_one :parent

  getter id : String
  getter label : String
  property parent : CyclicNodeResource?

  def initialize(@id : String, @label : String, @parent : CyclicNodeResource? = nil)
  end
end

def dispatch_jsonapi(
  handler : HTTP::Handler,
  method : String,
  path : String,
  headers : HTTP::Headers = HTTP::Headers.new,
  body : String? = nil,
  &block : HTTP::Server::Context ->
) : HTTP::Client::Response
  handler.next = block
  io = IO::Memory.new
  body_io = body ? IO::Memory.new(body) : nil
  if body && !headers.has_key?("Content-Length")
    headers["Content-Length"] = body.bytesize.to_s
  end
  request = HTTP::Request.new(method, path, headers, body: body_io)
  response = HTTP::Server::Response.new(io)
  context = HTTP::Server::Context.new(request, response)
  handler.call(context)
  response.close
  io.rewind
  HTTP::Client::Response.from_io(io)
end
