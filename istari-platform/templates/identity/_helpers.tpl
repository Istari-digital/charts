{{/*
identity.oidc.* -> explicit env entries for the identity web container. Takes the
identity service values (.Values.identity). Emitted as explicit `env` (not the
ConfigMap) so each value wins over any key of the same name in `secretName`:
envFrom applies the Secret after the ConfigMap, but an explicit `env` entry beats
both. That removes the "a stale OIDC key in the Secret silently overrides the
values" foot-gun — the values are authoritative for the non-secret OIDC config.
The client secret / private key stay Secret-only (OIDC_CLIENT_SECRET /
OIDC_PRIVATE_KEY).

Reads the identity.oidc.* fields directly — values.yaml is the source of truth
for their defaults (per AGENTS.md), so the template adds no fallbacks of its own.
Each field emits only when non-empty, so an empty block adds nothing. provider
and clientAuthMethod are validated against the supported enums, so a typo fails
`helm template` rather than the running pod. What a provider requires of the
other fields (Entra's, for one) is left to identity-service, which checks it at
startup.
*/}}
{{- define "identity.oidcEnv" -}}
{{- $oidc := .oidc -}}
{{- $provider := $oidc.provider -}}
{{- if and $provider (not (has $provider (list "local" "zitadel" "keycloak" "entra" "okta" "pingfederate" "lastwall" "google"))) }}{{- fail (printf "identity.oidc.provider must be one of local, zitadel, keycloak, entra, okta, pingfederate, lastwall, google, got %q" $provider) }}{{- end }}
{{- $authMethod := $oidc.clientAuthMethod -}}
{{- if and $authMethod (not (has $authMethod (list "private_key_jwt" "client_secret_basic" "client_secret_post"))) }}{{- fail (printf "identity.oidc.clientAuthMethod must be one of private_key_jwt, client_secret_basic, client_secret_post, got %q" $authMethod) }}{{- end }}
{{- with $provider }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_PROVIDER
  value: {{ . | quote }}
{{- end }}
{{- with $oidc.issuer }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_OIDC_ISSUER
  value: {{ . | quote }}
{{- end }}
{{- with $oidc.clientId }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_OIDC_CLIENT_ID
  value: {{ . | quote }}
{{- end }}
{{- with $authMethod }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_OIDC_CLIENT_AUTH_METHOD
  value: {{ . | quote }}
{{- end }}
{{- with $oidc.scopes }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_OIDC_SCOPES
  value: {{ . | quote }}
{{- end }}
{{- with $oidc.defaultTenantId }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_JWT_DEFAULT_TENANT_ID
  value: {{ . | quote }}
{{- end }}
{{- end }}

{{/*
"true" when values name no sign-in provider: identity.oidc.provider is empty and identity.env sets
neither ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_PROVIDER nor its deprecated synonym
ISTARI_DIGITAL_IDENTITY_SERVICE_IDP_PROVIDER with a non-empty value or a valueFrom (an empty entry
leaves the chart's Zitadel fallback in place). identity-service then runs Zitadel, the default this
chart is deprecating. A provider set only in a Secret or ConfigMap is invisible here, so it counts as unset.
Takes the identity service values (.Values.identity).
*/}}
{{- define "identity.providerUnset" -}}
{{- /* Last entry per name wins, as istari-platform.dedupeEnv renders it into the Deployment. */ -}}
{{- $last := dict -}}
{{- range .env }}{{- $_ := set $last (toString .name) . -}}{{- end }}
{{- $named := false -}}
{{- range $name := list "ISTARI_DIGITAL_IDENTITY_SERVICE_SIGN_IN_PROVIDER" "ISTARI_DIGITAL_IDENTITY_SERVICE_IDP_PROVIDER" }}
{{- $e := index $last $name | default dict -}}
{{- if or (toString ($e.value | default "")) $e.valueFrom }}{{- $named = true -}}{{- end }}
{{- end }}
{{- if not (or .oidc.provider $named) }}true{{- end }}
{{- end }}
