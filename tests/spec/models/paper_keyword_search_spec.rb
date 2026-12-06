require "rails_helper"

RSpec.describe "The keyword search table" do
  it "synchronizes bulk paper writes and rolls back with the source paper" do
    paper = { openalex_id: "W956001", title: "Research notes", year: 2022,
              paper_type: "conference-paper", abstract: "Robotic grasping" }
    id = Paper.insert_all!([paper], returning: [:id]).rows.first.first
    scope = Paper.where(id: id)
    expect(Paper.keyword_ids('"robotic grasping"')).to eq([id])

    VenueRating.create!(venue: "NeurIPS", kind: "conference", source: "icore2026",
                        ranking: "A*", match_method: "exact_title")
    Paper.upsert_all([paper.merge(abstract: "Static program analysis", year: 2025, venue: "NeurIPS")],
                     unique_by: :openalex_id)
    expect(Paper.keyword_ids("grasping")).to be_empty
    expect(Paper.keyword_ids('"static program analysis"', sort: "year_desc", venue_rating: "icore2026:A*")).to eq([id])

    Paper.transaction(requires_new: true) do
      scope.update_all(abstract: "Temporary paper text")
      expect(Paper.keyword_ids('"temporary paper"')).to eq([id])
      raise ActiveRecord::Rollback
    end
    expect(Paper.keyword_ids('"temporary paper"')).to be_empty
    expect(Paper.keyword_ids("analysis")).to eq([id])

    scope.delete_all
    expect(Paper.keyword_ids("analysis")).to be_empty
  end

  it "searches papers on a database where the new table is absent" do
    paper = Paper.create!(openalex_id: "W956002", title: "Distributed consensus", year: 2024, paper_type: "article")
    Paper.connection.execute("ALTER TABLE public.paper_keyword_search RENAME TO paper_keyword_search_unavailable")

    expect(Paper.keyword_ids('"distributed consensus"')).to eq([paper.id])
  end
end
