# Single source of tool and image versions. Renovate updates these through the
# annotations: each annotation applies to the assignment on the next line.

# renovate: datasource=docker depName=maven
MAVEN_IMAGE := maven:3.9.16-eclipse-temurin-25@sha256:93b8a14ea2f412782e4e842651273b4d903e35cc496284f178fbbe2d67d00976
# renovate: datasource=docker depName=eclipse-temurin
JRE_IMAGE := eclipse-temurin:25.0.5_8-jre-alpine-3.24@sha256:e1898fd6a11fc965a994d8ace186fd3585aeb636cf8f05f47a723fcfee0b0918
# renovate: datasource=docker depName=node
NODE_IMAGE := node:26.13.1-alpine3.24@sha256:6bd9ab43c0ec0190ca7b2d193906cb8b7edf6e7f4afa43ddeccd6452710bffb5
# renovate: datasource=docker depName=nginxinc/nginx-unprivileged
NGINX_IMAGE := nginxinc/nginx-unprivileged:1.31.7-alpine-slim@sha256:a8cb0f33d51fa107c96fd2bd3a71aaf564ec131e9d2bdf8700944f0ed8b170d7
# renovate: datasource=npm depName=pnpm
PNPM_VERSION := 12.21.0

# renovate: datasource=docker depName=postgres
POSTGRES_IMAGE := postgres:18.7-alpine3.24@sha256:b6972e1115a4ff8eba5d7f7d19184926d1e16d7d1136ae1e1a7ebf286da0f015
# renovate: datasource=docker depName=valkey/valkey
VALKEY_IMAGE := valkey/valkey:9.1.3-alpine3.24@sha256:bf09d58e96d6b4524a15396b65b242bbe18beebbcc15a04d8ee75ddac62fae0b
# renovate: datasource=docker depName=axllent/mailpit
MAILPIT_IMAGE := axllent/mailpit:v1.33.1@sha256:aef2aacc11f075ec0fb6874275ee4a421e688e11a96ebb296134d1735c7761ce
# Official image only; our Dockerfile re-optimises it. quay.io gives no release timestamps, so Renovate treats the age gate as optional for it.
# 26.8.2 bumped by hand on 2026-12-19: the 26.8.2-5 rebuild (2026-12-14) carries glibc 2.34-290.el9_9.2, which fixes CVE-2026-136270 (HIGH). Earlier hand bump 2026-12-07: 26.8.2-4 carried sqlite-libs 3.34.1-12.el9_9 (CVE-2026-119373, CVE-2026-119379, CVE-2026-119586).
# renovate: datasource=docker depName=quay.io/keycloak/keycloak
KEYCLOAK_IMAGE := quay.io/keycloak/keycloak:26.8.2@sha256:8671e6d0c04be1cbad611282a4f01180c548af08a2b028686b00245e90c24406

# renovate: datasource=docker depName=aquasec/trivy
TRIVY_IMAGE := aquasec/trivy:0.76.2@sha256:8f6bb947dbc528902e11f2f5be52f7b519f6a39d5d148f41166f2040499768fb
# renovate: datasource=docker depName=hadolint/hadolint
HADOLINT_IMAGE := hadolint/hadolint:v2.15.1-alpine@sha256:a1d49ae1a4e83c1dbad26b8c1ad7588c8bd1e04f4866b34ad3cac50335198552
# renovate: datasource=docker depName=rhysd/actionlint
ACTIONLINT_IMAGE := rhysd/actionlint:1.7.12@sha256:b1934ee5f1c509618f2508e6eb47ee0d3520686341fec936f3b79331f9315667
# renovate: datasource=docker depName=ghcr.io/zizmorcore/zizmor
ZIZMOR_IMAGE := ghcr.io/zizmorcore/zizmor:1.32.0@sha256:3014cc8f68f663935f69b3c3e0e41f5ce102b268d97db13db0f62208747f860d
# renovate: datasource=docker depName=mcr.microsoft.com/playwright
PLAYWRIGHT_IMAGE := mcr.microsoft.com/playwright:v1.65.0-noble@sha256:9beb546099e11f52d62e505537914870e01a67e0e6b00ae41da4775324e73dbe
# renovate: datasource=docker depName=ghcr.io/renovatebot/renovate
RENOVATE_IMAGE := ghcr.io/renovatebot/renovate:44.247.2@sha256:5b777fc44b9736e4bd656ba7c54dc54fb76290b2701983c0bb06f16df0c54ad5
# renovate: datasource=docker depName=alpine
ALPINE_IMAGE := alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf

