class ProfessorsController < ApplicationController
  PUBLICATION_SCOPES = %w[all ranking].freeze
  PUBLICATION_FILTER_KEYS = %i[from to venue_rating].freeze

  before_action :set_profile_context

  def show
    @similar = RelatedFaculty.new(@professor).page(@related_faculty_page)
    @related_faculty_page = @similar.number
    return render partial: "related_faculty" if params[:fragment] == "related_faculty"

    @topic_papers = topic_papers if @query.present? && !params[:return_to].in?(%w[faculty_matches related_faculty])
    @papers = publications_for_professor.limit(5).load if @topic_papers.blank?
  end

  def similar_faculty
    @related_faculty = RelatedFaculty.new(@professor).all
  end

  def publications
    selection = params[:publication_filters]
    @publication_filter_params = selection.permit(*PUBLICATION_FILTER_KEYS).to_h.symbolize_keys if selection.is_a?(ActionController::Parameters)
    @publication_filters = RankingFilters.new(@filters.to_params.merge(@publication_filter_params || {}))
    papers = publications_for_professor(@publication_filters).to_a
    versions = Paper.collapse_versions(papers.map(&:id))
    by_id = papers.index_by(&:id)
    @papers = papers.select { |paper| versions.copies.key?(paper.id) }
    @publication_versions = versions.copies.transform_values { |ids| by_id.values_at(*ids) }
  end

  private

  def set_profile_context
    if params[:faculty_q].is_a?(String) && params[:faculty_q].strip.present?
      @faculty_back = { q: params[:faculty_q].strip.first(300),
                        institution: (params[:faculty_institution].presence if params[:faculty_institution].is_a?(String)),
                        page: Integer(params[:faculty_page], exception: false).to_i.clamp(1, 10_000) }.compact
    end
    @professor = Professor.includes(:university).find(params[:id])
    @filters = RankingFilters.new(params)
    @saved_view = params[:view] == "saved"
    query = params[:q].strip.first(RankingsController::MAX_QUERY).presence if params[:q].is_a?(String)
    @query = query.to_s
    publication_scope = params[:publication_scope].presence_in(PUBLICATION_SCOPES)
    @ranking_publications = publication_scope == "ranking" || (publication_scope.nil? && query.blank? && !@filters.all_areas?)
    @publication_origin = publication_origin_params
    paper_result = Integer(params[:paper_result], exception: false)
    @return_paper_id = paper_result if query && paper_result&.positive?
    @faculty_return = {
      "faculty_matches" => ["Back to faculty matches", "faculty-matches"],
      "faculty_in_papers" => ["Back to matching faculty", "faculty-in-papers"],
      "related_faculty" => ["Back to similar faculty", "faculty-in-papers"]
    }[params[:return_to]] if query
    return_school = Integer(params[:return_school], exception: false) if query && params[:return_to] == "topic_schools"
    @faculty_return = ["Back to schools", helpers.topic_school_anchor(return_school)] if return_school&.positive?
    from_search_results = @return_paper_id || @faculty_return
    @back = @filters.to_params.merge(
      expand: (from_search_results ? Integer(params[:expand], exception: false) : @professor.university_id),
      view: ("saved" if params[:view] == "saved"),
      q: query,
      research_query: (query if from_search_results && params[:research_query] == query),
      search_school: (Integer(params[:search_school], exception: false) if from_search_results),
      topic_faculty_page: (Integer(params[:topic_faculty_page], exception: false)&.clamp(1, 10_000) if from_search_results),
      topic_school_page: (Integer(params[:topic_school_page], exception: false)&.clamp(1, 10_000) if from_search_results),
      sort: (params[:sort].presence_in(Paper::SORTS.keys) if from_search_results),
      page: (Integer(params[:page], exception: false)&.clamp(1, 10_000) if from_search_results)
    ).compact

    @related_faculty_page = Integer(params[:related_faculty_page], exception: false).to_i.clamp(1, 10_000)
    @profile_context = @back.merge(
      return_to: (params[:return_to] if @faculty_return), return_school: (return_school if return_school&.positive?), paper_result: @return_paper_id,
      faculty_q: @faculty_back&.dig(:q), faculty_institution: @faculty_back&.dig(:institution), faculty_page: @faculty_back&.dig(:page),
      publication_scope:, publication_origin: @publication_origin
    ).compact
  end

  def publication_origin_params
    origin = params[:publication_origin]
    return unless origin.is_a?(ActionController::Parameters)

    permitted = origin.permit(:professor_id, :paper_id, :scope, filters: PUBLICATION_FILTER_KEYS)
    professor_id = Integer(permitted[:professor_id], exception: false)
    paper_id = Integer(permitted[:paper_id], exception: false)
    scope = permitted[:scope].presence_in(PUBLICATION_SCOPES)
    return unless professor_id&.positive? && paper_id&.positive? && scope

    { professor_id:, paper_id:, scope:, filters: permitted[:filters]&.to_h&.presence }.compact
  end

  def publications_for_professor(filters = @filters)
    return Ranking.new(filters).papers_for(@professor) if @ranking_publications

    @professor.listed_publications(filters)
  end

  # The professor's papers on the searched topic; nil, with a notice, when search by meaning is unavailable.
  def topic_papers
    TopicSearch.new(@query, @filters).papers_by(@professor)
  rescue VoyageClient::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Topic papers unavailable: #{e.class}: #{e.message}")
    @notice = "Search by meaning is unavailable right now, so papers on your topic are hidden."
    nil
  end
end
