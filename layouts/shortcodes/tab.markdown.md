{{- /* index.md form of tab.html: hands the raw tab body to tabs.markdown.md. */ -}}
{{- $content := trim .Inner "\n" -}}
{{- with .Get "codelang" }}{{ $content = printf "```%s\n%s\n```" . $content }}{{ end -}}
{{- .Parent.Scratch.Add "markdown-tabs" (slice (dict "name" (trim (.Get "name") " ") "content" $content)) -}}
