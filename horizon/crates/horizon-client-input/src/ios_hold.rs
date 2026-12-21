//! The iOS app's "hold": the engine starts with the app, but waits for Play before it loads.
//!
//! Today Play on iOS relaunches the app (the launcher is one run, the game another). The in-process
//! Play (docs/IN_PROCESS_PLAY_DESIGN.md, M24 stage 3) keeps one process: `main` always starts the
//! engine, the SwiftUI launcher is presented over winit's window, and the engine's resource loader
//! waits here until the launcher says Play.
//!
//! Pure logic with no game state, so it runs under `cargo test`. **Off by default**: nothing waits
//! unless the shell calls [`arm`] before the engine starts, so every other build and run behaves
//! exactly as before.
//!
//! The shell talks to this through four calls (exported by the iOS bridge crate):
//! [`arm`] before the engine starts, [`play`] when the person presses Play, [`state`] to show what
//! the engine is doing, and [`cancel`] if the app is leaving for good.

use std::sync::{Condvar, Mutex};

/// Where the hold is. Only moves forward: Disarmed (the default) never changes unless armed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    /// Nothing waits: the engine loads at once, as it always has.
    Disarmed,
    /// The engine is up and its loader is waiting for [`play`].
    Waiting,
    /// Play was pressed: the loader runs (or ran).
    Released,
    /// The shell asked the loader to give up (the app is leaving). The loader must not load.
    Cancelled,
}

static STATE: Mutex<State> = Mutex::new(State::Disarmed);
static CHANGED: Condvar = Condvar::new();

fn lock() -> std::sync::MutexGuard<'static, State> {
    // A panic elsewhere must not stop the launcher from starting the game.
    STATE.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Called by the shell before the engine starts. After this the loader waits for [`play`].
/// Calling it again once released or cancelled changes nothing.
pub fn arm() {
    let mut state = lock();
    if *state == State::Disarmed {
        *state = State::Waiting;
    }
}

/// Whether the hold was armed (the engine must not require game files before a window exists).
pub fn armed() -> bool {
    *lock() != State::Disarmed
}

/// The person pressed Play: the loader may start. False when the hold was never armed, or was
/// cancelled (nothing will load).
pub fn play() -> bool {
    let mut state = lock();
    match *state {
        State::Waiting => {
            *state = State::Released;
            CHANGED.notify_all();
            true
        }
        State::Released => true,
        State::Disarmed | State::Cancelled => false,
    }
}

/// The app is leaving: a waiting loader returns without loading.
pub fn cancel() {
    let mut state = lock();
    if *state == State::Waiting {
        *state = State::Cancelled;
        CHANGED.notify_all();
    }
}

static FAILURE: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);

/// Records why the game could not start (the first reason only) and returns whether it was the first. The loading
/// screen then stays up and shows it: on iOS nothing ends the app when the event loop is asked to exit, so a failed
/// start used to leave the last frame frozen on the screen with no word of why.
pub fn note_failure(reason: String) -> bool {
    let mut slot = FAILURE.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    if slot.is_some() {
        return false;
    }
    *slot = Some(reason);
    true
}

static STARTED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
static FAILURE_TAKEN: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// A load begins (the loader was just spawned): the start is not done and no failure of an earlier one stands.
pub fn begin_start() {
    STARTED.store(false, std::sync::atomic::Ordering::Relaxed);
    FAILURE_TAKEN.store(false, std::sync::atomic::Ordering::Relaxed);
    *FAILURE.lock().unwrap_or_else(std::sync::PoisonError::into_inner) = None;
}

/// The game was built and became the application: a start watchdog can stand down.
pub fn note_started() {
    STARTED.store(true, std::sync::atomic::Ordering::Relaxed);
}

/// Whether [`note_started`] was called since [`begin_start`].
pub fn started() -> bool {
    STARTED.load(std::sync::atomic::Ordering::Relaxed)
}

/// The failure for the shell's alert: the reason once, then nothing (the loading screen still draws it).
pub fn take_failure() -> Option<String> {
    let reason = failure()?;
    (!FAILURE_TAKEN.swap(true, std::sync::atomic::Ordering::Relaxed)).then_some(reason)
}

/// The reason [`note_failure`] recorded, if the start failed.
pub fn failure() -> Option<String> {
    FAILURE.lock().unwrap_or_else(std::sync::PoisonError::into_inner).clone()
}

static LOOP_TICKS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

/// The loading screen's loop counts each turn here, so a watchdog on another thread can say whether the main
/// thread is still turning while a load seems stuck.
pub fn note_loop_turn() {
    LOOP_TICKS.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
}

/// How many turns [`note_loop_turn`] counted.
pub fn loop_turns() -> u64 {
    LOOP_TICKS.load(std::sync::atomic::Ordering::Relaxed)
}

static THERMAL: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(-1);

