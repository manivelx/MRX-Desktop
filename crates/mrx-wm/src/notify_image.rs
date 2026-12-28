//! Pictures that arrive with desktop notifications.
//!
//! Senders such as Chromium hand over a path inside a temporary directory that is deleted a
//! few minutes later, or raw pixels in the `image-data` hint. Neither can be shown reliably
//! later, so the notification service reads the picture while handling `Notify` and keeps a
//! copy in `$XDG_RUNTIME_DIR` (tmpfs: RAM only, never the SSD, one write per notification).
//! The shell decodes that copy as soon as it sees the notification and keeps the result in
//! memory.
//!
//! Order, as the freedesktop notification specification asks: the `image-data` hint, then the
//! `image-path` hint, then `app_icon`. An icon given as a name is not a picture; it is passed
//! on as the icon name for the shell's icon-theme lookup.

use std::{
    fs,
    io::{Read, Write},
    os::unix::fs::{DirBuilderExt, OpenOptionsExt},
    path::{Path, PathBuf},
};

/// Largest picture file that is copied.
pub const MAX_FILE_BYTES: u64 = 2 * 1024 * 1024;
/// Largest side of raw `image-data` pixels that is accepted.
pub const MAX_SIDE: usize = 512;
/// Raw pixels are stored as this magic, width and height (u32, little endian), then RGBA bytes.
pub const RAW_MAGIC: &[u8; 8] = b"MRXRGBA1";

#[derive(Debug, PartialEq, Eq)]
pub enum IconSource {
    None,
    Path(PathBuf),
    Name(String),
}

/// Decode `%XX` escapes. A malformed escape is kept as written.
pub fn percent_decode(text: &str) -> String {
    fn hex(byte: u8) -> Option<u8> {
        (byte as char).to_digit(16).map(|digit| digit as u8)
    }
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' && index + 2 < bytes.len() {
            if let (Some(high), Some(low)) = (hex(bytes[index + 1]), hex(bytes[index + 2])) {
                out.push(high * 16 + low);
                index += 3;
                continue;
            }
        }
        out.push(bytes[index]);
        index += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// A `file://` URI is a path (percent-decoded), an absolute path is a path, anything else
/// is an icon-theme name.
pub fn classify_icon(value: &str) -> IconSource {
    let value = value.trim();
    if value.is_empty() {
        return IconSource::None;
    }
    if value
        .get(..5)
        .is_some_and(|scheme| scheme.eq_ignore_ascii_case("file:"))
    {
        let mut rest = &value[5..];
        if let Some(after) = rest.strip_prefix("//") {
            rest = after.strip_prefix("localhost").unwrap_or(after);
        }
        let path = percent_decode(rest);
        return if path.starts_with('/') {
            IconSource::Path(PathBuf::from(path))
        } else {
            IconSource::None
        };
    }
    if value.starts_with('/') {
        IconSource::Path(PathBuf::from(value))
    } else {
        IconSource::Name(value.to_string())
    }
}

/// The fields of the `image-data` hint, `(iiibiiay)`.
pub struct RawImage<'a> {
    pub width: i32,
    pub height: i32,
    pub rowstride: i32,
    pub has_alpha: bool,
    pub bits_per_sample: i32,
    pub channels: i32,
    pub data: &'a [u8],
}

