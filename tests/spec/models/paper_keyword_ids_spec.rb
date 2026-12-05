require "rails_helper"

RSpec.describe Paper, ".keyword_ids" do
  # 130 matching papers: rank ties (same title shape), year ties, missing venues,
  # several authors and schools, and rated and unrated venues, so every sort has ties to break.
  before do
    unis = %w[Alpha Beta Gamma].each_with_index.map do |name, i|
      University.create!(openalex_id: "I99000#{i}", name: "#{name} University")
    end
    profs = 6.times.map do |i|
      Professor.create!(openalex_id: "A99000#{i}", name: "Prof #{(70 + (i * 7) % 26).chr}", title: "Professor",
                        university_id: unis[i % 3].id, match_confidence: "manual")
    end
    venues = ["NeurIPS", "ICRA", "Some Workshop", nil]
    130.times do |i|
      paper = Paper.create!(openalex_id: "W99#{format('%04d', i)}", paper_type: i.even? ? "conference-paper" : "article",
                            title: i % 3 == 0 ? "Robotics study #{i % 5}" : "Study #{i % 5}",
                            abstract: "robotics " * (i % 4) + "planning", year: 2015 + i % 9,
                            venue: venues[i % 4])
      profs.sample(1 + i % 2, random: Random.new(i)).each { |p| Authorship.create!(professor_id: p.id, paper_id: paper.id) }
    end
    Paper.create!(openalex_id: "W990999", title: "Unrelated", year: 2020, paper_type: "article") # not matched
    VenueRating.create!(venue: "NeurIPS", kind: "conference", source: "icore2026", ranking: "A*", match_method: "exact_title")
    VenueRating.create!(venue: "ICRA", kind: "journal", source: "era2010", ranking: "A", match_method: "exact_title")
  end

  def paged(ids, page) = Paper.ranked_page(ids.first(Paper::COUNT_CAP), page: page).map(&:id)

  it "lists the same papers in the same order as search, page for page, for every sort and rating filter" do
    Paper::SORTS.each_key do |sort|
      [nil, "rated", "unrated", "icore2026:A*"].each do |rating|
        ids = Paper.keyword_ids("robotics", sort: sort, venue_rating: rating)
        expect(ids.size).to be_positive
        (1..3).each do |page|
          expected = Paper.search("robotics", page: page, sort: sort, venue_rating: rating).map(&:id)
          expect(paged(ids, page)).to eq(expected), "sort=#{sort} rating=#{rating.inspect} page=#{page}"
        end
      end
    end
  end

  it "returns one id past the cap, so the page can show the count is capped" do
    stub_const("Paper::COUNT_CAP", 100)

    expect(Paper.keyword_ids("robotics").size).to eq(101)
    expect(Paper.keyword_ids("unrelated").size).to eq(1)
  end

  context "with a cache" do
    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    it "ranks a query once for all its pages" do
      first = Paper.keyword_ids("robotics")
      expect(Paper).not_to receive(:matching)

      expect(Paper.keyword_ids("robotics")).to eq(first)
    end

    it "ranks each sort and rating filter separately" do
      relevance = Paper.keyword_ids("robotics")

      expect(Paper.keyword_ids("robotics", sort: "year_asc")).not_to eq(relevance)
      expect(Paper.keyword_ids("robotics", venue_rating: "rated").size).to be < relevance.size
    end
  end
end
