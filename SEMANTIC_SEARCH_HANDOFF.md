# Semantic search and topic ranking handoff

What is live on `main` and Heroku (`nicherank-app`, release v21, commit 8a2734a), how it works, how to keep it running, and where to change it.

## What it does

1. **One search box, ranked by meaning and keywords.** Every search merges full-text keyword matches with the papers closest in meaning to the query (Voyage embeddings), so papers that describe a topic in different words still show up. There are no modes any more.
2. **Faculty ranked by topic.** The "Faculty working on this topic" cards above the papers are ordered by how much of each professor's work is about the query, with a per-paper score breakdown. "Universities strongest in this topic" sits under them.
3. **Profiles.** A professor page opened from a search lists their own papers on the topic, with match percentages and a by-year timeline. Every profile lists 8 professors with similar research.
4. **Each work listed once.** A preprint and its published version, or journal and conference records of one paper, show as one result ("Also listed as preprint (2023)").

## How it works

**Offline (once per paper).** Each paper's title and abstract (`PaperEmbedding.text_for`, abstract cut at 6,000 characters) is embedded by Voyage AI (`voyage-4-lite`, 512 dimensions, `input_type: "document"`) and stored in `paper_embeddings`. Each professor's mean paper embedding is stored in `professor_embeddings`.

**Paper results (`RankingsController#hybrid_search`).**
1. The query is cut to 300 characters (`MAX_QUERY`), normalized (`Paper.normalize_query`: NFKC, lowercase, single spaces) and embedded (`Paper.query_embedding`, cached for a week). `Paper.query_vector` rejects a malformed or all-zero vector.
2. `Paper.semantic_ids`: the 200 nearest papers by cosine distance. Without a venue rating filter it walks the HNSW index (`SemanticIndex`). With one, it compares the eligible papers exactly.
3. `Paper.hybrid_ids`: the top 200 keyword matches (`paper_keyword_search`) and the 200 nearest papers merged with Reciprocal Rank Fusion (score = sum of 1 / (60 + rank)). Ranks are used because `ts_rank` and cosine distance are on different scales.
4. `Paper.collapse_versions` keeps one copy per work (see below). `Paper.hybrid_versions` caches the result for 10 minutes. `Paper.ranked_page` loads one page in ranked order or in the chosen sort.

**Topic ranking (`TopicSearch` + `TopicRanking`, used by the faculty cards and profiles).**
1. **On-topic papers.** `SemanticIndex.nearest` returns the 300 nearest papers (`CANDIDATES`) with their distances. Voyage's reranker (`rerank-2.5-lite`, title + abstract cut at 1,500 characters) scores each 0 to 1. Papers below 0.5 (`ON_TOPIC`) are dropped. If even the best is below 0.6 (`GATE`), the query is not about research here (a name, "banana bread") and nothing is ranked. A paper's relevance is its score rescaled so the best paper is 1 and 0.5 is 0.
2. **Professor score** = sum over their on-topic papers of relevance × recency × venue grade × author role.
   - Recency: 1 for this year, halving towards 0.5 every 6 years.
   - Venue grade: the best of `papers.venue_tier` and the `venue_rankings` that apply to the paper type (`VenueRating#applies_to?`, the same rule as the venue filter). A* 1, A or Q1 0.85, B 0.7, C 0.6, unrated 0.7, preprint 0.5.
   - Role: middle authors 0.6, first and last authors 1.
   - Copies of one work count once; the authors of every copy get credit, each with their strongest role.
3. **University score**: the professors' contributions, with a paper shared by colleagues counted once per university.
4. **Cards** (`PaperSearchMatches#faculty(ranked:)`): the top 30 professors (`RankingsController::TOPIC_FACULTY`), 3 per page. Each card shows the professor's two strongest papers on the topic and an expandable breakdown. The School filter ranks only that school. Professors already shown as name matches are skipped.
5. **Profiles** (`TopicSearch#papers_by`): the professor's own 100 nearest papers (`PROFESSOR_CANDIDATES`), scored the same way without the gate. They are not shown after a name search (`return_to=faculty_matches`). Similar professors: `ProfessorEmbedding.similar_to`.

