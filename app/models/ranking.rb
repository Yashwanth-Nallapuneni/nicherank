# University ranking for a RankingFilters selection.
# Score: each qualifying paper is worth 1, split equally among its roster-faculty
# authors (CSRankings-style adjusted count; external coauthors are not in the data).
class Ranking
  QUALIFYING_TYPES = %w[conference-paper article].freeze

  SORTS = {
    "highest_score" => "Highest score",
    "lowest_score" => "Lowest score",
    "name" => "Institution A–Z"
  }.freeze

  def self.normalize_sort(value) = SORTS.key?(value) ? value : "highest_score"

  Row = Struct.new(:rank, :university, :score)

  def initialize(filters)
    @filters = filters
  end

  def papers
    Paper.with_venue_rating(@filters.venue_rating).where(paper_type: QUALIFYING_TYPES, year: @filters.years)
         .where("lower(papers.venue) IN (?)", VenueArea.venues(@filters.areas).presence || [""])
  end

  def rows
    case @filters.institution_sort
    when "lowest_score"
      ranked_rows.sort_by { |row| [row.score, row.university.name.downcase, row.university.id] }
    when "name"
      ranked_rows.sort_by { |row| [row.university.name.downcase, row.university.id] }
    else
      ranked_rows
    end
  end

  def faculty(university)
    university.professors.includes(:university)
              .where(id: Authorship.where(paper_id: papers.select(:id)).select(:professor_id)).order(:name)
  end

  def papers_for(professor)
    papers.for_listing.joins(:authorships).where(authorships: { professor_id: professor.id }).includes(:venue_ratings).order(year: :desc, title: :asc)
  end

  private

  # Assign ranks before applying display order, so sorting never renumbers them.
  def ranked_rows
    @ranked_rows ||= begin
      unis = University.where(id: scores.keys).index_by(&:id)
      sorted = scores.sort_by { |id, score| [-score, unis[id].name] }
      rank = previous = nil
      sorted.each_with_index.map do |(id, score), i|
        rank = i + 1 unless score == previous
        previous = score
        Row.new(rank, unis[id], score)
      end
    end
  end

  # Every page shows the ranking, and computing it scans all qualifying papers, so scores are
  # cached per filter selection. The key holds everything `papers` depends on. A data load
  # shows up within CACHE_FOR (or at once after a restart, since the cache is in memory).
  CACHE_FOR = 10.minutes

  def scores
    @scores ||= Rails.cache.fetch(["ranking-scores", @filters.venue_rating, @filters.from, @filters.to, @filters.areas.sort],
                                  expires_in: CACHE_FOR) do
      (precomputed_scores || live_scores).transform_values { |score| score.to_f.round(2) }
    end
  end

  def precomputed_scores
    connection = Paper.connection
    return unless connection.select_value(<<~SQL)
      SELECT relispopulated
         AND has_table_privilege(oid, 'SELECT')
         AND has_table_privilege(to_regclass('public.university_ranking_invalidations'), 'SELECT')
      FROM pg_catalog.pg_class
      WHERE oid = to_regclass('public.university_ranking_credits') AND relkind = 'm'
    SQL

    totals = papers.from("public.university_ranking_credits AS papers").group("papers.university_id")
                   .select("papers.university_id, sum(papers.credit) AS score")
    # Read invalidations and credits in the same snapshot. A clean summary with no matches
    # still returns one row so the caller can distinguish it from a dirty summary.
    results = connection.select_rows(<<~SQL)
      SELECT totals.university_id, totals.score
      FROM (VALUES (1)) AS snapshot(id)
      LEFT JOIN (#{totals.to_sql}) AS totals ON TRUE
      WHERE NOT EXISTS (SELECT 1 FROM public.university_ranking_invalidations)
    SQL
    return if results.empty?

    results.filter_map { |id, score| [id.to_i, score] if id }.to_h
  end

  def live_scores
    # Attach each author's institution before calculating credit. Joining professors
    # after grouping papers can make PostgreSQL rescan all credited authors per professor.
    credit = Authorship.joins(:professor).where(paper_id: papers.select(:id))
                       .select("professors.university_id, 1.0 / count(*) OVER (PARTITION BY authorships.paper_id) AS credit")
    Authorship.from(credit, :credited).group("credited.university_id").sum("credited.credit")
  end
end
