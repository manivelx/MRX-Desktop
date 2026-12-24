//! org.freedesktop.Notifications. MRX only takes the name when nobody owns it,
//! so an existing notification daemon is never replaced.

use crate::notify_image::{self, RawImage, Sources};
use crate::publication::SnapshotSignal;
use mrx_core::notifications::{NotificationStore, CLOSED_BY_CALL};
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{
        mpsc::{self, Sender},
        Arc, Mutex, OnceLock,
    },
    thread,
    time::{Duration, Instant},
};
use tracing::{info, warn};
use zbus::zvariant::{OwnedValue, Value};

/// How long a closed notification's picture copy stays, so the shell has certainly loaded it.
const IMAGE_GRACE: Duration = Duration::from_secs(5);

/// The service thread sleeps until it is woken or something falls due.
static WAKE: OnceLock<Sender<()>> = OnceLock::new();

/// Call after closing or invoking a notification, or adding one.
pub fn wake() {
    if let Some(sender) = WAKE.get() {
        let _ = sender.send(());
    }
}

const NAME: &str = "org.freedesktop.Notifications";
const PATH: &str = "/org/freedesktop/Notifications";

struct Server {
    store: Arc<Mutex<NotificationStore>>,
    signal: Arc<SnapshotSignal>,
    /// Where picture copies are kept (tmpfs); none when there is no runtime directory.
    image_dir: Option<PathBuf>,
}

/// A text hint under any of `names`.
fn hint_text(hints: &HashMap<String, OwnedValue>, names: &[&str]) -> Option<String> {
    let value = names.iter().find_map(|name| hints.get(*name))?;
    String::try_from(value.try_clone().ok()?)
        .ok()
        .filter(|text| !text.is_empty())
}

/// The `image-data` hint, `(iiibiiay)`, converted now; `None` when the sender gave none.
fn hint_image_data(hints: &HashMap<String, OwnedValue>) -> Option<Result<Vec<u8>, String>> {
    let value = ["image-data", "image_data", "icon_data"]
        .iter()
        .find_map(|name| hints.get(*name))?;
    Some(parse_image_data(value))
}

