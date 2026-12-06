class PaperSearchMatches
  FacultyMatch = Struct.new(:professor, :papers)
  FACULTY_LIMIT = 3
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

  def faculty(excluding: [])
    evidence = {}
    featured = []
    @paper_ids.each do |id|
      authors = @authors_by_paper.fetch(id, []).map { |_, professor_id, _| professor_id } - excluding
      # Favor a range of papers so one collaboration does not fill the cards.
      if featured.size < FACULTY_LIMIT
        next_author = (authors - featured).first
        featured << next_author if next_author
      end

      authors.each do |professor_id|
        papers = (evidence[professor_id] ||= [])
        papers << id if papers.size < EVIDENCE_LIMIT
      end
    end

    evidence = evidence.slice(*(featured | evidence.keys).first(FACULTY_LIMIT))
    professors = Professor.where(id: evidence.keys).includes(:university).index_by(&:id)
    papers = Paper.for_listing.where(id: evidence.values.flatten).index_by(&:id)
    evidence.filter_map do |professor_id, ids|
      professor = professors[professor_id]
      matching_papers = ids.filter_map { |id| papers[id] }
      FacultyMatch.new(professor, matching_papers) if professor && matching_papers.any?
    end
  end
end
