//! AirPods and Beats (2.0.4): the left / right / case batteries for the connect pop-up.
//!
//! Windows itself only reports one battery level for AirPods (the hands-free one, through
//! SetupAPI — see [`crate::devices`]). The earbuds also broadcast a Bluetooth LE "proximity
//! pairing" message (Apple's manufacturer data, company 0x004C, type 0x07) a few times a
//! second while the case is open or they are in use. That message carries each earbud's
//! level and the case's in steps of 10 %, and which of them are charging. It is not
//! encrypted, so anyone's AirPods nearby can be heard: [`best`] keeps the strongest one, and
//! only when it is close (a strong signal). The message also names the model (Apple's
//! Bluetooth product id), so each model gets its own pop-up.
//!
//! [`parse`] and [`best`] are plain functions, tested on any OS; [`scan`] listens on Windows.
use serde::{Deserialize, Serialize};

/// One proximity-pairing message, decoded.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PodsStatus {
    /// Apple's Bluetooth product id, e.g. 0x2014 = AirPods Pro (2nd generation).
    pub product: u16,
    /// 0..=100 in steps of 10; `None` = not reported (out of the case and asleep, or missing).
    pub left: Option<u8>,
    pub right: Option<u8>,
    pub case: Option<u8>,
    pub left_charging: bool,
    pub right_charging: bool,
    pub case_charging: bool,
    /// Signal strength in dBm (higher = closer); 0 when unknown.
    pub rssi: i16,
}

/// Which pop-up to show. Each AirPods model has its own drawing and colours; anything else
/// (Beats, other headphones) gets no pop-up, it just connects as usual.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Model {
    #[serde(rename = "airpods1")]
    AirPods1,
    #[serde(rename = "airpods2")]
    AirPods2,
    #[serde(rename = "airpods3")]
    AirPods3,
    #[serde(rename = "airpods4")]
    AirPods4,
    #[serde(rename = "airpods4_anc")]
    AirPods4Anc,
    #[serde(rename = "airpods5")]
    AirPods5,
    #[serde(rename = "pro1")]
    Pro1,
    #[serde(rename = "pro2")]
    Pro2,
    #[serde(rename = "pro3")]
    Pro3,
    #[serde(rename = "max")]
    Max,
    /// AirPods we can't tell apart (a new model, or nothing heard): the generic drawing.
    #[serde(rename = "unknown")]
    Unknown,
}

impl Model {
    /// The key the pop-up page draws by (`src/podsart.js`).
    pub fn key(self) -> &'static str {
        match self {
            Model::AirPods1 => "airpods1",
            Model::AirPods2 => "airpods2",
            Model::AirPods3 => "airpods3",
            Model::AirPods4 => "airpods4",
            Model::AirPods4Anc => "airpods4_anc",
            Model::AirPods5 => "airpods5",
            Model::Pro1 => "pro1",
            Model::Pro2 => "pro2",
            Model::Pro3 => "pro3",
            Model::Max => "max",
            Model::Unknown => "unknown",
        }
    }
}

/// Apple's Bluetooth product id (the same number Windows shows in the device's hardware
/// id, `PID&2014`), to model. `None` = not AirPods (Beats and others: no pop-up).
pub fn model_for(product: u16) -> Option<Model> {
    Some(match product {
        0x2002 => Model::AirPods1,
        0x200F => Model::AirPods2,
        0x2013 => Model::AirPods3,
        0x2019 => Model::AirPods4,
        0x201B => Model::AirPods4Anc,
        0x2030 | 0x2036 => Model::AirPods5,
        0x200E => Model::Pro1,
        0x2014 | 0x2024 => Model::Pro2,
        0x2027 => Model::Pro3,
        0x200A | 0x201F | 0x202D => Model::Max,
        _ => return None,
    })
}

/// The model from the name Windows shows, when no broadcast was heard. Names rarely carry
/// the generation ("AirPods Pro" is any Pro), so this only tells Pro / Max / plain apart.
pub fn model_for_name(name: &str) -> Model {
    let n = name.to_lowercase();
    if n.contains("max") {
        Model::Max
    } else if n.contains("pro 3") {
        Model::Pro3
    } else if n.contains("pro 2") || n.contains("pro (2") {
        Model::Pro2
    } else if n.contains("pro") {
        Model::Pro1
    } else {
        Model::Unknown
    }
}

/// AirPods, by the name Windows shows ("阿翔的 AirPods Pro"). Beats and other headphones are
/// not: they just connect.
pub fn is_pods_name(name: &str) -> bool {
    name.to_lowercase().contains("airpods")
}

/// A 4-bit level: 0..=10 are tenths, 15 means "not reported"; anything else is noise.
fn level(nibble: u8) -> Option<u8> {
    (nibble <= 10).then_some(nibble * 10)
}