# renovate: datasource=docker depName=ghcr.io/sigstore/cosign/cosign
COSIGN_IMAGE := ghcr.io/sigstore/cosign/cosign:v3.1.4@sha256:0f06154836d2de34f887a5c273506d52ca43edaa1d9e53e6510fa78a48f69c2d
# renovate: datasource=docker depName=anchore/syft
SYFT_IMAGE := anchore/syft:v1.57.2@sha256:e97e20b6e6d1699c60296b66ab337941724f9bd06ac279d893eda89601fc4b2a
# Throwaway registry for `make publish-dry-run` only.
# renovate: datasource=docker depName=registry
REGISTRY_IMAGE := registry:3.1.2@sha256:82f6ff4a7f982960c8aa51617fea3aabc485df6e55cce80d22deb1de36f1bc3c

# Alpine packages of the k8s-tools image (alpine 3.24 main); hadolint requires apk pins and Renovate does not track them. Bump by hand when the build fails with "no such package": `docker run --rm $(ALPINE_IMAGE) sh -c "apk update && apk policy git jq"`.
GIT_APK_VERSION := 2.54.1-r0
JQ_APK_VERSION := 1.8.2-r0

# renovate: datasource=go depName=sigs.k8s.io/kind
KIND_VERSION := v0.33.0
# The node image digest comes from the kind release notes; bump it by hand together with KIND_VERSION.
# renovate: datasource=docker depName=kindest/node
KIND_NODE_IMAGE := kindest/node:v1.36.4@sha256:099e049362a1526b2db71494e1947aae99bd16290d7c895f2b7ea312e3cbfaed
# renovate: datasource=docker depName=registry.k8s.io/kubectl
KUBECTL_IMAGE := registry.k8s.io/kubectl:v1.36.6@sha256:0650805141538d13ccbb6bb9e0dd647bc415bc002898357970211c4d47224396
# renovate: datasource=go depName=helm.sh/helm/v4
HELM_VERSION := v4.3.1
# renovate: datasource=docker depName=ghcr.io/yannh/kubeconform
KUBECONFORM_IMAGE := ghcr.io/yannh/kubeconform:v0.8.0-alpine@sha256:6b90a5f23d846140ce0194fe050b1995e546eba938f3a6bf10c039dd5e24588f
# renovate: datasource=docker depName=golang
GOLANG_IMAGE := golang:1.27.3-alpine3.24@sha256:fa3d596898d9f126af7c01d14ee7597bab3f39cccf392ef36b69fe77cd681f18
# renovate: datasource=docker depName=docker
DOCKER_CLI_IMAGE := docker:29.9.2-cli@sha256:5e6baf67325a79f64ed3bed6863954d5e05d0f3d4e57cbdb14809346814bbfdb

# renovate: datasource=docker depName=docker.io/envoyproxy/gateway-helm
ENVOY_GATEWAY_CHART_VERSION := v1.10.0
# sha256 of the chart file, for the server (platform.sh): the digest of the chart layer in the OCI manifest. Bump by hand with the version.
ENVOY_GATEWAY_CHART_SHA256 := 0f72c9050c33dbaab39b865e8cb5ed77f263720b22368eda4ce687077649e659
# The controller image equals the chart's appVersion; `make envoy-gateway-pin-check` (in k8s-lint) fails when its tag differs from ENVOY_GATEWAY_CHART_VERSION. Passed to the chart as global.images.envoyGateway.image,
# which also covers certgen and the shutdown manager. The proxy image is the digest-pinned default compiled into that controller release.
# renovate: datasource=docker depName=docker.io/envoyproxy/gateway
ENVOY_GATEWAY_IMAGE := docker.io/envoyproxy/gateway:v1.10.0@sha256:c2243d43518bed91d3ed8c2db849a4b7a14ac9b96eb019f2ab104bb1ca8572b1
# Calico is pinned in deploy/kind/calico/kustomization.yaml (manifest commit, image tags and digests), bumped by hand; Renovate is off for it.
# renovate: datasource=helm depName=cloudnative-pg registryUrl=https://cloudnative-pg.github.io/charts
CNPG_CHART_VERSION := 0.29.1
# sha256 of the chart file, for the server (platform.sh): the `digest` of this version in https://cloudnative-pg.github.io/charts/index.yaml. Bump by hand with the version.
CNPG_CHART_SHA256 := b53d3991fe84bcf38767e7702cae78666265427a127a26fff168ab4207d2b1df
# Operator image of chart 0.29.1 (appVersion 1.30.1), passed to the chart as image.tag; it also becomes the init container of every instance pod. Bump together with CNPG_CHART_VERSION.
# renovate: datasource=docker depName=ghcr.io/cloudnative-pg/cloudnative-pg
CNPG_OPERATOR_IMAGE := ghcr.io/cloudnative-pg/cloudnative-pg:1.30.1@sha256:923c267ec29636db3bee20f993d0ec4973fa22998e1adad37da79e4d32b5bc07

