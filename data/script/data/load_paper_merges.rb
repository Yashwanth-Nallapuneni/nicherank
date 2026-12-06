#!/usr/bin/env ruby
# frozen_string_literal: true

# Applies db/data/manual/paper_merges.csv to the database, in one transaction:
#   - the kept paper gets the professor links only the removed copy had, the higher citation
#     count, and the abstract and PDF link when its own are empty;
#   - earlier paper_duplicates rows that pointed at a removed copy now point at the kept paper;
#   - each removed copy is recorded in paper_duplicates, then its authorships, embedding and
#     papers row are deleted.
# Before deleting, the removed rows are saved under tmp/dedup/removed/ so they can be restored.
# Re-running is safe: rows whose copy is already gone are skipped.
# DRY RUN by default (rolled back). Usage: ruby script/data/load_paper_merges.rb [--apply] PRIVATE_ENV
require 'pg'
require 'json'
require 'time'
require_relative 'lib/nicherank'

module NicheRank
  class PaperMergeLoader
    class DryRun < StandardError; end

    def initialize(db, csv, save_dir: nil)
      @db, @csv, @save_dir = db, csv, save_dir
    end

    def count(conn, sql) = conn.exec(sql).first['n'].to_i

    def run(apply: false)
      rows = NicheRank.read_csv(@csv)
      raise 'paper_merges.csv is empty' if rows.empty?
      discarded = rows.map { |r| r['discarded_openalex_id'] }
      raise 'a paper is removed twice in the CSV' unless discarded.uniq.size == discarded.size
      raise 'a kept paper is also removed in the CSV' if rows.any? { |r| discarded.include?(r['retained_openalex_id']) }
      report = nil
      @db.transaction do |conn|
        before = %w[papers authorships paper_embeddings paper_duplicates].to_h { |t| [t, count(conn, "SELECT count(*) AS n FROM #{t}")] }
        conn.exec(<<~SQL)
          CREATE TEMP TABLE merge_stage (discarded text PRIMARY KEY, retained text NOT NULL, reason text NOT NULL) ON COMMIT DROP
        SQL
        conn.copy_data('COPY merge_stage FROM STDIN WITH (FORMAT csv)') do
          rows.each { |r| conn.put_copy_data(CSV.generate_line(r.values_at('discarded_openalex_id', 'retained_openalex_id', 'reason'))) }
        end
        conn.exec(<<~SQL)
          CREATE TEMP TABLE merge_ids ON COMMIT DROP AS
          SELECT s.reason, d.id AS discarded_id, k.id AS retained_id, s.discarded
          FROM merge_stage s JOIN papers d ON d.openalex_id = s.discarded JOIN papers k ON k.openalex_id = s.retained
        SQL
        pending = count(conn, 'SELECT count(*) AS n FROM merge_ids')
        missing_kept = count(conn, 'SELECT count(*) AS n FROM merge_stage s WHERE NOT EXISTS (SELECT 1 FROM papers k WHERE k.openalex_id = s.retained)')
        raise "#{missing_kept} kept papers are not in the database" if missing_kept.positive?

        save(conn) if @save_dir && pending.positive?

        moved = conn.exec(<<~SQL).cmd_tuples
          INSERT INTO authorships (professor_id, paper_id, position, is_corresponding, created_at, updated_at)
          SELECT DISTINCT ON (a.professor_id, m.retained_id) a.professor_id, m.retained_id, a.position, a.is_corresponding, now(), now()
          FROM merge_ids m JOIN authorships a ON a.paper_id = m.discarded_id
          WHERE NOT EXISTS (SELECT 1 FROM authorships x WHERE x.paper_id = m.retained_id AND x.professor_id = a.professor_id)
          ORDER BY a.professor_id, m.retained_id, a.paper_id
        SQL
        citations = conn.exec(<<~SQL).cmd_tuples
          UPDATE papers k SET citations = c.best, updated_at = now()
          FROM (SELECT m.retained_id, max(d.citations) AS best FROM merge_ids m JOIN papers d ON d.id = m.discarded_id GROUP BY 1) c
          WHERE k.id = c.retained_id AND c.best > coalesce(k.citations, 0)
        SQL
        abstracts = conn.exec(<<~SQL).cmd_tuples
          UPDATE papers k SET abstract = c.abstract, updated_at = now()
          FROM (SELECT DISTINCT ON (m.retained_id) m.retained_id, d.abstract FROM merge_ids m JOIN papers d ON d.id = m.discarded_id
                WHERE btrim(coalesce(d.abstract, '')) <> '' ORDER BY m.retained_id, length(d.abstract) DESC, d.id) c
          WHERE k.id = c.retained_id AND btrim(coalesce(k.abstract, '')) = ''
        SQL
        links = conn.exec(<<~SQL).cmd_tuples
          UPDATE papers k SET oa_url = c.oa_url, updated_at = now()
          FROM (SELECT DISTINCT ON (m.retained_id) m.retained_id, d.oa_url FROM merge_ids m JOIN papers d ON d.id = m.discarded_id
                WHERE btrim(coalesce(d.oa_url, '')) <> '' ORDER BY m.retained_id, d.id) c
          WHERE k.id = c.retained_id AND btrim(coalesce(k.oa_url, '')) = ''
        SQL
        repointed = conn.exec(<<~SQL).cmd_tuples
          UPDATE paper_duplicates p SET retained_paper_id = m.retained_id FROM merge_ids m WHERE p.retained_paper_id = m.discarded_id
        SQL
        recorded = conn.exec(<<~SQL).cmd_tuples
          INSERT INTO paper_duplicates (discarded_openalex_id, retained_paper_id, reason)
          SELECT discarded, retained_id, reason FROM merge_ids ON CONFLICT (discarded_openalex_id) DO NOTHING
        SQL
        conn.exec('DELETE FROM authorships a USING merge_ids m WHERE a.paper_id = m.discarded_id')
        conn.exec('DELETE FROM paper_embeddings e USING merge_ids m WHERE e.paper_id = m.discarded_id')
        removed = conn.exec('DELETE FROM papers p USING merge_ids m WHERE p.id = m.discarded_id').cmd_tuples

        after = before.keys.to_h { |t| [t, count(conn, "SELECT count(*) AS n FROM #{t}")] }
        raise "removed #{removed} but #{pending} were pending" unless removed == pending
        raise 'papers count is off' unless before['papers'] - after['papers'] == removed
        raise 'paper_duplicates count is off' unless after['paper_duplicates'] - before['paper_duplicates'] == recorded
        orphans = count(conn, 'SELECT count(*) AS n FROM paper_duplicates p WHERE NOT EXISTS (SELECT 1 FROM papers k WHERE k.id = p.retained_paper_id)')
        raise "#{orphans} paper_duplicates rows point at no paper" if orphans.positive?
        report = { 'csv_rows' => rows.size, 'removed' => removed, 'already_gone' => rows.size - pending,
                   'professor_links_moved' => moved, 'citations_raised' => citations, 'abstracts_filled' => abstracts,
                   'pdf_links_filled' => links, 'earlier_duplicates_repointed' => repointed, 'before' => before, 'after' => after }
        raise DryRun unless apply
      end
    rescue DryRun
      report.merge('applied' => false)
    else
      report.merge('applied' => true)
    end

    # Saves the rows about to change (removed papers, their links and embeddings, kept papers as
    # they were, and earlier paper_duplicates rows) as JSON lines.
    def save(conn)
      stamp = Time.now.strftime('%Y%m%d_%H%M%S')
      dir = File.join(@save_dir, stamp)
      FileUtils.mkdir_p(dir)
      {
        'papers_removed' => 'SELECT p.* FROM papers p JOIN merge_ids m ON p.id = m.discarded_id',
        'papers_kept_before' => 'SELECT DISTINCT p.* FROM papers p JOIN merge_ids m ON p.id = m.retained_id',
        'authorships_removed' => 'SELECT a.* FROM authorships a JOIN merge_ids m ON a.paper_id = m.discarded_id',
        'paper_embeddings_removed' => 'SELECT e.* FROM paper_embeddings e JOIN merge_ids m ON e.paper_id = m.discarded_id',
        'paper_duplicates_repointed' => 'SELECT p.* FROM paper_duplicates p JOIN merge_ids m ON p.retained_paper_id = m.discarded_id'
      }.each do |name, sql|
        File.open(File.join(dir, "#{name}.jsonl"), 'w') { |f| conn.exec(sql).each { |r| f.puts(JSON.generate(r)) } }
      end
      @saved = dir
    end

    attr_reader :saved
  end
end

if $PROGRAM_NAME == __FILE__
  require 'fileutils'
  apply = ARGV.delete('--apply')
  file = ARGV.first
  url = file ? File.readlines(file, chomp: true).find { |l| l.start_with?('DATABASE_URL=') }&.split('=', 2)&.last : ENV['DATABASE_URL']
  abort('Missing DATABASE_URL') if url.to_s.empty?
  root = File.expand_path('../..', __dir__)
  loader = NicheRank::PaperMergeLoader.new(PG.connect(url), File.join(root, 'db/data/manual/paper_merges.csv'),
                                           save_dir: apply ? File.join(root, 'tmp/dedup/removed') : nil)
  result = loader.run(apply: !apply.nil?)
  result['saved_to'] = loader.saved if loader.saved
  puts JSON.generate(result)
end