/// Convert raw pixels to the RGBA container the shell reads.
pub fn encode_raw(image: &RawImage) -> Result<Vec<u8>, String> {
    let (width, height) = (image.width, image.height);
    if width <= 0 || height <= 0 || width as usize > MAX_SIDE || height as usize > MAX_SIDE {
        return Err(format!("image-data size {width}x{height} is not supported"));
    }
    if image.bits_per_sample != 8 || !(image.channels == 3 || image.channels == 4) {
        return Err(format!(
            "image-data format ({} bits, {} channels) is not supported",
            image.bits_per_sample, image.channels
        ));
    }
    if image.has_alpha != (image.channels == 4) {
        return Err("image-data alpha flag does not match its channels".into());
    }
    let (width, height) = (width as usize, height as usize);
    let channels = image.channels as usize;
    let stride =
        usize::try_from(image.rowstride).map_err(|_| "image-data rowstride is negative")?;
    if stride < width * channels || image.data.len() < stride * (height - 1) + width * channels {
        return Err("image-data is shorter than its size says".into());
    }
    let mut out = Vec::with_capacity(RAW_MAGIC.len() + 8 + width * height * 4);
    out.extend_from_slice(RAW_MAGIC);
    out.extend_from_slice(&(width as u32).to_le_bytes());
    out.extend_from_slice(&(height as u32).to_le_bytes());
    for row in 0..height {
        let line = &image.data[row * stride..row * stride + width * channels];
        for pixel in line.chunks_exact(channels) {
            out.extend_from_slice(&pixel[..3]);
            out.push(if channels == 4 { pixel[3] } else { 255 });
        }
    }
    Ok(out)
}

/// Read a picture file now, with a size limit. The error says why it failed.
pub fn read_file(path: &Path) -> Result<Vec<u8>, String> {
    let shown = path.display();
    let metadata = fs::metadata(path).map_err(|error| format!("{shown}: {error}"))?;
    if !metadata.is_file() {
        return Err(format!("{shown}: not a regular file"));
    }
    if metadata.len() > MAX_FILE_BYTES {
        return Err(format!("{shown}: larger than {MAX_FILE_BYTES} bytes"));
    }
    let mut bytes = Vec::with_capacity(metadata.len() as usize);
    fs::File::open(path)
        .and_then(|file| file.take(MAX_FILE_BYTES + 1).read_to_end(&mut bytes))
        .map_err(|error| format!("{shown}: {error}"))?;
    if bytes.is_empty() || bytes.len() as u64 > MAX_FILE_BYTES {
        return Err(format!("{shown}: empty or too large"));
    }
    Ok(bytes)
}

/// What a notification came with, in the order the specification ranks it.
pub struct Sources<'a> {
    /// The converted `image-data` hint, or why it could not be used; `None` if absent.
    pub image_data: Option<Result<Vec<u8>, String>>,
    pub image_path: Option<&'a str>,
    pub app_icon: &'a str,
}

#[derive(Debug, Default)]
pub struct Resolved {
    /// The picture's bytes, read now.
    pub image: Option<Vec<u8>>,
    /// An icon-theme name, when the sender gave one instead of (or besides) a picture.
    pub icon_name: String,
    /// Why a source was skipped; for the log.
    pub problems: Vec<String>,
}

pub fn resolve(sources: Sources) -> Resolved {
    let mut resolved = Resolved::default();
    match sources.image_data {
        Some(Ok(bytes)) => resolved.image = Some(bytes),
        Some(Err(reason)) => resolved.problems.push(reason),
        None => {}
    }
    let hint = sources.image_path.map(classify_icon);
    let app = classify_icon(sources.app_icon);
    for source in [&hint, &Some(app)].into_iter().flatten() {
        match source {
            IconSource::Path(path) if resolved.image.is_none() => match read_file(path) {
                Ok(bytes) => resolved.image = Some(bytes),
                Err(reason) => resolved.problems.push(reason),
            },
            IconSource::Name(name) if resolved.icon_name.is_empty() => {
                resolved.icon_name = name.clone();
            }
            _ => {}
        }
    }
    resolved
}

/// `$XDG_RUNTIME_DIR/mrx/notify`, or none when there is no runtime directory.
pub fn image_dir() -> Option<PathBuf> {
    let base = std::env::var_os("XDG_RUNTIME_DIR").filter(|value| !value.is_empty())?;
    Some(PathBuf::from(base).join("mrx").join("notify"))
}

/// Create the directory (owner only) and empty it: copies from an earlier run are stale.
pub fn prepare_dir(dir: &Path) -> std::io::Result<()> {
    fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(dir)?;
    for entry in fs::read_dir(dir)?.flatten() {
        let _ = fs::remove_file(entry.path());
    }
    Ok(())
}

