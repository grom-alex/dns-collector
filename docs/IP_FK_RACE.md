# IP FK race: анализ и исправление

## Симптом

После 2.9.4 в журнале dns-collector накопилось **63** ошибки:

```text
Error upserting ipv4 for <domain>: failed to insert IPs:
pq: insert or update on table "ip" violates foreign key constraint "ip_domain_id_fkey"
```

17 из них — **1 декабря 2026, 14:08:01–14:08:06 UTC**, сразу после планового cleanup.

## Корреляция с cleanup

```text
14:08:00.912  Domain cleanup: deleted 308 domains and 5012 associated IPs
14:08:01.115  Error upserting ipv4 for rr4---sn-4g5edns7.gvt1.com.
...
14:08:06.168  Error upserting ipv4 for ru-wum.aliexpress.com.
```

Cleanup работает раз в час; resolver — параллельно. Между выборкой домена и записью IP cleanup может удалить домен (TTL 14 дней по `last_seen`). После этого `INSERT INTO ip` падает по FK.

## Причина

`UpsertIPs` вставлял IP по сохранённому `domain_id` без проверки, что домен ещё существует:

```sql
INSERT INTO ip (domain_id, ip, type, time)
SELECT $1, unnest($2::text[]), $3, $4::timestamp
ON CONFLICT (domain_id, ip) DO NOTHING;
```

Это не единичная ошибка старта: 63 случая за время работы 2.9.4, 17 — после удаления 308 доменов.

## Исправление (2.9.5)

Вставка теперь идёт только при существующем домене:

```sql
INSERT INTO ip (domain_id, ip, type, time)
SELECT d.id, unnest($2::text[]), $3, $4::timestamp
FROM domain d
WHERE d.id = $1
ON CONFLICT (domain_id, ip) DO NOTHING;
```

Если домен уже удалён — вставляется 0 строк, транзакция завершается успешно, ошибки FK нет. Последующий `UPDATE ip` также обновляет 0 строк.

## Проверено

- На production в транзакции с `ROLLBACK`:
  - несуществующий `domain_id` → `INSERT 0 0`, без ошибки;
  - существующий → `INSERT 0 1`.
- `go test` collector/web-api — зелёные.

## Остаточный эффект

Resolver всё ещё может потратить lookup на домен, удалённый cleanup. Это не ошибка записи; следующий цикл такой домен уже не выберет. Если понадобится, можно отдельно добавить координацию cleanup/resolver, но для корректности записи достаточно текущего guard.
