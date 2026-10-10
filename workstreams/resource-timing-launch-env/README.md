# Resource aggregate timing launch environment

Development opt-in only. The normal menu helper copies the exact `PALCRAFT_RESOURCE_TIMING=aggregate` value into CrossOver's existing explicit raw-menu `--env` argument. Missing or empty values keep it disabled. Existing Steam, mouse ownership, SDK/Wine tracing and normal startup behavior are retained. No other variables or network routes are changed.

The preceding live build installed the two timing sources successfully, but its game process never inherited the switch: the explicit `--env` replaced `CX_ENV`. The absence of timing fields was retained as a failed enablement, not a zero cost result; no resource request was sent. The original normal save, title, quit and process waits completed.

The helper source was reviewed and parsed once without import or execution. A normal whole-package cold boot is required to prove the eleven aggregate buckets are present in actual game status before the next resource gameplay attempt. Source review does not prove live enablement or improved resource loading.
