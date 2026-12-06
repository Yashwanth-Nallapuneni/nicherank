#!/usr/bin/env ruby
# frozen_string_literal: true

# Writes reports/venue_backfill/missing_venues.csv: every paper that still has no venue in the
# database, with the reason found in the cached evidence. Read-only on the database.
# Usage: ruby script/data/report_missing_venues.rb PRIVATE_ENV
require 'pg'
require_relative 'lib/nicherank'

root = File.expand_path('../..', __dir__)
env = ARGV.first or abort('Usage: report_missing_venues.rb PRIVATE_ENV')
database_url = File.readlines(env, chomp: true).find { |l| l.start_with?('DATABASE_URL=') }&.split('=', 2)&.last
abort('Missing DATABASE_URL') if database_url.to_s.empty?
db = PG.connect(database_url)
db.exec('SET default_transaction_read_only = on')
papers = db.exec("SELECT openalex_id, paper_type, year, title, doi FROM papers WHERE venue IS NULL OR btrim(venue) = '' ORDER BY openalex_id").to_a
db.close

sheet_file = File.join(root, 'db/data/manual/venue_manual.csv')
openreview = File.exist?(sheet_file) ? NicheRank.read_csv(sheet_file).to_h { |r| [r['openalex_id'], r['status'].to_s] } : {}
titles_file = File.join(root, 'tmp/dblp/titles.json')
titles = File.exist?(titles_file) ? JSON.parse(File.read(titles_file))['found'] : {}
require_relative 'lib/venue_links'

reason = lambda do |p|
  record_file = File.join(root, 'tmp/openalex_venue', "#{p['openalex_id']}.json")
  record = File.exist?(record_file) ? JSON.parse(File.read(record_file)) : nil
  locations = Array(record && record['locations'])
  urls = locations.filter_map { |l| l['landing_page_url'] }.join(' ')
  names = locations.flat_map { |l| [l['raw_source_name'], l.dig('source', 'display_name'), l['raw_type']] }.compact.join(' | ')
  if (status = openreview[p['openalex_id']]) && !status.empty?
    next ['OpenReview: withdrawn or desk rejected', status] if status.match?(/withdr|desk/i)
    next ['OpenReview: rejected', status] if status.match?(/reject/i)
    next ['OpenReview: submitted, not shown as accepted', status] if status.match?(/submitted|submission|under review/i)
    next ['OpenReview: record not found', status] if status == 'not found'
    next ['OpenReview: no acceptance shown', status]
  end
  next ['Thesis or dissertation (no venue exists)', names[0, 150]] if "#{names} #{urls}".match?(/thes[ie]s|dissertation/i)
  next ['Record no longer returned by OpenAlex', ''] if record && record.empty?
  if (entries = titles[NicheRank::VenueLinks.plain(p['title'])])
    next ['DBLP lists only the arXiv (CoRR) version', ''] if entries.all? { |e| e['venue'] == 'CoRR' }
    next ['DBLP has the title, but author, year or venue did not clearly match', entries.map { |e| "#{e['venue']} #{e['year']}" }.uniq.join('; ')[0, 150]]
  end
  next ['Only an arXiv or preprint copy found', urls[0, 150]] if urls.match?(/arxiv\.org|eprint\.iacr|journals\/corr/i)
  next ['Only a university or data repository copy', names[0, 150]] if locations.any? { |l| l.dig('source', 'type') == 'repository' }
  next ['Only a web link, which names no venue', urls[0, 150]] unless urls.empty?
  ['No source information at all', '']
end

rows = papers.map do |p|
  why, detail = reason.(p)
  p.slice('openalex_id', 'paper_type', 'year', 'title', 'doi').merge('reason' => why, 'detail' => detail)
end
directory = File.join(root, 'reports/venue_backfill')
FileUtils.mkdir_p(directory)
NicheRank.write_csv(File.join(directory, 'missing_venues.csv'), %w[openalex_id paper_type year title doi reason detail], rows)
puts "papers without a venue: #{rows.size}"
rows.map { |r| r['reason'] }.tally.sort_by { |_, n| -n }.each { |why, n| puts "  #{n.to_s.rjust(5)}  #{why}" }