/// Decode Apple manufacturer data (the bytes after the 0x004C company id). `None` for any
/// other kind of Apple message (iPhones, Macs and Watches send others all the time).
pub fn parse(data: &[u8], rssi: i16) -> Option<PodsStatus> {
    // [0] type 0x07, [1] length, [2] prefix, [3..5] model, [5] status, [6] earbuds, [7] case.
    if data.len() < 8 || data[0] != 0x07 || (data[1] as usize) + 2 < 8 {
        return None;
    }
    let product = u16::from_le_bytes([data[3], data[4]]);
    // Bit 0x20 of the status says which earbud is sending: the halves of the level byte and
    // the charging bits swap sides with it.
    let flipped = data[5] & 0x20 == 0;
    let (hi, lo) = (data[6] >> 4, data[6] & 0x0f);
    let (left, right) = if flipped { (hi, lo) } else { (lo, hi) };
    let charge = data[7] >> 4;
    let case = data[7] & 0x0f;
    let (left_bit, right_bit) = if flipped { (0b10, 0b01) } else { (0b01, 0b10) };
    let status = PodsStatus {
        product,
        left: level(left),
        right: level(right),
        case: level(case),
        left_charging: charge & left_bit != 0,
        right_charging: charge & right_bit != 0,
        case_charging: charge & 0b100 != 0,
        rssi,
    };
    // Beats and others, or nothing reported at all: not for the pop-up.
    (model_for(product).is_some() && (status.left.is_some() || status.right.is_some() || status.case.is_some()))
        .then_some(status)
}

/// Weaker than this (dBm) is someone else's, a room away. AirPods on the desk next to the
/// computer, or in the user's ears, are usually -40 to -60.
pub const NEAR_RSSI: i16 = -68;

/// The heard message to show: the strongest one close enough. With a `hint` (the model the
/// connected device's name points to), one that fits it wins over a stronger one that doesn't:
/// Pro for "Pro", Max for "Max", plain AirPods for a plain name.
pub fn best(heard: &[PodsStatus], hint: Option<Model>) -> Option<PodsStatus> {
    let near = || heard.iter().filter(|s| s.rssi >= NEAR_RSSI || s.rssi == 0);
    let strongest = |it: &mut dyn Iterator<Item = &PodsStatus>| it.max_by_key(|s| s.rssi).cloned();
    if let Some(hint) = hint {
        let family = |m: Model| match m {
            Model::Pro1 | Model::Pro2 | Model::Pro3 => 1,
            Model::Max => 2,
            _ => 0,
        };
        let mut same = near().filter(|s| model_for(s.product).is_some_and(|m| family(m) == family(hint)));
        if let Some(s) = strongest(&mut same) {
            return Some(s);
        }
    }
    strongest(&mut near())
}

/// Listen for proximity-pairing messages for `secs` seconds; every one heard, in order.
/// Windows only (empty elsewhere, or when Bluetooth is off or missing). Blocks the caller.
pub fn scan(secs: u64) -> Vec<PodsStatus> {
    #[cfg(windows)]
    {
        windows::scan(secs).unwrap_or_default()
    }
    #[cfg(not(windows))]
    {
        let _ = secs;
        Vec::new()
    }
}

#[cfg(windows)]
mod windows {
    use super::{parse, PodsStatus};
    use std::sync::{Arc, Mutex};
    use windows::core::{Ref, Result};
    use windows::Devices::Bluetooth::Advertisement::{
        BluetoothLEAdvertisementReceivedEventArgs, BluetoothLEAdvertisementWatcher, BluetoothLEScanningMode,
    };
    use windows::Foundation::TypedEventHandler;
    use windows::Storage::Streams::DataReader;

    const APPLE: u16 = 0x004C;

    fn read(args: &BluetoothLEAdvertisementReceivedEventArgs, out: &Mutex<Vec<PodsStatus>>) -> Result<()> {
        let rssi = args.RawSignalStrengthInDBm()?;
        let list = args.Advertisement()?.GetManufacturerDataByCompanyId(APPLE)?;
        for item in list {
            let buf = item.Data()?;
            let reader = DataReader::FromBuffer(&buf)?;
            let mut bytes = vec![0u8; reader.UnconsumedBufferLength()? as usize];
            reader.ReadBytes(&mut bytes)?;
            if let Some(status) = parse(&bytes, rssi) {
                if let Ok(mut v) = out.lock() {
                    if v.len() < 2000 {
                        v.push(status);
                    }
                }
            }
        }
        Ok(())
    }

