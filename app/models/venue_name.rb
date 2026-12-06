require "cgi"

module VenueName
  LABELS = YAML.safe_load_file(Rails.root.join("config/venue_names.yml")).transform_keys(&:downcase).freeze

  def self.display(venue)
    label = CGI.unescapeHTML(venue.to_s).squish
    return "Unknown venue" if label.empty? || label.match?(/\A[0-9]+\z/)

    LABELS.fetch(label.downcase, label)
  end
end
