//! iMC (iOS): the one game controller Apple's GameController framework reports, handed to the engine.
//!
//! winit gives an iOS app no controller events and gilrs has no iOS backend, so the app shell (`GameController.m`) reads the
//! controller with `GCController` and calls the `horizon_ios_pad_*` functions of the bridge, which write here. The engine's pad
//! reader (`game/pad/hardware.rs`) reads a snapshot each frame and plays the controller as it would a gilrs one: the same
//! buttons, sticks and triggers, the same rebinding, deadzones, look speed and menu navigation. Rumble goes the other way:
//! the engine queues vibration steps here and the shell plays them with Core Haptics.
//!
//! Buttons are `gamepad::Button`'s bit set (`South` is bit 0 ... `DPadRight` bit 15); sticks have right and up positive,
//! triggers run 0..1, as in `gamepad::PadState`. Plain data behind one lock, no dependencies: the bridge and the engine both
//! link it.
use std::sync::Mutex;

/// Whose buttons the controller wears, for the prompts' pictures.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Family {
    Xbox,
    PlayStation,
    Nintendo,
    /// A controller of no known maker (the prompts then look like Xbox's).
    #[default]
    Other,
}

impl Family {
    /// From the shell's number: 0 Xbox, 1 PlayStation, 2 Nintendo, anything else Other.
    pub fn from_code(code: i32) -> Self {
        match code {
            0 => Family::Xbox,
            1 => Family::PlayStation,
            2 => Family::Nintendo,
            _ => Family::Other,
        }
    }
}

/// What the controller is doing, and the changes the engine has not seen yet.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Snapshot {
    pub connected: bool,
    pub name: String,
    pub family: Family,
    /// Counts each connect and disconnect, so the engine notices a controller that came and went between two frames.
    pub generation: u64,
    pub buttons: u32,
    pub left: [f32; 2],
    pub right: [f32; 2],
    pub triggers: [f32; 2],
    /// The furthest each stick (left, right) leant since the last `take`: a flick out and back between two frames
    /// still reaches the radial menu.
    pub peaks: [[f32; 2]; 2],
}

/// One step of a vibration: motor strengths 0..1 and how long it lasts.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RumbleStep {
    pub strong: f32,
    pub weak: f32,
    pub millis: u32,
}

#[derive(Default)]
struct Shared {
    now: Snapshot,
    rumble: Vec<RumbleStep>,
}

static SHARED: Mutex<Option<Shared>> = Mutex::new(None);

fn with<R>(f: impl FnOnce(&mut Shared) -> R) -> R {
    // A panic elsewhere must not take the controller away: the data is plain, so a poisoned lock is still usable.
    let mut guard = SHARED.lock().unwrap_or_else(|e| e.into_inner());
    f(guard.get_or_insert_with(Shared::default))
}

fn length(v: [f32; 2]) -> f32 {
    (v[0] * v[0] + v[1] * v[1]).sqrt()
}

fn clean(v: f32) -> f32 {
    if v.is_finite() { v.clamp(-1.0, 1.0) } else { 0.0 }
}

/// A controller connected (or another one took over). Everything it held is released.
pub fn connect(family: Family, name: &str) {
    with(|s| {
        s.now = Snapshot {
            connected: true,
            name: name.to_owned(),
            family,
            generation: s.now.generation + 1,
            ..Snapshot::default()
        };
        s.rumble.clear();
    });
}

/// The controller went away.
pub fn disconnect() {
    with(|s| {
        s.now = Snapshot {
            generation: s.now.generation + 1,
            ..Snapshot::default()
        };
        s.rumble.clear();
    });
}

/// The controller's inputs now. Ignored while none is connected.
pub fn update(buttons: u32, left: [f32; 2], right: [f32; 2], triggers: [f32; 2]) {
    with(|s| {
        if !s.now.connected {
            return;
        }
        let left = [clean(left[0]), clean(left[1])];
        let right = [clean(right[0]), clean(right[1])];
        s.now.buttons = buttons & 0xFFFF;
        s.now.left = left;
        s.now.right = right;
        s.now.triggers = [clean(triggers[0]).max(0.0), clean(triggers[1]).max(0.0)];
        if length(left) > length(s.now.peaks[0]) {
            s.now.peaks[0] = left;
        }
        if length(right) > length(s.now.peaks[1]) {
            s.now.peaks[1] = right;
        }
    });
}

