class ProfessorsController < ApplicationController
  def show
    if params[:faculty_q].is_a?(String) && params[:faculty_q].strip.present?
      @faculty_back = { q: params[:faculty_q].strip.first(300),
                        institution: (params[:faculty_institution].presence if params[:faculty_institution].is_a?(String)),
                        page: Integer(params[:faculty_page], exception: false).to_i.clamp(1, 10_000) }.compact
    end
    @professor = Professor.includes(:university).find(params[:id])
    @filters = RankingFilters.new(params)
    @saved_view = params[:view] == "saved"
    @papers = Ranking.new(@filters).papers_for(@professor)
    query = params[:q].strip.first(RankingsController::MAX_QUERY).presence if params[:q].is_a?(String)
    @query = query.to_s
    @topic_papers = topic_papers if query && params[:return_to] != "faculty_matches" # not after a name search
    @similar = similar_professors
    paper_result = Integer(params[:paper_result], exception: false)
    @return_paper_id = paper_result if query && paper_result&.positive?
    @faculty_return = {
      "faculty_matches" => ["Back to faculty matches", "faculty-matches"],
      "faculty_in_papers" => ["Back to matching faculty", "faculty-in-papers"]
    }[params[:return_to]] if query
    from_search_results = @return_paper_id || @faculty_return
    @back = @filters.to_params.merge(
      expand: (from_search_results ? Integer(params[:expand], exception: false) : @professor.university_id),
      view: ("saved" if params[:view] == "saved"),
      q: query,
      search_school: (Integer(params[:search_school], exception: false) if from_search_results),
      topic_faculty_page: (Integer(params[:topic_faculty_page], exception: false)&.clamp(1, 10_000) if from_search_results),
      sort: (params[:sort].presence_in(Paper::SORTS.keys) if from_search_results),
      page: (Integer(params[:page], exception: false)&.clamp(1, 10_000) if from_search_results)
    ).compact
  end

  private

  # The professor's papers on the searched topic; nil, with a notice, when search by meaning is unavailable.
  def topic_papers
    TopicSearch.new(@query, @filters).papers_by(@professor)
  rescue VoyageClient::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Topic papers unavailable: #{e.class}: #{e.message}")
    @notice = "Search by meaning is unavailable right now, so papers on your topic are hidden."
    nil
  end

  # Similar professors need only the database; the page still loads if professor_embeddings is missing.
  def similar_professors
    ProfessorEmbedding.similar_to(@professor).load
  rescue ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Similar professors unavailable: #{e.class}: #{e.message}")
    []
  end
end
