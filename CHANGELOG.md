# Changelog

All notable changes to DNS Collector will be documented in this file.

## [Unreleased]

## [2.9.8] - 2026-12-01

### Changed

- `domain_stat` now uses daily partitions instead of monthly. With `stats_days=7`, retention drops whole daily partitions instead of issuing ~392k DELETEs/day; only the partial oldest day is deleted.
- `EnsureDomainStatPartitions` creates 7 days ahead at startup/cleanup.
- Migration/rollback runbook: [docs/DAILY_PARTITION_MIGRATION.md](docs/DAILY_PARTITION_MIGRATION.md).

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.8`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.8`

## [2.9.7] - 2026-12-01

### Changed

- PostgreSQL write tuning: `wal_compression=lz4`, `checkpoint_timeout=15min`, `max_wal_size=4GB`.
- `shared_buffers` intentionally left at 128MB because the PostgreSQL container memory limit is 1G; raising it requires a separate memory review.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.7`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.7`

## [2.9.6] - 2026-12-01

### Changed

- Dropped the unused `(domain, timestamp)` index on `domain_stat` (301 MB, 0 scans). Default stats/export sorting uses the `timestamp` index; the Domain sort remains available but is slower on large rare exports.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.6`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.6`

## [2.9.5] - 2026-12-01

### Fixed

- Prevented `ip_domain_id_fkey` violations when cleanup deletes a domain between resolver selection and IP upsert: `UpsertIPs` now inserts only if the domain still exists. Observed 63 rejected upserts since 2.9.4; 17 occurred immediately after the 1 Dec cleanup deleted 308 domains.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.5`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.5`

## [2.9.4] - 2026-11-26

### Fixed

- Reverted the single-statement IP upsert from 2.9.3: `INSERT ... ON CONFLICT DO UPDATE` generated **5.39 GB WAL/day** versus ~1.3 GB for the previous `INSERT ... DO NOTHING` + conditional `UPDATE` pair. Restored the two-statement form.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.4`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.4`

## [2.9.3] - 2026-11-26

### Changed

- `domain_stat` partitioned by month; old monthly partitions are dropped by retention, tail rows deleted normally.
- New per-partition indexes: `(timestamp)` and `(domain, timestamp)`; no primary key / `time_domain` index.
- `EnsureDomainStatPartitions` creates current and next months' partitions at startup/cleanup.
- Production conversion preserves IDs and continues the sequence.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.3`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.3`

## [2.9.2] - 2026-11-26

### Changed

- Dropped `idx_domain_last_resolv_time`: resolver query now uses a cheap seq scan/top-N sort on ~16k domains, while `domain` updates can use HOT.
- `UpsertIPs` now uses one `INSERT ... ON CONFLICT DO UPDATE ... WHERE` statement instead of separate `INSERT` + `UPDATE`; unchanged addresses are still refreshed at most once per `ip_refresh_hours`.
- DB metrics counts run every 300s instead of 30s (0.26 GB WAL/day for gauges).

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.2`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.2`

## [2.9.1] - 2026-11-25

### Changed

- Stage 2 index cleanup: removed unused/duplicate indexes on `domain`, `ip` and `domain_stat`, set `fillfactor=70` for `domain`/`ip`, added migration `000005_index_cleanup` and removed index recreation from `initSchema`. Production indexes were dropped with `DROP INDEX CONCURRENTLY` first.
- Release workflow builds binaries and creates GitHub Release on `v*` tags (Go 1.24). Docker images are published from the internal build host.

### Fixed

- Production config/compose now expose collector metrics on `8081`, matching the running stand; documented that the default config uses `9090`.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.1`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.1`


## [2.9.0] - 2026-11-24

### Changed

- UDP server now uses a bounded worker pool (`server.udp_workers`, default 16) and a bounded queue (`server.udp_queue_size`, default 4096) instead of an unbounded goroutine per packet. Dropped packets are counted in `dns_server_messages_dropped_total`.
- Added a buffered event writer:
  - domain IDs are cached (`domain -> id`, TTL 24h);
  - `domain_stat` rows are inserted in batches (500 rows / 1s);
  - `last_seen` is updated in batches at most once per 5 minutes per domain;
  - per-packet and per-IP logging removed.
