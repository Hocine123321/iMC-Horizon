//! iMC (iOS): the Guide button on the title screen, and the card it opens.
//!
//! The phone settings live in three places a new player has no way to guess (the iMC page of Video Settings, the
//! Touch Controls page, the Cursor button), so the title screen's bottom left carries a "Guide" button, drawn with
//! the game's own button sprites (not the translucent touch-control style) so it reads as part of the menu. A tap opens
//! one card that says where each thing is and where to start; a tap anywhere closes it. While the card is open it
//! takes every finger, so nothing behind it hears of the taps. Plain text, no settings read or written.
use super::Game;
use super::Screen;
use std::cell::Cell;
use horizon_client::hud::HudBatch;
use horizon_client_input::touch::FingerId;
use winit::event::TouchPhase;

/// The button's size in GUI units: a vanilla button is 20 tall; 60 wide holds "Guide".
const BUTTON_SIZE: (f32, f32) = (60.0, 20.0);

/// The button as `[x, y, w, h]` in GUI units on a screen of `gui`: bottom left, above the version line.
fn button_rect(gui: (f32, f32)) -> [f32; 4] {
    [4.0, gui.1 - 10.0 - 4.0 - BUTTON_SIZE.1, BUTTON_SIZE.0, BUTTON_SIZE.1]
}
/// The card's heading and lines, short enough for a phone's narrowest GUI width.
const HEADING: &str = "Getting started on iPhone";
const LINES: [&str; 10] = [
    "1. Options > Video Settings > iMC:",
    "    Phone preset. Try Mobile first.",
    "2. Options > Controls > Touch Controls:",
    "    Edit touch controls, Calibrate touch,",
    "    Cursor settings, Extra buttons.",
    "3. The Cursor button in menus switches",
    "    between tapping and a pointer.",
    "4. iMC page > Auto Performance lowers",
    "    detail when memory runs low.",
    "The launcher's Controls tab edits the same.",
];
const FOOTER: &str = "Tap anywhere to close";

/// The Guide button's state: the card is open, and the finger that went down on the button.
#[derive(Default)]
pub(super) struct Guide {
    open: bool,
    finger: Option<FingerId>,
    /// Where the button was last drawn, as fractions of the screen: fingers arrive in pixels and the button is
    /// drawn in GUI units, so the draw leaves the shared fractions here for the hit test. Zero until drawn.
    rect: Cell<[f32; 4]>,
}

/// `[x, y, w, h]` fractions on a screen of `size`, in pixels.
fn scaled(f: [f32; 4], size: (f32, f32)) -> [f32; 4] {
    [f[0] * size.0, f[1] * size.1, f[2] * size.0, f[3] * size.1]
}

fn inside([x, y, w, h]: [f32; 4], at: (f32, f32)) -> bool {
    at.0 >= x && at.0 < x + w && at.1 >= y && at.1 < y + h
}

impl Game<'_> {
    /// Where the button stands: on iOS from the first frame (a new player has not touched anything yet), elsewhere
    /// only once touch was used. On the title's first page only; not over its options or a prompt.
    fn guide_wanted(&self) -> bool {
        (cfg!(target_os = "ios") || self.touch.seen)
            && self.touch.calibrating.is_none()
            && !self.prompt_open()
            && self.screen != Screen::Options
            && self
                .title
                .as_ref()
                .is_some_and(|t| matches!(t.mode, horizon_client::title::Mode::Main))
    }

    /// A finger event: the button's press, or any finger while the card is open. Returns whether it was taken.
    pub(super) fn guide_event(
        &mut self,
        id: FingerId,
        phase: TouchPhase,
        at: (f32, f32),
        size: (f32, f32),
    ) -> bool {
        if !self.guide_wanted() {
            // The title went away (a world opened): never leave the card up, taking fingers.
            self.touch.guide = Guide::default();
            return false;
        }
        if self.touch.guide.open {
            if matches!(phase, TouchPhase::Ended | TouchPhase::Cancelled) {
                self.touch.guide.open = false;
            }
            return true;
        }
        let on = inside(scaled(self.touch.guide.rect.get(), size), at);
        match phase {
            TouchPhase::Started if on && self.touch.guide.finger.is_none() => {
                self.touch.guide.finger = Some(id);
                true
            }
            TouchPhase::Started => false,
            TouchPhase::Moved => self.touch.guide.finger == Some(id),
            TouchPhase::Ended | TouchPhase::Cancelled => {
                if self.touch.guide.finger != Some(id) {
                    return false;
                }
                self.touch.guide.finger = None;
                self.touch.guide.open = phase == TouchPhase::Ended && on;
                true
            }
        }
    }

    /// The button, or the card over everything while it is open. Drawn last, after the Cursor button.
    pub(super) fn draw_touch_guide(&self, batch: &mut HudBatch) {
        if !self.guide_wanted() {
            return;
        }
        let atlas = &self.gui.atlas;
        let (w, h) = (batch.width, batch.height);
        if !self.touch.guide.open {
            let [x, y, bw, bh] = button_rect((w, h));
            self.touch.guide.rect.set([x / w, y / h, bw / w, bh / h]);
            // A finger on it is the hover state; the vanilla sprite does the rest.
            let sprite = if self.touch.guide.finger.is_some() {
                "gui/sprites/widget/button_highlighted"
            } else {
                "gui/sprites/widget/button"
            };
            horizon_client::ui::blit_sprite(batch, atlas, sprite, x, y, bw, bh, u32::MAX);
            let tw = HudBatch::text_width(atlas, "Guide");
            batch.text(atlas, "Guide", x + (bw - tw) / 2.0, y + (bh - 8.0) / 2.0, 0xFFFF_FFFF, true);
            return;
        }
        batch.fill(atlas, 0.0, 0.0, w, h, 0xB000_0000);
        let widest = LINES
            .iter()
            .chain([&HEADING, &FOOTER])
            .map(|l| HudBatch::text_width(atlas, l))
            .fold(0.0_f32, f32::max);
        let (pw, ph) = ((widest + 20.0).min(w), 14.0 + 11.0 * (LINES.len() + 2) as f32 + 12.0);
        let (px, py) = ((w - pw) / 2.0, ((h - ph) / 2.0).max(0.0));
        batch.fill(atlas, px, py, pw, ph, 0xF018_1820);
        let mut y = py + 8.0;
        batch.text(atlas, HEADING, px + 10.0, y, 0xFFFF_FF55, true);
        y += 15.0;
        for line in LINES {
            batch.text(atlas, line, px + 10.0, y, 0xFFFF_FFFF, true);
            y += 11.0;
        }
        batch.text(atlas, FOOTER, px + 10.0, y + 4.0, 0xFFAA_AAAA, true);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_button_is_a_vanilla_sized_one_at_the_bottom_left_and_clear_of_the_screen_edges() {
        let [x, y, w, h] = button_rect((320.0, 180.0));
        assert_eq!((w, h), (60.0, 20.0), "a vanilla button is 20 tall");
        assert!(x > 0.0 && y > 90.0, "left side, lower half");
        assert!(x + w < 160.0 && y + h < 180.0 - 10.0, "clear of the version line");
        assert!(inside([x, y, w, h], (x + 1.0, y + 1.0)));
        assert!(!inside([x, y, w, h], (x + w + 1.0, y)));
    }

    #[test]
    fn the_lines_stay_short_for_a_narrow_screen() {
        for line in LINES.iter().chain([&HEADING, &FOOTER]) {
            assert!(line.chars().count() <= 44, "{line:?} is too long for a phone's card");
        }
    }
}
