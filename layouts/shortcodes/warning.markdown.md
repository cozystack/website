{{- /* index.md form of warning.html: a blockquote, no HTML. */ -}}
{{ replaceRE `(?m)^` "> " (printf "**%s** %s" (T "warning") (trim .Inner " \n")) }}
