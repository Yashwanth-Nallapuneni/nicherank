-- The data owner can install with bin/rails keyword_search:install or psql --single-transaction -v ON_ERROR_STOP=1.
-- Hold paper writes until the backfill, index, and trigger are ready in the same transaction.
LOCK TABLE public.papers IN SHARE ROW EXCLUSIVE MODE;

CREATE TABLE IF NOT EXISTS public.paper_keyword_search (
  id bigint PRIMARY KEY REFERENCES public.papers(id) ON UPDATE CASCADE ON DELETE CASCADE,
  year integer NOT NULL,
  venue text,
  paper_type text NOT NULL,
  search_vector tsvector NOT NULL
);

-- Writers of papers need no direct write access to the search table.
CREATE OR REPLACE FUNCTION public.sync_paper_keyword_search() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF TG_RELID <> 'public.papers'::regclass THEN
    RAISE EXCEPTION 'sync_paper_keyword_search requires public.papers';
  END IF;

  INSERT INTO public.paper_keyword_search (id, year, venue, paper_type, search_vector)
  VALUES (NEW.id, NEW.year, NEW.venue, NEW.paper_type, NEW.search_vector)
  ON CONFLICT (id) DO UPDATE SET
    (year, venue, paper_type, search_vector) =
    (EXCLUDED.year, EXCLUDED.venue, EXCLUDED.paper_type, EXCLUDED.search_vector);
  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.sync_paper_keyword_search() FROM PUBLIC;

-- An AFTER trigger sees the stored vector, including changes to any of its input columns.
CREATE OR REPLACE TRIGGER sync_paper_keyword_search
AFTER INSERT OR UPDATE OF id, year, venue, paper_type, search_vector ON public.papers
FOR EACH ROW EXECUTE FUNCTION public.sync_paper_keyword_search();

-- A restore that bypasses triggers can also bypass the cascading delete.
DELETE FROM public.paper_keyword_search AS document
WHERE NOT EXISTS (SELECT 1 FROM public.papers WHERE papers.id = document.id);

INSERT INTO public.paper_keyword_search AS document (id, year, venue, paper_type, search_vector)
SELECT id, year, venue, paper_type, search_vector FROM public.papers
ON CONFLICT (id) DO UPDATE SET
  (year, venue, paper_type, search_vector) =
  (EXCLUDED.year, EXCLUDED.venue, EXCLUDED.paper_type, EXCLUDED.search_vector)
WHERE (document.year, document.venue, document.paper_type, document.search_vector)
  IS DISTINCT FROM (EXCLUDED.year, EXCLUDED.venue, EXCLUDED.paper_type, EXCLUDED.search_vector);

CREATE INDEX IF NOT EXISTS index_paper_keyword_search_on_search_vector
  ON public.paper_keyword_search USING gin (search_vector);
ANALYZE public.paper_keyword_search;
