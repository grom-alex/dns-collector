SET statement_timeout = 0;
SET lock_timeout = 0;
-- Convert domain_stat from monthly to daily partitions.
-- Retention drops whole daily partitions; only the partial oldest day is deleted.
CREATE TABLE domain_stat_daily (
    id BIGSERIAL,
    domain TEXT NOT NULL,
    client_ip TEXT NOT NULL,
    rtype TEXT NOT NULL,
    timestamp TIMESTAMP NOT NULL
) PARTITION BY RANGE (timestamp);

DO $$
DECLARE
    start_day date;
    end_day date;
    d date;
BEGIN
    SELECT date_trunc('day', COALESCE(min(timestamp), now()))::date,
           GREATEST(
               date_trunc('day', COALESCE(max(timestamp), now()))::date,
               date_trunc('day', now())::date + 7
           )
    INTO start_day, end_day
    FROM domain_stat;

    FOR d IN SELECT generate_series(start_day, end_day, interval '1 day')::date LOOP
        EXECUTE format(
            'CREATE TABLE IF NOT EXISTS domain_stat_%s PARTITION OF domain_stat_daily FOR VALUES FROM (%L) TO (%L)',
            to_char(d, 'YYYY_MM_DD'), d, (d + interval '1 day')::date
        );
    END LOOP;
END $$;

INSERT INTO domain_stat_daily (id, domain, client_ip, rtype, timestamp)
SELECT id, domain, client_ip, rtype, timestamp FROM domain_stat;

SELECT setval(pg_get_serial_sequence('domain_stat_daily', 'id'),
              COALESCE((SELECT max(id) FROM domain_stat_daily), 1), true);

CREATE INDEX idx_domain_stat_daily_p_timestamp ON domain_stat_daily (timestamp);

ALTER TABLE domain_stat RENAME TO domain_stat_monthly;
ALTER TABLE domain_stat_daily RENAME TO domain_stat;
DROP TABLE domain_stat_monthly;
ALTER INDEX idx_domain_stat_daily_p_timestamp RENAME TO idx_domain_stat_p_timestamp;
