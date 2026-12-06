class University < ApplicationRecord
  has_many :professors

  def self.matching_search_name(query)
    key = search_key(query)
    return [] if key.empty?

    order(:name, :id).select do |school|
      common_name = school.name.sub(/\AUniversity of (?:California )?/i, "").sub(/ University\z/i, "")
      [school.name, school.short_name, common_name].any? { |name| search_key(name) == key }
    end
  end

  def self.search_key(name)
    name.to_s.scrub.unicode_normalize(:nfkc).downcase.gsub(/[^[:alnum:]]+/, "")
  end
  private_class_method :search_key
end
