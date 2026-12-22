//! Optional in-process XRender compositor with a horizontal workspace slide.
//!
//! It runs on its own thread with its own X connection, so a failure here closes
//! that connection (the server then undoes the redirection) and the window manager
//! carries on. Nothing is drawn unless something changed.
//!
//! Named window pixmaps outlive an unmap. That is what the slide uses: the windows
//! leaving and arriving are drawn from pixmaps this thread already holds.
use crate::{stats::Stats, wait};
use anyhow::{bail, Context, Result};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    hash::Hash,
    os::fd::AsRawFd,
    sync::mpsc,
    thread,
    time::{Duration, Instant},
};
use tracing::{info, warn};
use x11rb::{
    connection::Connection,
    protocol::{
        composite::{ConnectionExt as _, Redirect},
        damage::{ConnectionExt as _, ReportLevel},
        present::{self, ConnectionExt as _},
        randr::ConnectionExt as _,
        render::{self, ConnectionExt as _, CreatePictureAux, PictOp, PictType},
        shape::{self, ConnectionExt as _},
        xfixes::ConnectionExt as _,
        xproto::{self, ConnectionExt as _, EventMask, MapState, Window, WindowClass},
        Event,
    },
    rust_connection::RustConnection,
    CURRENT_TIME, NONE,
};

/// Full-screen windows stay composited by default: handing the screen to the server and
/// taking it back made video players flash when their controls hid. Set
/// `MRX_UNREDIRECT_FULLSCREEN=1`, or create `~/.config/mrx/unredirect-fullscreen`, to restore
/// the old behaviour. Read once at start.
fn keep_redirected() -> bool {
    let flag = std::env::var_os("XDG_CONFIG_HOME")
        .map(std::path::PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| std::path::PathBuf::from(h).join(".config")))
        .is_some_and(|dir| dir.join("mrx/unredirect-fullscreen").exists());
    let var =
        std::env::var_os("MRX_UNREDIRECT_FULLSCREEN").is_some_and(|v| v != "0" && !v.is_empty());
    !(flag || var)
}

/// Visual effects drawn by the compositor.
#[derive(Clone, Copy, Debug)]
pub struct Effects {
    /// Corner radius of ordinary windows (0 = square).
    pub radius: i32,
    pub shadows: bool,
    /// Blur what is behind translucent windows.
    pub blur: bool,
    /// Open, close and glide animations.
    pub animations: bool,
}

/// How far a shadow reaches, and how far it drops.
const SHADOW_SPREAD: i32 = 32;
const SHADOW_DROP: i32 = 10;
const SHADOW_ALPHA: f64 = 0.8;
/// Shadows and the blur are built at this fraction of the real size: they are soft anyway.
const FX_SCALE: i32 = 4;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl Area {
    pub fn new(x: i32, y: i32, width: i32, height: i32) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }
    fn is_empty(self) -> bool {
        self.width <= 0 || self.height <= 0
    }
    fn union(self, other: Self) -> Self {
        if self.is_empty() {
            return other;
        }
        if other.is_empty() {
            return self;
        }
        let (x, y) = (self.x.min(other.x), self.y.min(other.y));
        let right = (self.x + self.width).max(other.x + other.width);
        let bottom = (self.y + self.height).max(other.y + other.height);
        Self::new(x, y, right - x, bottom - y)
    }
    fn intersect(self, other: Self) -> Self {
        let (x, y) = (self.x.max(other.x), self.y.max(other.y));
        let right = (self.x + self.width).min(other.x + other.width);
        let bottom = (self.y + self.height).min(other.y + other.height);
        Self::new(x, y, (right - x).max(0), (bottom - y).max(0))
    }
    /// True when `inner` lies completely inside this area.
    fn holds(self, inner: Self) -> bool {
        inner.x >= self.x
            && inner.y >= self.y
            && inner.x + inner.width <= self.x + self.width
            && inner.y + inner.height <= self.y + self.height
    }
    fn rectangle(self) -> xproto::Rectangle {
        xproto::Rectangle {
            x: self.x as i16,
            y: self.y as i16,
            width: self.width.max(0) as u16,
            height: self.height.max(0) as u16,
        }
    }
}

/// Incoming windows with a fresh replacement capture no longer need their old retained pixmap.
fn retained_windows_to_release(
    incoming: impl Iterator<Item = Window>,
    fresh: &HashSet<Window>,
) -> Vec<Window> {
    incoming.filter(|window| fresh.contains(window)).collect()
}

/// Select retained captures superseded by a fresh mapped surface once no slide uses them.
fn retained_windows_to_release_when_idle(
    retained: &HashSet<Window>,
    tracked: impl Iterator<Item = (Window, bool, bool, bool)>,
    slide_running: bool,
) -> Vec<Window> {
    if slide_running {
        return Vec::new();
    }
    tracked
        .filter_map(|(window, mapped, has_surface, recapturing)| {
            (retained.contains(&window) && mapped && has_surface && !recapturing).then_some(window)
        })
        .collect()
}

/// Select stale cache entries only when the soft size limit is exceeded. Live entries
/// may temporarily take the cache over the limit; evicting them every frame would cause
/// animation-time resource churn.
fn stale_cache_keys<K>(
    keys: impl Iterator<Item = K>,
    live: &HashSet<K>,
    cache_len: usize,
    soft_limit: usize,
) -> Vec<K>
where
    K: Copy + Eq + Hash,
{
    if cache_len <= soft_limit {
        return Vec::new();
    }
    keys.filter(|key| !live.contains(key))
        .take(cache_len - soft_limit)
        .collect()
}

/// Select cached blur backdrops that are no longer backed by a live source pixmap or
/// whose sampled area intersects damage behind them.
fn stale_blur_cache_keys(
    entries: impl Iterator<Item = (u32, Area)>,
    live: &HashSet<u32>,
    dirty: Area,
) -> Vec<u32> {
    entries
        .filter_map(|(key, area)| {
            (!live.contains(&key) || !area.intersect(dirty).is_empty()).then_some(key)
        })
        .collect()
}

/// The changed parts of the screen, kept as a few separate rectangles instead of one bounding
/// box, so two small changes far apart do not repaint everything between them. Past
/// `Damage::MAX` rectangles it falls back to the bounding box.
#[derive(Clone, Copy, Debug)]
struct Damage {
    rects: [Area; Damage::MAX],
    len: usize,
}

impl Default for Damage {
    fn default() -> Self {
        Self {
            rects: [Area::default(); Self::MAX],
            len: 0,
        }
    }
}

impl From<Area> for Damage {
    fn from(area: Area) -> Self {
        let mut damage = Self::default();
        damage.add(area);
        damage
    }
}

impl Damage {
    const MAX: usize = 8;
    /// Rectangles closer than this are merged: one bigger copy is cheaper than two requests.
    const GAP: i32 = 24;

    fn is_empty(&self) -> bool {
        self.len == 0
    }
    fn rects(&self) -> &[Area] {
        &self.rects[..self.len]
    }
    fn add(&mut self, area: Area) {
        if area.is_empty() {
            return;
        }
        let mut area = area;
        // Merge with every rectangle it overlaps or nearly touches; a merge can grow the
        // rectangle, so look again until nothing more is near.
        loop {
            let near = Area::new(
                area.x - Self::GAP,
                area.y - Self::GAP,
                area.width + 2 * Self::GAP,
                area.height + 2 * Self::GAP,
            );
            let Some(i) = self
                .rects()
                .iter()
                .position(|r| !r.intersect(near).is_empty())
            else {
                break;
            };
            area = area.union(self.rects[i]);
            self.len -= 1;
            self.rects[i] = self.rects[self.len];
        }
        if self.len == Self::MAX {
            let all = self.bounds().union(area);
            self.rects[0] = all;
            self.len = 1;
            return;
        }
        self.rects[self.len] = area;
        self.len += 1;
    }
    fn union(mut self, other: impl Into<Damage>) -> Self {
        for rect in other.into().rects() {
            self.add(*rect);
        }
        self
    }
    fn intersect(self, clip: Area) -> Self {
        let mut out = Self::default();
        for rect in self.rects() {
            out.add(rect.intersect(clip));
        }
        out
    }
    fn bounds(&self) -> Area {
        self.rects()
            .iter()
            .fold(Area::default(), |all, rect| all.union(*rect))
    }
    fn touches(&self, area: Area) -> bool {
        self.rects().iter().any(|r| !r.intersect(area).is_empty())
    }
    fn pixels(&self) -> i64 {
        self.rects()
            .iter()
            .map(|r| i64::from(r.width) * i64::from(r.height))
            .sum()
    }
    fn rectangles(&self) -> Vec<xproto::Rectangle> {
        self.rects().iter().map(|r| r.rectangle()).collect()
    }
}

/// One workspace change on one monitor.
#[derive(Debug)]
pub struct Slide {
    pub area: Area,
    /// +1 when moving to a higher workspace (content travels left), -1 otherwise.
    pub direction: i32,
    pub outgoing: Vec<Window>,
    pub incoming: Vec<Window>,
    /// Docks and bars: they stay still, above the sliding windows.
    pub above: Vec<Window>,
    pub duration: Duration,
}

fn lerp_area(from: Area, to: Area, p: f64) -> Area {
    let mix = |a: i32, b: i32| (f64::from(a) + (f64::from(b) - f64::from(a)) * p).round() as i32;
    Area::new(
        mix(from.x, to.x),
        mix(from.y, to.y),
        mix(from.width, to.width),
        mix(from.height, to.height),
    )
}

/// Where and how large a window is drawn at this instant, in fractional pixels, and how
/// opaque. Fractions matter: rounding to whole pixels makes the end of every ease step.
#[derive(Clone, Copy)]
struct Pose {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    fade: f64,
}

fn ease_out_cubic(t: f64) -> f64 {
    let rest = 1.0 - t.clamp(0.0, 1.0);
    1.0 - rest * rest * rest
}

/// Horizontal offsets of the leaving and arriving windows. `start` is where the
/// leaving set begins, which is not zero when a slide is interrupted.
fn offsets(start: i32, direction: i32, width: i32, t: f64) -> (i32, i32) {
    let end = -direction * width;
    let out = start + (f64::from(end - start) * ease_out_cubic(t)).round() as i32;
    (out, out + direction * width)
}

struct Running {
    slide: Slide,
    start: i32,
    began: Instant,
}

impl Running {
    fn progress(&self) -> f64 {
        if self.slide.duration.is_zero() {
            return 1.0;
        }
        self.began.elapsed().as_secs_f64() / self.slide.duration.as_secs_f64()
    }
}

#[derive(Clone)]
pub struct Handle {
    tx: mpsc::Sender<Command>,
    waker: std::sync::Arc<wait::Waker>,
}

enum Command {
    Slide(Slide),
    Flash,
    Effects(Effects),
}

/// The screenshot flash: a white veil that fades out.
const FLASH_TIME: Duration = Duration::from_millis(200);

impl Handle {
    pub fn slide(&self, slide: Slide) {
        if self.tx.send(Command::Slide(slide)).is_ok() {
            self.waker.wake();
        }
    }

    /// Change corners, shadows and blur while running.
    pub fn set_effects(&self, effects: Effects) {
        if self.tx.send(Command::Effects(effects)).is_ok() {
            self.waker.wake();
        }
    }

    /// Flash the screen once (after a screenshot has been taken, so it is not in the picture).
    pub fn flash(&self) {
        if self.tx.send(Command::Flash).is_ok() {
            self.waker.wake();
        }
    }
}

/// Start the compositor and wait until it owns the screen, or report why it cannot.
/// `on_failure` runs if it stops with an error later.
pub fn start(effects: Effects, on_failure: impl FnOnce() + Send + 'static) -> Result<Handle> {
    let (tx, rx) = mpsc::channel();
    let (waker, wakeup) = wait::pair()?;
    let (ready_tx, ready_rx) = mpsc::channel();
    thread::Builder::new()
        .name("mrx-compositor".into())
        .spawn(move || {
            let mut renderer = match Renderer::new(effects) {
                Ok(renderer) => {
                    let _ = ready_tx.send(Ok(()));
                    renderer
                }
                Err(error) => {
                    let _ = ready_tx.send(Err(error));
                    return;
                }
            };
            let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                renderer.run(&rx, &wakeup)
            }));
            // Closing the connection releases the redirection, overlay and selection.
            drop(renderer);
            match result {
                Ok(Ok(())) => info!("compositor stopped"),
                Ok(Err(error)) => {
                    warn!(error = %format!("{error:#}"), "compositor failed");
                    on_failure();
                }
                Err(_) => {
                    warn!("compositor panicked");
                    on_failure();
                }
            }
        })?;
    ready_rx
        .recv_timeout(Duration::from_secs(3))
        .context("compositor did not start in time")??;
    Ok(Handle {
        tx,
        waker: std::sync::Arc::new(waker),
    })
}

/// A window's contents as the server last had them.
struct Surface {
    pixmap: u32,
    picture: u32,
    width: i32,
    height: i32,
}

struct Tracked {
    x: i32,
    y: i32,
    /// Size including the border, which is part of the named pixmap.
    width: i32,
    height: i32,
    mapped: bool,
    override_redirect: bool,
    /// The shell's reusable popup (control centre, launcher, ...): it opens and closes with
    /// the compositor's slide instead of animating itself.
    popup: bool,
    /// Any MRX shell window (bar, dock, rail, wallpaper, lock...): it draws its own look, so no
    /// shadow, blur or corner mask is added.
    shell: bool,
    input_only: bool,
    format: u32,
    alpha: bool,
    damage: u32,
    surface: Option<Surface>,
    opacity: u32,
    /// When the window last appeared; drives the open animation.
    appeared: Option<Instant>,
    /// A tile that is changing place or size glides from its old rectangle.
    glide: Option<(Area, Instant)>,
    /// When it was last hidden; a destroy soon after is a close, not a workspace change.
    hidden_at: Option<Instant>,
    /// After a resize the old picture stays (stretched) until the client has painted at the new
    /// size, so a resizing panel never flashes blank.
    recapture: Option<Instant>,
    /// Where the picture kept during a `recapture` was drawn before the resize.
    stale: Area,
    /// First time this window is mapped: nothing is drawn until the client has painted (or a
    /// short time passed), so a new window never shows as a black rectangle.
    unpainted: Option<Instant>,
    seen_map: bool,
}