/// The shell tells the engine how hot the phone is (`ProcessInfo.thermalState`: 0 nominal, 1 fair, 2 serious,
/// 3 critical) every few seconds. Safe Mode reads it to step quality down before iOS slows the phone.
pub fn set_thermal_state(state: i32) {
    THERMAL.store(state, std::sync::atomic::Ordering::Relaxed);
}

/// The last number [`set_thermal_state`] was given, or `None` while the shell has told nothing (or something unknown).
pub fn thermal_state() -> Option<i32> {
    let v = THERMAL.load(std::sync::atomic::Ordering::Relaxed);
    (0..=3).contains(&v).then_some(v)
}

/// The current state, for the shell's display.
pub fn state() -> State {
    *lock()
}

/// For the loader thread, first thing it does: blocks until Play, and says whether to go on.
/// Returns at once with `true` when nothing is armed.
pub fn wait_for_play() -> bool {
    let mut state = lock();
    loop {
        match *state {
            State::Disarmed | State::Released => return true,
            State::Cancelled => return false,
            State::Waiting => {
                state = CHANGED
                    .wait(state)
                    .unwrap_or_else(|poisoned| poisoned.into_inner());
            }
        }
    }
}

// ---- Orientation (the launcher is portrait, the game is landscape) ----
//
// The engine's window used to be created landscape-only, which made an app that waits for Play start in
// landscape and turn to portrait under the launcher (a visible swap, with the engine's boot screen in it).
// While the hold waits, the window is created portrait-capable instead; once Play releases the hold it is
// switched to landscape, once. Unarmed (every other build and run) neither function changes anything.

static LANDSCAPE_SWITCHED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Whether a window created now should be portrait (the hold is armed and Play has not been pressed).
pub fn window_starts_portrait() -> bool {
    *lock() == State::Waiting
}

/// For the engine loop, every turn while loading: true exactly once, on the first turn after Play released the
/// hold, meaning "switch the window to landscape now". False when never armed, still waiting, or cancelled.
pub fn take_landscape_switch() -> bool {
    use std::sync::atomic::Ordering::SeqCst;
    *lock() == State::Released && !LANDSCAPE_SWITCHED.swap(true, SeqCst)
}

// ---- Quit Game back to the launcher (M24 stage 3, step 2; the shell calls `allow_quit_to_launcher` when Play without closing is on) ----
//
// Same rule as the hold: off unless the shell turns it on, so every build behaves as before. When it is on,
// Quit Game asks [`request_quit`] first; a `true` answer means "the shell will take the engine back to Idle,
// do not end the process", `false` means "end the process as always".

static QUIT_ALLOWED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
static QUIT_REQUESTED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// The shell says Quit Game may return to the launcher instead of ending the process.
/// Only meaningful once the hold is armed; without it [`request_quit`] still answers `false`.
pub fn allow_quit_to_launcher() {
    QUIT_ALLOWED.store(true, std::sync::atomic::Ordering::SeqCst);
}

/// Quit Game was chosen. `true`: the request is recorded and the process must NOT end (the engine loop turns it
/// into Idle through [`take_quit_request`]). `false`: not allowed, end the process as before.
pub fn request_quit() -> bool {
    use std::sync::atomic::Ordering::SeqCst;
    if !armed() || !QUIT_ALLOWED.load(SeqCst) {
        return false;
    }
    QUIT_REQUESTED.store(true, SeqCst);
    true
}

/// For the engine loop, once per turn: whether a quit was requested since the last call (and clears it).
pub fn take_quit_request() -> bool {
    QUIT_REQUESTED.swap(false, std::sync::atomic::Ordering::SeqCst)
}

/// The engine is back to Idle: the hold waits for Play again, so the next Play loads a fresh game.
/// A cancelled hold stays cancelled.
pub fn rearm_after_quit() {
    let mut state = lock();
    if *state == State::Released {
        *state = State::Waiting;
    }
}

/// What the shell registers to be told the engine went Idle (the launcher must be shown again). Set once by the
/// iOS bridge before the engine starts; never set, nobody is told.
static IDLE_NOTIFIER: Mutex<Option<fn()>> = Mutex::new(None);

/// The shell's way of hearing that Quit Game took the engine back to Idle.
pub fn set_idle_notifier(notify: fn()) {
    *IDLE_NOTIFIER.lock().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(notify);
}