/// Keep `bytes` as the picture of notification `id`; returns where. Written whole and renamed
/// into place, so a reader never sees half a file.
pub fn store(dir: &Path, id: u32, bytes: &[u8]) -> Result<PathBuf, String> {
    let target = dir.join(id.to_string());
    let temp = dir.join(format!(".{id}.tmp"));
    let result = (|| -> std::io::Result<()> {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&temp)?;
        file.write_all(bytes)?;
        drop(file);
        fs::rename(&temp, &target)
    })();
    match result {
        Ok(()) => Ok(target),
        Err(error) => {
            let _ = fs::remove_file(&temp);
            Err(format!("{}: {error}", target.display()))
        }
    }
}

pub fn remove(dir: &Path, id: u32) {
    let _ = fs::remove_file(dir.join(id.to_string()));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn scratch(tag: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "mrx-notify-image-{tag}-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn percent_escapes_are_decoded_and_bad_ones_kept() {
        assert_eq!(percent_decode("a%20b%2Fc"), "a b/c");
        assert_eq!(percent_decode("100%"), "100%");
        assert_eq!(percent_decode("%zz%4"), "%zz%4");
        assert_eq!(percent_decode("%C3%A9"), "\u{e9}");
        assert_eq!(percent_decode("%41"), "A");
        assert_eq!(percent_decode("%\u{e9}x"), "%\u{e9}x");
    }

    #[test]
    fn chromiums_file_uri_becomes_a_path_with_its_case_kept() {
        let uri = "file:///tmp/org.chromium.Chromium.scoped_dir.AbC123/logo.png";
        assert_eq!(
            classify_icon(uri),
            IconSource::Path("/tmp/org.chromium.Chromium.scoped_dir.AbC123/logo.png".into())
        );
        assert_eq!(
            classify_icon("file:///home/u/My%20Pictures/a.png"),
            IconSource::Path("/home/u/My Pictures/a.png".into())
        );
        assert_eq!(
            classify_icon("FILE://localhost/tmp/x.png"),
            IconSource::Path("/tmp/x.png".into())
        );
        assert_eq!(
            classify_icon("file:/tmp/x.png"),
            IconSource::Path("/tmp/x.png".into())
        );
    }

    #[test]
    fn paths_names_and_nonsense_are_told_apart() {
        assert_eq!(
            classify_icon("/usr/share/pixmaps/a.png"),
            IconSource::Path("/usr/share/pixmaps/a.png".into())
        );
        // A plain absolute path is not percent-decoded: '%' is part of the name.
        assert_eq!(
            classify_icon("/tmp/100%25.png"),
            IconSource::Path("/tmp/100%25.png".into())
        );
        assert_eq!(
            classify_icon("  chromium  "),
            IconSource::Name("chromium".into())
        );
        assert_eq!(classify_icon(""), IconSource::None);
        assert_eq!(classify_icon("file://relative/x.png"), IconSource::None);
    }

    fn raw(width: i32, height: i32, stride: i32, alpha: bool, data: &[u8]) -> RawImage<'_> {
        RawImage {
            width,
            height,
            rowstride: stride,
            has_alpha: alpha,
            bits_per_sample: 8,
            channels: if alpha { 4 } else { 3 },
            data,
        }
    }

    #[test]
    fn raw_pixels_become_rgba_and_honour_the_row_stride() {
        // 2x2 RGB, rows padded to 8 bytes.
        let rgb = [
            1, 2, 3, 4, 5, 6, 0, 0, //
            7, 8, 9, 10, 11, 12, 0, 0,
        ];
        let out = encode_raw(&raw(2, 2, 8, false, &rgb)).unwrap();
        assert_eq!(&out[..8], RAW_MAGIC);
        assert_eq!(u32::from_le_bytes(out[8..12].try_into().unwrap()), 2);
        assert_eq!(u32::from_le_bytes(out[12..16].try_into().unwrap()), 2);
        assert_eq!(
            &out[16..],
            &[1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255]
        );
        let rgba = [9, 8, 7, 6];
        let out = encode_raw(&raw(1, 1, 4, true, &rgba)).unwrap();
        assert_eq!(&out[16..], &[9, 8, 7, 6]);
    }

    #[test]
    fn bad_raw_pixels_are_refused_with_a_reason() {
        let data = [0u8; 16];
        assert!(encode_raw(&raw(0, 2, 8, false, &data)).is_err());
        assert!(encode_raw(&raw(MAX_SIDE as i32 + 1, 1, 4, true, &data)).is_err());
        assert!(encode_raw(&raw(2, 2, 8, false, &data[..10])).is_err());
        assert!(encode_raw(&raw(2, 2, 3, false, &data)).is_err());
        assert!(encode_raw(&raw(2, 2, -8, false, &data)).is_err());
        let mut odd = raw(1, 1, 4, true, &data);
        odd.bits_per_sample = 16;
        assert!(encode_raw(&odd).is_err());
        let mut mismatch = raw(1, 1, 4, true, &data);
        mismatch.channels = 3;
        assert!(encode_raw(&mismatch).is_err());
    }

    #[test]
    fn files_are_read_now_and_limits_hold() {
        let dir = scratch("read");
        let file = dir.join("icon.png");
        fs::write(&file, b"png-bytes").unwrap();
        assert_eq!(read_file(&file).unwrap(), b"png-bytes");
        assert!(read_file(&dir.join("gone.png")).is_err());
        assert!(read_file(&dir).is_err());
        fs::write(dir.join("empty"), b"").unwrap();
        assert!(read_file(&dir.join("empty")).is_err());
        fs::write(dir.join("big"), vec![0u8; MAX_FILE_BYTES as usize + 1]).unwrap();
        assert!(read_file(&dir.join("big")).is_err());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn image_data_wins_then_image_path_then_app_icon() {
        let dir = scratch("order");
        let hint = dir.join("icon.png");
        let app = dir.join("logo.png");
        fs::write(&hint, b"HINT").unwrap();
        fs::write(&app, b"APP").unwrap();
        let app_uri = format!("file://{}", app.display());

        let both = resolve(Sources {
            image_data: Some(Ok(b"DATA".to_vec())),
            image_path: hint.to_str(),
            app_icon: &app_uri,
        });
        assert_eq!(both.image.as_deref(), Some(&b"DATA"[..]));

        let path_first = resolve(Sources {
            image_data: None,
            image_path: hint.to_str(),
            app_icon: &app_uri,
        });
        assert_eq!(path_first.image.as_deref(), Some(&b"HINT"[..]));

        let app_only = resolve(Sources {
            image_data: None,
            image_path: None,
            app_icon: &app_uri,
        });
        assert_eq!(app_only.image.as_deref(), Some(&b"APP"[..]));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_vanished_file_falls_through_and_names_survive() {
        let dir = scratch("gone");
        let uri = format!("file://{}/logo.png", dir.display());
        let resolved = resolve(Sources {
            image_data: Some(Err("bad pixels".into())),
            image_path: Some(&uri),
            app_icon: "chromium",
        });
        assert!(resolved.image.is_none());
        assert_eq!(resolved.icon_name, "chromium");
        assert_eq!(resolved.problems.len(), 2);
        assert!(resolved.problems[0].contains("bad pixels"));
        assert!(resolved.problems[1].contains("logo.png"));
        // A name in the image-path hint is an icon name too.
        let named = resolve(Sources {
            image_data: None,
            image_path: Some("mail-unread"),
            app_icon: "thunderbird",
        });
        assert_eq!(named.icon_name, "mail-unread");
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn copies_are_whole_replaceable_and_removable() {
        let dir = scratch("store").join("notify");
        prepare_dir(&dir).unwrap();
        let path = store(&dir, 7, b"first").unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"first");
        store(&dir, 7, b"second").unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"second");
        assert!(!dir.join(".7.tmp").exists());
        remove(&dir, 7);
        assert!(!path.exists());
        store(&dir, 8, b"x").unwrap();
        prepare_dir(&dir).unwrap();
        assert!(!dir.join("8").exists(), "stale copies are cleared");
        fs::remove_dir_all(dir.parent().unwrap()).unwrap();
    }
}
