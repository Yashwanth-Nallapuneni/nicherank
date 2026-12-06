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
    collaborator_school = University.create!(openalex_id: "I990012", name: "Southfield University")
    collaborator = Professor.create!(openalex_id: "A990012", name: "Ben Researcher", university: collaborator_school,
                                     title: "Professor", match_confidence: "manual")
    Authorship.create!(professor: collaborator, paper: preprint)
    VenueRating.create!(venue: "NeurIPS", kind: "conference", source: "icore2026", ranking: "A*", match_method: "exact_title")

    visit publications_professor_path(professor)
    expect(page).to have_css('[data-testid="professor-paper"]', count: 1)
    within('[data-testid="professor-paper"]') do
      expect(page).to have_link(title, href: "https://openalex.org/#{published.openalex_id}")
      expect(page).to have_css("details summary", exact_text: "1 other version")
      expect(page).to have_link("Preprint · 2023 · arXiv", href: "https://openalex.org/#{preprint.openalex_id}", visible: :all)
      within(".paper-authorship") do
        expect(page).to have_link(professor.name, href: /#{professor_path(professor)}/)
        expect(page).to have_no_link(collaborator.name)
      end
      expect(page).to have_css("details [data-testid='paper-author']", text: collaborator.name, visible: :all)
    end

    select "2023", from: "From year"
    select "2023", from: "To year"
    select "No listed rating", from: "Venue rating"
    click_button "Apply filters"
    expect(page).to have_link(title, href: "https://openalex.org/#{preprint.openalex_id}")
    expect(page).to have_no_css("details")
    within(".paper-authorship") do
      expect(all('[data-testid="paper-author"] a:first-child').map(&:text)).to eq([professor.name, collaborator.name])
      expect(page).to have_link(collaborator.name, href: /#{professor_path(collaborator)}/)
      expect(page).to have_link(collaborator_school.name)
    end

    select "ICORE 2026 · A*", from: "Venue rating"
    click_button "Apply filters"
    expect(page).to have_text("No papers in this selection")
    click_link "Reset filters"
    expect(page).to have_link(title, href: "https://openalex.org/#{published.openalex_id}")
    expect(page).to have_css("details summary", exact_text: "1 other version")
  end
end
