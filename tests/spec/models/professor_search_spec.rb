require "rails_helper"

RSpec.describe Professor, ".matching_name" do
  let!(:school) { University.create!(openalex_id: "I957001", name: "Example University") }

  def professor(id, name)
    Professor.create!(openalex_id: id, name: name, university: school,
                      title: "Professor", match_confidence: "manual")
  end

  it "ignores capitalization and extra spaces and puts the exact name first" do
    longer_name = professor("A957001", "Alex Josh Alman")
    exact_name = professor("A957002", "Josh Alman")

    expect(Professor.matching_name("  jOsH   aLmAn  ")).to eq([exact_name, longer_name])
  end

  it "matches name prefixes at word boundaries and treats punctuation literally" do
    match = professor("A957001", "Josh Alman")
    professor("A957002", "Salman Avestimehr")

    expect(Professor.matching_name("Alm")).to eq([match])
    expect(Professor.matching_name("Alman.*")).to be_empty
  end

  it "finds a professor when the query omits a middle initial" do
    match = professor("A957001", "Alex C. Snoeren")
    professor("A957002", "James Snoeren")

    expect(Professor.matching_name("Alex Snoeren")).to eq([match])
  end
end
