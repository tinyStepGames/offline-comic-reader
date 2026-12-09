# Project-local Windows build compatibility patch

Based on super_native_extensions 0.9.1.

Change:
- cargokit/cmake/resolve_symlinks.ps1 uses
  Get-Item -LiteralPath $realPath -Force -ErrorAction Stop
  so hidden path components such as AppData can be resolved.

The upstream package license is retained in LICENSE.
No clipboard, network, or application-storage behavior is intentionally changed.
