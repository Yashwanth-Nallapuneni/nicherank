# One search by meaning: the papers nearest the query (Voyage embeddings + pgvector), rescored by Voyage's
# reranker, keeping only those on topic. Cached per query and filters, so paging and the professor pages are free.
#
# If the reranker is unavailable the nearest papers are scored by cosine similarity alone (less precise), and
# those results are cached only briefly so the reranked ones return as soon as Voyage does.
class TopicSearch
  CANDIDATES = SemanticIndex::SEARCH_CANDIDATES # nearest papers sent to the reranker
  PROFESSOR_CANDIDATES = 100 # nearest papers of one professor, for their card and profile
  ON_TOPIC = 0.5             # rerank score below which a paper is not about the query
  GATE = 0.6                 # if even the best paper scores below this, the query matches nothing ("banana bread")
  RERANK_CHARS = 1500
  FALLBACK_SPAN = 0.2        # without the reranker: papers within this cosine distance of the nearest are on topic
  FALLBACK_GATE = 0.45       # without the reranker: no match if even the nearest paper is farther than this
  FALLBACK_TTL = 5.minutes
  CACHE_TTL = 1.day          # new papers reach meaning search within a day of `rake embeddings:backfill`
  CACHE_VERSION = 7          # bump when Hit, Result or TopicRanking's rows change shape

  # score: 0..1 match (reranker score, or cosine similarity without it). relevance: score rescaled so the best
  # paper is 1 and the on-topic threshold is 0. copy_ids: every stored copy of this work (Paper.collapse_versions),
  # so the authors of each copy get credit.
  Hit = Data.define(:paper_id, :score, :relevance, :copy_ids)
  Result = Data.define(:hits, :reranked)

  def initialize(query, filters)
    @query = query
    @text = Paper.normalize_query(query)
    @filters = filters
  end

  # On-topic papers, best first.
  def hits = found.hits

  def paper_ids = hits.map(&:paper_id)

  # False when the reranker was unavailable and results come from embedding similarity alone.
  def reranked? = found.reranked

  # [paper, match score] for one professor's papers on the topic, best first: their own nearest papers, scored
  # the same way, so prolific professors are not limited to what made the global top CANDIDATES.
  def papers_by(professor) = papers_by_faculty([professor]).fetch(professor.id)

  # Score uncached profiles on the same faculty page in one request, including shared papers only once.
  def papers_by_faculty(professors)
    keys = professors.to_h { |professor| [professor.id, cache_key("professor", professor.id)] }
    results = Rails.cache.read_multi(*keys.values)
    missing = professors.reject { |professor| results.key?(keys.fetch(professor.id)) }
    if missing.any?
      candidates = missing.to_h do |professor|
        [professor.id, nearest(PROFESSOR_CANDIDATES, scope.where(id: professor.authorships.select(:paper_id)))]
      end
      scores = rerank_scores(candidates.values.flatten(1).map(&:first).uniq)
      candidates.each do |id, nearest|
        result = score(nearest, gate: false, reranked_scores: scores)
        key = keys.fetch(id)
        Rails.cache.write(key, result, expires_in: result.reranked ? CACHE_TTL : FALLBACK_TTL)
        results[key] = result
      end
    end

    hits = keys.transform_values { |key| results.fetch(key).hits }
    papers = Paper.where(id: hits.values.flatten.map(&:paper_id)).for_table.index_by(&:id)
    hits.transform_values do |matches|
      matches.filter_map { |hit| [papers[hit.paper_id], hit.score] if papers[hit.paper_id] }
    end
  end

  # Top professors for the topic; university_id limits them to one school.
  def professors(limit: 20, university_id: nil)
    cached("professors", limit, university_id) { ranking.rows(limit:, university_id:) }
  end

  def universities = cached("all-universities") { ranking.universities }

  def scope = Paper.for_search(venue_rating: @filters.venue_rating, years: @filters.search_years)

  private

  def found = @found ||= cached("hits") { score(global_candidates, gate: true) }

  def global_candidates
    years = @filters.search_years
    return nearest(CANDIDATES, scope) unless years

    SemanticIndex.dated_candidates(@query, years:, venue_rating: @filters.venue_rating).first(CANDIDATES)
  end

  def ranking = @ranking ||= TopicRanking.new(hits)

  def nearest(limit, papers) = SemanticIndex.nearest(Paper.query_vector(@query), limit:, scope: papers)

  # Keyed on the query and only the filters that change results (not, say, the institution sort order).
  # Fallback results expire quickly; everything derived from them does too.
  def cache_key(*parts)
    ["topic-search", CACHE_VERSION, @text, VenueRating.normalize(@filters.venue_rating), @filters.search_years, *parts]
  end

  def cached(*parts)
    key = cache_key(*parts)
    value = Rails.cache.read(key)
    return value unless value.nil?

    value = yield
    fresh = value.is_a?(Result) ? value.reranked : reranked?
    Rails.cache.write(key, value, expires_in: fresh ? CACHE_TTL : FALLBACK_TTL)
    value
  end

  # nearest: [paper_id, cosine distance] pairs. gate: drop everything when even the best paper is off topic.
  def score(nearest, gate:, reranked_scores: rerank_scores(nearest.map(&:first)))
    return Result.new([], true) if nearest.empty?

    ids = nearest.map(&:first)
    reranked = !reranked_scores.nil?
    scores, floor, threshold = if reranked
                                [ids.map { |id| reranked_scores.fetch(id) }, ON_TOPIC, GATE]
                              else
                                similarities = nearest.map { |_, distance| 1.0 - distance.to_f }
                                [similarities, similarities.max - FALLBACK_SPAN, 1.0 - FALLBACK_GATE]
                              end
    best = scores.max
    # Similarity alone can't tell a professor's least-unrelated papers from on-topic ones, so without the
    # reranker the gate always applies.
    return Result.new([], reranked) if (gate || !reranked) && best < threshold

    span = best - floor
    score_of = ids.zip(scores).select { |_, s| s >= floor }.sort_by { |id, s| [-s, id] }.to_h
    versions = Paper.collapse_versions(score_of.keys)
    hits = versions.ids.map do |id|
      copies = versions.copies.fetch(id, [id])
      best_copy = copies.filter_map { |copy| score_of[copy] }.max
      Hit.new(id, best_copy, span.positive? ? (best_copy - floor) / span : 1.0, copies)
    end
    Result.new(hits, reranked)
  end

  def rerank_scores(ids)
    return {} if ids.empty?

    ids.zip(VoyageClient.rerank(@text, rerank_texts(ids), timeout: 5)).to_h
  rescue VoyageClient::Error => e
    Rails.logger.warn("Reranker unavailable, scoring by similarity: #{e.message}")
    nil
  end

  def rerank_texts(ids)
    papers = Paper.where(id: ids).pluck(:id, :title, :abstract).to_h { |id, title, abstract| [id, [title, abstract]] }
    ids.map { |id| PaperEmbedding.text_for(*papers.fetch(id, [nil, nil])).first(RERANK_CHARS).presence || "untitled" }
  end
end
