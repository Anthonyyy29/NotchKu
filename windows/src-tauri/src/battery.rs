//! Baterai: baca status tiap 1,5 detik, kirim event waktu berubah.

use serde::Serialize;
use std::{thread, time::Duration};
use tauri::{AppHandle, Emitter};

#[derive(Serialize, Clone, Default, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub struct BatteryInfo {
    pub has_battery: bool,
    pub percent: u8,
    pub charging: bool,
    pub plugged: bool,
}

#[cfg(windows)]
fn read() -> BatteryInfo {
    use windows::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS};
    let mut s = SYSTEM_POWER_STATUS::default();
    if unsafe { GetSystemPowerStatus(&mut s) }.is_err() {
        return BatteryInfo::default();
    }
    // BatteryFlag 128 = nggak ada baterai (PC desktop), 255 = nggak diketahui
    let no_battery = s.BatteryFlag == 128 || (s.BatteryFlag == 255 && s.BatteryLifePercent == 255);
    BatteryInfo {
        has_battery: !no_battery,
        percent: s.BatteryLifePercent.min(100),
        charging: s.BatteryFlag & 8 != 0,
        plugged: s.ACLineStatus == 1,
    }
}

#[cfg(not(windows))]
fn read() -> BatteryInfo {
    BatteryInfo::default()
}

#[tauri::command]
pub fn get_battery() -> BatteryInfo {
    read()
}

pub fn start(app: AppHandle) {
    thread::spawn(move || {
        let mut last: Option<BatteryInfo> = None;
        loop {
            let info = read();
            if last.as_ref() != Some(&info) {
                if let Some(prev) = &last {
                    if !prev.plugged && info.plugged {
                        let _ = app.emit("charging-flash", ());
                    }
                }
                let _ = app.emit("battery", &info);
                last = Some(info);
            }
            thread::sleep(Duration::from_millis(1500));
        }
    });
}
