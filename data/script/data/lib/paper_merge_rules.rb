# frozen_string_literal: true

require 'set'
require_relative 'nicherank'

module NicheRank
  # Conservative rules for papers that are the same work stored twice with the same title.
  # Each paper is a Hash with: id, openalex_id, title, year, paper_type, venue, doi,
  # citations, abstract (start is enough), profs (Array of professor ids).
  # Only the clear cases below are linked. Conference and journal versions, workshop and
  # main-track versions, repository copies, book chapters and anything else are left alone.
  module PaperMergeRules
    module_function

    NEWSLETTER = /\A(ACM )?(SIGPLAN Notices|SIGARCH Computer Architecture News|SIGOPS Operating Systems Review|SIGMETRICS Performance Evaluation Review|SIGCOMM Computer Communication Review|SIGMOD Record|SIGBED Review|SIGSOFT Software Engineering Notes|SIGecom Exchanges|SIGACT News|SIGLOG News|SIGCSE Bulletin|SIGMOBILE Mobile Computing and Communications Review|SIGAda Ada Letters)/i
    POMACS = /\AProceedings of the ACM on Measurement and Analysis of Computing Systems\z/i
    SIGMETRICS_CONF = /\AACM SIGMETRICS International Conference on Measurement and Modeling of Computer Systems/i
    PREPRINT_DOI = %r{\A10\.(48550/arxiv\.|2139/ssrn\.|1101/(\d{6}|\d{4}\.\d\d\.\d\d\.))}
    PREPRINT_VENUE = /arxiv|biorxiv|medrxiv|ssrn|research square|osf preprints|techrxiv|chemrxiv|preprints\.org|cryptology eprint/i
    NOT_A_PAPER = /\b(erratum|errata|correction|corrigendum|retraction|retracted|technical committee|front matter|editorial|message from|keynote|panel|tutorial|introduction|conclusions?|preface|foreword|proceedings|workshop on|symposium on|reviewer|in memoriam|obituary)\b/i
    REPOSITORY = /repositor|dspace|escholarship|digital commons|scholarworks|universit|college|institut|library|archive|figshare|zenodo|research portal|osf|\bpure\b|\bhal\b|e-zone|thesis|dissertation/i
    MIN_TITLE = 20

    def key(title) = title.to_s.unicode_normalize(:nfkc).downcase.gsub(/[^\p{L}\p{N}]/, '')
    def doi(paper) = NicheRank.doi(paper['doi'])

    # A preprint server copy. A record typed preprint but carrying a formal DOI (a LIPIcs paper,
    # a Genome Research article under 10.1101/gr.) is not one.
    def preprint?(paper)
      d = doi(paper)
      return true if d.match?(PREPRINT_DOI)
      d.empty? && paper['paper_type'] == 'preprint' && paper['venue'].to_s.match?(PREPRINT_VENUE)
    end

    def newsletter?(paper) = paper['venue'].to_s.match?(NEWSLETTER)
    def mirror?(paper) = doi(paper).start_with?('10.5555/')

    def acm_parts(paper)
      d = doi(paper)
      (m = d.match(%r{\A10\.1145/(\d+)\.(\d+)\z})) ? [m[1], m[2]] : ((m = d.match(%r{\A10\.1145/(\d+)\z})) ? [nil, m[1]] : nil)
    end

    def venue_key(paper)
      v = paper['venue'].to_s.downcase.sub(/\s*\(.*\)\s*\z/, '').gsub(/[^a-z]/, '')
      return 'vldb' if v.include?('vldb') || v == 'verylargedatabases'
      v
    end

    def year_gap(a, b) = (a['year'].to_i - b['year'].to_i).abs
    def shared_professor?(a, b) = !(Array(a['profs']) & Array(b['profs'])).empty?

    def abstract_key(paper) = paper['abstract'].to_s.downcase.gsub(/[^a-z0-9]/, '')[0, 60].to_s

    def same_abstract?(a, b)
      x, y = abstract_key(a), abstract_key(b)
      x.size >= 40 && x == y
    end

    # The reason two papers are the same work, or nil. Never links two preprints to a
    # published paper here; preprints are attached later, one published version at a time.
    def link(a, b)
      return nil unless shared_professor?(a, b) && year_gap(a, b) <= 1
      return nil if preprint?(a) || preprint?(b)
      pa, pb = acm_parts(a), acm_parts(b)
      if pa && pb && pa[1] == pb[1] && (newsletter?(a) ^ newsletter?(b) || newsletter?(a) && newsletter?(b))
        return 'acm_sig_reprint'
      end
      return 'sigmetrics_conference_entry' if a['venue'].to_s.match?(POMACS) && b['venue'].to_s.match?(SIGMETRICS_CONF) ||
                                               b['venue'].to_s.match?(POMACS) && a['venue'].to_s.match?(SIGMETRICS_CONF)
      return 'acm_mirror_doi' if (mirror?(a) ^ mirror?(b)) && (venue_key(a) == venue_key(b) || same_abstract?(a, b))
      return 'same_venue_registered_twice' if registered_twice?(a, b)
      nil
    end

    # Same venue, same year, same abstract, two DOIs. Left out: book chapters, companion
    # (poster/demo) entries, and two numbers in one proceedings, which may be a paper and its
    # demo or extended abstract.
    def registered_twice?(a, b)
      da, db = doi(a), doi(b)
      return false if venue_key(a).empty? || venue_key(a) != venue_key(b) || a['year'].to_i != b['year'].to_i
      return false if da.empty? || db.empty? || da == db || !same_abstract?(a, b)
      return false if [a, b].any? { |p| p['paper_type'] == 'book-chapter' } || (da + db).include?('companion')
      container = ->(d) { d.sub(%r{[./][^./]+\z}, '') }
      container.call(da) != container.call(db)
    end

    # Order for the copy to keep: published, not a newsletter reprint or mirror, the full
    # POMACS paper over the SIGMETRICS conference entry, a counted venue, a DOI, citations.
    def keep_order(paper, counted)
      [preprint?(paper) ? 1 : 0, newsletter?(paper) ? 1 : 0, mirror?(paper) ? 1 : 0,
       paper['venue'].to_s.match?(SIGMETRICS_CONF) ? 1 : 0, counted.call(paper) ? 0 : 1,
       doi(paper).start_with?('10.48550/arxiv.') ? 0 : 1,
       doi(paper).empty? ? 1 : 0, -paper['citations'].to_i, paper['id'].to_i]
    end

    # Returns merges [{discarded, retained, reason}] for one same-title group.
    def merges(group, counted: ->(_) { false })
      return [] if group.size < 2
      title = group.first['title'].to_s
      return [] if key(title).size < MIN_TITLE || title.match?(NOT_A_PAPER) || title.match?(/\[[^\]]+\]\s*\z|spotlight/i)

      parent = group.to_h { |p| [p['id'], p['id']] }
      find = ->(id) { parent[id] == id ? id : (parent[id] = find.call(parent[id])) }
      reasons = {}
      group.combination(2) do |a, b|
        reason = link(a, b) or next
        parent[find.call(b['id'])] = find.call(a['id'])
        reasons[[a['id'], b['id']]] = reasons[[b['id'], a['id']]] = reason
      end
      components = group.reject { |p| preprint?(p) }.group_by { |p| find.call(p['id']) }.values

      # A component may only hold one main publication venue (plus reprints and mirrors).
      components.reject! do |c|
        main = c.reject { |p| newsletter?(p) || mirror?(p) || p['venue'].to_s.match?(SIGMETRICS_CONF) }
        main.map { |p| venue_key(p) }.uniq.size > 1
      end

      result = []
      components.each do |c|
        next if c.size < 2
        kept = c.min_by { |p| keep_order(p, counted) }
        (c - [kept]).each do |p|
          reason = reasons[[kept['id'], p['id']]] || reasons.find { |(x, y), _| y == p['id'] && c.any? { |q| q['id'] == x } }&.last
          result << { 'discarded' => p, 'retained' => kept, 'reason' => reason }
        end
      end

      preprints = group.select { |p| preprint?(p) }
      published = group.reject { |p| preprint?(p) }
      kept_of = ->(p) { result.find { |m| m['discarded']['id'] == p['id'] }&.dig('retained') || p }
      if published.empty?
        if preprints.size > 1
          kept = preprints.min_by { |p| keep_order(p, counted) }
          (preprints - [kept]).each do |p|
            next unless shared_professor?(p, kept) && year_gap(p, kept) <= 1
            result << { 'discarded' => p, 'retained' => kept, 'reason' => 'preprint_copy' }
          end
        end
      else
        preprints.each do |p|
          targets = published.select { |q| shared_professor?(p, q) && (-1..3).cover?(q['year'].to_i - p['year'].to_i) }
          # A university or data repository copy is not the published version.
          next if targets.any? { |q| q['venue'].to_s.match?(REPOSITORY) }
          targets = targets.map { |q| kept_of.call(q) }.uniq { |q| q['id'] }
          next unless targets.size == 1 # a conference and a journal version: unclear which, so leave it
          result << { 'discarded' => p, 'retained' => targets.first, 'reason' => 'preprint_of_published' }
        end
      end
      result
    end
  end
end
