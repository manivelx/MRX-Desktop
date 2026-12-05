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
}

#[derive(Debug, Default)]
pub struct NotificationStore {
    last_id: u32,
    items: Vec<(Notification, Option<Instant>)>,
    closed: Vec<(u32, u32)>,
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
        let id = if replaces != 0 {
            replaces
        } else {
            self.last_id = self.last_id.checked_add(1).unwrap_or(1);
            self.last_id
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
        };
        if let Some(slot) = self.items.iter_mut().find(|(n, _)| n.id == id) {
            *slot = (item, deadline);
        } else {
            self.items.push((item, deadline));
            if self.items.len() > MAX_NOTIFICATIONS {
                let (oldest, _) = self.items.remove(0);
                self.closed.push((oldest.id, CLOSED_EXPIRED));
            }
        }
        id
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
