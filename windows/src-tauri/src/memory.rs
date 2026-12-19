//! Hemat RAM: minta WebView2 nurunin pemakaian memori waktu pulau lagi nutup.
//! (API resmi WebView2: MemoryUsageTargetLevel = Low → cache dibuang, sebagian memori dilepas)

use tauri::WebviewWindow;

#[cfg(windows)]
pub fn set_low_memory(win: &WebviewWindow, low: bool) {
    let _ = win.with_webview(move |wv| unsafe {
        use webview2_com::Microsoft::Web::WebView2::Win32::{
            ICoreWebView2_19, COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_LOW,
            COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_NORMAL,
        };
        use windows_core::Interface;

        let Ok(core) = wv.controller().CoreWebView2() else { return };
        let Ok(core19) = core.cast::<ICoreWebView2_19>() else { return };
        let level = if low {
            COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_LOW
        } else {
            COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_NORMAL
        };
        let _ = core19.SetMemoryUsageTargetLevel(level);
    });
}

#[cfg(not(windows))]
pub fn set_low_memory(_win: &WebviewWindow, _low: bool) {}

/// Hemat GPU: WebView2 berhenti nge-render total waktu nggak keliatan (pulau disembunyiin & idle).
/// JS tetep jalan (event musik/baterai tetep masuk), cuma nggak ada yang digambar.
#[cfg(windows)]
pub fn set_render(win: &WebviewWindow, on: bool) {
    let _ = win.with_webview(move |wv| unsafe {
        let _ = wv.controller().SetIsVisible(on);
    });
}

#[cfg(not(windows))]
pub fn set_render(_win: &WebviewWindow, _on: bool) {}
