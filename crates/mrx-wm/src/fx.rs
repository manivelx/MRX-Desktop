//! Pure pixel generators for the compositor's effects: antialiased rounded corners and soft
//! shadows. They only build 8-bit alpha bitmaps; the compositor uploads and draws them.

/// Coverage (0-255) of the top-left `r` x `r` corner of a rounded rectangle, antialiased by
/// 4 x 4 supersampling. Pixel (0, 0) is the outermost corner and is empty for r > 1.
pub fn corner_alpha(r: i32) -> Vec<u8> {
    let r = r.max(1) as usize;
    let rf = r as f32;
    let mut out = vec![0u8; r * r];
    for y in 0..r {
        for x in 0..r {
            let mut hits = 0;
            for sy in 0..4 {
                for sx in 0..4 {
                    let px = x as f32 + (sx as f32 + 0.5) / 4.0 - rf;
                    let py = y as f32 + (sy as f32 + 0.5) / 4.0 - rf;
                    if px * px + py * py <= rf * rf {
                        hits += 1;
                    }
                }
            }
            out[y * r + x] = (hits * 255 / 16) as u8;
        }
    }
    out
}

/// A whole `w` x `h` rounded rectangle (255 inside, antialiased corners).
pub fn rounded_rect(w: i32, h: i32, r: i32) -> Vec<u8> {
    let (w, h) = (w.max(1) as usize, h.max(1) as usize);
    let r = (r.max(0) as usize).min(w / 2).min(h / 2);
    let mut out = vec![255u8; w * h];
    if r > 1 {
        let tl = corner_alpha(r as i32);
        for corner in 0..4u8 {
            let c = mirror_corner(&tl, r as i32, corner);
            let (ox, oy) = (
                if corner & 1 == 1 { w - r } else { 0 },
                if corner & 2 == 2 { h - r } else { 0 },
            );
            for y in 0..r {
                for x in 0..r {
                    out[(oy + y) * w + ox + x] = c[y * r + x];
                }
            }
        }
    }
    out
}

/// Mirror a top-left corner bitmap for another corner (0 = TL, 1 = TR, 2 = BL, 3 = BR).
pub fn mirror_corner(tl: &[u8], r: i32, corner: u8) -> Vec<u8> {
    let r = r.max(1) as usize;
    let mut out = vec![0u8; r * r];
    for y in 0..r {
        for x in 0..r {
            let sx = if corner & 1 == 1 { r - 1 - x } else { x };
            let sy = if corner & 2 == 2 { r - 1 - y } else { y };
            out[y * r + x] = tl[sy * r + sx];
        }
    }
    out
}

/// A soft shadow of a `w` x `h` rounded rectangle, built at `1/scale` resolution (the compositor
/// draws it enlarged with a bilinear filter, so it stays cheap). `spread` is the blur reach in
/// real pixels. Returns (bitmap, width, height); the shadow rectangle starts `spread` pixels
/// before the window.
pub fn shadow_alpha(
    w: i32,
    h: i32,
    radius: i32,
    spread: i32,
    scale: i32,
) -> (Vec<u8>, usize, usize) {
    let q = scale.max(1);
    let bw = ((w + 2 * spread) / q + 2).max(2) as usize;
    let bh = ((h + 2 * spread) / q + 2).max(2) as usize;
    let mut img = vec![0f32; bw * bh];
    let (x0, y0) = ((spread / q) as usize, (spread / q) as usize);
    let (rw, rh) = ((w / q).max(1) as usize, (h / q).max(1) as usize);
    let rr = (radius / q).max(0) as f32;
    for y in 0..rh {
        for x in 0..rw {
            // Round the corners of the source rectangle.
            let cx = if (x as f32) < rr {
                rr - x as f32 - 0.5
            } else if (x as f32) >= rw as f32 - rr {
                x as f32 - (rw as f32 - rr) + 0.5
            } else {
                0.0
            };
            let cy = if (y as f32) < rr {
                rr - y as f32 - 0.5
            } else if (y as f32) >= rh as f32 - rr {
                y as f32 - (rh as f32 - rr) + 0.5
            } else {
                0.0
            };
            if cx * cx + cy * cy <= rr * rr + 0.25 {
                if let Some(px) = img.get_mut((y0 + y) * bw + x0 + x) {
                    *px = 1.0;
                }
            }
        }
    }
    let reach = ((spread / q) as f32 * 0.6).max(1.0) as usize;
    for _ in 0..2 {
        box_blur(&mut img, bw, bh, reach);
    }
    let bytes = img
        .iter()
        .map(|v| (v.clamp(0.0, 1.0) * 255.0) as u8)
        .collect();
    (bytes, bw, bh)
}

/// One horizontal and one vertical running-sum box blur of radius `r`.
fn box_blur(img: &mut [f32], w: usize, h: usize, r: usize) {
    let window = (2 * r + 1) as f32;
    let mut line = vec![0f32; w.max(h)];
    for y in 0..h {
        let row = &mut img[y * w..(y + 1) * w];
        let mut sum: f32 = row.iter().take(r + 1).sum();
        for x in 0..w {
            line[x] = sum / window;
            if x + r + 1 < w {
                sum += row[x + r + 1];
            }
            if x >= r {
                sum -= row[x - r];
            }
        }
        row.copy_from_slice(&line[..w]);
    }
    for x in 0..w {
        let mut sum = 0.0;
        for y in 0..=r.min(h - 1) {
            sum += img[y * w + x];
        }
        for y in 0..h {
            line[y] = sum / window;
            if y + r + 1 < h {
                sum += img[(y + r + 1) * w + x];
            }
            if y >= r {
                sum -= img[(y - r) * w + x];
            }
        }
        for y in 0..h {
            img[y * w + x] = line[y];
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn corner_is_empty_outside_and_full_inside() {
        let c = corner_alpha(10);
        assert_eq!(c[0], 0);
        assert_eq!(c[10 * 10 - 1], 255);
        // The edge pixels along the arc are partially covered: that is the antialiasing.
        assert!(c.iter().any(|v| *v > 0 && *v < 255));
    }

    #[test]
    fn rounded_rect_is_solid_inside_and_cut_at_the_corners() {
        let m = rounded_rect(40, 30, 8);
        assert_eq!(m[15 * 40 + 20], 255);
        assert_eq!(m[0], 0);
        assert_eq!(m[40 * 30 - 1], 0);
        assert_eq!(m[39], 0);
    }

    #[test]
    fn mirrored_corners_match_the_original() {
        let c = corner_alpha(8);
        let br = mirror_corner(&c, 8, 3);
        assert_eq!(br[8 * 8 - 1], c[0]);
        assert_eq!(br[0], c[8 * 8 - 1]);
    }

    #[test]
    fn shadow_is_strongest_inside_and_fades_to_nothing() {
        let (img, w, h) = shadow_alpha(400, 300, 10, 28, 4);
        assert!(img[(h / 2) * w + w / 2] > 200);
        assert_eq!(img[0], 0);
        assert!(img[(h / 2) * w + 1] < 30);
    }
}
