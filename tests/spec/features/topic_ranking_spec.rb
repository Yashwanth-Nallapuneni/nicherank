# frozen_string_literal: true

require "rails_helper"
require_relative "../support/ranking_helpers"
require_relative "../support/embedding_helpers"

# Story: As a student, I want the faculty for my search ordered by how much of their work is about my topic,
# with the papers behind each score, so that I can find the right advisor.
RSpec.describe "Topic ranking of faculty", type: :feature do
  include RankingHelpers
  include EmbeddingHelpers

  let!(:uni) { University.create!(openalex_id: "I950001", name: "Northbridge University") }
  let!(:alice) { professor_named("Alice Researcher") }
  let(:topic_query) { "teaching robots by showing them" }

  def professor_named(name)
    @professor_seq = (@professor_seq || 0) + 1
    Professor.create!(openalex_id: "A9501#{@professor_seq}", name: name, title: "Professor", university_id: uni.id, match_confidence: "manual")
  end

  def paper_by(professor, title, vector)
    @paper_seq = (@paper_seq || 0) + 1
    paper = Paper.create!(openalex_id: "W9501#{@paper_seq}", title: title, year: 2024, venue: "NeurIPS", paper_type: "conference-paper",
                          venue_tier: "A*", venue_tier_source: "core2023", citations: 0)
    Authorship.create!(professor_id: professor.id, paper_id: paper.id)
    embed_paper!(paper, vector)
    paper
  end

  def reranker_scores(scores) = stub_query_embedding({ topic_query => concept_vector(0) }, scores)

  def search(query)
    open_rankings
    fill_in "Search papers", with: query
    click_button "Search"
  end

  def card_names = all('#faculty-in-papers [data-testid="faculty-result"] h3').map(&:text)

  before do
    paper_by(alice, "Imitation learning from human video", concept_vector(0))
    paper_by(alice, "Query optimization for column stores", concept_vector(2))
    stub_query_embedding(topic_query => concept_vector(0))
  end

  it "orders the faculty cards by topic score, with each card's strongest papers and a per-paper breakdown" do
    bob = professor_named("Bob Newcomer")
    paper_by(bob, "Learning from kinesthetic teaching", concept_vector(0))
    search(topic_query)

    expect(page).to have_css("h2", text: "Faculty working on this topic")
    expect(card_names).to eq(["Alice Researcher", "Bob Newcomer"])
    within(first('#faculty-in-papers [data-testid="faculty-result"]')) do
      expect(page).to have_text("2 matching papers · latest 2024")
      expect(page).to have_css("summary", exact_text: "Why this match?")
      expect(page).to have_css('[data-testid="topic-professor-score"]', text: /\d/, visible: :all)
      expect(page).to have_link("Imitation learning from human video")
      expect(all('[data-testid="score-breakdown"] li', visible: :all).size).to eq(2)
    end
    within('[data-testid="topic-university"]') do
      expect(page).to have_css("h3", exact_text: "Northbridge University")
      expect(page).to have_text("Alice Researcher and Bob Newcomer")
      expect(page).to have_text("2 matching faculty members")
      click_link "View matching faculty"
    end
    expect(page).to have_select("School", selected: uni.name)
    expect(page).to have_field("Search papers", with: topic_query)
  end

  it "lists faculty from the matching papers when the query matches no research" do
    reranker_scores("Imitation learning from human video" => 0.3, "Query optimization for column stores" => 0.2)
    search(topic_query)

    expect(page).to have_css("h2", text: "Faculty in matching papers")
    expect(page).not_to have_css('[data-testid="topic-score"]')
    expect(page).not_to have_css('[data-testid="topic-universities"]')
  end

  it "lists a professor's papers on the topic, best match first, with a timeline and match percentages" do
    reranker_scores("Imitation learning from human video" => 0.9, "Query optimization for column stores" => 0.8)
    search(topic_query)
    within("#faculty-in-papers") { click_link "Alice Researcher" }

    expect(page).to have_css("h2", text: "Papers on “#{topic_query}”")
    expect(page).to have_text("2 matching papers · latest 2024")
    expect(page).to have_css('[data-testid="topic-timeline"] li', text: "2024 · 2 papers", visible: :all)
    rows = all('[data-testid="professor-topic-paper"]')
    expect(rows.map { |row| row.find('[data-testid="paper-title"]').text }).to eq(["Imitation learning from human video", "Query optimization for column stores"])
    expect(rows.map { |row| row.find('[data-testid="topic-match"]').text }).to eq(%w[90% 80%])
    click_link "Back to matching faculty"
    expect(card_names.first).to eq("Alice Researcher")
  end

  it "says when a professor has no papers on the topic" do
    bob = professor_named("Bob Systems")
    paper_by(bob, "Join ordering for column stores", concept_vector(2))
    reranker_scores("Join ordering for column stores" => 0.3)
    visit professor_path(bob, q: topic_query)

    expect(page).to have_css('[data-testid="no-topic-papers"]', text: "No papers by Bob Systems on “#{topic_query}”")
  end

  it "shows no topic papers after a search for the professor's name" do
    visit professor_path(alice, q: "Alice Researcher", return_to: "faculty_matches")

    expect(page).to have_css("h1", text: "Alice Researcher")
    expect(page).not_to have_css('[data-testid="no-topic-papers"]')
    expect(page).not_to have_css('[data-testid="professor-topic-papers"]')
  end

  it "shows similar professors before the general publication list and keeps the search context" do
    paper_by(professor_named("Bob Similar"), "Imitation from demonstrations", concept_vector(0, toward: 2, weight: 1.0))
    paper_by(professor_named("Carol Distant"), "Sparse linear algebra", concept_vector(4))
    ProfessorEmbedding.rebuild
    visit professor_path(alice, q: topic_query, search_school: uni.id, return_to: "faculty_in_papers")

    expect(all('[data-testid="similar-professors"] a').map(&:text)).to eq(["Bob Similar", "Carol Distant"])
    expect(all(".profile h2").map(&:text)).to eq(["Papers on “#{topic_query}”", "Professors with similar research", "Publications"])
    click_link "Bob Similar"
    click_link "Back to matching faculty"
    expect(page).to have_select("School", selected: uni.name)
    expect(page).to have_field("Search papers", with: topic_query)
  end

  it "still shows a professor page when similar professors can't be read" do
    allow(ProfessorEmbedding).to receive(:similar_to).and_raise(ActiveRecord::StatementInvalid, "relation does not exist")
    visit professor_path(alice)

    expect(page).to have_css("h1", text: "Alice Researcher")
    expect(page).not_to have_css('[data-testid="similar-professors"]')
  end

  it "still shows a professor page, with a notice, when search by meaning fails there" do
    allow(Paper).to receive(:query_embedding).and_raise(VoyageClient::Error, "down")
    visit professor_path(alice, q: topic_query)

    expect(page).to have_css("h1", text: "Alice Researcher")
    expect(page).to have_text("Search by meaning is unavailable right now, so papers on your topic are hidden")
    expect(page).not_to have_css('[data-testid="professor-topic-papers"]')
  end
end
