require "rails_helper"

RSpec.describe TopicRanking do
  let(:uni) { University.create!(openalex_id: "I970001", name: "Northbridge University") }

  def professor(name) = Professor.create!(openalex_id: "A97#{name.sum}", name:, title: "Professor", university_id: uni.id, match_confidence: "manual")

  def paper(year:, tier: nil, type: "conference-paper")
    Paper.create!(openalex_id: "W97#{format('%04d', (@seq = (@seq || 0) + 1))}", title: "Paper #{@seq}", year:,
                  venue_tier: tier, paper_type: type)
  end

  def hit(paper, relevance, copies: []) = TopicSearch::Hit.new(paper.id, 0.5 + relevance / 2, relevance, [paper.id, *copies.map(&:id)])

  let(:now) { Date.current.year }
  let(:alice) { professor("Alice") }
  let(:bob) { professor("Bob") }

  it "adds up relevance x recency x venue x role over each professor's papers" do
    fresh_top = paper(year: now, tier: "A*")
    old_untiered = paper(year: now - 6, tier: nil)
    preprint = paper(year: now, type: "preprint")
    Authorship.create!(professor: alice, paper: fresh_top, position: "last")
    Authorship.create!(professor: alice, paper: old_untiered, position: "middle")
    Authorship.create!(professor: bob, paper: preprint, position: "first")

    rows = described_class.new([hit(fresh_top, 1.0), hit(old_untiered, 0.5), hit(preprint, 1.0)]).rows

    # Alice: 1.0 x 1.0 x 1.0 x 1.0  +  0.5 x 0.75 (one half-life old) x 0.7 (untiered) x 0.6 (middle author)
    expect(rows.map { |r| [r.rank, r.professor, r.score] }).to eq([[1, alice, (1.0 + 0.5 * 0.75 * 0.7 * 0.6).round(2)], [2, bob, 0.5]])
    expect(rows.first.contributions.map(&:paper)).to eq([fresh_top, old_untiered]) # strongest first, for the breakdown
    expect(rows.first.contributions.last).to have_attributes(relevance: 0.5, recency: 0.75, venue: 0.7, role: 0.6)
  end

  it "credits every professor on a shared paper and caps the list" do
    shared = paper(year: now, tier: "A")
    [alice, bob].each { |p| Authorship.create!(professor: p, paper: shared, position: "last") }
    expect(described_class.new([hit(shared, 1.0)]).rows.map(&:score)).to eq([0.85, 0.85])
    expect(described_class.new([hit(shared, 1.0)]).rows(limit: 1).size).to eq(1)
  end

  it "gives a professor listed on several copies of a work their strongest role" do
    kept = paper(year: now, tier: "A*")
    copy = paper(year: now, tier: "A*")
    Authorship.create!(professor: alice, paper: kept, position: "middle")
    Authorship.create!(professor: alice, paper: copy, position: "first")
    rows = described_class.new([hit(kept, 1.0, copies: [copy])]).rows
    expect(rows.map { |r| [r.professor, r.contributions.map(&:role)] }).to eq([[alice, [1.0]]])
  end

  it "credits authors of a duplicate copy, once per professor" do
    kept = paper(year: now, tier: "A*")
    copy = paper(year: now, tier: "A*")
    Authorship.create!(professor: alice, paper: kept, position: "last")
    [alice, bob].each { |p| Authorship.create!(professor: p, paper: copy, position: "last") }
    rows = described_class.new([hit(kept, 1.0, copies: [copy])]).rows
    expect(rows.map { |r| [r.professor, r.score, r.contributions.map(&:paper)] }).to eq([[alice, 1.0, [kept]], [bob, 1.0, [kept]]])
  end

  it "ranks universities by unique matching faculty, counting a prolific professor once" do
    other = University.create!(openalex_id: "I970002", name: "Southfield University")
    carol = Professor.create!(openalex_id: "A97888", name: "Carol", title: "Professor", university_id: other.id, match_confidence: "manual")
    shared = paper(year: now, tier: "A*")
    solo = paper(year: now, tier: "A")
    Authorship.create!(professor: alice, paper: shared, position: "middle")
    Authorship.create!(professor: bob, paper: shared, position: "last")
    Authorship.create!(professor: carol, paper: shared, position: "last")
    Authorship.create!(professor: carol, paper: solo, position: "last")

    rows = described_class.new([hit(shared, 1.0), hit(solo, 1.0)]).universities
    expect(rows.map { |row| [row.university, row.professors] }).to eq([[uni, 2], [other, 1]])
    expect(rows.map { |row| row.faculty.map { |member| [member.id, member.name] } }).to eq(
      [[[bob.id, bob.name], [alice.id, alice.name]], [[carol.id, carol.name]]]
    )
  end

  describe "venue weights" do
    def rating(venue, source, grade, kind)
      VenueRating.create!(venue:, source:, ranking: grade, kind:, match_method: "exact_title")
    end

    def venue_paper(venue, type: "conference-paper", tier: nil)
      paper(year: now, tier:, type:).tap { |p| p.update!(venue:) }
    end

    def contribution(paper)
      Authorship.create!(professor: alice, paper:, position: "last")
      described_class.new([hit(paper, 1.0)]).rows.first.contributions.first
    end

    it "grades a conference paper by its venue's ICORE rating without papers.venue_tier" do
      rating("ICML", "icore2026", "A*", "conference")
      expect(contribution(venue_paper("ICML"))).to have_attributes(venue: 1.0, grade: "A*")
    end

    it "grades a journal article at a SCImago Q1 venue like an A" do
      rating("Journal of Robots", "scimago2025", "Q1", "journal")
      expect(contribution(venue_paper("Journal of Robots", type: "article"))).to have_attributes(venue: 0.85, grade: "Q1")
    end

    it "takes the best of papers.venue_tier and the listed ratings" do
      rating("ICML", "icore2026", "A*", "conference")
      rating("COLT", "icore2026", "B", "conference")
      expect(contribution(venue_paper("ICML", tier: "B"))).to have_attributes(venue: 1.0, grade: "A*")
      expect(contribution(venue_paper("COLT", tier: "A"))).to have_attributes(venue: 0.85, grade: "A")
    end

    it "uses only ratings that apply to the paper's type, as the venue filter does" do
      rating("Journal of Robots", "scimago2025", "Q1", "journal")
      rating("ICML", "icore2026", "A*", "conference")
      expect(contribution(venue_paper("Journal of Robots"))).to have_attributes(venue: 0.7, grade: nil) # conference paper
      expect(contribution(venue_paper("ICML", type: "article"))).to have_attributes(venue: 1.0, grade: "A*")
    end

    it "gives preprints the preprint weight whatever their venue" do
      rating("arXiv", "icore2026", "A*", "conference")
      expect(contribution(venue_paper("arXiv", type: "preprint"))).to have_attributes(venue: 0.5)
    end

    it "gives unrated venues the untiered weight and no grade" do
      expect(contribution(venue_paper("Obscure Workshop"))).to have_attributes(venue: 0.7, grade: nil)
    end
  end

  it "is empty without on-topic papers" do
    expect(described_class.new([]).rows).to eq([])
    expect(described_class.new([]).universities).to eq([])
  end
end
