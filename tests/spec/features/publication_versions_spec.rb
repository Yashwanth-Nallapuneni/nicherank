require "rails_helper"

RSpec.describe "Publication versions", type: :feature do
  it "groups versions of one work, keeps their links, and respects publication filters" do
    school = University.create!(openalex_id: "I990011", name: "Example University")
    professor = Professor.create!(openalex_id: "A990011", name: "Alice Researcher", university: school,
                                  title: "Professor", match_confidence: "manual")
    title = "Robotics perception and control at scale"
    published = Paper.create!(openalex_id: "W990011", title:, year: 2024,
                              venue: "NeurIPS", paper_type: "conference-paper")
    preprint = Paper.create!(openalex_id: "W990012", title:, year: 2023,
                             venue: "arXiv", paper_type: "preprint")
    [published, preprint].each { |paper| Authorship.create!(professor:, paper:) }

    visit publications_professor_path(professor)
    expect(page).to have_css('[data-testid="professor-paper"]', count: 1)
    within('[data-testid="professor-paper"]') do
      expect(page).to have_link(title, href: "https://openalex.org/#{published.openalex_id}")
      expect(page).to have_css("details summary", exact_text: "1 other version")
      expect(page).to have_link("Preprint · 2023 · arXiv", href: "https://openalex.org/#{preprint.openalex_id}", visible: :all)
    end

    visit publications_professor_path(professor, from: 2023, to: 2023)
    expect(page).to have_link(title, href: "https://openalex.org/#{preprint.openalex_id}")
    expect(page).to have_no_css("details")
  end
end
