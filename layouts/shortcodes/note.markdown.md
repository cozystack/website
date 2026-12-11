{{- /* index.md form of note.html: a blockquote, no HTML. */ -}}
{{ replaceRE `(?m)^` "> " (printf "**%s** %s" (T "note") (trim .Inner " \n")) }}
