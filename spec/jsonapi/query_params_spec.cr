require "../spec_helper"

describe JSONAPI::QueryParams do
  it "parses include, fields, sort, filter, and page query parameters" do
    raw = "include=author,comments.author&fields[articles]=title,status&fields[people]=full-name&sort=-created_at,title&filter[status]=published&page[number]=2&page[size]=25"
    query = JSONAPI.parse_query(raw)

    query.includes.should eq(["author", "comments.author"])
    query.include?("comments.author").should be_true
    query.fields["articles"].should eq(["title", "status"])
    query.fieldset_for("people").should eq(["full-name"])
    query.fieldset_for("comments").should be_nil

    query.sort.should eq([
      JSONAPI::SortField.new("created_at", JSONAPI::SortDirection::Desc),
      JSONAPI::SortField.new("title", JSONAPI::SortDirection::Asc),
    ])
    query.sort[0].desc?.should be_true
    query.sort[1].asc?.should be_true

    query.filter.should eq({"status" => "published"})
    query.page_number.should eq(2)
    query.page_size.should eq(25)
    query.page_cursor.should be_nil
  end

  it "validates against allowlists and raises QueryParamError with source.parameter" do
    query = JSONAPI.parse_query("include=secret&sort=-hack&filter[admin]=1&fields[articles]=secret_col")

    error = expect_raises(JSONAPI::QueryParamError) do
      query.validate!(
        allowed_includes: ["author"],
        allowed_sorts: ["title"],
        allowed_filters: ["status"],
        allowed_fields: {"articles" => ["title", "status"]},
      )
    end

    error.http_status.should eq(HTTP::Status::BAD_REQUEST)
    error.errors.size.should eq(4)
    error.errors.map(&.source.try(&.parameter)).should eq([
      "include",
      "sort",
      "filter[admin]",
      "fields[articles]",
    ])
  end

  it "passes validation when all requested parameters are allowed" do
    query = JSONAPI.parse_query("include=author&sort=-title&filter[status]=draft&fields[articles]=title")
    query.validate!(
      allowed_includes: ["author", "comments"],
      allowed_sorts: ["title"],
      allowed_filters: ["status"],
      allowed_fields: {"articles" => ["title", "status"]},
    ).should be(query)
  end

  it "detects unknown spec-reserved all-lowercase query parameters when strict_params is true" do
    custom_allowed = JSONAPI.parse_query("include=author&camelCase=1&custom_flag=true&api-version=2")
    custom_allowed.unknown_params.should eq(["camelCase", "custom_flag", "api-version"])
    custom_allowed.unknown_reserved_params.should be_empty
    custom_allowed.validate!(allowed_includes: ["author"], strict_params: true).should be(custom_allowed)

    reserved = JSONAPI.parse_query("include=author&foo=bar&baz=1&camelCase=ok")
    reserved.unknown_reserved_params.should eq(["foo", "baz"])

    err = expect_raises(JSONAPI::QueryParamError) do
      reserved.validate!(allowed_includes: ["author"], strict_params: true)
    end
    err.http_status.should eq(HTTP::Status::BAD_REQUEST)
    err.errors.map(&.source.try(&.parameter)).should eq(["foo", "baz"])

    allowlist_err = expect_raises(JSONAPI::QueryParamError) do
      reserved.validate!(allowed_includes: ["author"], allowed_params: ["foo"])
    end
    allowlist_err.errors.map(&.source.try(&.parameter)).should eq(["baz", "camelCase"])
  end

  it "validates allowed_page_params and exposes page_offset / page_limit helpers" do
    offset_query = JSONAPI.parse_query("page[offset]=20&page[limit]=10")
    offset_query.page_offset.should eq(20)
    offset_query.page_limit.should eq(10)
    offset_query.validate!(allowed_page_params: ["offset", "limit"]).should be(offset_query)
    offset_query.validate!.should be(offset_query)

    disallowed = JSONAPI.parse_query("page[number]=1&page[cursor]=abc")
    err = expect_raises(JSONAPI::QueryParamError) do
      disallowed.validate!(allowed_page_params: ["number", "size"])
    end
    err.http_status.should eq(HTTP::Status::BAD_REQUEST)
    err.errors.size.should eq(1)
    err.errors[0].code.should eq("invalid_page_parameter")
    err.errors[0].source.try(&.parameter).should eq("page[cursor]")

    empty_allowlist_err = expect_raises(JSONAPI::QueryParamError) do
      JSONAPI.parse_query("page[number]=1").validate!(allowed_page_params: [] of String)
    end
    empty_allowlist_err.errors[0].code.should eq("invalid_page_parameter")
    empty_allowlist_err.errors[0].source.try(&.parameter).should eq("page[number]")

    no_page = JSONAPI.parse_query("include=author")
    no_page.validate!(allowed_page_params: [] of String).should be(no_page)
  end
end
