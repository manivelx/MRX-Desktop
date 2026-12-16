//! Keyboard bindings for the window manager.
//!
//! Bindings are written against keysyms and resolved to keycodes from the live
//! keyboard map, so they work on any layout. A press and release of the Super
//! key alone (a "tap") is reported separately so the launcher can open and
//! close on it.
use std::{
    collections::HashMap,
    time::{Duration, Instant},
};

pub const SHIFT: u16 = 1 << 0;
pub const CONTROL: u16 = 1 << 2;
pub const ALT: u16 = 1 << 3;
pub const SUPER: u16 = 1 << 6;
/// Modifier bits that take part in matching a binding. Lock keys are ignored.
pub const MATCH_MASK: u16 = SHIFT | CONTROL | ALT | SUPER;

pub const KEYSYM_SUPER_L: u32 = 0xffeb;
pub const KEYSYM_SUPER_R: u32 = 0xffec;
const KEYSYM_RETURN: u32 = 0xff0d;
const KEYSYM_TAB: u32 = 0xff09;
const KEYSYM_ESCAPE: u32 = 0xff1b;
const KEYSYM_LEFT: u32 = 0xff51;
const KEYSYM_RIGHT: u32 = 0xff53;
const KEYSYM_PRINT: u32 = 0xff61;
const KEYSYM_SPACE: u32 = 0x20;
const KEYSYM_UP: u32 = 0xff52;
const KEYSYM_DOWN: u32 = 0xff54;
const XF86_VOLUME_DOWN: u32 = 0x1008_ff11;
const XF86_MUTE: u32 = 0x1008_ff12;
const XF86_VOLUME_UP: u32 = 0x1008_ff13;
const XF86_AUDIO_PLAY: u32 = 0x1008_ff14;
const XF86_AUDIO_STOP: u32 = 0x1008_ff15;
const XF86_AUDIO_PREV: u32 = 0x1008_ff16;
const XF86_AUDIO_NEXT: u32 = 0x1008_ff17;
const XF86_AUDIO_PAUSE: u32 = 0x1008_ff31;
const XF86_BRIGHTNESS_UP: u32 = 0x1008_ff02;
const XF86_BRIGHTNESS_DOWN: u32 = 0x1008_ff03;

const VOLUME_UP: KeyAction = KeyAction::RunArgs(
    "wpctl",
    &["set-volume", "-l", "1.0", "@DEFAULT_AUDIO_SINK@", "5%+"],
);
const VOLUME_DOWN: KeyAction =
    KeyAction::RunArgs("wpctl", &["set-volume", "@DEFAULT_AUDIO_SINK@", "5%-"]);
