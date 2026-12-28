//! Window classification, floating policy and MRX Connect mirror placement.
use std::time::{Duration, Instant};
use x11rb::{
    protocol::xproto::{AtomEnum, ConnectionExt as XprotoConnectionExt, Window},
    rust_connection::RustConnection,
};

/// The window class from WM_CLASS ("instance\0class\0"). The class is used
/// to find the application's icon; the instance is the fallback.
/// Windows of these classes always float, centred at a comfortable size: the Super+B system
/// monitor behaves like a utility window instead of taking a tile.
/// Image viewers float too: a tile would resize every photo to a sliver or a strip.
const FLOATING_CLASSES: &[&str] = &[
    "mrx-btop",
    "mrx-mirror",
    "gthumb",
    "eog",
    "ristretto",
    "viewnior",
    "feh",
    "imv",
    "gwenview",
    "nomacs",
    "org.gnome.loupe",
    "loupe",
    "shotwell-viewer",
    "sxiv",
    "nsxiv",
];
/// The phone mirror (scrcpy started by MRX Connect). It keeps its own phone-shaped size and is
/// placed beside MRX Connect. scrcpy builds that ignore the window class still set this title.
const MIRROR_CLASS: &str = "mrx-mirror";
const MIRROR_TITLE_PREFIX: &str = "MRX Mirror - ";
/// The phone-camera self-view: a small window that floats in a corner.
const CAMERA_CLASS: &str = "mrx-camera";
const CAMERA_TITLE_PREFIX: &str = "MRX Camera - ";

pub(super) fn is_floating_class(class: &str) -> bool {
    FLOATING_CLASSES
        .iter()
        .any(|c| c.eq_ignore_ascii_case(class))
}

/// Windows that float for a reason their X properties do not show (their class, a shell
/// window, or the user's float toggle). Later property changes must not tile them again.
static FORCED_FLOAT: std::sync::Mutex<std::collections::BTreeSet<u32>> =
    std::sync::Mutex::new(std::collections::BTreeSet::new());

pub(super) fn force_float(window: u32, on: bool) {
    let mut set = FORCED_FLOAT.lock().unwrap();
    if on {
        set.insert(window);
    } else {
        set.remove(&window);
    }
}

pub(super) fn float_forced(window: u32) -> bool {
    FORCED_FLOAT.lock().unwrap().contains(&window)
}

/// 58% x 64% of the work area, centred: a compact floating window.
pub(super) fn centered_float_rect(area: mrx_core::layout::Rect) -> mrx_core::layout::Rect {
    let width = (area.width as u64 * 58 / 100).max(480) as u32;
    let height = (area.height as u64 * 64 / 100).max(320) as u32;
    let width = width.min(area.width.max(1));
    let height = height.min(area.height.max(1));
    mrx_core::layout::Rect {
        x: area.x + ((area.width - width) / 2) as i32,
        y: area.y + ((area.height - height) / 2) as i32,
        width,
        height,
    }
}

/// A window of its own size, centred in the work area (dialogs and pop-up windows).
/// A dialog's place: the middle of the window it belongs to, kept inside the work area. With no
/// known parent it is the middle of the work area.
pub(super) fn dialog_rect(
    area: mrx_core::layout::Rect,
    parent: Option<mrx_core::layout::Rect>,
    width: u32,
    height: u32,
) -> mrx_core::layout::Rect {
    let base = centered_rect_of(area, width, height);
    let Some(parent) = parent else {
        return base;
    };
    let (w, h) = (i64::from(base.width), i64::from(base.height));
    let x = i64::from(parent.x) + (i64::from(parent.width) - w) / 2;
    let y = i64::from(parent.y) + (i64::from(parent.height) - h) / 2;
    let max_x = i64::from(area.x) + i64::from(area.width) - w;
    let max_y = i64::from(area.y) + i64::from(area.height) - h;
    mrx_core::layout::Rect {
        x: x.clamp(i64::from(area.x), max_x.max(i64::from(area.x))) as i32,
        y: y.clamp(i64::from(area.y), max_y.max(i64::from(area.y))) as i32,
        width: base.width,
        height: base.height,
    }
}

pub(super) fn centered_rect_of(
    area: mrx_core::layout::Rect,
    width: u32,
    height: u32,
) -> mrx_core::layout::Rect {
    let width = width.min(area.width.max(1));
    let height = height.min(area.height.max(1));
    mrx_core::layout::Rect {
        x: area.x + ((area.width - width) / 2) as i32,
        y: area.y + ((area.height - height) / 2) as i32,
        width,
        height,
    }
}

pub(super) fn is_mirror(class: &str, title: &str) -> bool {
    class.eq_ignore_ascii_case(MIRROR_CLASS) || title.starts_with(MIRROR_TITLE_PREFIX)
}

/// The phone-camera self-view (scrcpy started by MRX Connect). Real scrcpy builds ignore
/// SDL_VIDEO_X11_WMCLASS and report the class "scrcpy", so the title is what identifies it.
pub(super) fn is_camera(class: &str, title: &str) -> bool {
    class.eq_ignore_ascii_case(CAMERA_CLASS) || title.starts_with(CAMERA_TITLE_PREFIX)
}

