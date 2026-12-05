require "rails_helper"

RSpec.describe "Limit on new searches by meaning", type: :request do
  let(:vector) { Array.new(VoyageClient::DIMENSIONS, 0.5) }
  let(:limit_notice) { "You have run many new searches by meaning in the last minute" }

  before do
    VoyageQuota.reset!
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(VoyageClient).to receive(:embed).and_return([vector])
  end

  def search(query, mode: "semantic")
    get "/", params: { q: query, mode: mode }
  end

  it "falls back to keyword results with a notice after too many new searches" do
    VoyageQuota::PER_MINUTE.times { |i| search("topic #{i}") }
    expect(response.body).not_to include(limit_notice)

    search("one more topic")

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(limit_notice)
    expect(VoyageClient).to have_received(:embed).exactly(VoyageQuota::PER_MINUTE).times
  end

  it "applies to hybrid searches too" do
    VoyageQuota::PER_MINUTE.times { |i| search("topic #{i}", mode: "hybrid") }
    search("one more topic", mode: "hybrid")

    expect(response.body).to include(limit_notice)
  end

  it "does not count repeated searches, which are answered from the cache" do
    (VoyageQuota::PER_MINUTE + 5).times { search("graph neural networks") }

    expect(response.body).not_to include(limit_notice)
    expect(VoyageClient).to have_received(:embed).once
  end

  it "never limits keyword searches" do
    (VoyageQuota::PER_MINUTE + 5).times { |i| search("topic #{i}", mode: "keyword") }

    expect(response.body).not_to include(limit_notice)
    expect(VoyageClient).not_to have_received(:embed)
  end

  it "counts each visitor separately" do
    VoyageQuota::PER_MINUTE.times { |i| search("topic #{i}") }
    get "/", params: { q: "one more topic", mode: "semantic" }, env: { "REMOTE_ADDR" => "203.0.113.9" }

    expect(response.body).not_to include(limit_notice)
  end

  it "uses the address Heroku's router adds, so a faked X-Forwarded-For cannot dodge the limit" do
    behind_router = ->(fake) { { "REMOTE_ADDR" => "10.1.2.3", "HTTP_X_FORWARDED_FOR" => "#{fake}, 203.0.113.9" } }
    VoyageQuota::PER_MINUTE.times do |i|
      get "/", params: { q: "topic #{i}", mode: "semantic" }, env: behind_router.("198.51.100.#{i}")
    end
    get "/", params: { q: "one more topic", mode: "semantic" }, env: behind_router.("198.51.100.250")

    expect(response.body).to include(limit_notice)
  end

  it "shows its own notice on faculty search" do
    VoyageQuota::PER_MINUTE.times { |i| VoyageQuota.consume!("127.0.0.1") }
    university = University.create!(openalex_id: "I980001", name: "Northbridge University")
    professor = Professor.create!(openalex_id: "A980001", name: "Ada Park", university: university,
                                  title: "Professor", match_confidence: "manual")
    ProfessorEmbedding.create!(professor: professor, embedding: "[#{vector.join(',')}]", papers: 3)

    get "/faculty", params: { q: "robotics" }

    expect(response.body).to include("You have run many new faculty searches in the last minute")
  end
end
