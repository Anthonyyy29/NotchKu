//! Deteksi kursor (60x/detik): buka/tutup pulau + atur klik tembus.

use crate::{memory, SharedState};
use std::{thread, time::Duration};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, PhysicalSize, WebviewWindow};

/// Ukuran jendela transparan (CSS px) — muat buat ukuran pulau paling besar + bayangan
pub const WIN_W: f64 = 800.0;
pub const WIN_H: f64 = 290.0;

/// Taruh jendela di tengah atas monitor utama
pub fn position_window(win: &WebviewWindow) {
    let monitor = win
        .primary_monitor()
        .ok()
        .flatten()
        .or_else(|| win.current_monitor().ok().flatten());
    let Some(m) = monitor else { return };

    let scale = m.scale_factor();
    let w = (WIN_W * scale).round() as i32;
    let h = (WIN_H * scale).round() as i32;
    let x = m.position().x + (m.size().width as i32 - w) / 2;
    let y = m.position().y;

    let size_ok = win
        .outer_size()
        .map(|s| s.width as i32 == w && s.height as i32 == h)
        .unwrap_or(false);
    if !size_ok {
        let _ = win.set_size(PhysicalSize::new(w as u32, h as u32));
    }
    let pos_ok = win
        .outer_position()
        .map(|p| p.x == x && p.y == y)
        .unwrap_or(false);
    if !pos_ok {
        let _ = win.set_position(PhysicalPosition::new(x, y));
    }
}

fn set_expanded(app: &AppHandle, shared: &SharedState, value: bool) {
    {
        let mut s = shared.lock().unwrap();
        if s.expanded == value {
            return;
        }
        s.expanded = value;
    }
    let _ = app.emit("notch-state", serde_json::json!({ "expanded": value }));
}

#[cfg(windows)]
fn mouse_down() -> bool {
    use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON};
    unsafe { (GetAsyncKeyState(VK_LBUTTON.0 as i32) as u16 & 0x8000) != 0 }
}

#[cfg(not(windows))]
fn mouse_down() -> bool {
    false
}

pub fn start(app: AppHandle, shared: SharedState) {
    thread::spawn(move || {
        let mut ignoring = true;
        let mut inside_ticks: u32 = 0;
        let mut outside_ticks: u32 = 0;
        let mut tick: u64 = 0;
        let mut idle_ticks: u32 = 0;
        let mut low_memory = false;
        let mut render_off = false;
        let mut was_down = false;

        loop {
            thread::sleep(Duration::from_millis(16));
            tick += 1;

            let Some(win) = app.get_webview_window("notch") else { continue };

            // Cek ulang posisi tiap ~2 detik (ganti resolusi / monitor)
            if tick % 120 == 0 {
                position_window(&win);
            }

            let Ok(cursor) = app.cursor_position() else { continue };
            let (Ok(wpos), Ok(wsize), Ok(scale)) =
                (win.outer_position(), win.outer_size(), win.scale_factor())
            else {
                continue;
            };

            let (expanded, w, h, pad_x, pad_y, open_ticks, close_ticks, drop_hover, closed_hidden, click_mode) = {
                let s = shared.lock().unwrap();
                let (ew, eh) = s.settings.expanded_size();
                let open_t = ((s.settings.hover_delay * 60.0).round() as u32).max(1);
                let close_t = ((s.settings.collapse_delay * 60.0).round() as u32).max(1);
                let hid = s.closed_hidden;
                let click = s.settings.open_mode == "click";
                if s.expanded {
                    (true, ew, eh, 12.0, 12.0, open_t, close_t, s.drop_hover, hid, click)
                } else if hid {
                    // pulau disembunyiin: area hover = garis tipis di paling atas layar
                    (false, s.closed_w, 4.0, 0.0, 0.0, open_t, close_t, s.drop_hover, hid, click)
                } else {
                    (false, s.closed_w, s.closed_h, 10.0, 6.0, open_t, close_t, s.drop_hover, hid, click)
                }
            };

            let center_x = wpos.x as f64 + wsize.width as f64 / 2.0;
            let top = wpos.y as f64;
            let half = (w / 2.0 + pad_x) * scale;
            let inside = cursor.x >= center_x - half
                && cursor.x <= center_x + half
                && cursor.y >= top - 2.0
                && cursor.y <= top + (h + pad_y) * scale;

            // Di luar pulau → klik tembus ke aplikasi di belakangnya
            let want_ignore = !(inside || drop_hover);
            if want_ignore != ignoring {
                ignoring = want_ignore;
                let _ = win.set_ignore_cursor_events(ignoring);
            }

            if inside {
                inside_ticks += 1;
                outside_ticks = 0;
            } else {
                outside_ticks += 1;
                inside_ticks = 0;
            }

            // Hemat RAM: 2 detik setelah pulau nutup & kursor jauh → WebView2 mode hemat.
            // Begitu kursor nyentuh pulau → balik normal (sebelum pulau melebar).
            let active = expanded || inside || drop_hover;
            if active {
                idle_ticks = 0;
                if low_memory {
                    memory::set_low_memory(&win, false);
                    low_memory = false;
                }
            } else {
                idle_ticks = idle_ticks.saturating_add(1);
                if !low_memory && idle_ticks >= 120 {
                    memory::set_low_memory(&win, true);
                    low_memory = true;
                }
            }

            // Hemat GPU: pulau nggak keliatan (disembunyiin, nggak ada musik/charging) → stop render.
            // Nyala lagi begitu kursor nyentuh atas layar, sebelum pulau melebar.
            let want_render_off = !active && closed_hidden && idle_ticks >= 30;
            if want_render_off != render_off {
                render_off = want_render_off;
                memory::set_render(&win, !render_off);
            }

            // mode klik: buka cuma waktu tombol kiri baru ditekan di atas pulau
            let down = mouse_down();
            let clicked = down && !was_down;
            was_down = down;
            let want_open = if click_mode { inside && clicked } else { inside && inside_ticks >= open_ticks };

            if !expanded && (drop_hover || want_open) {
                set_expanded(&app, &shared, true);
            } else if expanded
                && !inside
                && !drop_hover
                && outside_ticks >= close_ticks
                && !down
            {
                set_expanded(&app, &shared, false);
            }
        }
    });
}
