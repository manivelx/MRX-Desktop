//! Bounded store behind the desktop notification service.

use serde::{Deserialize, Serialize};
use std::time::{Duration, Instant};

/// Kept small so snapshots stay well inside the IPC frame limit.
pub const MAX_NOTIFICATIONS: usize = 5;
const DEFAULT_TIMEOUT: Duration = Duration::from_secs(6);

/// Close reasons defined by the freedesktop notification specification.
pub const CLOSED_EXPIRED: u32 = 1;
pub const CLOSED_DISMISSED: u32 = 2;
pub const CLOSED_BY_CALL: u32 = 3;

#[derive(Debug, Clone, Serialize, Deserialize, Default, PartialEq, Eq)]
pub struct Notification {
    pub id: u32,
    pub app: String,
    pub summary: String,
    pub body: String,
    /// 0 low, 1 normal, 2 critical.
    pub urgency: u8,
    /// Icon name the application gave (may be empty). Pictures are not named here: see `image`.
    #[serde(default)]
    pub icon: String,
    /// The `desktop-entry` hint (the sender's desktop file, without ".desktop"), so its icon
    /// can be found in the icon theme when no picture was sent.
    #[serde(default)]
    pub desktop_entry: String,
    /// RAM-only (tmpfs) copy of the picture that came with the notification, made when it
    /// arrived, so it outlives the sender's temporary file. Empty when there is none.
    #[serde(default)]
    pub image: String,
    /// Action key and label pairs, flattened: [key, label, key, label, ...].
    #[serde(default)]
    pub actions: Vec<String>,
}

#[derive(Debug, Default)]
pub struct NotificationStore {
    last_id: u32,
    items: Vec<(Notification, Option<Instant>)>,
    closed: Vec<(u32, u32)>,
    invoked: Vec<(u32, String)>,
}

fn clamp(text: &str, limit: usize) -> String {
    text.chars().take(limit).collect()
}

impl NotificationStore {
    /// Adds or replaces a notification and returns its id. A negative timeout
    /// means the default; zero, or critical urgency, means it stays.
    #[allow(clippy::too_many_arguments)]
    pub fn notify(
        &mut self,
        replaces: u32,
        app: &str,
        summary: &str,
        body: &str,
        urgency: u8,
        timeout_ms: i32,
        now: Instant,
    ) -> u32 {
        // Only a notification that exists can be replaced: any other number would let a
        // later one be given the same id and overwrite it.
        let id = if self.contains(replaces) {
            replaces
        } else {
            self.next_id()
        };
        let deadline = match timeout_ms {
            _ if urgency >= 2 => None,
            0 => None,
            t if t < 0 => now.checked_add(DEFAULT_TIMEOUT),
            t => now.checked_add(Duration::from_millis(t as u64)),
        };
        let item = Notification {
            id,
            app: clamp(app, 48),
            summary: clamp(summary, 120),
            body: clamp(body, 300),
            urgency: urgency.min(2),
            icon: String::new(),
            desktop_entry: String::new(),
            image: String::new(),
            actions: Vec::new(),
        };
        if let Some(slot) = self.items.iter_mut().find(|(n, _)| n.id == id) {
            *slot = (item, deadline);
        } else {
            self.items.push((item, deadline));
            if self.items.len() > MAX_NOTIFICATIONS {
                // Critical ones are meant to stay, so others make room first. The newest
                // is never the one removed.
                let victim = self.items[..MAX_NOTIFICATIONS]
                    .iter()
                    .position(|(n, _)| n.urgency < 2)
                    .unwrap_or(0);
                let (oldest, _) = self.items.remove(victim);
                self.closed.push((oldest.id, CLOSED_EXPIRED));
            }
        }
        id
    }

    fn contains(&self, id: u32) -> bool {
        self.items.iter().any(|(n, _)| n.id == id)
    }

    /// The next id that no listed notification holds; never 0, also after wrapping around.
    fn next_id(&mut self) -> u32 {
        loop {
            self.last_id = self.last_id.checked_add(1).unwrap_or(1);
            if !self.contains(self.last_id) {
                return self.last_id;
            }
        }
    }

    /// Icon and action buttons for a notification just added by `notify`.
    pub fn set_extras(&mut self, id: u32, icon: &str, actions: Vec<String>) {
        if let Some((n, _)) = self.items.iter_mut().find(|(n, _)| n.id == id) {
            n.icon = clamp(icon, 200);
            // A key goes back to the application unchanged, so it is never cut: a pair
            // with an oversized key is left out instead.
            n.actions = actions
                .as_chunks::<2>()
                .0
                .iter()
                .filter(|pair| pair[0].len() <= 200)
                .take(6)
                .flat_map(|pair| [pair[0].clone(), clamp(&pair[1], 60)])
                .collect();
        }
    }

    /// Desktop entry and picture location for a notification just added by `notify`.
    pub fn set_sources(&mut self, id: u32, desktop_entry: &str, image: &str) {
        if let Some((n, _)) = self.items.iter_mut().find(|(n, _)| n.id == id) {
            n.desktop_entry = clamp(desktop_entry, 64);
            n.image = clamp(image, 200);
        }
    }

