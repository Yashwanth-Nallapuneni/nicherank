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

  describe "professor page" do
    let(:professor) do
      university = University.create!(openalex_id: "I970001", name: "Northbridge University")
      Professor.create!(openalex_id: "A970001", name: "Ada Park", university: university,
                        title: "Professor", match_confidence: "manual")
    end

    %w[q[]=graph q[a]=graph].each do |param|
      it "renders with #{param} and leaves it out of the back link" do
        get "/professors/#{professor.id}?#{param}"

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("graph")
      end
    end

    it "keeps a plain search in the back link" do
      get "/professors/#{professor.id}?q=graph"

      expect(response.body).to include("q=graph")
    end
  end
end
