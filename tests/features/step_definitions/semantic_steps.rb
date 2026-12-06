# Search by meaning. Each paper gets a hand-made embedding along a numbered "concept";
# the embedding API is stubbed so no scenario calls Voyage.

Given("the following papers are stored with embeddings:") do |table|
  table.hashes.each do |row|
    paper = store_paper(title: row["title"])
    add_author(professors.values.first, paper) if professors.any?
    embed_paper!(paper, concept_vector(row["concept"].to_i))
  end
end

Given("the embedding service places {string} at concept {int}") do |query, concept|
  (@query_vectors ||= {})[query] = concept_vector(concept)
  stub_query_embedding(@query_vectors)
end

Given("the embedding service is down") do
  allow(Paper).to receive(:query_embedding).and_raise(VoyageClient::Error, "service down")
end

Then("{string} should be the first search result") do |title|
  expect(first('[data-testid="paper-title"]').text).to eq(title)
end

Given("the following papers by professors are stored with embeddings:") do |table|
  table.hashes.each do |row|
    paper = store_paper(title: row["title"])
    add_author(professor_named(row["professor"], row["university"]), paper)
    embed_paper!(paper, concept_vector(row["concept"].to_i))
  end
end

Given("the reranker finds nothing relevant") do
  allow(VoyageClient).to receive(:rerank) { |_query, texts| Array.new(texts.size, 0.3) }
end

Given("the reranker is unavailable") do
  allow(VoyageClient).to receive(:rerank).and_raise(VoyageClient::Error, "reranker down")
end

Given("professor research profiles are up to date") do
  ProfessorEmbedding.rebuild
end

When("I open the matching faculty at {string}") do |name|
  within('[data-testid="topic-university"]', text: name) { click_link "View matching faculty" }
  expect(page).to have_select("School", selected: name)
end

When("I open {string} from the matching faculty") do |name|
  within(find("#faculty-in-papers h3", exact_text: name)) { click_link name }
end

Then("{string} should list {string} and {string} as faculty authors") do |title, first, second|
  within(find('[data-testid="professor-paper"]', text: title).find(".paper-authorship")) do
    expect(all('[data-testid="paper-author"] a:first-child').map(&:text)).to eq([first, second])
    [first, second].each do |name|
      path = Rails.application.routes.url_helpers.professor_path(professors.fetch(name))
      expect(URI.parse(find_link(name, exact: true)[:href]).path).to eq(path)
    end
  end
end

Then("{string} should be the top professor for the topic") do |name|
  expect(first('#faculty-in-papers [data-testid="faculty-result"] h3').text).to eq(name)
end

Then("{string} should be the first school by matching faculty") do |name|
  expect(first('[data-testid="topic-university"] h3').text).to eq(name)
end

Then("{string} should be the most similar professor") do |name|
  expect(first('[data-testid="similar-professors"] h3').text).to eq(name)
end
