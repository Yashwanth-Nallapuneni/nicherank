class RankingsController < ApplicationController
  MAX_QUERY = 300 # characters; longer searches are cut so each new query stays a small Voyage call
  FACULTY_MATCH_LIMIT = 5

  before_action :set_view_state, only: %i[index faculty]

  def index
    @expanded = integer_param(:expand)
    school_id = integer_param(:school)
    @focused_school = University.find_by(id: school_id) if school_id.positive?
    return if @query.blank?

    @faculty_matches = Professor.matching_name(@query).includes(:university).limit(FACULTY_MATCH_LIMIT).to_a
    hybrid_search
  end

  def faculty
    university = University.find(params[:id])
    render partial: "faculty_list", locals: { professors: @ranking.faculty(university) }
  end

  private

  def set_view_state
    @filters = RankingFilters.new(params)
    @ranking = Ranking.new(@filters)
    @saved_view = params[:view] == "saved"
    @query = params[:commit] == "Clear search" ? "" : params[:q].to_s.strip.first(MAX_QUERY)
    @sort = Paper::SORTS.key?(params[:sort]) ? params[:sort] : "relevance"
  end

  def keyword_search
    @other_versions = {}
    # At most COUNT_CAP + 1 ids, so broad queries stay bounded and show "1000+".
    ids = Paper.keyword_ids(@query, sort: @sort, venue_rating: @filters.venue_rating)
    @total_capped = ids.size > Paper::COUNT_CAP
    @total = [ids.size, Paper::COUNT_CAP].min
    ids = ids.first(Paper::COUNT_CAP)
    paginate { |page| Paper.ranked_page(ids, page: page) } # ids are already in display order
  end

  def hybrid_search
    versions = Paper.hybrid_versions(@query, venue_rating: @filters.venue_rating)
    @other_versions = versions.hidden
    @total = versions.ids.size
    paginate { |page| Paper.ranked_page(versions.ids, page: page, sort: @sort) }
  rescue VoyageClient::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.warn("Semantic search failed, using keywords: #{e.class}: #{e.message}")
    @notice = if e.is_a?(VoyageQuota::Exceeded)
                "You have run many new searches by meaning in the last minute, so these are keyword results. Try again in a minute."
              else
                "Search by meaning is unavailable right now, so these are keyword results."
              end
    keyword_search
  end

  def paginate
    @pages = [(@total.to_f / Paper::SEARCH_LIMIT).ceil, 1].max
    @page = integer_param(:page).clamp(1, @pages)
    @papers = yield(@page).load
  end

  # A repeated or nested parameter (page[]=2, expand[a]=1) arrives as an Array or Parameters,
  # which have no to_i; treat it as missing instead of raising a 500.
  def integer_param(key)
    params[key].is_a?(String) ? params[key].to_i : 0
  end
end
