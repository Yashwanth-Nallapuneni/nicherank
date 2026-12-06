# Nearest-neighbour lookups over paper_embeddings (pgvector HNSW index, cosine distance).
module SemanticIndex
  SEARCH_CANDIDATES = 300
  CANDIDATE_CACHE_FOR = 10.minutes

  # Paper results and school rankings start from the same year-filtered candidates.
  def self.dated_candidates(query, years:, venue_rating:)
    rating = VenueRating.normalize(venue_rating)
    key = ["dated-semantic-candidates", VoyageClient::MODEL, Paper.normalize_query(query), years, rating]
    Rails.cache.fetch(key, expires_in: CANDIDATE_CACHE_FOR) do
      nearest(Paper.query_vector(query), limit: SEARCH_CANDIDATES,
              scope: Paper.for_search(venue_rating: rating, years:), exact: rating.present?)
    end
  end

  # [paper_id, cosine distance] for the `limit` papers closest to `vector` (a pgvector literal, Paper.query_vector),
  # nearest first. `scope` (a Paper relation) limits which papers count; iterative scan keeps walking the index
  # until `limit` rows pass its filters.
  def self.nearest(vector, limit:, scope: Paper.all, exact: false)
    distance = "paper_embeddings.embedding <=> #{PaperEmbedding.connection.quote(vector)}::vector"
    if exact
      return PaperEmbedding.joins(:paper).merge(scope).limit(limit)
                           .order(Arel.sql("(#{distance}) + 0, paper_embeddings.paper_id"))
                           .pluck(:paper_id, Arel.sql(distance))
    end

    PaperEmbedding.transaction do
      PaperEmbedding.connection.execute("SET LOCAL hnsw.ef_search = 400")
      PaperEmbedding.connection.execute("SET LOCAL hnsw.iterative_scan = strict_order")
      PaperEmbedding.connection.execute("SET LOCAL hnsw.max_scan_tuples = 60000")
      PaperEmbedding.joins(:paper).merge(scope).order(Arel.sql(distance)).limit(limit)
                    .pluck(:paper_id, Arel.sql(distance))
    end
  end
end