/// The controller as it is, and the peaks start again from where the sticks rest now.
pub fn take() -> Snapshot {
    with(|s| {
        let out = s.now.clone();
        s.now.peaks = [s.now.left, s.now.right];
        out
    })
}

/// The controller as it is, without starting the peaks again (`pad status`).
pub fn peek() -> Snapshot {
    with(|s| s.now.clone())
}

/// The engine asks for a vibration: it replaces one that has not been played yet.
pub fn queue_rumble(steps: Vec<RumbleStep>) {
    with(|s| {
        if s.now.connected {
            s.rumble = steps;
        }
    });
}

/// The shell takes the next vibration step, if any.
pub fn next_rumble() -> Option<RumbleStep> {
    with(|s| if s.rumble.is_empty() { None } else { Some(s.rumble.remove(0)) })
}

#[cfg(test)]
mod tests {
    use super::*;

    // One lock holds all of it, so the tests take turns.
    static TURN: Mutex<()> = Mutex::new(());

    fn fresh() -> std::sync::MutexGuard<'static, ()> {
        let turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
        disconnect();
        turn
    }

    #[test]
    fn nothing_is_read_while_no_controller_is_connected() {
        let _t = fresh();
        update(1, [1.0, 0.0], [0.0; 2], [1.0, 0.0]);
        let s = take();
        assert!(!s.connected);
        assert_eq!((s.buttons, s.left, s.triggers), (0, [0.0; 2], [0.0; 2]));
    }

    #[test]
    fn a_connected_controllers_inputs_come_through_and_are_kept_in_range() {
        let _t = fresh();
        connect(Family::PlayStation, "DualSense");
        update(0b101, [0.5, -2.0], [f32::NAN, 0.25], [1.5, -0.5]);
        let s = take();
        assert!(s.connected && s.family == Family::PlayStation && s.name == "DualSense");
        assert_eq!(s.buttons, 0b101);
        assert_eq!(s.left, [0.5, -1.0], "a stick past its range is the end of the range");
        assert_eq!(s.right, [0.0, 0.25], "a reading that is not a number is a stick at rest");
        assert_eq!(s.triggers, [1.0, 0.0], "a trigger is 0..1");
    }

    #[test]
    fn a_stick_flicked_out_and_back_between_two_reads_leaves_its_peak() {
        let _t = fresh();
        connect(Family::Xbox, "Xbox");
        update(0, [1.0, 0.0], [0.0; 2], [0.0; 2]);
        update(0, [0.0; 2], [0.0; 2], [0.0; 2]);
        let first = take();
        assert_eq!(first.left, [0.0; 2]);
        assert_eq!(first.peaks[0], [1.0, 0.0]);
        assert_eq!(take().peaks[0], [0.0; 2], "the peaks start again after a read");
    }

    #[test]
    fn each_connect_and_disconnect_is_counted_and_clears_what_was_held() {
        let _t = fresh();
        let before = take().generation;
        connect(Family::Nintendo, "Pro Controller");
        update(1, [0.0; 2], [0.0; 2], [0.0; 2]);
        connect(Family::Xbox, "Xbox");
        let s = take();
        assert_eq!(s.generation, before + 2);
        assert_eq!(s.buttons, 0, "a new controller starts with nothing pressed");
        disconnect();
        assert!(!take().connected);
    }

    #[test]
    fn a_vibration_replaces_one_not_played_yet_and_goes_with_the_controller() {
        let _t = fresh();
        let step = |millis| RumbleStep { strong: 1.0, weak: 0.0, millis };
        queue_rumble(vec![step(10)]);
        assert_eq!(next_rumble(), None, "no controller, no vibration");
        connect(Family::Xbox, "Xbox");
        queue_rumble(vec![step(10), step(20)]);
        queue_rumble(vec![step(30)]);
        assert_eq!(next_rumble(), Some(step(30)));
        assert_eq!(next_rumble(), None);
        queue_rumble(vec![step(40)]);
        disconnect();
        assert_eq!(next_rumble(), None);
    }

    #[test]
    fn the_shells_family_numbers() {
        assert_eq!(Family::from_code(0), Family::Xbox);
        assert_eq!(Family::from_code(1), Family::PlayStation);
        assert_eq!(Family::from_code(2), Family::Nintendo);
        assert_eq!(Family::from_code(9), Family::Other);
    }
}
