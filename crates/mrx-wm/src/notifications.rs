//! org.freedesktop.Notifications. MRX only takes the name when nobody owns it,
//! so an existing notification daemon is never replaced.

use mrx_core::notifications::{NotificationStore, CLOSED_BY_CALL};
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
        id
    }

    fn close_notification(&self, id: u32) {
        self.store.lock().unwrap().close(id, CLOSED_BY_CALL);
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

fn run(store: Arc<Mutex<NotificationStore>>) -> zbus::Result<()> {
    let connection = zbus::blocking::connection::Builder::session()?
        .serve_at(
            PATH,
            Server {
                store: Arc::clone(&store),
            },
        )?
        .build()?;
    connection.request_name_with_flags(NAME, zbus::fdo::RequestNameFlags::DoNotQueue.into())?;
    info!("notification service ready");
    loop {
        thread::sleep(Duration::from_millis(100));
        let closed = {
            let mut store = store.lock().unwrap();
            store.expire(Instant::now());
            store.take_closed()
        };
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

pub fn start(store: Arc<Mutex<NotificationStore>>) {
    if std::env::var("MRX_NOTIFICATIONS").is_ok_and(|value| value == "0") {
        return;
    }
    thread::spawn(move || {
        if let Err(error) = run(store) {
            warn!(%error, "MRX notifications are inactive (no session bus, or another daemon owns the name)");
        }
    });
}
