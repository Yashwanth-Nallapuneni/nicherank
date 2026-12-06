# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../script/data/lib/openreview_decision'

class OpenReviewDecisionTest < Minitest::Test
  D = NicheRank::OpenReviewDecision

  def note(venue, venueid = '') = { 'content' => { 'venue' => { 'value' => venue }, 'venueid' => { 'value' => venueid } } }
  def decision(text, year = 2018) = { 'invitation' => "ICLR.cc/#{year}/Conference/-/Acceptance_Decision", 'content' => { 'decision' => text } }

  def test_accepted
    assert_equal 'International Conference on Learning Representations', D.read(note('ICLR 2024 poster')).first
    assert_equal 'International Conference on Learning Representations', D.read({ 'content' => {} }, [decision('Accept (Poster)')]).first
    assert_equal 'ICLR 2018 Workshop', D.read({ 'content' => {} }, [decision('Invite to Workshop Track')]).first
    assert_equal 'CoRL 2021', D.read(note('CoRL 2021 Oral')).first
  end

  def test_iclr_2019_meta_review_is_the_decision
    meta = ->(text, year) { { 'invitation' => "ICLR.cc/#{year}/Conference/-/Paper1/Meta_Review", 'content' => { 'recommendation' => text } } }
    assert_equal 'International Conference on Learning Representations', D.read({ 'content' => {} }, [meta.('Accept (Oral)', 2019)]).first
    assert_nil D.read({ 'content' => {} }, [meta.('Reject', 2019)]).first
    assert_nil D.read({ 'content' => {} }, [meta.('Accept (Poster)', 2021)]).first
  end

  def test_not_accepted_or_unclear
    ['Submitted to ICLR 2024', 'ICLR 2023 Conference Withdrawn Submission', 'ICLR 2018 Conference Blind Submission', 'ICLR 2024', ''].each do |v|
      assert_nil D.read(note(v)).first, v
    end
    assert_nil D.read({ 'content' => {} }, [decision('Reject')]).first
    assert_nil D.read(note('ICLR 2024 poster', 'ICLR.cc/2024/Conference/Rejected_Submission')).first
  end
end

class OpenReviewWorkshopTest < Minitest::Test
  D = NicheRank::OpenReviewDecision

  def reply(path, text) = { 'invitation' => path, 'content' => { 'decision' => text } }

  def test_workshop_under_a_main_conference_domain_is_not_the_main_conference
    assert_equal 'ICML 2018 Workshop', D.read({ 'content' => {} }, [reply('ICML.cc/2018/RML/-/Paper15/Final_Decision', 'Accept')]).first
    assert_equal 'International Conference on Machine Learning', D.read({ 'content' => {} }, [reply('ICML.cc/2020/Conference/Paper1/-/Decision', 'Accept (Poster)')]).first
  end

  def test_workshop_on_another_domain_keeps_its_own_name
    note = { 'content' => { 'venue' => 'TPM 2021', 'venueid' => 'auai.org/UAI/2021/Workshop/TPM' } }
    assert_equal 'TPM 2021 Workshop', D.read(note, [reply('auai.org/UAI/2021/Workshop/TPM/Paper31/-/Decision', 'Accept')]).first
    oral = { 'content' => { 'venue' => 'VAM-HRI 2021 Oral', 'venueid' => 'x.org/HRI/2021/Workshop/VAM-HRI' } }
    assert_equal 'VAM-HRI 2021 Workshop', D.read(oral).first
  end

  def test_withdrawn_submission
    venue, seen = D.read({ 'invitation' => 'ICLR.cc/2019/Conference/-/Withdrawn_Submission', 'content' => {} })
    assert_nil venue
    assert_match(/Withdrawn/, seen)
  end
end
