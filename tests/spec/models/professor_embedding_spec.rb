require "rails_helper"
require_relative "../support/embedding_helpers"

RSpec.describe ProfessorEmbedding do
  include EmbeddingHelpers

  let(:uni) { University.create!(openalex_id: "I980001", name: "Northbridge University") }

  def professor_with_papers(name, *axes)
    professor = Professor.create!(openalex_id: "A98#{name.sum}", name:, title: "Professor", university_id: uni.id, match_confidence: "manual")
    axes.each_with_index do |axis, i|
      paper = Paper.create!(openalex_id: "W98#{name.sum}#{i}", title: "#{name} #{i}", year: 2024, paper_type: "article")
      embed_paper!(paper, concept_vector(axis))
      Authorship.create!(professor:, paper:, position: "last")
    end
    professor
  end

  let!(:robots) { professor_with_papers("Robots", 0, 0) }
  let!(:robots_and_vision) { professor_with_papers("Vision", 0, 1) }
  let!(:databases) { professor_with_papers("Databases", 2) }
  let!(:no_papers) { professor_with_papers("New") }

  before { described_class.rebuild }

  it "stores the mean of each professor's paper embeddings" do
    expect(described_class.pluck(:professor_id, :papers)).to contain_exactly([robots.id, 2], [robots_and_vision.id, 2], [databases.id, 1])
    expect(described_class.find(robots_and_vision.id).embedding).to start_with("[0.5,0.5,0")
  end

  it "lists the closest professors first, without the professor themself" do
    expect(described_class.similar_to(robots).to_a).to eq([robots_and_vision, databases])
    expect(described_class.similar_to(robots, limit: 1).to_a).to eq([robots_and_vision])
  end

  it "has no similar professors for someone without embedded papers" do
    expect(described_class.similar_to(no_papers)).to be_empty
  end

  it "rebuilds from scratch, dropping professors who lost their papers" do
    Authorship.where(professor: databases).delete_all
    expect(described_class.rebuild).to eq(2)
    expect(described_class.exists?(databases.id)).to be(false)
  end
end
