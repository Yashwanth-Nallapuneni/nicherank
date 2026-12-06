class RankingsController < ApplicationController
  MAX_QUERY = 300 # characters; longer searches are cut so each new query stays a small Voyage call
  FACULTY_MATCH_LIMIT = 5
  SCHOOLS_PER_PAGE = 10
  TOPIC_FACULTY = 30 # professors ranked by topic score for the faculty cards (10 pages of 3)

  before_action :set_view_state, only: %i[index faculty]

  def index
    if @saved_view
      @saved_schools = University.order(:name, :id)
      return render "saved"
    end

    @expanded = integer_param(:expand)
    school_id = integer_param(:school)
    @focused_school = University.find_by(id: school_id) if school_id.positive?
    return if @query.blank?

    @research_query = @query if params[:research_query] == @query
    @institution_search = University.matching_search_name(@query) unless @research_query
    if @institution_search&.schools&.any?
      return head :not_found if faculty_fragment?

      return
    end

    @name_matches = Professor.matching_name(@query).includes(:university).limit(FACULTY_MATCH_LIMIT)
    @related_professor = professor_for_name_search
    @related_professor ? name_search : hybrid_search
    if faculty_fragment?
      return head :not_found unless @faculty_in_papers

      render partial: "faculty_in_papers"
    end
  end

  def faculty
    university = University.find(params[:id])
    render partial: "faculty_list", locals: { professors: @ranking.faculty(university) }
  end

  private

  def set_view_state
    @filters = RankingFilters.new(params)
    @ranking = Ranking.new(@filters)
    @query = params[:commit] == "Clear search" ? "" : params[:q].to_s.strip.first(MAX_QUERY)
    @saved_view = params[:view] == "saved" && @query.blank?
    @sort = Paper::SORTS.key?(params[:sort]) ? params[:sort] : "relevance"
  end

  def keyword_search
    @other_versions = {}
    # At most COUNT_CAP + 1 ids, so broad queries stay bounded and show "1000+".
    ids = Paper.keyword_ids(@query, sort: @sort, **paper_filters)
    # Keyword ids are already in the requested display order.
    load_matches(ids.first(Paper::COUNT_CAP), sort: "relevance", capped: ids.size > Paper::COUNT_CAP)
  end

  def professor_for_name_search
    name = @query.squish
    return unless name.split.size > 1

    exact = @name_matches.select { |professor| professor.name.squish.casecmp?(name) }
    return exact.first if exact.one?

    @name_matches.first if @name_matches.one?
  end

  def name_search
    related = RelatedFaculty.new(@related_professor)
    @search_schools = related.schools
    school_id = selected_search_school_id
    @search_school = @search_schools.find { |school| school.id == school_id }
    related = RelatedFaculty.new(@related_professor, university_id: @search_school.id) if @search_school
    @faculty_in_papers = related.page(integer_param(:topic_faculty_page))
    @papers = @related_professor.listed_publications(@filters).limit(5).load unless faculty_fragment?
  end

  def hybrid_search
    versions = Paper.hybrid_versions(@query, **paper_filters)
    @other_versions = versions.hidden
    load_matches(versions.ids, sort: @sort)
  rescue VoyageClient::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Semantic search failed, using keywords: #{e.class}: #{e.message}")
    @notice = if e.is_a?(VoyageQuota::Exceeded)
                "You have run many new searches by meaning in the last minute, so these are keyword results. Try again in a minute."
              else
                "Search by meaning is unavailable right now, so these are keyword results."
              end
    keyword_search
  end

  def paper_filters = { venue_rating: @filters.venue_rating, years: @filters.search_years }

  def selected_search_school_id
    previous_query = params[:school_scope_query]
    if params[:commit] == "Search" && previous_query.is_a?(String) &&
       Paper.normalize_query(previous_query) != Paper.normalize_query(@query)
      return 0
    end

    integer_param(:search_school)
  end

  def load_matches(ids, sort:, capped: false)
    matches = PaperSearchMatches.new(ids, school_id: selected_search_school_id)
    @search_schools = matches.schools
    @search_school = matches.school

    @faculty_matches = (@search_school ? @name_matches.where(university: @search_school) : @name_matches).to_a
    faculty_page = integer_param(:topic_faculty_page)
    topic = TopicSearch.new(@query, @filters)
    ranked_faculty = topic_rankings(topic)
    if @universities.blank?
      excluding = @faculty_matches.map(&:id)
      @faculty_in_papers = if ranked_faculty
                            matches.ranked_faculty(ranked_faculty, page: faculty_page, excluding:, topic:)
                          else
                            matches.faculty(page: faculty_page, excluding:)
                          end
    end

    @total_capped = capped && !@search_school
    @total = matches.paper_ids.size
    paginate { |page| Paper.ranked_page(matches.paper_ids, page: page, sort: sort) }
  end

  # Browse schools for a topic and rank individual faculty after a school is selected.
  def topic_rankings(topic)
    schools = topic.universities
    @close_topic_schools = schools.map(&:university)
    @search_schools = (@search_schools | @close_topic_schools).sort_by { |school| [school.name, school.id] }
    @broader_paper_matches = schools.empty? || (@search_school && !@close_topic_schools.include?(@search_school))
    @topic_school_page = [integer_param(:topic_school_page), 1].max
    if @search_school
      @back_to_topic_schools = schools.present?
      return if @broader_paper_matches

      return topic.professors(limit: TOPIC_FACULTY, university_id: @search_school.id).presence
    end

    @topic_school_count = schools.size
    @topic_school_pages = [schools.size.fdiv(SCHOOLS_PER_PAGE).ceil, 1].max
    @topic_school_page = @topic_school_page.clamp(1, @topic_school_pages)
    @topic_school_offset = (@topic_school_page - 1) * SCHOOLS_PER_PAGE
    @universities = schools.slice(@topic_school_offset, SCHOOLS_PER_PAGE)
    nil
  rescue VoyageClient::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Topic ranking unavailable, listing faculty by matching papers: #{e.class}: #{e.message}")
    @universities = nil
    @close_topic_schools = nil
    @broader_paper_matches = false
    nil
  end

  def paginate
    @pages = [(@total.to_f / Paper::SEARCH_LIMIT).ceil, 1].max
    @page = integer_param(:page).clamp(1, @pages)
    @papers = yield(@page).load unless faculty_fragment?
  end

  def faculty_fragment? = params[:fragment] == "faculty_in_papers"

  # A repeated or nested parameter (page[]=2, expand[a]=1) arrives as an Array or Parameters,
  # which have no to_i; treat it as missing instead of raising a 500.
  def integer_param(key)
    params[key].is_a?(String) ? params[key].to_i : 0
  end
end
