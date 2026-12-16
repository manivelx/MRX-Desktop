//! Pure geometry helpers for ICCCM size hints and EWMH maximize requests.
//!
//! Kept separate from X11 event handling so sizing rules can be tested
//! independently of the window-manager event loop.

use x11rb::properties::WmSizeHints;

/// Fit one axis to ICCCM min/max/base/increment constraints without
/// introducing zero-sized client geometry.
pub(super) fn fit_size_axis(
    available: u32,
    minimum: Option<i32>,
    maximum: Option<i32>,
    base: Option<i32>,
    increment: Option<i32>,
) -> u32 {
    let min = minimum.filter(|v| *v > 0).unwrap_or(1) as u32;
    let max = maximum
        .filter(|v| *v > 0)
        .map(|v| (v as u32).max(min))
        .unwrap_or(u32::MAX);
    let target = available.max(min).min(max);
    let step = increment.filter(|v| *v > 0).unwrap_or(1) as u32;
    let origin = base.filter(|v| *v >= 0).unwrap_or(min as i32) as u32;
    let quantized = if target >= origin {
        origin.saturating_add(((target - origin) / step).saturating_mul(step))
    } else {
        origin
    };
    quantized.clamp(min, max)
}

/// Apply ICCCM min/max/base/increment and aspect hints to a tiled cell.
/// The resulting client is centered in the original cell after constraints.
pub(super) fn constrain_rect(
    rect: mrx_core::layout::Rect,
    hints: Option<&WmSizeHints>,
) -> mrx_core::layout::Rect {
    let Some(hints) = hints else {
        return rect;
    };
    // A tile always wins over a client's minimum size. Firefox and other toolkit windows ask for
    // 400-500 px minimums; honouring them in a small tile made the client spill over its
    // neighbours (the "windows overlap when many are open" bug). The client is told its tile
    // size and clips or scrolls its own content.
    let min = hints.min_size.unwrap_or((1, 1));
    let min = (
        min.0.min(rect.width.min(i32::MAX as u32) as i32),
        min.1.min(rect.height.min(i32::MAX as u32) as i32),
    );
    let max = hints.max_size.unwrap_or((0, 0));
    let base = hints.base_size.unwrap_or(min);
    let increment = hints.size_increment.unwrap_or((1, 1));
    let min_w = min.0.max(1) as u32;
    let min_h = min.1.max(1) as u32;
    let mut width = fit_size_axis(
        rect.width,
        Some(min.0),
        (max.0 > 0).then_some(max.0),
        Some(base.0),
        Some(increment.0),
    );
    let mut height = fit_size_axis(
        rect.height,
        Some(min.1),
        (max.1 > 0).then_some(max.1),
        Some(base.1),
        Some(increment.1),
    );

    if let Some((minimum_aspect, maximum_aspect)) = hints.aspect {
        if minimum_aspect.numerator > 0
            && minimum_aspect.denominator > 0
            && (width as i64) * (minimum_aspect.denominator as i64)
                < (height as i64) * (minimum_aspect.numerator as i64)
        {
            let candidate = ((width as i64) * (minimum_aspect.denominator as i64)
                / (minimum_aspect.numerator as i64))
                .max(1) as u32;
            if candidate >= min_h {
                height = candidate.min(height);
            } else {
                let candidate = ((height as i64) * (minimum_aspect.numerator as i64)
                    + minimum_aspect.denominator as i64
                    - 1)
                    / minimum_aspect.denominator as i64;
                width = width.max(candidate as u32);
            }
        }
        if maximum_aspect.numerator > 0
            && maximum_aspect.denominator > 0
            && (width as i64) * (maximum_aspect.denominator as i64)
                > (height as i64) * (maximum_aspect.numerator as i64)
        {
            let candidate = ((height as i64) * (maximum_aspect.numerator as i64)
                / (maximum_aspect.denominator as i64))
                .max(1) as u32;
            if candidate >= min_w {
                width = candidate.min(width);
            } else {
                let candidate = ((width as i64) * (maximum_aspect.denominator as i64)
                    + maximum_aspect.numerator as i64
                    - 1)
                    / maximum_aspect.numerator as i64;
                height = height.max(candidate as u32);
            }
        }
    }

    // Whatever the hints said, never leave the cell.
    width = width.min(rect.width.max(1));
    height = height.min(rect.height.max(1));
    let dx = (rect.width as i64 - width as i64) / 2;
    let dy = (rect.height as i64 - height as i64) / 2;
    let x = (rect.x as i64 + dx).clamp(i32::MIN as i64, i32::MAX as i64) as i32;
    let y = (rect.y as i64 + dy).clamp(i32::MIN as i64, i32::MAX as i64) as i32;
    mrx_core::layout::Rect {
        x,
        y,
        width,
        height,
    }
}

/// Compute an EWMH maximize rectangle from the pre-maximize geometry. Each
/// axis is independent so horizontal-only and vertical-only requests restore
/// the untouched axis exactly.
pub(super) fn maximized_rect(
    original: mrx_core::layout::Rect,
    workarea: mrx_core::layout::Rect,
    horizontal: bool,
    vertical: bool,
) -> mrx_core::layout::Rect {
    mrx_core::layout::Rect {
        x: if horizontal { workarea.x } else { original.x },
        y: if vertical { workarea.y } else { original.y },
        width: if horizontal {
            workarea.width
        } else {
            original.width
        },
        height: if vertical {
            workarea.height
        } else {
            original.height
        },
    }
}
