# frozen_string_literal: true

require "rails_helper"
require_relative "../support/ranking_helpers"
require_relative "../support/embedding_helpers"

# Story: As a student, I want the faculty for my search ordered by how much of their work is about my topic,
# with the papers that connect them to the query, so that I can find the right advisor.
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

  it "starts with schools and shows ranked faculty with evidence after choosing a school" do
    stub_const("TopicSearch::CANDIDATES", 2)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    bob = professor_named("Bob Newcomer")
    paper_by(bob, "Learning from kinesthetic teaching", concept_vector(0))
    search(topic_query)

    expect(page).to have_css("h2", exact_text: "Schools by matching faculty")
    expect(page).to have_no_css("#faculty-in-papers")
    within('[data-testid="topic-university"]') do
      expect(page).to have_css("h3", exact_text: "Northbridge University")
      expect(page).to have_text("Alice Researcher and Bob Newcomer")
      expect(page).to have_text("2 matching faculty members")
      click_link "View matching faculty"
    end
    expect(page).to have_select("School", selected: uni.name)
    expect(page).to have_field("Search papers", with: topic_query)
    expect(page).to have_css("h2", exact_text: "Matching faculty at Northbridge University")
    expect(card_names).to eq(["Alice Researcher", "Bob Newcomer"])
    within(first('#faculty-in-papers [data-testid="faculty-result"]')) do
      expect(page).to have_text("2 matching papers · latest 2024")
      expect(page).to have_link("Imitation learning from human video")
      click_link alice.name
    end
    expect(page).to have_text("2 matching papers · latest 2024")
    expect(page).to have_css('[data-testid="professor-topic-paper"]', count: 2)
    expect(VoyageClient).to have_received(:rerank).twice
  end

  it "returns to the same school page after exploring a school's faculty profile" do
    stub_const("RankingsController::SCHOOLS_PER_PAGE", 1)
    second_school = University.create!(openalex_id: "I950002", name: "Southfield University")
    bob = professor_named("Bob Newcomer")
    bob.update!(university: second_school)
    paper_by(bob, "Learning from kinesthetic teaching", concept_vector(0))
    search(topic_query)

    expect(page).to have_text("Showing 1–1 of 2 matching schools")
    click_link "Next schools"
    expect(page).to have_text("Showing 2–2 of 2 matching schools")
    click_link "View matching faculty"
    within("#faculty-in-papers") { click_link bob.name }
    click_link "Back to matching faculty"
    click_link "Back to schools"
    expect(page).to have_text("Showing 2–2 of 2 matching schools")
    expect(page).to have_css('#topic-schools h3', exact_text: second_school.name)
    row = "#topic_school_university_#{second_school.id}"
    within(row) { click_link bob.name }
    expect(page).to have_css("h1", exact_text: bob.name)
    click_link "Back to schools"
    expect(URI.parse(current_url).fragment).to eq(row.delete_prefix("#"))
    expect(page).to have_text("Showing 2–2 of 2 matching schools")
    expect(page).to have_css(row, text: bob.name)
  end

  it "labels broader faculty and papers when the query has no close topic match" do
    reranker_scores("Imitation learning from human video" => 0.3, "Query optimization for column stores" => 0.2)
    search(topic_query)

    expect(page).to have_text("No close topic match.")
    expect(page).to have_link("Refine search", href: "#q")
    expect(page).to have_css("h2", text: "Faculty in broader paper matches")
    expect(page).not_to have_css(".topic-faculty-context")
    expect(page).not_to have_css('[data-testid="topic-universities"]')
  end

  it "separates broader schools and drops the previous school when starting a new query" do
    second_school = University.create!(openalex_id: "I950002", name: "Southfield University")
    bob = professor_named("Bob Systems")
    bob.update!(university: second_school)
    paper_by(bob, "Distributed database indexing", concept_vector(2))
    other_query = "database indexing"
    stub_query_embedding({ topic_query => concept_vector(0), other_query => concept_vector(2) },
                         "Distributed database indexing" => 0.3)

    search(topic_query)
    expect(page).to have_css('optgroup[label="Close topic matches"] option', exact_text: uni.name)
    expect(page).to have_css('optgroup[label="Broader paper matches"] option', exact_text: second_school.name)
    select second_school.name, from: "School"
    select "2024", from: "From year"
    select "2024", from: "To year"
    click_button "Apply filters"
    expect(page).to have_text("No close topic match at Southfield University.")
    expect(page).to have_css("h2", exact_text: "Faculty in broader paper matches at Southfield University")

    fill_in "Search papers", with: other_query
    click_button "Search", exact: true
    expect(page).to have_select("School", selected: "All schools")
    expect(page).to have_select("From year", selected: "2024")
    expect(page).to have_select("To year", selected: "2024")
    expect(page).to have_css("h2", exact_text: "Schools by matching faculty")
  end

  it "uses the chosen years for topic matches, faculty evidence, and the professor's topic papers" do
    paper_by(alice, "Recent methods for imitation learning", concept_vector(0)).update!(year: 2025)
    search(topic_query)
    expect(page).to have_link("Imitation learning from human video")
    select "2025", from: "From year"
    select "2025", from: "To year"
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(SemanticIndex).to receive(:nearest).and_call_original
    click_button "Apply filters"
    expect(page).to have_no_link("Imitation learning from human video")
    click_link "View matching faculty"
    within("#faculty-in-papers") do
      expect(page).to have_text("1 matching paper · latest 2025")
      expect(page).to have_link("Recent methods for imitation learning")
    end
    expect(SemanticIndex).to have_received(:nearest).twice
    within("#faculty-in-papers") { click_link alice.name }
    expect(page).to have_link("Recent methods for imitation learning")
    expect(page).to have_no_link("Imitation learning from human video")
    expect(SemanticIndex).to have_received(:nearest).twice
  end

  it "lists a professor's papers on the topic, best match first, with match percentages" do
    collaborator = professor_named("Dana Collaborator")
    Authorship.create!(professor: collaborator, paper: Paper.find_by!(title: "Imitation learning from human video"))
    reranker_scores("Imitation learning from human video" => 0.9, "Query optimization for column stores" => 0.8)
    search(topic_query)
    click_link "View matching faculty"
    within(find("#faculty-in-papers h3", exact_text: alice.name)) { click_link alice.name }

    expect(page).to have_css("h2", text: "Papers on “#{topic_query}”")
    expect(page).to have_no_css('[data-testid="professor-papers"]')
    expect(page).to have_text("2 matching papers · latest 2024")
    rows = all('[data-testid="professor-topic-paper"]')
    expect(rows.map { |row| row.find('[data-testid="paper-title"]').text }).to eq(["Imitation learning from human video", "Query optimization for column stores"])
    expect(rows.map { |row| row.find('[data-testid="topic-match"]').text }).to eq(%w[90% 80%])
    within(rows.first.find(".paper-authorship")) do
      expect(all('[data-testid="paper-author"] a:first-child').map(&:text)).to eq([alice.name, collaborator.name])
      expect(page).to have_link(collaborator.name, href: /#{professor_path(collaborator)}/)
    end
    click_link "Back to matching faculty"
    expect(card_names.first).to eq("Alice Researcher")
  end

  it "says when a professor has no papers on the topic" do
    bob = professor_named("Bob Systems")
    paper_by(bob, "Join ordering for column stores", concept_vector(2))
    reranker_scores("Join ordering for column stores" => 0.3)
    visit professor_path(bob, q: topic_query)

    expect(page).to have_css('[data-testid="no-topic-papers"]', text: "No papers by Bob Systems on “#{topic_query}”")
    expect(page).to have_css('[data-testid="professor-papers"]', text: "Join ordering for column stores")
  end

  it "shows no topic papers after a search for the professor's name" do
    visit professor_path(alice, q: "Alice Researcher", return_to: "faculty_matches")

    expect(page).to have_css("h1", text: "Alice Researcher")
    expect(page).not_to have_css('[data-testid="no-topic-papers"]')
    expect(page).not_to have_css('[data-testid="professor-topic-papers"]')
  end

  it "lists preprints and other venues when opening publications from a name search" do
    paper_by(alice, "Robot learning without a simulator", concept_vector(0)).update!(paper_type: "preprint", venue: "arXiv")
    paper_by(alice, "Open questions in robot learning", concept_vector(0)).update!(paper_type: "article", venue: "Research notes")
    paper_by(professor_named("Bob Newcomer"), "A different robotics paper", concept_vector(0))
    VenueRating.create!(venue: "NeurIPS", kind: "conference", source: "icore2026", ranking: "A*", match_method: "exact_title")
    expect(Paper).not_to receive(:hybrid_versions)
    search(alice.name)
    expect(page).to have_css("h2", text: "Recent publications by Alice Researcher")
    expect(page).to have_no_link("A different robotics paper")
    expect(page).to have_no_css('[data-testid="paper-results"]')
    click_link "View all publications"

    within('[data-testid="professor-papers"]') do
      expect(page).to have_link("Robot learning without a simulator")
      expect(page).to have_link("Open questions in robot learning")
      expect(page).to have_link("Imitation learning from human video")
    end

    visit publications_professor_path(alice, venue_rating: "icore2026:A*")
    within('[data-testid="professor-papers"]') do
      expect(page).to have_link("Imitation learning from human video")
      expect(page).to have_no_link("Robot learning without a simulator")
      expect(page).to have_no_link("Open questions in robot learning")
    end
  end

  it "suggests direct collaborators first after a name search and pages the same recommendations on the profile" do
    collaborator = professor_named("Dana Collaborator")
    published = paper_by(alice, "Imitation learning from human video", concept_vector(2))
    preprint = paper_by(alice, published.title, concept_vector(2))
    preprint.update!(paper_type: "preprint", year: 2023)
    second_work = paper_by(alice, "Query optimization for distributed stores", concept_vector(2))
    [published, preprint, second_work].each { |paper| Authorship.create!(professor: collaborator, paper:) }
    paper_by(alice, "Early experiments in robotics", concept_vector(0)).update!(year: 2022)
    paper_by(alice, "Recent experiments in robotics", concept_vector(0))
    ["Bob Similar", "Carol Similar", "Evan Similar"].each do |name|
      paper_by(professor_named(name), "Robot demonstrations by #{name}", concept_vector(0))
    end
    ProfessorEmbedding.rebuild
    search("Alice Researcher")

    expect(page).to have_css("h2", exact_text: "Researchers similar to Alice Researcher")
    expect(card_names.size).to eq(3)
    expect(card_names.first).to eq(collaborator.name)
    within(first('#faculty-in-papers [data-testid="faculty-result"]')) do
      expect(page).to have_text("Coauthored 2 papers")
      expect(page).to have_link(second_work.title)
      expect(page).to have_css("details summary", exact_text: "Faculty authors (2)")
      within("h3") { click_link collaborator.name }
    end
    expect(page).to have_no_css('[data-testid="professor-topic-papers"]')
    click_link "Back to similar faculty"
    within("#faculty-in-papers") { click_link "Next faculty page" }
    remaining = card_names
    expect(remaining.size).to eq(1)
    expect(remaining).not_to include(collaborator.name)
    within("#faculty-matches") { click_link alice.name }

    within("#related-faculty") do
      expect(all("h3 a").map(&:text).first).to eq(collaborator.name)
      click_link "Next faculty page"
    end
    expect(all('#related-faculty h3 a').map(&:text)).to eq(remaining)
    within('[data-testid="professor-papers"]') do
      expect(page).to have_css('[data-testid="professor-paper"]', count: 5)
      expect(page).to have_link("Recent experiments in robotics")
      expect(page).to have_no_link("Early experiments in robotics")
    end
    click_link "Similar faculty"
    expect(page).to have_current_path(similar_faculty_professor_path(alice), ignore_query: true)
    expect(all('[data-testid="similar-professors"] h3 a').map(&:text)).to include(collaborator.name, *remaining)
    expect(page).to have_css('[data-testid="similar-professors"] [data-testid="faculty-result"]', count: 4)
    expect(page).to have_no_link("Next faculty page")
    click_link "Publications"
    expect(page).to have_current_path(publications_professor_path(alice), ignore_query: true)
    expect(page).to have_css('[data-testid="professor-paper"]', count: 5)
    expect(page).to have_css("details summary", exact_text: "2 other versions")
    expect(page).to have_link("Early experiments in robotics")
    click_link "Back to profile"
    expect(all('#related-faculty h3 a').map(&:text)).to eq(remaining)
    click_link "Back to faculty matches"
    expect(card_names).to eq(remaining)
  end

  it "shows similar professors before the general publication list and keeps the search context" do
    paper_by(professor_named("Bob Similar"), "Imitation from demonstrations", concept_vector(0, toward: 2, weight: 1.0))
    paper_by(professor_named("Carol Distant"), "Sparse linear algebra", concept_vector(4))
    ProfessorEmbedding.rebuild
    visit professor_path(alice, q: topic_query, search_school: uni.id, return_to: "faculty_in_papers")

    expect(all('[data-testid="similar-professors"] h3 a').map(&:text)).to eq(["Bob Similar", "Carol Distant"])
    expect(all(".profile h2").map(&:text)).to eq(["Papers on “#{topic_query}”", "Professors with similar research"])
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
