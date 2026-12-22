# G435 Battery — Noctalia plugin

Battery and volume guard for the Logitech G435 Wireless Gaming Headset on
Linux with [Noctalia](https://noctalia.dev). The plugin reads the battery
through the LIGHTSPEED USB dongle, keeps the hardware volume one step below
maximum so the headset's **Volume+** key is not dropped, and shows the result
in the bar.

Current release: **0.1.0** (release candidate). See [CHANGELOG](CHANGELOG.md).

## Features

- Battery percentage and resting millivolts from the G435 dongle (`046d:0acb`;
  `046d:0adf` is ported but not tested here).
- Clear bar states: `ok`, `busy` (audio playing), `reading`, `no_device`,
  `error`, and `missing_helper`.
- Hardware volume guard: sets the G435 playback volume to `max - 1`
  (174/175, about -0.4 dB) while enabled, so `Volume+` is not dropped at
  100%.
- Low-battery notification with a 5-point recovery hysteresis; notification
  is opt-out via settings.
- Optional error notifications, de-duplicated by message.
- Forced refresh (`read --force`) that works even while audio is playing,
  with a warning that it can interrupt audio/microphone for about 0.6 s.
- Normal refreshes wait while audio is playing instead of interrupting it.
- Panel with details and refresh actions.
- Bar tooltip with state, battery, voltage, last update, audio state, volume
  guard, and errors.

This is not a charging indicator: the protocol has no charging-state flag.
The battery percentage is an estimate from resting Li-Po voltage
(4.2 V = 100 %, 3.4 V = 0 %); while charging the estimate reads high. Show
the millivolts alongside the percentage.

The plugin does not expose the G435 microphone-mute button state; that state
is not reported by the headset/host interface.

## Requirements

- Linux with Noctalia v5.8 or a compatible plugin API 43 host.
- Rust/Cargo, ALSA development headers, `hidapi`/libudev for building the
  helper. On Arch/CachyOS the normal packages are sufficient.
- The G435 connected through its USB 2.4 GHz dongle. Bluetooth is not
  supported, and other Logitech headsets are not supported.
- The udev rule for the G435 hidraw node (the only root step). The helper
  and plugin otherwise run as the user.

## Install

### 1. Build and install the helper

From this repository:

```bash
make build          # cargo build --release
make install        # installs ~/.local/bin/g435d (no root)
```

The plugin finds `g435d` on `PATH`, or falls back to
`~/.local/bin/g435d`.

Install the udev rule so the logged-in user can open the G435 hidraw node:

```bash
make install-udev   # sudo: installs packaging/70-logitech-g435.rules
```

Equivalent manual commands:

```bash
sudo cp packaging/70-logitech-g435.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger
```

Replug the G435 (or trigger the hidraw subsystem) after changing the rule.
The helper itself does not need root.

### 2. Install/enable the plugin

Copy the `g435-battery` directory to your Noctalia plugin directory, for
example:

```text
$XDG_DATA_HOME/noctalia/plugins/Denyl911/g435-battery/
```

(use the plugin path expected by your Noctalia build; the canonical id is
`Denyl911/g435-battery`). Then enable it and add the `g435` widget to a bar:

```bash
noctalia msg plugins enable Denyl911/g435-battery
```

For local development, keep the plugin in the repository and add it as a
plugin path/source, or reload it after edits. Manifest changes need a config
reload; `.luau` edits hot-reload. Verify the live bar/widget, not only the
files: if the widget is missing, check the log and the full
`Denyl911/g435-battery:g435` entry key.

## Configuration

Plugin settings:

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `poll_seconds` | int | 900 | Battery read interval while idle (60–3600). |
| `volume_guard` | bool | true | Keep G435 playback at `max - 1`. |
| `low_battery` | int | 15 | Low-battery threshold (1–99). |
| `notify_low` | bool | true | Show the low-battery notification. |
| `notify_errors` | bool | false | Show de-duplicated error notifications. |

Widget settings:

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `show_percentage` | bool | true | Show the percentage in the bar. |
| `glyph` | glyph | battery | Bar glyph. |
| `show_voltage` | bool | true | Show millivolts in the tooltip. |
| `hide_when_no_headset` | bool | false | Hide the bar widget while no headset is detected (dongle absent or headset off). Errors stay visible. |

The service wakes every 2 s; battery reads are throttled by `poll_seconds`
and skipped while audio is playing. Clicking the widget opens the panel.
The panel's **Refresh** requests a normal read (it waits while audio is
playing); **Force refresh** asks for confirmation and runs `read --force`,
which can interrupt audio/microphone for about 0.6 s.

## Panel

Click the bar widget to open the G435 panel. It shows the current state,
battery/voltage, last-update age, audio state, volume-guard state, helper
availability, poll interval and low-battery threshold, plus errors and
install hints. **Refresh** requests a normal read (waits while audio plays);
**Force refresh** requires a second click and runs `g435d read --force`.
The panel reads the service snapshot only; it does not call the helper.

## Helper commands

