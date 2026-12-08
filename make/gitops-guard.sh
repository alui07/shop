#!/bin/sh
# Guard for the gitops overlay (brief section 2 and amendments A0, A5, A18, A19; fix round 1: R1, R5, R9, S1, S4, S7).
# Called by make k8s-gitops-guard and make gitops-guard-test.
# Usage: gitops-guard.sh <k8s directory> <staging directory under build/gitops-guard> [overlay file] [tree directory]
# The k8s directory (default deploy/k8s, a pull request head extracted as data) is copied to the staging directory; the optional tree directory
# is laid over that copy (fixtures use it to edit base manifests) and the optional overlay file replaces overlays/gitops/kustomization.yaml there.
# Everything is checked and rendered from the staged copy, with no network.
# Environment: K8S_TOOLS_IMAGE (the AppProject and Application are parsed and checked by make/gitops-yaml.sh), KUBECTL_IMAGE, RUN_USER (uid:gid for the container), VERSIONS_FILE (the versions file of the tree under test, deploy/versions.mk),
# TRUST_DIR (default deploy/gitops: the AppProject and Application of the checkout that runs the guard, never of the tree under test; fixtures override it)
# and BASE_VERSIONS_FILE (the one of the checkout that runs the guard; third-party repository names come from it, the tree may change tags and digests only).
# Every input path must be repo-relative, without '..', and must not resolve through a symlink; the tree must hold no symlink (A35).
# The awk files are POSIX awk (no gawk extensions) and run on the host awk, as the other make/*.awk guards do.
set -u
k8s_dir=$1
stage=$2
overlay_file=${3:-}
tree_dir=${4:-}
status=0
fail() { echo "gitops-guard: $1" >&2; status=1; }

repo_root=$(pwd -P)
safe_path() {
	case "$2" in
	'' | /* | .. | ../* | */.. | */../*) echo "gitops-guard: $1 must be a repo-relative path without '..', got '$2'" >&2; exit 1 ;;
	esac
	lexical=$repo_root/$(printf '%s\n' "$2" | sed -e 's|//\{1,\}|/|g' -e 's|^\(\./\)*||' -e 's|/\{1,\}$||' -e 's|/\./|/|g')
	[ "$(realpath -- "$2" 2>/dev/null)" = "$lexical" ] || { echo "gitops-guard: $1 '$2' resolves through a symbolic link or does not exist" >&2; exit 1; }
}
safe_path "the k8s directory" "$k8s_dir"
safe_path "the versions file" "$VERSIONS_FILE"
safe_path "the base versions file" "$BASE_VERSIONS_FILE"
trust_dir=${TRUST_DIR:-deploy/gitops}
safe_path "the trust directory" "$trust_dir"
for trust_file in project.yaml application.yaml; do
	[ -f "$trust_dir/$trust_file" ] || { echo "gitops-guard: $trust_dir/$trust_file does not exist" >&2; exit 1; }
done
[ -z "$overlay_file" ] || safe_path "the overlay file" "$overlay_file"
[ -z "$tree_dir" ] || safe_path "the tree directory" "$tree_dir"
[ -d "$k8s_dir/base" ] && [ -d "$k8s_dir/components" ] && [ -d "$k8s_dir/overlays/gitops" ] || { echo "gitops-guard: $k8s_dir lacks base, components or overlays/gitops" >&2; exit 1; }
for tree in "$k8s_dir/base" "$k8s_dir/components" "$k8s_dir/overlays" ${tree_dir:+"$tree_dir"}; do
	link=$(find "$tree" -type l | head -n 1)
	[ -z "$link" ] || { echo "gitops-guard: symbolic link in the tree: $link" >&2; exit 1; }
done
case "$stage" in
build/gitops-guard/?*) ;;
*) echo "gitops-guard: staging directory must be under build/gitops-guard/, got '$stage'" >&2; exit 1 ;;
esac
case "$stage" in
*/.. | */../* | */./* | */.) echo "gitops-guard: staging directory must not hold '.' or '..' segments: '$stage'" >&2; exit 1 ;;
esac
[ ! -d "$stage" ] || rm -rf -- "$stage"
mkdir -p "$stage/k8s"
cp -R "$k8s_dir/base" "$k8s_dir/components" "$k8s_dir/overlays" "$stage/k8s/"
[ -z "$tree_dir" ] || cp -R "$tree_dir/." "$stage/k8s/"
[ -z "$overlay_file" ] || cp "$overlay_file" "$stage/k8s/overlays/gitops/kustomization.yaml"
file=$stage/k8s/overlays/gitops/kustomization.yaml
[ -f "$file" ] || { echo "gitops-guard: $file does not exist" >&2; exit 1; }

