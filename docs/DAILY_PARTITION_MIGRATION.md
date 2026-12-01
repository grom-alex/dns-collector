# Daily domain_stat partitions: migration runbook

Migration `000009` rewrites `domain_stat` from monthly to daily partitions.
It copies every row, rebuilds the `(timestamp)` index, and drops the old monthly parent.

## Before

1. Stop both writers, so no old instance can write between the copy snapshot and commit:

   ```bash
   cd /opt/dns-collector
   docker compose stop dns-collector web-api
   ```

2. Take a custom-format backup:

   ```bash
   docker compose exec -T postgres pg_dump -U dns_collector -d dns_collector -Fc > backups/dns_$(date +%F_%H%M%S)_pre_daily_partitions.dump
   ```

3. Check free space. Peak usage is roughly old table + new table + indexes + WAL.
   Current data is about 3M rows / <1 GB; keep at least 5 GB free.

## Apply

1. Deploy 2.9.8 images and start PostgreSQL, then the apps:

   ```bash
   docker compose up -d postgres
   docker compose up -d dns-collector web-api
   ```

   Startup runs migration 9. The migration sets `statement_timeout=0` and `lock_timeout=0`;
   the explicit stop above is what prevents lost writes, not a timeout.

2. Verify:

   ```sql
   SELECT version, dirty FROM schema_migrations;                 -- 9|f
   SELECT count(*) FROM pg_inherits
     JOIN pg_class p ON p.oid = inhparent
     JOIN pg_class c ON c.oid = inhrelid
     WHERE p.relname = 'domain_stat';                            -- ~8
   SELECT count(*) FROM domain_stat;
   SELECT indexname FROM pg_indexes WHERE tablename = 'domain_stat';
   ```

3. Check collector/web-api health and that today's partition exists:

   ```sql
   SELECT c.relname
   FROM pg_inherits
   JOIN pg_class p ON p.oid = inhparent
   JOIN pg_class c ON c.oid = inhrelid
   WHERE p.relname = 'domain_stat'
   ORDER BY c.relname DESC LIMIT 3;
   ```

## Rollback

Normal rollback is image **2.9.7 + migration 9 down + migration 8 remains applied**.
`000009.down.sql` converts daily back to monthly and recreates the timestamp index.
It also runs with timeouts disabled; it is another full copy.

1. Stop writers.
2. Restore/start 2.9.7 images (they expect monthly partitions).
3. Run `migrate down 1` or execute `000009_daily_domain_stat_partitions.down.sql` with a migrator.
4. Verify `schema_migrations=8|f`, row count, and monthly partition names.
5. Start apps.

If migration 9 fails, `schema_migrations` can be left at `9|t` (dirty).
Do not start the app until the schema is repaired; restore the backup if needed.

## Notes

- A daily partition is dropped only when its upper bound is <= retention cutoff;
  the partial oldest day is removed by `DELETE`.
- `EnsureDomainStatPartitions` creates today + 7 days at startup/cleanup.
- More than 7 days of downtime without partitions means INSERTs fail until Ensure runs.