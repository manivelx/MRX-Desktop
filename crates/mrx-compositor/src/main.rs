use anyhow::{bail, Context, Result};
use std::collections::HashMap;
use tracing::{info, warn};
use x11rb::{
    connection::Connection,
    protocol::{
        composite::{ConnectionExt as CompositeExt, Redirect},
        damage::{ConnectionExt as DamageExt, ReportLevel},
        render::{ConnectionExt as RenderExt, CreatePictureAux, PictOp},
        shape::SK,
        xfixes::ConnectionExt as XFixesExt,
        xproto::{
            ChangeWindowAttributesAux, ClientMessageEvent, ConnectionExt as XprotoExt,
            CreateWindowAux, EventMask, MapState, WindowClass,
        },
        Event,
    },
    COPY_FROM_PARENT, CURRENT_TIME, NONE,
};

#[derive(Clone, Copy)]
struct WindowSurface {
    pixmap: u32,
    picture: u32,
    damage: u32,
    x: i16,
    y: i16,
    width: u16,
    height: u16,
}

struct Compositor {
    root: u32,
    owner: u32,
    overlay: u32,
    selection: u32,
    root_picture: u32,
    overlay_picture: u32,
    width: u16,
    height: u16,
    surfaces: HashMap<u32, WindowSurface>,
    stacking: Vec<u32>,
}

fn visual_format(
    formats: &x11rb::protocol::render::QueryPictFormatsReply,
    screen: usize,
    visual: u32,
) -> Option<u32> {
    formats
        .screens
        .get(screen)?
        .depths
        .iter()
        .flat_map(|depth| depth.visuals.iter())
        .find(|entry| entry.visual == visual)
        .map(|entry| entry.format)
}

fn track_window<C: Connection>(
    conn: &C,
    window: u32,
    screen_num: usize,
    formats: &x11rb::protocol::render::QueryPictFormatsReply,
) -> Result<Option<WindowSurface>> {
    let attributes = match conn.get_window_attributes(window)?.reply() {
        Ok(attributes) => attributes,
        Err(_) => return Ok(None), // The client may have disappeared during enumeration.
    };
    if attributes.map_state != MapState::VIEWABLE || attributes.class == WindowClass::INPUT_ONLY {
        return Ok(None);
    }
    let geometry = match conn.get_geometry(window)?.reply() {
        Ok(geometry) => geometry,
        Err(_) => return Ok(None),
    };
    let Some(format) = visual_format(formats, screen_num, attributes.visual) else {
        warn!(
            window,
            visual = attributes.visual,
            "skipping window without an XRender visual format"
        );
        return Ok(None);
    };

    let pixmap = conn.generate_id()?;
    if conn
        .composite_name_window_pixmap(window, pixmap)?
        .check()
        .is_err()
    {
        return Ok(None);
    }
    let picture = conn.generate_id()?;
    if conn
        .render_create_picture(picture, pixmap, format, &CreatePictureAux::new())?
        .check()
        .is_err()
    {
        let _ = conn.free_pixmap(pixmap);
        return Ok(None);
    }
    let damage = conn.generate_id()?;
    if conn
        .damage_create(damage, window, ReportLevel::NON_EMPTY)?
        .check()
        .is_err()
    {
        let _ = conn.render_free_picture(picture);
        let _ = conn.free_pixmap(pixmap);
        return Ok(None);
    }
    Ok(Some(WindowSurface {
        pixmap,
        picture,
        damage,
        x: geometry.x,
        y: geometry.y,
        width: geometry.width,
        height: geometry.height,
    }))
}

impl Compositor {
    fn add_window<C: Connection>(
        &mut self,
        conn: &C,
        window: u32,
        screen_num: usize,
        formats: &x11rb::protocol::render::QueryPictFormatsReply,
    ) -> Result<()> {
        if window == self.root
            || window == self.owner
            || window == self.overlay
            || self.surfaces.contains_key(&window)
        {
            return Ok(());
        }
        if let Some(surface) = track_window(conn, window, screen_num, formats)? {
            info!(
                window,
                width = surface.width,
                height = surface.height,
                "captured managed X11 window"
            );
            self.surfaces.insert(window, surface);
            self.stacking.push(window);
        }
        Ok(())
    }

    fn remove_window<C: Connection>(&mut self, conn: &C, window: u32) {
        if let Some(surface) = self.surfaces.remove(&window) {
            let _ = conn.damage_destroy(surface.damage);
            let _ = conn.render_free_picture(surface.picture);
            let _ = conn.free_pixmap(surface.pixmap);
        }
        self.stacking.retain(|candidate| *candidate != window);
    }

