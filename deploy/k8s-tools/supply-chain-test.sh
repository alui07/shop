#!/bin/bash
# Offline tests of the bump, resolve and check scripts against a fixture git repository built under $TEST_DIR, and of publish-images.sh,
# publish-index.sh and verify-images.sh against a fake registry. Every negative case must fail with its own message, so it cannot pass for the wrong reason.
set -euo pipefail
. "$(dirname "$0")/host-lib.sh"

mkdir -p build
TEST_DIR=$(mktemp -d build/supply-chain-test.XXXXXX)
trap 'rm -rf "$TEST_DIR"' EXIT
here=$(cd "$(dirname "$0")" && pwd)
repo="$PWD/$TEST_DIR/repo"
rm -rf "$repo"
mkdir -p "$repo"

# In-container runner: the fixture repository at /work (writable), the scripts at /tools.
run() {
  docker run --rm --pull=never -i --network none --user "$HOST_UID:$HOST_GID" -e HOME=/tmp -e MAIN_REF=main \
    -v "$repo:/work" -v "$here:/tools:ro" -w /work "$K8S_TOOLS_IMAGE" "$@"
}

passed=0
expect_ok() {
  local label=$1 out
  shift
  out=$("$@" 2>&1) || { echo "FAIL $label: expected success, got:" >&2; echo "$out" >&2; exit 1; }
  echo "ok   $label"
  passed=$((passed + 1))
}
expect_fail() {
  local label=$1 want=$2 out
  shift 2
  if out=$("$@" 2>&1); then echo "FAIL $label: expected a failure" >&2; exit 1; fi
  printf '%s\n' "$out" | grep -qF -- "$want" || { echo "FAIL $label: failed, but not with '$want':" >&2; echo "$out" >&2; exit 1; }
  echo "ok   $label (fails: $want)"
  passed=$((passed + 1))
}

zeros64=$(printf '0%.0s' $(seq 64))
D1=sha256:$(printf 'a%.0s' $(seq 64))
D2=sha256:$(printf 'b%.0s' $(seq 64))
D3=sha256:$(printf 'c%.0s' $(seq 64))
N1=sha256:$(printf 'd%.0s' $(seq 64))
N2=sha256:$(printf 'e%.0s' $(seq 64))
N3=sha256:$(printf 'f%.0s' $(seq 64))
Z=sha256:$zeros64
ZC=$(printf '0%.0s' $(seq 40))

# Fixture history: main has C1 <- C2; branch side has S off C1.
run sh -c '
  git init -q -b main . &&
  git -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m c1 && git rev-parse HEAD > c1 &&
  git -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m c2 && git rev-parse HEAD > c2 &&
  git checkout -q -b side HEAD~1 &&
  git -c user.name=t -c user.email=t@example.test commit -q --allow-empty -m side && git rev-parse HEAD > side &&
  git checkout -q main'
C1=$(cat "$repo/c1"); C2=$(cat "$repo/c2"); SIDE=$(cat "$repo/side")

# overlay FILE HEADER_LINES... -- API WEB KEYCLOAK
overlay() {
  local file=$1 api=$2 web=$3 kc=$4
  shift 4
  { for line in "$@"; do printf '%s\n' "$line"; done
    sed -e "s/@API@/$api/" -e "s/@WEB@/$web/" -e "s/@KEYCLOAK@/$kc/" "$here/testdata/overlay-body.tmpl.yaml"; } > "$repo/$file"
}
envfile() { printf 'API_DIGEST=%s\nWEB_DIGEST=%s\nKEYCLOAK_DIGEST=%s\nSOURCE_COMMIT=%s\n' "$2" "$3" "$4" "$5" > "$repo/$1"; }
bump() { run sh /tools/bump-gitops-digests.sh /work/target.yaml /work/new.env; }
resolve() { run sh /tools/resolve-digests.sh overlay "/work/$1" ${2:+"/work/$2"}; }

