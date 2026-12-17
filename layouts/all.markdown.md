{{- /*
  Served as <page>/index.md for every English page, section, taxonomy and term
  (the markdown output format in hugo.yaml). The body is the page source with
  its shortcodes rendered, so it stays Markdown; a list page then lists its
  pages with their descriptions, as the HTML section index does.
*/ -}}
# {{ .Title }}

> For the complete documentation index, see [llms.txt]({{ "llms.txt" | absURL }}). Every page is available as Markdown at its URL followed by `index.md`.
{{ with .Description }}
{{ . }}
{{ end }}
{{ .RenderShortcodes }}
{{ with .Pages.ByWeight }}
## Pages in this section
{{ range . }}{{ $page := . }}{{ with .OutputFormats.Get "markdown" }}
- [{{ $page.Title }}]({{ .Permalink }}){{ with $page.Description }}: {{ . }}{{ end }}
{{- end }}{{ end }}
{{ end -}}
