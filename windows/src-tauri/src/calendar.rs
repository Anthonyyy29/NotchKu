//! Ambil file kalender iCal (.ics) dari link yang diisi di Pengaturan.
//! Kalender bawaan Windows udah nggak dipakai (app Mail & Calendar dipensiunin),
//! jadi sumbernya link iCal: Google Calendar ("Alamat rahasia format iCal"), Outlook ("Publikasikan kalender"), dll.
//! Diambil dari Rust karena server kalender nggak ngizinin fetch dari halaman web (CORS).

use crate::SharedState;
use tauri::State;

/// Link → https (webcal:// itu https biasa)
fn normalize(url: &str) -> Option<String> {
    let u = url.trim();
    let lower = u.to_ascii_lowercase();
    if let Some(rest) = lower.strip_prefix("webcal://").map(|_| &u[9..]) {
        return Some(format!("https://{rest}"));
    }
    (lower.starts_with("https://") || lower.starts_with("http://")).then(|| u.to_string())
}

#[cfg(windows)]
fn fetch(url: &str) -> windows::core::Result<String> {
    use windows::core::HSTRING;
    use windows::Foundation::Uri;
    use windows::Web::Http::HttpClient;
    let client = HttpClient::new()?;
    Ok(client.GetStringAsync(&Uri::CreateUri(&HSTRING::from(url))?)?.get()?.to_string())
}

/// Isi semua file .ics (yang gagal dilewatin). Cuma link dari pengaturan yang diambil.
#[tauri::command]
pub async fn calendar_fetch(state: State<'_, SharedState>) -> Result<Vec<String>, String> {
    let urls: Vec<String> = state.lock().unwrap().settings.calendar_urls.lines().filter_map(normalize).collect();
    tauri::async_runtime::spawn_blocking(move || urls.iter().filter_map(|u| fetch(u).ok()).collect())
        .await
        .map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::normalize;

    #[test]
    fn only_web_links() {
        assert_eq!(normalize(" webcal://p01.icloud.com/a.ics ").as_deref(), Some("https://p01.icloud.com/a.ics"));
        assert_eq!(normalize("https://calendar.google.com/x/basic.ics").as_deref(), Some("https://calendar.google.com/x/basic.ics"));
        assert_eq!(normalize("file:///C:/rahasia.txt"), None);
        assert_eq!(normalize(""), None);
    }
}
