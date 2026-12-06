require "rails_helper"

RSpec.describe "Institution search", type: :feature do
  let!(:mit) { University.create!(openalex_id: "I63966007", name: "Massachusetts Institute of Technology", short_name: "MIT") }
  let!(:berkeley) { University.create!(openalex_id: "I95457486", name: "University of California Berkeley", short_name: "UC Berkeley") }
  let!(:stanford) { University.create!(openalex_id: "I97018004", name: "Stanford University", short_name: "Stanford") }
  let(:riverside) { University.create!(openalex_id: "I103635307", name: "University of California Riverside", short_name: "UC Riverside") }
  let(:buffalo) { University.create!(openalex_id: "I63190737", name: "University at Buffalo", short_name: "Buffalo") }

  it "matches official and common names and punctuation in an abbreviation without running paper search" do
    expect(Paper).not_to receive(:hybrid_versions)

    {
      "m.i.t." => mit,
      "BERKELEY" => berkeley,
      "University of California, Berkeley" => berkeley,
      "UCR" => riverside,
      "UB" => buffalo
    }.each do |query, school|
      visit root_path(q: query)
      expect(page).to have_css("h3", exact_text: school.name)
      expect(page).to have_link("View ranking and faculty", href: /expand=#{school.id}.*#ranking_university_#{school.id}$/)
    end
  end

  it "suggests a school for partial names and common typos" do
    { "berk" => berkeley, "berkley" => berkeley, "stanfrod" => stanford }.each do |query, school|
      visit root_path(q: query)
      expect(page).to have_css("h2", exact_text: "Possible school matches for “#{query}”")
      expect(page).to have_css("h3", exact_text: school.name)
      expect(page).to have_link("Search papers and faculty for “#{query}”")
    end

    allow(Paper).to receive(:query_vector).and_raise(VoyageClient::Error, "Unavailable")
    visit root_path(q: "standard")
    expect(page).to have_no_css("#institution-matches-heading")
    expect(page).to have_text("No papers found")
  end

  it "supports searching research for a school name without affecting the next query" do
    allow(Paper).to receive(:query_vector).and_raise(VoyageClient::Error, "Unavailable")
    visit root_path(q: "MIT")
    click_link "Search papers and faculty for “MIT”"
    expect(page).to have_no_css("#institution-matches-heading")
    expect(page).to have_text("No papers found")

    fill_in "Search papers", with: "Berkeley"
    click_button "Search", exact: true
    expect(page).to have_css("h3", exact_text: berkeley.name)
  end
end
