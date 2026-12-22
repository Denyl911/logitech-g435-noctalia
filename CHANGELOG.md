# Changelog

## 0.1.0 — 2026-12-22 (release candidate)

### Added

- `g435d` helper with battery reads, audio-busy handling, forced reads, volume
  guard, status output and the documented JSON/exit-code contract.
- Noctalia plugin with a bar widget, headless service, low/error notification
  latches, volume guard, and recovery/replug behavior.
- G435 details panel with battery/voltage, audio, volume guard, helper, poll
  interval, low threshold, errors and install hints; guarded normal/forced
  refresh actions.
- Suspend/resume handling, stale-read watchdog and stale-callback suppression.
- Packaging: Arch `PKGBUILD`/`SRCINFO`, release tarball, 960x540 WebP thumbnail,
  and README install/package instructions.

### Verification

- Helper unit tests: 5/5.
- Plugin harness: 104 checks, 0 failures.
- Package build/check: helper 5/5 and plugin 104/0; packaged plugin lint 0/0.
- Package extract smoke: helper `status` and packaged plugin lint pass.