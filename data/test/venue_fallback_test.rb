# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../script/data/lib/nicherank'

class VenueFallbackTest < Minitest::Test
  F = NicheRank::VenueFallback

  def test_cleans_names
    assert_equal 'Journal of Graph Algorithms and Applications', F.name('Journal of Graph Algorithms and Applications, Vol 19, Iss 1 (2015)', 'article')
    assert_equal 'Molecular Autism', F.name('Molecular Autism, 8(1)', 'article')
    assert_equal 'ACM Summit, 2015', F.name('ACM Summit, 2015', 'article')
    assert_equal 'Systems & Control', F.name("<i>Systems &amp; Control</i>\n", 'article')
    assert_equal 'BMJ', F.name('BMJ', 'article')
  end

  def test_rejects_values_that_are_not_venues
    ['https://example.org/x', 'paper.pdf', '0-6838', 'Tutorials', 'Computer Science Department',
     'Volume 1B, Symposia: Fluid Measurement', 'in R Nishat (ed.), Conference',
     "Hjorth, A & Wilensky, U 2019, 'Studying Change', Constructivist Foundations",
     'A new species, pp. 87-105 in Zootaxa', 'Day 2 Wed, August 10, 2022',
     'Proceedings of the Sixth Workshop on'].each { |v| assert_nil F.name(v, 'article'), v }
  end

  def test_repository_name_only_for_preprints
    work = { 'type' => 'article', 'locations' => [{ 'source' => { 'display_name' => 'Zenodo', 'type' => 'repository' } }] }
    assert_nil F.pick(work)
    assert_equal ['Zenodo', 'repository of a preprint'], F.pick(work.merge('type' => 'preprint'))
  end

  def test_repository_departments_are_not_a_primary_source
    at = ->(name, type) { { 'primary_location' => { 'source' => { 'display_name' => name, 'type' => type } } } }
    assert_nil F.primary_source(at.('Robotics Institute', 'repository'), 'article')
    assert_equal 'CEUR Workshop Proceedings', F.primary_source(at.('CEUR Workshop Proceedings', 'repository'), 'article')
    assert_equal 'Journal Y', F.primary_source(at.('Journal Y', 'journal'), 'article')
    assert_equal 'TechRxiv', F.primary_source(at.('TechRxiv', 'repository'), 'preprint')
  end

  def test_publisher_name_comes_first
    work = { 'type' => 'conference-paper', 'primary_location' => { 'raw_source_name' => 'Proceedings of X' },
             'locations' => [{ 'source' => { 'display_name' => 'Journal Y', 'type' => 'journal' } }] }
    assert_equal 'Proceedings of X', F.pick(work).first
  end

  def test_exporter_fills_venue_without_giving_a_tier
    exporter = NicheRank::Exporter.new(universities: [], professors: [], aliases: [], works: [],
      tiers: [{ 'venue' => 'Proceedings of X', 'venue_tier' => 'A*', 'source' => 's', 'kind' => 'conference' }])
    row = exporter.paper_row('id' => 'https://openalex.org/W1', 'type' => 'conference-paper', 'title' => 't',
                             'primary_location' => { 'raw_source_name' => 'Proceedings of X' })
    assert_equal 'Proceedings of X', row['venue']
    assert_nil row['venue_tier']
  end
end
