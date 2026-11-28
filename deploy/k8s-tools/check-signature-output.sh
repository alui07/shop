#!/bin/sh
# Reads `cosign verify --output json` on stdin (plan A6.1, C6-21). Run in the k8s-tools container.
#   check-signature-output.sh COMMIT DIGEST
# cosign 3 also lists attestations signed by the same identity as "verified", so an image with only an attestation passes `cosign verify`:
# this requires an entry of the signature type for DIGEST. A certificate extension naming another workflow commit than COMMIT fails; cosign
# already enforces that through --certificate-github-workflow-sha, this reads the same extension from the printed fields.
set -eu
. "$(dirname "$0")/overlay-lib.sh"

commit=${1:?commit}
digest=${2:?digest}
is_commit "$commit" || fail "bad commit"
is_digest "$digest" || fail "bad digest"
input=$(cat)

signed=$(printf '%s\n' "$input" | jq -r --arg digest "$digest" \
  '[.[] | select(.critical.type == "https://sigstore.dev/cosign/sign/v1" and .critical.image."docker-manifest-digest" == $digest)] | length') \
  || fail "the signature output is not JSON in the expected shape"
[ "$signed" -ge 1 ] || fail "no cosign signature for $digest (only attestations, or none)"

shas=$(printf '%s\n' "$input" | jq -r '.[] | .optional.githubWorkflowSha // empty')
if [ -z "$shas" ]; then
  echo "note: cosign printed no githubWorkflowSha; the commit is enforced by --certificate-github-workflow-sha" >&2
  exit 0
fi
printf '%s\n' "$shas" | while read -r sha; do
  [ "$sha" = "$commit" ] || fail "certificate workflow sha $sha is not $commit"
done
echo "signature for $digest present; certificate workflow sha is $commit"