/// A closed window's last picture, fading out where it was.
struct Ghost {
    surface: Surface,
    area: Area,
    popup: bool,
    opacity: u32,
    started: Instant,
    /// The window this picture belongs to, for a window that unmapped but may still be
    /// destroyed (a close); until then the picture stays exactly as it was.
    window: Window,
    hold: bool,
}

/// How long an unmapped window's picture is kept in place waiting for its destroy, so a close
/// does not blink between the unmap and the fade.
const HOLD_TIME: Duration = Duration::from_millis(60);

impl Tracked {
    fn area(&self) -> Area {
        Area::new(self.x, self.y, self.width, self.height)
    }

    /// Size and corner radius of the rounded mask this window is drawn through while it
    /// animates. The mask is sampled together with the picture, so it has the picture's size,
    /// which lags behind the window's until the client has repainted after a resize.
    fn shape_key(&self, radius: i32) -> (i32, i32, i32) {
        let (w, h) = self
            .surface
            .as_ref()
            .map_or((self.width, self.height), |s| (s.width, s.height));
        (w, h, radius.min(w.min(h) / 2))
    }

    /// The window is no longer shown: drop everything that was waiting on it. A pending
    /// `recapture` left behind would map it again when its time ran out.
    fn hide(&mut self) {
        self.mapped = false;
        self.appeared = None;
        self.recapture = None;
        self.unpainted = None;
        self.hidden_at = Some(Instant::now());
    }
}

struct Renderer {
    conn: RustConnection,
    root: Window,
    overlay: Window,
    owner: Window,
    selection: u32,
    opacity_atom: u32,
    formats: HashMap<u32, (u32, bool)>,
    overlay_format: u32,
    root_depth: u8,
    screen: Area,
    back: u32,
    back_picture: u32,
    overlay_picture: u32,
    /// Bottom-to-top order of every root child.
    order: Vec<Window>,
    windows: HashMap<Window, Tracked>,
    /// Last contents of windows that were hidden, kept for the slide back.
    retained: HashMap<Window, Surface>,
    ghosts: Vec<Ghost>,
    damaged: Damage,
    running: Option<Running>,
    flash: Option<Instant>,
    present: bool,
    present_serial: u32,
    /// Set while a presented frame has not been shown yet.
    waiting_since: Option<Instant>,
    /// Opt-in frame statistics (`MRX_COMPOSITOR_STATS=1`).
    stats: Stats,
    /// A full-screen opaque window is drawn by the server directly.
    unredirected: bool,
    /// Never hand a full-screen window to the server (the default, see `keep_redirected`).
    keep_redirected: bool,
    stopped: bool,
    effects: Effects,
    paint_region: Damage,
    /// Blurred backdrops of resting glass windows by window pixmap: (picture, pixmap, area).
    /// They stay valid until something behind the window changes, so a blinking cursor in
    /// a glass terminal does not redo the blur (and repaint everything near it) every time.
    blur_cache: RefCell<HashMap<u32, (u32, u32, Area)>>,
    /// Damage that did not come from a glass window painting itself.
    backdrop_dirty: Area,
    a8_format: u32,
    scanline_pad: u32,
    /// Corner masks by (radius, corner) and shadows by (width, height): picture and pixmap.
    corners: HashMap<(i32, u8), (u32, u32)>,
    shadows: HashMap<(i32, i32), (u32, u32)>,
    /// Whole-window rounded masks by (width, height, radius), used while a window animates.
    shapes: HashMap<(i32, i32, i32), (u32, u32)>,
}

/// Longest wait for the server to report a presented frame. A missed event costs this long,
/// so it is kept to about two frames at 60 Hz (50 ms made each miss a visible 20 fps hitch).
const PRESENT_TIMEOUT: Duration = Duration::from_millis(34);
/// Frame interval when the Present extension is not available.
const TIMER_FRAME: Duration = Duration::from_millis(16);
/// How long a resized window keeps its old picture if the client never paints.
const RECAPTURE_LIMIT: Duration = Duration::from_millis(120);
/// How long a new window stays hidden if the client never paints.
const UNPAINTED_LIMIT: Duration = Duration::from_millis(450);
/// Open and close animations of ordinary windows.
const OPEN_TIME: Duration = Duration::from_millis(280);
const CLOSE_TIME: Duration = Duration::from_millis(170);
const GLIDE_TIME: Duration = Duration::from_millis(280);
/// How far (pixels) a window rises while it opens, and sinks while it closes.
const OPEN_TRAVEL: f64 = 16.0;
/// The shell's popups: how long they take to drop in, and how far above their place they start.
const POPUP_TIME: Duration = Duration::from_millis(320);
const POPUP_TRAVEL: f64 = 22.0;
const POPUP_CLOSE_TIME: Duration = Duration::from_millis(150);
const CLOSE_TRAVEL: f64 = 8.0;

impl Renderer {
    fn new(effects: Effects) -> Result<Self> {
        let (conn, screen_num) = x11rb::connect(None).context("connect to X11 display")?;
        let screen = conn.setup().roots[screen_num].clone();
        let root = screen.root;
        let composite = conn.composite_query_version(0, 4)?.reply()?;
        if (composite.major_version, composite.minor_version) < (0, 3) {
            bail!("XComposite 0.3 or newer is required");
        }
        conn.damage_query_version(1, 1)?.reply()?;
        conn.render_query_version(0, 11)?.reply()?;
        conn.xfixes_query_version(5, 0)?.reply()?;
        conn.shape_query_version()?.reply()?;
        let present = std::env::var_os("MRX_COMPOSITOR_NO_PRESENT").is_none()
            && conn
                .present_query_version(1, 0)
                .ok()
                .and_then(|cookie| cookie.reply().ok())
                .is_some();

        let reply = conn.render_query_pict_formats()?.reply()?;
        let alpha_formats: HashSet<u32> = reply
            .formats
            .iter()
            .filter(|f| f.type_ == PictType::DIRECT && f.direct.alpha_mask != 0)
            .map(|f| f.id)
            .collect();
        let a8_format = reply
            .formats
            .iter()
            .find(|f| {
                f.type_ == PictType::DIRECT
                    && f.depth == 8
                    && f.direct.alpha_mask == 0xff
                    && f.direct.red_mask == 0
            })
            .map_or(NONE, |f| f.id);
        let scanline_pad = conn
            .setup()
            .pixmap_formats
            .iter()
            .find(|f| f.depth == 8)
            .map_or(32, |f| u32::from(f.scanline_pad));
        let formats: HashMap<u32, (u32, bool)> = reply
            .screens
            .get(screen_num)
            .context("no XRender formats for this screen")?
            .depths
            .iter()
            .flat_map(|depth| depth.visuals.iter())
            .map(|v| (v.visual, (v.format, alpha_formats.contains(&v.format))))
            .collect();

        let name = format!("_NET_WM_CM_S{screen_num}");
        let selection = conn.intern_atom(false, name.as_bytes())?.reply()?.atom;
        let manager = conn.intern_atom(false, b"MANAGER")?.reply()?.atom;
        let opacity_atom = conn
            .intern_atom(false, b"_NET_WM_WINDOW_OPACITY")?
            .reply()?
            .atom;
        if conn.get_selection_owner(selection)?.reply()?.owner != NONE {
            bail!("another compositor already owns {name}");
        }
        let owner = conn.generate_id()?;
        conn.create_window(
            0,
            owner,
            root,
            -10,
            -10,
            1,
            1,
            0,
            WindowClass::INPUT_ONLY,
            x11rb::COPY_FROM_PARENT,
            &xproto::CreateWindowAux::new(),
        )?
        .check()?;
        conn.set_selection_owner(owner, selection, CURRENT_TIME)?
            .check()?;
        if conn.get_selection_owner(selection)?.reply()?.owner != owner {
            bail!("could not acquire {name}");
        }
        let announcement = xproto::ClientMessageEvent::new(
            32,
            root,
            manager,
            [CURRENT_TIME, selection, owner, 0, 0],
        );
        conn.send_event(false, root, EventMask::STRUCTURE_NOTIFY, announcement)?;

        // Event masks are per connection, so this does not disturb the WM's own.
        conn.change_window_attributes(
            root,
            &xproto::ChangeWindowAttributesAux::new()
                .event_mask(EventMask::SUBSTRUCTURE_NOTIFY | EventMask::STRUCTURE_NOTIFY),
        )?
        .check()?;
        conn.composite_redirect_subwindows(root, Redirect::MANUAL)?
            .check()
            .context("redirect windows")?;
        let overlay = conn
            .composite_get_overlay_window(root)?
            .reply()?
            .overlay_win;
        let empty = conn.generate_id()?;
        conn.xfixes_create_region(empty, &[])?;
        conn.xfixes_set_window_shape_region(overlay, shape::SK::INPUT, 0, 0, empty)?
            .check()
            .context("make the overlay click-through")?;
        conn.xfixes_destroy_region(empty)?;
        conn.change_window_attributes(
            overlay,
            &xproto::ChangeWindowAttributesAux::new().event_mask(EventMask::EXPOSURE),
        )?;
        let overlay_visual = conn.get_window_attributes(overlay)?.reply()?.visual;
        let overlay_format = formats
            .get(&overlay_visual)
            .context("no XRender format for the overlay")?
            .0;
        let overlay_picture = conn.generate_id()?;
        conn.render_create_picture(
            overlay_picture,
            overlay,
            overlay_format,
            &CreatePictureAux::new(),
        )?
        .check()?;
        if present {
            let eid = conn.generate_id()?;
            conn.present_select_input(eid, overlay, present::EventMask::COMPLETE_NOTIFY)?
                .check()?;
        }
        let screen_area = Area::new(
            0,
            0,
            i32::from(screen.width_in_pixels),
            i32::from(screen.height_in_pixels),
        );
        let mut renderer = Self {
            conn,
            root,
            overlay,
            owner,
            selection,
            opacity_atom,
            formats,
            overlay_format,
            root_depth: screen.root_depth,
            screen: screen_area,
            back: NONE,
            back_picture: NONE,
            overlay_picture,
            order: Vec::new(),
            windows: HashMap::new(),
            retained: HashMap::new(),
            ghosts: Vec::new(),
            damaged: screen_area.into(),
            running: None,
            flash: None,
            present,
            present_serial: 0,
            waiting_since: None,
            stats: Stats::from_env(),
            unredirected: false,
            keep_redirected: keep_redirected(),
            stopped: false,
            effects: Effects {
                shadows: effects.shadows && a8_format != NONE,
                radius: if a8_format == NONE { 0 } else { effects.radius },
                blur: effects.blur,
                animations: effects.animations,
            },
            paint_region: Damage::default(),
            blur_cache: RefCell::new(HashMap::new()),
            backdrop_dirty: Area::default(),
            a8_format,
            scanline_pad,
            corners: HashMap::new(),
            shadows: HashMap::new(),
            shapes: HashMap::new(),
        };
        renderer.create_back_buffer()?;
        let children = renderer.conn.query_tree(root)?.reply()?.children;
        for window in children {
            renderer.add(window)?;
        }
        let (nice, policy) = renderer.check_priority();
        renderer.log_startup_stats(nice, policy);
        info!(present, "MRX compositor ready (XRender)");
        Ok(renderer)
    }

    /// The compositor thread must not run at a lowered priority: a game, a build or the shell
    /// would then delay its frames. If something (often ananicy) started MRX niced, try to set
    /// this thread back to normal, which only works where RLIMIT_NICE allows it, and say what
    /// happened. Returns the nice value the thread ends up with.
    fn check_priority(&self) -> (i32, i32) {
        // SAFETY: plain syscalls with no pointers; the tid is this thread's own.
        let (tid, policy) = unsafe {
            (
                libc::syscall(libc::SYS_gettid) as libc::id_t,
                libc::sched_getscheduler(0),
            )
        };
        let read = || unsafe { libc::getpriority(libc::PRIO_PROCESS, tid) };
        let before = read();
        if before <= 0 {
            return (before, policy);
        }
        // SAFETY: as above.
        let raised = unsafe { libc::setpriority(libc::PRIO_PROCESS, tid, 0) } == 0;
        let after = read();
        if raised && after <= 0 {
            info!(
                before,
                after, "compositor thread priority set back to normal"
            );
        } else {
            warn!(
                nice = after,
                "compositor thread runs at a lowered priority and could not be raised; \
                 frames may stutter under load. See docs/NVIDIA-KEPLER-X11.md \
                 (config/ananicy/mrx.rules)"
            );
        }
        (after, policy)
    }

    /// With statistics on, log what the compositor thread runs with.
    fn log_startup_stats(&self, nice: i32, policy: i32) {
        if !self.stats.enabled() {
            return;
        }
        let refresh = self
            .conn
            .randr_get_screen_info(self.root)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
            .map(|info| info.rate);
        info!(
            nice,
            sched_policy = policy,
            refresh_hz = ?refresh,
            present = self.present,
            "compositor stats enabled"
        );
    }

