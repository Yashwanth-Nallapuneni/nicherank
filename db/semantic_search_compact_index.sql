-- Optional smaller semantic index for databases that already have paper_embeddings.
-- Run as the table owner outside a transaction, or use bin/rails embeddings:compact_index.
CREATE INDEX CONCURRENTLY IF NOT EXISTS index_paper_embeddings_on_half_embedding
  ON public.paper_embeddings USING hnsw ((embedding::halfvec(512)) halfvec_cosine_ops);
