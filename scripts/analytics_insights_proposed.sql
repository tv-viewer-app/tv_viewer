-- PROPOSAL ONLY: review and explicitly apply via trusted database administration.
-- No workflow applies this migration. No existing table grants or RLS are changed.
BEGIN;

CREATE FUNCTION public.analytics_insights_v1(p_version text, p_end date)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog, public
SET statement_timeout = '30s'
AS $$
DECLARE
    result jsonb;
BEGIN
    IF p_version IS NULL OR p_version !~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$'
       OR p_end IS NULL OR p_end <> (CURRENT_TIMESTAMP AT TIME ZONE 'UTC')::date THEN
        RAISE EXCEPTION 'Invalid aggregate window';
    END IF;

    -- One snapshot, bounded to 200001 rows; the extra row detects truncation.
    -- Untrusted JSON stays inside the database and is never returned.
    WITH bounded AS MATERIALIZED (
        SELECT created_at, platform,
               event_data -> 'duration_ms' AS duration
        FROM public.analytics_events
        WHERE app_version = p_version
          AND platform IN ('android', 'ios', 'windows', 'linux', 'macos', 'web')
          AND event_type = 'perf_metric'
          AND event_data ->> 'metric' = 'stream_to_first_frame'
          AND created_at >= ((p_end - 14)::timestamp AT TIME ZONE 'UTC')
          AND created_at < (p_end::timestamp AT TIME ZONE 'UTC')
        ORDER BY created_at, id
        LIMIT 200001
    ), projected AS MATERIALIZED (
        SELECT platform, created_at,
               CASE WHEN jsonb_typeof(duration) = 'number'
                    THEN (duration #>> '{}')::numeric END AS ms
        FROM bounded
    ), grouped AS (
        SELECT platform,
               CASE WHEN created_at >= ((p_end - 7)::timestamp AT TIME ZONE 'UTC')
                    THEN 'current' ELSE 'baseline' END AS period,
               count(*) AS n,
               count(DISTINCT (created_at AT TIME ZONE 'UTC')::date) AS days,
               avg(ms) AS mean_ms,
               var_samp(ms) AS variance_ms2
        FROM projected
        WHERE ms BETWEEN 0 AND 3600000
        GROUP BY 1, 2
        HAVING count(*) >= 10
    )
    SELECT jsonb_build_object(
        'schema_version', 1, 'version', p_version, 'end', p_end,
        'complete', (SELECT count(*) <= 200000 FROM bounded)
                    AND NOT EXISTS (
                        SELECT 1 FROM projected WHERE ms IS NULL OR ms < 0 OR ms > 3600000),
        'groups', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'platform', platform, 'period', period, 'metric', 'stream_to_first_frame',
                'n', n, 'days', days, 'mean_ms', mean_ms, 'variance_ms2', variance_ms2)
                ORDER BY platform, period)
            FROM grouped
        ), '[]'::jsonb)
    ) INTO result;
    RETURN result;
END;
$$;

-- Explicitly reviewed new RPC access only; no anonymous telemetry read expansion.
REVOKE ALL ON FUNCTION public.analytics_insights_v1(text, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.analytics_insights_v1(text, date) TO service_role;
COMMIT;
