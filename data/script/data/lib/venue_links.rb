# frozen_string_literal: true

require 'cgi'

module NicheRank
  # Reads a venue from a paper's own link at a publisher (USENIX, PMLR, ACL Anthology).
  # The link only says where to look; the name comes from that publisher's page or record,
  # except for the five USENIX flagship codes, which use the names the ranking already uses.
  module VenueLinks
    USENIX_FLAGSHIPS = {
      'sec' => 'USENIX Security Symposium', 'usenixsecurity' => 'USENIX Security Symposium',
      'nsdi' => 'Networked Systems Design and Implementation', 'osdi' => 'Operating Systems Design and Implementation',
      'atc' => 'USENIX Annual Technical Conference', 'fast' => 'File and Storage Technologies'
    }.freeze
    # Talks and programme listings are not papers.
    NOT_A_PAPER = %r{keynote|panel|slides|poster|(program|programme|presentation)/?\z|/enigma}i

    # USENIX link -> { 'code' => 'woot20', 'series' => 'woot' } or nil.
    def self.usenix(url)
      return nil unless url.to_s.match?(%r{\Ahttps?://([a-z]+\.)?usenix\.org/}) && !url.match?(NOT_A_PAPER)
      code = url[%r{/(?:conference|events)/(?!protected-files)([a-z]+\d{2}(?:\d{2})?)/}, 1] ||
             url[%r{/system/files/(?:conference/)?([a-z]+?\d{2}(?:\d{2})?)(?=[-_a-z/.])}, 1]
      code && { 'code' => code, 'series' => code.sub(/\d+\z/, '') }
    end

    def self.usenix_page_name(html)
      title = html.to_s[%r{<title>(.*?)</title>}m, 1] or return nil
      name = CGI.unescapeHTML(title).sub(/\s*\|\s*USENIX\s*\z/, '').strip
      name.empty? || name.match?(/not found|access denied/i) ? nil : name
    end

    def self.pmlr_volume(url) = url.to_s[%r{\Ahttps?://proceedings\.mlr\.press/(v\d+)/[^/]+}, 1]

    def self.pmlr_page_name(html)
      title = html.to_s[%r{<title>(.*?)</title>}m, 1] or return nil
      name = CGI.unescapeHTML(title)[/\|\s*(.+?)(\s+Held (in|on|at|as|virtually)\b|\s+Published as\b)/m, 1] or return nil
      name = name.gsub(/\s+/, ' ').strip.sub(/\s+on \d{1,2}\b[-\p{L}\d ]*\b\d{4}\z/, '')
      return 'Conference on Robot Learning' if name.match?(/\A(Proceedings of the )?Conference on Robot Learning\z/i)
      # The main conference is written the way the ranking knows it; workshops keep their full title.
      return 'International Conference on Machine Learning' if name.match?(/\AProceedings of the \d+(st|nd|rd|th) International Conference on Machine Learning\z/i)
      name
    end

    def self.acl_id(url)
      url.to_s[%r{\Ahttps?://(?:www\.)?(?:aclanthology\.org|aclweb\.org/anthology)/([A-Z]\d{2}-\d{4}|\d{4}\.[a-z0-9]+-[a-z0-9]+\.\d+)(?=/|\.pdf|\z)}, 1]
    end

    # Returns [venue, title] from an ACL Anthology .bib file.
    def self.acl_bib(text)
      field = lambda do |key|
        value = text.to_s[/^\s*#{key}\s*=\s*"((?:[^"\\]|\\.)*)"/m, 1]
        value && value.gsub(/[{}\\]/, '').gsub(/\s+/, ' ').strip
      end
      [field.('booktitle') || field.('journal'), field.('title')]
    end

    # DBLP's short names for main conferences, written the way the ranking knows them.
    # A workshop has its own booktitle ("ViGIL@NeurIPS") and is left as it is.
    DBLP_MAIN = { 'IJCAI' => 'International Joint Conference on Artificial Intelligence', 'NIPS' => 'neural information processing systems',
                  'NeurIPS' => 'neural information processing systems', 'ICML' => 'International Conference on Machine Learning',
                  'Proc. ACM Hum. Comput. Interact.' => 'Proceedings of the ACM on Human-Computer Interaction' }.freeze

    # "db/conf/nips/vigil2019.html#WangJIWKR19" -> "conf/nips/WangJIWKR19"; CoRR (arXiv) is not a venue.
    def self.dblp_key(url)
      m = url.to_s.match(%r{\Ahttps?://dblp[^/]*/(?:.*/)?db/(conf|journals)/([\w-]+)/[^#]*#([\w-]+)\z}) or return nil
      m[2] == 'corr' ? nil : "#{m[1]}/#{m[2]}/#{m[3]}"
    end

    def self.dblp_venue(name)
      DBLP_MAIN.fetch(name, name).sub(/\s*\(\d+\)\z/, '') # "ISRR (2)" is the second volume
    end

    # Letters and digits only, accents removed; DBLP writes accents as entities ("&uuml;").
    def self.plain(text)
      t = text.to_s.gsub(/<[^>]*>/, '').gsub('&szlig;', 'ss').gsub(/&([a-zA-Z])(?:uml|acute|grave|circ|tilde|ring|cedil|slash|caron);/, '\1')
      CGI.unescapeHTML(t).unicode_normalize(:nfkd).downcase.gsub(/\p{Mn}/, '').gsub(/[^\p{L}\p{N}]/, '')
    end

    # "Wei Wang 0001" -> "wang"
    def self.surname(name)
      parts = name.to_s.sub(/\s+\d{4}\z/, '').split.reject { |w| w.match?(/\A(jr|sr|ii|iii|iv)\.?\z/i) }
      plain(parts.last)
    end

    # Every DBLP entry whose title is one of titles (plain form): plain title -> entries.
    def self.dblp_by_title(io, titles)
      found = Hash.new { |h, k| h[k] = [] }
      entry = nil
      each_dblp_line(io) do |line|
        if (m = line.match(/<(inproceedings|article|incollection)\s[^>]*key="([^"]+)"/))
          entry = { 'kind' => m[1], 'key' => m[2], 'authors' => [] }
        end
        next unless entry
        if (author = line[%r{<author[^>]*>(.*?)</author>}, 1])
          entry['authors'] << author
        elsif (title = line[%r{<title[^>]*>(.*?)</title>}, 1])
          entry['title'] = title
        elsif (year = line[%r{<year>(\d+)</year>}, 1])
          entry['year'] = year.to_i
        elsif (venue = line[%r{<(?:booktitle|journal)>(.*?)</(?:booktitle|journal)>}, 1])
          entry['venue'] ||= CGI.unescapeHTML(venue)
        end
        next unless line.match?(%r{</(?:inproceedings|article|incollection)>})
        key = plain(entry['title'])
        found[key] << entry.except('title') if titles.include?(key) && entry['venue']
        entry = nil
      end
      found
    end

    # The venue for one paper from the entries sharing its title, or nil when none or more than one fits.
    # A preprint is only ever named arXiv; a published paper never is. An author's surname and the
    # year (give or take one) have to agree.
    def self.dblp_choose(entries, year, surnames, preprint)
      fits = Array(entries).select do |e|
        (e['year'].to_i - year.to_i).abs <= 1 && !(e['authors'].map { |a| surname(a) } & surnames).empty? &&
          (e['venue'] == 'CoRR') == preprint
      end
      same_year = fits.select { |e| e['year'].to_i == year.to_i }
      fits = same_year unless same_year.empty?
      return nil unless fits.map { |e| dblp_venue(e['venue']) }.uniq.size == 1
      [preprint ? 'arXiv' : dblp_venue(fits.first['venue']), fits.first['key']]
    end

    # The dump often puts the end of one record and the start of the next on one line.
    def self.each_dblp_line(io)
      io.each_line do |raw|
        line = raw.dup.force_encoding('ISO-8859-1').encode('UTF-8')
        line.split(%r{(?<=</article>)|(?<=</inproceedings>)|(?<=</incollection>)}).each { |part| yield part }
      end
    end

    # Reads the wanted records from DBLP's XML dump: key -> { 'venue' => ..., 'title' => ... }.
    def self.dblp_records(io, keys)
      found = {}
      current = nil
      each_dblp_line(io) do |line|
        if (key = line[/<(?:inproceedings|article)\s[^>]*key="([^"]+)"/, 1])
          current = keys.include?(key) ? (found[key] = {}) : nil
        end
        next unless current
        if (name = line[%r{<(?:booktitle|journal)>(.*?)</(?:booktitle|journal)>}, 1])
          current['venue'] ||= CGI.unescapeHTML(name)
        elsif (title = line[%r{<title[^>]*>(.*?)</title>}, 1])
          current['title'] ||= CGI.unescapeHTML(title.gsub(/<[^>]*>|&[a-z]+;/i) { |x| x == '&amp;' ? '&' : '' })
        end
        current = nil if line.match?(%r{</(?:inproceedings|article)>})
      end
      found
    end

    def self.same_title?(a, b)
      x, y = [a, b].map { |t| CGI.unescapeHTML(t.to_s).unicode_normalize(:nfkd).downcase.gsub(/[^a-z0-9]/, '') }
      !x.empty? && (x == y || (x.length > 25 && y.start_with?(x)) || (y.length > 25 && x.start_with?(y)))
    end
  end
end
