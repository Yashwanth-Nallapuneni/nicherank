require "rails_helper"

RSpec.describe "Saved navigation", type: :feature do
  it "opens the full shortlist independently of ranking filters and searches globally from Saved" do
    visit "/?from=2022&to=2024&expand=1"
    expect(find("[data-saved-link]", visible: :all)[:href]).to eq("/?view=saved")

    visit "/?view=saved"
    expect(page).to have_css("h1", exact_text: "Saved")
    expect(page).to have_no_field("From year")
    fill_in "Search all papers, faculty, or schools", with: "graph"
    click_button "Search"
    expect(page).to have_css("h1", exact_text: "Search results")
    expect(page).to have_field("Search papers", with: "graph")
    expect(URI.decode_www_form(URI.parse(current_url).query).to_h).not_to have_key("view")
  end
end
