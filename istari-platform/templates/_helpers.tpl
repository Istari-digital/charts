{{/*
Expand the name of the chart.
*/}}
{{- define "istari-platform.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" | quote }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "istari-platform.fullname" -}}
    {{- if .Values.fullnameOverride }}
        {{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" | quote }}
    {{- else }}
        {{- $name := default .Chart.Name .Values.nameOverride }}
        {{- if contains $name .Release.Name }}
            {{- .Release.Name | trunc 63 | trimSuffix "-" }}
        {{- else }}
            {{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" | quote }}
        {{- end }}
    {{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "istari-platform.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" | quote }}
{{- end }}

{{/*
In-cluster NATS connection URL. Resolves to `nats://<nats-service-name>:4222`. The service name mirrors the NATS subchart's own `nats.fullname` helper so this URL stays in sync regardless of whether the user sets `nats.fullnameOverride`, `nats.nameOverride`, or relies on the release-name-based default.

Logic, in order:
  1. `nats.fullnameOverride` set → use it, with `trunc 63 | trimSuffix "-"` to match the subchart.
  2. Release name already contains the NATS name (`nats.nameOverride`, defaulting to `nats`) → use release name alone (subchart's "don't double-up" rule).
  3. Otherwise → `<release>-<natsName>`, trunc/trimmed.

Used by templates that auto-inject `FILE_SERVICE_NATS_URL` when `nats.enabled` is true.
*/}}
{{- define "istari-platform.nats.url" -}}
{{- $natsValues := .Values.nats -}}
{{- $fullname := "" -}}
{{- if $natsValues.fullnameOverride -}}
  {{- $fullname = $natsValues.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
  {{- $natsName := default "nats" $natsValues.nameOverride -}}
  {{- if contains $natsName .Release.Name -}}
    {{- $fullname = .Release.Name | trunc 63 | trimSuffix "-" -}}
  {{- else -}}
    {{- $fullname = printf "%s-%s" .Release.Name $natsName | trunc 63 | trimSuffix "-" -}}
  {{- end -}}
{{- end -}}
{{- printf "nats://%s:4222" $fullname -}}
{{- end }}

{{/*
NATS-related env entries injected into the fileservice main container, init-db initContainer, and migration Job when `nats.enabled` is true. Centralized here so the env list stays in sync across all three workloads — add new NATS-dependent env vars in one place.

Renders no leading conditional; callers gate the include behind their own `if $natsEnabled` so the surrounding `env:` key only appears when something actually needs to be set.
*/}}
{{- define "istari-platform.fileservice.natsEnv" -}}
- name: FILE_SERVICE_NATS_URL
  value: {{ include "istari-platform.nats.url" . | quote }}
- name: FILE_SERVICE_ALLOWED_IDS_CACHE_ENABLED
  value: "true"
{{- end }}

{{/*
Registry-service env when the provider is set and is not zitadel. Explicit env beats envFrom, so
these win over a zitadel-*-env Secret left listed after a provider switch.
*/}}
{{- define "istari-platform.fileservice.noZitadelEnv" -}}
{{- $provider := include "istari-platform.identityProvider" . -}}
{{- if and $provider (ne $provider "zitadel") -}}
- name: FILE_SERVICE_ZITADEL_DOMAIN
  value: ""
- name: FILE_SERVICE_FEATURE_FLAGS__IDENTITY_ROUTER_ACCEPT_ZITADEL_PATS
  value: "false"
{{- end -}}
{{- end }}

{{/*
Name of the Jaeger Service created by the subchart. Must mirror the subchart's own
`jaeger.fullname` helper (fullnameOverride, else nameOverride/release-name rules) so the name
stays in sync however the user overrides naming.
*/}}
{{- define "istari-platform.jaeger.fullname" -}}
{{- $jaegerValues := default dict .Values.jaeger -}}
{{- if $jaegerValues.fullnameOverride -}}
  {{- $jaegerValues.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
  {{- $jaegerName := default "jaeger" $jaegerValues.nameOverride -}}
  {{- if contains $jaegerName .Release.Name -}}
    {{- .Release.Name | trunc 63 | trimSuffix "-" -}}
  {{- else -}}
    {{- printf "%s-%s" .Release.Name $jaegerName | trunc 63 | trimSuffix "-" -}}
  {{- end -}}
{{- end -}}
{{- end }}

{{/*
In-cluster Jaeger OTLP gRPC URL. Resolves to `http://<jaeger-service-name>:4317` via the fullname helper above. Used by templates that auto-inject `OTEL_EXPORTER_OTLP_ENDPOINT` for gRPC exporters (fileservice) when `jaeger.enabled` is true.
*/}}
{{- define "istari-platform.jaeger.otlpUrl" -}}
{{- printf "http://%s:4317" (include "istari-platform.jaeger.fullname" .) -}}
{{- end }}

{{/*
In-cluster Jaeger OTLP HTTP URL. Resolves to `http://<jaeger-service-name>:4318` via the fullname helper above. Used by templates that auto-inject `OTEL_EXPORTER_OTLP_ENDPOINT` for OTLP/HTTP exporters (the Identity Service) when `jaeger.enabled` is true.
*/}}
{{- define "istari-platform.jaeger.otlpHttpUrl" -}}
{{- printf "http://%s:4318" (include "istari-platform.jaeger.fullname" .) -}}
{{- end }}

{{/*
Per-workload identity env, rendered (via "istari-platform.containerEnv") for the containers that
call it — the OTEL-emitting services fileservice, identity, mcp, and secure-connection (web, init,
and migration Job), the identity registration Jobs, and the API Gateway proxy. frontend and docs
render their env independently and receive no identity block. Always emits four downward-API
building blocks — POD_NAME,
POD_NAMESPACE, POD_UID (fieldRef) and a literal CONTAINER_NAME — so service code, third-party
sidecars, and users can enrich telemetry off them regardless of tracing. Container name has no
downward-API fieldRef, so CONTAINER_NAME is the literal `.containerName` the chart knows at
render time.

When `.otelDefaults`, it additionally sets a chart-default OTEL_SERVICE_NAME
(`<service>.<subservice>`) and OTEL_RESOURCE_ATTRIBUTES built from those `$(VAR)` blocks, so
traces carry accurate Kubernetes identity with zero user config. A user's own
OTEL_RESOURCE_ATTRIBUTES — set in `<service>.env` or `<service>.migrations.env`, and free to
reference the same `$(VAR)`s — overrides this default. The flag is "should the chart emit its
OTEL defaults": the OTEL-SDK services pass `jaeger.enabled`; the API Gateway passes its own
resolved tracing setting.

`$(VAR)` expands only against env defined earlier in the SAME container and NOT against values
delivered via `envFrom`, so these blocks must be explicit env and must precede any var that
references them. Callers do not invoke this directly — "istari-platform.containerEnv" renders it
FIRST, then the caller's env fragments, then dedupes.

Context: dict of "service", "subservice", "containerName", "otelDefaults".
*/}}
{{- define "istari-platform.workloadIdentityEnv" -}}
- name: POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: POD_NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: POD_UID
  valueFrom:
    fieldRef:
      fieldPath: metadata.uid
- name: CONTAINER_NAME
  value: {{ .containerName | quote }}
{{- if .otelDefaults }}
- name: OTEL_SERVICE_NAME
  value: {{ printf "%s.%s" .service .subservice | quote }}
- name: OTEL_RESOURCE_ATTRIBUTES
  value: "k8s.pod.name=$(POD_NAME),k8s.namespace.name=$(POD_NAMESPACE),k8s.pod.uid=$(POD_UID),k8s.container.name=$(CONTAINER_NAME)"
{{- end }}
{{- end }}

{{/*
Assemble and emit one container's complete `env` list. This is the single place the env-assembly
contract lives, shared by the containers that call it — the OTEL-emitting services (web, init,
and migration Job), the identity registration Jobs, and the API Gateway proxy (frontend and docs
render their env independently and receive no identity block):

  1. "istari-platform.workloadIdentityEnv" renders FIRST — the downward-API building blocks the
     rest reference, plus the chart OTEL defaults when `.otelDefaults`.
  2. Each fragment in `.extra` is concatenated after it, IN ORDER. A fragment is an
     already-resolved list of env maps (service `env`, `migrations.env`, a registration Job's
     `env`, natsEnv, trustedCertEnv, a bespoke proxy fragment, …). Put whatever must win on a
     duplicate name LAST — typically user/service env, then per-Job env.
  3. "istari-platform.dedupeEnv" collapses the result: each name appears once, first position,
     last value — so a later fragment overrides an earlier default, the building blocks stay
     ahead of the `$(VAR)`s that reference them (an override whose own value references a var
     defined later moves to its own position instead), and the manifest stays patchable by a
     client-side strategic merge (Argo CD's diff), which keys env by name and rejects duplicates.

Empty/absent fragments are skipped, so callers can `append` conditionally without emitting holes.

Context: dict of "service", "subservice", "containerName", "otelDefaults" (passed through to
workloadIdentityEnv) and "extra" (a list of env lists). Output: YAML for the deduped list; the
caller supplies the `env:` key and the `nindent`.
*/}}
{{- define "istari-platform.containerEnv" -}}
{{- $env := include "istari-platform.workloadIdentityEnv" (dict "service" .service "subservice" .subservice "containerName" .containerName "otelDefaults" .otelDefaults) | fromYamlArray -}}
{{- range $fragment := .extra -}}
{{- if $fragment }}{{- $env = concat $env $fragment -}}{{- end -}}
{{- end -}}
{{- include "istari-platform.dedupeEnv" $env -}}
{{- end }}

{{/*
Collapse an env list to unique names: each name is emitted once, at the position of its FIRST
occurrence, carrying the value of its LAST occurrence. Last-value matches kubelet (which resolves
a repeated env name to its last value) so a user entry still overrides an earlier chart default;
first-position keeps a name stable where the chart first placed it, so the downward-API building
blocks stay ahead of the `$(VAR)`-referencing vars even when a user overrides one of the blocks
(a later user POD_NAME/CONTAINER_NAME must NOT jump past the OTEL_RESOURCE_ATTRIBUTES that
references it, or Kubernetes leaves the reference an unexpanded literal). Emitting each name once
is also what makes the manifest patchable by a client-side strategic merge (Argo CD's diff),
which keys env by name and rejects duplicates.

The one exception: when the winning entry's literal `value` references a `$(VAR)` whose first
occurrence comes after the name's first position (say an `identity.env` override of a chart OIDC
var pointing at a var defined earlier in `identity.env`), the name is emitted at the position of
that winning entry instead, so the variable it references is defined ahead of it. It moves only
when that variable first occurs between the two positions, and a reference to a variable that
itself moves is not followed. `$$(` is an escape, not a reference.

Input: a list of env maps (each with a `name`). Output: YAML for the deduped list.
*/}}
{{- define "istari-platform.dedupeEnv" -}}
{{- $entries := . -}}
{{- $first := dict -}}
{{- $last := dict -}}
{{- range $k, $e := $entries -}}
{{- if not (hasKey $first $e.name) }}{{- $_ := set $first $e.name $k -}}{{- end -}}
{{- $_ := set $last $e.name $k -}}
{{- end -}}
{{- $out := list -}}
{{- range $k, $e := $entries -}}
{{- $i := index $first $e.name -}}
{{- $j := index $last $e.name -}}
{{- $w := index $entries $j -}}
{{- $pos := $i -}}
{{- if and (gt $j $i) (hasKey $w "value") -}}
{{- /* An earlier entry that references this name then sees it unexpanded; the override's own reference wins. */ -}}
{{- range $ref := regexFindAll `\$\$|\$\([^)]*\)` (toString $w.value) -1 -}}
{{- $m := trimSuffix ")" (trimPrefix "$(" $ref) -}}
{{- if and (hasKey $first $m) (gt (index $first $m) $i) (lt (index $first $m) $j) }}{{- $pos = $j -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- if eq $k $pos }}{{- $out = append $out $w -}}{{- end -}}
{{- end -}}
{{- toYaml $out -}}
{{- end }}

{{/*
Pod-template annotations for the chart's one-shot Jobs. Defaults `sidecar.istio.io/inject` to
"false" -- an injected sidecar never exits, so a one-shot Job pod with one never completes -- then
merges the caller's `podAnnotations` on top, so an operator can still override it (even back to
"true") or add their own. Input: the service's podAnnotations map (may be empty); output: YAML for
the annotations map, with the caller supplying the `annotations:` key.
*/}}
{{- define "istari-platform.jobPodAnnotations" -}}
{{- toYaml (merge (deepCopy (default (dict) .)) (dict "sidecar.istio.io/inject" "false")) -}}
{{- end }}

{{/*
Env that points common TLS/CA-bundle libraries at the mounted trusted-cert bundle. Injected
into every service container when `.Values.trustedCertBundle` is set. Centralized so the paths
stay in sync across web, init, and migration workloads.
*/}}
{{- define "istari-platform.trustedCertEnv" -}}
- name: GRPC_DEFAULT_SSL_ROOTS_FILE_PATH
  value: /usr/lib/ssl/cert.pem
- name: REQUESTS_CA_BUNDLE
  value: /usr/lib/ssl/cert.pem
- name: SSL_CERT_DIR
  value: /usr/lib/ssl/certs
- name: SSL_CERT_FILE
  value: /usr/lib/ssl/cert.pem
{{- end }}

{{/*
Resolved API Gateway base URL (scheme + host). The host is `common.apiFqdnOverride` when set,
otherwise derived as `api.<common.mainFqdn>`. `common.mainFqdn` is required (see validations.yaml),
so this always resolves; the empty-host guard below is retained only as defence. This is the one place
the chart deliberately derives one value from another — the whole domain surface flows from
`common.mainFqdn` by design. Inputs are scheme-less; the `https://` scheme is added here. Trailing
slashes and surrounding whitespace on the override are stripped, so <base>/registry never renders a
double slash.
*/}}
{{- define "istari-platform.apiGatewayUrl" -}}
{{- $common := .Values.common -}}
{{- $override := trimSuffix "/" (trim $common.apiFqdnOverride) -}}
{{- $mainFqdn := trim $common.mainFqdn -}}
{{- $host := "" -}}
{{- if $override -}}
{{- $host = $override -}}
{{- else if $mainFqdn -}}
{{- $host = printf "api.%s" $mainFqdn -}}
{{- end -}}
{{- if $host -}}
{{- printf "https://%s" $host -}}
{{- end -}}
{{- end }}

{{/*
The frontend's OIDC redirect URI (`https://<common.mainFqdn>`). `common.mainFqdn` is required, so
this always resolves; the guard below is retained only as defence.
*/}}
{{- define "istari-platform.frontendRedirectUri" -}}
{{- $mainFqdn := trim .Values.common.mainFqdn -}}
{{- if $mainFqdn -}}
{{- printf "https://%s" $mainFqdn -}}
{{- end -}}
{{- end }}

{{/*
The mcp OIDC redirect URI (`https://<mcp host>/auth/callback`), where the host is
`common.mcpFqdnOverride` or `mcp.<common.mainFqdn>`. `common.mainFqdn` is required, so the host
always resolves; the guard below is retained only as defence.
*/}}
{{- define "istari-platform.mcpRedirectUri" -}}
{{- $mainFqdn := trim .Values.common.mainFqdn -}}
{{- $mcpHost := trim .Values.common.mcpFqdnOverride -}}
{{- if and (not $mcpHost) $mainFqdn -}}
{{- $mcpHost = printf "mcp.%s" $mainFqdn -}}
{{- end -}}
{{- if $mcpHost -}}
{{- printf "https://%s/auth/callback" $mcpHost -}}
{{- end -}}
{{- end }}

{{/*
In-cluster base URLs for the platform's backend services, emitted into each backend's ConfigMap.
Always rendered in full, independent of which services a release enables.
*/}}
{{- define "istari-platform.internalServiceUrls" -}}
ISTARI_DIGITAL_REGISTRY_SERVICE_INTERNAL_URL: {{ printf "http://%s" (include "fileservice.fullname" .) | quote }}
ISTARI_DIGITAL_IDENTITY_SERVICE_INTERNAL_URL: {{ printf "http://%s" (include "identity.fullname" .) | quote }}
ISTARI_DIGITAL_MCP_SERVICE_INTERNAL_URL: {{ printf "http://%s" (include "mcp.fullname" .) | quote }}
ISTARI_DIGITAL_SECURE_CONNECTION_SERVICE_INTERNAL_URL: {{ printf "http://%s" (include "secure-connection.fullname" .) | quote }}
ISTARI_DIGITAL_API_GATEWAY_SERVICE_INTERNAL_URL: {{ printf "http://%s" (include "api-gateway.fullname" .) | quote }}
{{- end }}

{{/*
"true" when the registry, frontend and MCP ConfigMaps carry the identity-service toggle: always with
the API gateway, and without it whenever identity and client integration are on, so those services
refuse to start for want of an identity URL rather than silently using the identity provider.
*/}}
{{- define "istari-platform.clientIdentityToggle" -}}
{{- if or .Values.apiGateway.enabled (and .Values.identity.enabled .Values.identity.clientIntegration.enabled) }}true{{- end -}}
{{- end }}

{{/*
The provider identity-service runs: identity.oidc.provider, or an identity.env override
of it; see "identity.provider".
*/}}
{{- define "istari-platform.identityProvider" -}}
{{- include "identity.provider" .Values.identity -}}
{{- end }}

{{/*
identity.localAccounts.firstAdmin as JSON; read it with `include ... | fromJson`. Empty
when unset, since values reused from an older chart (--reuse-values) may lack the map.
*/}}
{{- define "istari-platform.firstAdmin" -}}
{{- $firstAdmin := dict -}}
{{- with .Values.identity.localAccounts }}{{- with .firstAdmin }}{{- $firstAdmin = . }}{{- end }}{{- end -}}
{{- toJson $firstAdmin -}}
{{- end }}

{{/*
"true" when the chart generates the first admin's password (firstAdmin.email set, no passwordSecret.name).
Empty otherwise; ensure-platform-admins leaves the Secret empty under an identity provider.
*/}}
{{- define "istari-platform.firstAdminPasswordGenerated" -}}
{{- $firstAdmin := include "istari-platform.firstAdmin" . | fromJson -}}
{{- $secretName := "" -}}
{{- with $firstAdmin.passwordSecret }}{{ $secretName = .name }}{{ end -}}
{{- if and $firstAdmin.email (not $secretName) }}true{{ end -}}
{{- end }}
