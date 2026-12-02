{{/*
Registry-service env when the provider is set and is not zitadel. Explicit env beats envFrom, so
these win over a zitadel-*-env Secret left listed after a provider switch.
*/}}
{{- define "istari-platform.fileservice.noZitadelEnv" -}}
{{- $provider := include "istari-platform.identityProvider" . -}}
{{- if and $provider (ne $provider "zitadel") -}}
- name: ISTARI_DIGITAL_ZITADEL_ISSUER
  value: ""
- name: ISTARI_DIGITAL_ZITADEL_INTERNAL_URL
  value: ""
- name: FILE_SERVICE_ZITADEL_DOMAIN
  value: ""
- name: FILE_SERVICE_FEATURE_FLAGS__IDENTITY_ROUTER_ACCEPT_ZITADEL_PATS
  value: "false"
{{- end -}}
{{- end }}
