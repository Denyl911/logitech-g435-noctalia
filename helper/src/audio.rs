//! ALSA state for the G435: whether it is streaming audio, and the hardware
//! playback volume that gates the headset's Volume+ key.

use std::fs;
use std::path::{Path, PathBuf};

use alsa::mixer::{Mixer, Selem, SelemChannelId};
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct VolumeControl {
    pub card: String,
    pub value: i64,
    pub max: i64,
    pub changed: bool,
}

/// `/proc/asound/cardN/usbid` is "vvvv:pppp" for USB sound cards.
fn cards() -> impl Iterator<Item = PathBuf> {
    fs::read_dir("/proc/asound")
        .into_iter()
        .flatten()
        .flatten()
        .map(|card| card.path())
        .filter(|path| {
            let usbid = fs::read_to_string(path.join("usbid")).unwrap_or_default();
            matches!(usbid.trim(), "046d:0acb" | "046d:0adf")
        })
}

fn card_name(path: &Path) -> Option<String> {
    path.file_name()?
        .to_str()?
        .strip_prefix("card")
        .map(str::to_owned)
}

/// True if any G435 playback PCM substream is RUNNING. Capture/microphone
/// streams are ignored: an open microphone is not audio playing.
pub fn headset_busy() -> bool {
    cards().any(|card| {
        let Ok(pcms) = fs::read_dir(&card) else {
            return false;
        };
        pcms.flatten()
            .filter(|p| is_playback_pcm(&p.path()))
            .filter_map(|p| fs::read_dir(p.path()).ok())
            .flat_map(|subs| subs.flatten())
            .filter_map(|sub| fs::read_to_string(sub.path().join("status")).ok())
            .any(|status| status.contains("RUNNING"))
    })
}

/// ALSA proc names playback PCM directories `pcmC0D0p` and capture ones
/// `pcmC0D0c`; only the playback direction should block a battery read.
fn is_playback_pcm(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .is_some_and(|name| name.starts_with("pcm") && name.ends_with('p'))
}

/// If `fix` is true, move any G435 playback volume at its maximum down one
/// step. The dongle drops Volume+ while its hardware volume is at 100 %;
/// max-1 is an inaudible -0.4 dB on this device and leaves room for the key.
fn controls(fix: bool) -> Result<Vec<VolumeControl>, String> {
    let mut out = Vec::new();
    let mut saw_card = false;

    for card in cards() {
        saw_card = true;
        let Some(card) = card_name(&card) else {
            continue;
        };
        let Ok(mixer) = Mixer::new(&format!("hw:{card}"), false) else {
            continue;
        };

        for selem in mixer.iter().filter_map(Selem::new) {
            if !selem.has_playback_volume() {
                continue;
            }
            let (_, max) = selem.get_playback_volume_range();
            if max <= 0 {
                continue;
            }
            let current = selem
                .get_playback_volume(SelemChannelId::mono())
                .unwrap_or(max);
            let at_max = current >= max;
            let mut changed = false;

            if at_max && fix && selem.set_playback_volume_all(max - 1).is_ok() {
                changed = true;
            }

            out.push(VolumeControl {
                card: card.clone(),
                value: if changed { max - 1 } else { current },
                max,
                changed,
            });
        }
    }

    if saw_card && out.is_empty() {
        return Err("no playback volume controls found on the G435".to_owned());
    }
    Ok(out)
}

/// Set the G435 hardware playback volume to max-1 where it is at max.
pub fn volume_guard() -> Result<Vec<VolumeControl>, String> {
    controls(true)
}

/// Read the current G435 playback volume without changing it.
pub fn volume_snapshot() -> Result<Vec<VolumeControl>, String> {
    controls(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn playback_pcm_only() {
        assert!(!is_playback_pcm(Path::new("/proc/asound/card0/pcmC0D0c")));
        assert!(is_playback_pcm(Path::new("/proc/asound/card0/pcmC0D0p")));
        assert!(!is_playback_pcm(Path::new("/proc/asound/card0/pcmC0D0p/sub0")));
    }
}
