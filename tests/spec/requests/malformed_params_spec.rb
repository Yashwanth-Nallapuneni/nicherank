require "rails_helper"

# Hand-edited or bot-generated URLs can repeat or nest a parameter (page[]=2, q[a]=b).
# Rails then hands the controller an Array or Parameters instead of a String; the page
# should ignore it rather than fail with a 500.
RSpec.describe "Malformed query parameters", type: :request do
  %w[page[]=2 page[a]=2 expand[]=1 expand[a]=1].each do |param|
    it "renders the rankings page with #{param}" do
      get "/?q=graph&#{param}"

      expect(response).to have_http_status(:ok)
    end
  end
end
