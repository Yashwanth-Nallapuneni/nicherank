#!/usr/bin/env ruby
# frozen_string_literal: true

# Builds db/data/manual/venue_backfill.csv: a venue for papers that have none in the database.
# Reads the database (read-only) to find them, the cached OpenAlex records for names
# (lib/venue_fallback.rb), with --openalex today's OpenAlex records (needs OPENALEX_API_KEY in
# PRIVATE_ENV), with --links the publisher page behind the paper's own link (lib/venue_links.rb;
# uses the records --openalex saved; DBLP links are read from tmp/dblp/dblp.xml.gz, the dump
# published at https://dblp.org/xml/), with --dblp-titles the same dump searched by title, year and
# author, entries typed by hand in db/data/manual/venue_manual.csv and, with --crossref, Crossref's public API (by DOI) for the rest.
# Writes only the CSV. Apply it with load_venue_backfill.rb.
# Usage: ruby script/data/build_venue_backfill.rb PRIVATE_ENV [--openalex] [--links] [--dblp-titles] [--crossref]
require 'pg'
require 'zlib'
require 'net/http'
require_relative 'lib/nicherank'
require_relative 'lib/venue_fallback'
require_relative 'lib/venue_links'

root = File.expand_path('../..', __dir__)
manual = File.join(root, 'db/data/manual')
env = ARGV.find { |a| !a.start_with?('--') } or abort('Usage: build_venue_backfill.rb PRIVATE_ENV [--openalex] [--links] [--dblp-titles] [--crossref]')
database_url = File.readlines(env, chomp: true).find { |l| l.start_with?('DATABASE_URL=') }&.split('=', 2)&.last
abort('Missing DATABASE_URL') if database_url.to_s.empty?
db = PG.connect(database_url)
db.exec('SET default_transaction_read_only = on')
path = File.join(manual, 'venue_backfill.csv')
previous = File.exist?(path) ? NicheRank.read_csv(path).to_h { |r| [r['openalex_id'], r] } : {}
wanted = db.exec("SELECT openalex_id, paper_type, doi, title FROM papers WHERE venue IS NULL OR btrim(venue) = ''").to_h { |r| [r['openalex_id'], r] }
db.close

# Same batch order as export_full.rb, so the same copy of a work is read first.
manifests = Dir[File.join(root, 'tmp/work_batches/*.manifest.json')].map { |f| [f, JSON.parse(File.read(f))] }
manifests.sort_by! { |f, m| m['completed_at'].to_s < '2026-11-06' ? [0, File.basename(f)] : [1, m['completed_at'].to_s, File.basename(f)] }
works = {}
manifests.each do |manifest, _|
  Zlib::GzipReader.open(manifest.delete_suffix('.manifest.json')) do |gz|
    gz.each_line do |line|
      id = line[%r{"id":"https://openalex\.org/(W\d+)"}, 1]
      next unless id && wanted.key?(id) && !works.key?(id)
      work = JSON.parse(line)
      works[id] = work if work['id'].to_s.end_with?("/#{id}")
    end
  end
end

rows = {}
wanted.each do |id, paper|
  work = works[id] or next
  venue, rule = NicheRank::VenueFallback.pick(work, paper['paper_type'])
  rows[id] = { 'openalex_id' => id, 'paper_type' => paper['paper_type'], 'venue' => venue, 'rule' => rule, 'doi' => paper['doi'] } if venue
end
puts "papers without a venue: #{wanted.size}; raw records found: #{works.size}; named from OpenAlex records: #{rows.size}"

if ARGV.include?('--openalex')
  key = File.readlines(env, chomp: true).find { |l| l.start_with?('OPENALEX_API_KEY=') }&.split('=', 2)&.last
  abort('Missing OPENALEX_API_KEY') if key.to_s.empty?
  cache = File.join(root, 'tmp/openalex_venue')
  FileUtils.mkdir_p(cache)
  todo = wanted.keys.reject { |id| rows.key?(id) }.sort
  fetched = todo.select { |id| File.exist?(File.join(cache, "#{id}.json")) }
  puts "fetching #{todo.size - fetched.size} works again from OpenAlex"
  (todo - fetched).each_slice(50) do |ids|
    uri = URI("https://api.openalex.org/works?filter=openalex:#{ids.join('%7C')}&per-page=50&select=id,primary_location,locations&api_key=#{key}")
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 60) { |h| h.get(uri.request_uri, 'User-Agent' => 'NicheRank-course-data/0.1') }
    break puts("OpenAlex answered #{res.code}; rerun later to resume") unless res.code == '200'
    found = JSON.parse(res.body).fetch('results').to_h { |w| [w['id'].split('/').last, w] }
    ids.each { |id| NicheRank.atomic_json(File.join(cache, "#{id}.json"), found[id] || {}) }
    sleep 0.2
  end
  added = missing = 0
  todo.each do |id|
    file = File.join(cache, "#{id}.json")
    next unless File.exist?(file)
    work = JSON.parse(File.read(file))
    next missing += 1 if work.empty?
    type = wanted[id]['paper_type']
    source = NicheRank::VenueFallback.primary_source(work, type)
    venue, rule = source ? [source, 'source'] : NicheRank::VenueFallback.pick(work, type)
    next unless venue
    rows[id] = { 'openalex_id' => id, 'paper_type' => type, 'venue' => venue, 'rule' => "OpenAlex fetched again: #{rule}", 'doi' => wanted[id]['doi'] }
    added += 1
  end
  puts "named from OpenAlex fetched again: #{added}; no longer returned by OpenAlex: #{missing}"