    pub fn scan(secs: u64) -> Result<Vec<PodsStatus>> {
        let heard: Arc<Mutex<Vec<PodsStatus>>> = Arc::default();
        let watcher = BluetoothLEAdvertisementWatcher::new()?;
        watcher.SetScanningMode(BluetoothLEScanningMode::Passive)?;
        let sink = heard.clone();
        let handler = TypedEventHandler::new(
            move |_: Ref<BluetoothLEAdvertisementWatcher>, args: Ref<BluetoothLEAdvertisementReceivedEventArgs>| {
                if let Ok(args) = args.ok() {
                    let _ = read(args, &sink);
                }
                Ok(())
            },
        );
        let token = watcher.Received(&handler)?;
        watcher.Start()?;
        std::thread::sleep(std::time::Duration::from_secs(secs.clamp(1, 30)));
        let _ = watcher.Stop();
        let _ = watcher.RemoveReceived(token);
        let out = heard.lock().map(|v| v.clone()).unwrap_or_default();
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// AirPods Pro 2 with the right earbud sending: left 80 %, right 70 %, case 50 % charging.
    const PRO2_RIGHT: [u8; 27] = [
        0x07, 0x19, 0x01, 0x14, 0x20, 0x2b, 0x78, 0x45, 0x8f, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ];

    #[test]
    fn decodes_levels_and_charging() {
        let s = parse(&PRO2_RIGHT, -50).unwrap();
        assert_eq!(s.product, 0x2014);
        assert_eq!(model_for(s.product), Some(Model::Pro2));
        // Status 0x2b has bit 0x20 set: not flipped, so the low half is the left earbud.
        assert_eq!(s.left, Some(80));
        assert_eq!(s.right, Some(70));
        assert_eq!(s.case, Some(50));
        assert!(s.case_charging);
        assert!(!s.left_charging && !s.right_charging);
    }

    #[test]
    fn flipped_sender_swaps_sides() {
        let mut d = PRO2_RIGHT;
        d[5] = 0x0b; // bit 0x20 clear: the other earbud is sending
        d[7] = 0x25; // charge bits 0b0010, case 50 %
        let s = parse(&d, -50).unwrap();
        assert_eq!(s.left, Some(70));
        assert_eq!(s.right, Some(80));
        assert!(s.left_charging);
        assert!(!s.right_charging && !s.case_charging);
    }

    #[test]
    fn unknown_levels_and_other_messages() {
        let mut d = PRO2_RIGHT;
        d[6] = 0xf9; // one earbud 90 %, the other not reported
        d[7] = 0x0f; // case not reported
        let s = parse(&d, -50).unwrap();
        assert_eq!((s.left, s.right, s.case), (Some(90), None, None));
        d[6] = 0xff;
        assert!(parse(&d, -50).is_none(), "nothing reported");
        assert!(parse(&[0x10, 0x05, 0x01, 0x18, 0x00, 0x00, 0x00, 0x00], -40).is_none(), "nearby-info message");
        assert!(parse(&[0x07, 0x19, 0x01], -40).is_none(), "too short");
        let mut beats = PRO2_RIGHT;
        beats[3] = 0x12; // 0x2012 Beats Fit Pro: no pop-up
        assert!(parse(&beats, -40).is_none(), "Beats");
    }

    #[test]
    fn picks_the_near_one() {
        let mine = PodsStatus { rssi: -48, ..parse(&PRO2_RIGHT, 0).unwrap() };
        let far = PodsStatus { rssi: -80, left: Some(10), ..mine.clone() };
        let max = PodsStatus { product: 0x200A, rssi: -40, ..mine.clone() };
        assert_eq!(best(&[far.clone()], None), None);
        assert_eq!(best(&[far.clone(), mine.clone()], None), Some(mine.clone()));
        assert_eq!(best(&[mine.clone(), max.clone()], None), Some(max.clone()));
        assert_eq!(best(&[mine.clone(), max], Some(Model::Pro1)), Some(mine));
    }

    #[test]
    fn names() {
        assert!(is_pods_name("阿翔的 AirPods Pro"));
        assert!(!is_pods_name("Beats Fit Pro"));
        assert!(!is_pods_name("WH-1000XM5"));
        assert_eq!(model_for_name("AirPods Max"), Model::Max);
        assert_eq!(model_for_name("阿翔的 AirPods Pro"), Model::Pro1);
        assert_eq!(model_for_name("AirPods"), Model::Unknown);
        assert_eq!(model_for(0x2027), Some(Model::Pro3));
        assert_eq!(model_for(0x2030), Some(Model::AirPods5));
        assert_eq!(Model::AirPods4Anc.key(), "airpods4_anc");
        assert_eq!(serde_json::to_value(Model::AirPods4Anc).unwrap(), "airpods4_anc");
    }

    #[test]
    fn scan_never_panics() {
        let _ = scan(1);
    }
}
