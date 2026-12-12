# Releasing

1. Update `VERSION.txt`, `CHANGELOG.md`, `packaging/README.md`, and the installer version.
2. Run the non-UI tests.
3. Run the optional GPU smoke test.
4. Build release artifacts:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\packaging\Build-Release.ps1 -Version 1.0.1
```

5. Verify the silent installer:

```powershell
Start-Process .\release\ImageGen-Distribution-1.0.1\ImageGen-Setup-1.0.1.exe `
  -ArgumentList "/S", "/NoShortcuts", "/NoRegister", "/NoLaunch", "/D=$env:TEMP\ImageGenTest" `
  -Wait
```

6. Verify `SHA256SUMS.txt`.
7. Sign the executable with an Authenticode certificate.
8. Create a GitHub Release and upload the Setup EXE, portable ZIP, checksums and release notes.

Unsigned builds may trigger Windows SmartScreen warnings.
