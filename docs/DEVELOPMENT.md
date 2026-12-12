# Development

## Runtime

Primary target:

- Windows PowerShell 5.1
- .NET Framework WinForms
- ComfyUI HTTP API

PowerShell 7 is useful for tooling, but UI behavior must be verified with `powershell.exe`.

## Encoding

| Extension | Encoding | Line endings |
| --- | --- | --- |
| `.ps1` | UTF-8 with BOM | CRLF |
| `.cmd` | ASCII | CRLF |
| `.vbs` | ASCII | CRLF |
| `.md`, `.json`, `.yml` | UTF-8 | LF |

PowerShell 5.1 may misread Chinese text in BOM-less scripts. Windows Script Host rejects UTF-8 BOM in `.vbs` and `.cmd` files.

## Tests

```powershell
$env:IMAGEGEN_SKIP_UI = "1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```

UI-capable desktop environment:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1
```

GPU smoke test:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-App.ps1 -Full
```

## Adding a workflow

1. Export the ComfyUI API workflow.
2. Store it under `workflows/`.
3. Add prerequisite checks in `WorkflowOptimizer.ps1`.
4. Add node-level assertions to `tests/Test-App.ps1`.
5. Run a low-step GPU smoke test.

## Path handling

Do not hardcode local drive letters. Resolve paths from `$PSScriptRoot`, `$script:Root`, or the `IMAGEGEN_COMFYUI_ROOT` environment variable.