Only the venue rating filter applies to search, matching the paper results; the year and area filters apply to the institution rankings only.

## Failure handling

| What fails | What the user sees |
|---|---|
| Voyage embeddings (error, 3 s timeout, missing key) or `paper_embeddings` unreadable | Keyword results with "Search by meaning is unavailable right now, so these are keyword results." Faculty cards fall back to faculty from the matching papers. For 30 s after a failure (`Paper::VOYAGE_PAUSE`) searches skip Voyage instead of waiting on it. |
| More than 20 new searches per minute from one IP (`VoyageQuota`) | Keyword results with a notice. Repeated searches are cached and don't count. |
| Reranker only | Topic scores use cosine similarity instead: papers within 0.2 of the nearest are on topic (`FALLBACK_SPAN`), none if the nearest is farther than 0.45 (`FALLBACK_GATE`). Cached for 5 minutes only, so reranked results return when Voyage does. |
| `professor_embeddings` unreadable | The profile loads without the similar professors section. |
| Voyage fails on a profile | The profile loads with "papers on your topic are hidden". |

## Files

| File | What it holds |
|---|---|
| `app/models/voyage_client.rb` | Voyage embeddings and rerank API client. Retries 429/5xx and network errors when `retries:` is given. |
| `app/models/voyage_quota.rb` | Per-IP cap on new Voyage searches. |
| `app/models/paper_embedding.rb` | `paper_embeddings`; `text_for` defines the embedded text (changing it means re-embedding every paper). |
| `app/models/paper.rb` | `query_embedding`, `query_vector`, `semantic_ids`, `hybrid_ids`, `hybrid_versions`, `collapse_versions`, `ranked_page`. |
| `app/models/semantic_index.rb` | Nearest papers with distances inside a scope (HNSW, `ef_search` 400, iterative scan). |
| `app/models/topic_search.rb` | One topic search: nearest papers, reranking, cutoff, gate, duplicate copies, caching, reranker fallback. |
| `app/models/topic_ranking.rb` | Professor and university scores and the per-paper breakdown. All weights are here (`Params`, `TIERS`). |
| `app/models/paper_search_matches.rb` | Faculty cards: ranked by topic, or from the matching papers. |
| `app/models/professor_embedding.rb` | `rebuild`, `similar_to`, and `nearest` for the `/faculty` page. |
| `app/controllers/rankings_controller.rb` | `hybrid_search`, keyword fallback, `topic_faculty`. |
| `app/controllers/professors_controller.rb` | Topic papers and similar professors on profiles. |
| `app/views/professors/_search_result.html.erb` | Faculty card, including the score breakdown. |
| `app/views/rankings/_topic_universities.html.erb` | Universities by topic. |
| `db/semantic_search.sql` | Creates `paper_embeddings` (HNSW index) and `professor_embeddings`. Additive and safe to re-run. |
| `lib/tasks/embeddings.rake` | `create_table`, `status`, `backfill` (then rebuilds professors), `professors`. |
| `lib/tasks/semantic.rake` | `semantic:eval`, the quality benchmark (`tests/eval/topics.yml`, `tests/eval/papers.yml`). |

## Database

Two additive tables in `nicherank-db`; no existing table was changed.

```sql
paper_embeddings (paper_id bigint PRIMARY KEY REFERENCES papers ON DELETE CASCADE,
                  embedding vector(512) NOT NULL, model text NOT NULL, embedded_at timestamptz)
-- index: hnsw (embedding vector_cosine_ops), about 1.2 GB with the table
professor_embeddings (professor_id bigint PRIMARY KEY REFERENCES professors ON DELETE CASCADE,
                      embedding vector(512) NOT NULL, papers integer NOT NULL, computed_at timestamptz)
```

Rails reads vector columns as strings, so the "unknown OID" warning in logs is expected.

## Keeping it current

New papers are invisible to meaning search and topic ranking until embedded. After any data load or cleanup, run against the real database:

```sh
export DATABASE_URL="$(heroku config:get DATABASE_URL -a nicherank-db)"
export VOYAGE_API_KEY="$(heroku config:get VOYAGE_API_KEY -a nicherank-app)"
bin/rails embeddings:status                  # how many papers are missing
DRY_RUN=1 bin/rails embeddings:backfill      # token estimate, no API calls
bin/rails embeddings:backfill                # embeds only missing papers, then rebuilds professor_embeddings
bin/rails embeddings:professors              # rebuild professor_embeddings only (after papers are deleted or reassigned)
```

