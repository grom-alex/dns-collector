# Daily domain_stat partitions: migration runbook

Migration `000009` rewrites `domain_stat` from monthly to daily partitions.
It copies every row, rebuilds the `(timestamp)` index, and drops the old monthly parent.

## Before

1. Stop both writers, so no old instance can write between the copy snapshot and commit:

   ```bash
   cd /opt/dns-collector
   docker compose stop dns-collector web-api
   ```

2. Take a custom-format backup (create `backups/` if needed):

   ```bash
   mkdir -p backups
   docker compose exec -T postgres pg_dump -U dns_collector -d dns_collector -Fc > backups/dns_$(date +%F_%H%M%S)_pre_daily_partitions.dump
   ```

3. Check free space. Peak usage is roughly old table + new table + indexes + WAL.
   Current data is about 3M rows / <1 GB; keep at least 5 GB free.

## Apply

1. Deploy 2.9.8 images and start PostgreSQL, then the collector (migrations run at startup):

   ```bash
   docker compose up -d postgres
   docker compose up -d dns-collector
   ```

   Wait for migration 9 to finish — the collector has no healthcheck, so poll
   `SELECT version, dirty FROM schema_migrations` until `9|f`, or wait for
   `docker compose logs dns-collector` to show `Migrations completed successfully`.
   Then start web-api to avoid a second migrator racing the advisory lock:

   ```bash
   docker compose up -d web-api
   ```

   Startup runs migration 9. The migration sets `statement_timeout=0` and `lock_timeout=0`;
   the explicit stop above is what prevents lost writes, not a timeout.

2. Verify:

   ```sql
   SELECT version, dirty FROM schema_migrations;                 -- 9|f
   SELECT count(*) FROM pg_inherits
     JOIN pg_class p ON p.oid = inhparent
     JOIN pg_class c ON c.oid = inhrelid
     WHERE p.relname = 'domain_stat';
   SELECT count(*) FROM domain_stat;
   SELECT indexname FROM pg_indexes WHERE tablename = 'domain_stat';
   ```

   Partition count is one per day from the oldest retained timestamp through today+7.
   For `stats_days=7` that is about **15–16**; with `stats_days=30` about **38**.
   It is not 8 unless the table is empty and starts today.

3. Check collector/web-api health and that today's partition exists:

   ```sql
   SELECT c.relname
   FROM pg_inherits
   JOIN pg_class p ON p.oid = inhparent
   JOIN pg_class c ON c.oid = inhrelid
   WHERE p.relname = 'domain_stat'
     AND c.relname = 'domain_stat_' || to_char((now() AT TIME ZONE 'UTC')::date, 'YYYY_MM_DD');
   ```

## Rollback

Normal rollback is **migration 9 down first, then image 2.9.7**; migration 8 remains applied.
`000009.down.sql` converts daily back to monthly and recreates the timestamp index.
It runs with timeouts disabled; it is another full copy. Keep writers stopped until it finishes.

1. Stop writers:

   ```bash
   docker compose stop dns-collector web-api
   ```

2. With writers still stopped, run the **000009 down** migration using a 2.9.8-source
   migrator or the SQL file. Do **not** start 2.9.7 yet: its embedded migrations stop at
   version 8, and `Up()` fails with `no migration found for version 9`.

   ```bash
   # Example with a one-off migrator that has 000009 in its path:
   # migrate -path ./migrations -database "$DATABASE_URL" down 1
   # Or execute the down SQL as one transaction:
   # psql -1 -f 000009_daily_domain_stat_partitions.down.sql
   ```

3. Verify `schema_migrations=8|f`, row count, and monthly partition names.
4. Start the 2.9.7 images (they expect monthly partitions); start collector first, then web-api.
5. Check health.

If migration 9 fails, `schema_migrations` is left at `9|t` (dirty), but the migration's
single transaction has rolled the schema back to the v8 state. Recover with:

```sql
UPDATE schema_migrations SET version = 8, dirty = false;
```

(or `migrate force 8`) and retry. Do **not** `force 9`; restore the dump only if the
schema is not in the expected v8 shape.

## Notes

- A daily partition is dropped only when its upper bound is <= retention cutoff;
  the partial oldest day is removed by `DELETE`.
- `EnsureDomainStatPartitions` creates today + 7 days at startup/cleanup.
- Partition names use the container's `TZ`; compose defaults to UTC. If `TZ` is overridden,
  adjust the today's-partition check accordingly.
- More than 7 days of downtime without partitions means INSERTs fail until Ensure runs.