end

if ARGV.include?('--links')
  cache = File.join(root, 'tmp/venue_links')
  FileUtils.mkdir_p(cache)
  # Returns the page, or nil. Only successful and "not found" answers are cached; refusals are not retried or worked around.
  page = lambda do |address, hops = 0|
    file = File.join(cache, "#{Digest::SHA256.hexdigest(address)[0, 24]}.json")
    return JSON.parse(File.read(file))['body'] if File.exist?(file)
    uri = URI(address)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 40) { |h| h.get(uri.request_uri, 'User-Agent' => 'NicheRank-course-data/0.1') }
    return page.(URI.join(address, res['location']).to_s, hops + 1) if res.is_a?(Net::HTTPRedirection) && hops < 4
    next puts("  #{res.code} from #{address}") unless %w[200 404].include?(res.code)
    body = res.code == '200' ? res.body.dup.force_encoding('UTF-8').scrub : nil
    NicheRank.atomic_json(file, { 'url' => address, 'body' => body })
    sleep 0.5
    body
  end
  links = NicheRank::VenueLinks
  added = Hash.new(0)
  wanted.each do |id, paper|
    next if rows.key?(id)
    record = File.join(root, 'tmp/openalex_venue', "#{id}.json")
    next unless File.exist?(record)
    urls = Array(JSON.parse(File.read(record))['locations']).filter_map { |l| l['landing_page_url'] }
    venue = rule = evidence = nil
    urls.each do |url|
      if (acl = links.acl_id(url))
        name, title = links.acl_bib(page.("https://aclanthology.org/#{acl}.bib"))
        venue, rule = name, 'ACL Anthology record' if name && links.same_title?(title, paper['title'])
      elsif (volume = links.pmlr_volume(url))
        venue, rule = links.pmlr_page_name(page.("https://proceedings.mlr.press/#{volume}/")), 'PMLR volume page'
      elsif (use = links.usenix(url))
        flagship = links::USENIX_FLAGSHIPS[use['series']]
        venue, rule = flagship, 'USENIX link (conference code)' if flagship
        venue, rule = links.usenix_page_name(page.("https://www.usenix.org/conference/#{use['code']}")), 'USENIX conference page' unless flagship
      end
      venue &&= NicheRank::VenueFallback.name(venue, paper['paper_type'])
      break evidence = url if venue
    end
    next unless venue
    rows[id] = { 'openalex_id' => id, 'paper_type' => paper['paper_type'], 'venue' => venue, 'rule' => rule, 'doi' => paper['doi'], 'evidence' => evidence }
    added[rule] += 1
  end
  dump = File.join(root, 'tmp/dblp/dblp.xml.gz')
  if File.exist?(dump)
    keyed = wanted.keys.reject { |id| rows.key?(id) }.filter_map do |id|
      record = File.join(root, 'tmp/openalex_venue', "#{id}.json")
      next unless File.exist?(record)
      url = Array(JSON.parse(File.read(record))['locations']).filter_map { |l| l['landing_page_url'] }.find { |u| links.dblp_key(u) }
      url && [id, links.dblp_key(url), url]
    end
    saved = File.join(root, 'tmp/dblp/records.json')
    records = File.exist?(saved) ? JSON.parse(File.read(saved)) : {}
    missing = keyed.map { |_, key, _| key }.reject { |key| records.key?(key) }.to_set
    unless missing.empty?
      puts "reading #{missing.size} records from the DBLP dump"
      found = Zlib::GzipReader.open(dump) { |gz| links.dblp_records(gz, missing) }
      missing.each { |key| records[key] = found[key] || {} }
      NicheRank.atomic_json(saved, records)
    end
    keyed.each do |id, key, url|
      hit = records[key]
      next unless hit['venue'] && links.same_title?(hit['title'], wanted[id]['title'])
      venue = NicheRank::VenueFallback.name(links.dblp_venue(hit['venue']), wanted[id]['paper_type'])
      next unless venue
      rows[id] = { 'openalex_id' => id, 'paper_type' => wanted[id]['paper_type'], 'venue' => venue, 'rule' => 'DBLP record', 'doi' => wanted[id]['doi'], 'evidence' => url }
      added['DBLP record'] += 1
    end
    puts "DBLP links: #{keyed.size}; named: #{added['DBLP record']}"
  end
  puts "named from publisher links: #{added.values.sum} #{added}"
end

