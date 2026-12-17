//! org.freedesktop.Notifications. MRX only takes the name when nobody owns it,
//! so an existing notification daemon is never replaced.

use mrx_core::notifications::{NotificationStore, CLOSED_BY_CALL, CLOSED_EXPIRED};
use crate::publication::SnapshotSignal;
use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};
use tracing::{info, warn};
use zbus::zvariant::OwnedValue;

const NAME: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";

struct Server {
    store: Arc<Mutex<NotificationStore>>,
    signal: Arc<SnapshotSignal>,
}

#[zbus::interface(name = "org.freedesktop.Notifications")]
impl Server {
    fn get_capabilities(&self) -> Vec<String> {
        vec!["body".into(), "actions".into(), "icon-static".into()]
    }

    #[allow(clippy::too_many_arguments)]
    fn notify(
        &self,
        app_name: String,
        replaces_id: u32,
        app_icon: String,
        summary: String,
        body: String,
        actions: Vec<String>,
        hints: HashMap<String, OwnedValue>,
        expire_timeout: i32,
    ) -> u32 {
        let urgency = hints
            .get("urgency")
            .and_then(|value| u8::try_from(value).ok())
            .unwrap_or(1);
        let (app_name, app_icon) = present_as(app_name, app_icon);
        let mut store = self.store.lock().unwrap();
        let id = store.notify(
            replaces_id,
            &app_name,
            &summary,
            &body,
            urgency,
            expire_timeout,
            Instant::now(),
        );
        store.set_extras(id, &app_icon, actions);
        drop(store);
        self.signal.notify();
        id
    }

    fn close_notification(&self, id: u32) {
        if self.store.lock().unwrap().close(id, CLOSED_BY_CALL) {
            self.signal.notify();
        }
    }

    fn get_server_information(&self) -> (String, String, String, String) {
        (
            "MRX".into(),
            "MRX".into(),
            env!("CARGO_PKG_VERSION").into(),
            "1.2".into(),
        )
    }
}

/// MRX Connect is the phone app of this desktop and KDE Connect is its engine, so the engine's
/// notifications are shown under the app's name and logo. A picture sent with a phone
/// notification (a file path) is kept.
fn present_as(app: String, icon: String) -> (String, String) {
    let key = app.to_ascii_lowercase().replace([' ', '-', '_'], "");
    if key != "kdeconnect" && key != "kdeconnectd" && key != "orgkdekdeconnect" {
        return (app, icon);
    }
    let icon = if icon.starts_with('/') || icon.starts_with("file:") {
        icon.trim_start_matches("file://").to_string()
    } else {
        "mrx-connect".to_string()
    };
    ("MRX Connect".to_string(), icon)
}

fn expire_notifications(
    store: &Arc<Mutex<NotificationStore>>,
    signal: &SnapshotSignal,
    now: Instant,
) -> Vec<(u32, u32)> {
    let (closed, changed) = {
        let mut store = store.lock().unwrap();
        let before = store.list();
        store.expire(now);
        let changed = before != store.list();
        (store.take_closed(), changed)
    };
    if changed {
        signal.notify();
    }
    closed
}

fn run(
    store: Arc<Mutex<NotificationStore>>,
    signal: Arc<SnapshotSignal>,
) -> zbus::Result<()> {
    let connection = zbus::blocking::connection::Builder::session()?
        .serve_at(
            PATH,
            Server {
                store: Arc::clone(&store),
                signal: Arc::clone(&signal),
            },
        )?
        .build()?;
    connection.request_name_with_flags(NAME, zbus::fdo::RequestNameFlags::DoNotQueue.into())?;
    info!("notification service ready");
    loop {
        thread::sleep(Duration::from_millis(100));
        let closed = expire_notifications(&store, &signal, Instant::now());
        let invoked = store.lock().unwrap().take_invoked();
        for (id, key) in invoked {
            connection.emit_signal(
                None::<&str>,
                PATH,
                NAME,
                "ActionInvoked",
                &(id, key.as_str()),
            )?;
        }
        for (id, reason) in closed {
            connection.emit_signal(
                None::<&str>,
                PATH,
                NAME,
                "NotificationClosed",
                &(id, reason),
            )?;
        }
    }
}

pub fn start(store: Arc<Mutex<NotificationStore>>, signal: Arc<SnapshotSignal>) {
    if std::env::var("MRX_NOTIFICATIONS").is_ok_and(|value| value == "0") {
        return;
    }
    thread::spawn(move || {
        if let Err(error) = run(store, signal) {
            warn!(%error, "MRX notifications are inactive (no session bus, or another daemon owns the name)");
        }
    });
}

#[cfg(test)]
mod tests {
    use super::{expire_notifications, present_as, SnapshotSignal};
    use mrx_core::notifications::{NotificationStore, CLOSED_EXPIRED};
    use std::{
        sync::{Arc, Mutex},
        time::{Duration, Instant},
    };

    #[test]
    fn notification_expiry_wakes_snapshot_subscribers() {
        let store = Arc::new(Mutex::new(NotificationStore::default()));
        let signal = SnapshotSignal::default();
        let now = Instant::now();
        let id = store.lock().unwrap().notify(0, "app", "short", "", 1, 10, now);
        let before = signal.generation();

        let closed = expire_notifications(
            &store,
            &signal,
            now + Duration::from_millis(20),
        );

        assert_eq!(closed, vec![(id, CLOSED_EXPIRED)]);
        assert!(store.lock().unwrap().list().is_empty());
        assert_ne!(signal.generation(), before);
    }

    #[test]
    fn non_expired_notification_does_not_wake_subscribers() {
        let store = Arc::new(Mutex::new(NotificationStore::default()));
        let signal = SnapshotSignal::default();
        let now = Instant::now();
        store.lock().unwrap().notify(0, "app", "later", "", 1, 1000, now);
        let before = signal.generation();

        let closed = super::expire_notifications(
            &store,
            &signal,
            now + Duration::from_millis(10),
        );

        assert!(closed.is_empty());
        assert_eq!(signal.generation(), before);
        assert_eq!(store.lock().unwrap().list().len(), 1);
    }

    #[test]
    fn kde_connect_is_presented_as_mrx_connect() {
        let (app, icon) = present_as("KDE Connect".into(), "kdeconnect".into());
        assert_eq!(
            (app.as_str(), icon.as_str()),
            ("MRX Connect", "mrx-connect")
        );
        assert_eq!(
            present_as("KDE Connect".into(), "/tmp/a.png".into()).1,
            "/tmp/a.png"
        );
        assert_eq!(present_as("Firefox".into(), "x".into()).0, "Firefox");
    }
}
