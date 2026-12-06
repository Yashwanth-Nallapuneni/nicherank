class RelatedFaculty
  Match = Data.define(:professor, :shared_count, :shared_paper)
  Page = Data.define(:matches, :number, :pages)
  LIMIT = 12

  def initialize(professor, university_id: nil)
    @professor = professor
    @university_id = university_id
  end

  def page(requested)
    ids = ranked_ids
    size = PaperSearchMatches::FACULTY_PAGE_SIZE
    pages = [ids.size.fdiv(size).ceil, 1].max
    number = requested.clamp(1, pages)
    Page.new(matches_for(ids.slice((number - 1) * size, size)), number, pages)
  end

  def all = matches_for(ranked_ids)

  def schools
    University.where(id: Professor.where(id: ranked_ids).select(:university_id)).order(:name, :id).to_a
  end

  private

  def ranked_ids
    @ranked_ids ||= begin
      ids = shared_works.sort_by { |id, works| [-works.size, id] }.first(LIMIT).map(&:first)
      ids.concat(similar_ids(excluding: ids, limit: LIMIT - ids.size)) if ids.size < LIMIT
      ids
    end
  end

  def matches_for(shown)
    shared = shared_works
    faculty = Professor.where(id: shown).includes(:university).index_by(&:id)
    papers = Paper.for_listing.where(id: shared.values_at(*shown).compact.flatten).index_by(&:id)
    matches = shown.filter_map do |id|
      next unless (professor = faculty[id])

      works = shared.fetch(id, [])
      latest = works.filter_map { |work| papers[work] }.max_by { |paper| [paper.year.to_i, paper.id] }
      Match.new(professor, works.size, latest)
    end
    ActiveRecord::Associations::Preloader.new(records: matches.filter_map(&:shared_paper), associations: :professors).call
    matches
  end

  def shared_works
    @shared_works ||= begin
      coauthors = Authorship.where(paper_id: @professor.authorships.select(:paper_id)).where.not(professor_id: @professor.id)
      coauthors = coauthors.joins(:professor).where(professors: { university_id: @university_id }) if @university_id
      rows = coauthors.pluck(:professor_id, :paper_id)
      versions = Paper.collapse_versions(rows.map(&:last).uniq.sort)
      canonical = versions.copies.flat_map { |id, copies| copies.map { |copy| [copy, id] } }.to_h
      rows.group_by(&:first).transform_values { |pairs| pairs.filter_map { |_, paper_id| canonical[paper_id] }.uniq }
          .reject { |_, works| works.empty? }
    end
  end

  def similar_ids(excluding:, limit:)
    ProfessorEmbedding.similar_to(@professor, excluding:, limit:, university_id: @university_id).pluck(:id)
  rescue ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Similar research unavailable: #{e.class}: #{e.message}")
    []
  end
end