- Resolver now upserts IP sets instead of rewriting unchanged rows:
  - new addresses are inserted;
  - `ip.time` is refreshed at most once per `resolver.ip_refresh_hours` (default 24h);
  - addresses no longer returned are not refreshed and age out via the normal IP retention cleanup (no delete/insert churn on round-robin answers).
- Added `resolver.ip_refresh_hours`, `server.udp_workers`, `server.udp_queue_size` configuration options.

### Fixed

- Per-packet `INSERT INTO domain ... ON CONFLICT DO NOTHING` + `SELECT` replaced by the domain cache (only cache misses touch the DB).
- Unchanged IP addresses no longer generate an UPDATE on every resolution.
- Docker images moved from Debian bullseye to bookworm (`golang:1.24-bookworm`, `debian:bookworm-slim`): the bullseye-security repository started returning 404 for openssl/ca-certificates, breaking CI Docker builds.
- Dockerfiles now build Go binaries on `$BUILDPLATFORM` with `GOOS=$TARGETOS GOARCH=$TARGETARCH`, so an arm64 workstation can build the linux/amd64 production images without running the Go compiler under QEMU (which crashed for web-api).

### Documentation

- Добавлен [docs/OPTIMIZATION_PLAN.md](docs/OPTIMIZATION_PLAN.md) — приоритизированный план устранения недостатков с фокусом на снижение записи в PostgreSQL и износа NVMe (разбор 82,8 млн UPDATE в domain, 123,3 млн в ip, 33 млн DELETE в domain_stat, ZFS 16K vs 8K).
- Снят baseline боевого стенда 192.168.0.15 на 2026-11-23: [docs/DB_BASELINE.md](docs/DB_BASELINE.md) и сырые данные в [docs/baseline/2026-11-23](docs/baseline/2026-11-23/) (7 755 MB БД, 93,3% индексов, 49,9 GB/сутки буферов, 21,2 GB/сутки WAL, 89,1 GB/сутки записи на /dev/sdb1).
- Включены `pg_stat_statements` и `track_io_timing` на боевом PostgreSQL; добавлен [docs/DB_STATISTICS.md](docs/DB_STATISTICS.md) и первый query-level срез. В `docker-compose.yml` и `deploy/production/docker-compose.yml` добавлен `command` для PostgreSQL, чтобы настройки воспроизводились при пересоздании контейнера.
- Добавлен [scripts/pg_monitor_24h.sh](scripts/pg_monitor_24h.sh) и [docs/DB_MONITORING.md](docs/DB_MONITORING.md): 24-часовой сбор `pg_stat_statements`, `pg_stat_io`, `pg_stat_bgwriter`, `pg_stat_wal`, размеров/UPDATE, `/proc/diskstats`, `docker stats` и метрик сервисов с интервалом 5 минут. Запущен на стенде 2026-11-23 00:44 +06.
- Снят 24-часовой профиль (286 срезов, 0 ошибок) и добавлен [docs/DB_MONITORING_REPORT.md](docs/DB_MONITORING_REPORT.md): подтверждены 1,77 млн IP-upsert/сутки (69% WAL), 1,13 млн UPDATE `domain`, 369 тыс. DELETE `domain_stat`, 50,2 GB/сутки буферов, 20,8 GB/сутки WAL, 89,1 GB/сутки записи на `sdb1`. Добавлен анализатор [scripts/analyze_pg_monitoring.py](scripts/analyze_pg_monitoring.py) и сырые данные в [docs/baseline/2026-11-24](docs/baseline/2026-11-24/).
- Полностью переписаны под текущий стек (PostgreSQL 16, Go 1.24, Vue 3):
  - [dns-collector/ARCHITECTURE.md](dns-collector/ARCHITECTURE.md)
  - [dns-collector/QUICKSTART.md](dns-collector/QUICKSTART.md)
  - [dns-collector/INSTALL.md](dns-collector/INSTALL.md)
  - [dns-collector/DOCKER.md](dns-collector/DOCKER.md)
  - [SUMMARY.md](SUMMARY.md)
  - [SERVICES.md](SERVICES.md)
  - [TESTING.md](TESTING.md)
