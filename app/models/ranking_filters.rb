# The visitor's ranking selection: research areas, inclusive years, location and display order.
class RankingFilters
  FIRST_YEAR = 2015 # the dataset starts here
  LOCATIONS = ["Worldwide"].freeze # all ten schools are in the US; country filter deferred

  attr_reader :areas, :from, :to, :location, :institution_sort, :venue_rating

  def self.year_options = (FIRST_YEAR..Date.current.year).to_a

  def initialize(params)
    picked = Array(params[:areas]) & VenueArea.areas
    # Without JavaScript both "All areas" and individual boxes can arrive ticked.
    # was_all says which was showing before: then a new tick means "only these",
    # otherwise ticking "All areas" means "everything".
    @all_areas = picked.empty? || (params[:all_areas] == "1" && params[:was_all] != "1")
    @areas = @all_areas ? VenueArea.areas : picked
    @from = year(params[:from], FIRST_YEAR)
    @to = year(params[:to], Date.current.year)
    @from, @to = @to, @from if @from > @to
    @venue_rating = VenueRating.normalize(params[:venue_rating])
    @location = LOCATIONS.first
    @institution_sort = Ranking.normalize_sort(params[:institution_sort])
  end

  def all_areas? = @all_areas

  def area_selected?(area) = !all_areas? && areas.include?(area)

  def years = from..to

  def years_filtered? = years != (FIRST_YEAR..Date.current.year)

  def to_params
    { all_areas: ("1" if all_areas?), areas: (areas unless all_areas?), from:, to:, location:, institution_sort:, venue_rating: }.compact
  end

  def search_years
    years unless from == FIRST_YEAR && to == Date.current.year
  end

  private

  def year(value, default)
    Integer(value.to_s, exception: false)&.clamp(FIRST_YEAR, Date.current.year) || default
  end
end
