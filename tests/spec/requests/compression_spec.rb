require "rails_helper"
require "zlib"

RSpec.describe "Response compression", type: :request do
  it "gzips pages for browsers that accept it" do
    get "/", headers: { "Accept-Encoding" => "gzip" }

    expect(response).to have_http_status(:ok)
    expect(response.headers["Content-Encoding"]).to eq("gzip")
    expect(response.headers["Vary"]).to include("Accept-Encoding")
    html = Zlib::GzipReader.new(StringIO.new(response.body)).read
    expect(html).to include("<html")
  end

  it "sends plain pages to clients that do not ask for gzip" do
    get "/"

    expect(response.headers["Content-Encoding"]).to be_nil
    expect(response.body).to include("<html")
  end
end