const VOLUME_MUTE: KeyAction =
    KeyAction::RunArgs("wpctl", &["set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]);
const MEDIA_PLAY_PAUSE: KeyAction = KeyAction::RunArgs("mrx-media", &["play-pause"]);
const MEDIA_PAUSE: KeyAction = KeyAction::RunArgs("mrx-media", &["pause"]);
const MEDIA_STOP: KeyAction = KeyAction::RunArgs("mrx-media", &["stop"]);
const MEDIA_NEXT: KeyAction = KeyAction::RunArgs("mrx-media", &["next"]);
const MEDIA_PREV: KeyAction = KeyAction::RunArgs("mrx-media", &["previous"]);
const BRIGHTNESS_UP: KeyAction = KeyAction::RunArgs("mrx-brightness", &["up"]);
const BRIGHTNESS_DOWN: KeyAction = KeyAction::RunArgs("mrx-brightness", &["down"]);

/// What a key combination does.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyAction {
    Terminal,
    Launcher,
    Lock,
    CloseWindow,
    Screenshot {
        region: bool,
    },
    /// Ask the shell to open or toggle the named panel.
    Shell(&'static str),
    /// Start a program by name, without a shell.
    Run(&'static str),
    /// Start a program with fixed arguments, without a shell.
    RunArgs(&'static str, &'static [&'static str]),
    Workspace(u32),
    MoveToWorkspace(u32),
    WorkspaceStep(i32),
    MoveStep(i32),
    FocusStep(i32),
    ToggleFloating,
    CycleLayout,
    /// Open a program, or close it again when a window of this class already exists.
    Toggle(&'static str, &'static str, &'static [&'static str]),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Binding {
    pub keysym: u32,
    pub mods: u16,
    pub action: KeyAction,
}

const fn bind(keysym: u32, mods: u16, action: KeyAction) -> Binding {
    Binding {
        keysym,
        mods,
        action,
    }
}

fn letter(c: char) -> u32 {
    c as u32
}

/// The default bindings. Super is the main modifier.
pub fn default_bindings() -> Vec<Binding> {
    use KeyAction::*;
    let mut list = vec![
        bind(KEYSYM_RETURN, SUPER, Terminal),
        bind(letter('t'), SUPER, Terminal),
        bind(KEYSYM_SPACE, SUPER, Launcher),
        bind(letter('l'), SUPER, Lock),
        bind(letter('q'), SUPER, CloseWindow),
        bind(letter('k'), SUPER, Run("kate")),
        bind(letter('w'), SUPER, Run("firefox")),
        bind(letter('d'), SUPER, RunArgs("mrx-phone", &["open"])),
        bind(letter('o'), SUPER, Run("chromium")),
        bind(letter('e'), SUPER, Run("thunar")),
        // Media keys. Many keyboards send these for Fn plus the arrow keys; Super+Alt
        // plus the arrows does the same where the Fn key is invisible to the system.
        bind(XF86_VOLUME_UP, 0, VOLUME_UP),
        bind(XF86_VOLUME_DOWN, 0, VOLUME_DOWN),
        bind(XF86_MUTE, 0, VOLUME_MUTE),
        // Headset and keyboard transport keys (AirPods clicks arrive as these).
        bind(XF86_AUDIO_PLAY, 0, MEDIA_PLAY_PAUSE),
        bind(XF86_AUDIO_PAUSE, 0, MEDIA_PAUSE),
        bind(XF86_AUDIO_STOP, 0, MEDIA_STOP),
        bind(XF86_AUDIO_NEXT, 0, MEDIA_NEXT),
        bind(XF86_AUDIO_PREV, 0, MEDIA_PREV),
        bind(XF86_BRIGHTNESS_UP, 0, BRIGHTNESS_UP),
        bind(XF86_BRIGHTNESS_DOWN, 0, BRIGHTNESS_DOWN),
        bind(KEYSYM_RIGHT, SUPER | ALT, VOLUME_UP),
        bind(KEYSYM_LEFT, SUPER | ALT, VOLUME_DOWN),
        bind(KEYSYM_UP, SUPER | ALT, BRIGHTNESS_UP),
        bind(KEYSYM_DOWN, SUPER | ALT, BRIGHTNESS_DOWN),
        bind(letter('c'), SUPER, Run("code")),
        bind(letter('c'), SUPER | SHIFT, Shell("dashboard")),
        bind(letter('v'), SUPER, Shell("clipboard")),
        bind(letter('x'), SUPER, Shell("session")),
        bind(letter('a'), SUPER, Shell("essential")),
        bind(letter('n'), SUPER, Shell("control")),
        bind(
            letter('b'),
            SUPER,
            Toggle(
                "mrx-btop",
                "kitty",
                &["--class", "mrx-btop", "--name", "mrx-btop", "-e", "btop"],
            ),
        ),
        bind(letter('n'), SUPER | SHIFT, Shell("notifications")),
        bind(letter('i'), SUPER, Shell("settings")),
        bind(letter('p'), SUPER, Shell("displays")),
        bind(letter('g'), SUPER, Run("mrx-chatgpt")),
        bind(letter('g'), SUPER | ALT, Shell("game")),
        bind(letter('m'), SUPER, Run("mrx-spotify")),
        bind(letter('/'), SUPER, Shell("wallpaper")),
        bind(letter('s'), SUPER | SHIFT, Screenshot { region: true }),
        bind(KEYSYM_PRINT, 0, Screenshot { region: false }),
        bind(letter('x'), SUPER | SHIFT, Shell("ocr")),
        bind(letter('g'), SUPER | SHIFT, Shell("glyph")),
        bind(KEYSYM_ESCAPE, CONTROL | SHIFT, Shell("processes")),
        bind(KEYSYM_LEFT, SUPER, WorkspaceStep(-1)),
        bind(KEYSYM_RIGHT, SUPER, WorkspaceStep(1)),
        bind(KEYSYM_LEFT, SUPER | SHIFT, MoveStep(-1)),
        bind(KEYSYM_RIGHT, SUPER | SHIFT, MoveStep(1)),
        bind(KEYSYM_LEFT, SUPER | SHIFT | CONTROL, MoveStep(-1)),
        bind(KEYSYM_RIGHT, SUPER | SHIFT | CONTROL, MoveStep(1)),
        bind(KEYSYM_TAB, SUPER, FocusStep(1)),
        bind(KEYSYM_TAB, SUPER | SHIFT, FocusStep(-1)),
        bind(KEYSYM_SPACE, SUPER | SHIFT, ToggleFloating),
        bind(KEYSYM_SPACE, SUPER | ALT, CycleLayout),
    ];
    for n in 1..=9u32 {
        let digit = letter(char::from_digit(n, 10).unwrap_or('1'));
        list.push(bind(digit, SUPER, Workspace(n)));
        list.push(bind(digit, SUPER | SHIFT, MoveToWorkspace(n)));
    }
    list
}

/// Stable names for the bindings the user may change. Media keys and the
/// per-workspace digits are not customisable.
pub fn binding_id(action: &KeyAction) -> Option<String> {
    use KeyAction::*;
    Some(match action {
        Terminal => "terminal".into(),
        Launcher => "launcher".into(),
        Lock => "lock".into(),
        CloseWindow => "close".into(),
        Screenshot { region: true } => "screenshot-region".into(),
        Screenshot { region: false } => "screenshot".into(),
        Shell(name) => format!("shell:{name}"),
        // The id keeps its old name, so a key the user chose for Spotify still applies.
        Run("mrx-spotify") => "run:spotify".into(),
        Run(name) => format!("run:{name}"),
        RunArgs("mrx-phone", _) => "run:mrx-phone".into(),
        Toggle(class, _, _) => format!("run:{}", class.trim_start_matches("mrx-")),
        ToggleFloating => "float".into(),
        CycleLayout => "layout".into(),
        _ => return None,
    })
}

/// Parses "Super+Shift+K" into a keysym and modifier mask.
pub fn parse_combo(text: &str) -> Option<(u32, u16)> {
    let mut mods = 0u16;
    let mut key: Option<u32> = None;
    for part in text.split('+').map(str::trim).filter(|p| !p.is_empty()) {
        match part.to_ascii_lowercase().as_str() {
            "super" | "mod4" | "win" => mods |= SUPER,
            "shift" => mods |= SHIFT,
            "ctrl" | "control" => mods |= CONTROL,
            "alt" => mods |= ALT,
            "return" | "enter" => key = Some(KEYSYM_RETURN),
            "space" => key = Some(KEYSYM_SPACE),
            "tab" => key = Some(KEYSYM_TAB),
            "escape" | "esc" => key = Some(KEYSYM_ESCAPE),
            "left" => key = Some(KEYSYM_LEFT),
            "right" => key = Some(KEYSYM_RIGHT),
            "up" => key = Some(KEYSYM_UP),
            "down" => key = Some(KEYSYM_DOWN),
            "print" => key = Some(KEYSYM_PRINT),
            other => {
                if let Some(n) = other.strip_prefix('f').and_then(|n| n.parse::<u32>().ok()) {
                    if (1..=12).contains(&n) {
                        key = Some(0xffbe + n - 1);
                        continue;
                    }
                }
                let mut chars = other.chars();
                match (chars.next(), chars.next()) {
                    (Some(c), None) if c.is_ascii_graphic() => key = Some(c as u32),
                    _ => return None,
                }
            }
        }
    }
    // A bare letter would steal typing, so a combination needs a modifier unless it is a function key.
    let key = key?;
    if mods == 0 && !(0xffbe..=0xffc9).contains(&key) && key != KEYSYM_PRINT {
        return None;
    }
    Some((key, mods))
}

/// Applies `id = combo` lines over the default bindings. A line that does not parse, or
/// that would collide with another action, is ignored so a typo never breaks the keyboard.
pub fn apply_overrides(list: &mut Vec<Binding>, text: &str) {
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('#') {
            continue;
        }
        if let Some(rest) = line.strip_prefix("bind ") {
            // bind Super+Shift+K exec some-program --with args
            let mut words = rest.split_whitespace();
            let (Some(combo), Some("exec"), Some(program)) =
                (words.next(), words.next(), words.next())
            else {
                continue;
            };
            let Some((keysym, mods)) = parse_combo(combo) else {
                continue;
            };
            if list.iter().any(|b| b.keysym == keysym && b.mods == mods) {
                continue;
            }
            let args: Vec<&'static str> = words
                .map(|w| &*Box::leak(w.to_string().into_boxed_str()))
                .collect();
            list.push(Binding {
                keysym,
                mods,
                action: KeyAction::RunArgs(
                    Box::leak(program.to_string().into_boxed_str()),
                    Box::leak(args.into_boxed_slice()),
                ),
            });
            continue;
        }
        let Some((id, combo)) = line.split_once('=') else {
            continue;
        };
        let id = id.trim();
        let Some((keysym, mods)) = parse_combo(combo) else {
            continue;
        };
        let collides = list.iter().any(|b| {
            b.keysym == keysym && b.mods == mods && binding_id(&b.action).as_deref() != Some(id)
        });
        if collides {
            continue;
        }
        let mut first = true;
        list.retain_mut(|b| {
            if binding_id(&b.action).as_deref() != Some(id) {
                return true;
            }
            if first {
                first = false;
                b.keysym = keysym;
                b.mods = mods;
                true
            } else {
                false
            }
        });
    }
}

/// Where the user's shortcut overrides live.
pub fn shortcuts_path() -> std::path::PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(std::path::PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| std::path::PathBuf::from(h).join(".config")))
        .unwrap_or_default();
    base.join("mrx").join("shortcuts.conf")
}

/// Default bindings with the user's overrides applied.
pub fn effective_bindings() -> Vec<Binding> {
    let mut list = default_bindings();
    if let Ok(text) = std::fs::read_to_string(shortcuts_path()) {
        apply_overrides(&mut list, &text);
    }
    list
}

/// Every keycode that produces each wanted keysym. Several physical keys can
/// share a keysym (a laptop media key and a Bluetooth headset's KEY_PLAYCD both
/// give XF86AudioPlay), so all of them must be bound. The shifted column only
/// counts when the key's plain symbol is not itself wanted.
pub fn resolve_all_keycodes(
    min_keycode: u8,
    keysyms_per_keycode: usize,
    keysyms: &[u32],
    wanted: &[u32],
) -> HashMap<u32, Vec<u8>> {
    let mut found: HashMap<u32, Vec<u8>> = HashMap::new();
    if keysyms_per_keycode == 0 {
        return found;
    }
    for (index, row) in keysyms.chunks(keysyms_per_keycode).enumerate() {
        let Ok(offset) = u8::try_from(index) else {
            break;
        };
        let Some(code) = min_keycode.checked_add(offset) else {
            break;
        };
        let plain = row.first().copied().unwrap_or(0);
        let columns = if wanted.contains(&plain) { 1 } else { 2 };
        for symbol in row.iter().take(columns).copied() {
            if wanted.contains(&symbol) {
                let codes = found.entry(symbol).or_default();
                if !codes.contains(&code) {
                    codes.push(code);
                }
            }
        }
    }
    found
}

/// Bindings resolved to keycodes.
#[derive(Debug, Default)]
pub struct Keymap {
    actions: HashMap<(u8, u16), KeyAction>,
    super_codes: Vec<u8>,
    space_codes: Vec<u8>,
}

impl Keymap {
    pub fn from_mapping(
        min_keycode: u8,
        per: usize,
        keysyms: &[u32],
        bindings: &[Binding],
    ) -> Self {
        let mut wanted: Vec<u32> = bindings.iter().map(|b| b.keysym).collect();
        wanted.push(KEYSYM_SUPER_L);
        wanted.push(KEYSYM_SUPER_R);
        wanted.push(KEYSYM_SPACE);
        let codes = resolve_all_keycodes(min_keycode, per, keysyms, &wanted);
        let mut actions = HashMap::new();
        for binding in bindings {
            for code in codes.get(&binding.keysym).into_iter().flatten() {
                actions.insert((*code, binding.mods), binding.action);
            }
        }
        let super_codes = [KEYSYM_SUPER_L, KEYSYM_SUPER_R]
            .iter()
            .filter_map(|symbol| codes.get(symbol))
            .flatten()
            .copied()
            .collect();
        let space_codes = codes.get(&KEYSYM_SPACE).cloned().unwrap_or_default();
        Self {
            actions,
            super_codes,
            space_codes,
        }
    }

    /// The action for a pressed key and the modifier state of the event.
    pub fn lookup(&self, keycode: u8, state: u16) -> Option<KeyAction> {
        self.actions.get(&(keycode, state & MATCH_MASK)).copied()
    }

    pub fn is_super(&self, keycode: u8) -> bool {
        self.super_codes.contains(&keycode)
    }

    /// Every (keycode, modifiers) pair that needs a passive grab.
    pub fn grabs(&self) -> Vec<(u8, u16)> {
        let mut grabs: Vec<(u8, u16)> = self.actions.keys().copied().collect();
        grabs.sort_unstable();
        grabs
    }

    /// Space is only grabbed while the pointer is over the open edge rail.
    pub fn space_codes(&self) -> &[u8] {
        &self.space_codes
    }

    pub fn super_codes(&self) -> &[u8] {
        &self.super_codes
    }
}

/// Detects a press and release of the Super key with nothing pressed between.
#[derive(Debug, Default)]
pub struct SuperTap {
    pressed_at: Option<Instant>,
    last_release: Option<Instant>,
    clean: bool,
}

impl SuperTap {
    const LIMIT: Duration = Duration::from_millis(350);
    /// X delivers key auto-repeat as a release followed at once by a press.
    const REPEAT_GAP: Duration = Duration::from_millis(25);

    pub fn press(&mut self, now: Instant) {
        // A repeat of the held key must not restart the timer.
        if self.pressed_at.is_none() {
            let repeating = self
                .last_release
                .is_some_and(|at| now.saturating_duration_since(at) <= Self::REPEAT_GAP);
            self.pressed_at = Some(now);
            // A held key is a modifier, never a tap.
            self.clean = !repeating;
        }
    }

    /// Any other key or button while Super is held makes it a modifier.
    pub fn other_input(&mut self) {
        self.clean = false;
    }

    /// True when the release completes a tap.
    pub fn release(&mut self, now: Instant) -> bool {
        let tap = self
            .pressed_at
            .is_some_and(|at| self.clean && now.saturating_duration_since(at) <= Self::LIMIT);
        self.pressed_at = None;
        self.clean = false;
        self.last_release = Some(now);
        tap
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // A small US-like map: keycode 24 = q, 28 = t, 37 = Control, 133 = Super_L.
    fn sample() -> (u8, usize, Vec<u32>) {
        let mut rows = vec![0u32; 2 * (140 - 8)];
        let mut set = |code: usize, plain: u32, shifted: u32| {
            rows[(code - 8) * 2] = plain;
            rows[(code - 8) * 2 + 1] = shifted;
        };
        set(24, 'q' as u32, 'Q' as u32);
        set(28, 't' as u32, 'T' as u32);
        set(10, '1' as u32, '!' as u32);
        set(133, KEYSYM_SUPER_L, 0);
        (8, 2, rows)
    }

    #[test]
    fn held_super_with_auto_repeat_is_never_a_tap() {
        let start = Instant::now();
        let mut tap = SuperTap::default();
        tap.press(start);
        // Auto-repeat after the initial delay: release then press 1 ms apart.
        for i in 0..10u64 {
            let at = start + Duration::from_millis(300 + i * 30);
            let released = tap.release(at);
            if i > 0 {
                assert!(!released, "repeat {i} counted as a tap");
            }
            tap.press(at + Duration::from_millis(1));
        }
    }

    #[test]
    fn keysyms_resolve_to_keycodes() {
        let (min, per, rows) = sample();
        let found = resolve_all_keycodes(min, per, &rows, &['t' as u32, '1' as u32, 'z' as u32]);
        assert_eq!(found.get(&('t' as u32)), Some(&vec![28]));
        assert_eq!(found.get(&('1' as u32)), Some(&vec![10]));
        assert!(!found.contains_key(&('z' as u32)));
    }

    #[test]
    fn media_keys_bind_every_keycode_including_headset_ones() {
        // 172 = XF86AudioPlay (plain) / XF86AudioPause (shifted), 208 = XF86AudioPlay.
        let mut rows = vec![0u32; 2 * (220 - 8)];
        rows[(172 - 8) * 2] = XF86_AUDIO_PLAY;
        rows[(172 - 8) * 2 + 1] = XF86_AUDIO_PAUSE;
        rows[(208 - 8) * 2] = XF86_AUDIO_PLAY;
        let map = Keymap::from_mapping(8, 2, &rows, &default_bindings());
        assert_eq!(map.lookup(172, 0), Some(MEDIA_PLAY_PAUSE));
        assert_eq!(map.lookup(208, 0), Some(MEDIA_PLAY_PAUSE));
    }

    #[test]
    fn super_t_opens_a_terminal_and_locks_are_ignored() {
        let (min, per, rows) = sample();
        let map = Keymap::from_mapping(min, per, &rows, &default_bindings());
        assert_eq!(map.lookup(28, SUPER), Some(KeyAction::Terminal));
        // Num Lock (bit 4) and Caps Lock (bit 1) must not change the match.
        assert_eq!(
            map.lookup(28, SUPER | (1 << 4) | (1 << 1)),
            Some(KeyAction::Terminal)
        );
        assert_eq!(map.lookup(28, 0), None);
        assert_eq!(
            map.lookup(10, SUPER | SHIFT),
            Some(KeyAction::MoveToWorkspace(1))
        );
        assert_eq!(map.lookup(10, SUPER), Some(KeyAction::Workspace(1)));
        assert!(map.is_super(133));
        assert!(!map.is_super(24));
    }

    #[test]
    fn no_two_bindings_share_a_combination() {
        let mut seen = std::collections::HashSet::new();
        for binding in default_bindings() {
            assert!(
                seen.insert((binding.keysym, binding.mods)),
                "duplicate {binding:?}"
            );
        }
    }

    #[test]
    fn a_clean_quick_press_is_a_tap() {
        let mut tap = SuperTap::default();
        let start = Instant::now();
        tap.press(start);
        assert!(tap.release(start + Duration::from_millis(120)));
    }

    #[test]
    fn super_with_another_key_or_a_long_hold_is_not_a_tap() {
        let mut tap = SuperTap::default();
        let start = Instant::now();
        tap.press(start);
        tap.other_input();
        assert!(!tap.release(start + Duration::from_millis(50)));
        tap.press(start);
        assert!(!tap.release(start + Duration::from_millis(900)));
        // A release without a press is never a tap.
        assert!(!tap.release(start));
    }

    #[test]
    fn key_repeat_does_not_restart_the_tap_timer() {
        let mut tap = SuperTap::default();
        let start = Instant::now();
        tap.press(start);
        tap.press(start + Duration::from_millis(500));
        assert!(!tap.release(start + Duration::from_millis(700)));
    }

    #[test]
    fn user_shortcuts_replace_a_default_and_bad_lines_are_ignored() {
        let mut list = default_bindings();
        apply_overrides(
            &mut list,
            "run:kate = Super+Shift+K\nrun:firefox = nonsense\nrun:code = Super+W\n",
        );
        let kate = list
            .iter()
            .find(|b| binding_id(&b.action).as_deref() == Some("run:kate"))
            .unwrap();
        assert_eq!((kate.keysym, kate.mods), (letter('k'), SUPER | SHIFT));
        // The unparsable line and the collision with Super+W (Firefox) leave things alone.
        let fox = list
            .iter()
            .find(|b| binding_id(&b.action).as_deref() == Some("run:firefox"))
            .unwrap();
        assert_eq!((fox.keysym, fox.mods), (letter('w'), SUPER));
        assert_eq!(parse_combo("W"), None);
        assert_eq!(parse_combo("Super+F5"), Some((0xffc2, SUPER)));
        apply_overrides(
            &mut list,
            "bind Super+Shift+Y exec mpv --fs\nbind Super+W exec nope\n",
        );
        let custom = list
            .iter()
            .find(|b| b.keysym == letter('y') && b.mods == SUPER | SHIFT)
            .unwrap();
        assert_eq!(custom.action, KeyAction::RunArgs("mpv", &["--fs"]));
        // A custom bind never steals a combination that is already taken.
        assert_eq!(
            list.iter()
                .filter(|b| b.keysym == letter('w') && b.mods == SUPER)
                .count(),
            1
        );
    }
}
