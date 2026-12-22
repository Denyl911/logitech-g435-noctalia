# g435d — helper for the Logitech G435 Noctalia plugin

M1 delivers the native helper that a future Noctalia Luau plugin will call.
It reads the G435 battery through the LIGHTSPEED USB dongle and keeps the
hardware volume one step below maximum so the headset's **Volume+** key is not
dropped.

This is not the Noctalia plugin yet. The plugin will be M2; it will call this
helper and publish state to `noctalia.state`.

## What it does

```text
g435d read              read battery; JSON; exit 3 if audio is playing
g435d read --force      read battery even if audio is playing (may interrupt it ~0.6 s)
g435d volume-guard      set G435 hardware playback volume from max to max-1
g435d status            JSON snapshot: dongles, audio busy, ALSA volumes
```

`read` uses the verified `046d:0acb` sequence from the upstream project:

1. Enter the Realtek bridge bootloader.
2. Query remote connection status **before** `GET_BATTERY` (sending battery first can wedge the dongle).
3. If the voltage is implausible, set remote mode 1 and read again.
4. Always leave the bootloader, including on errors.

It supports `046d:0acb` (the upstream sequence; this build shares that code
and passes its protocol/unit tests, but the live USB open is blocked by
hidraw permissions until the udev rule is installed) and `046d:0adf`
(ported, not tested here).

The battery percentage is an estimate from resting Li-Po voltage:
4.2 V = 100 %, 3.4 V = 0 %. While charging, voltage rises and the estimate
reads higher than the real charge. There is no charging-state flag in the
protocol; show the millivolts alongside the percentage.

## Build and test

Requirements: Linux, Rust/Cargo, ALSA development headers, `hidapi`/libudev
available. On Arch/CachyOS the normal packages are sufficient.

```bash
make build        # cargo build --release
make test         # cargo test (protocol/unit tests)
make e2e          # build + end-to-end checks, including the audio-busy path
```

The e2e script plays a short tone to exercise the `busy` path. The idle
`read` needs the udev rule below; without it it will report `hid_error` /
permission denied and the e2e will print a skip.

## M1 verification

- `make build`, `make test` (5 protocol/unit tests), `cargo clippy --all-targets -- -D warnings` and `cargo fmt --check` pass.
- `make e2e` passes the CLI/status/volume-guard/idempotence/busy/`--force` exit-code checks. It skips the idle USB read in this session because `/dev/hidraw5` is still root-only and audio is busy on the G435.
- After `make install-udev` and with the G435 idle, `make e2e` should report the idle read; that is the last hardware check.

## Install

```bash
make install                  # ~/.local/bin/g435d (no root)
make install-udev             # sudo: udev rule for /dev/hidraw*
```

The udev rule grants the logged-in user access to the G435's hidraw node via
`uaccess`. It is the only root step; the helper itself does not need root.

Equivalent manual commands:

```bash
sudo cp packaging/70-logitech-g435.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger
```

After changing the rule, replug the headset or trigger the hidraw subsystem.

## Usage examples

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

The helper prints JSON on stdout for every outcome. Diagnostics go to stderr
only when `G435_DEBUG=1` is set (upstream HID traffic logging).

## Volume guard

PipeWire/PulseAudio often leave the ALSA playback volume at 175/175 (100 %).
The G435 firmware drops Volume+ at that point. `volume-guard` sets the G435
playback controls to `max - 1` (174/175, about -0.4 dB, inaudible) and reports
whether it changed anything. It only touches playback volume on cards with
`usbid` `046d:0acb` or `046d:0adf`.

The plugin will call this periodically while its `volume_guard` setting is on.
Disabling the guard lets the user keep hardware volume at 100 %, at the cost
of Volume+ not working.

## Protocol and recovery notes

- Every read enters and leaves the bootloader. A read that leaves the dongle in
  bootloader can stop audio; the helper always sends the exit command on the
  normal error paths, but a hard crash or power loss can still leave it in
  bootloader. Replug the headset in that case.
- Do not send `GET_BATTERY` as the first command after entering bootloader;
  the upstream project measured a wedge where the dongle acknowledged but
  returned no data until replug. This helper follows the safe order.
- If reads fail repeatedly, treat it as a replug/recovery case, not a retry
  loop.
- The dongle is USB 2.4 GHz only. This helper does not support the G435 over
  Bluetooth, and it does not support other Logitech headsets.

## Credits / license

Derived from [deddroid/logitech-g435-battery](https://github.com/deddroid/logitech-g435-battery)
(MIT). The `0x0ADF` framing and voltage curve are derived from
[portyporty/g435-battery-percentage](https://github.com/portyporty/g435-battery-percentage)
(MIT). See `LICENSE` and `THIRD-PARTY-NOTICES`. Protocol notes are in
`docs/PROTOCOL.md`.