fn parse_image_data(value: &OwnedValue) -> Result<Vec<u8>, String> {
    let value = Value::from(value.try_clone().map_err(|error| error.to_string())?);
    let Value::Structure(structure) = value else {
        return Err("image-data is not a structure".into());
    };
    let fields = structure.fields();
    if fields.len() != 7 {
        return Err(format!("image-data has {} fields, not 7", fields.len()));
    }
    let int = |index: usize| match &fields[index] {
        Value::I32(number) => Ok(*number),
        _ => Err(format!("image-data field {index} is not an integer")),
    };
    let has_alpha = match &fields[3] {
        Value::Bool(flag) => *flag,
        _ => return Err("image-data field 3 is not a boolean".into()),
    };
    let data: Vec<u8> = match &fields[6] {
        Value::Array(array) => array
            .iter()
            .map(|item| match item {
                Value::U8(byte) => Ok(*byte),
                _ => Err("image-data bytes are not bytes".to_string()),
            })
            .collect::<Result<_, _>>()?,
        _ => return Err("image-data field 6 is not a byte array".into()),
    };
    notify_image::encode_raw(&RawImage {
        width: int(0)?,
        height: int(1)?,
        rowstride: int(2)?,
        has_alpha,
        bits_per_sample: int(4)?,
        channels: int(5)?,
        data: &data,
    })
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
        // Everything about the picture is read here, before returning: the sender's temporary
        // file may be gone a moment later.
        let image_path = hint_text(&hints, &["image-path", "image_path"]);
        let desktop_entry = hint_text(&hints, &["desktop-entry"])
            .map(|name| name.trim_end_matches(".desktop").to_string())
            .unwrap_or_default();
        let resolved = notify_image::resolve(Sources {
            image_data: hint_image_data(&hints),
            image_path: image_path.as_deref(),
            app_icon: &app_icon,
        });
        for problem in &resolved.problems {
            warn!(app = %app_name, reason = %problem, "notification picture not used");
        }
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
        let image = match (&self.image_dir, resolved.image) {
            (Some(dir), Some(bytes)) => match notify_image::store(dir, id, &bytes) {
                Ok(path) => path.to_string_lossy().into_owned(),
                Err(reason) => {
                    warn!(app = %app_name, %reason, "notification picture not kept");
                    String::new()
                }
            },
            (Some(dir), None) => {
                // A replacement without a picture must not keep the old one.
                notify_image::remove(dir, id);
                String::new()
            }
            _ => String::new(),
        };
        store.set_extras(id, &resolved.icon_name, actions);
        store.set_sources(id, &desktop_entry, &image);
        drop(store);
        wake();
        self.signal.notify();
        id
    }

    fn close_notification(&self, id: u32) {
        if self.store.lock().unwrap().close(id, CLOSED_BY_CALL) {
            self.signal.notify();
            wake();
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

fn run(store: Arc<Mutex<NotificationStore>>, signal: Arc<SnapshotSignal>) -> zbus::Result<()> {
    let image_dir =
        notify_image::image_dir().and_then(|dir| match notify_image::prepare_dir(&dir) {
            Ok(()) => Some(dir),
            Err(error) => {
                warn!(%error, "notification pictures are off (no runtime directory)");
                None
            }
        });
    let connection = zbus::blocking::connection::Builder::session()?
        .serve_at(
            PATH,
            Server {
                store: Arc::clone(&store),
                signal: Arc::clone(&signal),
                image_dir: image_dir.clone(),
            },
        )?
        .build()?;
    connection.request_name_with_flags(NAME, zbus::fdo::RequestNameFlags::DoNotQueue.into())?;
    info!("notification service ready");
    let mut finished: Vec<(u32, Instant)> = Vec::new();
    let (sender, woken) = mpsc::channel();
    let _ = WAKE.set(sender);
    loop {
        // Anything that arrived before the channel existed is in the deadline below.
        let due = store
            .lock()
            .unwrap()
            .next_deadline()
            .into_iter()
            .chain(finished.iter().map(|(_, since)| *since + IMAGE_GRACE))
            .min();
        match due {
            Some(due) => {
                let _ = woken.recv_timeout(due.saturating_duration_since(Instant::now()));
            }
            None => {
                let _ = woken.recv();
            }
        }
        while woken.try_recv().is_ok() {}
        let closed = expire_notifications(&store, &signal, Instant::now());
        if let Some(dir) = &image_dir {
            finished.extend(closed.iter().map(|(id, _)| (*id, Instant::now())));
            finished.retain(|(id, since)| {
                if since.elapsed() < IMAGE_GRACE {
                    return true;
                }
                // The id may have been reused by a new notification meanwhile.
                if !store.lock().unwrap().list().iter().any(|n| n.id == *id) {
                    notify_image::remove(dir, *id);
                }
                false
            });
        }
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
    use super::{expire_notifications, hint_image_data, hint_text, present_as, SnapshotSignal};
    use mrx_core::notifications::{NotificationStore, CLOSED_EXPIRED};
    use std::{
        collections::HashMap,
        sync::{Arc, Mutex},
        time::{Duration, Instant},
    };
    use zbus::zvariant::OwnedValue;

    fn hints_with(name: &str, value: zbus::zvariant::Value<'_>) -> HashMap<String, OwnedValue> {
        HashMap::from([(name.to_string(), OwnedValue::try_from(value).unwrap())])
    }

    #[test]
    fn image_data_hint_is_read_like_a_client_sends_it() {
        use zbus::zvariant::{StructureBuilder, Value};
        // (iiibiiay): 2x1, rowstride 8, RGB, 8 bits, 3 channels, padded row.
        let structure = StructureBuilder::new()
            .add_field(2i32)
            .add_field(1i32)
            .add_field(8i32)
            .add_field(false)
            .add_field(8i32)
            .add_field(3i32)
            .add_field(vec![10u8, 20, 30, 40, 50, 60, 0, 0])
            .build()
            .unwrap();
        let hints = hints_with("image-data", Value::Structure(structure));
        let raw = hint_image_data(&hints).expect("hint present").unwrap();
        assert_eq!(&raw[..8], crate::notify_image::RAW_MAGIC);
        assert_eq!(&raw[16..], &[10, 20, 30, 255, 40, 50, 60, 255]);
        // The older spelling is accepted too; a wrong shape is refused with a reason.
        let wrong = hints_with("image_data", Value::from(5i32));
        assert!(hint_image_data(&wrong).unwrap().is_err());
        assert!(hint_image_data(&HashMap::new()).is_none());
    }

    #[test]
    fn text_hints_accept_either_spelling_and_skip_empty_ones() {
        let hints = hints_with("image_path", zbus::zvariant::Value::from("/tmp/a.png"));
        assert_eq!(
            hint_text(&hints, &["image-path", "image_path"]).as_deref(),
            Some("/tmp/a.png")
        );
        let empty = hints_with("desktop-entry", zbus::zvariant::Value::from(""));
        assert_eq!(hint_text(&empty, &["desktop-entry"]), None);
    }

    #[test]
    fn notification_expiry_wakes_snapshot_subscribers() {
        let store = Arc::new(Mutex::new(NotificationStore::default()));
        let signal = SnapshotSignal::default();
        let now = Instant::now();
        let id = store
            .lock()
            .unwrap()
            .notify(0, "app", "short", "", 1, 10, now);
        let before = signal.generation();

        let closed = expire_notifications(&store, &signal, now + Duration::from_millis(20));

        assert_eq!(closed, vec![(id, CLOSED_EXPIRED)]);
        assert!(store.lock().unwrap().list().is_empty());
        assert_ne!(signal.generation(), before);
    }

    #[test]
    fn non_expired_notification_does_not_wake_subscribers() {
        let store = Arc::new(Mutex::new(NotificationStore::default()));
        let signal = SnapshotSignal::default();
        let now = Instant::now();
        store
            .lock()
            .unwrap()
            .notify(0, "app", "later", "", 1, 1000, now);
        let before = signal.generation();

        let closed = super::expire_notifications(&store, &signal, now + Duration::from_millis(10));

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