# renovate: datasource=helm depName=metrics-server registryUrl=https://kubernetes-sigs.github.io/metrics-server/
METRICS_SERVER_CHART_VERSION := 3.14.0
# Image of chart 3.14.0 (app v0.9.0); the chart pins only by tag, so the digest is passed with --set. Bump together with the chart.
# renovate: datasource=docker depName=registry.k8s.io/metrics-server/metrics-server
METRICS_SERVER_IMAGE := registry.k8s.io/metrics-server/metrics-server:v0.9.0@sha256:d9862115e7c7881280d3d75ca26bda8ffc0fc213315979575bf23ce9826205c0

# Observability stack for `make obs-up` (kind) and `make dev OBS=1` (compose). Grafana and Tempo charts moved to grafana-community (2026-01-30); Loki stays on grafana.github.io.
# Chart-bundled images (Prometheus, Grafana, Tempo, Loki) stay pinned by the chart's own tag (digests are a follow-up).
# renovate: datasource=helm depName=prometheus registryUrl=https://prometheus-community.github.io/helm-charts
PROMETHEUS_CHART_VERSION := 29.47.2
# Provides promtool for make prom-lint. Same release as the chart's appVersion (chart 29.47.2 = v3.16.0); bump together with PROMETHEUS_CHART_VERSION.
# renovate: datasource=docker depName=prom/prometheus
PROMETHEUS_IMAGE := prom/prometheus:v3.16.0@sha256:e04987641b57704f408e31f6373ba4138ecf27cb4a165d24aabb6c38fddd0f06
# renovate: datasource=helm depName=grafana registryUrl=https://grafana-community.github.io/helm-charts
GRAFANA_CHART_VERSION := 14.4.1
# renovate: datasource=helm depName=tempo registryUrl=https://grafana-community.github.io/helm-charts
TEMPO_CHART_VERSION := 3.2.1
# renovate: datasource=helm depName=loki registryUrl=https://grafana.github.io/helm-charts
LOKI_CHART_VERSION := 7.6.0
# renovate: datasource=helm depName=opentelemetry-collector registryUrl=https://open-telemetry.github.io/opentelemetry-helm-charts
OTEL_COLLECTOR_CHART_VERSION := 0.178.3
# The k8s distribution (chart command.name otelcol-k8s); the chart sets no default repository. Same release as the chart's appVersion.
# renovate: datasource=docker depName=otel/opentelemetry-collector-k8s
OTEL_COLLECTOR_IMAGE := otel/opentelemetry-collector-k8s:0.163.2@sha256:cce4142919331aa26dd9e2900b0583dac12c44d2f87c270d3a2110912d4785a9
# renovate: datasource=docker depName=grafana/otel-lgtm
OTEL_LGTM_IMAGE := grafana/otel-lgtm:0.41.0@sha256:2e3290657f2f2a256c7a9175f097424a3ac5b54840741ace433e108e109348b6

# Load generator for `make loadtest`; the tag was pushed 2026-11-12.
# renovate: datasource=docker depName=grafana/k6
K6_IMAGE := grafana/k6:2.4.0@sha256:d41bb79cd8de5a7ad619b53570e3712633e8bff0937010a5c6c57a4747e7a276

