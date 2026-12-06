# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../script/data/lib/paper_merge_rules'

class PaperMergeRulesTest < Minitest::Test
  R = NicheRank::PaperMergeRules

  def paper(id, venue, doi, year: 2016, type: 'conference-paper', profs: %w[1], abstract: 'We study a problem and show a new result about it in detail here.', citations: 0, title: 'A Long Enough Title About Systems Research')
    { 'id' => id.to_s, 'openalex_id' => "W#{id}", 'title' => title, 'year' => year.to_s, 'paper_type' => type,
      'venue' => venue, 'doi' => doi, 'citations' => citations.to_s, 'abstract' => abstract, 'profs' => profs }
  end

  def pairs(group, counted: ->(_) { false })
    R.merges(group, counted: counted).map { |m| [m['discarded']['id'], m['retained']['id'], m['reason']] }.sort
  end

  def test_acm_newsletter_reprints_go_to_the_conference_paper
    conf = paper(1, 'International Conference on Architectural Support for Programming Languages and Operating Systems (ASPLOS)', '10.1145/2872362.2872411')
    notices = paper(2, 'ACM SIGPLAN Notices', '10.1145/2954679.2872411', type: 'article', citations: 50)
    sigarch = paper(3, 'ACM SIGARCH Computer Architecture News', '10.1145/2980024.2872411', type: 'article')
    assert_equal [%w[2 1 acm_sig_reprint], %w[3 1 acm_sig_reprint]], pairs([conf, notices, sigarch])
  end

  def test_sigmetrics_keeps_the_pomacs_paper
    pomacs = paper(1, 'Proceedings of the ACM on Measurement and Analysis of Computing Systems', '10.1145/3460088', type: 'article', year: 2021)
    conf = paper(2, 'ACM SIGMETRICS International Conference on Measurement and Modeling of Computer Systems (SIGMETRICS)', '10.1145/3410220.3460102', year: 2021, citations: 99)
    per = paper(3, 'ACM SIGMETRICS Performance Evaluation Review', '10.1145/3543516.3460102', type: 'article', year: 2021)
    result = pairs([pomacs, conf, per])
    assert_equal %w[2 3], result.map(&:first)
    assert(result.all? { |_, kept, _| kept == '1' })
  end

  def test_conference_and_journal_versions_stay_separate
    conf = paper(1, 'Annual Symposium on Foundations of Computer Science (FOCS)', '10.1109/focs.2020.00013', year: 2020)
    journal = paper(2, 'Computational Complexity', '10.1007/s00037-021-00250-7', type: 'article', year: 2021)
    assert_empty pairs([conf, journal])
  end

  def test_preprint_goes_to_its_only_published_version
    pre = paper(1, 'arXiv (Cornell University)', '10.48550/arxiv.2406.05191', type: 'preprint', year: 2024, citations: 3)
    pub = paper(2, 'Neural Information Processing Systems', '10.52202/079017-0066', year: 2024)
    assert_equal [%w[1 2 preprint_of_published]], pairs([pre, pub])
  end

  def test_preprint_with_conference_and_journal_versions_is_left_alone
    pre = paper(1, 'arXiv (Cornell University)', '10.48550/arxiv.1', type: 'preprint', year: 2019)
    conf = paper(2, 'Annual Symposium on Foundations of Computer Science (FOCS)', '10.1109/focs.1', year: 2019)
    journal = paper(3, 'SIAM Journal on Computing', '10.1137/1', type: 'article', year: 2021)
    assert_empty pairs([pre, conf, journal])
  end

  def test_preprint_is_not_merged_into_a_repository_copy
    pre = paper(1, 'arXiv (Cornell University)', '10.48550/arxiv.1', type: 'preprint')
    repo = paper(2, 'Repository for Publications and Research Data (ETH Zurich)', '10.3929/ethz-1', type: 'article')
    assert_empty pairs([pre, repo])
  end

  def test_records_typed_preprint_with_a_formal_doi_are_not_preprints
    refute R.preprint?(paper(1, 'arXiv (Cornell University)', '10.4230/lipics.socg.2019.61', type: 'preprint'))
    refute R.preprint?(paper(1, 'Genome Research', '10.1101/gr.279207.124', type: 'preprint'))
    assert R.preprint?(paper(1, 'bioRxiv (Cold Spring Harbor Laboratory)', '10.1101/2021.09.10.459858', type: 'preprint'))
  end

  def test_needs_a_shared_professor
    a = paper(1, 'ACM SIGPLAN Notices', '10.1145/1.5', type: 'article')
    b = paper(2, 'ACM SIGPLAN Conference on Programming Language Design and Implementation (PLDI)', '10.1145/2.5', profs: %w[9])
    assert_empty pairs([a, b])
  end

  def test_same_venue_twice_needs_same_year_abstract_and_different_containers
    dac_acm = paper(1, 'ACM/IEEE Design Automation Conference (DAC)', '10.1145/3195970.3196101', year: 2018)
    dac_ieee = paper(2, 'ACM/IEEE Design Automation Conference (DAC)', '10.1109/dac.2018.8465892', year: 2018)
    assert_equal [%w[2 1 same_venue_registered_twice]], pairs([dac_acm, dac_ieee], counted: ->(p) { p['doi'].start_with?('10.1145') })
    one = paper(1, 'IEEE/CVF Conference on Computer Vision and Pattern Recognition Workshops', '10.1109/cvprw63382.2024.00371', year: 2024)
    two = paper(2, 'IEEE/CVF Conference on Computer Vision and Pattern Recognition Workshops', '10.1109/cvprw63382.2024.00783', year: 2024)
    assert_empty pairs([one, two]), 'two numbers in one proceedings may be a paper and its demo'
    later = paper(3, 'ACM/IEEE Design Automation Conference (DAC)', '10.1109/dac.2019.1', year: 2019)
    assert_empty pairs([dac_acm, later])
  end

  def test_generic_titles_and_columns_are_never_merged
    t = 'Conclusion and Future Directions of This Long Book'
    a = paper(1, 'ACM SIGPLAN Notices', '10.1145/1.5', type: 'article', title: t)
    b = paper(2, 'ACM SIGPLAN Conference on Programming Language Design and Implementation (PLDI)', '10.1145/2.5', title: t)
    assert_empty pairs([a, b])
    t = 'CIS Publication Spotlight [Publication Spotlight]'
    assert_empty pairs([a.merge('title' => t), b.merge('title' => t)])
  end

  def test_acm_mirror_doi_is_dropped
    mirror = paper(1, 'Design, Automation, and Test in Europe', '10.5555/2755753.2755947', type: 'article', citations: 40)
    date = paper(2, 'Design, Automation, and Test in Europe', '10.7873/date.2015.0620')
    assert_equal [%w[1 2 acm_mirror_doi]], pairs([mirror, date])
  end

  def test_two_preprints_keep_the_arxiv_copy
    arxiv = paper(1, 'arXiv (Cornell University)', '10.48550/arxiv.2112.05309', type: 'preprint', citations: 2)
    ssrn = paper(2, 'SSRN Electronic Journal', '10.2139/ssrn.4030476', type: 'preprint', citations: 4)
    assert_equal [%w[2 1 preprint_copy]], pairs([arxiv, ssrn])
  end
