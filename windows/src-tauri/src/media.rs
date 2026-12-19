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
    /// volume 0–1 (-1 = nggak kebaca)
    pub volume: f64,
    /// true = volume app musiknya sendiri, false = volume sistem (app-nya lagi nggak bunyi / nggak ketemu)
    pub app_volume: bool,
}

/// Saluran perintah ke thread media: toggle | next | prev | open | seek:<detik> | vol:<0–1>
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
            let mut info = match &manager {
                Some(m) => read(m, &mut art_key).unwrap_or_default(),
                None => MediaInfo::default(),
            };
            let (vol, per_app) = super::volume::get(&info.app).unwrap_or((-1.0, false));
            info.volume = vol as f64;
            info.app_volume = per_app;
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
            volume: -1.0, // diisi di run()
            app_volume: false,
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
        if let Some(v) = action.strip_prefix("vol:") {
            if let Ok(v) = v.parse::<f32>() {
                let aumid = m.GetCurrentSession().and_then(|s| s.SourceAppUserModelId()).map(|a| a.to_string());
                super::volume::set(&aumid.unwrap_or_default(), v.clamp(0.0, 1.0))?;
            }
            return Ok(());
        }
        let session = m.GetCurrentSession()?;
        if action == "open" {
            let title = session.TryGetMediaPropertiesAsync()?.get()?.Title()?.to_string();
            super::window::bring_to_front(&session.SourceAppUserModelId()?.to_string(), &title);
            return Ok(());
        }
        if let Some(secs) = action.strip_prefix("seek:").and_then(|s| s.parse::<f64>().ok()) {
            // posisi di timeline Windows itu absolut (StartTime + detik), satuan 100 ns
            let start = session.GetTimelineProperties()?.StartTime()?.Duration;
            session.TryChangePlaybackPositionAsync(start + (secs.max(0.0) * 1e7) as i64)?.get()?;
            return Ok(());
        }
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

/// Volume lewat Core Audio: volume app musiknya (kayak di Mac), kalau nggak ketemu → volume sistem
#[cfg(windows)]
mod volume {
    use windows::core::{Interface, Result};
    use windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume;
    use windows::Win32::Media::Audio::{
        eMultimedia, eRender, IAudioSessionControl2, IAudioSessionManager2, IMMDevice, IMMDeviceEnumerator,
        ISimpleAudioVolume, MMDeviceEnumerator,
    };
    use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_ALL};

    fn device() -> Result<IMMDevice> {
        unsafe {
            let en: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
            en.GetDefaultAudioEndpoint(eRender, eMultimedia)
        }
    }

    fn endpoint() -> Result<IAudioEndpointVolume> {
        unsafe { device()?.Activate(CLSCTX_ALL, None) }
    }

    /// Semua sesi audio milik exe app musiknya (browser bisa punya beberapa)
    fn app_sessions(aumid: &str) -> Vec<ISimpleAudioVolume> {
        let Some(exe) = super::exe_for(aumid) else { return Vec::new() };
        let found = || -> Result<Vec<ISimpleAudioVolume>> {
            unsafe {
                let mgr: IAudioSessionManager2 = device()?.Activate(CLSCTX_ALL, None)?;
                let list = mgr.GetSessionEnumerator()?;
                let mut out = Vec::new();
                for i in 0..list.GetCount()? {
                    let ctl = list.GetSession(i)?;
                    let Ok(ctl2) = ctl.cast::<IAudioSessionControl2>() else { continue };
                    let Ok(pid) = ctl2.GetProcessId() else { continue };
                    if super::window::exe_of_pid(pid).as_deref() == Some(exe.as_str()) {
                        if let Ok(v) = ctl.cast::<ISimpleAudioVolume>() {
                            out.push(v);
                        }
                    }
                }
                Ok(out)
            }
        };
        found().unwrap_or_default()
    }

    pub fn get(aumid: &str) -> Result<(f32, bool)> {
        if let Some(v) = app_sessions(aumid).first() {
            return Ok((unsafe { v.GetMasterVolume()? }, true));
        }
        Ok((unsafe { endpoint()?.GetMasterVolumeLevelScalar()? }, false))
    }

    pub fn set(aumid: &str, v: f32) -> Result<()> {
        let sessions = app_sessions(aumid);
        if sessions.is_empty() {
            return unsafe { endpoint()?.SetMasterVolumeLevelScalar(v, std::ptr::null()) };
        }
        for s in sessions {
            unsafe { s.SetMasterVolume(v, std::ptr::null())? };
        }
        Ok(())
    }
}

