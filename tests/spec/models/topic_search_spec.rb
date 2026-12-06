require "rails_helper"
require_relative "../support/embedding_helpers"

RSpec.describe TopicSearch do
  include EmbeddingHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:filters) { RankingFilters.new({}) }
  let(:query) { "teaching robots by showing them" }

  def paper(title, axis, toward: nil, weight: 0.0, year: 2022, venue: nil)
    Paper.create!(openalex_id: "W96#{format('%04d', (@seq = (@seq || 0) + 1))}", title:, year:, venue:,
                  paper_type: "article").tap { |p| embed_paper!(p, concept_vector(axis, toward:, weight:)) }
  end

  let!(:robots) { paper("Imitation from video demonstrations", 0, year: 2021) }
  let!(:near_robots) { paper("Policy learning for manipulators", 1, toward: 0, weight: 0.6, year: 2024) }
  let!(:databases) { paper("Robot-free query optimization", 2, year: 2023) }

  before { stub_query_embedding(query => concept_vector(0, toward: 1, weight: 0.2)) }

  it "orders papers by closeness in meaning, even with no shared words" do
    expect(described_class.new(query, filters).paper_ids).to eq([robots.id, near_robots.id, databases.id])
  end

  it "lets the reranker reorder papers and drop off-topic ones" do
    stub_query_embedding({ query => concept_vector(0) },
                         { "Imitation from video demonstrations" => 0.7, "Policy learning for manipulators" => 0.95,
                                   "Robot-free query optimization" => 0.3 })
    hits = described_class.new(query, filters).hits
    expect(hits.map(&:paper_id)).to eq([near_robots.id, robots.id])
    expect(hits.map(&:score)).to eq([0.95, 0.7])
    expect(hits.map(&:relevance)).to match([1.0, be_within(1e-9).of(0.2 / 0.45)])
  end

  it "finds nothing when even the best paper scores below the gate (a query unrelated to research)" do
    stub_query_embedding({ query => concept_vector(0) }, { "Imitation from video demonstrations" => 0.58,
                                                          "Policy learning for manipulators" => 0.55, "Robot-free query optimization" => 0.4 })
    expect(described_class.new(query, filters).hits).to be_empty
  end

  it "keeps a niche topic with a single strong paper" do
    stub_query_embedding({ query => concept_vector(0) }, { "Imitation from video demonstrations" => 0.93,
                                                          "Policy learning for manipulators" => 0.45, "Robot-free query optimization" => 0.4 })
    expect(described_class.new(query, filters).paper_ids).to eq([robots.id])
  end

  it "caches hits, so repeating a search calls neither Voyage nor the index again" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    uni = University.create!(openalex_id: "I960001", name: "Northbridge University")
    alice = Professor.create!(openalex_id: "A960001", name: "Alice", title: "Professor", university_id: uni.id, match_confidence: "manual")
    Authorship.create!(professor: alice, paper: robots, position: "last")
    first = described_class.new(query, filters).professors
    expect(SemanticIndex).not_to receive(:nearest)
    expect(VoyageClient).not_to receive(:rerank)
    expect(described_class.new(query, filters).hits.map(&:paper_id)).to eq([robots.id, near_robots.id, databases.id])
    cached = described_class.new(query, filters).professors # read back from the store (Marshal round trip)
    expect(cached.map { |row| [row.professor.name, row.professor.university.name, row.score] }).to eq([["Alice", "Northbridge University", first.first.score]])
    expect(cached.first.contributions.first.paper.title).to eq("Imitation from video demonstrations")
  end

  it "counts a work stored twice once, keeping the better copy and crediting the authors of both" do
    uni = University.create!(openalex_id: "I960004", name: "Northbridge University")
    alice, bob = %w[Alice Bob].map.with_index do |name, i|
      Professor.create!(openalex_id: "A96010#{i}", name:, title: "Professor", university_id: uni.id, match_confidence: "manual")
    end
    copy = paper("Imitation from video demonstrations!", 0, toward: 1, weight: 0.1, year: 2021)
    Authorship.create!(professor: alice, paper: robots, position: "first")
    Authorship.create!(professor: alice, paper: copy, position: "first")
    Authorship.create!(professor: bob, paper: copy, position: "last")
    search = described_class.new(query, filters)
    expect(search.paper_ids).to eq([copy.id, near_robots.id, databases.id]) # the copy is nearer the query here, so it is kept
    expect(search.hits.first.copy_ids).to contain_exactly(copy.id, robots.id)
    expect(search.professors.map { |row| [row.professor.name, row.contributions.size] }).to contain_exactly(["Alice", 1], ["Bob", 1])
  end

  it "keeps papers with the same title apart when no roster author links them" do
    copy = paper("Imitation from video demonstrations", 0, toward: 1, weight: 0.1, year: 2021)
    expect(described_class.new(query, filters).paper_ids).to include(copy.id, robots.id)
  end

  it "never merges papers whose titles have no letters or digits" do
    blank = Paper.create!(openalex_id: "W969001", title: "???", year: 2022, paper_type: "article").tap { |p| embed_paper!(p, concept_vector(0)) }
    other = Paper.create!(openalex_id: "W969002", title: "!!!", year: 2022, paper_type: "article").tap { |p| embed_paper!(p, concept_vector(0)) }
    expect(described_class.new(query, filters).paper_ids).to include(blank.id, other.id)
  end

  it "keeps a professor's on-topic papers on their page even below the global gate" do
    stub_query_embedding({ query => concept_vector(0) }, { "Imitation from video demonstrations" => 0.9, "Policy learning for manipulators" => 0.55 })
    uni = University.create!(openalex_id: "I960003", name: "Northbridge University")
    carol = Professor.create!(openalex_id: "A960003", name: "Carol", title: "Professor", university_id: uni.id, match_confidence: "manual")
    Authorship.create!(professor: carol, paper: near_robots, position: "last")
    expect(described_class.new(query, filters).papers_by(carol)).to eq([[near_robots, 0.55]])
  end

  it "lists one professor's own papers on the topic with their match scores, even beyond the global candidates" do
    stub_const("TopicSearch::CANDIDATES", 1)
    uni = University.create!(openalex_id: "I960002", name: "Northbridge University")
    bob = Professor.create!(openalex_id: "A960002", name: "Bob", title: "Professor", university_id: uni.id, match_confidence: "manual")
    [near_robots, databases].each { |p| Authorship.create!(professor: bob, paper: p, position: "last") }
    expect(described_class.new(query, filters).paper_ids).to eq([robots.id]) # global pool: one paper
    expect(described_class.new(query, filters).papers_by(bob)).to eq([[near_robots, 0.9], [databases, 0.89]])
  end

  it "respects the years, skips papers without an embedding, and leaves research areas to rankings" do
    unembedded = Paper.create!(openalex_id: "W969999", title: query, year: 2022, paper_type: "article")
    ids = described_class.new(query, RankingFilters.new(from: 2022, to: 2024, areas: [VenueArea.areas.first])).paper_ids
    expect(ids).to eq([near_robots.id, databases.id])
    expect(described_class.new(query, filters).paper_ids).to include(robots.id)
    expect(ids).not_to include(unembedded.id)
  end

  it "keeps the given ranking in ranked_page, one page at a time, or applies a sort" do
    stub_const("Paper::SEARCH_LIMIT", 2)
    ids = [databases.id, robots.id, near_robots.id]
    expect(Paper.ranked_page(ids).to_a).to eq([databases, robots])
    expect(Paper.ranked_page(ids, page: 2).to_a).to eq([near_robots])
    expect(Paper.ranked_page(ids, sort: "year_desc").map(&:year)).to eq([2024, 2023])
    expect(Paper.ranked_page([])).to be_empty
  end

  describe "when the reranker is unavailable" do
    let!(:close) { paper("Grasp planning from demonstrations", 0, toward: 1, weight: 0.2) }

    def rerank_down
      allow(VoyageClient).to receive(:rerank).and_raise(VoyageClient::Error, "down")
    end

    before do
      stub_query_embedding(query => concept_vector(0))
      rerank_down
    end

    it "orders hits by cosine distance and drops papers beyond FALLBACK_SPAN of the nearest" do
      search = described_class.new(query, filters)
      expect(search.reranked?).to be(false)
      expect(search.paper_ids).to eq([robots.id, close.id])
      expect(search.hits.map(&:score)).to match([1.0, be_within(0.001).of(0.98)])
    end

    it "finds nothing when even the nearest paper is farther than FALLBACK_GATE" do
      stub_query_embedding(query => concept_vector(5))
      rerank_down
      search = described_class.new(query, filters)
      expect(search.hits).to be_empty
      expect(search.reranked?).to be(false)
    end

    it "shows a professor none of their papers when even their nearest is farther than FALLBACK_GATE" do
      uni = University.create!(openalex_id: "I960009", name: "Northbridge University")
      dan = Professor.create!(openalex_id: "A960009", name: "Dan", title: "Professor", university_id: uni.id, match_confidence: "manual")
      Authorship.create!(professor: dan, paper: databases, position: "last")
      expect(described_class.new(query, filters).papers_by(dan)).to be_empty
    end

    it "caches the fallback results only for FALLBACK_TTL" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      expect(SemanticIndex).to receive(:nearest).twice.and_call_original
      described_class.new(query, filters).hits
      travel(TopicSearch::FALLBACK_TTL - 1.minute) { described_class.new(query, filters).hits }
      travel(TopicSearch::FALLBACK_TTL + 1.minute) { described_class.new(query, filters).hits }
    end
  end

  it "shares cached results across settings that do not change them, and normalizes the query" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    stub_query_embedding(query => concept_vector(0), "  Teaching ROBOTS by showing them " => concept_vector(0))
    expect(SemanticIndex).to receive(:nearest).twice.and_call_original
    described_class.new(query, RankingFilters.new(institution_sort: "name")).hits
    described_class.new("  Teaching ROBOTS by showing them ", RankingFilters.new({})).hits
    described_class.new(query, RankingFilters.new(venue_rating: "rated")).hits # a different selection: searched again
  end

  it "caches reranked results for CACHE_TTL" do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    expect(SemanticIndex).to receive(:nearest).twice.and_call_original
    described_class.new(query, filters).hits
    travel(TopicSearch::CACHE_TTL - 1.hour) { described_class.new(query, filters).hits }
    travel(TopicSearch::CACHE_TTL + 1.hour) { described_class.new(query, filters).hits }
  end

  describe "venue rating filter" do
    let!(:rated) { paper("Rated robots", 0, venue: "Journal of Robots") }

    before do
      VenueRating.create!(venue: "Journal of Robots", source: "scimago2025", ranking: "Q1", kind: "journal", match_method: "exact_title")
    end

    def ids(rating) = described_class.new(query, RankingFilters.new(venue_rating: rating)).paper_ids

    it "keeps only papers at venues with a listed rating" do
      expect(ids("rated")).to eq([rated.id])
    end

    it "keeps only papers without a listed rating" do
      expect(ids("unrated")).to eq([robots.id, near_robots.id, databases.id])
    end

    it "keeps only papers with the chosen source and grade" do
      expect(ids("scimago2025:Q1")).to eq([rated.id])
      expect(ids("icore2026:A*")).to be_empty
    end
  end

  it "builds the embedding text from title and abstract" do
    expect(PaperEmbedding.text_for("T", "A")).to eq("T\n\nA")
    expect(PaperEmbedding.text_for("T", nil)).to eq("T")
    expect(PaperEmbedding.text_for("T", "x" * 9000).length).to eq(3 + PaperEmbedding::MAX_ABSTRACT)
  end
end
