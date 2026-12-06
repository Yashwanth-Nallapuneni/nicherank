#!/usr/bin/env ruby
# frozen_string_literal: true

# Fills papers.venue from db/data/manual/venue_backfill.csv, ONLY where the venue is empty.
# No other column and no other table is changed (venue_tier is left as it is).
# DRY RUN by default (rolled back). Usage: ruby script/data/load_venue_backfill.rb [--apply] PRIVATE_ENV
require 'pg'
require_relative 'lib/nicherank'

module NicheRank
  class VenueBackfillLoader
    class DryRun < StandardError; end

    def initialize(db, csv)
      @db, @csv = db, csv
    end

    def run(apply: false)
      rows = NicheRank.read_csv(@csv)
      raise 'venue_backfill.csv is empty' if rows.empty?
      raise 'blank venue in the CSV' if rows.any? { |r| r['venue'].to_s.strip.empty? }
      raise 'duplicate paper in the CSV' unless rows.map { |r| r['openalex_id'] }.uniq.size == rows.size
      report = nil
      @db.transaction do |conn|
        blank = "SELECT count(*) AS n FROM papers WHERE venue IS NULL OR btrim(venue) = ''"
        before = conn.exec(blank).first['n'].to_i
        conn.exec('CREATE TEMP TABLE venue_stage (openalex_id text PRIMARY KEY, venue text NOT NULL) ON COMMIT DROP')
        conn.copy_data('COPY venue_stage FROM STDIN WITH (FORMAT csv)') do
          rows.each { |r| conn.put_copy_data(CSV.generate_line([r['openalex_id'], r['venue']])) }
        end
        filled = conn.exec(<<~SQL).cmd_tuples
          UPDATE papers p SET venue = s.venue, updated_at = now() FROM venue_stage s
          WHERE p.openalex_id = s.openalex_id AND (p.venue IS NULL OR btrim(p.venue) = '')
        SQL
        after = conn.exec(blank).first['n'].to_i
        raise "filled #{filled} but empty venues went #{before} -> #{after}" unless before - after == filled
        report = { 'csv_rows' => rows.size, 'filled' => filled, 'empty_before' => before, 'empty_after' => after }
        raise DryRun unless apply
      end
    rescue DryRun
      report.merge('applied' => false)
    else
      report.merge('applied' => true)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  apply = ARGV.delete('--apply')
  file = ARGV.first
  url = file ? File.readlines(file, chomp: true).find { |l| l.start_with?('DATABASE_URL=') }&.split('=', 2)&.last : ENV['DATABASE_URL']
  abort('Missing DATABASE_URL') if url.to_s.empty?
  csv = File.expand_path('../../db/data/manual/venue_backfill.csv', __dir__)
  puts JSON.generate(NicheRank::VenueBackfillLoader.new(PG.connect(url), csv).run(apply: !apply.nil?))
end
