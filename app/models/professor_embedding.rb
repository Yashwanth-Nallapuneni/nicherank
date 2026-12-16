# The mean of a professor's paper embeddings: where their research sits in meaning space (db/semantic_search.sql).
# Rebuilt by `rake embeddings:professors`, which also runs at the end of every backfill.
class ProfessorEmbedding < ApplicationRecord
  self.primary_key = "professor_id"
  belongs_to :professor
  attribute :embedding, :string # pgvector text form; Rails has no native vector type

  PAGE_SIZE = 20

  # Recomputes every row from paper_embeddings in one statement. Returns the number of professors.
  def self.rebuild
    transaction do
      connection.execute("DELETE FROM professor_embeddings")
      connection.exec_update(<<~SQL)
        INSERT INTO professor_embeddings (professor_id, embedding, papers)
        SELECT a.professor_id, avg(e.embedding), count(*)
        FROM authorships a JOIN paper_embeddings e ON e.paper_id = a.paper_id
        GROUP BY a.professor_id
      SQL
    end
  end

  # Professors whose research is closest to this one's, nearest first.
  # Empty when the professor has no embedding (no embedded papers).
  def self.similar_to(professor, limit: 8, excluding: [], university_id: nil)
    scope = Professor.joins("JOIN professor_embeddings pe ON pe.professor_id = professors.id")
                     .joins(sanitize_sql_array(["JOIN professor_embeddings target ON target.professor_id = ?", professor.id]))
                     .where.not(id: [professor.id, *excluding])
    scope = scope.where(university_id:) if university_id
    scope.order(Arel.sql("pe.embedding <=> target.embedding, professors.id")).limit(limit).includes(:university)
  end

  MAX_SAVED_PAPERS = 100 # a saved list longer than this is cut, to keep the request small

  # Professors whose research is closest to a set of papers someone saved, nearest first: where that
  # person sits among the faculty. Compares professor profiles with the mean of the papers' stored
  # embeddings, so it makes no Voyage call. Empty when none of the papers is embedded.
  def self.closest_to_papers(paper_ids, limit: 10)
    ids = Array(paper_ids).first(MAX_SAVED_PAPERS)
    return Professor.none if ids.empty?

    centre = PaperEmbedding.where(paper_id: ids).select("avg(paper_embeddings.embedding) AS embedding")
    Professor.joins("JOIN professor_embeddings pe ON pe.professor_id = professors.id")
             .joins("CROSS JOIN (#{centre.to_sql}) AS centre")
             .where("pe.papers > 0 AND centre.embedding IS NOT NULL")
             .order(Arel.sql("pe.embedding <=> centre.embedding, professors.id"))
             .limit(limit).includes(:university)
  end

  def self.with_profiles(institution = nil)
    scope = joins(professor: :university).where("professor_embeddings.papers > 0")
    institution.present? ? scope.where(universities: { openalex_id: institution }) : scope
  end

  def self.nearest(query)
    distance = sanitize_sql_array(["professor_embeddings.embedding <=> ?::vector", Paper.query_vector(query)])
    # The small profile table uses exact distances; ties stay stable across pages.
    # Use vectors for ordering in Postgres without transferring them into each result card.
    select(:professor_id, :papers).order(Arel.sql("#{distance}, professors.name, professors.id"))
      .includes(professor: :university)
  end
end