- Создан [dns-collector/README.md](dns-collector/README.md) — исправлена битая ссылка из корневого README и связанных документов.
- Обновлены [README.md](README.md) (ссылки, docker compose), [QUICKSTART_WEBAPI.md](QUICKSTART_WEBAPI.md), [web-api/README.md](web-api/README.md), [web-api/INSTALL.md](web-api/INSTALL.md), [web-api/FEATURES.md](web-api/FEATURES.md).
- [PROJECT_STRUCTURE.txt](PROJECT_STRUCTURE.txt) приведён к фактической структуре репозитория.
- [dns-collector/queries.sql](dns-collector/queries.sql) и [dns-collector/monitor.sh](dns-collector/monitor.sh) переведены с SQLite на PostgreSQL/psql.
- [dns-collector/TEST_RESULTS.md](dns-collector/TEST_RESULTS.md) и [dns-collector/DOCKER_TEST_RESULTS.md](dns-collector/DOCKER_TEST_RESULTS.md) помечены как исторические снимки v1.0.0.
- Удалены ссылки на несуществующие файлы и устаревшие SQLite-команды.

### Process

- Добавлен [CONTRIBUTING.md](CONTRIBUTING.md) — обязательный порядок ветвления, PR, тестов, CI, релиза, публикации образов и деплоя.
- Добавлен [.github/pull_request_template.md](.github/pull_request_template.md).
- [.claude/DEVELOPMENT_WORKFLOW.md](.claude/DEVELOPMENT_WORKFLOW.md) заменён указателем на `CONTRIBUTING.md` (старые пути и версии удалены).

### Notes

- Изменения в этом разделе: документация, вспомогательные скрипты, compose-настройки PostgreSQL для `pg_stat_statements`, включение статистики и этап 1 оптимизации записи (кэш доменов, батчинг статистики, троттлинг `last_seen`, upsert IP без перезаписи неизменных адресов).
- Пункты, требующие изменения схемы/эксплуатации (партиционирование `domain_stat`, удаление/пересоздание индексов, PostgreSQL-тюнинг, ZFS 8K), описаны в плане и ещё не реализованы. Этап 1 реализован в PR #17.

### Docker Images

- `registry.gromas.ru/apps/dns-collector/dns-collector:2.9.0`
- `registry.gromas.ru/apps/dns-collector/web-api:2.9.0`

## [2.8.0] - 2026-01-02

### Changed
- **Cyclic Resolving Reset Logic**: Modified domain resolution counter reset behavior
  - When `cyclic_resolv: true` and domain reaches `resolv_count >= max_resolv - 1`
  - **Old behavior**: Reset `resolv_count` to `0`
  - **New behavior**: Reset `resolv_count` to `⌊max_resolv × 2/3⌋` (floor division)
  - **Examples**:
    - `max_resolv=10`: cycle becomes 6→7→8→9→6 (instead of 0→1→...→9→0)
    - `max_resolv=3`: cycle becomes 2→3→2 (instead of 0→1→2→0)
    - `max_resolv=1`: cycle becomes 0→1→0 (special case)
  - **Impact**: Domains never complete full resolution cycles, keeping IP addresses more up-to-date
  - **Note**: This makes the cooldown logic branch unreachable (preserved for compatibility)

### Technical Details
- Modified SQL query in `dns-collector/internal/database/database.go:UpdateDomainResolvStats()`
- Formula: `CAST(max_resolv * 2.0 / 3.0 AS INTEGER)` for PostgreSQL floor rounding
- Updated function comments to document the behavior change
- Added 5 comprehensive unit tests with 13 test cases covering edge cases
- All 70+ tests passing

### Testing
- New test: `TestUpdateDomainResolvStats_CyclicMode_Increment` - basic cyclic behavior
- New test: `TestUpdateDomainResolvStats_CyclicMode_ResetCalculation` - 13 scenarios (max_resolv: 1-100)
- New test: `TestUpdateDomainResolvStats_CyclicMode_QueryValidation` - SQL structure validation
- New test: `TestUpdateDomainResolvStats_CyclicMode_EdgeCase_MaxResolv1` - edge case testing
- New test: `TestUpdateDomainResolvStats_ModesComparison` - legacy vs cyclic comparison

