//! Now Playing lewat Windows Media Session (GSMTC):
//! kebaca dari Spotify, YouTube di browser, Apple Music, VLC, dll.

use serde::Serialize;
use std::sync::mpsc::{channel, Sender};
use std::sync::Mutex;
use tauri::{AppHandle, State};

#[derive(Serialize, Clone, Default, Debug)]
#[serde(rename_all = "camelCase")]
pub struct MediaInfo {
    pub has_session: bool,
    pub title: String,
    pub artist: String,
    pub app: String,
    pub playing: bool,
    /// detik
    pub position: f64,
    /// detik
    pub duration: f64,
    /// data URL cover. `None` = nggak berubah, `Some("")` = nggak ada cover
    pub art: Option<String>,
}

/// Saluran perintah (play/pause/next/prev) ke thread media
pub struct MediaTx(Mutex<Sender<String>>);

#[tauri::command]
pub fn media_control(action: String, tx: State<MediaTx>) {
    let _ = tx.0.lock().unwrap().send(action);
}

pub fn start(app: AppHandle) -> MediaTx {
    let (tx, rx) = channel::<String>();
    std::thread::spawn(move || imp::run(app, rx));
    MediaTx(Mutex::new(tx))
}

#[cfg(windows)]
mod imp {
    use super::MediaInfo;
    use base64::Engine;
    use std::sync::mpsc::{Receiver, RecvTimeoutError};
    use std::time::{Duration, SystemTime, UNIX_EPOCH};
    use tauri::{AppHandle, Emitter};
    use windows::core::Result;
    use windows::Media::Control::{
        GlobalSystemMediaTransportControlsSessionManager as SessionManager,
        GlobalSystemMediaTransportControlsSessionMediaProperties as MediaProps,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus as PlaybackStatus,
    };
    use windows::Storage::Streams::DataReader;
    use windows::Win32::System::Com::{CoInitializeEx, COINIT_MULTITHREADED};

    pub fn run(app: AppHandle, rx: Receiver<String>) {
        unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        }
        let mut manager: Option<SessionManager> = None;
        let mut art_key = String::new();

        loop {
            match rx.recv_timeout(Duration::from_millis(1000)) {
                Ok(action) => {
                    if let Some(m) = &manager {
                        let _ = control(m, &action);
                    }
                    std::thread::sleep(Duration::from_millis(200));
                }
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }

            if manager.is_none() {
                manager = SessionManager::RequestAsync().and_then(|op| op.get()).ok();
            }
            let info = match &manager {
                Some(m) => read(m, &mut art_key).unwrap_or_default(),
                None => MediaInfo::default(),
            };
            if !info.has_session {
                art_key.clear();
            }
            let _ = app.emit("media", &info);
        }
    }

    /// Waktu sekarang dalam format Windows (100 ns sejak 1601)
    fn now_filetime() -> i64 {
        let unix = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() / 100)
            .unwrap_or(0) as i64;
        unix + 116_444_736_000_000_000
    }

    fn read(m: &SessionManager, art_key: &mut String) -> Result<MediaInfo> {
        let Ok(session) = m.GetCurrentSession() else {
            return Ok(MediaInfo::default());
        };

        let props = session.TryGetMediaPropertiesAsync()?.get()?;
        let title = props.Title()?.to_string();
        let artist = props.Artist()?.to_string();
        let app = session.SourceAppUserModelId()?.to_string();
        let playing = session.GetPlaybackInfo()?.PlaybackStatus()? == PlaybackStatus::Playing;

        let tl = session.GetTimelineProperties()?;
        let start = tl.StartTime()?.Duration as f64 / 1e7;
        let end = tl.EndTime()?.Duration as f64 / 1e7;
        let mut pos = tl.Position()?.Duration as f64 / 1e7;
        if playing {
            // Posisi dari Windows itu "per waktu update terakhir" → tambahin selisihnya
            let updated = tl.LastUpdatedTime()?.UniversalTime;
            let now = now_filetime();
            if updated > 0 && now > updated {
                pos += (now - updated) as f64 / 1e7;
            }
        }
        let duration = (end - start).max(0.0);
        let mut position = (pos - start).max(0.0);
        if duration > 0.0 {
            position = position.min(duration);
        }

        // Cover cuma dikirim kalau lagunya ganti (biar hemat)
        let key = format!("{app}|{title}|{artist}");
        let mut art = None;
        if key != *art_key {
            match thumbnail(&props) {
                Ok(Some(data)) => {
                    art = Some(data);
                    *art_key = key;
                }
                Ok(None) => {
                    art = Some(String::new());
                    *art_key = key;
                }
                Err(_) => {} // coba lagi detik berikutnya
            }
        }

        Ok(MediaInfo {
            has_session: true,
            title,
            artist,
            app,
            playing,
            position,
            duration,
            art,
        })
    }

    fn thumbnail(props: &MediaProps) -> Result<Option<String>> {
        let Ok(reference) = props.Thumbnail() else {
            return Ok(None);
        };
        let stream = reference.OpenReadAsync()?.get()?;
        let size = stream.Size()? as u32;
        if size == 0 {
            return Ok(None);
        }
        let reader = DataReader::CreateDataReader(&stream)?;
        reader.LoadAsync(size)?.get()?;
        let mut buf = vec![0u8; size as usize];
        reader.ReadBytes(&mut buf)?;
        let mime = stream
            .ContentType()
            .map(|s| s.to_string())
            .unwrap_or_default();
        let mime = if mime.is_empty() { "image/png".to_string() } else { mime };
        let b64 = base64::engine::general_purpose::STANDARD.encode(&buf);
        Ok(Some(format!("data:{mime};base64,{b64}")))
    }

    fn control(m: &SessionManager, action: &str) -> Result<()> {
        let session = m.GetCurrentSession()?;
        let op = match action {
            "toggle" => session.TryTogglePlayPauseAsync()?,
            "next" => session.TrySkipNextAsync()?,
            "prev" => session.TrySkipPreviousAsync()?,
            _ => return Ok(()),
        };
        op.get()?;
        Ok(())
    }
}

#[cfg(not(windows))]
mod imp {
    use std::sync::mpsc::Receiver;
    use tauri::AppHandle;

    /// Di luar Windows belum ada sumber musik → diem aja
    pub fn run(_app: AppHandle, rx: Receiver<String>) {
        while rx.recv().is_ok() {}
    }
}
