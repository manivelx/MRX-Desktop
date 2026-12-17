//! Shared wakeup generation for complete IPC snapshot publication.
//!
//! Producers notify only after finishing a logical mutation. Subscribers may
//! coalesce generations and always rebuild the latest complete snapshot.
use std::sync::{Condvar, Mutex};
use std::time::Duration;

#[derive(Default)]
pub struct SnapshotSignal {
    generation: Mutex<u64>,
    changed: Condvar,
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
    fn timeout_preserves_generation() {
        let signal = SnapshotSignal::default();
        let observed = signal.generation();
        assert_eq!(
            signal.wait_for_change(observed, Duration::from_millis(1)),
            observed
        );
    }
}
