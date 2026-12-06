require "rails_helper"
require_relative "../support/embedding_helpers"

RSpec.describe Paper, ".query_vector" do
  include EmbeddingHelpers

  def vector_from(values)
    allow(Paper).to receive(:query_embedding).and_return(values)
    Paper.query_vector("robots")
  end

  it "returns a pgvector literal for a valid embedding" do
    values = concept_vector(3)
    expect(vector_from(values)).to eq("[#{values.join(',')}]")
  end

  [
    ["empty", []],
    ["all zeros", Array.new(VoyageClient::DIMENSIONS, 0.0)],
    ["containing NaN", Array.new(VoyageClient::DIMENSIONS - 1, 0.5) + [Float::NAN]],
    ["of the wrong length", Array.new(VoyageClient::DIMENSIONS - 1, 0.5)]
  ].each do |description, values|
    it "rejects an embedding #{description}" do
      expect { vector_from(values) }.to raise_error(VoyageClient::Error, "Invalid query embedding")
    end
  end
end
