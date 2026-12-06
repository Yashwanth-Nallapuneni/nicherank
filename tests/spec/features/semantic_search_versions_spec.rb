# frozen_string_literal: true

require "rails_helper"
require_relative "../support/ranking_helpers"
require_relative "../support/embedding_helpers"

RSpec.describe "Paper versions in search results", type: :feature do
  include RankingHelpers
  include EmbeddingHelpers

  let!(:uni) { University.create!(openalex_id: "I990001", name: "Northbridge University") }
  let!(:alice) do
    Professor.create!(openalex_id: "A990001", name: "Alice Researcher", title: "Professor",
                      university_id: uni.id, match_confidence: "manual")
  end

  def store(openalex_id, title, vector, type: "conference-paper", year: 2024)
    paper = Paper.create!(openalex_id: openalex_id, title: title, year: year, venue: "NeurIPS", paper_type: type,
                          venue_tier: ("A*" unless type == "preprint"), venue_tier_source: ("core2023" unless type == "preprint"), citations: 0)
    Authorship.create!(professor_id: alice.id, paper_id: paper.id)
    embed_paper!(paper, vector)
    paper
  end

  before do
    # The preprint sits slightly closer to the query than its published version, as often happens.
    store("W990001", "Imitation learning from human video", concept_vector(0, toward: 1, weight: 0.1), year: 2024)
    store("W990002", "Imitation Learning from Human Video", concept_vector(0), type: "preprint", year: 2023)
    store("W990003", "Query optimization for column stores", concept_vector(2))
    stub_query_embedding("teaching robots by showing them" => concept_vector(0))
  end

  def titles = all('[data-testid="paper-title"]').map(&:text)

  it "lists a work once, in its published version, and names the version it left out" do
    visit root_path(q: "teaching robots by showing them")

    expect(titles).to eq(["Imitation learning from human video", "Query optimization for column stores"])
    within(first('[data-testid="paper-result"]')) do
      expect(page).to have_css('[data-testid="other-versions"]', exact_text: "Also listed as preprint (2023)")
    end
    expect(page).to have_css('[data-testid="other-versions"]', count: 1)
  end

  it "reuses the ranking of distinct works when paging and sorting" do
    stub_const("Paper::SEARCH_LIMIT", 1)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    expect(Paper).to receive(:hybrid_ids).once.and_call_original
    visit root_path(q: "teaching robots by showing them")

    expect(page).to have_text("Showing the top 1 of 2 matching papers")
    click_link "Next"
    expect(titles).to eq(["Query optimization for column stores"])
    select "Year (oldest first)", from: "Sort by"
    click_button "Sort"
    expect(page).to have_select("Sort by", selected: "Year (oldest first)")
  end

  it "applies venue ratings before collapsing versions" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    Paper.find_by!(openalex_id: "W990003").update!(venue: "Unrated venue")
    store("W990004", "Imitation learning from human video", concept_vector(0, toward: 1, weight: 0.2), type: "article", year: 2025)
    VenueRating.create!(venue: "NeurIPS", source: "icore2026", ranking: "A*", kind: "conference", match_method: "exact_title")
    VenueRating.create!(venue: "NeurIPS", source: "era2010", ranking: "A", kind: "journal", match_method: "exact_title")

    visit root_path(q: "teaching robots by showing them")
    expect(titles).to include("Query optimization for column stores")
    visit root_path(q: "teaching robots by showing them", venue_rating: "rated")
    expect(titles).to eq(["Imitation learning from human video"])
    expect(page).to have_css('[data-testid="other-versions"]', exact_text: "Also listed as article (2025)")
    expect(page).to have_css('.venue-rating', exact_text: "ICORE 2026 · A*")
  end
end