# GitOps platform (`make gitops-up`, `make admission-up`). Chart and image are bumped together, by hand: the Argo CD image is the chart's appVersion (set ARGOCD_IMAGE to that tag and its digest,
# then run `make argocd-config-update`, review the expected file's diff, and run `make cluster-up gitops-up gitops-status`). Renovate is disabled for ARGOCD_IMAGE because quay.io gives no release timestamps for the age gate (M15); the chart stays on Renovate.
# renovate: datasource=helm depName=argo-cd registryUrl=https://argoproj.github.io/argo-helm
ARGOCD_CHART_VERSION := 10.19.1
# sha256 of argo-cd-$(ARGOCD_CHART_VERSION).tgz: the `digest` of that version in https://argoproj.github.io/argo-helm/index.yaml (equal to the sha256 of the file downloaded from the url listed there).
# `make argocd-chart` refuses any other file. Bump it with the chart version, by hand, in the same pull request as the expected file (`make argocd-config-update`).
ARGOCD_CHART_SHA256 := 9494fdde732fbb916e9f9c9f0262286fe118836ef0d636fc4c7bc61dc1405bc3
ARGOCD_IMAGE := quay.io/argoproj/argocd:v3.6.3@sha256:f2e45010dbd6aeff01b845d212b436b2d8e7f44d90d437274906c2ab21e59e0d
# Same digest as the chart's default (ecr-public.aws.com/docker/library/redis:8.6.4-alpine); Docker Hub gives Renovate release timestamps.
# renovate: datasource=docker depName=redis
ARGOCD_REDIS_IMAGE := redis:8.6.4-alpine@sha256:2cc044fc5a07c9b701f8f1255a309ae9ad7856e694ac03513bf3648c01e40763
# renovate: datasource=helm depName=policy-controller registryUrl=https://sigstore.github.io/helm-charts
POLICY_CONTROLLER_CHART_VERSION := 0.10.8
# Overrides the chart's default image (0.13.1, which cannot read cosign 3 bundles); pass it through --set as tag@digest.
# renovate: datasource=docker depName=ghcr.io/sigstore/policy-controller/policy-controller
POLICY_CONTROLLER_IMAGE := ghcr.io/sigstore/policy-controller/policy-controller:v0.15.1@sha256:0492bb264fb1d9bdc8e3f343ef542cc85b7dd7c7fd8d9524b453c2bd31a1d128

# Schema commits for k8s-lint; update by hand together with the node image and chart versions (the CRD schemas must match the charts).
K8S_SCHEMAS_REF := 9367d1ce1c88b8bbf6ee06d0e80510f26394913f
CRD_SCHEMAS_REF := 49729e49e8f062933e3716a26540d41b0cd0856c

# The public server and its local proof (deploy/server, make/public.mk). k3s stays on the kind node's minor. The k3s hashes (release sha256sum-<arch>.txt and install.sh at the release tag) are bumped by hand with the image.
# renovate: datasource=docker depName=rancher/k3s
K3S_IMAGE := rancher/k3s:v1.36.8-k3s1@sha256:be6b5f16c4979560eb7a6450470bff646e84e7c1f00d6cfc473c6c0894b2a834
K3S_ARM64_SHA256 := dff6dde891bb7f08b23b78380e000514688c02253843a3790e3ea917ddb1c233
K3S_AMD64_SHA256 := 6f549a6b19f92a3626de9490ac63ae5286504e42de05aca58de85a7d95ac0ae8
K3S_INSTALL_SHA256 := 46177d4c99440b4c0311b67233823a8e8a2fc09693f6c89af1a7161e152fbfad
# The release tarballs of HELM_VERSION from get.helm.sh, for the server.
HELM_ARM64_SHA256 := 8cf8f66ecbc252ac8f7f06cca68aba88508ddfde3a6a34feb1678ad1694b4f88
HELM_AMD64_SHA256 := 0403a88ae20913d11b10a2467b50087721fea7581736da6b9d3992f5357fe54b
# The chart's sha256 is the `digest` of this version in https://charts.jetstack.io/index.yaml. It and the five images (quay.io gives no release timestamps) are bumped by hand with the chart.
# renovate: datasource=helm depName=cert-manager registryUrl=https://charts.jetstack.io
CERT_MANAGER_CHART_VERSION := v1.21.4
CERT_MANAGER_CHART_SHA256 := 5c5c7bc9ef81192ea5b4e3f32cf5d1524557d39c26b86ef4f3ebd96429750ae2
CERT_MANAGER_CONTROLLER_IMAGE := quay.io/jetstack/cert-manager-controller:v1.21.4@sha256:797e6681925f16de9db1661c1aa59404ee47588e0a0a2ab2223a5747bc81a287
CERT_MANAGER_WEBHOOK_IMAGE := quay.io/jetstack/cert-manager-webhook:v1.21.4@sha256:28d1af89de94754473c10924624a9089cf6eaaf5881e119ec2ea89a53ce71924
CERT_MANAGER_CAINJECTOR_IMAGE := quay.io/jetstack/cert-manager-cainjector:v1.21.4@sha256:453ca3e493397081a3331ae22109eda02c37cda0f6798d6117c2645f3127f520
CERT_MANAGER_ACMESOLVER_IMAGE := quay.io/jetstack/cert-manager-acmesolver:v1.21.4@sha256:f057492e8473fdb09018bd534fa293dfe554356a90a0e753b3bdd3b680a7c3fa
CERT_MANAGER_STARTUPAPICHECK_IMAGE := quay.io/jetstack/cert-manager-startupapicheck:v1.21.4@sha256:a8da9ba6a5c154c29c63d3724958ca59a08f450b04fbc6d6dbe770b451644e4b
