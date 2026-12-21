//! The iOS app's way into Horizon.
//!
//! winit's `EventLoop::run_app` calls `UIApplicationMain` itself on iOS, so the Xcode project
//! declares no app delegate: its `main` calls [`horizon_ios_main`] with the process's own
//! `argc` and `argv`, and this hands them to the same startup every desktop build runs
//! (`horizon_client::entry`, which reads `std::env::args()`).
//!
//! The global allocator is the engine library's (`horizon-client`'s `lib.rs`), so nothing here sets one.
//!
//! The entry is `horizon_game::main` less its two desktop steps: the 136 MiB main-thread stack check
//! (`horizon_guest_stack::prepare_main`, which only the mod guests need and which an iPhone's 1 MB
//! main thread can never pass) and the launcher's native-mod compile child. Everything else is the
//! same calls in the same order, so the iOS game starts as the desktop one does.

// The one `unsafe` this crate needs is the exported symbol's attribute.
#![allow(unsafe_code)]

/// Identifies the program as a Horizon game (`horizon_game::GAME_IDENTITY`). `horizon_ios_main`
/// reads it so the linker keeps it.
static GAME_IDENTITY: [u8; horizon_game::GAME_IDENTITY.len()] = horizon_game::GAME_IDENTITY;

/// Starts the game and does not return until it ends (winit's `run_app` never returns on iOS).
///
/// `argc` and `argv` are the ones `main` received; Rust's `std::env::args()` reads the same
/// process arguments, so nothing needs to be passed through.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_main() {
    std::hint::black_box(&GAME_IDENTITY);
    let _ = horizon_client::gfx::BREADCRUMB.set(breadcrumb);
    // Quit Game under in-process Play tells the shell here once the engine is Idle (a no-op until the shell allows it).
    horizon_client::ios_hold::set_idle_notifier(idle_notifier);
    horizon_game::give_menu_look();
    let startup = horizon_client::entry::prepare();
    horizon_mod_host::main_with(Vec::new(), &[], &[], startup);
}

/// Play without closing the app (docs/IN_PROCESS_PLAY_DESIGN.md, M24 stage 3): call this before
/// [`horizon_ios_main`], on the same thread. The engine then starts as usual, shows its window, and
/// its resource loader waits until [`horizon_ios_play`]. Never called, nothing changes.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_arm_hold() {
    horizon_client::ios_hold::arm();
}

/// The person pressed Play. Returns true when the engine was waiting (or already started), false
/// when the hold was never armed or the app is leaving. Safe to call from any thread.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_play() -> bool {
    horizon_client::ios_hold::play()
}

/// The app is leaving for good: a waiting loader returns without loading. Safe from any thread.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_cancel_hold() {
    horizon_client::ios_hold::cancel();
}

/// Where the hold is: 0 not armed, 1 waiting for Play, 2 released (Play was pressed), 3 cancelled.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_hold_state() -> i32 {
    use horizon_client::ios_hold::State;
    match horizon_client::ios_hold::state() {
        State::Disarmed => 0,
        State::Waiting => 1,
        State::Released => 2,
        State::Cancelled => 3,
    }
}

/// The reason the game could not start, once: UTF-8 written to `out` (at most `cap - 1` bytes) and a NUL after it; false
/// when the start did not fail or the reason was already taken. The shell shows it in an alert, because the engine's own
/// window may have nothing left to draw it on. Safe to call from any thread, at any time.
///
/// # Safety
/// `out` must be null or point to room for `cap` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn horizon_ios_take_failure(out: *mut u8, cap: usize) -> bool {
    if out.is_null() || cap == 0 {
        return false;
    }
    let Some(reason) = horizon_client::ios_hold::take_failure() else {
        return false;
    };
    let mut n = reason.len().min(cap - 1);
    while !reason.is_char_boundary(n) {
        n -= 1;
    }
    // SAFETY: the caller promised room for `cap` bytes and n < cap.
    unsafe {
        out.copy_from_nonoverlapping(reason.as_ptr(), n);
        *out.add(n) = 0;
    }
    true
}

