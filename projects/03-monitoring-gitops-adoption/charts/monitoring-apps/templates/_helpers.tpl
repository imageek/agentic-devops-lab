{{/*
The environment, checked: values files exist only for staging and prod, so
anything else would make Argo CD fail on a missing file at sync time.
*/}}
{{- define "monitoring-apps.env" -}}
{{- if not (has .Values.env (list "staging" "prod")) -}}
{{- fail (printf "env must be staging or prod, got %q" .Values.env) -}}
{{- end -}}
{{- .Values.env -}}
{{- end -}}

{{/*
valueFiles for one app: its common file, then its environment's file.
$values is the Git source with `ref: values`.
*/}}
{{- define "monitoring-apps.valueFiles" -}}
{{- $dir := printf "$values/%s/values/%s" .root.Values.path .app -}}
- {{ $dir }}/common.yaml
- {{ $dir }}/{{ include "monitoring-apps.env" .root }}.yaml
{{- end -}}

{{/* The Git source that the valueFiles' $values refers to. */}}
{{- define "monitoring-apps.valuesSource" -}}
- repoURL: {{ .Values.repoURL }}
  targetRevision: {{ .Values.revision }}
  ref: values
{{- end -}}