    /// The user pressed an action button; the service announces it and the notification closes.
    pub fn invoke(&mut self, id: u32, key: &str) -> bool {
        let known = self.items.iter().any(|(n, _)| {
            n.id == id
                && n.actions
                    .chunks(2)
                    .any(|pair| pair.first().is_some_and(|k| k == key))
        });
        if known {
            self.invoked.push((id, key.to_string()));
            self.close(id, CLOSED_DISMISSED);
        }
        known
    }

    pub fn take_invoked(&mut self) -> Vec<(u32, String)> {
        std::mem::take(&mut self.invoked)
    }

    pub fn close(&mut self, id: u32, reason: u32) -> bool {
        let before = self.items.len();
        self.items.retain(|(n, _)| n.id != id);
        let removed = self.items.len() != before;
        if removed {
            self.closed.push((id, reason));
        }
        removed
    }

    pub fn expire(&mut self, now: Instant) {
        let due: Vec<u32> = self
            .items
            .iter()
            .filter(|(_, deadline)| deadline.is_some_and(|d| d <= now))
            .map(|(n, _)| n.id)
            .collect();
        for id in due {
            self.close(id, CLOSED_EXPIRED);
        }
    }

    /// When the next notification expires, if any of them will.
    pub fn next_deadline(&self) -> Option<Instant> {
        self.items
            .iter()
            .filter_map(|(_, deadline)| *deadline)
            .min()
    }

    /// Ids closed since the last call, for the service to announce.
    pub fn take_closed(&mut self) -> Vec<(u32, u32)> {
        std::mem::take(&mut self.closed)
    }

    pub fn list(&self) -> Vec<Notification> {
        self.items.iter().map(|(n, _)| n.clone()).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replaces_expires_and_keeps_critical() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let a = store.notify(0, "app", "one", "", 1, -1, now);
        assert_eq!(store.notify(a, "app", "two", "", 1, 100, now), a);
        let b = store.notify(0, "app", "alert", "", 2, 100, now);
        store.expire(now + Duration::from_secs(60));
        assert_eq!(store.list().len(), 1);
        assert_eq!(store.list()[0].id, b);
        assert_eq!(store.take_closed(), vec![(a, CLOSED_EXPIRED)]);
        assert!(store.close(b, CLOSED_DISMISSED));
        assert!(!store.close(b, CLOSED_DISMISSED));
    }

    #[test]
    fn unknown_replaces_id_gets_a_fresh_id() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let stray = store.notify(2, "a", "first", "", 1, 0, now);
        assert_eq!(stray, 1, "an id nobody holds must not be taken over");
        let next = store.notify(0, "b", "second", "", 1, 0, now);
        assert_ne!(next, stray);
        assert_eq!(store.list().len(), 2);
    }

    #[test]
    fn an_id_in_use_is_skipped_after_wrapping() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let first = store.notify(0, "a", "stays", "", 2, 0, now);
        store.last_id = u32::MAX;
        let next = store.notify(0, "b", "new", "", 1, 0, now);
        assert_eq!((first, next), (1, 2));
        assert_eq!(store.list().len(), 2);
    }

    #[test]
    fn chatter_does_not_evict_a_critical_notification() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let critical = store.notify(0, "a", "critical", "", 2, 0, now);
        for _ in 0..MAX_NOTIFICATIONS {
            store.notify(0, "b", "chatter", "", 0, 0, now);
        }
        assert!(store.list().iter().any(|n| n.id == critical));
        assert_eq!(store.list().len(), MAX_NOTIFICATIONS);
    }

    #[test]
    fn long_action_keys_are_returned_whole() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let id = store.notify(0, "app", "msg", "", 1, 0, now);
        let key = "k".repeat(70);
        store.set_extras(id, "", vec![key.clone(), "Open".into()]);
        assert!(store.invoke(id, &key));
    }

    #[test]
    fn actions_are_announced_once() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let id = store.notify(0, "app", "msg", "", 1, 0, now);
        store.set_extras(id, "mail", vec!["reply".into(), "Reply".into()]);
        assert!(!store.invoke(id, "nope"));
        assert!(store.invoke(id, "reply"));
        assert_eq!(store.take_invoked(), vec![(id, "reply".to_string())]);
        assert!(store.list().is_empty());
    }

    #[test]
    fn sources_are_stored_and_old_records_still_parse() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        let id = store.notify(0, "Chromium", "hi", "", 1, 0, now);
        store.set_sources(id, "chromium", "/run/user/1000/mrx/notify/1");
        let item = &store.list()[0];
        assert_eq!(item.desktop_entry, "chromium");
        assert_eq!(item.image, "/run/user/1000/mrx/notify/1");
        // A record from an older WM has neither field.
        let old: Notification =
            serde_json::from_str(r#"{"id":3,"app":"a","summary":"s","body":"","urgency":1}"#)
                .unwrap();
        assert!(old.desktop_entry.is_empty() && old.image.is_empty());
    }

    #[test]
    fn is_bounded_in_count_and_text() {
        let now = Instant::now();
        let mut store = NotificationStore::default();
        for _ in 0..20 {
            store.notify(0, "app", &"x".repeat(5000), &"y".repeat(5000), 1, 0, now);
        }
        let list = store.list();
        assert_eq!(list.len(), MAX_NOTIFICATIONS);
        assert_eq!(list[0].summary.len(), 120);
        assert_eq!(list[0].body.len(), 300);
    }
}