    fn refresh_stacking<C: Connection>(
        &mut self,
        conn: &C,
        screen_num: usize,
        formats: &x11rb::protocol::render::QueryPictFormatsReply,
    ) -> Result<()> {
        let children = conn.query_tree(self.root)?.reply()?.children;
        let mut next = Vec::with_capacity(children.len());
        for window in children {
            if window == self.owner || window == self.overlay {
                continue;
            }
            self.add_window(conn, window, screen_num, formats)?;
            if self.surfaces.contains_key(&window) {
                next.push(window);
            }
        }
        self.stacking = next;
        Ok(())
    }

    fn render<C: Connection>(&self, conn: &C) -> Result<()> {
        conn.render_composite(
            PictOp::SRC,
            self.root_picture,
            NONE,
            self.overlay_picture,
            0,
            0,
            0,
            0,
            0,
            0,
            self.width,
            self.height,
        )?
        .check()
        .context("copy root background to compositor overlay")?;
        for window in &self.stacking {
            let Some(surface) = self.surfaces.get(window) else {
                continue;
            };
            conn.render_composite(
                PictOp::OVER,
                surface.picture,
                NONE,
                self.overlay_picture,
                0,
                0,
                0,
                0,
                surface.x,
                surface.y,
                surface.width,
                surface.height,
            )?
            .check()
            .with_context(|| format!("composite X11 window {window:#x}"))?;
        }
        conn.flush().context("flush composed frame")?;
        Ok(())
    }

    fn cleanup<C: Connection>(&mut self, conn: &C) {
        for (_, surface) in self.surfaces.drain() {
            let _ = conn.damage_destroy(surface.damage);
            let _ = conn.render_free_picture(surface.picture);
            let _ = conn.free_pixmap(surface.pixmap);
        }
        let _ = conn.render_free_picture(self.root_picture);
        let _ = conn.render_free_picture(self.overlay_picture);
        let _ = conn.composite_unredirect_subwindows(self.root, Redirect::MANUAL);
        let _ = conn.composite_release_overlay_window(self.root);
        let _ = conn.set_selection_owner(NONE, self.selection, CURRENT_TIME);
        let _ = conn.destroy_window(self.owner);
        let _ = conn.flush();
    }
}

