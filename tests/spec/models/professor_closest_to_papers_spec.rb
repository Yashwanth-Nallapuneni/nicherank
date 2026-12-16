require "rails_helper"
require_relative "../support/embedding_helpers"

RSpec.describe ProfessorEmbedding, ".closest_to_papers" do
  include EmbeddingHelpers

  let(:uni) { University.create!(openalex_id: "I960001", name: "Northbridge University") }

  def professor(name)
    @n = (@n || 0) + 1
    Professor.create!(openalex_id: "A96100#{@n}", name: name, title: "Professor", university: uni, match_confidence: "manual")
  end

  def paper(title, author, vector)
    @p = (@p || 0) + 1
    Paper.create!(openalex_id: "W96100#{@p}", title: title, year: 2023, paper_type: "article").tap do |paper|
      Authorship.create!(professor: author, paper: paper)
      embed_paper!(paper, vector)
    end
  end

  let!(:robotics) { professor("Rita Robotics") }
  let!(:vision) { professor("Victor Vision") }
  let!(:databases) { professor("Dana Databases") }
  let!(:robot_paper) { paper("Robot grasping", robotics, concept_vector(0)) }
  let!(:vision_paper) { paper("Seeing robots", vision, concept_vector(1, toward: 0, weight: 0.8)) }
  let!(:db_paper) { paper("Query planning", databases, concept_vector(2)) }

  before { ProfessorEmbedding.rebuild }

  it "ranks faculty by how close their research is to the saved papers" do
    expect(described_class.closest_to_papers([robot_paper.id])).to eq([robotics, vision, databases])
  end

  it "uses the middle of several saved papers" do
    result = described_class.closest_to_papers([db_paper.id, vision_paper.id])

    expect(result.first(2)).to contain_exactly(databases, vision)
    expect(result.last).to eq(robotics)
  end

  it "respects the limit" do
    expect(described_class.closest_to_papers([robot_paper.id], limit: 1)).to eq([robotics])
  end

  it "is empty when there are no saved papers or none of them is embedded" do
    unembedded = Paper.create!(openalex_id: "W961999", title: "No vector yet", year: 2023, paper_type: "article")

    expect(described_class.closest_to_papers([])).to be_empty
    expect(described_class.closest_to_papers([unembedded.id, 0])).to be_empty
  end

  it "ignores saved ids past MAX_SAVED_PAPERS" do
    ids = Array.new(ProfessorEmbedding::MAX_SAVED_PAPERS, 0) + [robot_paper.id]

    expect(described_class.closest_to_papers(ids)).to be_empty
  end
end
