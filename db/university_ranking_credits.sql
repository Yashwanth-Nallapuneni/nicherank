-- Run in one transaction as the data owner via bin/rails rankings:precompute.
-- Take the source locks before changing the summary. Waiting for a writer here
-- could deadlock if that writer still needs a table already locked by the refresh.
LOCK TABLE public.professors, public.papers, public.authorships IN SHARE ROW EXCLUSIVE MODE NOWAIT;

CREATE TABLE IF NOT EXISTS public.university_ranking_invalidations (
  transaction_id xid8 PRIMARY KEY
);

CREATE MATERIALIZED VIEW IF NOT EXISTS public.university_ranking_credits AS
WITH paper_credits AS (
  SELECT professors.university_id, papers.year, papers.venue, papers.paper_type,
         1.0 / count(*) OVER (PARTITION BY papers.id) AS credit
  FROM public.papers
  JOIN public.authorships ON authorships.paper_id = papers.id
  JOIN public.professors ON professors.id = authorships.professor_id
  WHERE papers.paper_type IN ('conference-paper', 'article') AND papers.venue IS NOT NULL
)
SELECT university_id, year, venue, paper_type, sum(credit) AS credit
FROM paper_credits
GROUP BY university_id, year, venue, paper_type
WITH NO DATA;

CREATE UNIQUE INDEX IF NOT EXISTS index_university_ranking_credits_on_group
  ON public.university_ranking_credits (university_id, year, venue, paper_type);
CREATE INDEX IF NOT EXISTS index_university_ranking_credits_on_lower_venue_and_year
  ON public.university_ranking_credits (lower(venue), year);

CREATE OR REPLACE FUNCTION public.invalidate_university_ranking_credits() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF TG_RELID NOT IN ('public.papers'::regclass, 'public.authorships'::regclass, 'public.professors'::regclass) THEN
    RAISE EXCEPTION 'invalidate_university_ranking_credits requires a ranking source table';
  END IF;

  -- Give each writer its own marker so source transactions do not contend on a status row.
  INSERT INTO public.university_ranking_invalidations (transaction_id)
  VALUES (pg_current_xact_id()) ON CONFLICT DO NOTHING;
  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.invalidate_university_ranking_credits() FROM PUBLIC;

CREATE OR REPLACE TRIGGER invalidate_university_ranking_credits
AFTER INSERT OR UPDATE OF id, year, venue, paper_type OR DELETE OR TRUNCATE ON public.papers
FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_university_ranking_credits();

CREATE OR REPLACE TRIGGER invalidate_university_ranking_credits
AFTER INSERT OR UPDATE OF paper_id, professor_id OR DELETE OR TRUNCATE ON public.authorships
FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_university_ranking_credits();

CREATE OR REPLACE TRIGGER invalidate_university_ranking_credits
AFTER INSERT OR UPDATE OF id, university_id OR DELETE OR TRUNCATE ON public.professors
FOR EACH STATEMENT EXECUTE FUNCTION public.invalidate_university_ranking_credits();

DO $$
BEGIN
  IF (SELECT relispopulated FROM pg_catalog.pg_class WHERE oid = 'public.university_ranking_credits'::regclass) THEN
    REFRESH MATERIALIZED VIEW CONCURRENTLY public.university_ranking_credits;
  ELSE
    REFRESH MATERIALIZED VIEW public.university_ranking_credits;
  END IF;
END;
$$;

ANALYZE public.university_ranking_credits;
DELETE FROM public.university_ranking_invalidations;
