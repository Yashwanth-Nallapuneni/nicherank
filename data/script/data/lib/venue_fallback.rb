# frozen_string_literal: true

require 'cgi'

module NicheRank
  # Finds a venue name for a work whose primary location has no source. Only names that are
  # present in the OpenAlex record are used; values that are not venue names (links, file
  # paths, whole citations, volume labels) are rejected. Nothing is guessed.
  module VenueFallback
    NOT_A_NAME = [
      %r{https?:|://|\bwww\.}i,                       # links
      /\.(pdf|ps|gz|html?|docx?|tex)\b/i, %r{\A[~/]},  # files and paths
      /\(eds?\.?\)/i,                                  # a whole citation ("... in X (ed.), ...")
      /\s(19|20)\d\d,\s*['‘"]/,                         # a whole citation ("Name, A 2019, 'Title', ...")
      /\Avolume\s+\w+\s*[,:]/i,                        # "Volume 1B, Symposia: ..."
      /\A(unknown|n\/?a|none|null|other|online)\z/i,
      /\b(thesis|dissertation)\b/i,
      /\bpp?\.\s*\d/i,                                 # an article citation with page numbers
      /\bdepartment\b|\bfaculty publications\b|\bweb domain\b/i, # who deposited a copy
      /\Atutorials?\z/i,
      /\Aday \d/i,                                      # a session label
      /\b(on|for|of|and|the|in)\z/i,                  # a name cut off in the source
      /\Aadvancing earth and space science\z/i        # a publisher slogan, not a venue
    ].freeze
    # Copies held by a repository are not where a conference or journal paper was published.
    REPOSITORY = /\b(repository|kilthub|dspace|figshare|zenodo|arxiv|techrxiv|eprint arch(ive|\.)?|repec|centre pour la communication|researchgate|escholarship|osf preprints|open science framework)\b/i
    # A copy's own label in a repository counts for a published paper only if it names a venue.
    VENUE_WORD = /\b(proceedings|journal|conference|symposium|workshop|transactions|magazine)\b/i
    MAX_LENGTH = 250

    def self.clean(value)
      CGI.unescapeHTML(value.to_s).gsub(/<[^>]*>/, ' ').gsub(/\s+/, ' ').strip
        .sub(/,\s*(vol\.?\s*\d+|\d+\s*\(\d+\)).*\z/i, '').sub(/[\s,;:.]+\z/, '')
    end

    def self.name(value, paper_type)
      text = clean(value)
      return nil if text.length > MAX_LENGTH || text.scan(/\p{L}/).size < 3
      return nil if NOT_A_NAME.any? { |re| text.match?(re) }
      return nil if paper_type != 'preprint' && text.match?(REPOSITORY)
      text
    end

    # The primary source of a record fetched again, after OpenAlex may have added one.
    def self.primary_source(work, paper_type)
      source = work.dig('primary_location', 'source') or return nil
      found = name(source['display_name'], paper_type)
      return nil unless found
      # Repositories list departments and labs ("Robotics Institute") as sources.
      return nil if paper_type != 'preprint' && source['type'] == 'repository' && !found.match?(VENUE_WORD)
      found
    end

    # Returns [venue, rule] or nil.
    def self.pick(work, paper_type = work['type'])
      primary = work['primary_location'] || {}
      others = Array(work['locations'])
      found = name(primary['raw_source_name'], paper_type)
      found = nil if found && paper_type != 'preprint' && primary.dig('source', 'type') == 'repository' && !found.match?(VENUE_WORD)
      return [found, 'publisher name (primary location)'] if found
      others.each do |loc|
        source = loc['source']
        next unless source && source['type'] != 'repository'
        found = name(source['display_name'], paper_type)
        return [found, 'journal or conference of another location'] if found
      end
      others.each do |loc|
        found = name(loc['raw_source_name'], paper_type)
        next if found && paper_type != 'preprint' && loc.dig('source', 'type') == 'repository' && !found.match?(VENUE_WORD)
        return [found, 'publisher name (other location)'] if found
      end
      return nil unless paper_type == 'preprint'
      others.each do |loc|
        found = name(loc.dig('source', 'display_name'), paper_type)
        return [found, 'repository of a preprint'] if found
      end
      nil
    end
  end
end
