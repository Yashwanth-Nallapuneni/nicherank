require "rails_helper"
require_relative "../support/embedding_helpers"

RSpec.describe "Faculty closest to saved papers", type: :request do
  include EmbeddingHelpers

  let(:uni) { University.create!(openalex_id: "I962001", name: "Northbridge University") }
  let(:alice) do
    Professor.create!(openalex_id: "A962001", name: "Alice Researcher", title: "Professor", university: uni, match_confidence: "manual")
  end
  let(:paper) do
    Paper.create!(openalex_id: "W962001", title: "Robot grasping", year: 2023, paper_type: "article").tap do |paper|
      Authorship.create!(professor: alice, paper: paper)
      embed_paper!(paper, concept_vector(0))
    end
  end

  before do
    paper
    ProfessorEmbedding.rebuild
  end

  it "lists the closest faculty with links to their profiles and save buttons" do
    get "/saved/closest-faculty", params: { papers: [paper.id.to_s] }

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Alice Researcher", "Northbridge University", 'data-save-type="faculty"')
    expect(response.body).not_to include("<html")
  end

  it "makes no call to the embedding service" do
    expect(VoyageClient).not_to receive(:embed)

    get "/saved/closest-faculty", params: { papers: [paper.id.to_s] }
  end

  it "explains when there is nothing to compare" do
    get "/saved/closest-faculty"

    expect(response.body).to include("None of your saved papers has a research profile yet")
  end

  it "ignores malformed ids instead of failing" do
    get "/saved/closest-faculty?papers[]=abc&papers[]=-1&papers[][x]=1&papers[]=#{paper.id}"
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Alice Researcher")

    get "/saved/closest-faculty?papers[a]=1"
    expect(response).to have_http_status(:ok)
  end
end