if ARGV.include?('--dblp-titles')
  links = NicheRank::VenueLinks
  dump = File.join(root, 'tmp/dblp/dblp.xml.gz')
  abort("Missing #{dump}") unless File.exist?(dump)
  db = PG.connect(database_url)
  db.exec('SET default_transaction_read_only = on')
  about = db.exec(<<~SQL).to_h { |r| [r['openalex_id'], r] }
    SELECT p.openalex_id, p.year, string_agg(pr.name, '|') AS professors FROM papers p
    JOIN authorships a ON a.paper_id = p.id JOIN professors pr ON pr.id = a.professor_id
    WHERE p.venue IS NULL OR btrim(p.venue) = '' GROUP BY p.openalex_id, p.year
  SQL
  db.close
  keys = wanted.reject { |id, _| rows.key?(id) }.filter_map do |id, p|
    key = links.plain(p['title'])
    [id, key] if key.length >= 20 && p['title'].to_s.split.size >= 3 && about.key?(id)
  end.to_h
  saved = File.join(root, 'tmp/dblp/titles.json')
  cached = File.exist?(saved) ? JSON.parse(File.read(saved)) : { 'searched' => [], 'found' => {} }
  missing = keys.values.to_set - cached['searched']
  unless missing.empty?
    puts "searching the DBLP dump for #{missing.size} titles (takes several minutes)"
    found = Zlib::GzipReader.open(dump) { |gz| links.dblp_by_title(gz, missing) }
    cached = { 'searched' => cached['searched'] | missing.to_a, 'found' => cached['found'].merge(found) }
    NicheRank.atomic_json(saved, cached)
  end
  added = unfit = 0
  keys.each do |id, key|
    entries = cached['found'][key] or next
    surnames = about[id]['professors'].split('|').map { |n| links.surname(n) }
    venue, record = links.dblp_choose(entries, about[id]['year'], surnames, wanted[id]['paper_type'] == 'preprint')
    venue &&= NicheRank::VenueFallback.name(venue, wanted[id]['paper_type'])
    next unfit += 1 unless venue
    rows[id] = { 'openalex_id' => id, 'paper_type' => wanted[id]['paper_type'], 'venue' => venue, 'rule' => 'DBLP title, year and author match',
                 'doi' => wanted[id]['doi'], 'evidence' => "https://dblp.org/rec/#{record}" }
    added += 1
  end
  puts "named by DBLP title match: #{added}; title found but not usable (author, year, preprint only or ambiguous): #{unfit}"
end

by_hand = File.join(manual, 'venue_manual.csv')
if File.exist?(by_hand)
  typed = NicheRank.read_csv(by_hand).reject { |r| r['venue'].to_s.strip.empty? }
  typed.each do |r|
    next unless (paper = wanted[r['openalex_id']])
    rows[r['openalex_id']] = { 'openalex_id' => r['openalex_id'], 'paper_type' => paper['paper_type'], 'venue' => r['venue'].strip,
                               'rule' => r['status'].to_s.empty? ? 'checked by hand' : 'OpenReview acceptance', 'doi' => paper['doi'], 'evidence' => r['url'] }
  end
  puts "from venue_manual.csv (OpenReview or typed): #{typed.size}"
end

if ARGV.include?('--crossref')
  cache = File.join(root, 'tmp/crossref')
  FileUtils.mkdir_p(cache)
  todo = wanted.reject { |id, p| rows.key?(id) || p['doi'].to_s.empty? }
  puts "looking up #{todo.size} DOIs at Crossref"
  added = 0
  todo.each do |id, paper|
    doi = NicheRank.doi(paper['doi'])
    file = File.join(cache, "#{Digest::SHA256.hexdigest(doi)[0, 24]}.json")
    unless File.exist?(file)
      uri = URI("https://api.crossref.org/works/#{URI.encode_www_form_component(doi)}")
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 40) { |h| h.get(uri.request_uri, 'User-Agent' => 'NicheRank-course-data/0.1') }
      break puts("Crossref rate limit; rerun later to resume") if res.code == '429'
      next unless %w[200 404].include?(res.code)
      body = res.code == '200' ? JSON.parse(res.body).fetch('message') : {}
      NicheRank.atomic_json(file, { 'doi' => doi, 'container-title' => body['container-title'], 'event' => body.dig('event', 'name') })
      sleep 0.15
    end
    hit = JSON.parse(File.read(file))
    venue = [Array(hit['container-title']).first, hit['event']].filter_map { |v| NicheRank::VenueFallback.name(v, paper['paper_type']) }.first
    next unless venue
    rows[id] = { 'openalex_id' => id, 'paper_type' => paper['paper_type'], 'venue' => venue, 'rule' => 'Crossref record of the DOI', 'doi' => paper['doi'] }
    added += 1
  end
  puts "named from Crossref: #{added}"
end

# Keep earlier entries for papers that are already filled, so the CSV stays the full record.
merged = previous.merge(rows).values.sort_by { |r| r['openalex_id'] }
NicheRank.write_csv(path, %w[openalex_id paper_type venue rule doi evidence], merged)
puts "venue_backfill.csv: #{merged.size} rows; still without a venue: #{wanted.size - rows.size}"
puts merged.map { |r| r['rule'] }.tally.sort_by { |_, n| -n }.map { |k, n| "  #{n.to_s.rjust(5)}  #{k}" }
