#!/usr/bin/env ruby
# frozen_string_literal: true

# Builds db/data/manual/paper_merges.csv: papers stored twice that are clearly the same work.
# Reads the database (read-only). Two kinds of rows:
#   1. Same-title copies that pass lib/paper_merge_rules.rb (ACM newsletter reprints, the
#      SIGMETRICS conference entry of a POMACS paper, ACM mirror DOIs, one paper registered twice
#      in the same venue, and arXiv/SSRN/bioRxiv preprints of one published version).
#   2. Machine-translated Japanese records ("... [Powered by NICT]") that OpenAlex itself now
#      redirects to the English original, when that original is already in the database.
#      Uses the OpenAlex answers cached in tmp/dedup/nict_openalex/ (fetch with --fetch).
# Writes only the CSV. Apply it with load_paper_merges.rb.
# Usage: ruby script/data/build_paper_merges.rb PRIVATE_ENV [--fetch]
require 'pg'
require 'yaml'
require 'json'
require 'net/http'
require_relative 'lib/nicherank'
require_relative 'lib/paper_merge_rules'

root = File.expand_path('../..', __dir__)
env = ARGV.find { |a| !a.start_with?('--') } or abort('Usage: build_paper_merges.rb PRIVATE_ENV [--fetch]')
settings = File.readlines(env, chomp: true).filter_map { |l| l.sub(/\Aexport\s+/, '').split('=', 2) if l.include?('=') }.to_h
settings.transform_values! { |v| v.delete_prefix('"').delete_suffix('"').delete_prefix("'").delete_suffix("'") }
abort('Missing DATABASE_URL') if settings['DATABASE_URL'].to_s.empty?
db = PG.connect(settings['DATABASE_URL'])
db.exec('SET default_transaction_read_only = on')

ranked = YAML.load_file(File.expand_path('../config/venue_areas.yml', root)).values.flatten.compact.map(&:downcase).to_set
counted = ->(p) { %w[conference-paper article].include?(p['paper_type']) && ranked.include?(p['venue'].to_s.downcase) }
columns = "p.id, p.openalex_id, p.title, p.year, p.paper_type, p.venue, p.doi, p.citations, left(p.abstract, 300) AS abstract,
           (SELECT string_agg(a.professor_id::text, ';') FROM authorships a WHERE a.paper_id = p.id) AS profs"
prepare = ->(r) { r.merge('profs' => r['profs'].to_s.split(';')) }

rows = db.exec(<<~SQL).map { |r| prepare.call(r) }
  WITH k AS MATERIALIZED (SELECT id, regexp_replace(lower(title), '[^a-z0-9]', '', 'g') AS k FROM papers),
       d AS MATERIALIZED (SELECT k FROM k WHERE length(k) >= 20 GROUP BY k HAVING count(*) > 1)
  SELECT #{columns} FROM d JOIN k USING (k) JOIN papers p ON p.id = k.id ORDER BY p.id
SQL
merges = []
rows.group_by { |r| NicheRank::PaperMergeRules.key(r['title']) }.each_value do |group|
  NicheRank::PaperMergeRules.merges(group, counted: counted).each do |m|
    merges << m.merge('evidence' => "same title, shared professor, #{m['reason'].tr('_', ' ')}")
  end
end

# Machine-translated records.
nict = db.exec("SELECT #{columns} FROM papers p WHERE p.title LIKE '%Powered by NICT%' ORDER BY p.id").map { |r| prepare.call(r) }
cache = File.join(root, 'tmp/dedup/nict_openalex')
if ARGV.include?('--fetch')
  key = settings['OPENALEX_API_KEY'] or abort('Missing OPENALEX_API_KEY')
  Dir.mkdir(cache) unless Dir.exist?(cache)
  http = Net::HTTP.start('api.openalex.org', 443, use_ssl: true)
  nict.each do |r|
    path = File.join(cache, "#{r['openalex_id']}.json")
    next if File.exist?(path)
    location = "/works/#{r['openalex_id']}"
    3.times do
      request = Net::HTTP::Get.new("#{location}?api_key=#{key}&select=id,title,doi,type,publication_year,authorships")
      request['User-Agent'] = 'NicheRank-course-data/0.1'
      response = http.request(request)
      if response.is_a?(Net::HTTPRedirection)
        location = URI(response['location']).path
        next
      end
      abort("OpenAlex #{response.code} for #{r['openalex_id']}") unless response.code == '200'
      File.write(path, response.body)
      break
    end
    sleep 0.12
  end
end
targets = nict.to_h do |r|
  path = File.join(cache, "#{r['openalex_id']}.json")
  abort("No cached OpenAlex record for #{r['openalex_id']}; run with --fetch") unless File.exist?(path)
  work = JSON.parse(File.read(path))
  [r['openalex_id'], work['id'].to_s.split('/').last]
end
redirected = targets.reject { |from, to| from == to }
originals = redirected.empty? ? {} : db.exec_params("SELECT #{columns} FROM papers p WHERE p.openalex_id = ANY($1::text[])",
                                                    [PG::TextEncoder::Array.new.encode(redirected.values.uniq)]).to_h { |r| [r['openalex_id'], prepare.call(r)] }
nict.each do |r|
  original = originals[redirected[r['openalex_id']]] or next
  merges << { 'discarded' => r, 'retained' => original, 'reason' => 'machine_translated_copy',
              'evidence' => "OpenAlex redirects #{r['openalex_id']} to #{original['openalex_id']}" }
end
db.close

# One row per discarded paper. A translated copy whose original is itself a discarded copy
# goes to the paper that original is merged into.
discarded_ids = merges.map { |m| m['discarded']['openalex_id'] }
abort('A paper is discarded twice') unless discarded_ids.uniq.size == discarded_ids.size
final = merges.to_h { |m| [m['discarded']['openalex_id'], m['retained']] }
merges.each do |m|
  next unless m['reason'] == 'machine_translated_copy' && final.key?(m['retained']['openalex_id'])
  m['evidence'] += ", itself a copy of #{final[m['retained']['openalex_id']]['openalex_id']}"
  m['retained'] = final[m['retained']['openalex_id']]
end
abort('A retained paper is also discarded') if merges.any? { |m| final.key?(m['retained']['openalex_id']) }

header = %w[discarded_openalex_id retained_openalex_id reason discarded_year retained_year discarded_venue retained_venue
            discarded_doi retained_doi discarded_title retained_title evidence]
path = File.join(root, 'db/data/manual/paper_merges.csv')
CSV.open(path, 'w') do |csv|
  csv << header
  merges.sort_by { |m| [m['reason'], m['retained']['openalex_id'], m['discarded']['openalex_id']] }.each do |m|
    d, k = m['discarded'], m['retained']
    csv << [d['openalex_id'], k['openalex_id'], m['reason'], d['year'], k['year'], d['venue'], k['venue'],
            NicheRank.doi(d['doi']), NicheRank.doi(k['doi']), d['title'], k['title'], m['evidence']]
  end
end
summary = merges.group_by { |m| m['reason'] }.transform_values(&:size)
ranking = merges.count { |m| counted.call(m['discarded']) && counted.call(m['retained']) }
puts JSON.generate('rows' => merges.size, 'by_reason' => summary, 'ranking_double_counts_removed' => ranking,
                   'nict_records' => nict.size, 'nict_redirected' => redirected.size, 'nict_original_in_db' => merges.count { |m| m['reason'] == 'machine_translated_copy' })
