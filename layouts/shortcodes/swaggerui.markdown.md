{{- /* index.md form of Docsy's swaggerui: link the OpenAPI document itself. */ -}}
The API is described by the OpenAPI document [{{ path.Base (.Get "src") }}]({{ .Get "src" | absURL }}).