/// The shell's session log reads the engine's frame times since its last call: five `u64` written to `out`, in this
/// order: frames rendered, the sum of their durations in nanoseconds, the longest one in nanoseconds, how many ran
/// over 16.7 ms and how many over 33.4 ms (`horizon_client_input::frame_probe`). The counters start again from zero.
/// Does nothing when `out` is null. Safe to call from any thread, at any time (before the engine starts it reads zeros).
///
/// # Safety
/// `out` must be null or point to room for five `u64`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn horizon_ios_take_frame_window(out: *mut u64) {
    if out.is_null() {
        return;
    }
    let w = horizon_client::frame_probe::take();
    // SAFETY: the caller promised room for five u64.
    unsafe { out.copy_from_nonoverlapping([w.frames, w.sum_ns, w.max_ns, w.over_60, w.over_30].as_ptr(), 5) };
}

/// The shell reports the phone's thermal state (`ProcessInfo.thermalState`: 0 nominal to 3 critical), so Safe Mode
/// can step quality down on heat. Safe to call at any time and from any thread.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_set_thermal_state(state: i32) {
    horizon_client::ios_hold::set_thermal_state(state);
}

/// The shell allows Quit Game to go back to the launcher instead of ending the process. Call it with
/// [`horizon_ios_arm_hold`], before [`horizon_ios_main`]; never called, Quit Game ends the process as always.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_allow_quit() {
    horizon_client::ios_hold::allow_quit_to_launcher();
}

unsafe extern "C" {
    /// The shell's launcher cover (`platform/ios/App/EngineOverlay.m`): the engine went Idle after Quit Game, show
    /// the launcher again. Called on the main thread; the shell hops to its own queue before touching UIKit.
    fn horizon_ios_engine_idle();
}

/// What `ios_hold::enter_idle` calls.
fn idle_notifier() {
    // SAFETY: the shell's function takes no arguments and only schedules work on the main queue.
    unsafe { horizon_ios_engine_idle() };
}

/// A game controller connected, read by the shell with Apple's GameController framework (`GameController.m`). `family`:
/// 0 Xbox, 1 PlayStation, 2 Nintendo, anything else a controller of no known maker. `name` is a C string, or null.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_pad_connect(family: i32, name: *const std::ffi::c_char) {
    let name = if name.is_null() {
        String::new()
    } else {
        // SAFETY: the shell passes a NUL-terminated string that lives until this returns; it is copied here.
        unsafe { std::ffi::CStr::from_ptr(name) }.to_string_lossy().into_owned()
    };
    horizon_client::ios_pad::connect(horizon_client::ios_pad::Family::from_code(family), &name);
}

/// The controller went away.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_pad_disconnect() {
    horizon_client::ios_pad::disconnect();
}

/// The controller's inputs now: `buttons` is the engine's bit set (South is bit 0 ... DPadRight bit 15), sticks have right and
/// up positive, triggers run 0..1.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_pad_update(buttons: u32, lx: f32, ly: f32, rx: f32, ry: f32, lt: f32, rt: f32) {
    horizon_client::ios_pad::update(buttons, [lx, ly], [rx, ry], [lt, rt]);
}

/// The next vibration step the engine asked for: true and the motor strengths (0..1) and length in milliseconds, or false.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_pad_next_rumble(strong: *mut f32, weak: *mut f32, millis: *mut u32) -> bool {
    let Some(step) = horizon_client::ios_pad::next_rumble() else {
        return false;
    };
    // SAFETY: the shell passes three valid, writable addresses (or null, which is skipped).
    unsafe {
        if !strong.is_null() {
            *strong = step.strong;
        }
        if !weak.is_null() {
            *weak = step.weak;
        }
        if !millis.is_null() {
            *millis = step.millis;
        }
    }
    true
}

unsafe extern "C" {
    /// The shell's crash reporter (`platform/ios/App/CrashReporter.m`): remembers the step and
    /// writes it to crash.txt, so a crash report says how far the game got.
    fn horizon_ios_breadcrumb(step: *const std::ffi::c_char);
}

/// The step the game has reached, handed to the shell.
fn breadcrumb(step: &str) {
    if let Ok(step) = std::ffi::CString::new(step) {
        // SAFETY: the shell copies the text before it returns, and `step` lives until then.
        unsafe { horizon_ios_breadcrumb(step.as_ptr()) };
    }
}

/// research-lock.json as this build pins it: the preparer reads it from its `root`, and an app has no checkout, so the
/// bridge writes it there before it assembles.
const RESEARCH_LOCK: &str = include_str!("../../../research-lock.json");

/// Set by [`horizon_ios_assemble_cancel`]; [`horizon_ios_assemble`] clears it when it starts.
static ASSEMBLE_CANCEL: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Stops a running [`horizon_ios_assemble`] at its next step; the folder is then left unprepared. Safe from any thread.
#[unsafe(no_mangle)]
pub extern "C" fn horizon_ios_assemble_cancel() {
    ASSEMBLE_CANCEL.store(true, std::sync::atomic::Ordering::SeqCst);
}

