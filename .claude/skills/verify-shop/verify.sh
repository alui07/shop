#!/usr/bin/env bash
# Runs an isolated copy of the e2e compose stack (built images, fresh databases, no host ports)
# and drives it with Playwright journeys. Usage: see SKILL.md or `verify.sh help`.
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SKILL_DIR/../../.." && pwd)"
PROJECT="${VERIFY_PROJECT:-shop-verify}"
SECRETS_FILE="$REPO/.cache/secrets/shop.env"
EVIDENCE_ROOT="$REPO/build/verify"

case "$PROJECT" in
  shop-e2e | shop) echo "VERIFY_PROJECT=$PROJECT belongs to make e2e or make dev; pick another name" >&2; exit 2 ;;
esac

docker_cmd() {
  if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "$(printf '%q ' docker "$@")"; fi
}

# Image pins come from deploy/versions.mk (versions-lint keeps it to `NAME := value` lines).
export_pins() {
  while IFS='=' read -r name value; do export "$name=$value"; done < <(
    sed -nE 's/^([A-Z0-9_]+) := (.*)$/\1=\2/p' "$REPO/deploy/versions.mk"
  )
  export API_IMAGE=shop/api:dev WEB_IMAGE=shop/web:dev KEYCLOAK_DEV_IMAGE=shop/keycloak:dev
  export HOST_UID HOST_GID
  HOST_UID="$(id -u)" HOST_GID="$(id -g)"
}

compose() {
  docker_cmd compose --env-file "$SECRETS_FILE" -p "$PROJECT" -f "$REPO/tests/e2e/compose.yaml" "$@"
}

require_images() {
  local missing=()
  for image in "$API_IMAGE" "$WEB_IMAGE" "$KEYCLOAK_DEV_IMAGE"; do
    docker_cmd image inspect "$image" >/dev/null 2>&1 || missing+=("$image")
  done
  if ((${#missing[@]})); then
    echo "missing images: ${missing[*]}; run: make build" >&2
    exit 1
  fi
}

cmd_up() {
  make -C "$REPO" -s secrets
  require_images
  [ -d "$REPO/tests/e2e/node_modules/@playwright/test" ] || make -C "$REPO" e2e-deps
  mkdir -p "$REPO/build/reports/e2e" "$REPO/.cache/home"
  echo "starting $PROJECT (Keycloak takes 1-2 min to import the realm)"
  compose up -d --wait --wait-timeout 240
  cmd_doctor
}

gateway_get() {
  compose exec -T gateway wget -q -O - "$1"
}

cmd_doctor() {
  local ok=1
  docker_cmd info >/dev/null 2>&1 || { echo "FAIL docker daemon unreachable (is Docker Desktop running?)"; exit 1; }
  echo "project: $PROJECT"
  compose ps --format '{{.Service}}\t{{.State}}\t{{.Health}}' | sort | sed 's/^/  /'
  if ! compose ps --status running --services 2>/dev/null | grep -qx gateway; then
    echo "FAIL gateway not running: run verify.sh up"; exit 1
  fi
  local status products realm
  status="$(gateway_get http://127.0.0.1:8080/api/status 2>/dev/null)" || { echo "FAIL /api/status"; ok=0; }
  [ -n "${status:-}" ] && echo "  api status: $status"
  products="$(gateway_get 'http://127.0.0.1:8080/api/products?size=1' 2>/dev/null)" || products=""
  if grep -q '"totalItems":[1-9]' <<<"$products"; then echo "  seed: catalog has products"; else echo "FAIL seed: no products"; ok=0; fi
  realm="$(gateway_get http://127.0.0.1:8089/realms/shop/.well-known/openid-configuration 2>/dev/null)" || realm=""
  if grep -q '"issuer":"http://localhost:8089/realms/shop"' <<<"$realm"; then echo "  keycloak: realm shop served"; else echo "FAIL keycloak realm"; ok=0; fi
  for image in "$API_IMAGE" "$WEB_IMAGE"; do
    echo "  $image built $(docker_cmd image inspect -f '{{.Created}}' "$image" | cut -c1-19)"
  done
  local newest
  newest="$(git -C "$REPO" log -1 --format=%cI -- services/api apps/web 2>/dev/null | cut -c1-19)"
  echo "  last commit touching services/api or apps/web: $newest (uncommitted edits need make build too)"
  ((ok)) && echo "OK $PROJECT is ready to drive" || exit 1
}

cmd_run() {
  local script="${1:?usage: verify.sh run <journey.cjs> [name]}"
  [ -f "$script" ] || script="$SKILL_DIR/drive/$script"
  [ -f "$script" ] || { echo "no journey $1" >&2; exit 2; }
  script="$(cd "$(dirname "$script")" && pwd)/$(basename "$script")"
  local name="${2:-$(basename "$script" .cjs)}"
  local run_dir
  run_dir="$EVIDENCE_ROOT/$(date -u +%Y%m%dT%H%M%SZ)-$name"
  mkdir -p "$run_dir"
  local s=0
  compose --profile runner run --rm -T --no-deps \
    -v "$SKILL_DIR/drive:/drive:ro" \
    -v "$(dirname "$script"):/work:ro" \
    -v "$run_dir:/evidence" \
    -e NODE_PATH=/e2e/node_modules \
    -e EVIDENCE_DIR=/evidence \
    e2e node "/work/$(basename "$script")" || s=$?
  compose exec -T postgres psql -U shop -d shop -At -F ' | ' -c \
    "SELECT id, email, status, total_minor, created_at, paid_at FROM orders ORDER BY created_at DESC LIMIT 5" \
    >"$run_dir/db-latest-orders.txt" 2>&1 || true
  echo "evidence: $run_dir"
  return "$s"
}

cmd_psql() {
  compose exec -T postgres psql -U shop -d shop -c "${1:?usage: verify.sh psql '<sql>'}"
}

cmd_logs() {
  compose logs --no-color --tail="${1:-200}" ${2:+"$2"}
}

cmd_down() {
  compose --profile runner down --volumes --remove-orphans
  echo "removed $PROJECT; evidence kept in $EVIDENCE_ROOT"
}

export_pins
case "${1:-help}" in
  up) cmd_up ;;
  doctor) cmd_doctor ;;
  run) shift; cmd_run "$@" ;;
  psql) shift; cmd_psql "$@" ;;
  logs) shift; cmd_logs "$@" ;;
  down) cmd_down ;;
  *) sed -n '/^## Helpers/,/^## /p' "$SKILL_DIR/SKILL.md" | sed '$d' ;;
esac
