# UI interactions and assertions for paper search, pagination, and sorting.
module SearchStepHelpers
  def ranking_snapshot
    find('[data-testid="rankings"]').all('[data-testid="ranking-row"]', wait: 0).map do |row|
      {
        rank: Integer(row.find('[data-testid="rank"]').text, exception: false),
        university: row.find('[data-testid="university-name"]').text,
        score: Float(row.find('[data-testid="ranking-score"]').text, exception: false)
      }
    end
  end

  def search_for(keyword)
    fill_in "Search papers", with: keyword
    click_button "Search"
  end

  def expect_search_result_order(titles)
    within('[data-testid="paper-results"]') do
      expect(page).to have_css('[data-testid="paper-result"]', count: titles.length)
      expect(all('[data-testid="paper-title"]').map(&:text)).to eq(titles)
    end
  end
end
World(SearchStepHelpers)

Given("I have searched for {string}") do |keyword|
  @rankings_before_search = ranking_snapshot
  expect(@rankings_before_search).not_to be_empty
  expect(@rankings_before_search.map { |row| row[:score] }.all?(Float)).to be(true)
  search_for(keyword)
  # Expected matches computed from the stored fixtures, independently of the app's search.
  expected = Paper.all.count do |paper|
    [paper.title, paper.abstract, paper.keywords, paper.primary_topic].compact.join(" ").downcase.include?(keyword.downcase)
  end
  expect(page).to have_css('[data-testid="paper-result"]', count: expected)
  expect(page).to have_text("No papers found") if expected.zero?
end

When("I search for {string}") do |keyword|
  search_for(keyword)
end

Then("the paper results should fit without horizontal scrolling") do
  expect(page.evaluate_script(<<~JS)).to be(true)
    (() => {
      const table = document.querySelector('[data-testid="paper-results"]');
      const container = table.parentElement;
      return getComputedStyle(table.querySelector("tbody tr")).display === "grid" &&
        container.scrollWidth <= container.clientWidth;
    })()
  JS
end

When("I follow {string} in the paper results") do |label|
  within('[data-testid="paper-results"]') { click_link label }
end

When("I press {string}") do |button|
  click_button button
end

When("I go to the {string} page of search results") do |direction|
  within('nav[aria-label="Search result pages"]') { click_link direction }
end

When("I use the next faculty arrow") do
  expect(page).to have_css("body[data-faculty-pagination-ready]")
  page.execute_script(<<~JS)
    window.paperTableBefore = document.querySelector('[data-testid="paper-results"]')
  JS
  within('nav[aria-label="Matching faculty pages"]') { click_link "Next faculty page" }
end

Then("I should see the second faculty page with the same paper table") do
  expect(page).to have_css('#faculty-in-papers[data-faculty-page="2"] [data-testid="faculty-result"]', count: 1)
  expect(page.evaluate_script(<<~JS)).to be(true)
    document.querySelector('[data-testid="paper-results"]') === window.paperTableBefore
  JS
end

When("I sort the search results by {string}") do |sort|
  select sort, from: "Sort by"
  click_button "Sort", exact: true
  expect(page).to have_select("Sort by", selected: sort)
end

Then("I should see {string} papers numbered {int} through {int} in order") do |title, first, last|
  expect_search_result_order((first..last).map { |number| "#{title} #{number}" })
end

Then("I should see these search results in order:") do |table|
  expect_search_result_order(table.hashes.map { |row| row.fetch("title") })
end

Then("I should see exactly these papers in the search results, each once:") do |table|
  titles = table.hashes.map { |row| row["title"] }
  within('[data-testid="paper-results"]') do
    expect(page).to have_css('[data-testid="paper-result"]', count: titles.length)
    titles.each do |title|
      expect(page).to have_css('[data-testid="paper-result"]', count: 1) do |result|
        result.all('[data-testid="paper-title"]', wait: 0).map(&:text) == [title]
      end
    end
  end
end

Then("I should not see {string} in the search results") do |title|
  within('[data-testid="paper-results"]') do
    expect(page).to have_no_css('[data-testid="paper-title"]', exact_text: title)
  end
end

Then("I should see exactly one result for {string}") do |title|
  within('[data-testid="paper-results"]') do
    expect(page).to have_css('[data-testid="paper-result"]', count: 1)
    expect(page).to have_css('[data-testid="paper-title"]', exact_text: title, count: 1)
  end
end

Then("that result should link to these authors and their universities:") do |table|
  within('[data-testid="paper-result"]') do
    expect(page).to have_css('[data-testid="paper-author"]', count: table.hashes.length)
    table.hashes.each do |row|
      professor = professors.fetch(row["author"])
      university = universities.fetch(row["university"])
      within('[data-testid="paper-author"]', text: row["author"]) do
        author_url = URI.parse(find_link(row["author"], exact: true)[:href])
        school_url = URI.parse(find_link(row["university"], exact: true)[:href])
        expect(author_url.path).to eq(Rails.application.routes.url_helpers.professor_path(professor))
        expect(school_url.path).to eq("/")
        expect(school_url.fragment).to eq("ranking_university_#{university.id}")
      end
    end
  end
end

Then("I should see the professor profile for {string}") do |name|
  expect(page).to have_css("h1", exact_text: name)
end

When("I open {string} from the faculty matches") do |name|
  within(find("#faculty-matches h3", exact_text: name)) { click_link name }
end

Then("I should see {string} from {string} in the faculty matches") do |name, university|
  within(find('#faculty-matches [data-testid="faculty-result"]', text: name)) do
    expect(page).to have_link(name)
    expect(page).to have_text(university)
  end
end

Then("I should see {string} with {string} in the matching faculty") do |name, title|
  within(find("#faculty-in-papers h3", exact_text: name).ancestor('[data-testid="faculty-result"]')) do
    expect(page).to have_link(name)
    expect(page).to have_link(title)
  end
end

When("I follow {string} in the matching faculty") do |label|
  within("#faculty-in-papers") { click_link label }
end

Then("I should see {string}") do |text|
  expect(page).to have_text(text)
end

Then("I should not see {string}") do |text|
  expect(page).to have_no_text(text)
end

Then("I should see no paper results") do
  expect(page).to have_no_css('[data-testid="paper-result"]')
end

Then("the {string} field should be empty") do |label|
  expect(page).to have_field(label, with: "")
end

Then("I should see the same university rankings as before the search") do
  expect(ranking_snapshot).to eq(@rankings_before_search)
end

Then("my research area, year and location filters should be unchanged") do
  expect(page).to have_select("From year", selected: @from)
  expect(page).to have_select("To year", selected: @to)
  expect(page).to have_select("Country or region", selected: "Worldwide")
  expect(page).to have_checked_field("All areas")
end
