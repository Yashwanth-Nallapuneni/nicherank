# frozen_string_literal: true

require 'minitest/autorun'
require 'set'
require 'stringio'
require_relative '../script/data/lib/venue_links'

class VenueLinksTest < Minitest::Test
  L = NicheRank::VenueLinks

  def test_usenix_codes
    { 'https://www.usenix.org/system/files/fast21-wei.pdf' => 'fast21',
      'https://www.usenix.org/system/files/hotedge20_paper_fu.pdf' => 'hotedge20',
      'https://www.usenix.org/system/files/sec19fall_jung_prepub.pdf' => 'sec19',
      'https://www.usenix.org/system/files/opml19papers-zhang.pdf' => 'opml19',
      'https://atc.usenix.org/system/files/conference/usenixsecurity15/sec15-paper-huang.pdf' => 'usenixsecurity15',
      'https://www.usenix.org/conference/scainet18/presentation/polakis' => 'scainet18' }.each { |url, code| assert_equal code, L.usenix(url)['code'], url }
  end

  def test_talks_and_programmes_are_skipped
    ['https://www.usenix.org/conference/atc19/presentation/keynote', 'https://www.usenix.org/conference/foci20/workshop-program',
     'https://www.usenix.org/conference/enigma2019/presentation/sturton', 'https://example.org/conference/atc19/x'].each { |u| assert_nil L.usenix(u), u }
  end

  def test_pmlr
    assert_equal 'v80', L.pmlr_volume('http://proceedings.mlr.press/v80/hong18a/hong18a.pdf')
    main = '<title>PMLR | Proceedings of the 35th International Conference on Machine Learning Held in Stockholm on 2018</title>'
    shop = '<title>PMLR | Proceedings of the ICML Workshop on X Held in Y on 2018</title>'
    assert_equal 'International Conference on Machine Learning', L.pmlr_page_name(main)
    assert_equal 'Proceedings of the ICML Workshop on X', L.pmlr_page_name(shop)
  end

  def test_dblp
    assert_equal 'conf/nips/WangJIWKR19', L.dblp_key('https://dblp.uni-trier.de/db/conf/nips/vigil2019.html#WangJIWKR19')
    assert_nil L.dblp_key('http://dblp.uni-trier.de/db/journals/corr/corr1502.html#GaneshBO15')
    xml = StringIO.new(<<~XML)
      <inproceedings mdate="x" key="conf/nips/WangJIWKR19">
      <title>Grounding <i>Things</i>.</title>
      <booktitle>ViGIL@NeurIPS</booktitle>
      </inproceedings><article key="journals/x/Y1">
      <journal>Other</journal>
      </article>
    XML
    assert_equal({ 'title' => 'Grounding Things.', 'venue' => 'ViGIL@NeurIPS' }, L.dblp_records(xml, Set['conf/nips/WangJIWKR19'])['conf/nips/WangJIWKR19'])
    assert_equal 'ViGIL@NeurIPS', L::DBLP_MAIN.fetch('ViGIL@NeurIPS', 'ViGIL@NeurIPS')
    assert_equal 'ISRR', L.dblp_venue('ISRR (2)')
    assert_equal 'SpringSim (TMS)', L.dblp_venue('SpringSim (TMS)')
    pmlr = '<title>PMLR | Proceedings of the Conference on Robot Learning on 30 October to 01 November 2019 Published as Volume 100</title>'
    assert_equal 'Conference on Robot Learning', L.pmlr_page_name(pmlr)
  end

  def test_dblp_title_match
    xml = StringIO.new(<<~XML)
      <inproceedings key="conf/x/A1">
      <author>J&uuml;rgen M&uuml;ller 0001</author>
      <title>Learning to Rank Niche Things.</title>
      <year>2019</year>
      <booktitle>ICML</booktitle>
      </inproceedings><article key="journals/corr/A2">
      <author>J&uuml;rgen M&uuml;ller 0001</author>
      <title>Learning to Rank Niche Things.</title>
      <year>2019</year>
      <journal>CoRR</journal>
      </article>
    XML
    key = L.plain('Learning to rank niche things')
    entries = L.dblp_by_title(xml, Set[key])[key]
    mine = [L.surname('Jürgen Müller')]
    assert_equal ['International Conference on Machine Learning', 'conf/x/A1'], L.dblp_choose(entries, 2019, mine, false)
    assert_equal ['arXiv', 'journals/corr/A2'], L.dblp_choose(entries, 2019, mine, true)
    assert_nil L.dblp_choose(entries, 2019, ['smith'], false)
    assert_nil L.dblp_choose(entries, 2015, mine, false)
    two = entries + [entries.first.merge('venue' => 'AAAI')]
    assert_nil L.dblp_choose(two, 2019, mine, false)
  end

  def test_dblp_record_starting_on_the_closing_line_of_another
    xml = StringIO.new(%(<article key="a/b/1">\n<journal>One</journal>\n</article><article key="a/b/2">\n<journal>Two</journal>\n</article>\n))
    assert_equal 'Two', L.dblp_records(xml, Set['a/b/2'])['a/b/2']['venue']
  end

  def test_acl
    assert_equal 'W17-6005', L.acl_id('https://www.aclweb.org/anthology/W17-6005.pdf')
    assert_equal '2021.bucc-1.9', L.acl_id('https://aclanthology.org/2021.bucc-1.9/')
    bib = "@inproceedings{x,\n    title = \"Learning {T}hings\",\n    booktitle = \"Proceedings of the 9th {SIGHAN} Workshop\",\n}"
    assert_equal ['Proceedings of the 9th SIGHAN Workshop', 'Learning Things'], L.acl_bib(bib)
    refute L.same_title?('Learning Things', 'Another paper')
  end
end