### Documentation
- Updated [README.md](README.md) with "Режимы резолвинга" section
- Added `cyclic_resolv` and `resolv_cooldown_mins` parameters to config example
- Documented both cyclic and legacy modes with use cases

### Migration
- No configuration changes required (backward compatible)
- No database schema changes
- Existing domains will transition smoothly at next resolution

### Docker Images
- `registry.gromas.ru/apps/dns-collector/dns-collector:2.8.0`
- `registry.gromas.ru/apps/dns-collector/web-api:2.8.0`

## [2.6.0] - 2025-12-26

### Added
- **Prometheus Metrics**: Comprehensive metrics collection for both services
  - dns-collector: resolver, UDP server, cleanup, and database metrics
  - web-api: HTTP request metrics via Gin middleware, API metrics
  - Go runtime metrics (goroutines, memory, GC)
  - Separate `/metrics` endpoint on port 9090 (dns-collector) and 8080 (web-api)

- **InfluxDB2 Push Support**: Optional time-series metrics storage
  - Periodic push to InfluxDB2 with configurable interval
  - TLS support with `insecure_skip_verify` option for self-signed certificates
  - Token authentication via config or `INFLUXDB_TOKEN` environment variable

### Configuration
- New `metrics` section in configuration files:
  ```yaml
  metrics:
    enabled: true
    port: 9090
    path: "/metrics"
    influxdb:
      enabled: false
      url: "https://influxdb:8086"
      token: ""
      organization: "my-org"
      bucket: "dns-metrics"
      interval_seconds: 10
      insecure_skip_verify: false
  ```

### Documentation
- Added [`METRICS.md`](METRICS.md) with complete metrics reference
- Prometheus scrape configuration examples
- Grafana dashboard query examples

### Technical Details
- New package: `internal/metrics/` in both services
- Prometheus client: `github.com/prometheus/client_golang v1.20.5`
- InfluxDB client: `github.com/influxdata/influxdb-client-go/v2 v2.14.0`
- Custom HTTP client with TLS configuration for InfluxDB
- Gin middleware for automatic HTTP metrics collection

## [2.4.0] - 2025-12-24

### Added
- **IPv4/IPv6 Filtering for Export Lists**: Selective IP version export for pfSense
  - `include_ipv4` option: enable/disable IPv4 addresses in export (default: `true`)
  - `include_ipv6` option: enable/disable IPv6 addresses in export (default: `true`)
  - Useful for firewalls without IPv6 support or separate IPv4/IPv6 rules

- **Shared IP Exclusion**: Prevent blocking of CDN and cloud services
  - `exclude_shared_ips` option: exclude IPs used by both matched and non-matched domains (default: `false`)
  - Protects legitimate services sharing IPs with unwanted domains
  - Example: Prevents blocking Cloudflare IPs when blocking ads.cloudflare.com

- **Excluded IPs Analysis Endpoint**: Audit and debug IP filtering
  - `excluded_ips_endpoint` configuration option for separate analysis endpoint
  - Format: `IP | Matched Domains | Non-Matched Domains`
  - Helps make informed decisions about blocking shared IPs