    /// Switch effects on or off. Cached masks and shadows depend on them, so drop them.
    fn set_effects(&mut self, effects: Effects) {
        self.effects = Effects {
            shadows: effects.shadows && self.a8_format != NONE,
            radius: if self.a8_format == NONE {
                0
            } else {
                effects.radius
            },
            blur: effects.blur,
            animations: effects.animations,
        };
        let mut all: Vec<(u32, u32)> = self.corners.drain().map(|(_, v)| v).collect();
        all.extend(self.shadows.drain().map(|(_, v)| v));
        all.extend(self.shapes.drain().map(|(_, v)| v));
        for (picture, pixmap) in all {
            let _ = self.conn.render_free_picture(picture);
            let _ = self.conn.free_pixmap(pixmap);
        }
        self.damaged = self.screen.into();
    }

    fn create_back_buffer(&mut self) -> Result<()> {
        if self.back != NONE {
            self.conn.render_free_picture(self.back_picture)?;
            self.conn.free_pixmap(self.back)?;
        }
        self.back = self.conn.generate_id()?;
        self.conn.create_pixmap(
            self.root_depth,
            self.back,
            self.root,
            self.screen.width as u16,
            self.screen.height as u16,
        )?;
        self.back_picture = self.conn.generate_id()?;
        self.conn.render_create_picture(
            self.back_picture,
            self.back,
            self.overlay_format,
            &CreatePictureAux::new(),
        )?;
        Ok(())
    }

    /// Start following a root child. A window that vanishes meanwhile is ignored.
    /// Ordinary application windows animate; bars, docks, the wallpaper and full-screen
    /// windows do not.
    fn animates(tracked: &Tracked, screen: Area) -> bool {
        if (tracked.override_redirect && !tracked.popup)
            || tracked.input_only
            || tracked.width < 120
            || tracked.height < 80
        {
            return false;
        }
        let wide = tracked.width * 10 >= screen.width * 9;
        let full = tracked.width >= screen.width && tracked.height >= screen.height;
        // A single tile is nearly as large as the screen and still animates.
        !(full || (wide && tracked.height < 140))
    }

    /// When a new window starts to appear: once the tiles that make room for it have glided
    /// about a third of the way, so it never pops up on top of a neighbour that has not moved
    /// away yet. The wait is measured from each neighbour's own glide, not a fixed delay.
    fn open_start(&self, window: Window) -> Instant {
        let now = Instant::now();
        let ready = GLIDE_TIME * 9 / 28;
        let wait = self
            .windows
            .iter()
            .filter(|(id, t)| **id != window && t.mapped && !t.popup)
            .filter_map(|(_, t)| t.glide)
            .filter(|(_, at)| at.elapsed() < GLIDE_TIME / 2)
            .map(|(_, at)| ready.saturating_sub(at.elapsed()))
            .max()
            .unwrap_or_default();
        now + wait
    }

    fn animates_area(area: Area, screen: Area) -> bool {
        area.width >= 120
            && area.height >= 80
            && !(area.width >= screen.width && area.height >= screen.height)
    }

    /// Where a window is drawn right now. A new window grows from 95.5% around its centre while
    /// it rises and fades in; a tile glides from its old rectangle to the new one.
    fn pose(tracked: &Tracked) -> Pose {
        let area = tracked.area();
        let mut pose = Pose {
            x: f64::from(area.x),
            y: f64::from(area.y),
            width: f64::from(area.width),
            height: f64::from(area.height),
            fade: 1.0,
        };
        if let Some((from, at)) = tracked.glide {
            let p =
                ease_out_cubic((at.elapsed().as_secs_f64() / GLIDE_TIME.as_secs_f64()).min(1.0));
            let mix = |a: i32, b: i32| f64::from(a) + (f64::from(b) - f64::from(a)) * p;
            pose.x = mix(from.x, area.x);
            pose.y = mix(from.y, area.y);
            pose.width = mix(from.width, area.width);
            pose.height = mix(from.height, area.height);
        }
        if let Some(at) = tracked.appeared.filter(|_| tracked.popup) {
            // A panel drops in from the bar like a notch: it grows from the top edge while it
            // slides down and fades in.
            let t = (at.elapsed().as_secs_f64() / POPUP_TIME.as_secs_f64()).min(1.0);
            let e = ease_out_cubic(t);
            let scale = 0.94 + 0.06 * e;
            let cx = pose.x + pose.width / 2.0;
            pose.width *= scale;
            pose.height *= scale;
            pose.x = cx - pose.width / 2.0;
            pose.y -= (1.0 - e) * POPUP_TRAVEL;
            pose.fade = ease_out_cubic((t * 1.6).min(1.0));
        } else if let Some(at) = tracked.appeared {
            let t = (at.elapsed().as_secs_f64() / OPEN_TIME.as_secs_f64()).min(1.0);
            let e = ease_out_cubic(t);
            let scale = 0.955 + 0.045 * e;
            let (cx, cy) = (pose.x + pose.width / 2.0, pose.y + pose.height / 2.0);
            pose.width *= scale;
            pose.height *= scale;
            pose.x = cx - pose.width / 2.0;
            pose.y = cy - pose.height / 2.0 + (1.0 - e) * OPEN_TRAVEL;
            pose.fade = ease_out_cubic((t * 1.3).min(1.0));
        }
        pose
    }

    /// Everything an open, close or glide of this window can touch: its rectangle with room for
    /// the scale change and the travel.
    fn zone(area: Area) -> Area {
        let (mx, my) = (
            (area.width / 12 + 8).max(SHADOW_SPREAD + 8),
            (area.height / 12 + 32).max(SHADOW_SPREAD + SHADOW_DROP + 8),
        );
        Area::new(
            area.x - mx,
            area.y - my,
            area.width + 2 * mx,
            area.height + 2 * my,
        )
    }

    /// The smallest box that holds both rectangles.
    fn hull(a: Area, b: Area) -> Area {
        let (x, y) = (a.x.min(b.x), a.y.min(b.y));
        let right = (a.x + a.width).max(b.x + b.width);
        let bottom = (a.y + a.height).max(b.y + b.height);
        Area::new(x, y, right - x, bottom - y)
    }

    /// The whole-pixel box that contains a pose.
    fn bounds(pose: Pose) -> Area {
        let x = pose.x.floor() as i32 - 1;
        let y = pose.y.floor() as i32 - 1;
        Area::new(
            x,
            y,
            (pose.x + pose.width).ceil() as i32 + 1 - x,
            (pose.y + pose.height).ceil() as i32 + 1 - y,
        )
    }

    /// True while an animation has new frames to draw.
    fn frames_due(&self) -> bool {
        !self.ghosts.is_empty()
            || self.flash.is_some()
            || self
                .windows
                .values()
                .any(|t| t.mapped && (t.appeared.is_some() || t.glide.is_some()))
    }

    /// True while anything on screen is in transition, including windows that are only
    /// waiting for their client to paint.
    fn animating(&self) -> bool {
        self.frames_due()
            || self
                .windows
                .values()
                .any(|t| t.mapped && (t.recapture.is_some() || t.unpainted.is_some()))
    }

    /// How long until the first window stops waiting for its client to paint.
    fn next_deadline(&self) -> Option<Duration> {
        self.windows
            .values()
            .filter(|t| t.mapped)
            .flat_map(|t| {
                [
                    t.recapture
                        .map(|at| RECAPTURE_LIMIT.saturating_sub(at.elapsed())),
                    t.unpainted
                        .map(|at| UNPAINTED_LIMIT.saturating_sub(at.elapsed())),
                ]
            })
            .flatten()
            .min()
            // The checks are "longer than the limit", so wake just past it.
            .map(|left| left + Duration::from_millis(1))
    }

    fn add(&mut self, window: Window) -> Result<()> {
        if window == self.overlay || window == self.owner || self.windows.contains_key(&window) {
            return Ok(());
        }
        self.stats.sync_reply(self.animating());
        // Send all three questions first and read the answers after: one wait, not three.
        let attributes = self.conn.get_window_attributes(window)?;
        let geometry = self.conn.get_geometry(window)?;
        let opacity = self.conn.get_property(
            false,
            window,
            self.opacity_atom,
            xproto::AtomEnum::CARDINAL,
            0,
            1,
        )?;
        let Ok(attributes) = attributes.reply() else {
            return Ok(());
        };
        let Ok(geometry) = geometry.reply() else {
            return Ok(());
        };
        let opacity = opacity
            .reply()
            .ok()
            .and_then(|reply| reply.value32().and_then(|mut values| values.next()))
            .unwrap_or(u32::MAX);
        let input_only = attributes.class == WindowClass::INPUT_ONLY;
        let (format, alpha) = self
            .formats
            .get(&attributes.visual)
            .copied()
            .unwrap_or((NONE, false));
        let border = i32::from(geometry.border_width) * 2;
        let mut damage = NONE;
        if !input_only && format != NONE {
            damage = self.conn.generate_id()?;
            self.conn
                .damage_create(damage, window, ReportLevel::BOUNDING_BOX)?;
            self.conn.shape_select_input(window, true)?;
            self.conn.change_window_attributes(
                window,
                &xproto::ChangeWindowAttributesAux::new().event_mask(EventMask::PROPERTY_CHANGE),
            )?;
        }
        self.order.push(window);
        self.windows.insert(
            window,
            Tracked {
                x: i32::from(geometry.x),
                y: i32::from(geometry.y),
                width: i32::from(geometry.width) + border,
                height: i32::from(geometry.height) + border,
                mapped: false,
                override_redirect: attributes.override_redirect,
                popup: false,
                shell: false,
                input_only,
                format,
                alpha,
                damage,
                surface: None,
                opacity,
                appeared: None,
                glide: None,
                hidden_at: None,
                recapture: None,
                stale: Area::default(),
                unpainted: None,
                seen_map: false,
            },
        );
        if attributes.map_state == MapState::VIEWABLE {
            // Already on screen (the compositor is starting): no MapNotify will come to
            // say what it is.
            let (is_shell, is_popup) = self.shell_kind(window);
            if let Some(tracked) = self.windows.get_mut(&window) {
                tracked.shell = is_shell;
                tracked.popup = is_popup;
            }
            self.map(window)?;
        }
        Ok(())
    }

    /// The shell names its reusable popup window; that is how the compositor knows it.
    /// (is an MRX shell window, is the reusable popup)
    fn shell_kind(&self, window: Window) -> (bool, bool) {
        let name = self
            .conn
            .get_property(
                false,
                window,
                xproto::AtomEnum::WM_NAME,
                xproto::AtomEnum::ANY,
                0,
                16,
            )
            .ok()
            .and_then(|cookie| cookie.reply().ok())
            .map(|reply| reply.value)
            .unwrap_or_default();
        // The shell's own surfaces are titled "MRX ..."; the apps MRX Connect and its phone
        // mirror are ordinary windows (rounded, shadowed) even though their titles match.
        let app = name.starts_with(b"MRX Connect")
            || name.starts_with(b"MRX Mirror")
            || name.starts_with(b"MRX Camera");
        (
            name.starts_with(b"MRX ") && !app,
            name.starts_with(b"MRX Qt Quick Prototype Popup"),
        )
    }

    fn read_opacity(&mut self, window: Window) -> Result<()> {
        let value = self
            .conn
            .get_property(
                false,
                window,
                self.opacity_atom,
                xproto::AtomEnum::CARDINAL,
                0,
                1,
            )?
            .reply()
            .ok()
            .and_then(|reply| reply.value32().and_then(|mut values| values.next()))
            .unwrap_or(u32::MAX);
        if let Some(tracked) = self.windows.get_mut(&window) {
            tracked.opacity = value;
        }
        Ok(())
    }

    /// Name the window's current pixmap and make a picture for it.
    fn capture(&self, window: Window) -> Result<Option<Surface>> {
        let Some(tracked) = self.windows.get(&window) else {
            return Ok(None);
        };
        if tracked.input_only || tracked.format == NONE || self.unredirected {
            return Ok(None);
        }
        self.stats.sync_reply(self.animating());
        let pixmap = self.conn.generate_id()?;
        // Ask for the pixmap, the shape and the border together and wait once. The shape
        // answer arrives after the pixmap request was handled, so checking it costs nothing.
        let named = self.conn.composite_name_window_pixmap(window, pixmap)?;
        let extents = self.conn.shape_query_extents(window)?;
        let geometry = self.conn.get_geometry(window)?;
        let shaped = extents.reply().is_ok_and(|extents| extents.bounding_shaped);
        if named.check().is_err() {
            return Ok(None);
        }
        let picture = self.conn.generate_id()?;
        self.conn.render_create_picture(
            picture,
            pixmap,
            tracked.format,
            &CreatePictureAux::new(),
        )?;
        // Shaped windows are clipped to their bounding shape.
        if shaped {
            let region = self.conn.generate_id()?;
            self.conn
                .xfixes_create_region_from_window(region, window, shape::SK::BOUNDING)?;
            // The shape is relative to the inside of the border.
            let border = geometry.reply().map_or(0, |g| g.border_width as i16);
            self.conn
                .xfixes_set_picture_clip_region(picture, region, border, border)?;
            self.conn.xfixes_destroy_region(region)?;
        }
        Ok(Some(Surface {
            pixmap,
            picture,
            width: tracked.width,
            height: tracked.height,
        }))
    }

    fn free(&self, surface: Surface) {
        let _ = self.conn.render_free_picture(surface.picture);
        let _ = self.conn.free_pixmap(surface.pixmap);
    }

