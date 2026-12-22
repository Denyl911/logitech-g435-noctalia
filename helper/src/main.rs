//! Headless helper for the Logitech G435 Noctalia plugin.
//!
//! Commands:
//!   g435d read [--force]     read battery over USB, JSON on stdout
//!   g435d volume-guard       move G435 hardware volume from max to max-1
//!   g435d status             device/audio/volume snapshot, JSON on stdout
//!
//! The USB sequence is the one verified in docs/PROTOCOL.md: enter the Realtek
//! bridge bootloader, query connection status before GET_BATTERY, set remote
//! mode 1 if the voltage is implausible, and always leave the bootloader.

mod audio;
mod device;
mod protocol;

use serde_json::json;

const VERSION: &str = env!("CARGO_PKG_VERSION");

const USAGE: &str = "\
g435d - headless helper for the Logitech G435 Noctalia plugin

Usage:
  g435d read [--force]       read battery (JSON); exits 3 if audio is playing
  g435d volume-guard        set G435 hardware playback volume to max-1
  g435d status               print device/audio/volume snapshot (JSON)
  g435d --help               show this help
  g435d --version            show version

Exit codes:
  0  success
  2  error (USB/HID/ALSA/no device)
  3  audio busy (read only; nothing was sent to the headset)
  64 usage error

Examples:
  g435d read | jq .
  g435d read --force | jq .     # may interrupt audio/mic for ~0.6 s
  g435d volume-guard | jq .
  g435d status | jq .
";

fn main() {
    let code = real_main();
    std::process::exit(code);
}

fn real_main() -> i32 {
    let mut args = std::env::args().skip(1);
    let Some(command) = args.next() else {
        eprint!("{USAGE}");
        return 64;
    };

    match command.as_str() {
        "--help" | "-h" => {
            print!("{USAGE}");
            0
        }
        "--version" | "-V" => {
            println!("g435d {VERSION}");
            0
        }
        "read" => read_command(args),
        "volume-guard" => volume_guard_command(args),
        "status" => status_command(args),
        other => {
            eprintln!("g435d: unknown command '{other}'");
            eprint!("{USAGE}");
            64
        }
    }
}

fn print_json(value: serde_json::Value) -> i32 {
    match serde_json::to_string(&value) {
        Ok(text) => {
            println!("{text}");
            0
        }
        Err(err) => {
            eprintln!("g435d: could not encode JSON: {err}");
            2
        }
    }
}

fn print_json_err(value: serde_json::Value) -> i32 {
    let code = print_json(value);
    if code == 0 { 2 } else { code }
}

fn read_command(args: impl Iterator<Item = String>) -> i32 {
    device::install_signal_handlers();
    let mut force = false;
    for arg in args {
        match arg.as_str() {
            "--force" | "-f" => force = true,
            "--help" | "-h" => {
                print!("{USAGE}");
                return 0;
            }
            other => {
                eprintln!("g435d read: unknown option '{other}'");
                return 64;
            }
        }
    }

    if !force && audio::headset_busy() {
        print_json(json!({
            "ok": false,
            "busy": true,
            "error": "audio_busy",
            "message": "audio is playing on the G435; not reading to avoid interrupting it",
        }));
        return 3;
    }

    match device::Reader::new().read_battery() {
        Ok(reading) => print_json(json!({
            "ok": true,
            "millivolts": reading.millivolts,
            "percent": reading.percent,
        })),
        Err(device::Error::NotFound) => print_json_err(json!({
            "ok": false,
            "error": "not_found",
            "message": "Logitech G435 dongle not found",
        })),
        Err(device::Error::HeadsetOff) => print_json_err(json!({
            "ok": false,
            "error": "headset_off",
            "message": "the dongle reports the headset as off or not connected",
        })),
        Err(device::Error::NoReply) => print_json_err(json!({
            "ok": false,
            "error": "no_reply",
            "message": "the dongle did not answer; replug it if this persists",
        })),
        Err(device::Error::Terminated) => print_json_err(json!({
            "ok": false,
            "error": "terminated",
            "message": "terminated by signal; dongle bootloader exit sent",
        })),
        Err(device::Error::Hid(err)) => print_json_err(json!({
            "ok": false,
            "error": "hid_error",
            "message": err.to_string(),
        })),
    }
}

fn volume_guard_command(mut args: impl Iterator<Item = String>) -> i32 {
    let Some(arg) = args.next() else {
        // no arguments: run the guard
        return run_volume_guard();
    };
    if args.next().is_some() {
        eprintln!("g435d volume-guard: takes no arguments");
        return 64;
    }
    match arg.as_str() {
        "--help" | "-h" => {
            print!("{USAGE}");
            0
        }
        other => {
            eprintln!("g435d volume-guard: unknown option '{other}'");
            64
        }
    }
}

fn run_volume_guard() -> i32 {
    match audio::volume_guard() {
        Ok(controls) => print_json(json!({
            "ok": true,
            "device": !controls.is_empty(),
            "changed": controls.iter().any(|control| control.changed),
            "controls": controls,
        })),
        Err(message) => print_json_err(json!({
            "ok": false,
            "error": "alsa",
            "message": message,
        })),
    }
}

fn status_command(mut args: impl Iterator<Item = String>) -> i32 {
    let Some(arg) = args.next() else {
        return run_status();
    };
    if args.next().is_some() {
        eprintln!("g435d status: takes no arguments");
        return 64;
    }
    match arg.as_str() {
        "--help" | "-h" => {
            print!("{USAGE}");
            0
        }
        other => {
            eprintln!("g435d status: unknown option '{other}'");
            64
        }
    }
}

fn run_status() -> i32 {
    let mut dongles = Vec::new();
    let api = match hidapi::HidApi::new() {
        Ok(api) => api,
        Err(err) => {
            return print_json_err(json!({
                "ok": false,
                "error": "hidapi",
                "message": err.to_string(),
            }));
        }
    };

    for device in api.device_list() {
        let (vid, pid) = (device.vendor_id(), device.product_id());
        if (vid, pid) == (0x046d, 0x0acb) || (vid, pid) == (0x046d, 0x0adf) {
            dongles.push(json!({
                "vendor_id": format!("0x{vid:04x}"),
                "product_id": format!("0x{pid:04x}"),
                "usage_page": format!("0x{:04x}", device.usage_page()),
            }));
        }
    }

    let volumes = match audio::volume_snapshot() {
        Ok(controls) => serde_json::Value::Array(
            controls
                .into_iter()
                .map(|control| serde_json::to_value(control).unwrap_or_else(|_| json!({})))
                .collect(),
        ),
        Err(message) => json!({ "error": message }),
    };

    print_json(json!({
        "ok": true,
        "helper": VERSION,
        "device": !dongles.is_empty(),
        "dongles": dongles,
        "audio_busy": audio::headset_busy(),
        "volumes": volumes,
    }))
}
