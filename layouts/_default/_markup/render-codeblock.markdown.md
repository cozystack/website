{{- /* index.md: Markdown nested in a {{% %}} shortcode is rendered before the
  shortcode sees it; keep its code blocks as fences instead of highlighted HTML. */ -}}
```{{ .Type }}
{{ .Inner }}
```