    fn release_ready_retained(&mut self) {
        let retained: HashSet<Window> = self.retained.keys().copied().collect();
        let ready = retained_windows_to_release_when_idle(
            &retained,
            self.windows.iter().map(|(&window, tracked)| {
                (
                    window,
                    tracked.mapped,
                    tracked.surface.is_some(),
                    tracked.recapture.is_some(),
                )
            }),
            self.running.is_some(),
        );
        for window in ready {
            if let Some(surface) = self.retained.remove(&window) {
                self.free(surface);
            }
        }
    }

    fn map(&mut self, window: Window) -> Result<()> {
        let surface = self.capture(window)?;
        let Some(tracked) = self.windows.get_mut(&window) else {
            return Ok(());
        };
        tracked.mapped = true;
        tracked.recapture = None;
        let (held, rest): (Vec<Ghost>, Vec<Ghost>) = std::mem::take(&mut self.ghosts)
            .into_iter()
            .partition(|g| g.window == window && g.hold);
        self.ghosts = rest;
        for g in held {
            self.damaged = self.damaged.union(Self::zone(g.area));
            self.free(g.surface);
        }
        let Some(tracked) = self.windows.get_mut(&window) else {
            return Ok(());
        };
        let old = std::mem::replace(&mut tracked.surface, surface);
        self.damaged = self.damaged.union(Self::zone(tracked.area()));
        if let Some(old) = old {
            self.free(old);
        }
        Ok(())
    }

    fn unmap(&mut self, window: Window) {
        let Some(tracked) = self.windows.get_mut(&window) else {
            return;
        };
        let was_mapped = tracked.mapped;
        tracked.hide();
        self.damaged = self.damaged.union(Self::zone(tracked.area()));
        let (popup, area, opacity) = (tracked.popup, tracked.area(), tracked.opacity);
        let holds = !popup
            && was_mapped
            && self.effects.animations
            && self.running.is_none()
            && Self::animates(tracked, self.screen);
        if let Some(surface) = tracked.surface.take() {
            if popup && was_mapped && self.effects.animations && self.running.is_none() {
                // A closing panel lifts away and fades instead of vanishing.
                self.ghosts.push(Ghost {
                    surface,
                    area,
                    popup: true,
                    opacity,
                    started: Instant::now(),
                    window,
                    hold: false,
                });
            } else if holds {
                self.ghosts.push(Ghost {
                    surface,
                    area,
                    popup: false,
                    opacity,
                    started: Instant::now(),
                    window,
                    hold: true,
                });
            } else if let Some(old) = self.retained.insert(window, surface) {
                self.free(old);
            }
        }
    }

    fn forget(&mut self, window: Window, destroyed: bool) {
        self.order.retain(|w| *w != window);
        if let Some(tracked) = self.windows.remove(&window) {
            self.damaged = self.damaged.union(Self::zone(tracked.area()));
            if tracked.damage != NONE && !destroyed {
                let _ = self.conn.damage_destroy(tracked.damage);
            }
            // A window that closes (it is destroyed while shown, or just after it hid)
            // fades out instead of vanishing. A workspace change never reaches here.
            let closing = destroyed
                && self.running.is_none()
                && Self::animates(&tracked, self.screen)
                && (tracked.mapped
                    || tracked
                        .hidden_at
                        .is_some_and(|at| at.elapsed() < Duration::from_millis(150)));
            let area = tracked.area();
            let opacity = tracked.opacity;
            // The picture held since the unmap simply starts its fade, with no gap or restart.
            let mut resumed = false;
            for ghost in self
                .ghosts
                .iter_mut()
                .filter(|g| g.window == window && g.hold)
            {
                ghost.hold = false;
                ghost.started = Instant::now();
                resumed = true;
            }
            let picture = tracked.surface.or_else(|| self.retained.remove(&window));
            match picture {
                Some(surface) if closing && !resumed => self.ghosts.push(Ghost {
                    surface,
                    area,
                    popup: tracked.popup,
                    opacity,
                    started: Instant::now(),
                    window,
                    hold: false,
                }),
                Some(surface) => self.free(surface),
                None => {}
            }
        }
        if let Some(surface) = self.retained.remove(&window) {
            self.free(surface);
        }
    }

    fn restack(&mut self, window: Window, above: Window) {
        let Some(from) = self.order.iter().position(|w| *w == window) else {
            return;
        };
        self.order.remove(from);
        let to = if above == NONE {
            0
        } else {
            self.order
                .iter()
                .position(|w| *w == above)
                .map_or(self.order.len(), |i| i + 1)
        };
        self.order.insert(to, window);
        if from != to {
            if let Some(tracked) = self.windows.get(&window) {
                // Its shadow falls on whatever is now below it, beyond its own rectangle.
                self.damaged = self.damaged.union(Self::zone(tracked.area()));
            }
        }
    }

    fn handle(&mut self, event: Event) -> Result<()> {
        match event {
            Event::CreateNotify(e) if e.parent == self.root => self.add(e.window)?,
            Event::ReparentNotify(e) if e.event == self.root => {
                if e.parent == self.root {
                    self.add(e.window)?;
                } else {
                    self.forget(e.window, false);
                }
            }
            Event::DestroyNotify(e) => self.forget(e.window, true),
            Event::MapNotify(e) if e.event == self.root => {
                self.add(e.window)?;
                let (is_shell, is_popup) = self.shell_kind(e.window);
                if let Some(tracked) = self.windows.get_mut(&e.window) {
                    tracked.popup = is_popup;
                    tracked.shell = is_shell;
                }
                self.map(e.window)?;
                let screen = self.screen;
                let sliding = self.running.is_some();
                let start = self.open_start(e.window);
                if let Some(tracked) = self.windows.get_mut(&e.window) {
                    let first = !tracked.seen_map;
                    tracked.seen_map = true;
                    if !sliding && self.effects.animations && Self::animates(tracked, screen) {
                        if first && !tracked.shell && !tracked.popup && !tracked.override_redirect {
                            tracked.unpainted = Some(Instant::now());
                        } else {
                            tracked.appeared = Some(start);
                        }
                    }
                }
            }
            Event::UnmapNotify(e) if e.event == self.root => self.unmap(e.window),
            Event::ConfigureNotify(e) if e.window == self.root => {
                self.screen = Area::new(0, 0, i32::from(e.width), i32::from(e.height));
                self.create_back_buffer()?;
                self.damaged = self.screen.into();
            }
            Event::ConfigureNotify(e) if e.event == self.root => {
                let border = i32::from(e.border_width) * 2;
                let mut resized = false;
                if let Some(tracked) = self.windows.get_mut(&e.window) {
                    let before = tracked.area();
                    let after = Area::new(
                        i32::from(e.x),
                        i32::from(e.y),
                        i32::from(e.width) + border,
                        i32::from(e.height) + border,
                    );
                    resized = before.width != after.width || before.height != after.height;
                    if before != after && self.stats.enabled() {
                        self.stats.event(&format!(
                            "configure win={:#x} shell={} {}x{}@{},{} -> {}x{}@{},{}",
                            e.window,
                            tracked.shell,
                            before.width,
                            before.height,
                            before.x,
                            before.y,
                            after.width,
                            after.height,
                            after.x,
                            after.y
                        ));
                    }
                    if resized && tracked.recapture.is_none() {
                        tracked.stale = before;
                    }
                    if before != after {
                        (tracked.x, tracked.y) = (after.x, after.y);
                        (tracked.width, tracked.height) = (after.width, after.height);
                        if tracked.mapped {
                            self.damaged = self
                                .damaged
                                .union(before)
                                .union(after)
                                .union(Self::zone(before))
                                .union(Self::zone(after));
                            // A small move of the same size is a drag: follow the pointer
                            // exactly, with no glide that would lag and leave traces behind.
                            let dragged = !resized
                                && (before.x - after.x).abs() < 96
                                && (before.y - after.y).abs() < 96;
                            if dragged {
                                tracked.glide = None;
                            }
                            // Tiles glide to their new rectangle (a new window opening
                            // makes the others shrink) instead of jumping.
                            if !dragged
                                && self.effects.animations
                                && self.running.is_none()
                                && tracked.appeared.is_none()
                                && Self::animates(tracked, self.screen)
                                && Self::animates_area(before, self.screen)
                            {
                                let from = tracked
                                    .glide
                                    .map(|(from, started)| {
                                        // Continue from where the glide currently is.
                                        let p = ease_out_cubic(
                                            (started.elapsed().as_secs_f64()
                                                / GLIDE_TIME.as_secs_f64())
                                            .min(1.0),
                                        );
                                        lerp_area(from, before, p)
                                    })
                                    .unwrap_or(before);
                                tracked.glide = Some((from, Instant::now()));
                            }
                        }
                    }
                }
                // A move keeps the same pixmap; only a resize needs a new one.
                if resized {
                    if let Some(tracked) = self
                        .windows
                        .get_mut(&e.window)
                        .filter(|t| t.mapped && t.surface.is_some())
                    {
                        // Keep the old picture until the client paints at the new size.
                        tracked.recapture.get_or_insert_with(Instant::now);
                    } else if self.windows.get(&e.window).is_some_and(|t| t.mapped) {
                        self.map(e.window)?;
                    }
                }
                self.restack(e.window, e.above_sibling);
            }
            Event::CirculateNotify(e) => {
                let above = if e.place == xproto::Place::ON_TOP {
                    self.order.last().copied().unwrap_or(NONE)
                } else {
                    NONE
                };
                self.restack(e.window, above);
            }
            Event::DamageNotify(e) => {
                self.stats.damage(e.drawable, e.area.width, e.area.height);
                self.conn.damage_subtract(e.damage, NONE, NONE)?;
                if self
                    .windows
                    .get(&e.drawable)
                    .is_some_and(|t| t.mapped && t.recapture.is_some())
                {
                    self.windows.get_mut(&e.drawable).unwrap().recapture = None;
                    self.stats.event(&format!(
                        "recapture-ended-by-damage win={:#x} {}x{}",
                        e.drawable, e.area.width, e.area.height
                    ));
                    self.map(e.drawable)?;
                }
                let start = self.open_start(e.drawable);
                if let Some(tracked) = self.windows.get_mut(&e.drawable) {
                    if tracked.unpainted.take().is_some() {
                        tracked.appeared = Some(start);
                        self.damaged = self.damaged.union(Self::zone(tracked.area()));
                    }
                }
                if let Some(tracked) = self.windows.get(&e.drawable) {
                    if tracked.mapped {
                        let area = Area::new(
                            tracked.x + i32::from(e.area.x),
                            tracked.y + i32::from(e.area.y),
                            // Allow for the border offset between window and pixmap.
                            i32::from(e.area.width) + 8,
                            i32::from(e.area.height) + 8,
                        );
                        self.damaged = self.damaged.union(area.intersect(tracked.area()));
                    }
                }
            }
            // Only the bounding shape changes what is drawn. A change of the input shape (an
            // edge panel makes one on every open and close) must not re-capture the window:
            // `map` names a new pixmap and ends any held picture.
            Event::ShapeNotify(e) if e.shape_kind == shape::SK::BOUNDING => {
                if self
                    .windows
                    .get(&e.affected_window)
                    .is_some_and(|t| t.mapped)
                {
                    self.map(e.affected_window)?;
                }
            }
            Event::PropertyNotify(e) if e.atom == self.opacity_atom => {
                self.read_opacity(e.window)?;
                if let Some(tracked) = self.windows.get(&e.window) {
                    self.damaged = self.damaged.union(tracked.area());
                }
            }
            Event::Expose(e) if e.window == self.overlay => self.damaged = self.screen.into(),
            Event::PresentCompleteNotify(e) if e.serial == self.present_serial => {
                self.stats.presented(e.ust, e.msc);
                self.waiting_since = None;
            }
            Event::SelectionClear(e) if e.selection == self.selection => self.stopped = true,
            // Requests against windows that have just gone are expected.
            Event::Error(error) => tracing::debug!(?error, "compositor X error"),
            _ => {}
        }
        Ok(())
    }

    fn begin(&mut self, slide: Slide) {
        // An interrupted slide continues from where the arriving windows are now.
        let start = self
            .running
            .as_ref()
            .filter(|running| running.slide.area == slide.area)
            .map_or(0, |running| {
                offsets(
                    running.start,
                    running.slide.direction,
                    running.slide.area.width,
                    running.progress(),
                )
                .1
            });
        self.damaged = self.damaged.union(slide.area);
        self.running = Some(Running {
            slide,
            start,
            began: Instant::now(),
        });
    }

    /// Let the server draw a full-screen opaque window itself, and take over again after.
    fn update_redirection(&mut self) -> Result<()> {
        let top = self
            .order
            .iter()
            .rev()
            .filter_map(|w| self.windows.get(w))
            .find(|t| t.mapped && !t.input_only);
        let covered = !self.keep_redirected
            && self.running.is_none()
            && top.is_some_and(|t| {
                !t.alpha
                    && !t.override_redirect
                    && !t.shell
                    && t.opacity == u32::MAX
                    && t.area().intersect(self.screen) == self.screen
            });
        if covered == self.unredirected {
            return Ok(());
        }
        self.unredirected = covered;
        if covered {
            let live: Vec<Surface> = self
                .windows
                .values_mut()
                .filter_map(|t| t.surface.take())
                .collect();
            for surface in live {
                self.free(surface);
            }
            self.conn
                .composite_unredirect_subwindows(self.root, Redirect::MANUAL)?;
            let empty = self.conn.generate_id()?;
            self.conn.xfixes_create_region(empty, &[])?;
            self.conn.xfixes_set_window_shape_region(
                self.overlay,
                shape::SK::BOUNDING,
                0,
                0,
                empty,
            )?;
            self.conn.xfixes_destroy_region(empty)?;
            self.waiting_since = None;
        } else {
            self.conn
                .composite_redirect_subwindows(self.root, Redirect::MANUAL)?;
            self.conn.xfixes_set_window_shape_region(
                self.overlay,
                shape::SK::BOUNDING,
                0,
                0,
                NONE,
            )?;
            let mapped: Vec<Window> = self
                .order
                .iter()
                .copied()
                .filter(|w| self.windows.get(w).is_some_and(|t| t.mapped))
                .collect();
            for window in mapped {
                self.map(window)?;
            }
            self.damaged = self.screen.into();
        }
        self.conn.flush()?;
        Ok(())
    }