# Argo CD reads only this one file (M1): .argocd-source*.yaml beside it could override images and patches.
overlay_dir=$stage/k8s/overlays/gitops
extras=$(find "$overlay_dir" -mindepth 1 ! -path "$file" | sed "s|^$overlay_dir/||")
if [ -n "$extras" ]; then
	printf '%s\n' "$extras" | while read -r extra; do echo "gitops-guard: unexpected file in overlays/gitops: $extra" >&2; done
	status=1
fi
overrides=$(find "$stage/k8s" -name '.argocd-source*' | sed "s|^$stage/k8s/||")
if [ -n "$overrides" ]; then
	printf '%s\n' "$overrides" | while read -r override; do echo "gitops-guard: Argo CD parameter override file: $override" >&2; done
	status=1
fi

valkey_image=$(sed -n 's/^VALKEY_IMAGE := //p' "$VERSIONS_FILE")
mailpit_image=$(sed -n 's/^MAILPIT_IMAGE := //p' "$VERSIONS_FILE")
for pin in VALKEY MAILPIT; do
	head_repository=$(sed -n "s/^${pin}_IMAGE := \\([^:]*\\):.*/\\1/p" "$VERSIONS_FILE")
	base_repository=$(sed -n "s/^${pin}_IMAGE := \\([^:]*\\):.*/\\1/p" "$BASE_VERSIONS_FILE")
	[ -n "$base_repository" ] && [ "$head_repository" = "$base_repository" ] || fail "${pin}_IMAGE repository '$head_repository' differs from the base tree's '$base_repository' (the tree may change tag and digest only)"