```text
g435d read              read battery; JSON; exit 3 if audio is playing
g435d read --force      read battery even if audio is playing (may interrupt ~0.6 s)
g435d volume-guard      set G435 hardware playback volume from max to max-1
g435d status            JSON snapshot: dongles, audio busy, ALSA volumes
```

Examples:

```bash
$ g435d read | jq .
{
  "ok": true,
  "millivolts": 4146,
  "percent": 95
}

$ g435d read; echo $?
0

# Audio playing on the G435:
$ g435d read; echo $?
{"ok":false,"busy":true,"error":"audio_busy",...}
3

$ g435d volume-guard | jq .
{
  "ok": true,
  "device": true,
  "changed": true,
  "controls": [
    { "card": "0", "value": 174, "max": 175, "changed": true }
  ]
}
```

Exit codes: `0` success, `2` error, `3` audio busy (read only), `64` usage.
The helper prints JSON on stdout for every outcome, including errors. Usage
and unknown-option messages go to stderr and exit 64; USB/ALSA diagnostics go
to stderr only when `G435_DEBUG=1` is set.

## Volume guard

PipeWire/PulseAudio often leave the ALSA playback volume at 175/175 (100 %).
The G435 firmware drops `Volume+` at that point. The guard sets the G435
playback controls to `max - 1` (174/175, about -0.4 dB, inaudible) and reports
whether it changed anything. It only touches playback volume on cards with
`usbid` `046d:0acb` or `046d:0adf`.

Disabling the guard lets you keep hardware volume at 100 %, at the cost of
`Volume+` not working. If you intentionally set 175, the guard may bring it
back to 174 while enabled.

## Behavior and limitations

- Every battery read enters and leaves the Realtek bridge bootloader. A read
  that leaves the dongle in bootloader can stop audio; the helper sends the
  exit command on normal error paths, but a hard crash/power loss can leave
  it in bootloader. Replug the headset in that case.
- Do not send `GET_BATTERY` as the first command after entering bootloader;
  the upstream project measured a wedge where the dongle acknowledged but
  returned no data until replug. The helper follows the safe order.
- Normal reads wait while audio is playing and retry; forced reads may
  interrupt audio/microphone for about 0.6 s.
- The service stops reads while suspended; on resume it clears a stale
  in-flight read and refreshes after a 30 s delay (the first read after
  load/enable waits the same, so PipeWire/WirePlumber can enumerate the
  dongle before any bootloader session). A watchdog abandons reads that never report
  back, ignores their late callbacks, and schedules the next attempt after a
  backoff — it never runs a second helper while the previous one may still
  be blocked in a HID ioctl, which would keep the dongle in the bootloader.
- Low/error notifications latch: low battery returns after recovery above
  threshold + 5, errors are de-duplicated by message, and a config change
  resets the latches and starts a fresh read. Latches survive service restarts.
- If reads fail repeatedly, treat it as a replug/recovery case, not a retry
  loop.
- The battery estimate is from voltage, not coulomb counting; there is no
  charging-state flag.
- The dongle is USB 2.4 GHz only. Bluetooth is not supported, and other
  Logitech headsets are not supported.
- The G435 microphone-mute button state is not exposed by the headset/host
  interface; do not expect a mic-mute value from this plugin.

## Development and tests

```bash
make build           # cargo build --release
make test            # cargo test (protocol/unit tests)
make e2e             # build + helper e2e, including busy/--force
luajit tests/run_plugin_tests.lua   # Luau service/widget tests
noctalia plugins lint g435-battery  # manifest/settings lint
```

`make e2e` exercises the CLI, status, volume guard, busy, and forced-read
paths. The idle USB read is skipped when audio is still playing or the hidraw
permission/udev rule is not active; the script prints the reason. With the
G435 idle and the udev rule installed, it should report the idle read.

Protocol/recovery notes are in `docs/PROTOCOL.md`. The plugin tests use a
simulated `noctalia` environment; the helper e2e uses the real device when
available.

## Packaging

`packaging/PKGBUILD` builds the helper, plugin and udev rule as one Arch
package (`g435-battery`); `packaging/SRCINFO` is generated with
`makepkg --printsrcinfo`. The release tarball is
`packaging/g435-battery-0.1.0.tar.gz`. Build and install it with:

```bash
cd packaging
makepkg -f
sudo pacman -U g435-battery-0.1.0-1-x86_64.pkg.tar.zst
```

The package installs `/usr/bin/g435d`, the plugin under
`/usr/share/noctalia/plugins/Denyl911/g435-battery`, and the udev rule.
Rebuild the tarball and SRCINFO when the source changes.

## Credits / license

Derived from [deddroid/logitech-g435-battery](https://github.com/deddroid/logitech-g435-battery)
(MIT). The `0x0ADF` framing and voltage curve are derived from
[portyporty/g435-battery-percentage](https://github.com/portyporty/g435-battery-percentage)
(MIT). See `LICENSE` and `THIRD-PARTY-NOTICES`. The panel and packaging are
implemented; see Packaging.