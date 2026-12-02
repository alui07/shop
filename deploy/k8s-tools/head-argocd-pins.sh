#!/bin/bash
# Usage: head-argocd-pins.sh HEAD_VERSIONS_MK BASE_VERSIONS_MK
# Reads the four Argo CD pins from a pull request head's versions.mk as data (no make evaluation) and validates them with bash regexes.
# Refuses a lower chart or image version than the base's. Prints NAME=value lines on stdout and, when PINS_TABLE_FILE is set, a markdown table (base to head) there.
set -euo pipefail

[ "$#" -eq 2 ] || { echo "usage: $0 HEAD_VERSIONS_MK BASE_VERSIONS_MK" >&2; exit 2; }
head_file=$1
base_file=$2

tag_re='[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}'
digest_re='[0-9a-f]{64}'
names=(ARGOCD_CHART_VERSION ARGOCD_CHART_SHA256 ARGOCD_IMAGE ARGOCD_REDIS_IMAGE)

fail() { echo "::error::$*" >&2; exit 1; }

# Prints the value of the single `NAME := value` line, failing on zero or several such lines or any other non-comment assignment of the name.
pin_value() {
  local file=$1 name=$2 assignments
  assignments=$(grep -E "^${name} := " "$file" || true)
  [ -n "$assignments" ] || fail "$file has no '$name := value' line"
  [ "$(printf '%s\n' "$assignments" | wc -l)" -eq 1 ] || fail "$file has more than one '$name := value' line"
  if grep -vE "^(#|${name} := )" "$file" | grep -E "(^|[^A-Za-z0-9_])${name}[[:space:]]*(:|\?|\+|!)?=" | grep -q .; then
    fail "$file assigns $name in a form other than 'NAME := value'"
  fi
  printf '%s\n' "${assignments#"$name := "}"
}

validate() { # validate LABEL NAME VALUE REPO
  local label=$1 name=$2 value=$3 repo=$4
  case $name in
    ARGOCD_CHART_VERSION) [[ $value =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "$label $name is not X.Y.Z" ;;
    ARGOCD_CHART_SHA256) [[ $value =~ ^$digest_re$ ]] || fail "$label $name is not a sha256 hex string" ;;
    *) [[ $value == "$repo":* && ${value#"$repo":} =~ ^${tag_re}@sha256:${digest_re}$ ]] || fail "$label $name is not $repo:<tag>@sha256:<64 hex>" ;;
  esac
}

image_version() { # prints X.Y.Z of a vX.Y.Z tag, failing on anything else
  local tag=${1#*:}
  tag=${tag%%@*}
  [[ $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]] || return 1
  printf '%s\n' "${BASH_REMATCH[1]}"
}

not_lower() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" = "$2" ]; } # not_lower HEAD BASE

declare -A head_values base_values
for name in "${names[@]}"; do
  base_values[$name]=$(pin_value "$base_file" "$name")
  head_values[$name]=$(pin_value "$head_file" "$name")
  repo=
  case $name in ARGOCD_IMAGE | ARGOCD_REDIS_IMAGE) repo=${base_values[$name]%%:*} ;; esac
  validate base "$name" "${base_values[$name]}" "$repo"
  validate head "$name" "${head_values[$name]}" "$repo"
done

not_lower "${head_values[ARGOCD_CHART_VERSION]}" "${base_values[ARGOCD_CHART_VERSION]}" ||
  fail "head ARGOCD_CHART_VERSION ${head_values[ARGOCD_CHART_VERSION]} is lower than the base's ${base_values[ARGOCD_CHART_VERSION]} (a rollback needs an owner override)"
head_image_version=$(image_version "${head_values[ARGOCD_IMAGE]}") || fail "head ARGOCD_IMAGE tag is not a vX.Y.Z version"
base_image_version=$(image_version "${base_values[ARGOCD_IMAGE]}") || fail "base ARGOCD_IMAGE tag is not a vX.Y.Z version"
not_lower "$head_image_version" "$base_image_version" ||
  fail "head ARGOCD_IMAGE version $head_image_version is lower than the base's $base_image_version (a rollback needs an owner override)"

if [ -n "${PINS_TABLE_FILE:-}" ]; then
  {
    echo "### Argo CD pins: base to head"
    echo
    echo "| Pin | Base | Head |"
    echo "|---|---|---|"
    for name in "${names[@]}"; do
      echo "| \`$name\` | \`${base_values[$name]}\` | \`${head_values[$name]}\` |"
    done
  } > "$PINS_TABLE_FILE"
fi
for name in "${names[@]}"; do
  printf '%s=%s\n' "$name" "${head_values[$name]}"
done