Papers Voyage rejects are skipped and listed. To re-embed a paper, delete its row and run the backfill again. Do not save either value in a file or in the repo; Heroku can rotate the database password, so fetch it each time. This login can write to the live database: new tables only, and check schema changes with Suhruth and Joon.

## Tuning and measuring

`bin/rails semantic:eval` (about 2 minutes, real database and Voyage key) prints, for 79 topics with known experts, whether an expert is in the top 10 and their rank, and for 14 papers described in other words, where meaning and keyword search place them. Current numbers: a known expert in the top 10 for 96% of topics, recall@10 0.80, MRR 0.68; papers in the top 5 for 71% of descriptions (keyword search alone: 7%).

What was tried: summing contributions beat saturating variants (decay, top-k); 500 candidates were not clearly better than 300 and slower. Change one weight at a time and re-run the eval. Bump `TopicSearch::CACHE_VERSION` when `Hit`, `Result` or the ranking rows change shape.

## Running locally and tests

```sh
export DATABASE_URL="$(heroku config:get DATABASE_URL -a nicherank-db)"
export VOYAGE_API_KEY="$(heroku config:get VOYAGE_API_KEY -a nicherank-app)"
bin/rails server
```

Without `VOYAGE_API_KEY`, search falls back to keywords.

No test calls Voyage. `tests/spec/support/embedding_helpers.rb` builds hand-made 512-dim vectors (`concept_vector`, `embed_paper!`) and stubs the query embedding and the reranker (`stub_query_embedding(vectors, rerank_scores)`; unlisted papers keep the embedding order). The test database needs pgvector (README has the setup).

- `tests/features/find_professors_by_topic.feature` (stories 14, 16): ranked cards, universities, School filter, off-topic fallback, reranker outage, profile topic papers and similar professors.
- `tests/features/semantic_search.feature` (story 13): meaning matches, fallback when Voyage is down, duplicate versions.
- `tests/spec/features/topic_ranking_spec.rb`: card order and breakdown, fallback, profile topic papers, timeline, match %, name-search profiles, similar professors and their failure cases.
- `tests/spec/models/topic_search_spec.rb`, `topic_ranking_spec.rb`: cutoff, gate, duplicates, filters, reranker fallback, cache lifetimes, score factors, venue grades.
- `tests/spec/models/paper_semantic_spec.rb`, `paper_versions_spec.rb`, `paper_query_embedding_spec.rb`, `paper_query_vector_spec.rb`, `professor_embedding_spec.rb`, `voyage_client_spec.rb`, `voyage_quota_spec.rb`.

```sh
RAILS_ENV=test bundle exec rspec
RAILS_ENV=test bundle exec cucumber
```

## Known limits

- **Speed.** A brand-new search takes about 1.5 s on Heroku and can reach several seconds when the database has to read the HNSW index from disk (1.2 GB on the Essential-1 plan). Repeats are cached. A larger database plan is the main fix.
- **Caches are per dyno.** `:memory_store` (32 MB) is lost whenever the Eco dyno sleeps.
- **Hybrid cap.** Hybrid takes at most 200 keyword matches, so a broad query shows at most 200 papers.
- **Weak embeddings.** Some papers have scraped full text or no abstract, which weakens their embeddings.
- **Merged identities.** A professor with merged OpenAlex identities (several people's papers under one name) can rank for topics outside their field.

## Duplicate versions

`Paper.collapse_versions(ids)` runs on the ranked ids before pagination and on the topic search candidates. Two papers are versions of one work when all of these hold:
- the same title, ignoring case, accents and punctuation (`Paper.version_key`), with at least 4 words;
- at least one shared roster author;
- years at most 3 apart (`VERSION_MAX_YEAR_GAP`).

One copy is kept, preferring article or conference paper, then book chapter, then preprint, then the higher-ranked copy. `copies` lists every id of each kept work so topic ranking can credit all their authors. Keyword-only fallback results still list each stored copy.
