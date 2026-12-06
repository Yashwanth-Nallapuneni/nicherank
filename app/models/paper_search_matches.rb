class PaperSearchMatches
  FacultyMatch = Struct.new(:professor, :papers, :topic_papers)
  FacultyPage = Struct.new(:matches, :number, :pages)
  FACULTY_PAGE_SIZE = 3
  EVIDENCE_LIMIT = 2

  attr_reader :paper_ids, :school, :schools

  def initialize(ids, school_id:)
    @authors_by_paper = Authorship.joins(:professor).where(paper_id: ids)
                                  .order("professors.name", "professors.id")
                                  .pluck(:paper_id, :professor_id, "professors.university_id").group_by(&:first)
    school_ids = @authors_by_paper.values.flatten(1).map(&:last)
    @schools = University.where(id: school_ids | [school_id]).order(:name, :id).to_a
    @school = @schools.find { |candidate| candidate.id == school_id }
    if @school
      @authors_by_paper.transform_values! { |rows| rows.select { |_, _, university_id| university_id == @school.id } }
    end
    @paper_ids = @school ? ids.select { |id| @authors_by_paper[id].present? } : ids
  end

  def faculty(page:, excluding: [])
    evidence = {}
    featured = Set.new
    @paper_ids.each do |id|
      authors = @authors_by_paper.fetch(id, []).map { |_, professor_id, _| professor_id } - excluding
      # Favor a range of papers so one collaboration does not fill the cards.
      next_author = authors.find { |author| !featured.include?(author) }
      featured.add(next_author) if next_author

      authors.each do |professor_id|
        papers = (evidence[professor_id] ||= [])
        papers << id if papers.size < EVIDENCE_LIMIT
      end
    end

    ordered = featured.to_a | evidence.keys
    pages = [ordered.size.fdiv(FACULTY_PAGE_SIZE).ceil, 1].max
    number = page.clamp(1, pages)
    evidence = evidence.slice(*ordered.slice((number - 1) * FACULTY_PAGE_SIZE, FACULTY_PAGE_SIZE))
    professors = Professor.where(id: evidence.keys).includes(:university).index_by(&:id)
    papers = Paper.for_listing.where(id: evidence.values.flatten).preload(:professors).index_by(&:id)
    matches = evidence.filter_map do |professor_id, ids|
      professor = professors[professor_id]
      matching_papers = ids.filter_map { |id| papers[id] }
      FacultyMatch.new(professor, matching_papers) if professor && matching_papers.any?
    end
    FacultyPage.new(matches, number, pages)
  end

  def ranked_faculty(rows, page:, excluding:, topic:)
    rows = rows.reject { |row| excluding.include?(row.professor.id) }
    pages = [rows.size.fdiv(FACULTY_PAGE_SIZE).ceil, 1].max
    number = page.clamp(1, pages)
    rows = rows.slice((number - 1) * FACULTY_PAGE_SIZE, FACULTY_PAGE_SIZE) || []
    papers_by_faculty = topic_papers(topic, rows.map(&:professor))
    matches = rows.map do |row|
      papers = papers_by_faculty[row.professor.id]&.map(&:first)
      FacultyMatch.new(row.professor, papers&.first(EVIDENCE_LIMIT), papers)
    end
    FacultyPage.new(matches, number, pages)
  end

  private

  def topic_papers(topic, professors)
    topic.papers_by_faculty(professors)
  rescue VoyageClient::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Faculty topic papers unavailable: #{e.class}: #{e.message}")
    {}
  end
end