done
overlay_images=$(awk -v valkey_image="$valkey_image" -v mailpit_image="$mailpit_image" -f make/gitops-overlay-file.awk "$file") || status=1
# The CNPG Postgres image must equal the imageName in the base of the tree under test (consistency; third-party bumps are code-owner reviewed).
cnpg_images=$(grep -hE '^[[:space:]]*imageName:' "$stage"/k8s/base/*.yaml | sed -E 's/^[[:space:]]*imageName:[[:space:]]*//' | tr -d '"' | sort -u)

# Paths may hold spaces and glob characters, so find -exec hands each one to awk as one argument; the sh -c loop exits non-zero when any file fails.
find "$stage/k8s" \( -name kustomization.yaml -o -name kustomization.yml -o -name Kustomization \) -exec sh -c '
	code=0
	for kustomization; do
		awk -v file="${kustomization#"$0/"}" -f make/gitops-kustomization-lists.awk "$kustomization" || code=1
	done
	exit $code' "$stage" {} + || status=1

rendered=$(docker run --rm --network none --user "$RUN_USER" -v "$PWD/$stage:/deploy:ro" "$KUBECTL_IMAGE" kustomize /deploy/k8s/overlays/gitops) || { fail "kustomize failed on the overlay"; exit 1; }

printf '%s\n' "$rendered" | awk -f make/gitops-rendered-fields.awk || status=1
# Every rendered kind must be in the AppProject whitelist (R5, M9); Namespace shop and EnvoyProxy shop-proxy are removed from Argo's render by the Application's patches.
if sh make/gitops-yaml.sh check project "$trust_dir/project.yaml" "$stage/project.json" "$stage/whitelist.tsv"; then project_ok=1; else project_ok=0; status=1; fi
sh make/gitops-yaml.sh check application "$trust_dir/application.yaml" "$stage/application.json" || status=1
printf '%s\n' "$rendered" | awk -f make/gitops-rendered-objects.awk > "$stage/objects.tsv"
if [ "$project_ok" -eq 1 ]; then awk -F '\t' -f make/gitops-kind-whitelist.awk "$stage/whitelist.tsv" "$stage/objects.tsv" || status=1; fi
printf '%s\n' "$rendered" | grep -qiE 'placeholder' && fail "the render still holds a placeholder: $(printf '%s\n' "$rendered" | grep -iE 'placeholder' | head -n 3 | tr -s ' ' | tr '\n' ';')"
printf '%s\n' "$rendered" | grep -qE 'imagePullPolicy: Never' && fail "the render holds imagePullPolicy: Never"
printf '%s\n' "$rendered" | grep -qE '^kind: Secret$' && fail "the render holds a Secret"
for forbidden in hostNetwork hostPID hostIPC hostPath hostPort 'privileged: true'; do
	printf '%s\n' "$rendered" | grep -qE "(^|[^A-Za-z])$forbidden" && fail "the render holds $forbidden"
done
printf '%s\n' "$rendered" | awk -f make/gitops-namespace-label.awk || fail "the Namespace lacks the label policy.sigstore.dev/include: \"true\" under metadata.labels"

# Fail closed on every image-like key the binding below cannot see (A43): image volumes (volumes[].image.reference), CNPG extensions[].image.reference,
# EnvoyProxy imageRepository and container.image, any reference: key. Only a scalar image: / imageName: (and imagePullPolicy / imagePullSecrets) may stay.
# Block, quoted and flow style are all scanned: the allowed leading key is stripped, then the rest of the line must hold no image-like key.
unbound=$(printf '%s\n' "$rendered" | grep -E "^[[:space:]]*(- )?[\"']?image[\"']?:[[:space:]]*($|[]{[|>&*!#])" | head -n 3)
[ -z "$unbound" ] || fail "the render holds an image: key without a scalar value (image volume or extension image): $(printf '%s' "$unbound" | tr -s ' ' | tr '\n' ';')"
unbound=$(printf '%s\n' "$rendered" | sed -E "s/^[[:space:]]*(- )?[\"']?(image|imageName|imagePullPolicy|imagePullSecrets)[\"']?:([[:space:]]|\$)//" | grep -E "(^|[^A-Za-z0-9_])[A-Za-z]*([Ii]mage|[Rr]eference)[A-Za-z]*[\"']?[[:space:]]*:" | head -n 3)
[ -z "$unbound" ] || fail "the render holds an image field the guard cannot bind (image volume, extension image, EnvoyProxy image or a reference key): $(printf '%s' "$unbound" | tr -s ' ' | tr '\n' ';')"

images=$(printf '%s\n' "$rendered" | grep -E '^[[:space:]]*(- )?(image|imageName):[[:space:]]' | sed -E 's/^[[:space:]]*(- )?(image|imageName):[[:space:]]*//' | tr -d '"' | sort -u)
[ -n "$images" ] || fail "the render holds no image"
for image in $images; do
	case "$image" in
	*@sha256:*) ;;
	*) fail "image without a digest: $image" ;;
	esac
	case "$image" in
	ghcr.io/alui07/shop/*) printf '%s\n' "$overlay_images" | grep -qFx -- "$image" || fail "shop image is not one of the overlay's newName@digest values: $image" ;;
	"$valkey_image" | "$mailpit_image") ;;
	ghcr.io/cloudnative-pg/postgresql:*@sha256:*) printf '%s\n' "$cnpg_images" | grep -qFx -- "$image" || fail "CNPG Postgres image differs from the imageName in the tree's base: $image" ;;
	*) fail "image outside the allowed registries and names (shop images only from ghcr.io/alui07/shop/): $image" ;;
	esac
done

# Binding of every image to its own workload (A34): the shop images to their overlay digests, Valkey, Mailpit and CNPG to their own objects.
overlay_image_of() { printf '%s\n' "$overlay_images" | grep -F "ghcr.io/alui07/shop/$1@" | head -n 1; }
bindings=$(printf '%s\n' "$rendered" | awk -f make/gitops-rendered-images.awk)
while read -r kind workload container image; do
	case "$kind/$workload" in
	Deployment/api) want=$(overlay_image_of api) ;;
	Deployment/web) want=$(overlay_image_of web) ;;
	Deployment/keycloak) want=$(overlay_image_of keycloak) ;;
	Deployment/valkey) want=$valkey_image ;;
	Deployment/mailpit) want=$mailpit_image ;;
	Cluster/shop-db | Cluster/keycloak-db) printf '%s\n' "$cnpg_images" | grep -qFx -- "$image" || fail "$kind $workload: CNPG image $image is not an imageName of the tree's base"; continue ;;
	*) fail "unexpected workload with an image: $kind $workload (container $container, image $image)"; continue ;;
	esac
	[ "$image" = "$want" ] || fail "$kind $workload container $container: image $image must equal $want"
done <<EOF
$bindings
EOF
for suffix in api web keycloak; do
	printf '%s\n' "$images" | grep -qFx -- "$(overlay_image_of $suffix)" || fail "the overlay's $suffix digest does not appear in the render"
done
[ "$status" -eq 0 ] && echo "gitops guard ok"
exit "$status"
