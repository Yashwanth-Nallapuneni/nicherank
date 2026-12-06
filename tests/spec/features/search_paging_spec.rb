# frozen_string_literal: true

require "rails_helper"
require_relative "../support/ranking_helpers"

RSpec.describe "Search paging, counts and keeping the visitor's place", type: :feature do
  include RankingHelpers

  let!(:northbridge) { University.create!(openalex_id: "I940001", name: "Northbridge University") }
  let!(:lakeside) { University.create!(openalex_id: "I940002", name: "Lakeside University") }

  let!(:alice) do
    Professor.create!(openalex_id: "A940001", name: "Alice Researcher", title: "Professor",
                      university_id: northbridge.id, match_confidence: "manual")
  end

  let!(:ben) do
    Professor.create!(openalex_id: "A940002", name: "Ben Researcher", title: "Professor",
                      university_id: lakeside.id, match_confidence: "manual")
  end

  let!(:papers) do
    [
      ["W940001", "Graph learning one", alice, 2022, "NeurIPS"],
      ["W940002", "Graph learning two", alice, 2023, "NeurIPS"],
      ["W940003", "Graph learning three", alice, 2024, "NeurIPS"],
      ["W940004", "Query optimization", ben, 2024, "SIGMOD"]
    ].map do |openalex_id, title, author, year, venue|
      paper = Paper.create!(openalex_id: openalex_id, title: title, year: year, venue: venue,
                            paper_type: "conference-paper", venue_tier: "A*",
                            venue_tier_source: "core2023", citations: 0)
      Authorship.create!(professor_id: author.id, paper_id: paper.id)
      paper
    end
  end

  def search_for(keyword)
    fill_in "Search papers", with: keyword
    click_button "Search"
  end

  def result_titles
    all('[data-testid="paper-title"]').map(&:text)
  end

  def ranked_names
    all('[data-testid="university-name"]').map(&:text)
  end

  it "ticking one area while All areas is still checked shows only that area" do
    open_rankings
    expect(ranked_names).to contain_exactly("Northbridge University", "Lakeside University")

    within('[data-testid="research-area-filters"]') { check "Databases" }
    click_button "Update rankings"

    expect(ranked_names).to eq(["Lakeside University"])
    expect(page).to have_checked_field("Databases")
    expect(page).to have_unchecked_field("All areas")
  end

  it "restores the expanded university when returning from a search to Rankings" do
    open_rankings
    within(find('[data-testid="ranking-row"]', text: "Northbridge University")) { click_button "Show faculty" }
    expect(page).to have_css('[data-testid="faculty-row"]', text: "Alice Researcher")

    search_for "graph"
    expect(page).to have_css('[data-testid="paper-result"]', count: 3)
    expect(page).to have_no_css('[data-testid="rankings"]')

    click_link "Rankings", exact: true
    expect(page).to have_no_css('[data-testid="paper-results"]')
    expect(page).to have_css('[data-testid="faculty-row"]', text: "Alice Researcher")
  end

  it "uses the matching papers to show faculty and keeps the school through sorting and navigation" do
    stub_const("Paper::SEARCH_LIMIT", 1)
    Authorship.create!(professor: ben, paper: papers.second)
    Authorship.create!(professor: ben, paper: papers.third)
    visit root_path(q: "graph")

    within("#faculty-in-papers") do
      expect(page).to have_css('[data-testid="faculty-result"]', count: 2)
      within(find("h3", exact_text: ben.name).ancestor('[data-testid="faculty-result"]')) do
        expect(page).to have_link(papers.second.title, href: "https://openalex.org/W940002")
        expect(page).to have_no_link(papers.last.title)
      end
    end

    select lakeside.name, from: "School"
    click_button "Apply filters"
    within("#faculty-in-papers") do
      expect(page).to have_link(ben.name)
      expect(page).to have_no_link(alice.name)
    end
    select "Year (oldest first)", from: "Sort by"
    click_button "Sort"
    expect(result_titles).to eq([papers.second.title])
    click_link "Next"
    expect(result_titles).to eq([papers.third.title])
    within("#faculty-in-papers") { click_link ben.name }
    click_link "Back to matching faculty"
    expect(page).to have_select("School", selected: lakeside.name)
    expect(page).to have_field("Search papers", with: "graph")
    expect(page).to have_select("Sort by", selected: "Year (oldest first)")
    expect(result_titles).to eq([papers.third.title])
  end

  it "browses matching faculty three at a time within a school and returns to the same page" do
    stub_const("Paper::SEARCH_LIMIT", 1)
    Authorship.create!(professor: ben, paper: papers.first)
    Authorship.create!(professor: ben, paper: papers.third)
    6.times do |index|
      coauthor = Professor.create!(openalex_id: "A94900#{index}", name: "Coauthor #{index}", title: "Professor",
                                   university: lakeside, match_confidence: "manual")
      Authorship.create!(professor: coauthor, paper: papers.first)
    end
    visit root_path(q: "graph", search_school: lakeside.id, sort: "year_asc", page: 2)

    expect(page).to have_css('#faculty-in-papers [data-testid="faculty-result"]', count: 3)
    within("#faculty-in-papers") do
      expect(page).to have_text("Page 1 of 3")
      expect(page).to have_no_link("Previous faculty page")
      expect(find_link("Next faculty page")).to have_css('svg[aria-hidden="true"]')
      click_link "Next faculty page"
    end
    within("#faculty-in-papers") do
      expect(page).to have_text("Page 2 of 3")
      expect(page).to have_no_link(ben.name)
      click_link "Coauthor 2"
    end
    click_link "Back to matching faculty"
    expect(page).to have_select("School", selected: lakeside.name)
    expect(result_titles).to eq([papers.third.title])
    within("#faculty-in-papers") do
      expect(page).to have_text("Page 2 of 3")
      click_link "Next faculty page"
    end
    within("#faculty-in-papers") do
      expect(page).to have_text("Page 3 of 3")
      expect(page).to have_css('[data-testid="faculty-result"]', count: 1)
      expect(page).to have_no_link("Next faculty page")
      click_link "Previous faculty page"
    end
    expect(page).to have_css('#faculty-in-papers [data-testid="faculty-result"]', count: 3)
  end

  it "says how many papers matched when there are more than one page" do
    stub_const("Paper::SEARCH_LIMIT", 2)
    open_rankings
    search_for "graph"

    expect(page).to have_css('[data-testid="paper-result"]', count: 2)
    expect(page).to have_content("Showing the top 2 of 3 matching papers")
  end

  it "shows a capped count as N+ for very broad searches" do
    stub_const("Paper::SEARCH_LIMIT", 1)
    stub_const("Paper::COUNT_CAP", 2)
    open_rankings
    search_for "graph"

    expect(page).to have_content("Showing the top 1 of 2+ matching papers")
  end

  it "pages through results with Next and Previous" do
    stub_const("Paper::SEARCH_LIMIT", 2)
    open_rankings
    search_for "graph"
    first_page = result_titles

    click_link "Next"
    expect(page).to have_content("Showing papers 3–3 of 3 matching papers")
    expect(result_titles.size).to eq(1)
    expect(result_titles & first_page).to be_empty

    click_link "Previous"
    expect(result_titles).to eq(first_page)
  end

  it "links to paper sources and brings an advisor's visitor back to the same search result" do
    stub_const("Paper::SEARCH_LIMIT", 2)
    papers.first.update!(doi: "10.1234/graph%28one%29")
    visit root_path(q: "graph", sort: "year_asc", from: 2022, to: 2024)

    expect(page).to have_link("Graph learning one", href: "https://doi.org/10.1234/graph%28one%29")
    expect(page).to have_link("Graph learning two", href: "https://openalex.org/W940002")
    within(first('[data-testid="paper-result"]')) do
      source = find_link("Graph learning one")
      expect(source).to have_css('svg[aria-hidden="true"]')
      expect(source["aria-describedby"]).to eq("external-link-description")
      expect(find_link(alice.name)).to have_no_css("svg")
      expect(find_link(northbridge.name)).to have_no_css("svg")
    end
    click_link "Next"
    within('[data-testid="paper-results"]') { click_link alice.name }
    expect(page).to have_css("h1", exact_text: alice.name)
    expect(page).to have_link("Graph learning one", href: "https://doi.org/10.1234/graph%28one%29")

    back_url = URI.parse(find_link("Back to paper results")[:href])
    expect(back_url.fragment).to eq("paper_#{papers.third.id}")
    expect(URI.decode_www_form(back_url.query).to_h).to include("q" => "graph", "page" => "2", "sort" => "year_asc", "from" => "2022")
    click_link "Back to paper results"
    expect(result_titles).to eq(["Graph learning three"])
  end

  it "explains when the linked school has no rank under the current filters" do
    open_rankings(areas: ["Databases"])
    search_for "graph"
    anchor = "ranking_university_#{northbridge.id}"
    within('[data-testid="paper-results"]') do
      school = first(:link, northbridge.name)
      expect(URI.parse(school[:href]).fragment).to eq(anchor)
      school.click
    end

    expect(page).to have_no_css('[data-testid="paper-results"]')
    expect(find("##{anchor}")).to have_text("Northbridge University has no rank under these filters.")
    click_link "Reset ranking filters"
    expect(find("##{anchor}")).to have_css('[data-testid="rank"]', exact_text: "1")
  end

  it "sends an out-of-range page number to the last page instead of failing" do
    stub_const("Paper::SEARCH_LIMIT", 2)
    visit "/?q=graph&page=99999999999999999999999"

    expect(page.status_code).to eq(200)
    expect(page).to have_content("Showing papers 3–3 of 3 matching papers")
  end

  it "sorts results by year, newest first" do
    open_rankings
    search_for "graph"
    select "Year (newest first)", from: "Sort by"
    click_button "Sort"

    expect(result_titles).to eq(["Graph learning three", "Graph learning two", "Graph learning one"])
  end
end
