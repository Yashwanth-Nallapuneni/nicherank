#!/usr/bin/env ruby
# frozen_string_literal: true

# Looks up the papers in db/data/manual/venue_manual.csv through OpenReview's API, signed in with
# the account in PRIVATE_ENV (OPENREVIEW_TOKEN, or OPENREVIEW_USERNAME and OPENREVIEW_PASSWORD).
# Writes the venue of clearly accepted papers and what OpenReview said (status column). Venues
# already typed are kept. It stops if OpenReview refuses or asks for verification.
# Usage: ruby script/data/check_openreview.rb PRIVATE_ENV [--limit N]
require 'net/http'
require_relative 'lib/nicherank'
require_relative 'lib/openreview_decision'

root = File.expand_path('../..', __dir__)
sheet = File.join(root, 'db/data/manual/venue_manual.csv')
env = ARGV[0] or abort('Usage: check_openreview.rb PRIVATE_ENV [--limit N]')
limit = ARGV.include?('--limit') ? Integer(ARGV[ARGV.index('--limit') + 1]) : nil
settings = File.readlines(env, chomp: true).filter_map { |l| l.split('=', 2) if l.start_with?('OPENREVIEW_') }
                .to_h { |k, v| [k.strip, v.to_s.strip.delete_prefix('"').delete_suffix('"')] }
HOSTS = %w[api2.openreview.net api.openreview.net].freeze

def call(request)
  uri = request.uri
  request['User-Agent'] = 'NicheRank-course-data/0.1'
  Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 40) { |h| h.request(request) }
end

token = settings['OPENREVIEW_TOKEN']
if token.to_s.empty?
  user, password = settings.values_at('OPENREVIEW_USERNAME', 'OPENREVIEW_PASSWORD')
  abort("Add OPENREVIEW_USERNAME and OPENREVIEW_PASSWORD (or OPENREVIEW_TOKEN) to #{env} and save it") if user.to_s.empty? || password.to_s.empty?
  login = Net::HTTP::Post.new(URI('https://api2.openreview.net/login'), 'Content-Type' => 'application/json')
  login.body = JSON.generate(id: user, password: password)
  res = call(login)
  body = JSON.parse(res.body) rescue {}
  token = body['token']
  abort("Sign-in did not return a token (HTTP #{res.code} #{body['name']}#{body['mfaPending'] ? ', two-factor code required' : ''})") unless token
  puts 'signed in'
end

cache = File.join(root, 'tmp/openreview')
FileUtils.mkdir_p(cache)
# Returns the notes of a forum, trying the current API first and then the older one.
forum = lambda do |id|
  file = File.join(cache, "#{id.gsub(/[^\w-]/, '_')}.json")
  return JSON.parse(File.read(file)) if File.exist?(file)
  notes = []
  HOSTS.each do |host|
    request = Net::HTTP::Get.new(URI("https://#{host}/notes?forum=#{URI.encode_www_form_component(id)}&limit=200"))
    request['Authorization'] = "Bearer #{token}"
    res = call(request)
    if res.code == '429'
      sleep Integer(res['retry-after'] || 60)
      res = call(request)
    end
    abort("Stopped: #{host} answered #{res.code} #{(JSON.parse(res.body)['name'] rescue nil)}. Rerun later to resume.") unless %w[200 404].include?(res.code)
    notes = res.code == '200' ? JSON.parse(res.body).fetch('notes', []) : []
    break unless notes.empty?
    sleep 0.5
  end
  NicheRank.atomic_json(file, notes)
  sleep 0.7
  notes
end

rows = NicheRank.read_csv(sheet).map(&:to_h)
headers = %w[openalex_id venue title year citations status url]
checked = accepted = 0
begin
  rows.each do |row|
    break if limit && checked >= limit
    next unless row['status'].to_s.empty? && row['venue'].to_s.empty?
    id = row['url'][/[?&]id=([^&#]+)/, 1] or next
    notes = forum.(id)
    note = notes.find { |n| n['id'] == id }
    venue, seen = note ? NicheRank::OpenReviewDecision.read(note, notes) : [nil, 'not found']
    row['venue'] = venue
    row['status'] = seen.to_s.empty? ? 'no decision shown' : seen[0, 200]
    checked += 1
    accepted += 1 if venue
    puts "#{venue ? 'accepted' : 'left empty'}: #{row['title'][0, 60]} [#{row['status'][0, 60]}]" if limit
  end
ensure
  NicheRank.write_csv(sheet, headers, rows)
  puts "checked #{checked}, accepted #{accepted}"
end