/// Where the camera self-view opens: a mini window, never more than 40% of the work area in
/// either direction (shrunk keeping its shape). It keeps the spot the app asked for when that
/// spot is fully on screen, else the bottom-right corner.
pub(super) fn camera_placement(
    area: mrx_core::layout::Rect,
    asked: mrx_core::layout::Rect,
    gap: u32,
) -> mrx_core::layout::Rect {
    let (mut w, mut h) = (
        u64::from(asked.width.max(1)),
        u64::from(asked.height.max(1)),
    );
    let max_w = (u64::from(area.width) * 40 / 100).max(1);
    let max_h = (u64::from(area.height) * 40 / 100).max(1);
    if w > max_w {
        h = (h * max_w / w).max(1);
        w = max_w;
    }
    if h > max_h {
        w = (w * max_h / h).max(1);
        h = max_h;
    }
    let (w, h) = (w as u32, h as u32);
    let (right, bottom) = (area.x + area.width as i32, area.y + area.height as i32);
    let corner = mrx_core::layout::Rect {
        x: (right - w as i32 - gap as i32).max(area.x),
        y: (bottom - h as i32 - gap as i32).max(area.y),
        width: w,
        height: h,
    };
    let on_screen = asked.x >= area.x
        && asked.y >= area.y
        && asked.x + w as i32 <= right
        && asked.y + h as i32 <= bottom
        && (asked.x >= 48 || asked.y >= 48);
    if on_screen {
        mrx_core::layout::Rect {
            x: asked.x,
            y: asked.y,
            width: w,
            height: h,
        }
    } else {
        corner
    }
}

pub(super) fn is_camera_window(conn: &RustConnection, window: Window) -> bool {
    is_special_window(conn, window, is_camera)
}

pub(super) fn is_mirror_window(conn: &RustConnection, window: Window) -> bool {
    is_special_window(conn, window, is_mirror)
}

fn is_special_window(
    conn: &RustConnection,
    window: Window,
    matches: fn(&str, &str) -> bool,
) -> bool {
    let read = |property: u32, kind: u32| -> Option<String> {
        let reply = conn
            .get_property(false, window, property, kind, 0, 256)
            .ok()?
            .reply()
            .ok()?;
        (!reply.value.is_empty()).then(|| String::from_utf8_lossy(&reply.value).into_owned())
    };
    let atom = |name: &[u8]| Some(conn.intern_atom(false, name).ok()?.reply().ok()?.atom);
    let title = atom(b"_NET_WM_NAME")
        .zip(atom(b"UTF8_STRING"))
        .and_then(|(name, utf8)| read(name, utf8))
        .or_else(|| read(AtomEnum::WM_NAME.into(), AtomEnum::STRING.into()))
        .unwrap_or_default();
    matches(&read_wm_class(conn, window), &title)
}

/// Where the mirror opens: at its own size (shrunk, keeping its shape, when taller or wider
/// than 95% of the work area) and, when MRX Connect is on screen, right beside it. The second
/// value is where MRX Connect has to move so that the two sit side by side.
pub(super) fn mirror_placement(
    area: mrx_core::layout::Rect,
    width: u32,
    height: u32,
    beside: Option<mrx_core::layout::Rect>,
    gap: u32,
) -> (mrx_core::layout::Rect, Option<mrx_core::layout::Rect>) {
    let (mut w, mut h) = (u64::from(width.max(1)), u64::from(height.max(1)));
    let max_h = (u64::from(area.height) * 95 / 100).max(1);
    let max_w = (u64::from(area.width) * 95 / 100).max(1);
    if h > max_h {
        w = (w * max_h / h).max(1);
        h = max_h;
    }
    if w > max_w {
        h = (h * max_w / w).max(1);
        w = max_w;
    }
    let mut mirror = centered_rect_of(area, w as u32, h as u32);
    let Some(mut other) = beside else {
        return (mirror, None);
    };
    let right = area.x + area.width as i32 - gap as i32;
    let pair = other.width.saturating_add(gap).saturating_add(mirror.width);
    if pair.saturating_add(gap * 2) <= area.width {
        other.x = area.x + ((area.width - pair) / 2) as i32;
        mirror.x = other.x + (other.width + gap) as i32;
        (mirror, Some(other))
    } else {
        // Not enough room for both: MRX Connect goes to the left edge, the mirror to the right.
        other.x = area.x + gap as i32;
        mirror.x = right - mirror.width as i32;
        (mirror, Some(other))
    }
}

