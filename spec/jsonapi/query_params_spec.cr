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
end
