//! What the game asks of the loop that runs it.
//!
//! A window's game runs inside winit's event loop, and its methods used to take winit's
//! `ActiveEventLoop` only to stop the loop or to say when to wake next. A headless client
//! (#4951) has no display, so it cannot have that loop: it runs its own, and hands the same
//! methods this trait instead. winit's loop implements it, so a window's game is unchanged.

use std::time::{Duration, Instant};
use winit::event_loop::{ActiveEventLoop, ControlFlow};

/// A successful frame only permits polling until the next idle iteration. If
/// the compositor stops delivering redraws, the old result must not keep the
/// loop spinning indefinitely. Offscreen frames are driven by the loop itself.
pub(super) fn redraw_flow(frame_drawn: &mut bool, offscreen: bool, now: Instant) -> ControlFlow {
    let drew_frame = std::mem::take(frame_drawn);
    if offscreen || drew_frame {
        ControlFlow::Poll
    } else {
        ControlFlow::WaitUntil(now + Duration::from_millis(16))
    }
}

/// iMC (iOS): how the loading screen asks for its next turn. It used to ask for `Poll` every turn, and on iOS nothing
/// slows a polled loop that is not drawing a vsync-paced frame, so the main thread spun at about 100,000 turns a second
/// for the whole load (tens of seconds, a core at full speed: heat and battery, and a competitor to the loader thread).
/// A short wait caps it near the screen rate; the title panorama only has to animate.
#[cfg(any(target_os = "ios", test))]
pub(super) const LOADING_TURN: Duration = Duration::from_millis(16);

#[cfg(any(target_os = "ios", test))]
pub(super) fn loading_flow(now: Instant) -> ControlFlow {
    ControlFlow::WaitUntil(now + LOADING_TURN)
}

pub(super) trait EventLoopCtl {
    /// Ends the loop after the current iteration (`ActiveEventLoop::exit`).
    fn exit(&self);
    /// When the loop wakes next (`ActiveEventLoop::set_control_flow`).
    fn set_control_flow(&self, flow: ControlFlow);
}

impl EventLoopCtl for ActiveEventLoop {
    fn exit(&self) {
        ActiveEventLoop::exit(self);
    }
    fn set_control_flow(&self, flow: ControlFlow) {
        ActiveEventLoop::set_control_flow(self, flow);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_redraw_waits_and_a_new_frame_resumes_polling() {
        let now = Instant::now();
        let mut frame_drawn = true;
        assert_eq!(redraw_flow(&mut frame_drawn, false, now), ControlFlow::Poll);
        assert_eq!(
            redraw_flow(&mut frame_drawn, false, now),
            ControlFlow::WaitUntil(now + Duration::from_millis(16))
        );
        frame_drawn = true;
        assert_eq!(redraw_flow(&mut frame_drawn, false, now), ControlFlow::Poll);
    }

    #[test]
    fn the_loading_screen_waits_between_turns_instead_of_polling() {
        let now = Instant::now();
        assert_eq!(
            loading_flow(now),
            ControlFlow::WaitUntil(now + Duration::from_millis(16))
        );
        // Under 100 turns a second would be too slow for a 60 Hz animation; over 125 is no cap at all.
        assert!(
            LOADING_TURN >= Duration::from_millis(8) && LOADING_TURN <= Duration::from_millis(17)
        );
    }

    #[test]
    fn offscreen_keeps_polling_without_a_presented_frame() {
        let mut frame_drawn = false;
        assert_eq!(
            redraw_flow(&mut frame_drawn, true, Instant::now()),
            ControlFlow::Poll
        );
    }
}
