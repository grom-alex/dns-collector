-- Drop the unused (domain,timestamp) index on domain_stat.
-- The UI/export use timestamp sorting by default; domain sorting is rare.
DROP INDEX IF EXISTS idx_domain_stat_p_domain_ts;
