{{- /* index.md form of caution.html: a blockquote, no HTML. */ -}}
{{ replaceRE `(?m)^` "> " (printf "**%s** %s" (T "caution") (trim .Inner " \n")) }}
