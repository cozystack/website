{{- /* index.md form of Docsy's alert: a blockquote, no HTML. */ -}}
{{- $body := trim .Inner "\n" -}}
{{- with .Get "title" }}{{ $body = printf "**%s**\n\n%s" . $body }}{{ end -}}
{{ replaceRE `(?m)^` "> " $body }}
