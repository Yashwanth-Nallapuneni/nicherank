require "did_you_mean"

class University < ApplicationRecord
  has_many :professors

  SearchMatches = Data.define(:schools, :suggestions)
  EXACT_SEARCH_ALIASES = {
    "I103635307" => "ucr", # UC Riverside
    "I63190737" => "ub"    # University at Buffalo
  }.freeze

  def self.matching_search_name(query)
    key = search_key(query)
    return SearchMatches.new([], false) if key.empty?

    schools_by_name = Hash.new { |hash, name| hash[name] = [] }
    order(:name, :id).each do |school|
      common_name = school.name.sub(/\AUniversity of (?:California )?/i, "").sub(/ University\z/i, "")
      keys = [school.name, school.short_name, common_name].map { |name| search_key(name) }.reject(&:empty?)
      keys << key if EXACT_SEARCH_ALIASES[school.openalex_id] == key
      keys.uniq.each { |name| schools_by_name[name] << school }
    end

    exact = schools_by_name.fetch(key, [])
    return SearchMatches.new(exact, false) if exact.any? || key.length < 4

    candidates = schools_by_name.keys.select { |name| name.start_with?(key) }
    candidates = nearby_school_keys(key, schools_by_name.keys) if candidates.empty?
    schools = candidates.flat_map { |name| schools_by_name.fetch(name) }.uniq.first(5)
    SearchMatches.new(schools, true)
  end

  # Allow one edit or an adjacent letter swap in a school name.
  def self.nearby_school_keys(key, names)
    nearby = names.select { |name| (name.length - key.length).abs <= 1 }
    return [] if nearby.empty?

    swaps = key.chars.each_cons(2).with_index.map do |(first, second), index|
      "#{key[0...index]}#{second}#{first}#{key[(index + 2)..]}"
    end
    nearby.select { |name| swaps.include?(name) || DidYouMean::Levenshtein.distance(key, name) == 1 }
  end

  def self.search_key(name)
    name.to_s.scrub.unicode_normalize(:nfkc).downcase.gsub(/[^[:alnum:]]+/, "")
  end
  private_class_method :nearby_school_keys, :search_key
end
