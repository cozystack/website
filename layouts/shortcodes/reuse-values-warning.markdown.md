{{- /* index.md form of reuse-values-warning.html. */ -}}
> Do not use `--reuse-values` when upgrading the Cozystack operator. The Helm chart values contain hardcoded references to the platform OCI repository. Reusing old values would result in the operator pointing to old package versions.
>
> If you have custom values (e.g., `disableTelemetry`), pass them explicitly with `--set`.
