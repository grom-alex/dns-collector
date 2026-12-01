SET statement_timeout = 0;
SET lock_timeout = 0;
-- Convert daily domain_stat back to monthly partitions.
CREATE TABLE domain_stat_monthly (
    id BIGSERIAL,
    domain TEXT NOT NULL,
    client_ip TEXT NOT NULL,
    rtype TEXT NOT NULL,
    timestamp TIMESTAMP NOT NULL
) PARTITION BY RANGE (timestamp);

DO $$
DECLARE
    start_month date;
    end_month date;
    m date;
BEGIN
    SELECT date_trunc('month', COALESCE(min(timestamp), now()))::date,
           GREATEST(
               date_trunc('month', COALESCE(max(timestamp), now()))::date + interval '12 months',
               date_trunc('month', now())::date + interval '12 months'
           )
    INTO start_month, end_month
    FROM domain_stat;

    FOR m IN SELECT generate_series(start_month, end_month, interval '1 month')::date LOOP
        EXECUTE format(
            'CREATE TABLE IF NOT EXISTS domain_stat_%s PARTITION OF domain_stat_monthly FOR VALUES FROM (%L) TO (%L)',
            to_char(m, 'YYYY_MM'), m, (m + interval '1 month')::date
        );
    END LOOP;
END $$;

INSERT INTO domain_stat_monthly (id, domain, client_ip, rtype, timestamp)
SELECT id, domain, client_ip, rtype, timestamp FROM domain_stat;

SELECT setval(pg_get_serial_sequence('domain_stat_monthly', 'id'),
              COALESCE((SELECT max(id) FROM domain_stat_monthly), 1), true);

CREATE INDEX idx_domain_stat_monthly_p_timestamp ON domain_stat_monthly (timestamp);

ALTER TABLE domain_stat RENAME TO domain_stat_daily_legacy;
ALTER TABLE domain_stat_monthly RENAME TO domain_stat;
DROP TABLE domain_stat_daily_legacy;
ALTER INDEX idx_domain_stat_monthly_p_timestamp RENAME TO idx_domain_stat_p_timestamp;
