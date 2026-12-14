{{/*
Default name/prefix for embedder resources
*/}}
{{- define "embedder.fullname" -}}
    {{- if .Values.fullnameOverride }}
        {{- printf "%s-%s" .Values.fullnameOverride "embedder" | trunc 63 | trimSuffix "-" | replace "_" "-" }}
    {{- else }}
        {{- printf "%s-%s" .Release.Name "embedder" | trunc 63 | trimSuffix "-" | replace "_" "-" }}
    {{- end }}
{{- end }}
