//! Shared wakeup generation for complete IPC snapshot publication.
//!
//! Producers notify only after finishing a logical mutation. Subscribers may
//! coalesce generations and always rebuild the latest complete snapshot.
use std::sync::{
    atomic::{AtomicU64, Ordering},
    Condvar, Mutex,
};
use std::time::Duration;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SnapshotMetrics {
    pub generation: u64,
    pub snapshot_builds: u64,
    pub snapshot_build_time_us_total: u64,
    pub snapshot_build_time_us_max: u64,
    pub snapshot_serializations: u64,
    pub snapshot_serialization_bytes: u64,
    pub snapshot_serialization_time_us_total: u64,
    pub wait_timeouts: u64,
}

#[derive(Default)]
pub struct SnapshotSignal {
    generation: Mutex<u64>,
    changed: Condvar,
    snapshot_builds: AtomicU64,
    snapshot_build_time_us_total: AtomicU64,
    snapshot_build_time_us_max: AtomicU64,
    snapshot_serializations: AtomicU64,
    snapshot_serialization_bytes: AtomicU64,
    snapshot_serialization_time_us_total: AtomicU64,
    wait_timeouts: AtomicU64,
}

fn duration_micros(duration: Duration) -> u64 {
    duration.as_micros().min(u64::MAX as u128) as u64
}

fn record_max(target: &AtomicU64, value: u64) {
    let mut current = target.load(Ordering::Relaxed);
    while value > current {
        match target.compare_exchange_weak(current, value, Ordering::Relaxed, Ordering::Relaxed) {
            Ok(_) => break,
            Err(observed) => current = observed,
        }
    }
}

impl SnapshotSignal {
    pub fn generation(&self) -> u64 {
        *self.generation.lock().unwrap()
    }

    pub fn notify(&self) {
        let mut generation = self.generation.lock().unwrap();
        *generation = generation.wrapping_add(1);
        self.changed.notify_all();
    }

    pub fn record_snapshot_build(&self, elapsed: Duration) {
        let micros = duration_micros(elapsed);
        self.snapshot_builds.fetch_add(1, Ordering::Relaxed);
        self.snapshot_build_time_us_total
            .fetch_add(micros, Ordering::Relaxed);
        record_max(&self.snapshot_build_time_us_max, micros);
    }

    pub fn record_snapshot_serialization(&self, elapsed: Duration, bytes: usize) {
        self.snapshot_serializations.fetch_add(1, Ordering::Relaxed);
        self.snapshot_serialization_bytes
            .fetch_add(u64::try_from(bytes).unwrap_or(u64::MAX), Ordering::Relaxed);
        self.snapshot_serialization_time_us_total
            .fetch_add(duration_micros(elapsed), Ordering::Relaxed);
    }

    pub fn record_wait_timeout(&self) {
        self.wait_timeouts.fetch_add(1, Ordering::Relaxed);
    }

    pub fn metrics(&self) -> SnapshotMetrics {
        SnapshotMetrics {
            generation: self.generation(),
            snapshot_builds: self.snapshot_builds.load(Ordering::Relaxed),
            snapshot_build_time_us_total: self.snapshot_build_time_us_total.load(Ordering::Relaxed),
            snapshot_build_time_us_max: self.snapshot_build_time_us_max.load(Ordering::Relaxed),
            snapshot_serializations: self.snapshot_serializations.load(Ordering::Relaxed),
            snapshot_serialization_bytes: self.snapshot_serialization_bytes.load(Ordering::Relaxed),
            snapshot_serialization_time_us_total: self
                .snapshot_serialization_time_us_total
                .load(Ordering::Relaxed),
            wait_timeouts: self.wait_timeouts.load(Ordering::Relaxed),
        }
    }

    /// Wait until a producer advances the generation, or until the caller's
    /// bounded peer-disconnect probe interval expires.
    pub fn wait_for_change(&self, observed: u64, timeout: Duration) -> u64 {
        let generation = self.generation.lock().unwrap();
        if *generation != observed {
            return *generation;
        }
        let (generation, _) = self
            .changed
            .wait_timeout_while(generation, timeout, |current| *current == observed)
            .unwrap();
        *generation
    }
}

/// Return whether a subscriber should construct a snapshot. Ordinary 100 ms
/// disconnect-probe timeouts never trigger a rebuild; a generation change or
/// the two-second safety reconciliation does.
pub fn snapshot_rebuild_due(
    has_previous: bool,
    observed_generation: u64,
    current_generation: u64,
    last_safety_check: std::time::Instant,
    now: std::time::Instant,
) -> bool {
    !has_previous
        || current_generation != observed_generation
        || now.duration_since(last_safety_check) >= Duration::from_secs(2)
}