fn run() -> Result<()> {
    let (conn, screen_num) = x11rb::connect(None).context("connect to X11 display")?;
    let screen = &conn.setup().roots[screen_num];
    let root = screen.root;

    let composite = conn.composite_query_version(0, 4)?.reply()?;
    if (composite.major_version, composite.minor_version) < (0, 2) {
        bail!("MRX compositor requires XComposite 0.2 or newer");
    }
    let damage = conn.damage_query_version(1, 1)?.reply()?;
    if damage.major_version < 1 {
        bail!("MRX compositor requires XDamage 1.0 or newer");
    }
    let render = conn.render_query_version(0, 11)?.reply()?;
    let xfixes = conn.xfixes_query_version(5, 0)?.reply()?;
    if (xfixes.major_version, xfixes.minor_version) < (2, 0) {
        bail!("MRX compositor requires XFixes 2.0 or newer for overlay input transparency");
    }
    let formats = conn.render_query_pict_formats()?.reply()?;

    let selection_name = format!("_NET_WM_CM_S{screen_num}");
    let selection = conn
        .intern_atom(false, selection_name.as_bytes())?
        .reply()?
        .atom;
    let manager_atom = conn.intern_atom(false, b"MANAGER")?.reply()?.atom;
    let existing_owner = conn.get_selection_owner(selection)?.reply()?.owner;
    if existing_owner != NONE {
        bail!("another compositor already owns {selection_name} (window {existing_owner:#x})");
    }

    let owner = conn.generate_id()?;
    conn.create_window(
        0,
        owner,
        root,
        0,
        0,
        1,
        1,
        0,
        WindowClass::INPUT_ONLY,
        COPY_FROM_PARENT,
        &CreateWindowAux::new().event_mask(EventMask::STRUCTURE_NOTIFY),
    )?
    .check()
    .context("create compositor selection owner window")?;
    conn.set_selection_owner(owner, selection, CURRENT_TIME)?
        .check()?;
    conn.flush()?;
    if conn.get_selection_owner(selection)?.reply()?.owner != owner {
        bail!("failed to acquire compositor selection {selection_name}");
    }
    let announcement = ClientMessageEvent::new(
        32,
        root,
        manager_atom,
        [CURRENT_TIME, selection, owner, 0, 0],
    );
    conn.send_event(false, root, EventMask::STRUCTURE_NOTIFY, announcement)?
        .check()?;

    conn.change_window_attributes(
        root,
        &ChangeWindowAttributesAux::new()
            .event_mask(EventMask::SUBSTRUCTURE_NOTIFY | EventMask::PROPERTY_CHANGE),
    )?
    .check()
    .context("select root window lifecycle events")?;
    conn.composite_redirect_subwindows(root, Redirect::MANUAL)?
        .check()
        .context("redirect root subwindows (another compositor may own redirection)")?;
    let overlay = conn
        .composite_get_overlay_window(root)?
        .reply()?
        .overlay_win;
    conn.change_window_attributes(
        overlay,
        &ChangeWindowAttributesAux::new().event_mask(EventMask::EXPOSURE),
    )?
    .check()
    .context("select compositor overlay expose events")?;

    // The Composite Overlay Window is server-managed, but its default input
    // shape is not guaranteed to be empty. Explicitly make it click-through so
    // pointer events reach the managed application windows underneath.
    let input_region = conn.generate_id()?;
    conn.xfixes_create_region(input_region, &[])?
        .check()
        .context("create empty compositor overlay input region")?;
    conn.xfixes_set_window_shape_region(overlay, SK::INPUT, 0, 0, input_region)?
        .check()
        .context("make compositor overlay input-transparent")?;
    conn.xfixes_destroy_region(input_region)?
        .check()
        .context("release temporary compositor input region")?;

    // The Composite Overlay Window remains outside the normal root child
    // stacking tree and is reserved exclusively for compositor output.

    let overlay_visual = conn.get_window_attributes(overlay)?.reply()?.visual;
    let overlay_format = visual_format(&formats, screen_num, overlay_visual)
        .context("XRender has no picture format for compositor overlay visual")?;
    let root_format = visual_format(&formats, screen_num, screen.root_visual)
        .context("XRender has no picture format for root visual")?;
    let root_picture = conn.generate_id()?;
    conn.render_create_picture(root_picture, root, root_format, &CreatePictureAux::new())?
        .check()
        .context("create root background picture")?;
    let overlay_picture = conn.generate_id()?;
    conn.render_create_picture(
        overlay_picture,
        overlay,
        overlay_format,
        &CreatePictureAux::new(),
    )?
    .check()
    .context("create compositor overlay picture")?;

    let mut compositor = Compositor {
        root,
        owner,
        overlay,
        selection,
        root_picture,
        overlay_picture,
        width: screen.width_in_pixels,
        height: screen.height_in_pixels,
        surfaces: HashMap::new(),
        stacking: Vec::new(),
    };
    compositor.refresh_stacking(&conn, screen_num, &formats)?;
    compositor.render(&conn)?;

    info!(
        composite_major = composite.major_version,
        composite_minor = composite.minor_version,
        damage_major = damage.major_version,
        damage_minor = damage.minor_version,
        render_major = render.major_version,
        render_minor = render.minor_version,
        xfixes_major = xfixes.major_version,
        xfixes_minor = xfixes.minor_version,
        overlay,
        "MRX X11 compositor is ready"
    );
    println!("READY: MRX compositor owns {selection_name}, overlay={overlay:#x}, renderer=xrender, input=empty");
    conn.flush()?;

    let mut running = true;
    while running {
        let event = conn
            .wait_for_event()
            .context("wait for X11 compositor event")?;
        let mut dirty = false;
        let mut pending = Some(event);
        while let Some(event) = pending {
            match event {
                Event::SelectionClear(event) if event.selection == selection => {
                    warn!("compositor selection was lost; stopping safely");
                    running = false;
                }
                Event::MapNotify(event) if event.event == root => {
                    compositor.add_window(&conn, event.window, screen_num, &formats)?;
                    dirty = true;
                }
                Event::UnmapNotify(event) if event.event == root => {
                    compositor.remove_window(&conn, event.window);
                    dirty = true;
                }
                Event::DestroyNotify(event) if event.event == root => {
                    compositor.remove_window(&conn, event.window);
                    dirty = true;
                }
                Event::ConfigureNotify(event) if event.event == root => {
                    compositor.remove_window(&conn, event.window);
                    compositor.add_window(&conn, event.window, screen_num, &formats)?;
                    dirty = true;
                }
                Event::CirculateNotify(_) => dirty = true,
                Event::DamageNotify(event) => {
                    if let Some((window, surface)) = compositor
                        .surfaces
                        .iter()
                        .find(|(_, surface)| surface.damage == event.damage)
                    {
                        let _ = window;
                        conn.damage_subtract(surface.damage, NONE, NONE)?.check()?;
                        dirty = true;
                    }
                }
                Event::Expose(event) if event.window == overlay => dirty = true,
                Event::PropertyNotify(event) if event.window == root => dirty = true,
                _ => {}
            }
            pending = conn
                .poll_for_event()
                .context("drain compositor event queue")?;
        }
        if dirty {
            compositor.refresh_stacking(&conn, screen_num, &formats)?;
            compositor.render(&conn)?;
        }
    }

    compositor.cleanup(&conn);
    Ok(())
}

fn main() {
    tracing_subscriber::fmt().with_env_filter("info").init();
    if let Err(error) = run() {
        eprintln!("mrx-compositor: {error:#}");
        std::process::exit(1);
    }
}
