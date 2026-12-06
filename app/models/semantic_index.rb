# Nearest-neighbour lookups over paper_embeddings (pgvector HNSW index, cosine distance).
module SemanticIndex
  # [paper_id, cosine distance] for the `limit` papers closest to `vector` (a pgvector literal, Paper.query_vector),
  # nearest first. `scope` (a Paper relation) limits which papers count; iterative scan keeps walking the index
  # until `limit` rows pass its filters.
  def self.nearest(vector, limit:, scope: Paper.all)
    distance = "paper_embeddings.embedding <=> #{PaperEmbedding.connection.quote(vector)}::vector"
    PaperEmbedding.transaction do
      PaperEmbedding.connection.execute("SET LOCAL hnsw.ef_search = 400")
      PaperEmbedding.connection.execute("SET LOCAL hnsw.iterative_scan = strict_order")
      PaperEmbedding.connection.execute("SET LOCAL hnsw.max_scan_tuples = 60000")
      PaperEmbedding.joins(:paper).merge(scope).order(Arel.sql(distance)).limit(limit)
                    .pluck(:paper_id, Arel.sql(distance))
    end
  end
end
