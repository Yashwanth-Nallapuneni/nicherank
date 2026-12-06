# Professors ranked by how much of their work is about a topic.
# Each on-topic paper adds relevance x recency x venue x author role to each of its professors.
class TopicRanking
  # Tunable weights; `rake semantic:eval` measures them against tests/eval/topics.yml.
  Params = Data.define(:half_life, :middle, :untiered, :preprint) do
    def self.default = new(half_life: 6.0, middle: 0.6, untiered: 0.7, preprint: 0.5)
  end
  # Venue grade weights. A paper takes its best grade from papers.venue_tier (CORE) and venue_rankings
  # (ICORE, ERA, SCImago Q1 for journals, which counts like A).
  TIERS = { "A*" => 1.0, "A" => 0.85, "Q1" => 0.85, "B" => 0.7, "C" => 0.6 }.freeze

  # One paper's share of a professor's score, kept factor by factor for the score breakdown.
  # grade: the venue grade behind `venue` ("A*", "Q1", ... or nil for unrated venues and preprints).
  Contribution = Data.define(:paper, :relevance, :recency, :venue, :grade, :role) do
    def weight = relevance * recency * venue * role
  end
  Row = Data.define(:rank, :professor, :score, :contributions)
  UniversityRow = Data.define(:rank, :university, :score, :professors, :faculty_names)

  # hits: TopicSearch::Hit list, best first.
  def initialize(hits, params: Params.default)
    @hits = hits
    @params = params
  end

  # university_id: rank only that school's professors (the search's School filter).
  def rows(limit: 20, university_id: nil)
    scores = professor_scores
    scores = scores.slice(*Professor.where(id: scores.keys, university_id:).ids) if university_id
    top = ranked(scores, limit)
    professors = Professor.includes(:university).where(id: top.map(&:first)).index_by(&:id)
    top.each_with_index.map { |(id, score), i| Row.new(i + 1, professors[id], score.round(2), by_professor[id]) }
  end

  # Universities by their professors' work on the topic. A paper shared by colleagues counts once per university.
  def universities(limit: 10)
    faculty = Professor.where(id: by_professor.keys).pluck(:id, :university_id, :name)
    university_of = faculty.to_h { |id, university_id, _| [id, university_id] }
    paper_weights = Hash.new(0.0)
    by_professor.each do |id, list|
      list.each do |c|
        key = [university_of[id], c.paper.id]
        paper_weights[key] = [paper_weights[key], c.weight].max
      end
    end
    totals = paper_weights.each_with_object(Hash.new(0.0)) { |((university_id, _), weight), sums| sums[university_id] += weight }
    faculty_by_school = faculty.group_by { |_, university_id, _| university_id }
    top = ranked(totals, limit)
    universities = University.where(id: top.map(&:first)).index_by(&:id)
    top.each_with_index.map do |(id, score), i|
      people = faculty_by_school.fetch(id)
      names = people.sort_by { |professor_id, _, _| [-professor_scores.fetch(professor_id), professor_id] }.first(3).map(&:last)
      UniversityRow.new(i + 1, universities[id], score.round(2), people.size, names)
    end
  end

  private

  # professor_id => their Contributions, strongest first.
  def by_professor
    @by_professor ||= contributions.group_by(&:first).transform_values { |list| list.map(&:last).sort_by { |c| -c.weight } }
  end

  def professor_scores = @professor_scores ||= by_professor.transform_values { |list| list.sum(&:weight) }

  def ranked(scores, limit) = scores.sort_by { |id, score| [-score, id] }.first(limit)

  # [professor_id, Contribution] for every on-topic paper and each of its professors (authors of duplicate copies included,
  # each professor credited once per paper).
  def contributions
    hit_of = @hits.flat_map { |hit| hit.copy_ids.map { |id| [id, hit] } }.to_h
    papers = Paper.where(id: @hits.map(&:paper_id)).select(:id, :title, :year, :venue, :venue_tier, :paper_type).index_by(&:id)
    grades = venue_grades(papers.values)
    authors = Authorship.where(paper_id: hit_of.keys).pluck(:professor_id, :paper_id, :position)
    # One contribution per professor and work; listed on several copies, they get their strongest role.
    authors.group_by { |professor_id, paper_id, _| [professor_id, hit_of[paper_id]] }.filter_map do |(professor_id, hit), rows|
      next unless (paper = papers[hit.paper_id])

      grade = grades[paper.id]
      role = rows.map { |_, _, position| position == "middle" ? @params.middle : 1.0 }.max
      [professor_id, Contribution.new(paper, hit.relevance, recency(paper), venue_weight(paper, grade), grade, role)]
    end
  end

  # 1 for this year's papers, halving towards 0.5 every `half_life` years.
  def recency(paper) = 0.5 + 0.5 * 0.5**([Date.current.year - paper.year.to_i, 0].max / @params.half_life)

  def venue_weight(paper, grade)
    return @params.preprint if paper.paper_type == "preprint"

    grade ? TIERS.fetch(grade) : @params.untiered
  end

  # paper id => its best venue grade (a TIERS key) across papers.venue_tier and the listed venue_rankings
  # that apply to the paper's type (VenueRating#applies_to?, the rule the venue filter uses).
  def venue_grades(papers)
    listed = VenueRating.listed.where(venue: papers.filter_map(&:venue).uniq).group_by(&:venue)
    papers.to_h do |paper|
      ratings = listed.fetch(paper.venue, []).select { |rating| rating.applies_to?(paper.paper_type) }.map(&:ranking)
      [paper.id, ([paper.venue_tier, *ratings] & TIERS.keys).max_by { |grade| TIERS[grade] }]
    end
  end
end