/// AppUserModelId dari Windows Media → nama exe-nya (tanpa ".exe", huruf kecil)
fn exe_for(aumid: &str) -> Option<String> {
    let a = aumid.to_ascii_lowercase();
    if let Some(stem) = a.strip_suffix(".exe") {
        return Some(stem.rsplit(['\\', '/']).next().unwrap_or(stem).to_string());
    }
    [
        ("msedge", "msedge"),
        ("chrome", "chrome"),
        ("308046b0af4a39cb", "firefox"),
        ("firefox", "firefox"),
        ("spotify", "spotify"),
        ("brave", "brave"),
        ("opera", "opera"),
        ("vlc", "vlc"),
    ]
    .iter()
    .find(|(key, _)| a.contains(key))
    .map(|(_, exe)| exe.to_string())
}

/// Klik cover/judul → munculin jendela app yang lagi muter lagu
#[cfg(windows)]
mod window {
    use windows::core::PWSTR;
    use windows::Win32::Foundation::{CloseHandle, BOOL, HWND, LPARAM};
    use windows::Win32::System::Threading::{
        OpenProcess, QueryFullProcessImageNameW, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
    };
    use windows::Win32::UI::WindowsAndMessaging::{
        EnumWindows, GetWindow, GetWindowTextW, GetWindowThreadProcessId, IsIconic, IsWindowVisible,
        SetForegroundWindow, ShowWindow, GW_OWNER, SW_RESTORE,
    };

    fn exe_of(hwnd: HWND) -> Option<String> {
        let mut pid = 0u32;
        unsafe { GetWindowThreadProcessId(hwnd, Some(&mut pid)) };
        exe_of_pid(pid)
    }

    /// Nama exe sebuah proses (huruf kecil, tanpa ".exe")
    pub fn exe_of_pid(pid: u32) -> Option<String> {
        unsafe {
            let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
            let mut buf = [0u16; 512];
            let mut len = buf.len() as u32;
            let ok = QueryFullProcessImageNameW(h, PROCESS_NAME_WIN32, PWSTR(buf.as_mut_ptr()), &mut len).is_ok();
            let _ = CloseHandle(h);
            if !ok {
                return None;
            }
            let path = String::from_utf16_lossy(&buf[..len as usize]).to_ascii_lowercase();
            let file = path.rsplit('\\').next().unwrap_or(&path).to_string();
            Some(file.strip_suffix(".exe").unwrap_or(&file).to_string())
        }
    }

    struct Search {
        exe: String,
        title: String,
        best: Option<HWND>,
    }

    unsafe extern "system" fn visit(hwnd: HWND, lp: LPARAM) -> BOOL {
        let s = &mut *(lp.0 as *mut Search);
        let owned = GetWindow(hwnd, GW_OWNER).map(|o| !o.is_invalid()).unwrap_or(false);
        if !IsWindowVisible(hwnd).as_bool() || owned || exe_of(hwnd).as_deref() != Some(s.exe.as_str()) {
            return true.into();
        }
        let mut buf = [0u16; 512];
        let n = GetWindowTextW(hwnd, &mut buf);
        if n <= 0 {
            return true.into();
        }
        // jendela yang judulnya ada judul lagu (mis. tab YouTube yang lagi kebuka) paling diutamain
        let text = String::from_utf16_lossy(&buf[..n as usize]).to_lowercase();
        if !s.title.is_empty() && text.contains(&s.title) {
            s.best = Some(hwnd);
            return false.into();
        }
        if s.best.is_none() {
            s.best = Some(hwnd);
        }
        true.into()
    }

    pub fn bring_to_front(aumid: &str, title: &str) {
        let found = super::exe_for(aumid).and_then(|exe| {
            let mut s = Search { exe, title: title.to_lowercase(), best: None };
            unsafe {
                let _ = EnumWindows(Some(visit), LPARAM(&mut s as *mut Search as isize));
            }
            s.best
        });
        match found {
            Some(hwnd) => unsafe {
                if IsIconic(hwnd).as_bool() {
                    let _ = ShowWindow(hwnd, SW_RESTORE);
                }
                let _ = SetForegroundWindow(hwnd);
            },
            // jendelanya nggak ketemu (mis. app Store di background) → buka lewat shell
            None if !aumid.is_empty() => {
                let _ = std::process::Command::new("explorer.exe")
                    .arg(format!("shell:AppsFolder\\{aumid}"))
                    .spawn();
            }
            None => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::exe_for;

    #[test]
    fn aumid_to_exe() {
        assert_eq!(exe_for("Spotify.exe").as_deref(), Some("spotify"));
        assert_eq!(exe_for("C:\\Apps\\vlc.exe").as_deref(), Some("vlc"));
        assert_eq!(exe_for("MSEdge").as_deref(), Some("msedge"));
        assert_eq!(exe_for("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify").as_deref(), Some("spotify"));
        assert_eq!(exe_for("Microsoft.ZuneMusic_8wekyb3d8bbwe!Microsoft.ZuneMusic"), None);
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
