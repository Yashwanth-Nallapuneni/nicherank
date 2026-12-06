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

      if ENV["SEMANTIC_COMPACT_INDEX"] == "1" && compact_index_ready?
        next compact_nearest(vector, distance, limit:, scope:)
      end

      PaperEmbedding.joins(:paper).merge(scope).order(Arel.sql(distance)).limit(limit)
                    .pluck(:paper_id, Arel.sql(distance))
    end
  end

  def self.compact_index_ready?(connection = PaperEmbedding.connection)
    connection.select_value(<<~SQL)
      SELECT EXISTS (
        SELECT 1 FROM pg_index AS idx
        JOIN pg_class AS relation ON relation.oid = idx.indexrelid
        JOIN pg_am AS method ON method.oid = relation.relam
        JOIN pg_opclass AS operator_class ON operator_class.oid = idx.indclass[0]
        WHERE idx.indexrelid = to_regclass('public.index_paper_embeddings_on_half_embedding')
          AND idx.indrelid = to_regclass('public.paper_embeddings')
          AND idx.indisvalid AND idx.indisready AND idx.indislive
          AND idx.indnatts = 1 AND idx.indpred IS NULL
          AND method.amname = 'hnsw' AND operator_class.opcname = 'halfvec_cosine_ops'
          AND pg_get_expr(idx.indexprs, idx.indrelid) = '(embedding)::halfvec(512)'
      )
    SQL
  end

  # Retrieve a few extra candidates to allow for rounding at the cutoff, then
  # order and score the candidates with the original vectors.
  def self.compact_nearest(vector, distance, limit:, scope:)
    query_vector = PaperEmbedding.connection.quote(vector)
    compact_distance = "paper_embeddings.embedding::halfvec(512) <=> #{query_vector}::halfvec(512)"
    nearest = PaperEmbedding.joins(:paper).merge(scope).select(:paper_id, Arel.sql("#{distance} AS distance"))
                            .order(Arel.sql(compact_distance)).limit(limit + 20)
    PaperEmbedding.from(nearest, :paper_embeddings)
                  .order(Arel.sql("distance, paper_embeddings.paper_id")).limit(limit)
                  .pluck(:paper_id, Arel.sql("distance"))
  end
  private_class_method :compact_nearest
end