    fn draw(&self, tracked: &Tracked, surface: &Surface, dx: i32) -> Result<()> {
        self.draw_at(
            tracked.area(),
            tracked.alpha,
            tracked.opacity,
            surface,
            dx,
            0,
            1.0,
        )
    }

    /// A window during a workspace switch: the same corners, shadow and frosted glass it has at
    /// rest, moved sideways, so nothing pops in when the slide ends.
    fn draw_sliding(
        &self,
        tracked: &Tracked,
        surface: &Surface,
        dx: i32,
        clip: Damage,
    ) -> Result<()> {
        if !self.managed(tracked) {
            return self.draw(tracked, surface, dx);
        }
        let rest = tracked.area();
        let area = Area::new(rest.x + dx, rest.y, rest.width, rest.height);
        if !clip.touches(Self::zone(area)) {
            return Ok(());
        }
        if self.effects.shadows {
            self.draw_shadow(area, 1.0)?;
        }
        if self.effects.blur && (tracked.alpha || tracked.opacity != u32::MAX) {
            self.blur_behind(area, 1.0, None)?;
        }
        // Shadow and blur drawing leave their own clip behind.
        self.clip(clip)?;
        if self.effects.radius > 0 && tracked.opacity == u32::MAX {
            return self.draw_rounded(surface, tracked.alpha, area);
        }
        self.draw(tracked, surface, dx)
    }

    /// An ordinary application window: the shell's own panels draw their own corners.
    fn managed(&self, t: &Tracked) -> bool {
        !t.override_redirect
            && !t.shell
            && !t.popup
            && !t.input_only
            && t.area().intersect(self.screen) != self.screen
    }

    /// Forget blurred backdrops that something behind them has changed, or that are no longer
    /// needed.
    fn expire_blur_cache(&mut self) {
        // Windows fading in or out change what is behind others everywhere; a slide only does
        // where managed windows move (shell windows slide above them), and a closing window
        // only where it was.
        let mut dirty = self.backdrop_dirty;
        if self.animating() {
            dirty = self.screen;
        } else {
            for ghost in &self.ghosts {
                dirty = dirty.union(ghost.area);
            }
            if let Some(running) = &self.running {
                for (window, t) in &self.windows {
                    if (running.slide.incoming.contains(window)
                        || running.slide.outgoing.contains(window))
                        && self.managed(t)
                    {
                        dirty = dirty.union(Self::bounds(Self::pose(t))).union(t.area());
                    }
                }
            }
        }
        self.backdrop_dirty = Area::default();
        let live: HashSet<u32> = self
            .windows
            .values()
            .filter(|t| self.needs_blur(t))
            .filter_map(|t| t.surface.as_ref().map(|s| s.pixmap))
            .collect();
        let mut cache = self.blur_cache.borrow_mut();
        let dead = stale_blur_cache_keys(
            cache.iter().map(|(key, entry)| (*key, entry.2)),
            &live,
            dirty,
        );
        for key in dead {
            if let Some((picture, pixmap, _)) = cache.remove(&key) {
                let _ = self.conn.render_free_picture(picture);
                let _ = self.conn.free_pixmap(pixmap);
            }
        }
    }

    /// The part of a window that certainly hides everything below it, when it is drawn at rest
    /// and fully opaque; `None` for anything that is translucent, moving, not yet painted or
    /// recapturing. Windows with rounded corners give up a corner-sized border.
    fn opaque_cover(&self, t: &Tracked) -> Option<Area> {
        let surface = t.surface.as_ref()?;
        if t.alpha
            || t.opacity != u32::MAX
            || t.input_only
            || t.unpainted.is_some()
            || t.recapture.is_some()
            || t.glide.is_some()
        {
            return None;
        }
        let pose = Self::pose(t);
        let area = t.area();
        let at_rest = pose.fade >= 1.0
            && pose.x == f64::from(area.x)
            && pose.y == f64::from(area.y)
            && pose.width == f64::from(surface.width)
            && pose.height == f64::from(surface.height)
            && area.width == surface.width
            && area.height == surface.height;
        if !at_rest {
            return None;
        }
        let inset = if self.managed(t) && self.effects.radius > 0 {
            self.effects.radius
        } else {
            0
        };
        let cover = Area::new(
            area.x + inset,
            area.y + inset,
            area.width - 2 * inset,
            area.height - 2 * inset,
        );
        (!cover.is_empty()).then_some(cover)
    }

    fn needs_blur(&self, t: &Tracked) -> bool {
        self.effects.blur && t.mapped && self.managed(t) && (t.alpha || t.opacity != u32::MAX)
    }

    fn draw_posed(&self, tracked: &Tracked, surface: &Surface) -> Result<()> {
        // A shell window that was just resized has not painted at its new size yet.
        if tracked.shell && tracked.recapture.is_some() {
            // Keep showing the old picture exactly where it was until the new one is ready.
            let old = tracked.stale;
            if old.width == surface.width && old.height == surface.height {
                return self.draw_at(old, tracked.alpha, tracked.opacity, surface, 0, 0, 1.0);
            }
            return Ok(());
        }
        if tracked.unpainted.is_some() {
            return Ok(());
        }
        let pose = Self::pose(tracked);
        let managed = self.managed(tracked);
        // Dialogs are rounded like every other window; the MRX themes give them no frame of
        // their own that the clip could cut.
        let rounds = managed;
        let at_rest = pose.fade >= 1.0
            && pose.x.fract() == 0.0
            && pose.y.fract() == 0.0
            && pose.width == f64::from(surface.width)
            && pose.height == f64::from(surface.height);
        if managed && self.effects.shadows {
            // Always the resting size, so no new shadow bitmap is built on every frame of an
            // animation; it only follows the window.
            let rest = tracked.area();
            let shadow_area = Area::new(
                pose.x.round() as i32 + ((pose.width - f64::from(rest.width)) / 2.0) as i32,
                pose.y.round() as i32 + ((pose.height - f64::from(rest.height)) / 2.0) as i32,
                rest.width,
                rest.height,
            );
            self.draw_shadow(shadow_area, pose.fade)?;
        }
        if at_rest {
            // At rest: the plain, exact copy, with antialiased corners.
            let area = tracked.area();
            if managed && self.needs_blur(tracked) {
                self.blur_behind(area, 1.0, Some(surface.pixmap))?;
            }
            if rounds && self.effects.radius > 0 && tracked.opacity == u32::MAX {
                return self.draw_rounded(surface, tracked.alpha, area);
            }
            return self.draw_at(area, tracked.alpha, tracked.opacity, surface, 0, 0, 1.0);
        }
        if managed && self.needs_blur(tracked) {
            let bounds = Area::new(
                pose.x.round() as i32,
                pose.y.round() as i32,
                pose.width.round() as i32,
                pose.height.round() as i32,
            );
            self.blur_behind(bounds, pose.fade, None)?;
        }
        let key = tracked.shape_key(self.effects.radius);
        let shape = if rounds && key.2 > 1 {
            self.shapes.get(&key).map(|e| e.0)
        } else {
            None
        };
        self.draw_fractional(pose, tracked.opacity, surface, shape)
    }

    fn make_a8(&self, data: &[u8], w: usize, h: usize) -> Result<(u32, u32)> {
        let pixmap = self.conn.generate_id()?;
        self.conn
            .create_pixmap(8, pixmap, self.root, w as u16, h as u16)?;
        let gc = self.conn.generate_id()?;
        self.conn
            .create_gc(gc, pixmap, &xproto::CreateGCAux::new())?;
        let pad = (self.scanline_pad.max(8) / 8) as usize;
        let stride = w.div_ceil(pad) * pad;
        // Rows in chunks, so a request never grows past what the server accepts.
        let rows_per_request = (60_000 / stride).max(1);
        let mut y = 0;
        while y < h {
            let rows = rows_per_request.min(h - y);
            let mut chunk = vec![0u8; stride * rows];
            for r in 0..rows {
                chunk[r * stride..r * stride + w]
                    .copy_from_slice(&data[(y + r) * w..(y + r) * w + w]);
            }
            self.conn.put_image(
                xproto::ImageFormat::Z_PIXMAP,
                pixmap,
                gc,
                w as u16,
                rows as u16,
                0,
                y as i16,
                0,
                8,
                &chunk,
            )?;
            y += rows;
        }
        self.conn.free_gc(gc)?;
        let picture = self.conn.generate_id()?;
        self.conn.render_create_picture(
            picture,
            pixmap,
            self.a8_format,
            &CreatePictureAux::new(),
        )?;
        Ok((picture, pixmap))
    }

    fn corner_mask(&mut self, radius: i32, corner: u8) -> Result<u32> {
        if let Some((picture, _)) = self.corners.get(&(radius, corner)) {
            return Ok(*picture);
        }
        let tl = crate::fx::corner_alpha(radius);
        let data = crate::fx::mirror_corner(&tl, radius, corner);
        let entry = self.make_a8(&data, radius as usize, radius as usize)?;
        self.corners.insert((radius, corner), entry);
        Ok(entry.0)
    }

    /// Fill the corner and shadow caches before drawing (drawing itself only borrows).
    fn prepare_fx(&mut self, region: Area) -> Result<()> {
        let mut radii = HashSet::new();
        let mut sizes = HashSet::new();
        let mut live_sizes = HashSet::new();
        let mut moving_shapes = HashSet::new();
        let mut live_shapes = HashSet::new();
        for window in &self.order {
            let Some(t) = self.windows.get(window) else {
                continue;
            };
            let sliding = self.running.as_ref().is_some_and(|r| {
                r.slide.incoming.contains(window) || r.slide.outgoing.contains(window)
            });
            if (!t.mapped && !sliding) || !self.managed(t) {
                continue;
            }
            let (w, h) = (t.width, t.height);
            let radius = self.effects.radius.min(w.min(h) / 2);
            live_sizes.insert((w, h));
            let shape = t.shape_key(self.effects.radius);
            let (sw, sh, sr) = shape;
            let masked = sr > 1 && i64::from(sw) * i64::from(sh) <= 4_000_000;
            if masked {
                live_shapes.insert(shape);
            }
            if !sliding && Self::zone(t.area()).intersect(region).is_empty() {
                continue;
            }
            sizes.insert((w, h));
            radii.insert(radius);
            // A window in recapture is drawn scaled too, so it needs its mask as well.
            if (t.appeared.is_some() || t.glide.is_some() || t.recapture.is_some())
                && t.mapped
                && masked
            {
                moving_shapes.insert(shape);
            }
        }

        // Keep active scene resources even when there are many differently-sized
        // windows. The old all-or-nothing caps rebuilt every active mask on every
        // animation frame once the cache crossed its threshold.
        if self.effects.radius <= 0 {
            for (_, (picture, pixmap)) in self.shapes.drain() {
                let _ = self.conn.render_free_picture(picture);
                let _ = self.conn.free_pixmap(pixmap);
            }
            for (_, (picture, pixmap)) in self.corners.drain() {
                let _ = self.conn.render_free_picture(picture);
                let _ = self.conn.free_pixmap(pixmap);
            }
        } else if self.shapes.len() > 16 {
            let stale = stale_cache_keys(
                self.shapes.keys().copied(),
                &live_shapes,
                self.shapes.len(),
                16,
            );
            for key in stale {
                if let Some((picture, pixmap)) = self.shapes.remove(&key) {
                    let _ = self.conn.render_free_picture(picture);
                    let _ = self.conn.free_pixmap(pixmap);
                }
            }
        }
        for (w, h, radius) in moving_shapes {
            if self.shapes.contains_key(&(w, h, radius)) {
                continue;
            }
            let data = crate::fx::rounded_rect(w, h, radius);
            let entry = self.make_a8(&data, w as usize, h as usize)?;
            self.shapes.insert((w, h, radius), entry);
        }
        for radius in radii {
            if radius > 1 {
                for corner in 0..4 {
                    self.corner_mask(radius, corner)?;
                }
            }
        }

        if !self.effects.shadows {
            for (_, (picture, pixmap)) in self.shadows.drain() {
                let _ = self.conn.render_free_picture(picture);
                let _ = self.conn.free_pixmap(pixmap);
            }
        } else {
            if self.shadows.len() > 24 {
                let stale = stale_cache_keys(
                    self.shadows.keys().copied(),
                    &live_sizes,
                    self.shadows.len(),
                    24,
                );
                for key in stale {
                    if let Some((picture, pixmap)) = self.shadows.remove(&key) {
                        let _ = self.conn.render_free_picture(picture);
                        let _ = self.conn.free_pixmap(pixmap);
                    }
                }
            }
            for (w, h) in sizes {
                if w < 8 || h < 8 || self.shadows.contains_key(&(w, h)) {
                    continue;
                }
                let (data, bw, bh) =
                    crate::fx::shadow_alpha(w, h, self.effects.radius, SHADOW_SPREAD, FX_SCALE);
                let entry = self.make_a8(&data, bw, bh)?;
                self.conn
                    .render_set_picture_filter(entry.0, b"bilinear", &[])?;
                let scale = 65536 / FX_SCALE;
                self.conn.render_set_picture_transform(
                    entry.0,
                    render::Transform {
                        matrix11: scale,
                        matrix12: 0,
                        matrix13: 0,
                        matrix21: 0,
                        matrix22: scale,
                        matrix23: 0,
                        matrix31: 0,
                        matrix32: 0,
                        matrix33: 65536,
                    },
                )?;
                self.shadows.insert((w, h), entry);
            }
        }
        Ok(())
    }

