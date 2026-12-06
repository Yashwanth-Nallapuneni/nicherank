# Semantic search handoff

What is live on `main` and Heroku (`nicherank-app`) as of commit 13c90da, and what you need to build semantic ranking on top of it.

## What it does

The search box has three modes (`RankingsController::MODES`):

| Mode | Label on the site | How papers are ranked |
|---|---|---|
| `keyword` | Keyword | Postgres full-text search (`papers.search_vector`, `ts_rank`). Unchanged from Iteration 1. |
| `semantic` | Meaning (semantic) | The 200 papers whose embeddings are closest to the query's embedding (cosine distance). |
| `hybrid` | Both (hybrid) | Top 200 keyword hits and top 200 semantic hits merged with Reciprocal Rank Fusion. |

Semantic and hybrid results reuse the normal results table, sort options and pagination.

## How it works

**Offline (once per paper).** Each paper's title and abstract (`PaperEmbedding.text_for`, abstract cut at 6,000 characters) is sent to Voyage AI, model `voyage-4-lite`, 512 dimensions, `input_type: "document"`. The vector is stored in `paper_embeddings`. All 223,694 papers in `nicherank-db` are embedded.

**Per search.**
1. The query is cut to 300 characters and embedded with the same model (`input_type: "query"`). `Paper.query_embedding` caches it in `Rails.cache` for a week, so repeating a search makes no API call. The query is normalized first (`Paper.normalize_query`: NFKC, lowercase, single spaces), so searches that differ only in case or spacing share one embedding and one cache entry. Punctuation and accents are kept.
2. `Paper.semantic_ids` runs `ORDER BY embedding <=> query_vector LIMIT 200` on `paper_embeddings`. `<=>` is pgvector's cosine distance; the HNSW index makes this a few milliseconds. `hnsw.ef_search` is raised to 400 inside the transaction so all 200 neighbours come back.
3. Hybrid only: `Paper.hybrid_ids` scores each paper as the sum of `1 / (60 + rank)` over the keyword list and the semantic list, then keeps the top 200. Ranks are used instead of raw scores because `ts_rank` and cosine distance are not on the same scale. A paper ranked high in both lists wins.
4. `Paper.collapse_versions` lists each work once (see "Duplicate versions" below).
5. `Paper.ranked_page` loads one page of those ids in ranked order (`array_position`), or in the chosen sort.

**Failure handling.** If Voyage errors or times out (3 s, no retries on the request path) or the embeddings table can't be read, `RankingsController#meaning_search` logs it and shows keyword results with the notice "Search by meaning is unavailable right now, so these are keyword results."

## Files

| File | What it holds |
|---|---|
| `app/models/voyage_client.rb` | HTTP client for the Voyage embeddings API. Retries 429/5xx and network errors when `retries:` is given. |
| `app/models/paper_embedding.rb` | Model for `paper_embeddings`; `text_for` defines the exact embedded text. Changing it means re-embedding every paper. |
| `app/models/paper.rb` | `semantic_ids`, `hybrid_ids`, `ranked_page`, `query_embedding` (constants `SEMANTIC_LIMIT = 200`, `RRF_K = 60`). |
| `app/controllers/rankings_controller.rb` | Mode selection, `MAX_QUERY`, keyword fallback. |
| `db/semantic_search.sql` | Creates `paper_embeddings` (HNSW index) and `professor_embeddings`. Additive and safe to re-run. |
| `lib/tasks/embeddings.rake` | `create_table`, `status`, `backfill`. |

## Database

Table in `nicherank-db` (additive, no existing table changed):

```sql
paper_embeddings (
  paper_id    bigint PRIMARY KEY REFERENCES papers(id) ON DELETE CASCADE,
  embedding   vector(512) NOT NULL,
  model       text NOT NULL,
  embedded_at timestamptz NOT NULL DEFAULT now()
)
-- index: hnsw (embedding vector_cosine_ops)
```

About 1.2 GB with the index. Rails reads the vector column as a string (`"[x,y,...]"`), so the "unknown OID" warning in logs is expected.

## Keeping embeddings current

New papers are invisible to semantic search until they are embedded. After any data load, run against the real database:

```sh
export DATABASE_URL="$(heroku config:get DATABASE_URL -a nicherank-db)"
export VOYAGE_API_KEY="$(heroku config:get VOYAGE_API_KEY -a nicherank-app)"
bin/rails embeddings:status                  # how many papers are missing
DRY_RUN=1 bin/rails embeddings:backfill      # token estimate, no API calls
bin/rails embeddings:backfill                # embeds only missing papers; safe to re-run
```

Papers Voyage rejects on their own are skipped and listed, so one bad text can't block the run. To re-embed a paper, delete its row and run the backfill again.

Do not save either value in a file or in the repo. Heroku can rotate the database password, so fetch it each time.

## Running locally

```sh
export DATABASE_URL="$(heroku config:get DATABASE_URL -a nicherank-db)"
export VOYAGE_API_KEY="$(heroku config:get VOYAGE_API_KEY -a nicherank-app)"
bin/rails server
```

This login can write to the live database the site uses. No schema changes without checking with Suhruth and Joon; new tables only.

