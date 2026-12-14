//! iMC (iOS): the controller Apple's GameController reports, read as a gilrs pad is.
//!
//! The shell (`platform/ios/App/GameController.m`) reads the controller with `GCController` and writes its buttons, sticks
//! and triggers to `horizon_client_input::ios_pad` through the bridge; this reads that each frame and hands the engine the
//! same `PadState` a gilrs pad gives. Everything after it is Horizon's own: the rebinding, deadzones, look speed, the menu
//! cursor and the radial menu, the prompts' pictures for the controller's family. Vibration goes back the same way.
use super::{Connection, Device, GlyphStyle, Game, PadState, Pads, Rumble};
use horizon_client_input::ios_pad::{self, Family, RumbleStep};

/// The prompts' pictures for a controller's family; a controller of no known maker looks like Xbox's, as on other platforms.
fn style_of(family: Family) -> GlyphStyle {
    match family {
        Family::PlayStation => GlyphStyle::PlayStation,
        Family::Nintendo => GlyphStyle::Nintendo,
        Family::Xbox | Family::Other => GlyphStyle::Xbox,
    }
}

impl Pads {
    /// The shell's controller now. A controller already there when the game starts is not news (as gilrs'); one that
    /// comes or goes after is, and a controller that goes while it was playing lets go of what it held.
    pub(super) fn read_ios(&mut self) -> PadState {
        let snap = ios_pad::take();
        let first = self.devices.ios_seen.is_none();
        if self.devices.ios_seen != Some(snap.generation) {
            self.devices.ios_seen = Some(snap.generation);
            if !first {
                if snap.connected {
                    self.connections.push(Connection::Connected(style_of(snap.family)));
                } else if self.devices.ios_connected {
                    self.connections.push(Connection::Disconnected { active: true });
                }
            }
            if self.devices.ios_connected != snap.connected || !snap.connected {
                // Another pad, or none: its A going away isn't a release.
                self.menu.armed = None;
                self.radial.cancel();
                self.menu.stop_craft();
            }
            self.devices.ios_connected = snap.connected;
        }
        self.peaks = snap.peaks;
        if !snap.connected {
            self.device = None;
            return PadState::default();
        }
        self.device = Some(Device {
            name: snap.name.clone(),
            vendor: None,
            product: None,
        });
        self.style = style_of(snap.family);
        PadState {
            buttons: snap.buttons,
            left: snap.left,
            right: snap.right,
            triggers: snap.triggers,
        }
    }
}

impl Game<'_> {
    /// Queue `rumble`'s steps for the shell to play (a new one replaces one not played yet).
    pub(super) fn pad_vibrate_ios(&mut self, rumble: Rumble) {
        let steps: Vec<RumbleStep> = rumble
            .shape()
            .into_iter()
            .map(|p| RumbleStep {
                strong: p.strong,
                weak: p.weak,
                millis: p.millis,
            })
            .collect();
        if !steps.is_empty() {
            ios_pad::queue_rumble(steps);
        }
    }
}
