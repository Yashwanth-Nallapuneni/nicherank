class Professor < ApplicationRecord
  belongs_to :university
  has_many :authorships
  has_many :papers, through: :authorships

  def self.matching_name(query)
    name = query.squish
    return none unless name.match?(/[[:alpha:]].*[[:alpha:]]/)

    # Start at a word boundary so a search for Alman does not pick up Salman.
    pattern = "\\m#{Regexp.escape(name)}"
    exact_first = sanitize_sql_array(["CASE WHEN lower(professors.name) = lower(?) THEN 0 ELSE 1 END", name])
    where("professors.name ~* ?", pattern).order(Arel.sql(exact_first), :name, :id)
  end
end
