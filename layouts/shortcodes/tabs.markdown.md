{{- /* index.md form of tabs.html: each tab as a bold heading and its body. */ -}}
{{- if .Inner }}{{ end -}}
{{- range .Scratch.Get "markdown-tabs" }}
**{{ .name }}**

{{ .content }}
{{ end -}}
