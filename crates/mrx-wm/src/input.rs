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
    Workspace(u32),
    MoveToWorkspace(u32),
    WorkspaceStep(i32),
    MoveStep(i32),
    FocusStep(i32),
    ToggleFloating,
    CycleLayout,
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
        bind(letter('d'), SUPER, Shell("dashboard")),
        bind(letter('v'), SUPER, Shell("clipboard")),
        bind(letter('x'), SUPER, Shell("session")),
        bind(letter('a'), SUPER, Shell("essential")),
        bind(letter('n'), SUPER, Shell("control")),
        bind(letter('b'), SUPER, Shell("notifications")),
        bind(letter('i'), SUPER, Shell("settings")),
        bind(letter('p'), SUPER, Shell("displays")),
        bind(letter('g'), SUPER, Shell("game")),
        bind(letter('s'), SUPER | SHIFT, Screenshot { region: true }),
        bind(KEYSYM_PRINT, 0, Screenshot { region: false }),
        bind(letter('x'), SUPER | SHIFT, Shell("ocr")),
        bind(letter('g'), SUPER | SHIFT, Shell("glyph")),
        bind(KEYSYM_ESCAPE, CONTROL | SHIFT, Shell("processes")),
        bind(KEYSYM_LEFT, SUPER, WorkspaceStep(-1)),
        bind(KEYSYM_RIGHT, SUPER, WorkspaceStep(1)),
        bind(KEYSYM_LEFT, SUPER | SHIFT, MoveStep(-1)),
        bind(KEYSYM_RIGHT, SUPER | SHIFT, MoveStep(1)),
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

/// Find the keycode that produces each wanted keysym in the first two columns
/// (plain and shifted) of a keyboard mapping.
pub fn resolve_keycodes(
    min_keycode: u8,
    keysyms_per_keycode: usize,
    keysyms: &[u32],
    wanted: &[u32],
) -> HashMap<u32, u8> {
    let mut found = HashMap::new();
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
        // The first column is the unshifted symbol: it wins over later columns.
        for symbol in row.iter().take(2).copied() {
            if wanted.contains(&symbol) {
                found.entry(symbol).or_insert(code);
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
        let codes = resolve_keycodes(min_keycode, per, keysyms, &wanted);
        let mut actions = HashMap::new();
        for binding in bindings {
            if let Some(code) = codes.get(&binding.keysym) {
                actions.insert((*code, binding.mods), binding.action);
            }
        }
        let super_codes = [KEYSYM_SUPER_L, KEYSYM_SUPER_R]
            .iter()
            .filter_map(|symbol| codes.get(symbol).copied())
            .collect();
        Self {
            actions,
            super_codes,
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

    pub fn super_codes(&self) -> &[u8] {
        &self.super_codes
    }
}

/// Detects a press and release of the Super key with nothing pressed between.
#[derive(Debug, Default)]
pub struct SuperTap {
    pressed_at: Option<Instant>,
    clean: bool,
}

impl SuperTap {
    const LIMIT: Duration = Duration::from_millis(600);

    pub fn press(&mut self, now: Instant) {
        // A repeat of the held key must not restart the timer.
        if self.pressed_at.is_none() {
            self.pressed_at = Some(now);
            self.clean = true;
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
    fn keysyms_resolve_to_keycodes() {
        let (min, per, rows) = sample();
        let found = resolve_keycodes(min, per, &rows, &['t' as u32, '1' as u32, 'z' as u32]);
        assert_eq!(found.get(&('t' as u32)), Some(&28));
        assert_eq!(found.get(&('1' as u32)), Some(&10));
        assert!(!found.contains_key(&('z' as u32)));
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
}