/// Bound snapshot publication during pointer drags to the display frame cadence.
pub fn drag_snapshot_publish_due(
    drag_active: bool,
    last_published: std::time::Instant,
    now: std::time::Instant,
) -> bool {
    drag_active && now.duration_since(last_published) >= Duration::from_millis(16)
}

/// A throttled drag update must still publish after the pointer pauses.
/// The caller invokes this on its bounded event-loop wakeup, so no further
/// MotionNotify event is required to release the pending snapshot.
pub fn drag_snapshot_pending_publish_due(
    drag_active: bool,
    pending: bool,
    last_published: std::time::Instant,
    now: std::time::Instant,
) -> bool {
    pending && drag_snapshot_publish_due(drag_active, last_published, now)
}

/// Bound the event-loop wait by the remaining 16 ms drag publication interval.
pub fn drag_snapshot_wait_timeout(
    last_published: std::time::Instant,
    now: std::time::Instant,
) -> Duration {
    Duration::from_millis(16).saturating_sub(now.saturating_duration_since(last_published))
}

#[cfg(test)]
mod tests {
    use super::SnapshotSignal;
    use std::{sync::Arc, thread, time::Duration};

    #[test]
    fn notification_wakes_waiter_and_advances_generation() {
        let signal = Arc::new(SnapshotSignal::default());
        let observed = signal.generation();
        let producer = Arc::clone(&signal);
        let thread = thread::spawn(move || {
            thread::sleep(Duration::from_millis(10));
            producer.notify();
        });
        let next = signal.wait_for_change(observed, Duration::from_secs(1));
        thread.join().unwrap();
        assert_ne!(next, observed);
    }

    #[test]
    fn notification_before_wait_is_not_lost() {
        let signal = SnapshotSignal::default();
        let observed = signal.generation();
        signal.notify();
        assert_ne!(
            signal.wait_for_change(observed, Duration::from_secs(1)),
            observed
        );
    }

    #[test]
    fn rapid_changes_are_coalesced_to_the_latest_generation() {
        let signal = SnapshotSignal::default();
        let observed = signal.generation();
        signal.notify();
        signal.notify();
        signal.notify();
        assert_eq!(
            signal.wait_for_change(observed, Duration::from_millis(1)),
            observed.wrapping_add(3)
        );
    }

    #[test]
    fn one_change_wakes_multiple_subscribers() {
        use std::sync::Barrier;

        let signal = Arc::new(SnapshotSignal::default());
        let observed = signal.generation();
        let barrier = Arc::new(Barrier::new(3));
        let mut subscribers = Vec::new();
        for _ in 0..2 {
            let signal = Arc::clone(&signal);
            let barrier = Arc::clone(&barrier);
            subscribers.push(thread::spawn(move || {
                barrier.wait();
                signal.wait_for_change(observed, Duration::from_secs(1))
            }));
        }
        barrier.wait();
        signal.notify();
        for subscriber in subscribers {
            assert_ne!(subscriber.join().unwrap(), observed);
        }
    }

    #[test]
    fn metrics_record_builds_serialization_and_wait_timeouts() {
        let signal = SnapshotSignal::default();
        signal.record_snapshot_build(Duration::from_micros(7));
        signal.record_snapshot_build(Duration::from_micros(11));
        signal.record_snapshot_serialization(Duration::from_micros(5), 123);
        signal.record_wait_timeout();
        let metrics = signal.metrics();
        assert_eq!(metrics.snapshot_builds, 2);
        assert_eq!(metrics.snapshot_build_time_us_total, 18);
        assert_eq!(metrics.snapshot_build_time_us_max, 11);
        assert_eq!(metrics.snapshot_serializations, 1);
        assert_eq!(metrics.snapshot_serialization_bytes, 123);
        assert_eq!(metrics.snapshot_serialization_time_us_total, 5);
        assert_eq!(metrics.wait_timeouts, 1);
    }

    #[test]
    fn timeout_preserves_generation() {
        let signal = SnapshotSignal::default();
        let observed = signal.generation();
        assert_eq!(
            signal.wait_for_change(observed, Duration::from_millis(1)),
            observed
        );
    }
    #[test]
    fn idle_subscriber_only_rebuilds_for_two_second_safety_checks() {
        let start = std::time::Instant::now();
        let mut last_safety_check = start;
        let mut builds = 0;
        for tick in 1..=100 {
            let now = start + Duration::from_millis(tick * 100);
            if super::snapshot_rebuild_due(true, 9, 9, last_safety_check, now) {
                builds += 1;
                last_safety_check = now;
            }
        }
        assert_eq!(
            builds, 5,
            "10 seconds idle should cause only five safety builds"
        );
    }

