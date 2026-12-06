# Measures search quality on the real database (needs DATABASE_URL and VOYAGE_API_KEY):
#   bin/rails semantic:eval                          # default settings
#   MIDDLE=1 HALF_LIFE=10 bin/rails semantic:eval    # override any TopicRanking::Params field
# Professors: tests/eval/topics.yml (topic => known experts). Papers: tests/eval/papers.yml (description => paper).
namespace :semantic do
  desc "Score professor ranking (hit@10, recall@10, MRR) and known-item paper search (hit@5, MRR)"
  task eval: :environment do
    Rails.cache = ActiveSupport::Cache::MemoryStore.new # one Voyage call per query per run
    overrides = TopicRanking::Params.members.filter_map { |m| [m, Float(ENV[m.to_s.upcase])] if ENV[m.to_s.upcase] }.to_h
    params = TopicRanking::Params.default.with(**overrides)
    filters = RankingFilters.new({})
    eval_file = ->(name) { YAML.load_file(Rails.root.join("tests/eval/#{name}.yml")) }
    mean = ->(values) { values.sum.fdiv(values.size) }
    reciprocal = ->(index) { index ? 1.0 / (index + 1) : 0.0 }

    professors = eval_file["topics"].map do |query, expected|
      ranked = TopicRanking.new(TopicSearch.new(query, filters).hits, params:).rows(limit: 50).map { |row| row.professor.id }
      first = ranked.index { |id| expected.include?(id) }
      puts format("%-56s first expert at %s", query, first ? first + 1 : "-")
      [first && first < 10 ? 1 : 0, (ranked.first(10) & expected).size.fdiv([expected.size, 10].min), reciprocal[first]]
    end
    puts format("\nProfessors %s: hit@10 %.3f  recall@10 %.3f  MRR %.3f\n\n", params.to_h, *professors.transpose.map(&mean))

    papers = eval_file["papers"].map do |query, id|
      meaning = TopicSearch.new(query, filters).paper_ids.index(id)
      keyword = Paper.search(query).limit(200).ids.index(id)
      puts format("%-56s meaning %-4s keyword %s", query[0, 56], meaning ? meaning + 1 : "-", keyword ? keyword + 1 : "-")
      [meaning, keyword].flat_map { |index| [index && index < 5 ? 1 : 0, reciprocal[index]] }
    end
    puts format("\nPapers: meaning hit@5 %.3f MRR %.3f | keyword hit@5 %.3f MRR %.3f", *papers.transpose.map(&mean))
  end
end