echo "== bump-gitops-digests.sh"
overlay target.yaml $D1 $D2 $D3 "# source-commit: $C1"
cp "$repo/target.yaml" "$repo/before.yaml"
envfile new.env $N1 $N2 $N3 "$C2"
expect_ok "bump to a descendant commit" bump
expect_ok "bump result has the digests and commit" bash -c "
  grep -qx '# source-commit: $C2' '$repo/target.yaml' && grep -qx '    digest: $N1' '$repo/target.yaml' && grep -qx '    digest: $N3' '$repo/target.yaml'"
expect_ok "bump changed only owned lines" bash -c "
  ! diff '$repo/before.yaml' '$repo/target.yaml' | grep '^[<>]' | grep -Evq '^[<>] (# source-commit: |    digest: sha256:)'"
cp "$repo/target.yaml" "$repo/after-first.yaml"
expect_ok "second identical bump is a no-op" bump
cmp "$repo/target.yaml" "$repo/after-first.yaml"
overlay target.yaml $D1 $D2 $D3 "# source-commit: $C2" "# rollback-to: $C2"
envfile new.env $N1 $N2 $N3 "$C2"
expect_ok "bump drops a stale rollback-to" bump
expect_ok "rollback-to is gone" bash -c "! grep -q rollback-to '$repo/target.yaml'"

