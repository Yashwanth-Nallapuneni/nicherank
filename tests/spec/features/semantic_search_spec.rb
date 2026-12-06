# frozen_string_literal: true

require "rails_helper"
require_relative "../support/ranking_helpers"
require_relative "../support/embedding_helpers"

RSpec.describe "Default paper search", type: :feature do
  include RankingHelpers
  include EmbeddingHelpers

  let!(:uni) { University.create!(openalex_id: "I950001", name: "Northbridge University") }
  let!(:alice) do
    Professor.create!(openalex_id: "A950001", name: "Alice Researcher", title: "Professor",
                      university_id: uni.id, match_confidence: "manual")
  end

  def store(openalex_id, title, vector)
    paper = Paper.create!(openalex_id: openalex_id, title: title, year: 2024, venue: "NeurIPS",
                          paper_type: "conference-paper", venue_tier: "A*", venue_tier_source: "core2023", citations: 0)
    Authorship.create!(professor_id: alice.id, paper_id: paper.id)
    embed_paper!(paper, vector)
    paper
  end

  before do
    store("W950001", "Imitation learning from human video", concept_vector(0))
    store("W950002", "Query optimization for column stores", concept_vector(2))
    stub_query_embedding("teaching robots by showing them" => concept_vector(0))
  end

  def search(query)
    fill_in "Search papers", with: query
    click_button "Search"
  end

  def titles = all('[data-testid="paper-title"]').map(&:text)

  it "uses the default search even when an old link specifies a mode" do
    visit root_path(q: "teaching robots by showing them", mode: "keyword")
    expect(titles.first).to eq("Imitation learning from human video")
    expect(page).to have_no_field("mode", type: :radio)
  end

  it "keeps meaning matches when sorting and when going back from a professor" do
    open_rankings
    search("teaching robots by showing them")
    select "Year (newest first)", from: "Sort by"
    click_button "Sort"
    expect(titles).to include("Imitation learning from human video")

    within(find('[data-testid="ranking-row"]', text: "Northbridge University")) { click_button "Show faculty" }
    click_link "View papers"
    click_link "Back to rankings"
    expect(titles).to include("Imitation learning from human video")
  end

  it "falls back to keyword results with a notice when the embedding service fails" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(Paper).to receive(:query_embedding).and_raise(VoyageClient::Error, "down")
    open_rankings
    search("query optimization")

    expect(page).to have_text("Search by meaning is unavailable right now")
    expect(titles).to eq(["Query optimization for column stores"])

    stub_query_embedding("query optimization" => concept_vector(0))
    search("query optimization")
    expect(titles).to contain_exactly("Imitation learning from human video", "Query optimization for column stores")
  end

  it "falls back to keyword results when the embeddings table can't be read" do
    allow(Paper).to receive(:semantic_ids).and_raise(ActiveRecord::StatementInvalid, "relation does not exist")
    open_rankings
    search("query optimization")

    expect(page).to have_text("Search by meaning is unavailable right now")
    expect(titles).to eq(["Query optimization for column stores"])
  end

  it "cuts very long searches before they reach the embedding service" do
    long = "robots " * 100
    expect(Paper).to receive(:query_embedding).with(long.strip.first(RankingsController::MAX_QUERY)).and_return(concept_vector(0))
    visit root_path(q: long)
    expect(titles.first).to eq("Imitation learning from human video")
  end
end
