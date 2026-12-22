# Changelog

## Unreleased

### Added

- `hide_when_no_headset` widget option: hide the bar widget while no headset
  is detected (dongle absent or headset off). Errors stay visible.

### Fixed

- Watchdog no longer starts a concurrent battery read when a helper times
  out blocked in a HID ioctl; the retry waits for the error backoff instead
  of keeping the dongle in the bootloader (could wedge PipeWire/WirePlumber
  enumeration of the G435 at boot).
- Helper always sends EXIT_BOOTLOADER via the session guard, including when
  ENTER_BOOTLOADER's ACK times out after the report was sent.
- Helper handles SIGTERM/SIGINT/SIGHUP during a battery read by aborting into
  the session guard, which always sends EXIT_BOOTLOADER instead of leaving
  the dongle in its bridge bootloader.
- First battery read is deferred 30 s after plugin load/enable/resume so
  WirePlumber can enumerate the G435 before the plugin enters the bridge
  bootloader; racing that enumeration wedged audio device discovery at boot.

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

### Fixed

- Helper busy detection ignores microphone/capture PCM, so normal reads no
  longer stall while only the mic is open.
- e2e targets the G435 sink, polls `audio_busy`, and treats USB/device errors
  as explicit skips, not passes; skips are summarized.
- Volume guard reports `no_device` when the headset is absent.
- Config changes start an immediate read; `low_battery` is clamped to 99 with
  a reachable recovery; widget/panel displays match.
- Shared widget/panel formatting; no hardcoded helper usage version; PKGBUILD
  documents the CFLAGS/LDFLAGS reset.

### Verification

- Helper unit tests: 6/6.
- Plugin harness: 148 checks, 0 failures.
- Package build/check: helper 6/6 and plugin 148/0; packaged plugin lint 0/0.
- Package extract smoke: helper `status` and packaged plugin lint pass.