/// The engine dropped its game and window and is waiting for the next Play: re-arm the hold and tell the shell.
/// Returns whether the hold went back to waiting (false when it was cancelled, so the app is leaving).
pub fn enter_idle() -> bool {
    rearm_after_quit();
    let waiting = *lock() == State::Waiting;
    if waiting {
        let notify = *IDLE_NOTIFIER.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(notify) = notify {
            notify();
        }
    }
    waiting
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;
    use std::time::Duration;

    /// The state is process-wide, so the tests run one after another through this lock.
    static SERIAL: Mutex<()> = Mutex::new(());

    fn reset() {
        *lock() = State::Disarmed;
    }

    #[test]
    fn orientation_follows_the_hold() {
        let _serial = SERIAL.lock().unwrap_or_else(|p| p.into_inner());
        reset();
        LANDSCAPE_SWITCHED.store(false, std::sync::atomic::Ordering::SeqCst);
        // Never armed: landscape as always, and no switch is ever asked for.
        assert!(!window_starts_portrait());
        assert!(!take_landscape_switch());
        arm();
        assert!(window_starts_portrait());
        assert!(!take_landscape_switch(), "still waiting for Play");
        assert!(play());
        assert!(!window_starts_portrait());
        assert!(take_landscape_switch(), "the first turn after Play");
        assert!(!take_landscape_switch(), "only once");
        reset();
    }

    #[test]
    fn disarmed_never_waits() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        assert!(!armed());
        assert!(wait_for_play(), "a disarmed hold lets the loader go at once");
        assert!(!play(), "nothing was waiting");
        assert_eq!(state(), State::Disarmed);
    }

    #[test]
    fn loader_waits_until_play() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        arm();
        assert!(armed());
        assert_eq!(state(), State::Waiting);
        let (sender, receiver) = mpsc::channel();
        let loader = std::thread::spawn(move || {
            let go = wait_for_play();
            sender.send(go).unwrap();
        });
        assert!(
            receiver.recv_timeout(Duration::from_millis(150)).is_err(),
            "the loader must still be waiting"
        );
        assert!(play());
        assert_eq!(receiver.recv_timeout(Duration::from_secs(5)), Ok(true));
        loader.join().unwrap();
        assert_eq!(state(), State::Released);
    }

    #[test]
    fn cancel_frees_a_waiting_loader_without_loading() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        arm();
        let (sender, receiver) = mpsc::channel();
        let loader = std::thread::spawn(move || sender.send(wait_for_play()).unwrap());
        assert!(receiver.recv_timeout(Duration::from_millis(100)).is_err());
        cancel();
        assert_eq!(receiver.recv_timeout(Duration::from_secs(5)), Ok(false));
        loader.join().unwrap();
        assert!(!play(), "a cancelled hold cannot be released");
    }

    #[test]
    fn arming_twice_or_after_release_changes_nothing() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        arm();
        arm();
        assert_eq!(state(), State::Waiting);
        assert!(play());
        arm();
        assert_eq!(state(), State::Released);
        assert!(play(), "pressing Play twice is harmless");
        cancel();
        assert_eq!(state(), State::Released, "a started game is not cancelled");
    }

    #[test]
    fn quit_is_refused_unless_armed_and_allowed() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        QUIT_ALLOWED.store(false, std::sync::atomic::Ordering::SeqCst);
        QUIT_REQUESTED.store(false, std::sync::atomic::Ordering::SeqCst);
        assert!(!request_quit(), "disarmed: the process ends as always");
        arm();
        assert!(!request_quit(), "armed but not allowed: the process ends as always");
        assert!(!take_quit_request());
        allow_quit_to_launcher();
        assert!(request_quit());
        assert!(take_quit_request());
        assert!(!take_quit_request(), "taking it clears it");
        QUIT_ALLOWED.store(false, std::sync::atomic::Ordering::SeqCst);
    }

    #[test]
    fn going_idle_rearms_and_tells_the_shell_once() {
        use std::sync::atomic::{AtomicU32, Ordering::SeqCst};
        static TOLD: AtomicU32 = AtomicU32::new(0);
        let _serial = SERIAL.lock().unwrap_or_else(|p| p.into_inner());
        reset();
        TOLD.store(0, SeqCst);
        set_idle_notifier(|| {
            TOLD.fetch_add(1, SeqCst);
        });
        arm();
        assert!(play());
        assert!(enter_idle());
        assert_eq!(state(), State::Waiting);
        assert_eq!(TOLD.load(SeqCst), 1);
        // The next Play releases it again, and a second quit goes idle again.
        assert!(play());
        assert!(enter_idle());
        assert_eq!(TOLD.load(SeqCst), 2);
        // A cancelled hold is not re-armed and the shell is not told.
        reset();
        arm();
        cancel();
        assert!(!enter_idle());
        assert_eq!(TOLD.load(SeqCst), 2);
        reset();
    }

    #[test]
    fn after_a_quit_the_next_play_loads_again() {
        let _serial = SERIAL.lock().unwrap();
        reset();
        arm();
        assert!(play());
        rearm_after_quit();
        assert_eq!(state(), State::Waiting);
        let (sender, receiver) = mpsc::channel();
        let loader = std::thread::spawn(move || sender.send(wait_for_play()).unwrap());
        assert!(receiver.recv_timeout(Duration::from_millis(100)).is_err(), "must wait for the second Play");
        assert!(play());
        assert_eq!(receiver.recv_timeout(Duration::from_secs(5)), Ok(true));
        loader.join().unwrap();
        // A cancelled hold is not re-armed.
        cancel();
        reset();
        arm();
        cancel();
        rearm_after_quit();
        assert_eq!(state(), State::Cancelled);
    }
}