Without `VOYAGE_API_KEY`, semantic and hybrid fall back to keyword search.

## Tests

No test calls Voyage. `tests/spec/support/embedding_helpers.rb` builds hand-made 512-dim vectors (`concept_vector`, `embed_paper!`) and stubs `Paper.query_embedding` (`stub_query_embedding`). The test database needs pgvector (README has the setup).

- `tests/features/semantic_search.feature` (story 13): a meaning search finds a paper sharing no words with the query, hybrid merges both, fallback when Voyage is down.
- `tests/spec/features/semantic_search_spec.rb`: the same through Capybara, plus mode kept on sort/back, table-missing fallback, long-query cut.
- `tests/spec/models/paper_semantic_spec.rb`: ordering, papers with no embedding, `ranked_page`, sorts, hybrid, embedding text.
- `tests/spec/models/voyage_client_spec.rb`: request shape, retries, errors.

```sh
RAILS_ENV=test bundle exec rspec
RAILS_ENV=test bundle exec cucumber
```

## Known limits

- Semantic mode always returns 200 papers, even for a nonsense query; there is no relevance cutoff.
- Hybrid caps keyword matches at 200, so a broad query shows at most 200 results in Both but "1000+" in Keyword.
- `semantic_ids` searches all papers; it does not apply the year or area filters.
- `semantic_ids` returns ids only, not distances. Any ranking that needs a relevance score per paper has to select `embedding <=> query_vector` as well.
- The query cache is `:memory_store` (32 MB) and is lost each time the Eco dyno sleeps.
- After the fallback the mode switches to Keyword, so the next page or sort stays on keyword.
- Keyword results still list each stored copy of a work. Version collapsing applies to Meaning and Both only.
- Some papers have scraped full text or no abstract, which hurts their embedding.

## Topic ranking (faculty cards and universities)

Every search also ranks faculty by how much of their work is about the query (`TopicSearch` + `TopicRanking`). The ranking orders the "Faculty working on this topic" cards (`PaperSearchMatches#faculty(ranked:)`) and fills "Universities strongest in this topic".

- **On-topic papers.** The 300 nearest papers (`SemanticIndex`, HNSW with iterative scan) are rescored by Voyage's reranker (`rerank-2.5-lite`). Papers below 0.5 (`ON_TOPIC`) are dropped. If even the best is below 0.6 (`GATE`), the query is not about any research here (a name, "banana bread") and the cards fall back to faculty from the matching papers.
- **Professor score** = sum over their on-topic papers of relevance x recency x venue grade x author role. Recency is 1 this year, halving towards 0.5 every 6 years. Venue grade is the best of `papers.venue_tier` and the `venue_rankings` that apply to the paper type (A* 1, A or Q1 0.85, B 0.7, C 0.6, unrated 0.7, preprint 0.5). Middle authors count 0.6. Copies of one work count once, and authors of every copy get credit.
- **Cards.** Top 30 professors, 3 per page, each showing their two strongest papers and an expandable per-paper breakdown. The School filter ranks only that school; professors already shown as name matches are skipped.
- **Profiles** opened from a search list the professor's own papers on the topic (their 100 nearest, scored the same way) with a by-year timeline. Every profile shows 8 professors with similar research (`professor_embeddings`, rebuilt by `rake embeddings:professors` and after every backfill).
- **Failures.** Voyage or the embeddings table down: the cards use the matching papers as before. Reranker down: scores use cosine similarity (within 0.2 of the nearest paper, none if the nearest is farther than 0.45), cached 5 minutes.
- **Caching.** Per normalized query and venue rating, for a day. Only the venue rating filter applies, like the paper results.
- **Quality.** `bin/rails semantic:eval` (79 topics with known experts, 14 described papers): a known expert in the top 10 for 96% of topics, recall@10 0.81, MRR 0.67.

## Duplicate versions (added on `feature/semantic-search-improvements`)

Some works are stored more than once: a preprint and its published version, or journal and conference records of one paper (common for SIGPLAN papers). Their embeddings are nearly identical, so before this change both copies appeared next to each other in Meaning and Both results.

`Paper.collapse_versions(ids)` runs on the ranked ids before pagination. Two papers are versions of one work when all of these hold:
- the same title, ignoring case, accents and punctuation (`Paper.version_key`), with at least 4 words. Shorter titles such as "Graph Neural Networks" are too generic to match on.
- at least one shared roster author.
- years at most 3 apart (`VERSION_MAX_YEAR_GAP`). Preprints often come a few years earlier.

One copy per work is kept, preferring article or conference paper, then book chapter, then preprint, then the higher-ranked copy. It takes the best rank any copy had. Below the title, the results table says what was left out, for example "Also listed as preprint (2023)". The result count counts works, not copies.

Checked on real data: 12 topics in Meaning and Both mode hid 86 copies, about 10% of "type systems" results. Every merged pair was reviewed and was a real duplicate. The extra cost is two small queries on at most 200 ids.

Tests: `tests/spec/models/paper_versions_spec.rb` (9), `tests/spec/features/semantic_search_versions_spec.rb` (4), and one scenario in `tests/features/semantic_search.feature`.