    #[test]
    fn notification_wakes_waiter_and_rebuild_stays_due_until_built() {
        // Regression: the subscriber loop used to store the wake-up generation as
        // "observed", so the following rebuild check saw no change and the update
        // waited for the 2 s safety reconciliation (slow Super-key popups).
        let signal = std::sync::Arc::new(super::SnapshotSignal::default());
        let observed = signal.generation();
        let producer = std::sync::Arc::clone(&signal);
        let started = std::time::Instant::now();
        let handle = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(10));
            producer.notify();
        });
        let woke_at = signal.wait_for_change(observed, Duration::from_millis(500));
        handle.join().unwrap();
        assert_ne!(woke_at, observed, "notify must wake the waiter");
        assert!(
            started.elapsed() < Duration::from_millis(250),
            "wake-up must be prompt, not safety-check paced"
        );
        let now = std::time::Instant::now();
        assert!(
            super::snapshot_rebuild_due(true, observed, signal.generation(), now, now),
            "an unbuilt generation must trigger a rebuild immediately"
        );

        // Extend the regression to cover the subscriber's publication hand-off,
        // not just the wake-up predicate: a new notification must produce the
        // corresponding snapshot before the two-second safety reconciliation.
        let publication_observed = signal.generation();
        let publication_signal = std::sync::Arc::clone(&signal);
        let (published_tx, published_rx) = std::sync::mpsc::channel();
        let publication_started = std::time::Instant::now();
        let publisher = std::thread::spawn(move || {
            let generation =
                publication_signal.wait_for_change(publication_observed, Duration::from_secs(2));
            let now = std::time::Instant::now();
            if super::snapshot_rebuild_due(true, publication_observed, generation, now, now) {
                // Represents delivery of the newly built complete snapshot.
                published_tx.send(generation).unwrap();
            }
        });
        let notifier = std::sync::Arc::clone(&signal);
        let notify_handle = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(10));
            notifier.notify();
        });
        let published_generation = published_rx
            .recv_timeout(Duration::from_millis(500))
            .expect("notification must publish a snapshot in under 500 ms");
        assert_ne!(
            published_generation, publication_observed,
            "the delivered snapshot must contain the notified generation"
        );
        publisher.join().unwrap();
        notify_handle.join().unwrap();
        assert!(
            publication_started.elapsed() < Duration::from_millis(500),
            "snapshot publication must not wait for the two-second safety check"
        );
    }

    #[test]
    fn drag_snapshot_publication_is_limited_to_sixteen_milliseconds() {
        let last = std::time::Instant::now();
        assert!(!super::drag_snapshot_publish_due(
            true,
            last,
            last + Duration::from_millis(15)
        ));
        assert!(super::drag_snapshot_publish_due(
            true,
            last,
            last + Duration::from_millis(16)
        ));
        assert!(!super::drag_snapshot_publish_due(
            false,
            last,
            last + Duration::from_millis(20)
        ));
    }

    #[test]
    fn pending_drag_wait_is_capped_to_the_remaining_frame_interval() {
        let last = std::time::Instant::now();
        assert_eq!(
            super::drag_snapshot_wait_timeout(last, last + Duration::from_millis(11)),
            Duration::from_millis(5)
        );
        assert_eq!(
            super::drag_snapshot_wait_timeout(last, last + Duration::from_millis(16)),
            Duration::ZERO
        );
    }

    #[test]
    fn throttled_drag_update_is_published_after_pointer_pause() {
        let last = std::time::Instant::now();
        // The update was skipped by the 16 ms publication throttle. The
        // event loop wakes after its bounded wait even if no new motion arrives.
        assert!(!super::drag_snapshot_pending_publish_due(
            true,
            true,
            last,
            last + Duration::from_millis(15)
        ));
        assert!(super::drag_snapshot_pending_publish_due(
            true,
            true,
            last,
            last + Duration::from_millis(100)
        ));
        assert!(!super::drag_snapshot_pending_publish_due(
            true,
            false,
            last,
            last + Duration::from_millis(100)
        ));
        assert!(!super::drag_snapshot_pending_publish_due(
            false,
            true,
            last,
            last + Duration::from_millis(100)
        ));
    }
}
