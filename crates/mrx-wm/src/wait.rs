//! Sleep until a descriptor is readable, instead of polling on a timer.
use std::{
    io::{Read, Write},
    os::{fd::RawFd, unix::net::UnixStream},
    time::Duration,
};

/// Block until one of `fds` is readable or `timeout` passes (`None` waits for ever).
pub fn readable(fds: &[RawFd], timeout: Option<Duration>) {
    let mut set: Vec<libc::pollfd> = fds
        .iter()
        .map(|fd| libc::pollfd {
            fd: *fd,
            events: libc::POLLIN,
            revents: 0,
        })
        .collect();
    let millis = timeout.map_or(-1, |t| t.as_micros().div_ceil(1000).min(60_000) as i32);
    // SAFETY: `set` is a live, correctly sized array for the length passed.
    unsafe { libc::poll(set.as_mut_ptr(), set.len() as libc::nfds_t, millis) };
}

/// Wakes a thread that sleeps in [`readable`].
pub struct Waker(UnixStream);
pub struct Wakeup(UnixStream);

pub fn pair() -> std::io::Result<(Waker, Wakeup)> {
    let (tx, rx) = UnixStream::pair()?;
    tx.set_nonblocking(true)?;
    rx.set_nonblocking(true)?;
    Ok((Waker(tx), Wakeup(rx)))
}

impl Waker {
    pub fn wake(&self) {
        // A full buffer already guarantees a pending wakeup.
        let _ = (&self.0).write(&[1]);
    }
}

impl Wakeup {
    pub fn fd(&self) -> RawFd {
        std::os::fd::AsRawFd::as_raw_fd(&self.0)
    }
    pub fn drain(&self) {
        let mut buffer = [0u8; 64];
        while matches!((&self.0).read(&mut buffer), Ok(n) if n > 0) {}
    }
}

static GLOBAL: std::sync::OnceLock<Waker> = std::sync::OnceLock::new();

/// Register the waker the main loop sleeps on.
pub fn install(waker: Waker) {
    let _ = GLOBAL.set(waker);
}

/// Wake the main loop (called after queueing an action for it).
pub fn wake() {
    if let Some(waker) = GLOBAL.get() {
        waker.wake();
    }
}
