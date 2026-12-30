#!/usr/bin/env bash
# 在本机临时 PostgreSQL + PostgREST 上验证云端 SQL 与 App 同步代码，不碰真实云端。
# 用法：PG_BIN=/usr/lib/postgresql/16/bin POSTGREST=/path/to/postgrest cloudbase/test_local.sh
# 需要：PostgreSQL、PostgREST、flutter 在 PATH 中。root 下会改用 postgres 用户跑数据库。
set -euo pipefail
cd "$(dirname "$0")/.."
PG_BIN=${PG_BIN:-/usr/lib/postgresql/16/bin}
POSTGREST=${POSTGREST:-postgrest}
work=$(mktemp -d)
as_pg() { if [ "$(id -u)" = 0 ]; then runuser -u postgres -- "$@"; else "$@"; fi; }
[ "$(id -u)" = 0 ] && chown postgres "$work"
pids=()
cleanup() {
  kill "${pids[@]}" 2>/dev/null || true
  as_pg "$PG_BIN/pg_ctl" -D "$work/data" -m immediate stop >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

as_pg "$PG_BIN/initdb" -D "$work/data" -U postgres -A trust >/dev/null
as_pg "$PG_BIN/pg_ctl" -D "$work/data" -w -l "$work/pg.log" \
  -o "-p 54329 -k $work -c listen_addresses=" start >/dev/null
sql() { psql -q -v ON_ERROR_STOP=1 -h "$work" -p 54329 -U postgres "$@"; }

sql -c "CREATE ROLE anon; CREATE ROLE authenticated;"
for db in open hard; do
  sql -c "CREATE DATABASE $db"
  # 模拟平台自带的 auth.uid()：读 JWT 的 sub。
  sql -d $db -c "CREATE SCHEMA auth; GRANT USAGE ON SCHEMA auth TO anon, authenticated;
    CREATE FUNCTION auth.uid() RETURNS text LANGUAGE sql STABLE AS
    \$\$ SELECT nullif(current_setting('request.jwt.claims', true), '')::json->>'sub' \$\$;"
  for f in cloudbase/migrations/2026101*.sql cloudbase/migrations/2026100*.sql; do
    sql -d $db -f "$f"
  done 2>/dev/null
done
hard=cloudbase/migrations/20261230000000_harden_rls.sql
rollback=cloudbase/migrations/rollback_harden_rls.sql
# 加固 → 重复执行 → 回滚 → 再加固，都必须成功。
for f in $hard $hard $rollback $hard; do sql -d hard -f "$f" 2>/dev/null; done
echo "SQL 执行通过（含重复执行与回滚）"

port=3100
for db in open hard; do
  port=$((port + 1))
  PGRST_DB_URI="postgresql://postgres@/$db?host=$work&port=54329" \
  PGRST_DB_ANON_ROLE=anon PGRST_DB_SCHEMAS=public PGRST_SERVER_PORT=$port \
  PGRST_JWT_SECRET=0123456789abcdef0123456789abcdef \
    "$POSTGREST" >"$work/$db.log" 2>&1 &
  pids+=($!)
done
for p in 3101 3102; do
  for _ in $(seq 50); do curl -sf --noproxy 127.0.0.1 "http://127.0.0.1:$p/" >/dev/null && break; sleep 0.2; done
done

t=test/cb_family_sync_test.dart
export NO_PROXY=127.0.0.1 no_proxy=127.0.0.1
CHONGJI_PGRST_URL=http://127.0.0.1:3101 CHONGJI_HARDENED=0 \
  flutter test --no-pub "$t" -r expanded >"$work/open.txt" 2>&1 & a=$!
CHONGJI_PGRST_URL=http://127.0.0.1:3102 \
  flutter test --no-pub "$t" -r expanded >"$work/hard.txt" 2>&1 & b=$!
rc=0; wait $a || rc=1; wait $b || rc=1
echo "== 未加固（兼容路径）"; cat "$work/open.txt"
echo "== 已加固"; cat "$work/hard.txt"
exit $rc