/// A size change asked for by the mirror itself (the phone rotated) keeps its centre. Its
/// position requests are ignored: the window manager has already placed it.
pub(super) fn mirror_resized(
    area: mrx_core::layout::Rect,
    old: mrx_core::layout::Rect,
    width: u32,
    height: u32,
) -> mrx_core::layout::Rect {
    let (mut new, _) = mirror_placement(area, width, height, None, 0);
    let centre_x = old.x + old.width as i32 / 2;
    let centre_y = old.y + old.height as i32 / 2;
    let max_x = (area.x + area.width as i32 - new.width as i32).max(area.x);
    let max_y = (area.y + area.height as i32 - new.height as i32).max(area.y);
    new.x = (centre_x - new.width as i32 / 2).clamp(area.x, max_x);
    new.y = (centre_y - new.height as i32 / 2).clamp(area.y, max_y);
    new
}

pub(super) fn read_wm_class(conn: &RustConnection, window: Window) -> String {
    let Ok(cookie) = conn.get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256)
    else {
        return String::new();
    };
    match cookie.reply() {
        Ok(reply) => parse_wm_class(&reply.value),
        Err(_) => String::new(),
    }
}

/// True when either the instance or the class half of WM_CLASS is a floating class, so
/// toolkits that only set one of the two (kitty --name/--class) still float.
static PENDING_FLOAT: std::sync::Mutex<Option<Instant>> = std::sync::Mutex::new(None);

/// A floating app was just started by a toggle key (Super+B): for a few seconds the terminal that
/// maps next floats too, even when the terminal did not honour --class (single-instance kitty).
pub(super) fn expect_floating_window() {
    *PENDING_FLOAT.lock().unwrap() = Some(Instant::now());
}

fn float_expected_for(class_parts: &[String]) -> bool {
    let pending = *PENDING_FLOAT.lock().unwrap();
    pending.is_some_and(|at| at.elapsed() < Duration::from_secs(4))
        && class_parts
            .iter()
            .any(|part| part.eq_ignore_ascii_case("kitty"))
}

pub(super) fn wm_class_floats(conn: &RustConnection, window: Window) -> bool {
    let Ok(cookie) = conn.get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256)
    else {
        return false;
    };
    match cookie.reply() {
        Ok(reply) => {
            let parts: Vec<String> = reply
                .value
                .split(|byte| *byte == 0)
                .map(|part| String::from_utf8_lossy(part).into_owned())
                .collect();
            parts.iter().any(|part| is_floating_class(part)) || float_expected_for(&parts)
        }
        Err(_) => false,
    }
}

/// Either half of WM_CLASS equals `name`.
pub(super) fn has_class(conn: &RustConnection, window: Window, name: &str) -> bool {
    conn.get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 256)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
        .is_some_and(|reply| {
            reply
                .value
                .split(|byte| *byte == 0)
                .any(|part| part.eq_ignore_ascii_case(name.as_bytes()))
        })
}

pub(super) fn parse_wm_class(raw: &[u8]) -> String {
    let mut parts = raw
        .split(|byte| *byte == 0)
        .map(|part| String::from_utf8_lossy(part).into_owned());
    let instance = parts.next().unwrap_or_default();
    let class = parts.next().unwrap_or_default();
    if class.is_empty() {
        instance
    } else {
        class
    }
}

/// Longest title kept, in characters. Titles go into every snapshot, and the shell rejects
/// an IPC message over 64 KiB.
const MAX_TITLE_CHARS: usize = 256;

fn cap_title(mut title: String) -> String {
    if let Some((end, _)) = title.char_indices().nth(MAX_TITLE_CHARS) {
        title.truncate(end);
    }
    title
}

/// The window's title: `_NET_WM_NAME` (UTF-8) first, then the older `WM_NAME`, whose STRING
/// type is Latin-1.
pub(super) fn read_title(conn: &RustConnection, window: Window, net_wm_name: u32) -> String {
    let read = |property: u32| {
        conn.get_property(false, window, property, AtomEnum::ANY, 0, 1024)
            .ok()?
            .reply()
            .ok()
            .filter(|reply| !reply.value.is_empty())
    };
    if let Some(reply) = read(net_wm_name) {
        return cap_title(String::from_utf8_lossy(&reply.value).into_owned());
    }
    cap_title(
        read(AtomEnum::WM_NAME.into()).map_or_else(String::new, |reply| {
            decode_title(&reply.value, reply.type_ == u32::from(AtomEnum::STRING))
        }),
    )
}

fn decode_title(value: &[u8], latin1: bool) -> String {
    match std::str::from_utf8(value) {
        Ok(text) => text.to_owned(),
        Err(_) if latin1 => value.iter().map(|&byte| char::from(byte)).collect(),
        Err(_) => String::from_utf8_lossy(value).into_owned(),
    }
}

#[cfg(test)]
mod title_tests {
    use super::{cap_title, decode_title, MAX_TITLE_CHARS};

    #[test]
    fn long_titles_are_cut_between_characters() {
        let long = "த".repeat(4000);
        assert_eq!(cap_title(long).chars().count(), MAX_TITLE_CHARS);
        assert_eq!(cap_title("short 🎉".into()), "short 🎉");
    }

    #[test]
    fn wm_name_keeps_utf8_and_falls_back_to_latin1() {
        assert_eq!(decode_title("தமிழ்".as_bytes(), true), "தமிழ்");
        assert_eq!(decode_title(b"caf\xe9", true), "café");
    }
}