    /// The window's picture with antialiased rounded corners: the body and the straight edges
    /// are plain copies, only the four small corner squares go through a coverage mask.
    fn draw_rounded(&self, surface: &Surface, alpha: bool, area: Area) -> Result<()> {
        let r = self.effects.radius.min(area.width.min(area.height) / 2);
        let plain = if alpha { PictOp::OVER } else { PictOp::SRC };
        let comp = |op: PictOp, mask: u32, bx: i32, by: i32, bw: i32, bh: i32| -> Result<()> {
            if bw <= 0 || bh <= 0 {
                return Ok(());
            }
            self.conn.render_composite(
                op,
                surface.picture,
                mask,
                self.back_picture,
                bx as i16,
                by as i16,
                0,
                0,
                (area.x + bx) as i16,
                (area.y + by) as i16,
                bw as u16,
                bh as u16,
            )?;
            Ok(())
        };
        if r <= 1 || !self.corners.contains_key(&(r, 0)) {
            return comp(plain, NONE, 0, 0, area.width, area.height);
        }
        let (w, h) = (area.width, area.height);
        comp(plain, NONE, 0, r, w, h - 2 * r)?;
        comp(plain, NONE, r, 0, w - 2 * r, r)?;
        comp(plain, NONE, r, h - r, w - 2 * r, r)?;
        for (corner, bx, by) in [(0u8, 0, 0), (1, w - r, 0), (2, 0, h - r), (3, w - r, h - r)] {
            if let Some((mask, _)) = self.corners.get(&(r, corner)) {
                comp(PictOp::OVER, *mask, bx, by, r, r)?;
            }
        }
        Ok(())
    }

    /// A soft drop shadow behind `area`, never drawn over the window itself.
    fn draw_shadow(&self, area: Area, fade: f64) -> Result<()> {
        if area.width < 8 || area.height < 8 || fade <= 0.0 {
            return Ok(());
        }
        let Some((mask, _)) = self.shadows.get(&(area.width, area.height)) else {
            return Ok(());
        };
        let ink = self.conn.generate_id()?;
        self.conn.render_create_solid_fill(
            ink,
            render::Color {
                red: 0,
                green: 0,
                blue: 0,
                alpha: (SHADOW_ALPHA * fade.clamp(0.0, 1.0) * 65535.0) as u16,
            },
        )?;
        let (sx, sy) = (area.x - SHADOW_SPREAD, area.y - SHADOW_SPREAD + SHADOW_DROP);
        let (sw, sh) = (
            area.width + 2 * SHADOW_SPREAD,
            area.height + 2 * SHADOW_SPREAD,
        );
        // Clip out the window's own rectangle: a translucent window must not show the shadow
        // through itself.
        let screen = self.screen;
        let rects: Vec<xproto::Rectangle> = [
            Area::new(sx, sy, sw, area.y - sy),
            Area::new(
                sx,
                area.y + area.height,
                sw,
                sy + sh - (area.y + area.height),
            ),
            Area::new(sx, area.y, area.x - sx, area.height),
            Area::new(
                area.x + area.width,
                area.y,
                sx + sw - (area.x + area.width),
                area.height,
            ),
        ]
        .into_iter()
        .map(|r| r.intersect(screen))
        .filter(|r| !r.is_empty())
        .map(Area::rectangle)
        .collect();
        if !rects.is_empty() {
            self.conn
                .render_set_picture_clip_rectangles(self.back_picture, 0, 0, &rects)?;
            self.conn.render_composite(
                PictOp::OVER,
                ink,
                *mask,
                self.back_picture,
                0,
                0,
                0,
                0,
                sx as i16,
                sy as i16,
                sw as u16,
                sh as u16,
            )?;
            self.clip(self.paint_region)?;
        }
        self.conn.render_free_picture(ink)?;
        Ok(())
    }

    /// Frosted glass: what is already drawn behind a translucent window, shrunk, blurred and
    /// enlarged back under the window's rounded shape.
    fn blur_behind(&self, area: Area, fade: f64, key: Option<u32>) -> Result<()> {
        let a = area.intersect(self.screen);
        if a.width < 16 || a.height < 16 {
            return Ok(());
        }
        if let Some(key) = key {
            let cached = self
                .blur_cache
                .borrow()
                .get(&key)
                .filter(|entry| entry.2 == a)
                .map(|entry| entry.0);
            if let Some(one) = cached {
                self.stats.blur(true);
                return self.finish_blur(one, a, fade);
            }
        }
        self.stats.blur(false);
        let (half_w, half_h) = ((a.width + 1) / 2, (a.height + 1) / 2);
        let (qw, qh) = ((a.width + 3) / 4, (a.height + 3) / 4);
        let make = |w: i32, h: i32| -> Result<(u32, u32)> {
            let pixmap = self.conn.generate_id()?;
            self.conn
                .create_pixmap(self.root_depth, pixmap, self.root, w as u16, h as u16)?;
            let picture = self.conn.generate_id()?;
            self.conn.render_create_picture(
                picture,
                pixmap,
                self.overlay_format,
                &CreatePictureAux::new().repeat(render::Repeat::PAD),
            )?;
            Ok((picture, pixmap))
        };
        let scale = |matrix: i32| render::Transform {
            matrix11: matrix,
            matrix12: 0,
            matrix13: 0,
            matrix21: 0,
            matrix22: matrix,
            matrix23: 0,
            matrix31: 0,
            matrix32: 0,
            matrix33: 65536,
        };
        let (half, half_pix) = make(half_w, half_h)?;
        let (one, one_pix) = make(qw, qh)?;
        let (two, two_pix) = make(qw, qh)?;
        // Two exact halvings (bilinear at 2x is a box average) instead of one aliased 4x.
        self.conn
            .render_set_picture_transform(self.back_picture, scale(2 * 65536))?;
        self.conn
            .render_set_picture_filter(self.back_picture, b"bilinear", &[])?;
        self.conn.render_composite(
            PictOp::SRC,
            self.back_picture,
            NONE,
            half,
            (a.x / 2) as i16,
            (a.y / 2) as i16,
            0,
            0,
            0,
            0,
            half_w as u16,
            half_h as u16,
        )?;
        self.conn
            .render_set_picture_transform(self.back_picture, scale(65536))?;
        self.conn
            .render_set_picture_transform(half, scale(2 * 65536))?;
        self.conn
            .render_set_picture_filter(half, b"bilinear", &[])?;
        self.conn.render_composite(
            PictOp::SRC,
            half,
            NONE,
            one,
            0,
            0,
            0,
            0,
            0,
            0,
            qw as u16,
            qh as u16,
        )?;
        // A 3x3 gaussian, applied six times back and forth.
        let kernel: [i32; 11] = [
            3 << 16,
            3 << 16,
            65536 / 16,
            65536 / 8,
            65536 / 16,
            65536 / 8,
            65536 / 4,
            65536 / 8,
            65536 / 16,
            65536 / 8,
            65536 / 16,
        ];
        self.conn
            .render_set_picture_filter(one, b"convolution", &kernel)?;
        self.conn
            .render_set_picture_filter(two, b"convolution", &kernel)?;
        for pass in 0..6 {
            let (from, to) = if pass % 2 == 0 {
                (one, two)
            } else {
                (two, one)
            };
            self.conn.render_composite(
                PictOp::SRC,
                from,
                NONE,
                to,
                0,
                0,
                0,
                0,
                0,
                0,
                qw as u16,
                qh as u16,
            )?;
        }
        self.finish_blur(one, a, fade)?;
        for (picture, pixmap) in [(half, half_pix), (two, two_pix)] {
            self.conn.render_free_picture(picture)?;
            self.conn.free_pixmap(pixmap)?;
        }
        if let Some(key) = key {
            if let Some((old, old_pix, _)) =
                self.blur_cache.borrow_mut().insert(key, (one, one_pix, a))
            {
                self.conn.render_free_picture(old)?;
                self.conn.free_pixmap(old_pix)?;
            }
        } else {
            self.conn.render_free_picture(one)?;
            self.conn.free_pixmap(one_pix)?;
        }
        Ok(())
    }

    /// Back up to full size, in the window's rounded shape. `one` is the blurred quarter-size
    /// picture.
    fn finish_blur(&self, one: u32, a: Area, fade: f64) -> Result<()> {
        let scale = |matrix: i32| render::Transform {
            matrix11: matrix,
            matrix12: 0,
            matrix13: 0,
            matrix21: 0,
            matrix22: matrix,
            matrix23: 0,
            matrix31: 0,
            matrix32: 0,
            matrix33: 65536,
        };
        self.conn.render_set_picture_filter(one, b"bilinear", &[])?;
        self.conn
            .render_set_picture_transform(one, scale(65536 / 4))?;
        if fade >= 0.999 {
            self.draw_rounded_from(one, a)?;
        } else {
            let veil = self.conn.generate_id()?;
            self.conn.render_create_solid_fill(
                veil,
                render::Color {
                    red: 0,
                    green: 0,
                    blue: 0,
                    alpha: (fade.clamp(0.0, 1.0) * 65535.0) as u16,
                },
            )?;
            self.conn.render_composite(
                PictOp::OVER,
                one,
                veil,
                self.back_picture,
                0,
                0,
                0,
                0,
                a.x as i16,
                a.y as i16,
                a.width as u16,
                a.height as u16,
            )?;
            self.conn.render_free_picture(veil)?;
        }
        Ok(())
    }

    /// Like `draw_rounded`, for an opaque source whose coordinates start at the area's corner.
    fn draw_rounded_from(&self, source: u32, area: Area) -> Result<()> {
        self.draw_rounded(
            &Surface {
                pixmap: NONE,
                picture: source,
                width: area.width,
                height: area.height,
            },
            false,
            area,
        )
    }

