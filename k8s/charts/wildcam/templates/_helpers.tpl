{{- define "wildcam.fullname" -}}
{{ .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "wildcam.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "wildcam.labels" -}}
{{ include "wildcam.selectorLabels" . }}
app.kubernetes.io/version: {{ .Values.image.tag | default .Chart.AppVersion | quote }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* "/sea" (validated: must start with "/" and not end with one) */}}
{{- define "wildcam.pathPrefix" -}}
{{- $p := required "pathPrefix is required, e.g. /sea" .Values.pathPrefix }}
{{- if or (not (hasPrefix "/" $p)) (hasSuffix "/" $p) }}
{{- fail (printf "pathPrefix %q must start with / and not end with /" $p) }}
{{- end }}
{{- $p }}
{{- end }}
