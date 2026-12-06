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
    query = params[:q].presence if params[:q].is_a?(String)
    paper_result = Integer(params[:paper_result], exception: false)
    @return_paper_id = paper_result if query && paper_result&.positive?
    @return_to_faculty_matches = query.present? && params[:return_to] == "faculty_matches"
    from_search_results = @return_paper_id || @return_to_faculty_matches
    @back = @filters.to_params.merge(
      expand: (@professor.university_id unless from_search_results),
      view: ("saved" if params[:view] == "saved"),
      q: query,
      sort: (params[:sort].presence_in(Paper::SORTS.keys) if from_search_results),
      page: (Integer(params[:page], exception: false)&.clamp(1, 10_000) if from_search_results)
    ).compact
  end
end
