class Professor < ApplicationRecord
  belongs_to :university
  has_many :authorships
  has_many :papers, through: :authorships

  def listed_publications(filters)
    publications = papers.with_venue_rating(filters.venue_rating)
    publications = publications.where(year: filters.years) if filters.years_filtered?
    publications.for_listing.includes(:venue_ratings).order(Arel.sql("papers.year DESC NULLS LAST"), :title, :id)
  end

  def self.matching_name(query)
    name = query.squish
    return none unless name.match?(/[[:alpha:]].*[[:alpha:]]/)

    # Match word prefixes in order so visitors can omit middle names or initials.
    pattern = name.split.map { |part| "\\m#{Regexp.escape(part)}" }.join(".*")
    exact_first = sanitize_sql_array(["CASE WHEN lower(professors.name) = lower(?) THEN 0 ELSE 1 END", name])
    where("professors.name ~* ?", pattern).order(Arel.sql(exact_first), :name, :id)
  end
end