/// A NUL-terminated UTF-8 argument as a path; None when it is null or not UTF-8.
///
/// # Safety
/// `text` must be null or a valid NUL-terminated string.
unsafe fn c_path(text: *const std::ffi::c_char) -> Option<std::path::PathBuf> {
    if text.is_null() {
        return None;
    }
    // SAFETY: the caller promised a valid NUL-terminated string.
    unsafe { std::ffi::CStr::from_ptr(text) }.to_str().ok().map(std::path::PathBuf::from)
}

/// UTF-8 `text` written to `out` (at most `cap - 1` bytes) and a NUL after it. Does nothing when `out` is null or `cap` is 0.
///
/// # Safety
/// `out` must be null or point to room for `cap` bytes.
unsafe fn write_c_string(text: &str, out: *mut u8, cap: usize) {
    if out.is_null() || cap == 0 {
        return;
    }
    let mut n = text.len().min(cap - 1);
    while !text.is_char_boundary(n) {
        n -= 1;
    }
    // SAFETY: the caller promised room for `cap` bytes and n < cap.
    unsafe {
        out.copy_from_nonoverlapping(text.as_ptr(), n);
        *out.add(n) = 0;
    }
}

/// Prepares the game folder with no Java: `horizon-prepare`'s `assemble` over the jars the downloader put in `game_dir`
/// (launcher layout, the server jar at `versions/<v>/<v>-server.jar`) and the tables pack at `tables`, writing the result
/// to `output`. `root` is a writable folder for the working files (this writes research-lock.json into it). `free_bytes`
/// is the free space where `output` goes, 0 when unknown. `progress` (may be null) gets the fraction done and either an
/// empty string or a line of text; it runs on the calling thread. Blocks until done: call it from a background thread.
/// Returns false on any failure, with the reason (UTF-8, NUL-terminated) in `error`; a stop reads "Stopped". Nothing
/// unwinds out of it. See docs/superpowers/specs/2026-12-15-prepare-on-phone-design.md.
///
/// # Safety
/// The string arguments must be null or NUL-terminated; `error` must be null or point to room for `error_cap` bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn horizon_ios_assemble(
    root: *const std::ffi::c_char,
    tables: *const std::ffi::c_char,
    game_dir: *const std::ffi::c_char,
    output: *const std::ffi::c_char,
    free_bytes: u64,
    progress: Option<extern "C" fn(f32, *const std::ffi::c_char)>,
    error: *mut u8,
    error_cap: usize,
) -> bool {
    // SAFETY: forwarded from this function's own contract.
    let paths = unsafe { (c_path(root), c_path(tables), c_path(game_dir), c_path(output)) };
    let outcome = std::panic::catch_unwind(|| {
        let (Some(root), Some(tables), Some(game_dir), Some(output)) = paths else {
            return Err("The preparation was given a path it cannot read".to_string());
        };
        ASSEMBLE_CANCEL.store(false, std::sync::atomic::Ordering::SeqCst);
        std::fs::create_dir_all(&root).map_err(|e| format!("{}: {e}", root.display()))?;
        let lock = root.join("research-lock.json");
        if std::fs::read_to_string(&lock).ok().as_deref() != Some(RESEARCH_LOCK) {
            std::fs::write(&lock, RESEARCH_LOCK).map_err(|e| format!("{}: {e}", lock.display()))?;
        }
        let last = std::cell::Cell::new(0.0f32);
        let tell = |fraction: f32, line: &str| {
            if let Some(report) = progress {
                if let Ok(line) = std::ffi::CString::new(line.replace('\0', "")) {
                    report(fraction, line.as_ptr());
                }
            }
        };
        horizon_prepare::assemble::assemble_at(
            &root,
            &tables,
            &game_dir,
            &output,
            free_bytes,
            Some(&ASSEMBLE_CANCEL),
            &|line| tell(last.get(), line),
            &|fraction| {
                last.set(fraction);
                tell(fraction, "");
            },
        )
        .map(|_| ())
    });
    let reason = match outcome {
        Ok(Ok(())) => return true,
        Ok(Err(reason)) => reason,
        Err(_) => "The preparation stopped unexpectedly".to_string(),
    };
    // SAFETY: forwarded from this function's own contract.
    unsafe { write_c_string(&reason, error, error_cap) };
    false
}