overlay target.yaml $D1 $D2 $D3 "# source-commit: $C2"
envfile new.env $N1 $N2 $N3 "$C1"
expect_fail "stale bump (ancestor of current)" "stale bump" bump
# CI bumps a copy of main's current overlay (build/publish/main-overlay.yaml), so a re-run of an older run is refused although its own overlay is older.
mkdir -p "$repo/build/publish"
overlay build/publish/main-overlay.yaml $D1 $D2 $D3 "# source-commit: $C2"
envfile new.env $N1 $N2 $N3 "$C1"
expect_fail "stale SOURCE_COMMIT older than main's current overlay" "stale bump" run sh /tools/bump-gitops-digests.sh /work/build/publish/main-overlay.yaml /work/new.env
overlay build/publish/main-overlay.yaml $D1 $D2 $D3 "# source-commit: $C1"
expect_ok "the same older SOURCE_COMMIT against an overlay recording an older commit" run sh /tools/bump-gitops-digests.sh /work/build/publish/main-overlay.yaml /work/new.env
envfile new.env $N1 $N2 $N3 "$SIDE"
expect_fail "bump to a non-descendant" "stale bump" bump
envfile new.env $N1 $N2 $N3 "$ZC"
expect_fail "all-zero SOURCE_COMMIT" "SOURCE_COMMIT is all zeros" bump
envfile new.env $N1 $N2 $N3 "${C2:0:39}"
expect_fail "short SOURCE_COMMIT" "SOURCE_COMMIT is not 40 lowercase hex" bump
envfile new.env "sha256:${zeros64:0:63}" $N2 $N3 "$C2"
expect_fail "short digest" "is not sha256: plus 64 lowercase hex" bump
envfile new.env "sha256:$(printf 'A%.0s' $(seq 64))" $N2 $N3 "$C2"
expect_fail "uppercase digest" "is not sha256: plus 64 lowercase hex" bump
envfile new.env "${N1#sha256:}" $N2 $N3 "$C2"
expect_fail "digest without prefix" "is not sha256: plus 64 lowercase hex" bump
printf 'API_DIGEST=%s\nWEB_DIGEST=%s\nSOURCE_COMMIT=%s\n' $N1 $N2 "$C2" > "$repo/new.env"
expect_fail "missing KEYCLOAK_DIGEST" "KEYCLOAK_DIGEST must be set exactly once" bump
envfile new.env $N1 $N2 $N3 "$C2"
for variant in \
  "wrong registry|s#ghcr.io/alui07/shop/web#ghcr.io/evil/shop/web#|newName must be" \
  "wrong name|s#ghcr.io/alui07/shop/keycloak#ghcr.io/alui07/shop/kc#|newName must be" \
  "newTag on a shop entry|/digest: $D1/i\\    newTag: dev|unexpected key" \
  "swapped order|s/shop-api/shop-tmp/;s/shop-web/shop-api/;s/shop-tmp/shop-web/|must be api, web, keycloak" \
  "digest not hex|s/$D2/sha256:xyz/|digest must be sha256" ; do
  label=${variant%%|*}; rest=${variant#*|}; script=${rest%%|*}; want=${rest#*|}
  overlay target.yaml $D1 $D2 $D3 "# source-commit: $C1"
  sed -i "$script" "$repo/target.yaml"
  expect_fail "shape: $label" "$want" bump
done
overlay target.yaml $D1 $D2 $D3
expect_fail "missing source-commit" "'# source-commit:' is missing" bump
overlay target.yaml $D1 $D2 $D3 "# source-commit: $C1" "# source-commit: $C1"
expect_fail "duplicate source-commit" "appears more than once" bump
overlay target.yaml $D1 $D2 $D3 "# bootstrap" "# source-commit: $C1"
expect_fail "bootstrap marker now rejected" "bootstrap marker no longer allowed" bump
overlay target.yaml $Z $Z $Z "# source-commit: $C1"
expect_fail "zero digest now rejected" "zero digest no longer allowed" bump
overlay target.yaml $D1 $D2 $D3 "# source-commit: $ZC"
expect_fail "zero source-commit in the target now rejected" "zero source-commit no longer allowed" bump

echo "== publish-needed.sh"
repo_main=$repo
repo=$PWD/$TEST_DIR/repo-needed
rm -rf "$repo"
mkdir -p "$repo/deploy/k8s/overlays/gitops" "$repo/src"
git_in_repo() { run sh -c "git -c user.name=t -c user.email=t@example.test $*"; }
run sh -c 'git init -q -b main .'
printf 'code\n' > "$repo/src/a.txt"
git_in_repo "add src && git -c user.name=t -c user.email=t@example.test commit -q -m code && git rev-parse HEAD > k"
K=$(cat "$repo/k")
overlay deploy/k8s/overlays/gitops/kustomization.yaml $D1 $D2 $D3 "# source-commit: $K"
git_in_repo "add deploy && git -c user.name=t -c user.email=t@example.test commit -q -m overlay"
needed() { run sh /tools/publish-needed.sh deploy/k8s/overlays/gitops/kustomization.yaml 2> /dev/null; }
[ "$(needed)" = false ] || { echo "FAIL publish-needed: an overlay-only change must not need a publish" >&2; exit 1; }
echo "ok   overlay-only change: publish not needed"; passed=$((passed + 1))
commit_in_needed() { git_in_repo "add -A && git -c user.name=t -c user.email=t@example.test commit -q -m $1"; }
echo k >> "$repo/.git/info/exclude"
mkdir -p "$repo/deploy/k8s/overlays/public"
overlay deploy/k8s/overlays/public/kustomization.yaml $D1 $D2 $D3 "# source-commit: $K"
commit_in_needed public
[ "$(needed)" = false ] || { echo "FAIL publish-needed: a change of both overlays must not need a publish" >&2; exit 1; }
echo "ok   gitops and public overlay change: publish not needed"; passed=$((passed + 1))
for path in deploy/k8s/overlays/public-next/a.yaml deploy/k8s/overlays/public.yaml deploy/k8s/components/public/a.yaml copy/deploy/k8s/overlays/public/a.yaml; do
  mkdir -p "$repo/$(dirname "$path")"
  printf 'x\n' > "$repo/$path"
  commit_in_needed other
  [ "$(needed)" = true ] || { echo "FAIL publish-needed: a change of $path must need a publish" >&2; exit 1; }
  echo "ok   $path changed: publish needed"; passed=$((passed + 1))
  rm "$repo/$path"
  commit_in_needed undo
done
git_in_repo "mv src/a.txt deploy/k8s/overlays/gitops/a.txt && git -c user.name=t -c user.email=t@example.test commit -q -am rename"
[ "$(needed)" = true ] || { echo "FAIL publish-needed: a file renamed into the overlay folder must need a publish" >&2; exit 1; }
echo "ok   file renamed into the overlay folder: publish needed"; passed=$((passed + 1))
overlay deploy/k8s/overlays/gitops/kustomization.yaml $D1 $D2 $D3 "# source-commit: $ZC"
[ "$(needed)" = true ] || { echo "FAIL publish-needed: a zero source-commit must fail closed to a publish" >&2; exit 1; }
echo "ok   zero source-commit: publish needed (fails closed)"; passed=$((passed + 1))
repo=$repo_main

echo "== cluster-e2e-mode.sh"
repo=$PWD/$TEST_DIR/repo-mode
rm -rf "$repo"
mkdir -p "$repo/deploy/k8s/overlays/gitops" "$repo/src"
run sh -c 'git init -q -b main .'
printf 'code\n' > "$repo/src/a.txt"
printf 'one\n' > "$repo/deploy/k8s/overlays/gitops/kustomization.yaml"
git_in_repo "add . && git -c user.name=t -c user.email=t@example.test commit -q -m base && git rev-parse HEAD > base"
printf 'two\n' > "$repo/deploy/k8s/overlays/gitops/kustomization.yaml"
git_in_repo "commit -q -am overlay && git rev-parse HEAD > overlay-head"
printf 'two\n' > "$repo/src/a.txt"
git_in_repo "commit -q -am code && git rev-parse HEAD > mixed-head"
printf 'odd\n' > "$repo/deploy/k8s/overlays/gitops/caf$(printf '\303\251').yaml"
git_in_repo "add . && git -c user.name=t -c user.email=t@example.test commit -q -m quoted && git rev-parse HEAD > quoted-head"
MB=$(cat "$repo/base"); MO=$(cat "$repo/overlay-head"); MM=$(cat "$repo/mixed-head"); MQ=$(cat "$repo/quoted-head")
mode() { run env EVENT_NAME="$1" BASE_SHA="$2" HEAD_SHA="$3" sh /tools/cluster-e2e-mode.sh; }
expect_mode() { # expect_mode LABEL WANT EVENT BASE HEAD
  local got
  got=$(mode "$3" "$4" "$5" 2>&1) || { echo "FAIL $1: the script failed: $got" >&2; exit 1; }
  [ "$got" = "$2" ] || { echo "FAIL $1: wanted $2, got $got" >&2; exit 1; }
  echo "ok   $1: $2"; passed=$((passed + 1))
}
expect_mode "overlay-only pull request" gitops pull_request "$MB" "$MO"
# mode_of PATH: a commit on top of the base that adds only PATH.
mode_of() {
  run sh -c "git checkout -q $MB && mkdir -p $(dirname "$1") && printf 'x\n' > $1 && git add $1 && git -c user.name=t -c user.email=t@example.test commit -q -m path && git rev-parse HEAD && git checkout -q main"
}
MP=$(mode_of deploy/k8s/overlays/public/kustomization.yaml)
expect_mode "public-overlay-only pull request" gitops pull_request "$MB" "$MP"
git_in_repo "checkout -q $MP && printf 'three\\\n' > deploy/k8s/overlays/gitops/kustomization.yaml && git -c user.name=t -c user.email=t@example.test commit -q -am both && git rev-parse HEAD > both-head && git checkout -q main"
expect_mode "pull request on both overlays" gitops pull_request "$MB" "$(cat "$repo/both-head")"
for path in deploy/k8s/overlays/public-next/a.yaml deploy/k8s/overlays/public.yaml deploy/k8s/components/public/a.yaml; do
  expect_mode "pull request on $path" local pull_request "$MB" "$(mode_of "$path")"
done
expect_mode "mixed pull request" local pull_request "$MB" "$MM"
expect_mode "empty diff" local pull_request "$MO" "$MO"
expect_mode "quoted path in the diff" local pull_request "$MO" "$MQ"
expect_mode "push to main" local push "$MB" "$MO"
expect_fail "bad base SHA" "is not a 40 character commit SHA" mode pull_request "${MB:0:12}" "$MO"
expect_fail "bad head SHA" "is not a 40 character commit SHA" mode pull_request "$MB" "main"
repo=$repo_main

echo "== resolve-digests.sh overlay"
overlay head-boot.yaml $D1 $D2 $D3 "# bootstrap" "# source-commit: $C1"
expect_fail "bootstrap marker now rejected (head)" "bootstrap marker no longer allowed" resolve head-boot.yaml
overlay base-real.yaml $D1 $D2 $D3 "# source-commit: $C1"
overlay head.yaml $Z $Z $Z "# source-commit: $C1"
expect_fail "zero digests now rejected (head)" "zero digest no longer allowed" resolve head.yaml base-real.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $ZC"
expect_fail "zero source-commit now rejected (head)" "zero source-commit no longer allowed" resolve head.yaml base-real.yaml
overlay head.yaml $D1 $D2 $D3
expect_fail "missing source-commit (head)" "'# source-commit:' is missing" resolve head.yaml base-real.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: ${C2:0:12}"
expect_fail "malformed source-commit (head)" "not 40 lowercase hex" resolve head.yaml base-real.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $(printf '1%.0s' $(seq 40))"
expect_fail "source-commit unknown to the repository" "is not in this repository" resolve head.yaml base-real.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $SIDE"
expect_fail "source-commit not on main" "is not on main" resolve head.yaml base-real.yaml
overlay base-c2.yaml $N1 $N2 $N3 "# source-commit: $C2"
overlay head.yaml $D1 $D2 $D3 "# source-commit: $C1"
expect_fail "non-descendant without rollback-to" "does not descend from the base" resolve head.yaml base-c2.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $C1" "# rollback-to: $C1"
expect_ok "non-descendant with rollback-to" resolve head.yaml base-c2.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $C1" "# rollback-to: $C2"
expect_fail "rollback-to differs from source-commit" "must equal source-commit" resolve head.yaml base-c2.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $C2"
expect_ok "descendant of the base" resolve head.yaml base-real.yaml
out=$(resolve head.yaml base-real.yaml)
printf '%s\n' "$out" | grep -qx "API_DIGEST=$D1" && printf '%s\n' "$out" | grep -qx "SOURCE_COMMIT=$C2" || { echo "FAIL resolve output: $out" >&2; exit 1; }
overlay base-zero.yaml $D1 $D2 $D3 "# source-commit: $ZC"
overlay head.yaml $D1 $D2 $D3 "# source-commit: $C2"
expect_fail "zero base source-commit no longer skips the descent check" "zero source-commit no longer allowed" resolve head.yaml base-zero.yaml
overlay head.yaml $D1 $D2 $D3 "# source-commit: $C2"
sed -i 's#ghcr.io/alui07/shop/api#docker.io/shop/api#' "$repo/head.yaml"
expect_fail "wrong registry (head)" "newName must be" resolve head.yaml base-real.yaml

echo "== resolve-digests.sh env"
envfile ok.env $D1 $D2 $D3 "$C2"
expect_ok "valid digests.env" run sh /tools/resolve-digests.sh env /work/ok.env
envfile bad.env $D1 bad $D3 "$C2"
expect_fail "malformed digests.env" "WEB_DIGEST is not sha256" run sh /tools/resolve-digests.sh env /work/bad.env

echo "== check-attestation.sh and check-signature-output.sh"
hex=${D1#sha256:}
SOURCE_URI=git+https://github.com/alui07/shop@refs/heads/main
statement() { # statement FILE PREDICATE URI COMMIT HEX
  sed -e "s#@PREDICATE@#$2#" -e "s#@URI@#$3#" -e "s#@COMMIT@#$4#" -e "s#@HEX@#$5#" "$here/testdata/statement.tmpl.json" > "$repo/$1.json"
  run sh -c "printf '{\"payloadType\":\"application/vnd.in-toto+json\",\"payload\":\"%s\"}\n' \"\$(jq -c . /work/$1.json | base64 -w0)\"" > "$repo/$1.ndjson"
}
check() { run sh /tools/check-attestation.sh "$1" ghcr.io/alui07/shop/api "$D1" "$C2" < "$repo/$2.ndjson"; }
prov=https://slsa.dev/provenance/v1
statement good-prov $prov $SOURCE_URI "$C2" $hex
expect_ok "provenance matches" check provenance good-prov
statement bad-commit $prov $SOURCE_URI "$C1" $hex
expect_fail "provenance of another commit" "provenance gitCommit is not" check provenance bad-commit
statement bad-uri $prov git+https://github.com/alui07/shop@refs/heads/other "$C2" $hex
expect_fail "provenance of another ref" "provenance source is not" check provenance bad-uri
statement bad-digest $prov $SOURCE_URI "$C2" "$(printf '9%.0s' $(seq 64))"
expect_fail "attestation of another digest" "subject digest differs" check provenance bad-digest
statement bad-type https://slsa.dev/provenance/v0.2 $SOURCE_URI "$C2" $hex
expect_fail "wrong predicateType" "predicateType is" check provenance bad-type
statement good-sbom https://spdx.dev/Document/v2.3 none "$C2" $hex
expect_ok "sbom matches (no commit check)" check sbom good-sbom
expect_fail "sbom check on a provenance" "predicateType is" check sbom good-prov
: > "$repo/empty.ndjson"
expect_fail "no attestation returned" "no attestation was returned" check provenance empty
sed 's#ghcr.io/alui07/shop/api#ghcr.io/alui07/shop/web#' "$repo/good-prov.json" > "$repo/bad-name.json"
run sh -c "printf '{\"payload\":\"%s\"}\n' \"\$(jq -c . /work/bad-name.json | base64 -w0)\"" > "$repo/bad-name.ndjson"
expect_fail "attestation of another repository name" "subject name is" check provenance bad-name
sig() { run sh /tools/check-signature-output.sh "$C2" "$D1" < "$repo/$1.json"; }
entry() { printf '{"critical":{"image":{"docker-manifest-digest":"%s"},"type":"%s"},"optional":%s}' "$1" "$2" "$3"; }
signature=https://sigstore.dev/cosign/sign/v1
printf '[%s]\n' "$(entry $D1 $signature "{\"githubWorkflowSha\":\"$C2\"}")" > "$repo/sig-ok.json"
printf '[%s]\n' "$(entry $D1 $signature "{\"githubWorkflowSha\":\"$C1\"}")" > "$repo/sig-bad.json"
printf '[%s]\n' "$(entry $D1 $signature '{}')" > "$repo/sig-none.json"
printf '[%s]\n' "$(entry $D1 https://spdx.dev/Document/v2.3 '{}')" > "$repo/sig-attestation-only.json"
printf '[%s]\n' "$(entry $D2 $signature '{}')" > "$repo/sig-other-digest.json"
expect_ok "certificate sha matches" sig sig-ok
expect_fail "certificate sha of another commit" "is not $C2" sig sig-bad
expect_ok "no sha field is tolerated with a note" sig sig-none
expect_fail "attestation only, no signature" "no cosign signature" sig sig-attestation-only
expect_fail "signature of another digest" "no cosign signature" sig sig-other-digest

echo "== make targets: symlinks, absolute paths and key mode"
link_dir=$PWD/$TEST_DIR/links
mkdir -p "$link_dir/real"
cp "$repo/target.yaml" "$link_dir/real/target.yaml"
ln -sfn real/target.yaml "$link_dir/file-link.yaml"
ln -sfn real "$link_dir/dir-link"
rel=$TEST_DIR/links
expect_fail "gitops-bump through a file symlink" "resolves through a symbolic link" \
  make --no-print-directory gitops-bump GITOPS_KUSTOMIZATION="$rel/file-link.yaml" DIGESTS_ENV="$rel/real/target.yaml"
expect_fail "verify-images through a directory symlink" "resolves through a symbolic link" \
  make --no-print-directory verify-images OVERLAY_FILE="$rel/dir-link/target.yaml"
expect_fail "gitops-bump with an absolute path" "repository-relative" \
  make --no-print-directory gitops-bump GITOPS_KUSTOMIZATION="$link_dir/real/target.yaml"
for target in verify-images sign; do
  expect_ok "make $target drops VERIFY_KEY and SIGN_KEY from the environment" bash -c \
    "VERIFY_KEY=/x SIGN_KEY=/x make -n $target OVERLAY_FILE=$rel/real/target.yaml DIGESTS_ENV=$rel/real/target.yaml | grep -q 'env -u VERIFY_KEY -u SIGN_KEY'"
done

expect_ok "make verify-images no longer mentions SKIP_BOOTSTRAP" bash -c \
  "! SKIP_BOOTSTRAP=1 make -n verify-images OVERLAY_FILE=$rel/real/target.yaml | grep -q SKIP_BOOTSTRAP"

. "$here/testdata/index-cases.sh"

echo "== head-argocd-pins.sh"
pins_dir=$TEST_DIR/pins
mkdir -p "$pins_dir"
H64=$(printf '1%.0s' $(seq 64))
pins_file() { # pins_file FILE CHART SHA ARGOCD_IMAGE REDIS_IMAGE
  printf 'ARGOCD_CHART_VERSION := %s\nARGOCD_CHART_SHA256 := %s\nARGOCD_IMAGE := %s\nARGOCD_REDIS_IMAGE := %s\n' "$2" "$3" "$4" "$5" > "$pins_dir/$1"
}
argocd_repo=quay.io/argoproj/argocd
redis_image=redis:8.6.4-alpine@sha256:$H64
pins_file base.mk 10.19.1 "$H64" "$argocd_repo:v3.6.3@sha256:$H64" "$redis_image"
pins_file ok.mk 10.20.0 "$H64" "$argocd_repo:v3.7.0@sha256:$H64" "$redis_image"
pins_file comma.mk 10.20.0 "$H64" "$argocd_repo:v3.7.0,server.x=1@sha256:$H64" "$redis_image"
pins_file repo.mk 10.20.0 "$H64" "quay.io/evil/argocd:v3.7.0@sha256:$H64" "$redis_image"
pins_file shell.mk 10.20.0 "$H64" "$argocd_repo:v3.7.0@sha256:\$(shell id)" "$redis_image"
pins_file chart-down.mk 10.18.0 "$H64" "$argocd_repo:v3.6.3@sha256:$H64" "$redis_image"
pins_file image-down.mk 10.19.1 "$H64" "$argocd_repo:v3.6.2@sha256:$H64" "$redis_image"
pins_file tag-nonsemver.mk 10.19.1 "$H64" "$argocd_repo:latest@sha256:$H64" "$redis_image"
{ cat "$pins_dir/ok.mk"; echo "ARGOCD_IMAGE := $argocd_repo:v3.8.0@sha256:$H64"; } > "$pins_dir/dup.mk"
{ cat "$pins_dir/ok.mk"; echo "override ARGOCD_IMAGE = $argocd_repo:v3.8.0@sha256:$H64"; } > "$pins_dir/override.mk"
grep -v '^ARGOCD_REDIS_IMAGE' "$pins_dir/ok.mk" > "$pins_dir/missing.mk"
head_pins() { PINS_TABLE_FILE="$pins_dir/table.md" bash "$here/head-argocd-pins.sh" "$pins_dir/$1" "$pins_dir/base.mk"; }
expect_ok "pins: valid bump" head_pins ok.mk
expect_ok "pins: table lists the head value" grep -qF "v3.7.0" "$pins_dir/table.md"
expect_ok "pins: unchanged pins" head_pins base.mk
expect_fail "pins: duplicate line" "more than one 'ARGOCD_IMAGE := value' line" head_pins dup.mk
expect_fail "pins: override assignment" "in a form other than" head_pins override.mk
expect_fail "pins: make expansion in the value" "is not quay.io/argoproj/argocd:<tag>@sha256" head_pins shell.mk
expect_fail "pins: comma in the tag" "is not quay.io/argoproj/argocd:<tag>@sha256" head_pins comma.mk
expect_fail "pins: wrong repository" "is not quay.io/argoproj/argocd:<tag>@sha256" head_pins repo.mk
expect_fail "pins: chart downgrade" "ARGOCD_CHART_VERSION 10.18.0 is lower" head_pins chart-down.mk
expect_fail "pins: image downgrade" "ARGOCD_IMAGE version 3.6.2 is lower" head_pins image-down.mk
expect_fail "pins: non-semver image tag" "is not a vX.Y.Z version" head_pins tag-nonsemver.mk
expect_fail "pins: missing pin" "has no 'ARGOCD_REDIS_IMAGE := value' line" head_pins missing.mk

echo "supply-chain-test: $passed cases passed"
