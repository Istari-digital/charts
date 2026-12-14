{{/*
Selector labels
*/}}
{{- define "embedder.selectorLabels" -}}
app.kubernetes.io/component: "embedder"
app.kubernetes.io/instance: {{ .Release.Name | quote }}
app.kubernetes.io/name: {{ include "istari-platform.name" . }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "embedder.labels" -}}
{{ include "embedder.selectorLabels" . }}
app.kubernetes.io/managed-by: "Helm"
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
helm.sh/chart: {{ include "istari-platform.chart" . }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- with .Values.embedder.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}
