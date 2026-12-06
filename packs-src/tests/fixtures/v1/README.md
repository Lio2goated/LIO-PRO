# Version 1 backup fixtures

- `genuine/` - made by `make-genuine-fixtures.ps1`, which runs the ORIGINAL version 1 apply code (commit d8cd118;
  same backup format as every released v1) against a simulated PC. The JSON is written by v1's own functions.
  Each `*.bom.json` is the same file with the byte order mark Windows PowerShell 5.1 writes. `pc-after-apply.json`
  is the simulated PC the backups are restored from.
- `windows/` - backups captured on real Windows with `capture-on-windows.ps1` (Windows Sandbox only).
  None captured yet: real-Windows fixture verification is NOT RUN. `test-v1-restore.ps1` picks up every
  `backup-*.json` placed here automatically.
