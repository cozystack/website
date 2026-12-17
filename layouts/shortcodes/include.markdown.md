{{- /* index.md form of include.html: the file's own Markdown. RenderString
  would turn it into HTML, so tab markup, the only shortcode in these files,
  is rewritten by hand. shortcut: other shortcodes stay as source text; render
  them here if an included file starts using one. */ -}}
{{- $filePath := path.Join "content/en" (.Get 0) -}}
{{- if fileExists $filePath -}}
{{- $md := readFile $filePath -}}
{{- $md = replaceRE `\{\{[<%] *tab name="([^"]*)" *[%>]\}\}` "**$1**" $md -}}
{{- replaceRE `\{\{[<%] */?tabs?\b[^}]*[%>]\}\}\n?` "" $md -}}
{{- else -}}
{{- errorf "Include file not found: %s" $filePath -}}
{{- end -}}
