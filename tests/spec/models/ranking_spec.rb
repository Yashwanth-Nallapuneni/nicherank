require "rails_helper"

RSpec.describe Ranking do
  let!(:north) { University.create!(openalex_id: "I920001", name: "Northbridge University") }
  let!(:lake) { University.create!(openalex_id: "I920002", name: "Lakeside University") }
  let!(:alice) { professor("A920001", "Alice", north) }
  let!(:dana) { professor("A920002", "Dana", north) }
  let!(:ben) { professor("A920003", "Ben", lake) }

  def professor(id, name, university)
    Professor.create!(openalex_id: id, name: name, title: "Professor",
                      university_id: university.id, match_confidence: "manual")
  end

  def paper(authors, year: 2022, venue: "NeurIPS", type: "conference-paper", title: "Paper #{@n = (@n || 0) + 1}")
    p = Paper.create!(openalex_id: "W92#{format('%04d', (@seq = (@seq || 0) + 1))}", title: title,
                      year: year, venue: venue, paper_type: type)
    Array(authors).each { |a| Authorship.create!(professor_id: a.id, paper_id: p.id) }
    p
  end

  def ranking(**params) = described_class.new(RankingFilters.new(params))
  def scores(r = ranking) = r.rows.to_h { |row| [row.university.name, row.score] }

  it "splits a paper's credit between roster co-authors at different schools" do
    paper([alice, ben])
    expect(scores).to eq("Northbridge University" => 0.5, "Lakeside University" => 0.5)
    paper([alice, dana, ben])
    expect(scores).to eq("Northbridge University" => 1.17, "Lakeside University" => 0.83)
  end

  it "gives a school full credit when both co-authors are its own" do
    paper([alice, dana])
    expect(scores).to eq("Northbridge University" => 1.0)
  end

  it "counts only conference papers and articles" do
    paper(alice, type: "article")
    paper(alice, type: "preprint")
    paper(ben, type: "book-chapter")
    expect(scores).to eq("Northbridge University" => 1.0)
  end

  it "treats the year range as inclusive" do
    [2018, 2019, 2021, 2022].each { |y| paper(alice, year: y) }
    expect(scores(ranking(from: "2019", to: "2021"))).to eq("Northbridge University" => 2.0)
  end

  it "filters by area through a case-insensitive venue match" do
    paper(alice, venue: "neurips")
    paper(ben, venue: "SIGMOD")
    paper(ben, venue: "Some Workshop")
    expect(scores(ranking(areas: ["Machine learning"]))).to eq("Northbridge University" => 1.0)
    expect(scores(ranking(areas: ["Databases"]))).to eq("Lakeside University" => 1.0)
  end

  it "gives tied schools the same rank, ordered by name" do
    paper(alice)
    paper(ben)
    rows = ranking.rows
    expect(rows.map { |r| [r.rank, r.university.name] })
      .to eq([[1, "Lakeside University"], [1, "Northbridge University"]])
  end

  it "ranks the higher score first with the next rank number" do
    paper(alice)
    paper(dana)
    paper(ben)
    expect(ranking.rows.map { |r| [r.rank, r.university.name, r.score] })
      .to eq([[1, "Northbridge University", 2.0], [2, "Lakeside University", 1.0]])
  end

  it "lists only faculty who contributed under the filters" do
    paper(alice, venue: "NeurIPS")
    paper(dana, venue: "SIGMOD")
    expect(ranking.faculty(north)).to eq([alice, dana])
    expect(ranking(areas: ["Machine learning"]).faculty(north)).to eq([alice])
  end

  it "returns a professor's papers under the filters, newest first" do
    old = paper(alice, year: 2016, title: "Old")
    recent = paper(alice, year: 2023, title: "Recent")
    paper(alice, year: 2023, venue: "SIGMOD", title: "Database")
    paper(alice, year: 2023, type: "preprint", title: "Draft")
    expect(ranking(areas: ["Machine learning"]).papers_for(alice)).to eq([recent, old])
    expect(ranking.papers_for(alice).first.has_attribute?(:abstract)).to be(false)
    expect(ranking(areas: ["Machine learning"], from: "2020").papers_for(alice)).to eq([recent])
  end

  it "sorts institution names case-insensitively" do
    north.update!(name: "alpha University")
    paper(alice)
    paper(ben)

    expect(ranking(institution_sort: "name").rows.map(&:university)).to eq([north, lake])
  end

  context "with precomputed credits" do
    def refresh_credits
      Paper.connection.execute(Rails.root.join("db/university_ranking_credits.sql").read)
    end

    it "uses the same credits and filters as the live ranking" do
      paper([alice, dana, ben], venue: "NeurIPS")
      paper(ben, year: 2023, venue: "SIGMOD")
      paper(dana, year: 2023, venue: "NeurIPS", type: "preprint")
      VenueRating.create!(venue: "NeurIPS", kind: "conference", source: "icore2026", ranking: "A*", match_method: "exact_title")

      cases = [ranking, ranking(areas: ["Machine learning"], to: "2022", venue_rating: "icore2026:A*"),
               ranking(areas: ["Databases"], from: "2023", venue_rating: "unrated"), ranking(to: "2015")]
      expected = cases.map { |candidate| candidate.send(:live_scores) }
      refresh_credits

      cases.zip(expected).each do |candidate, live|
        expect(candidate).not_to receive(:live_scores)
        actual = candidate.rows.to_h { |row| [row.university.id, row.score] }
        expect(actual).to eq(live.transform_values { |score| score.to_f.round(2) })
      end
    end

    it "uses live scores after a source changes and returns to precomputed scores after refresh" do
      publication = paper([alice, ben])
      refresh_credits
      expect(scores).to eq("Northbridge University" => 0.5, "Lakeside University" => 0.5)

      ben.update!(university: north)
      expect(scores).to eq("Northbridge University" => 1.0)
      refresh_credits

      Authorship.where(paper_id: publication.id, professor_id: alice.id).delete_all
      publication.update!(year: 2023)
      expect(scores(ranking(from: "2023"))).to eq("Northbridge University" => 1.0)
      expect(scores(ranking(to: "2022"))).to be_empty

      refresh_credits
      candidate = ranking(from: "2023")
      expect(candidate).not_to receive(:live_scores)
      expect(scores(candidate)).to eq("Northbridge University" => 1.0)
    end

    it "uses live scores when the summary is present without data after a schema-only restore" do
      paper(alice)
      refresh_credits
      Paper.connection.execute("REFRESH MATERIALIZED VIEW public.university_ranking_credits WITH NO DATA")

      expect(scores).to eq("Northbridge University" => 1.0)
    end

    it "fails immediately when another transaction is writing ranking data" do
      # The test transaction already holds a write lock from creating the professors.
      connection_options = Paper.connection.raw_connection.conninfo_hash.compact_blank
      PG.connect(connection_options) do |refresh_connection|
        expect do
          refresh_connection.transaction do |connection|
            connection.exec("SET LOCAL statement_timeout = '2s'")
            connection.exec(Rails.root.join("db/university_ranking_credits.sql").read)
          end
        end.to raise_error(PG::LockNotAvailable)
      end
    end
  end

  context "with a cache" do
    include ActiveSupport::Testing::TimeHelpers

    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    it "reuses scores for the same filters" do
      paper(alice)
      expect(scores).to eq("Northbridge University" => 1.0)

      paper(ben) # added after caching: not shown until the cache expires
      expect(scores).to eq("Northbridge University" => 1.0)
      travel(Ranking::CACHE_FOR + 1.second) do
        expect(scores).to eq("Northbridge University" => 1.0, "Lakeside University" => 1.0)
      end
    end

    it "keeps separate scores for each filter that changes the ranking" do
      paper(alice, year: 2019, venue: "NeurIPS")
      paper(ben, year: 2023, venue: "SIGMOD")
      paper(dana, year: 2023, venue: "NeurIPS", type: "article")
      VenueRating.create!(venue: "SIGMOD", kind: "conference", source: "icore2026", ranking: "A*", match_method: "exact_title")
      expect(scores).to eq("Northbridge University" => 2.0, "Lakeside University" => 1.0) # warm the cache

      expect(scores(ranking(from: "2020"))).to eq("Northbridge University" => 1.0, "Lakeside University" => 1.0)
      expect(scores(ranking(to: "2020"))).to eq("Northbridge University" => 1.0)
      expect(scores(ranking(areas: ["Databases"]))).to eq("Lakeside University" => 1.0)
      expect(scores(ranking(venue_rating: "rated"))).to eq("Lakeside University" => 1.0)
    end

    it "shares scores between display orders, which do not change scores" do
      paper(alice)
      scores
      expect(Authorship).not_to receive(:from)

      expect(ranking(institution_sort: "name").rows.map(&:score)).to eq([1.0])
    end
  end
end
