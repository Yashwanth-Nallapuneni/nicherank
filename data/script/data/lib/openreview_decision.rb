# frozen_string_literal: true

module NicheRank
  # Turns what OpenReview says about a submission into a venue. A venue needs a clear
  # acceptance; rejected, withdrawn, still-submitted and unrecognised records get none.
  module OpenReviewDecision
    NOT_ACCEPTED = /reject|withdr|desk|submitted to|under review|submission\b/i
    MAIN = { 'ICLR' => 'International Conference on Learning Representations', 'ICML' => 'International Conference on Machine Learning',
             'NeurIPS' => 'neural information processing systems' }.freeze
    PRESENTATION = /\s*\b(poster|oral|spotlight(poster)?|talk|accept(ed)?|notable[- ]top[- ]?\d+%?|top[- ]?\d+%)\b.*\z/i

    def self.value(content, key)
      v = (content || {})[key]
      v.is_a?(Hash) ? v['value'] : v
    end

    # The main conference only: a path such as 'ICML.cc/2018/RML' is a workshop.
    MAIN_PATH = %r{\A(?:ICLR|ICML|NeurIPS|NIPS)\.cc/\d{4}/Conference(?:/|\z)}i

    # note: the submission; replies: every note in its forum. Returns [venue or nil, what was seen].
    def self.read(note, replies = [])
      venue = value(note['content'], 'venue').to_s.strip
      venueid = value(note['content'], 'venueid').to_s
      decision = replies.find { |r| verdict_of(r) }
      verdict = decision && verdict_of(decision)
      seen = [venue, verdict].reject { |t| t.to_s.empty? }.join(' | ')
      if "#{invitation(note)} #{venueid}".match?(/withdraw|desk_?reject/i)
        return [nil, ['Withdrawn or desk-rejected submission', seen].reject(&:empty?).join(' | ')]
      end
      return [nil, seen] if "#{venue} #{verdict}".match?(NOT_ACCEPTED) || venueid.match?(/rejected/i)
      return [nil, seen] if verdict && !verdict.match?(/\Aaccept|workshop/i)
      # Without a decision, only a venue that says it was presented (or a workshop listing) counts.
      return [nil, seen] unless verdict || venue.match?(PRESENTATION) || "#{venue} #{venueid}".match?(/workshop/i)

      where = verdict ? invitation(decision) : venueid
      invited = verdict.to_s.match?(/workshop/i)
      series, year = where.match(%r{\A(\w+)(?:\.\w+)*/(\d{4})/}i)&.captures
      name = venue.sub(PRESENTATION, '').strip
      series ||= name[/\A(\w+)\s*\d{4}\z/, 1]
      year ||= name[/\d{4}/]
      main = MAIN.key?(series) && !invited && !"#{venue} #{venueid}".match?(/workshop/i) && (where.empty? || where.match?(MAIN_PATH))
      return [MAIN[series], seen] if main
      name = '' if invited
      name = "#{series} #{year}" if name.empty? && series
      return [nil, seen] if name.empty?
      workshop = invited || "#{venue} #{venueid} #{where}".match?(/workshop/i) || (MAIN.key?(series) && !where.match?(MAIN_PATH))
      [workshop && !name.match?(/workshop/i) ? "#{name} Workshop" : name, seen]
    end

    # The final decision a reply records. ICLR 2019 announced it in the meta review.
    def self.verdict_of(reply)
      where = invitation(reply)
      key = if where.match?(/decision|acceptance/i) then 'decision'
            elsif where.match?(%r{\AICLR\.cc/2019/Conference/.*Meta_Review}) then 'recommendation'
            end
      text = key && value(reply['content'], key).to_s
      text.to_s.empty? ? nil : text
    end

    def self.invitation(note) = Array(note['invitation'] || note['invitations']).join(' ')
  end
end
