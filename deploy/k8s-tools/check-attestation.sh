#!/bin/sh
# Checks the attestations `cosign verify-attestation` printed (one DSSE envelope per line) on stdin (plan A6.2). Run in the k8s-tools container.
#   check-attestation.sh provenance|sbom REPOSITORY_NAME DIGEST COMMIT
# Every attestation must name exactly the image (repository and digest); a provenance must also record COMMIT on main of alui07/shop.
set -eu
. "$(dirname "$0")/overlay-lib.sh"

kind=${1:?provenance|sbom}
name=${2:?repository name}
digest=${3:?digest}
commit=${4:?commit}
is_digest "$digest" || fail "bad digest"
is_commit "$commit" || fail "bad commit"

case "$kind" in
  provenance) predicate_type=https://slsa.dev/provenance/v1 ;;
  sbom) predicate_type=https://spdx.dev/Document/v2.3 ;;
  *) fail "unknown kind $kind" ;;
esac

problems=$(jq -r -s --arg kind "$kind" --arg predicate_type "$predicate_type" --arg name "$name" --arg hex "${digest#sha256:}" --arg commit "$commit" '
  def statement: .payload | @base64d | fromjson;
  if length == 0 then "no attestation was returned"
  else .[] | statement as $s
    | (if $s.predicateType != $predicate_type then "predicateType is " + ($s.predicateType | tostring) + ", want " + $predicate_type else empty end),
      (if ($s.subject | length) != 1 then "want exactly one subject" else empty end),
      (if ($s.subject | length) == 1 and $s.subject[0].name != $name then "subject name is " + ($s.subject[0].name | tostring) + ", want " + $name else empty end),
      (if ($s.subject | length) == 1 and $s.subject[0].digest.sha256 != $hex then "subject digest differs from the image digest" else empty end),
      (if $kind == "provenance" then
         ($s.predicate.buildDefinition.resolvedDependencies[0] // {}) as $source
         | (if $source.digest.gitCommit != $commit then "provenance gitCommit is not " + $commit else empty end),
           (if $source.uri != "git+https://github.com/alui07/shop@refs/heads/main" then "provenance source is not git+https://github.com/alui07/shop@refs/heads/main" else empty end)
       else empty end)
  end') || fail "the attestation output is not JSON in the expected shape"

if [ -n "$problems" ]; then
  printf '%s\n' "$problems" | sed 's/^/error: /' >&2
  exit 1
fi
echo "$kind attestation matches $name@$digest"