end

require 'tmpdir'

class PaperMergeExportTest < Minitest::Test
  def work(id, title:, type: 'article', doi: nil, citations: 1, abstract: nil, oa: nil, author: 'A1')
    { 'id' => "https://openalex.org/#{id}", 'title' => title, 'publication_year' => 2024, 'type' => type, 'doi' => doi,
      'cited_by_count' => citations, 'abstract_inverted_index' => abstract && abstract.split.each_with_index.to_h { |w, i| [w, [i]] },
      'open_access' => { 'oa_url' => oa },
      'authorships' => [{ 'author' => { 'id' => "https://openalex.org/#{author}" }, 'author_position' => 'first', 'is_corresponding' => false }] }
  end

  def test_reviewed_merge_keeps_the_listed_paper_and_fills_its_blanks
    professors = %w[A1 A2].map { |id| { 'openalex_id' => id, 'name' => id, 'university_openalex_id' => 'I1', 'title' => 'Professor', 'match_confidence' => 'manual' } }
    works = [work('W1', title: 'DiffusionPID: Interpreting Diffusion', type: 'preprint', doi: 'https://doi.org/10.48550/arxiv.1', citations: 3,
                  abstract: 'text to image models', oa: 'https://arxiv.org/pdf/1', author: 'A2'),
             work('W2', title: 'Diffusion PID: Interpreting Diffusion', doi: 'https://doi.org/10.52202/1', citations: 0)]
    merges = [{ 'discarded_openalex_id' => 'W1', 'retained_openalex_id' => 'W2', 'reason' => 'preprint_of_published' }]
    Dir.mktmpdir do |dir|
      ex = NicheRank::Exporter.new(universities: [{ 'openalex_id' => 'I1', 'name' => 'U' }], professors: professors, aliases: [], works: works,
                                   cutoff: '2026-11-04', paper_merges: merges)
      manifest = ex.export(dir, scope: 'synthetic_test_only')
      assert_equal 1, manifest.dig('counts', 'papers')
      paper = NicheRank.read_csv(File.join(dir, 'papers.csv')).first
      assert_equal 'W2', paper['openalex_id']
      assert_equal 'text to image models', paper['abstract']
      assert_equal 'https://arxiv.org/pdf/1', paper['oa_url']
      assert_equal '3', paper['citations']
      assert_equal [%w[W1 W2 preprint_of_published]], ex.duplicates.map { |d| d.values_at('discarded_openalex_id', 'retained_openalex_id', 'reason') }
      assert_equal %w[A1 A2], NicheRank.read_csv(File.join(dir, 'authorships.csv')).map { |a| a['professor_openalex_id'] }.sort
    end
  end

  def test_without_the_list_the_two_records_stay_separate
    works = [work('W1', title: 'DiffusionPID: Interpreting Diffusion', type: 'preprint', doi: 'https://doi.org/10.48550/arxiv.1'),
             work('W2', title: 'Diffusion PID: Interpreting Diffusion', doi: 'https://doi.org/10.52202/1')]
    Dir.mktmpdir do |dir|
      ex = NicheRank::Exporter.new(universities: [{ 'openalex_id' => 'I1', 'name' => 'U' }], professors: [{ 'openalex_id' => 'A1', 'name' => 'A1', 'university_openalex_id' => 'I1', 'title' => 'Professor', 'match_confidence' => 'manual' }],
                                   aliases: [], works: works, cutoff: '2026-11-04')
      assert_equal 2, ex.export(dir, scope: 'synthetic_test_only').dig('counts', 'papers')
    end
  end
end
