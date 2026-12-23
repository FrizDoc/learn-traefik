#!/usr/bin/env bash
set -euo pipefail

failures=0

request() {
  local url=$1
  shift
  curl --silent --max-time 10 --resolve '*:80:127.0.0.1' "$@" "http://$url"
}

status() {
  request "$@" --output /dev/null --write-out '%{http_code}' || true
}

pass() {
  echo "PASS  $1"
}

fail() {
  echo "FAIL  $1"
  failures=$((failures + 1))
}

expect_status() {
  local name=$1 expected=$2 url=$3 actual
  shift 3
  for _ in $(seq 45); do
    actual=$(status "$url" "$@")
    if [[ $actual == "$expected" ]]; then
      pass "$name"
      return
    fi
    sleep 1
  done
  fail "$name (expected $expected, got $actual)"
}

expect_equal() {
  if [[ $2 == "$3" ]]; then
    pass "$1"
  else
    fail "$1 (expected $2, got $3)"
  fi
}

field() {
  sed -nE "s|.*<th>$1</th><td>([^<]*)</td>.*|\1|p"
}

count_values() {
  local url=$1 name=$2 requests=$3
  shift 3
  for _ in $(seq "$requests"); do
    request "$url" "$@" | field "$name"
  done | sort -u | wc -l
}

test_basic() {
  expect_status "App One responds" 200 app-one.localhost
  expect_status "App Two responds" 200 app-two.localhost
  expect_status "Dashboard responds" 200 dashboard.localhost/dashboard/
  expect_status "Unknown host is rejected" 404 unknown.localhost
}

test_traffic() {
  local cookies v2
  expect_status "Canary responds" 200 canary.localhost
  sleep 6
  expect_equal "App One uses 3 copies" 3 "$(count_values app-one.localhost Container 12)"
  expect_equal "App Two uses 2 copies without a cookie" 2 "$(count_values app-two.localhost Container 12)"
  cookies=$(mktemp)
  request app-two.localhost --cookie-jar "$cookies" --output /dev/null
  expect_equal "Sticky cookie keeps one copy" 1 "$(count_values app-two.localhost Container 12 --cookie "$cookies")"
  rm -f "$cookies"
  v2=$(for _ in $(seq 50); do request canary.localhost | field Version; done | grep -c v2 || true)
  if ((v2 >= 3 && v2 <= 7)); then
    pass "Canary sends about 10% to v2 ($v2 of 50)"
  else
    fail "Canary sends about 10% to v2 ($v2 of 50)"
  fi
}

test_security() {
  local limited
  expect_status "Health endpoint allows private networks" 200 app-one.localhost/health
  expect_equal "Security headers are set" 3 \
    "$(request app-one.localhost --head | grep -ciE '^(x-content-type-options|x-frame-options|referrer-policy):')"
  limited=$(seq 600 | xargs -P 30 -I{} curl --silent --max-time 10 --resolve '*:80:127.0.0.1' \
    --output /dev/null --write-out '%{http_code}\n' http://app-two.localhost | grep -c 429 || true)
  if ((limited > 0)); then
    pass "Rate limit rejects a burst ($limited of 600)"
  else
    fail "Rate limit rejects a burst"
  fi
}

test_monitoring() {
  local query health=0
  expect_status "Grafana responds" 200 grafana.localhost/api/health
  query='grafana.localhost/api/datasources/proxy/uid/prometheus/api/v1/query'
  for _ in $(seq 30); do
    if request "$query" --user "admin:${GRAFANA_PASSWORD:-admin}" --get \
      --data-urlencode 'query=sum(traefik_entrypoint_requests_total{entrypoint="web"}) > 0' | grep -q '"value"'; then
      health=1
      break
    fi
    sleep 1
  done
  expect_equal "Prometheus collects Traefik metrics" 1 "$health"
  expect_status "Traefik dashboard is provisioned in Grafana" 200 grafana.localhost/api/dashboards/uid/traefik \
    --user "admin:${GRAFANA_PASSWORD:-admin}"
}

test_notes() {
  local cookies login_url note
  cookies=$(mktemp)
  note="smoke test $(date +%s)"
  expect_status "Login service responds" 200 auth.localhost/.well-known/openid-configuration
  expect_status "Notes page requires a login" 302 notes.localhost
  expect_status "Notes API requires a login" 401 notes.localhost/api/notes
  expect_status "Notes API ignores a forged user header" 401 notes.localhost/api/notes \
    --header 'X-Auth-Request-Email: demo@example.com'
  login_url=$(request notes.localhost --location --cookie "$cookies" --cookie-jar "$cookies" \
    --output /dev/null --write-out '%{url_effective}')
  expect_equal "Demo user can log in and returns to the app" http://notes.localhost/ \
    "$(request "${login_url#http://}" --location --cookie "$cookies" --cookie-jar "$cookies" \
      --data-urlencode login=demo@example.com --data-urlencode password=password \
      --output /dev/null --write-out '%{url_effective}')"
  expect_status "Logged-in user can add a note" 201 notes.localhost/api/notes --cookie "$cookies" \
    --json "{\"text\":\"$note\"}"
  expect_equal "Note is saved for the logged-in user" 1 \
    "$(request notes.localhost/api/notes --cookie "$cookies" | grep -F '"user":"demo@example.com"' | grep -cF "$note")"
  rm -f "$cookies"
}

run() {
  if ! declare -F "test_$1" >/dev/null; then
    echo "Unknown setup: $1" >&2
    exit 2
  fi
  echo "== $1"
  "test_$1"
}

for setup in "${@:-basic}"; do
  run "$setup"
done

if ((failures > 0)); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "All checks passed"
