# Saving papers: the "mark papers" step of narrowing down a research niche.
def paper_row(title)
  find('[data-testid="paper-result"], [data-testid="professor-paper"], [data-saved-paper]', text: title, match: :first)
end

When("I save the paper {string}") do |title|
  within(paper_row(title)) { click_button "Save #{title}", exact: true }
  expect(page).to have_button("Unsave #{title}", exact: true)
end

When("I unsave the paper {string}") do |title|
  within(paper_row(title)) { click_button "Unsave #{title}", exact: true }
end

Then("the paper {string} should be marked as saved") do |title|
  expect(paper_row(title)).to have_css('button[aria-pressed="true"]')
end

Then("my saved papers should be {string}") do |title|
  expect(page).to have_css("[data-saved-paper]", count: 1)
  expect(find("[data-saved-paper]")).to have_link(title, exact: true)
end

Then("my saved papers should be {string} and {string} in that order") do |first, second|
  expect(page).to have_css("[data-saved-paper]", count: 2)
  expect(all("[data-saved-paper] h3").map(&:text)).to eq([first, second])
end

When("I open {string} from the paper {string}") do |name, title|
  within(paper_row(title)) { click_link name, exact: true }
  expect(page).to have_css("h1", text: name)
end