    /// Draw a surface at a fractional position and size: the source is sampled through a
    /// bilinear transform, so the motion stays smooth to the last pixel and a size change
    /// resamples instead of stepping.
    fn draw_fractional(
        &self,
        pose: Pose,
        opacity: u32,
        surface: &Surface,
        shape: Option<u32>,
    ) -> Result<()> {
        if pose.width < 1.0 || pose.height < 1.0 {
            return Ok(());
        }
        let x0 = pose.x.floor();
        let y0 = pose.y.floor();
        let (fx, fy) = (pose.x - x0, pose.y - y0);
        let sx = f64::from(surface.width) / pose.width;
        let sy = f64::from(surface.height) / pose.height;
        let mask = self.conn.generate_id()?;
        self.conn.render_create_solid_fill(
            mask,
            render::Color {
                red: 0,
                green: 0,
                blue: 0,
                alpha: (f64::from((opacity >> 16) as u16) * pose.fade.clamp(0.0, 1.0)) as u16,
            },
        )?;
        let fixed = |v: f64| (v * 65536.0).round() as i32;
        // With a rounded shape the mask is the shape scaled by the fade, built into a scratch
        // 8-bit picture; the window and its mask are then transformed together.
        let mut scratch = None;
        let mask = if let Some(shape) = shape {
            let pixmap = self.conn.generate_id()?;
            self.conn.create_pixmap(
                8,
                pixmap,
                self.root,
                surface.width as u16,
                surface.height as u16,
            )?;
            let picture = self.conn.generate_id()?;
            self.conn.render_create_picture(
                picture,
                pixmap,
                self.a8_format,
                &CreatePictureAux::new(),
            )?;
            self.conn.render_composite(
                PictOp::SRC,
                mask,
                shape,
                picture,
                0,
                0,
                0,
                0,
                0,
                0,
                surface.width as u16,
                surface.height as u16,
            )?;
            self.conn.render_free_picture(mask)?;
            scratch = Some((picture, pixmap));
            picture
        } else {
            mask
        };
        let matrix = render::Transform {
            matrix11: fixed(sx),
            matrix12: 0,
            matrix13: fixed(-fx * sx),
            matrix21: 0,
            matrix22: fixed(sy),
            matrix23: fixed(-fy * sy),
            matrix31: 0,
            matrix32: 0,
            matrix33: 65536,
        };
        if scratch.is_some() {
            self.conn.render_set_picture_transform(mask, matrix)?;
            self.conn
                .render_set_picture_filter(mask, b"bilinear", &[])?;
        }
        self.conn.render_set_picture_transform(
            surface.picture,
            render::Transform {
                matrix11: fixed(sx),
                matrix12: 0,
                matrix13: fixed(-fx * sx),
                matrix21: 0,
                matrix22: fixed(sy),
                matrix23: fixed(-fy * sy),
                matrix31: 0,
                matrix32: 0,
                matrix33: 65536,
            },
        )?;
        self.conn
            .render_set_picture_filter(surface.picture, b"bilinear", &[])?;
        self.conn.render_composite(
            PictOp::OVER,
            surface.picture,
            mask,
            self.back_picture,
            0,
            0,
            0,
            0,
            x0 as i16,
            y0 as i16,
            ((pose.width + fx).ceil() as u16).saturating_add(1),
            ((pose.height + fy).ceil() as u16).saturating_add(1),
        )?;
        self.conn.render_set_picture_transform(
            surface.picture,
            render::Transform {
                matrix11: 65536,
                matrix12: 0,
                matrix13: 0,
                matrix21: 0,
                matrix22: 65536,
                matrix23: 0,
                matrix31: 0,
                matrix32: 0,
                matrix33: 65536,
            },
        )?;
        match scratch {
            Some((picture, pixmap)) => {
                self.conn.render_free_picture(picture)?;
                self.conn.free_pixmap(pixmap)?;
            }
            None => {
                self.conn.render_free_picture(mask)?;
            }
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn draw_at(
        &self,
        area: Area,
        alpha: bool,
        opacity: u32,
        surface: &Surface,
        dx: i32,
        dy: i32,
        fade: f64,
    ) -> Result<()> {
        let mut mask = NONE;
        if opacity != u32::MAX || fade < 1.0 {
            mask = self.conn.generate_id()?;
            self.conn.render_create_solid_fill(
                mask,
                render::Color {
                    red: 0,
                    green: 0,
                    blue: 0,
                    alpha: (f64::from((opacity >> 16) as u16) * fade.clamp(0.0, 1.0)) as u16,
                },
            )?;
        }
        let op = if alpha || mask != NONE {
            PictOp::OVER
        } else {
            PictOp::SRC
        };
        let scaled = area.width != surface.width || area.height != surface.height;
        if scaled && area.width > 0 && area.height > 0 {
            let sx = (f64::from(surface.width) / f64::from(area.width) * 65536.0) as i32;
            let sy = (f64::from(surface.height) / f64::from(area.height) * 65536.0) as i32;
            self.conn.render_set_picture_transform(
                surface.picture,
                render::Transform {
                    matrix11: sx,
                    matrix12: 0,
                    matrix13: 0,
                    matrix21: 0,
                    matrix22: sy,
                    matrix23: 0,
                    matrix31: 0,
                    matrix32: 0,
                    matrix33: 65536,
                },
            )?;
            self.conn
                .render_set_picture_filter(surface.picture, b"bilinear", &[])?;
        }
        let (width, height) = if scaled {
            (area.width.max(1), area.height.max(1))
        } else {
            (surface.width, surface.height)
        };
        self.conn.render_composite(
            op,
            surface.picture,
            mask,
            self.back_picture,
            0,
            0,
            0,
            0,
            (area.x + dx) as i16,
            (area.y + dy) as i16,
            width as u16,
            height as u16,
        )?;
        if scaled {
            self.conn.render_set_picture_transform(
                surface.picture,
                render::Transform {
                    matrix11: 65536,
                    matrix12: 0,
                    matrix13: 0,
                    matrix21: 0,
                    matrix22: 65536,
                    matrix23: 0,
                    matrix31: 0,
                    matrix32: 0,
                    matrix33: 65536,
                },
            )?;
        }
        if mask != NONE {
            self.conn.render_free_picture(mask)?;
        }
        Ok(())
    }

    fn clip(&self, area: impl Into<Damage>) -> Result<()> {
        self.conn.render_set_picture_clip_rectangles(
            self.back_picture,
            0,
            0,
            &area.into().rectangles(),
        )?;
        Ok(())
    }

    fn step_effects(&mut self) {
        let screen = self.screen;
        let mut dirty = Damage::default();
        for tracked in self.windows.values_mut() {
            if !tracked.mapped {
                continue;
            }
            if tracked.appeared.is_some_and(|at| {
                at.elapsed() >= if tracked.popup { POPUP_TIME } else { OPEN_TIME }
            }) {
                tracked.appeared = None;
                dirty = dirty.union(Area::new(
                    tracked.x,
                    tracked.y - OPEN_TRAVEL as i32 - 2,
                    tracked.width,
                    tracked.height + 2 * OPEN_TRAVEL as i32 + 4,
                ));
            }
            if tracked
                .glide
                .is_some_and(|(_, at)| at.elapsed() >= GLIDE_TIME)
            {
                if let Some((from, _)) = tracked.glide.take() {
                    // Every pose of the glide lies between the two rectangles, so their
                    // hull covers whatever the last frames left behind.
                    dirty = dirty.union(from).union(Self::hull(from, tracked.area()));
                }
                dirty = dirty.union(tracked.area());
            }
            if let Some((from, _)) = tracked.glide {
                dirty = dirty.union(Self::hull(from, tracked.area()));
            }
            if tracked.appeared.is_some() || tracked.glide.is_some() {
                dirty = dirty
                    .union(Self::bounds(Self::pose(tracked)))
                    .union(tracked.area());
            }
        }
        let mut keep = Vec::new();
        for ghost in std::mem::take(&mut self.ghosts) {
            let done = if ghost.hold {
                // Never destroyed (the window only hid): drop the held picture quietly.
                ghost.started.elapsed() >= HOLD_TIME || self.running.is_some()
            } else {
                ghost.started.elapsed()
                    >= if ghost.popup {
                        POPUP_CLOSE_TIME
                    } else {
                        CLOSE_TIME
                    }
            };
            dirty = dirty.union(Self::zone(ghost.area));
            if done {
                self.free(ghost.surface);
            } else {
                keep.push(ghost);
            }
        }
        self.ghosts = keep;
        if let Some(at) = self.flash {
            dirty = screen.into();
            if at.elapsed() >= FLASH_TIME {
                self.flash = None;
            }
        }
        self.damaged = self.damaged.union(dirty.intersect(screen));
    }

    /// Draw what is damaged. Returns false when there was nothing on screen to draw.
    fn paint(&mut self) -> Result<bool> {
        let started = Instant::now();
        self.step_effects();
        let finished = self.running.as_ref().is_some_and(|r| r.progress() >= 1.0);
        if finished {
            if let Some(running) = self.running.take() {
                self.damaged = self.damaged.union(running.slide.area);
                // Incoming windows may have been remapped with a fresh capture while their
                // previous pixmap was retained for the slide. Once the transition is over,
                // release that superseded capture instead of keeping one extra pixmap per
                // visible window until its next unmap or destroy.
                let fresh: HashSet<Window> = running
                    .slide
                    .incoming
                    .iter()
                    .filter(|window| {
                        self.windows.get(window).is_some_and(|tracked| {
                            tracked.mapped
                                && tracked.surface.is_some()
                                && tracked.recapture.is_none()
                        })
                    })
                    .copied()
                    .collect();
                for window in
                    retained_windows_to_release(running.slide.incoming.iter().copied(), &fresh)
                {
                    if let Some(surface) = self.retained.remove(&window) {
                        self.free(surface);
                    }
                }
            }
        }
        if let Some(running) = &self.running {
            self.damaged = self.damaged.union(running.slide.area);
        }
        let mut region = self.damaged.intersect(self.screen);
        self.damaged = Damage::default();
        if region.is_empty() {
            self.release_ready_retained();
            self.conn.flush()?;
            return Ok(false);
        }
        self.expire_blur_cache();
        // A blurred window reads what is behind it, so it is repainted whole, never in part
        // (a partial repaint would blur its own previous picture).
        for _ in 0..2 {
            for window in &self.order {
                if let Some(t) = self.windows.get(window) {
                    let mut covered = t.area().union(Self::bounds(Self::pose(t)));
                    if self.effects.shadows && self.managed(t) {
                        covered = covered.union(Self::zone(t.area()));
                    }
                    let cached = t.surface.as_ref().is_some_and(|s| {
                        self.blur_cache
                            .borrow()
                            .get(&s.pixmap)
                            .is_some_and(|entry| entry.2 == t.area().intersect(self.screen))
                    });
                    if self.needs_blur(t) && !cached && region.touches(covered) {
                        region = region.union(covered.intersect(self.screen));
                    }
                }
            }
        }
        self.paint_region = region;
        if self.effects.radius > 0 || self.effects.shadows {
            self.prepare_fx(region.bounds())?;
        }
        self.clip(region)?;
        self.conn.render_fill_rectangles(
            PictOp::SRC,
            self.back_picture,
            render::Color {
                red: 0x0b0b,
                green: 0x0b0b,
                blue: 0x0b0b,
                alpha: 0xffff,
            },
            &region.rectangles(),
        )?;

        let slide = self.running.as_ref().map(|r| &r.slide);
        let moving =
            |w: &Window| slide.is_some_and(|s| s.incoming.contains(w) || s.outgoing.contains(w));
        let on_top = |w: &Window, t: &Tracked| {
            slide.is_some_and(|s| s.above.contains(w) || t.override_redirect)
        };
        // Opaque windows at rest, with their place in the stacking order: a window below one of
        // these that has nothing visible in the repainted region is not drawn at all.
        let covers: Vec<(usize, Area)> = self
            .order
            .iter()
            .enumerate()
            .filter_map(|(index, window)| {
                let tracked = self.windows.get(window)?;
                if !tracked.mapped || moving(window) || on_top(window, tracked) {
                    return None;
                }
                self.opaque_cover(tracked).map(|cover| (index, cover))
            })
            .collect();
        let skipped = std::cell::Cell::new(0u64);
        let still = |top: bool| -> Result<()> {
            for (index, window) in self.order.iter().enumerate() {
                let Some(tracked) = self.windows.get(window) else {
                    continue;
                };
                if !tracked.mapped || moving(window) || on_top(window, tracked) != top {
                    continue;
                }
                let extent = Self::bounds(Self::pose(tracked)).union(
                    if self.effects.shadows && self.managed(tracked) {
                        Self::zone(tracked.area())
                    } else {
                        tracked.area()
                    },
                );
                if !region.touches(extent) {
                    continue;
                }
                // Only a window that is drawn as a plain picture can be skipped; one that is
                // recapturing or not yet painted draws something else (or nothing).
                if !top
                    && tracked.recapture.is_none()
                    && tracked.unpainted.is_none()
                    && region.rects().iter().all(|r| {
                        let part = r.intersect(extent);
                        part.is_empty()
                            || covers
                                .iter()
                                .any(|(at, cover)| *at > index && cover.holds(part))
                    })
                {
                    skipped.set(skipped.get() + 1);
                    continue;
                }
                if let Some(surface) = &tracked.surface {
                    self.draw_posed(tracked, surface)?;
                }
            }
            Ok(())
        };
        still(false)?;
        for ghost in &self.ghosts {
            let duration = if ghost.popup {
                POPUP_CLOSE_TIME
            } else {
                CLOSE_TIME
            };
            let p = if ghost.hold {
                0.0
            } else {
                (ghost.started.elapsed().as_secs_f64() / duration.as_secs_f64()).min(1.0)
            };
            let e = ease_out_cubic(p);
            let scale = if ghost.popup {
                1.0 - 0.05 * e
            } else {
                1.0 - 0.04 * e
            };
            let (w, h) = (
                f64::from(ghost.area.width) * scale,
                f64::from(ghost.area.height) * scale,
            );
            self.draw_fractional(
                Pose {
                    x: f64::from(ghost.area.x) + (f64::from(ghost.area.width) - w) / 2.0,
                    y: if ghost.popup {
                        f64::from(ghost.area.y) - e * 12.0
                    } else {
                        f64::from(ghost.area.y)
                            + (f64::from(ghost.area.height) - h) / 2.0
                            + e * CLOSE_TRAVEL
                    },
                    width: w,
                    height: h,
                    fade: 1.0 - p,
                },
                ghost.opacity,
                &ghost.surface,
                None,
            )?;
        }
        if let Some(running) = &self.running {
            let slide = &running.slide;
            let (out, incoming) = offsets(
                running.start,
                slide.direction,
                slide.area.width,
                running.progress(),
            );
            self.clip(region.intersect(slide.area))?;
            for (set, dx) in [(&slide.outgoing, out), (&slide.incoming, incoming)] {
                for window in self.order.iter().filter(|w| set.contains(w)) {
                    let Some(tracked) = self.windows.get(window) else {
                        continue;
                    };
                    // Prefer the held picture: a window that was just mapped again has
                    // not repainted yet, and would slide in blank.
                    let held = self
                        .retained
                        .get(window)
                        .filter(|s| s.width == tracked.width && s.height == tracked.height);
                    if let Some(surface) = held.or(tracked.surface.as_ref()) {
                        self.draw_sliding(tracked, surface, dx, region.intersect(slide.area))?;
                    }
                }
            }
            self.clip(region)?;
            still(true)?;
        }

        if let Some(at) = self.flash {
            let p = (at.elapsed().as_secs_f64() / FLASH_TIME.as_secs_f64()).min(1.0);
            let veil = 0.4 * (1.0 - p) * (1.0 - p);
            let ink = self.conn.generate_id()?;
            self.conn.render_create_solid_fill(
                ink,
                render::Color {
                    red: (veil * 65535.0) as u16,
                    green: (veil * 65535.0) as u16,
                    blue: (veil * 65535.0) as u16,
                    alpha: (veil * 65535.0) as u16,
                },
            )?;
            self.clip(region)?;
            let bounds = region.bounds();
            self.conn.render_composite(
                PictOp::OVER,
                ink,
                NONE,
                self.back_picture,
                0,
                0,
                0,
                0,
                bounds.x as i16,
                bounds.y as i16,
                bounds.width as u16,
                bounds.height as u16,
            )?;
            self.conn.render_free_picture(ink)?;
        }

        if self.present {
            self.present_serial = self.present_serial.wrapping_add(1);
            let update = self.conn.generate_id()?;
            self.conn
                .xfixes_create_region(update, &region.rectangles())?;
            self.conn.present_pixmap(
                self.overlay,
                self.back,
                self.present_serial,
                NONE,
                update,
                0,
                0,
                NONE,
                NONE,
                NONE,
                // Always copy, so the back buffer is ours again for the next frame.
                u32::from(present::Option::COPY),
                0,
                0,
                0,
                &[],
            )?;
            self.conn.xfixes_destroy_region(update)?;
            self.waiting_since = Some(Instant::now());
        } else {
            for rect in region.rects() {
                self.conn.render_composite(
                    PictOp::SRC,
                    self.back_picture,
                    NONE,
                    self.overlay_picture,
                    rect.x as i16,
                    rect.y as i16,
                    0,
                    0,
                    rect.x as i16,
                    rect.y as i16,
                    rect.width as u16,
                    rect.height as u16,
                )?;
            }
            self.waiting_since = Some(Instant::now());
        }
        self.release_ready_retained();
        self.conn.flush()?;
        if self.stats.enabled() {
            self.stats.culled(skipped.get());
            let drawn = self.windows.values().filter(|t| t.mapped).count();
            self.stats
                .paint(started.elapsed(), region.pixels(), drawn, region.len, {
                    let b = region.bounds();
                    i64::from(b.width) * i64::from(b.height)
                });
        }
        Ok(true)
    }

    fn run(&mut self, commands: &mpsc::Receiver<Command>, wakeup: &wait::Wakeup) -> Result<()> {
        let fds = [self.conn.stream().as_raw_fd(), wakeup.fd()];
        while !self.stopped {
            // Read events first, then commands: the WM queues a slide before it
            // sends the unmaps, so no unmap can be seen without its slide.
            let mut events = Vec::new();
            while let Some(event) = self.conn.poll_for_event()? {
                events.push(event);
            }
            wakeup.drain();
            loop {
                match commands.try_recv() {
                    Ok(Command::Slide(slide)) => {
                        self.backdrop_dirty = self.screen;
                        self.begin(slide)
                    }
                    Ok(Command::Effects(effects)) => {
                        self.backdrop_dirty = self.screen;
                        self.set_effects(effects)
                    }
                    Ok(Command::Flash) => {
                        // The veil sits on top: the blurred backdrops underneath are unchanged,
                        // so they are not rebuilt (that rebuild was the heavy, ghosting part).
                        self.flash = Some(Instant::now());
                        self.damaged = self.screen.into();
                    }
                    Err(mpsc::TryRecvError::Empty) => break,
                    Err(mpsc::TryRecvError::Disconnected) => return Ok(()),
                }
            }
            let idle = events.is_empty();
            for event in events {
                // Damage from a glass window painting itself does not change its backdrop.
                let own = match &event {
                    Event::DamageNotify(e) => self
                        .windows
                        .get(&e.drawable)
                        .is_some_and(|t| self.needs_blur(t)),
                    _ => false,
                };
                let origin = match &event {
                    Event::DamageNotify(e) => Some(e.drawable),
                    _ => None,
                };
                // Shell windows (bar, rail, panels) are drawn above managed windows, so their
                // changes never alter what is behind a glass window.
                let shell_origin = match &event {
                    Event::DamageNotify(e) => Some(e.drawable),
                    Event::MapNotify(e) => Some(e.window),
                    Event::UnmapNotify(e) => Some(e.window),
                    Event::ConfigureNotify(e) => Some(e.window),
                    _ => None,
                }
                .and_then(|w| self.windows.get(&w))
                .is_some_and(|t| t.shell && !self.managed(t));
                let saved = std::mem::take(&mut self.damaged);
                self.handle(event)?;
                let new = self.damaged;
                self.damaged = saved.union(new);
                if shell_origin && !new.is_empty() {
                    self.stats.shell_repaint();
                }
                let overlaps_glass = own
                    && self.windows.iter().any(|(w, t)| {
                        Some(*w) != origin && self.needs_blur(t) && new.touches(t.area())
                    });
                if !shell_origin && (!own || overlaps_glass) {
                    self.backdrop_dirty = self.backdrop_dirty.union(new.bounds());
                }
            }
            self.update_redirection()?;
            let overdue: Vec<Window> = self
                .windows
                .iter()
                .filter(|(_, t)| t.recapture.is_some_and(|at| at.elapsed() > RECAPTURE_LIMIT))
                .map(|(w, _)| *w)
                .collect();
            let late: Vec<Window> = self
                .windows
                .iter()
                .filter(|(_, t)| t.unpainted.is_some_and(|at| at.elapsed() > UNPAINTED_LIMIT))
                .map(|(w, _)| *w)
                .collect();
            if !late.is_empty() || !overdue.is_empty() {
                self.backdrop_dirty = self.screen;
            }
            for window in late {
                if let Some(t) = self.windows.get_mut(&window) {
                    t.unpainted = None;
                    t.appeared = Some(Instant::now());
                    self.damaged = self.damaged.union(Self::zone(t.area()));
                }
            }
            for window in overdue {
                self.stats
                    .event(&format!("recapture-ended-by-timeout win={window:#x}"));
                if let Some(t) = self.windows.get_mut(&window) {
                    t.recapture = None;
                }
                self.map(window)?;
            }

            let limit = if self.present {
                PRESENT_TIMEOUT
            } else {
                TIMER_FRAME
            };
            let busy = self
                .waiting_since
                .map(|since| limit.saturating_sub(since.elapsed()))
                .filter(|left| !left.is_zero());
            // Waiting for a client to paint is not work: that only needs a wake-up at its
            // deadline, or the damage event itself.
            let pending = !self.damaged.is_empty() || self.running.is_some() || self.frames_due();
            if pending && busy.is_none() && !self.unredirected {
                if self.present
                    && self
                        .waiting_since
                        .is_some_and(|since| since.elapsed() >= PRESENT_TIMEOUT)
                {
                    self.stats.timeout();
                }
                if !self.paint()? {
                    // An animation entirely off screen: wait a frame rather than spin.
                    self.conn.flush()?;
                    wait::readable(&fds, Some(TIMER_FRAME));
                }
                continue;
            }
            self.conn.flush()?;
            self.stats.report_if_due();
            // Replies read while painting may have queued events already.
            if idle {
                let wait = busy
                    .filter(|_| pending)
                    .into_iter()
                    .chain(self.next_deadline())
                    .min()
                    .or_else(|| {
                        // Wake now and then so the statistics are logged even when nothing
                        // happens.
                        self.stats.enabled().then_some(Duration::from_secs(2))
                    });
                wait::readable(&fds, wait);
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn effect_cache_keeps_live_entries_above_soft_limit() {
        let keys = [1u32, 2, 3, 4];
        let live = HashSet::from(keys);
        let stale = stale_cache_keys(keys.into_iter(), &live, 4, 2);
        assert!(stale.is_empty());
    }

    #[test]
    fn effect_cache_evicts_only_stale_entries_needed_for_soft_limit() {
        let keys = [1u32, 2, 3, 4, 5];
        let live = HashSet::from([1u32, 2, 3]);
        let stale = stale_cache_keys(keys.into_iter(), &live, 5, 3);
        assert_eq!(stale.len(), 2);
        assert!(stale.iter().all(|key| !live.contains(key)));
    }

    #[test]
    fn completed_slide_releases_only_incoming_windows_with_fresh_captures() {
        let fresh = HashSet::from([10u32, 30]);
        let release = retained_windows_to_release([10, 20, 30].into_iter(), &fresh);
        assert_eq!(release, vec![10, 30]);
    }

    #[test]
    fn idle_cleanup_releases_only_mapped_windows_with_fresh_surfaces() {
        let retained = HashSet::from([10u32, 20, 30, 40, 50]);
        let tracked = [
            (10, true, true, false),
            (20, false, true, false),
            (30, true, false, false),
            (40, true, true, true),
            (60, true, true, false),
        ];
        assert_eq!(
            retained_windows_to_release_when_idle(&retained, tracked.into_iter(), false),
            vec![10]
        );
    }

    #[test]
    fn idle_cleanup_preserves_retained_surfaces_during_a_slide() {
        let retained = HashSet::from([10u32]);
        let tracked = [(10, true, true, false)];
        assert!(
            retained_windows_to_release_when_idle(&retained, tracked.into_iter(), true).is_empty()
        );
    }

    #[test]
    fn blur_cache_keeps_live_entries_outside_backdrop_damage() {
        let live = HashSet::from([10u32, 20]);
        let entries = [
            (10, Area::new(0, 0, 100, 100)),
            (20, Area::new(300, 0, 100, 100)),
        ];
        let stale = stale_blur_cache_keys(entries.into_iter(), &live, Area::new(150, 0, 20, 20));
        assert!(stale.is_empty());
    }

    #[test]
    fn blur_cache_invalidates_only_entries_intersecting_backdrop_damage() {
        let live = HashSet::from([10u32, 20, 30]);
        let entries = [
            (10, Area::new(0, 0, 100, 100)),
            (20, Area::new(90, 90, 100, 100)),
            (30, Area::new(300, 0, 100, 100)),
        ];
        let stale = stale_blur_cache_keys(entries.into_iter(), &live, Area::new(95, 95, 10, 10));
        assert_eq!(stale, vec![10, 20]);
    }

    #[test]
    fn blur_cache_removes_entries_whose_source_pixmap_is_no_longer_live() {
        let live = HashSet::from([20u32]);
        let entries = [
            (10, Area::new(0, 0, 100, 100)),
            (20, Area::new(300, 0, 100, 100)),
        ];
        let stale = stale_blur_cache_keys(entries.into_iter(), &live, Area::default());
        assert_eq!(stale, vec![10]);
    }

    #[test]
    fn an_area_holds_only_rectangles_fully_inside() {
        let cover = Area::new(10, 10, 100, 50);
        assert!(cover.holds(Area::new(10, 10, 100, 50)));
        assert!(cover.holds(Area::new(20, 20, 10, 10)));
        assert!(!cover.holds(Area::new(5, 20, 10, 10)));
        assert!(!cover.holds(Area::new(20, 20, 100, 10)));
        assert!(!cover.holds(Area::new(20, 55, 10, 10)));
    }

    #[test]
    fn slide_starts_in_place_and_ends_swapped() {
        assert_eq!(offsets(0, 1, 1920, 0.0), (0, 1920));
        assert_eq!(offsets(0, 1, 1920, 1.0), (-1920, 0));
        assert_eq!(offsets(0, -1, 1920, 1.0), (1920, 0));
    }

    #[test]
    fn interrupted_slide_continues_from_its_position() {
        assert_eq!(offsets(700, -1, 1920, 0.0).0, 700);
        assert_eq!(offsets(700, -1, 1920, 1.0), (1920, 0));
    }

    /// A managed window as the compositor tracks it, without a server behind it.
    fn tracked(width: i32, height: i32) -> Tracked {
        Tracked {
            x: 0,
            y: 0,
            width,
            height,
            mapped: true,
            override_redirect: false,
            popup: false,
            shell: false,
            input_only: false,
            format: 1,
            alpha: false,
            damage: NONE,
            surface: None,
            opacity: u32::MAX,
            appeared: None,
            glide: None,
            hidden_at: None,
            recapture: None,
            stale: Area::default(),
            unpainted: None,
            seen_map: true,
        }
    }

    #[test]
    fn hiding_a_window_cancels_its_pending_waits() {
        let mut window = tracked(400, 300);
        window.recapture = Some(Instant::now());
        window.unpainted = Some(Instant::now());
        window.appeared = Some(Instant::now());
        window.hide();
        assert!(!window.mapped);
        assert!(window.recapture.is_none() && window.unpainted.is_none());
        assert!(window.appeared.is_none() && window.hidden_at.is_some());
    }

    #[test]
    fn the_rounded_mask_has_the_picture_size_during_a_resize() {
        let mut window = tracked(800, 600);
        assert_eq!(window.shape_key(12), (800, 600, 12));
        window.surface = Some(Surface {
            pixmap: 1,
            picture: 2,
            width: 400,
            height: 20,
        });
        assert_eq!(window.shape_key(12), (400, 20, 10));
    }

    #[test]
    fn areas_join_and_clip() {
        let a = Area::new(0, 0, 10, 10);
        let b = Area::new(20, 5, 10, 10);
        assert_eq!(a.union(b), Area::new(0, 0, 30, 15));
        assert!(a.intersect(b).is_empty());
        assert_eq!(Area::default().union(b), b);
    }
    #[test]
    fn damage_keeps_far_apart_changes_separate() {
        let mut d = Damage::default();
        d.add(Area::new(0, 0, 100, 40));
        d.add(Area::new(1000, 600, 100, 40));
        assert_eq!(d.rects().len(), 2);
        assert_eq!(d.pixels(), 2 * 100 * 40);
        assert_eq!(d.bounds(), Area::new(0, 0, 1100, 640));
        assert!(d.touches(Area::new(50, 10, 5, 5)));
        assert!(!d.touches(Area::new(500, 300, 5, 5)));
    }

    #[test]
    fn damage_merges_overlapping_and_near_rectangles() {
        let mut d = Damage::default();
        d.add(Area::new(0, 0, 100, 100));
        d.add(Area::new(50, 50, 100, 100));
        d.add(Area::new(160, 0, 20, 20));
        assert_eq!(d.rects().len(), 1);
        assert_eq!(d.bounds(), Area::new(0, 0, 180, 150));
    }

    #[test]
    fn damage_collapses_to_bounding_box_past_the_limit() {
        let mut d = Damage::default();
        for i in 0..20 {
            d.add(Area::new(i * 200, i * 100, 10, 10));
        }
        assert!(d.rects().len() <= Damage::MAX);
        let all = Area::new(0, 0, 19 * 200 + 10, 19 * 100 + 10);
        assert_eq!(d.bounds(), all);
        for i in 0..20 {
            assert!(d.touches(Area::new(i * 200, i * 100, 10, 10)));
        }
    }

    #[test]
    fn damage_intersect_clips_and_drops_empty() {
        let d = Damage::from(Area::new(-50, -50, 100, 100)).union(Area::new(2000, 0, 10, 10));
        let screen = Area::new(0, 0, 1920, 1080);
        let clipped = d.intersect(screen);
        assert_eq!(clipped.rects().len(), 1);
        assert_eq!(clipped.bounds(), Area::new(0, 0, 50, 50));
        assert!(Damage::default().is_empty());
    }
}
