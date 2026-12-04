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
Each field emits only when non-empty, so an empty block adds nothing. The values
pass through unchecked: identity-service validates them at startup and reports
every bad one.
*/}}
{{- define "identity.oidcEnv" -}}
{{- $oidc := .oidc -}}
{{- with $oidc.provider }}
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
{{- with $oidc.clientAuthMethod }}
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
The first admin's email and password as env entries, none unless email is set. Takes the root context. The
secretKeyRef is optional so that identity-service, not the kubelet, reports a missing Secret.
*/}}
{{- define "identity.firstAdminEnv" -}}
{{- $email := dig "localAccounts" "firstAdmin" "email" "" .Values.identity -}}
{{- if $email }}
{{- $passwordSecret := dig "localAccounts" "firstAdmin" "passwordSecret" dict .Values.identity -}}
{{- $secretName := required "identity.localAccounts.firstAdmin.passwordSecret.name is required when identity.localAccounts.firstAdmin.email is set: set it to a Secret in the release's namespace holding the first admin's password" $passwordSecret.name }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_FIRST_ADMIN_EMAIL
  value: {{ $email | quote }}
- name: ISTARI_DIGITAL_IDENTITY_SERVICE_FIRST_ADMIN_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ $secretName | quote }}
      key: {{ $passwordSecret.key | quote }}
      optional: true
{{- end }}
{{- end }}