- **Additional Static IPs from File**: Extend blocklists with external threat intelligence
  - `additional_ips_file` option: path to file with static IP addresses
  - Supports comments (#) and empty lines
  - Automatic deduplication with database IPs
  - Applies IPv4/IPv6 filtering
  - Maximum 100,000 lines per file

### Security
- Enhanced configuration validation for new optional parameters
- File path validation (must be absolute and in `/app/config/`)
- Limit on additional IPs file size (100,000 lines)

### Documentation
- Updated [`web-api/EXPORT_LISTS.md`](web-api/EXPORT_LISTS.md) with v2.4.0 features
- Added 5 practical examples covering all new features
- Added troubleshooting guide
- Created production config examples in `deploy/production/config/`
- Added `threat-intel-ips.txt.example` and `corporate-manual-blocks.txt.example`
- Added `README-additional-ips.md` with usage instructions

### Technical Details
- New database method: `GetExcludedIPs(domainRegex, includeIPv4, includeIPv6)` with PostgreSQL CTEs
- New utility package: `internal/utils/ip_parser.go` with file parsing and validation
- Updated `GetExportList()` with IPv4/IPv6 filtering and shared IP exclusion using CTEs
- New handler: `ExportExcludedIPs()` for excluded IPs analysis
- PostgreSQL array parsing helper: `parsePostgreSQLArray()` for ARRAY_AGG results
- Fixed closure capture bug in export list route registration
- Comprehensive tests for IP parser (4 test functions)
- All 88+ tests passing

### Configuration Examples

**IPv4-only export (firewall without IPv6 support):**
```yaml
export_lists:
  - name: "Ad Blocklist IPv4"
    endpoint: "/export/ads-ipv4"
    domain_regex: "^(ads|adservice|tracking)\\."
    include_domains: true
    include_ipv4: true
    include_ipv6: false
```

**Safe blocking with shared IP exclusion:**
```yaml
export_lists:
  - name: "Tracking Blocklist Safe"
    endpoint: "/export/tracking"
    excluded_ips_endpoint: "/export/tracking-excluded"
    domain_regex: "^(tracking|telemetry)\\."
    include_domains: true
    exclude_shared_ips: true
```

**Extended blocklist with threat intelligence:**
```yaml
export_lists:
  - name: "Malware Comprehensive"
    endpoint: "/export/malware"
    domain_regex: "\\.(malware|virus|trojan)\\."
    include_domains: false
    include_ipv4: true
    include_ipv6: true
    exclude_shared_ips: true
    additional_ips_file: "/app/config/threat-intel-ips.txt"
```

### Backward Compatibility
All new parameters are optional with sensible defaults. Existing configurations work without changes.


### Added
- **Excel Export**: New functionality to export DNS statistics and domains to Excel (XLSX) format
  - Export DNS statistics with full filtering support (client IPs, subnets, dates, sorting)
  - Export domains with IP addresses in dual-sheet Excel files
  - Full Excel formatting: bold headers, freeze panes, auto-filters, optimized column widths
  - Date formatting: `yyyy-mm-dd hh:mm:ss`
  - Export buttons integrated into filter blocks on Stats and Domains pages

- **API Endpoints**:
  - `GET /api/stats/export` - Export DNS query statistics to Excel
  - `GET /api/domains/export` - Export domains with IPs to Excel (2 sheets)

- **Performance Optimization**:
  - New `GetDomainsWithIPs()` database method using bulk IP fetching
  - Prevents N+1 query problem when exporting domains with IPs
  - Single SQL query with IN clause for fetching all IPs

- **Safety Features**:
  - 100,000 record limit for exports
  - HTTP 413 error response when dataset exceeds limit
  - Clear error messages for users when export fails or dataset is too large

### Frontend
- Export to Excel buttons on Stats and Domains pages
- Loading indicators during export operations
- Automatic file download with proper filename extraction
- Error handling with user-friendly messages

### Backend
- New `internal/excel` package with `Exporter` type
- `ExportStats()` method: generates single-sheet Excel for DNS statistics
- `ExportDomains()` method: generates two-sheet Excel (Domains + IP Addresses)
- Comprehensive unit tests for Excel generation (12 test cases)

### Technical Details
- Added dependency: `github.com/xuri/excelize/v2 v2.10.0`
- Excel Statistics sheet columns: ID, Domain, Client IP, Record Type, Timestamp
- Excel Domains sheet columns: ID, Domain, First Seen, Resolution Count, Max Resolutions, Last Resolved
- Excel IP Addresses sheet columns: Domain, IP Address, Type, Resolved At
- All 88 existing tests still passing plus new Excel export tests

## [2.3.1] - 2025-12-23

### Fixed
- **Export Lists**: Fixed domain name formatting for pfSense compatibility
  - Removed trailing dots from FQDN format in export output
  - Example: `gecko16-normal-c-useast1a.tiktokv.com.` → `gecko16-normal-c-useast1a.tiktokv.com`
  - Ensures proper compatibility with pfSense firewall alias tables

### Added
- **Testing**: New test `TestExportList_RemoveTrailingDot` to verify dot removal
- **Testing**: Updated `TestExportList_Success` with FQDN format in mock data

### Technical Details
- Modified `web-api/internal/handlers/handlers.go:203` to strip trailing dots using `strings.TrimSuffix`
- All 88 tests passing with 85.4% handler coverage

## [2.3.0] - 2025-12-22

### Added
- **Export Lists for pfSense**: New functionality to export IP addresses and domains in plain text format
  - HTTP endpoints returning plain text (Content-Type: text/plain)
  - Filtering by regex for domain names (PostgreSQL regex syntax)
  - Configurable domain inclusion (domains + IPs or IPs only)
  - Support for multiple lists with different criteria
  - Automatic sorting: domains → IPv4 → IPv6
  - HTTP caching headers (Cache-Control: public, max-age=300)

- **Security Features**:
  - ReDoS protection with dangerous pattern detection: `(.*)*`, `(.+)+`, `(.*)+`, `(.+)*`
  - Regex length limit (200 characters)
  - Configuration validation at startup (duplicate detection, required fields)

- **Documentation**:
  - New `web-api/EXPORT_LISTS.md` with pfSense integration guide
  - New `.claude/DEVELOPMENT_WORKFLOW.md` for production deployment process
  - Configuration examples in dev and production configs

- **Testing**: 22 new tests added
  - `TestExportList_Success`, `TestExportList_IPsOnly`, `TestExportList_EmptyResults`
  - `TestExportList_DatabaseError`, `TestExportList_OnlyIPv4`
  - Validation tests: `TestValidateExportLists_*` (9 tests)
  - Config loading tests: `TestLoadConfig_*` (5 tests)
  - Database validation tests: `TestGetExportList_*` (8 tests)

### Technical Details
- New database method: `GetExportList(domainRegex string)`
- New HTTP handler: `ExportList(c *gin.Context, domainRegex string, includeDomains bool)`
- New configuration structure: `ExportListConfig` with validation
- Dynamic endpoint registration based on configuration
- Defensive programming: panic prevention, empty result logging

### Configuration
```yaml
export_lists:
  - name: "Example Domain List"
    endpoint: "/export/example"
    domain_regex: "^example\\.com$"
    include_domains: true
```

## [1.0.1] - 2025-12-17

### Changed
- **Improved error logging**: Now logs the raw message content when JSON parsing fails
  - Before: `Error parsing JSON: unexpected end of JSON input`
  - After: `Error parsing JSON: unexpected end of JSON input, raw message: "{\"incomplete\":"`
  - This helps debug malformed UDP packets and identify the source of invalid messages

### Technical Details
- Modified `internal/server/udp.go:77` to include raw message in error output
- Uses `%q` format specifier to properly escape special characters in log output
- Helps identify issues with client implementations sending malformed JSON

## [1.0.0] - 2025-12-15

### Added
- Initial release of DNS Collector
- UDP server for receiving domain names in JSON format
- SQLite database storage with two separate databases:
  - `domains.db`: stores domains and resolved IP addresses
  - `stats.db`: logs all incoming UDP requests
- Periodic DNS resolution task with configurable interval
- Worker pool for parallel DNS resolution (IPv4 and IPv6)
- Docker support with multi-stage build
- Comprehensive documentation (README, INSTALL, ARCHITECTURE, etc.)
- Testing tools (test_client.py, monitor.sh)
- Database analysis scripts (check_db.go, check_stats.go)

### Features
- Configurable resolution interval and worker count
- Maximum resolution count per domain (max_resolv)
- Graceful shutdown with signal handling
- Health check support in Docker
- Resource limits in docker-compose
- Log rotation configuration
- IPv4 and IPv6 DNS resolution
- Unique constraint on (domain_id, ip) in ip table
- ON CONFLICT DO UPDATE pattern for IP insertion
