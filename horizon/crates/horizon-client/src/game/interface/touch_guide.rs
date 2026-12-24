//! iMC (iOS): the first-launch tutorial and the Guide button on the title screen.
//!
//! A new player has no way to know that touch needs calibrating, or where the phone's settings live. On the first
//! launch (no saved progress and no calibration) a card opens over the title and walks through three steps:
//! calibrate touch, set up the controls, set the graphics. Calibration can only be skipped after it has been tried,
//! so nobody is stuck on it; the other two can be skipped. Progress is kept in `horizon-imc-guide.txt` beside the
//! options, so it survives the screens a step opens and a restart of the app. Once it is over, the "Guide" button at
//! the title's bottom left opens a card of shortcuts to the same places. While a card is up it takes every finger.
use super::Game;
use super::Screen;
use std::cell::Cell;
use horizon_client::hud::HudBatch;
use horizon_client::options_ui::Page;
use horizon_client::{text::Text, ui};
use horizon_client_input::touch::FingerId;
use winit::event::TouchPhase;

/// The button's size in GUI units: a vanilla button is 20 tall; 60 wide holds "Guide".
const BUTTON_SIZE: (f32, f32) = (60.0, 20.0);
/// A card's widest, and its spacing, in GUI units.
const CARD_WIDTH: f32 = 248.0;
const PAD: f32 = 8.0;
const LINE: f32 = 11.0;
const ROW: f32 = 22.0;
const FILE: &str = "horizon-imc-guide.txt";

/// The button as `[x, y, w, h]` in GUI units on a screen of `gui`: bottom left, above the version line.
fn button_rect(gui: (f32, f32)) -> [f32; 4] {
    [4.0, gui.1 - 10.0 - 4.0 - BUTTON_SIZE.1, BUTTON_SIZE.0, BUTTON_SIZE.1]
}

/// Where the tutorial stands.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Step {
    Calibrate,
    Controls,
    Graphics,
    Finished,
    Done,
}

impl Step {
    const ALL: [Step; 5] = [Step::Calibrate, Step::Controls, Step::Graphics, Step::Finished, Step::Done];

    fn name(self) -> &'static str {
        match self {
            Step::Calibrate => "calibrate",
            Step::Controls => "controls",
            Step::Graphics => "graphics",
            Step::Finished => "finished",
            Step::Done => "done",
        }
    }

    fn next(self) -> Step {
        match self {
            Step::Calibrate => Step::Controls,
            Step::Controls => Step::Graphics,
            Step::Graphics => Step::Finished,
            Step::Finished | Step::Done => Step::Done,
        }
    }

    /// Where a launch starts: the saved step, or else the tutorial's start for a phone never calibrated.
    fn at_launch(saved: Option<&str>, phone: bool, calibrated: bool) -> Step {
        let saved = saved.and_then(|s| Step::ALL.into_iter().find(|step| step.name() == s.trim()));
        saved.unwrap_or(if phone && !calibrated { Step::Calibrate } else { Step::Done })
    }
}

/// What a card's button does.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Act {
    /// Starts calibration.
    Calibrate,
    /// Opens the layout editor; in the tutorial this also finishes the step.
    Edit,
    /// Opens a settings page; in the tutorial this also finishes the step.
    Open(Page),
    /// On to the next step without doing this one.
    Skip,
    Restart,
    Close,
}

struct Card {
    heading: &'static str,
    lines: &'static [&'static str],
    buttons: Vec<(&'static str, Act)>,
}

/// The card for `step`; `Done` is the shortcuts card the Guide button opens. `tried`: calibration was started once.
fn card(step: Step, tried: bool) -> Card {
    let (heading, lines, buttons): (_, &'static [&'static str], _) = match step {
        Step::Calibrate => (
            "Welcome! 1/3: Calibrate touch",
            &["Tap each target so your taps land", "exactly where your finger is."],
            if tried {
                vec![("Try again", Act::Calibrate), ("Skip", Act::Skip)]
            } else {
                vec![("Get started", Act::Calibrate)]
            },
        ),
        Step::Controls => (
            "2/3: Set up your controls",
            &["Drag the buttons to where your thumbs", "want them, then press Done."],
            vec![("Edit layout", Act::Edit), ("Skip", Act::Skip)],
        ),
        Step::Graphics => (
            "3/3: Set up graphics",
            &["Pick a phone preset. Try Mobile first.", "Safe Mode helps if memory runs low."],
            vec![("Graphics", Act::Open(Page::GraphicsImc)), ("Skip", Act::Skip)],
        ),
        Step::Finished => (
            "You're ready to play",
            &["The Guide button at the bottom left", "brings you back to any of this."],
            vec![("Done", Act::Skip)],
        ),
        Step::Done => (
            "iMC guide",
            &["The Cursor button in menus switches", "between tapping and a pointer."],
            vec![
                ("Calibrate touch", Act::Calibrate),
                ("Edit layout", Act::Edit),
                ("Touch settings", Act::Open(Page::ControlsTouch)),
                ("Phone graphics", Act::Open(Page::GraphicsImc)),
                ("All options", Act::Open(Page::Main)),
                ("Tutorial", Act::Restart),
                ("Close", Act::Close),
            ],
        ),
    };
    Card { heading, lines, buttons }
}

/// The panel and its buttons as `[x, y, w, h]` in GUI units, centred: two buttons to a row, a lone one full width.
fn layout(card: &Card, gui: (f32, f32)) -> ([f32; 4], Vec<[f32; 4]>) {
    let n = card.buttons.len();
    let rows = n.div_ceil(2);
    let w = CARD_WIDTH.min(gui.0 - 4.0);
    let text = PAD + 14.0 + LINE * card.lines.len() as f32 + 4.0;
    let h = text + ROW * rows as f32 + PAD - 2.0;
    let (x, y) = ((gui.0 - w) / 2.0, ((gui.1 - h) / 2.0).max(0.0));
    let half = (w - PAD * 2.0 - 4.0) / 2.0;
    let buttons = (0..n)
        .map(|i| {
            let by = y + text + ROW * (i / 2) as f32;
            if n % 2 == 1 && i == n - 1 {
                [x + PAD, by, w - PAD * 2.0, 20.0]
            } else {
                [x + PAD + (half + 4.0) * (i % 2) as f32, by, half, 20.0]
            }
        })
        .collect();
    ([x, y, w, h], buttons)
}

/// The finger down on a card's button (`Some(index)`) or on nothing on it, or on the Guide button.
#[derive(Clone, Copy)]
struct Press {
    finger: FingerId,
    button: Option<usize>,
}

/// The tutorial's progress and what is up on the title screen.
#[derive(Default)]
pub(super) struct Guide {
    /// Read from its file the first time it is wanted.
    step: Cell<Option<Step>>,
    /// The shortcuts card is open.
    open: bool,
    tried: bool,
    press: Option<Press>,
}

fn file() -> std::path::PathBuf {
    horizon_client::logging::player_dir().join(FILE)
}

fn inside([x, y, w, h]: [f32; 4], at: (f32, f32)) -> bool {
    at.0 >= x && at.0 < x + w && at.1 >= y && at.1 < y + h
}

impl Game<'_> {
    /// Where the guide stands: on iOS from the first frame (a new player has not touched anything yet), elsewhere
    /// only once touch was used. On the title's first page only; not over its options or a prompt.
    fn guide_wanted(&self) -> bool {
        (cfg!(target_os = "ios") || self.touch.seen)
            && self.touch.calibrating.is_none()
            && !self.prompt_open()
            && !matches!(self.screen, Screen::Options | Screen::TouchEditor)
            && self
                .title
                .as_ref()
                .is_some_and(|t| matches!(t.mode, horizon_client::title::Mode::Main))
    }

    fn guide_step(&self) -> Step {
        self.touch.guide.step.get().unwrap_or_else(|| {
            let saved = std::fs::read_to_string(file()).ok();
            let calibrated = self.settings.touch_calibration
                != horizon_client_input::touch_calibration::Calibration::IDENTITY;
            let step = Step::at_launch(saved.as_deref(), cfg!(target_os = "ios"), calibrated);
            self.touch.guide.step.set(Some(step));
            step
        })
    }

    fn set_guide_step(&self, step: Step) {
        self.touch.guide.step.set(Some(step));
        if let Err(e) = std::fs::write(file(), step.name()) {
            log::warn!("guide: progress not saved: {e}");
        }
    }

    /// Calibration fitted, from the tutorial or from the options: its step is done.
    pub(super) fn guide_calibrated(&self) {
        if self.guide_step() == Step::Calibrate {
            self.set_guide_step(Step::Controls);
        }
    }

    /// The card on screen, if one is: the tutorial's until it is over, then the shortcuts if asked for.
    fn guide_card(&self) -> Option<Card> {
        let step = self.guide_step();
        (step != Step::Done || self.touch.guide.open).then(|| card(step, self.touch.guide.tried))
    }

    fn guide_act(&mut self, act: Act) {
        let step = self.guide_step();
        self.touch.guide.open = false;
        match act {
            Act::Calibrate => {
                self.touch.guide.tried = true;
                self.open_touch_calibration();
            }
            Act::Open(page) => {
                if step != Step::Done {
                    self.set_guide_step(step.next());
                }
                self.open_options_at(true, page);
            }
            Act::Edit => {
                if step != Step::Done {
                    self.set_guide_step(step.next());
                }
                self.open_touch_editor(false);
            }
            Act::Skip => self.set_guide_step(step.next()),
            Act::Restart => {
                self.touch.guide.tried = false;
                self.set_guide_step(Step::Calibrate);
            }
            Act::Close => {}
        }
    }

    /// A finger event: the Guide button's press, or any finger while a card is up. Returns whether it was taken.
    pub(super) fn guide_event(
        &mut self,
        id: FingerId,
        phase: TouchPhase,
        at: (f32, f32),
        size: (f32, f32),
    ) -> bool {
        if !self.guide_wanted() {
            self.touch.guide.press = None;
            return false;
        }
        let gui = self.gui_size();
        let at = (at.0 * gui.0 / size.0.max(1.0), at.1 * gui.1 / size.1.max(1.0));
        let card = self.guide_card();
        let under = match &card {
            Some(card) => layout(card, gui).1.iter().position(|&r| inside(r, at)),
            None => inside(button_rect(gui), at).then_some(0),
        };
        let held = self.touch.guide.press.filter(|p| p.finger == id);
        match phase {
            TouchPhase::Started => {
                let take = card.is_some() || under.is_some();
                if take && self.touch.guide.press.is_none() {
                    self.touch.guide.press = Some(Press { finger: id, button: under });
                }
                take
            }
            TouchPhase::Moved => card.is_some() || held.is_some(),
            TouchPhase::Ended | TouchPhase::Cancelled => {
                let Some(press) = held else {
                    return card.is_some();
                };
                self.touch.guide.press = None;
                // Fires on lift over the button it went down on, like any button.
                if phase == TouchPhase::Ended && press.button.is_some() && press.button == under {
                    match (card, under) {
                        (Some(card), Some(i)) => self.guide_act(card.buttons[i].1),
                        _ => self.touch.guide.open = true,
                    }
                }
                true
            }
        }
    }

    /// The button, or the card over everything. Drawn last, after the Cursor button.
    pub(super) fn draw_touch_guide(&self, batch: &mut HudBatch) {
        if !self.guide_wanted() {
            return;
        }
        let atlas = &self.gui.atlas;
        let (w, h) = (batch.width, batch.height);
        let pressed = self.touch.guide.press.and_then(|p| p.button);
        let Some(card) = self.guide_card() else {
            let [x, y, bw, bh] = button_rect((w, h));
            ui::button(batch, atlas, x, y, bw, bh, &Text::literal("Guide"), true, pressed.is_some());
            return;
        };
        batch.fill(atlas, 0.0, 0.0, w, h, 0xB000_0000);
        let ([px, py, pw, ph], buttons) = layout(&card, (w, h));
        // A dark panel with a lighter rim and a green rule under the heading.
        batch.fill(atlas, px - 1.0, py - 1.0, pw + 2.0, ph + 2.0, 0xFF55_5560);
        batch.fill(atlas, px, py, pw, ph, 0xF818_1820);
        let centred = |batch: &mut HudBatch, line: &str, y: f32, colour: u32| {
            let tw = HudBatch::text_width(atlas, line);
            batch.text(atlas, line, px + (pw - tw) / 2.0, y, colour, true);
        };
        centred(batch, card.heading, py + PAD, 0xFFFF_FF55);
        batch.fill(atlas, px + PAD, py + PAD + 11.0, pw - PAD * 2.0, 1.0, 0xFF5B_8C3A);
        for (i, line) in card.lines.iter().enumerate() {
            centred(batch, line, py + PAD + 16.0 + LINE * i as f32, 0xFFFF_FFFF);
        }
        for (i, ([x, y, bw, bh], (label, _))) in buttons.into_iter().zip(&card.buttons).enumerate() {
            let label = Text::literal(*label);
            ui::button(batch, atlas, x, y, bw, bh, &label, true, pressed == Some(i));
        }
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
    fn a_new_phone_starts_the_tutorial_and_a_saved_step_is_resumed() {
        assert_eq!(Step::at_launch(None, true, false), Step::Calibrate);
        assert_eq!(Step::at_launch(None, true, true), Step::Done);
        assert_eq!(Step::at_launch(None, false, false), Step::Done);
        assert_eq!(Step::at_launch(Some("graphics\n"), true, true), Step::Graphics);
        assert_eq!(Step::at_launch(Some("done"), true, false), Step::Done);
    }

    #[test]
    fn calibration_is_skippable_only_after_a_try() {
        let skips = |step, tried| card(step, tried).buttons.iter().any(|b| b.1 == Act::Skip);
        assert!(!skips(Step::Calibrate, false));
        assert!(skips(Step::Calibrate, true));
        assert!(skips(Step::Controls, false));
        assert!(skips(Step::Graphics, false));
    }

    #[test]
    fn every_card_fits_a_narrow_screen_with_its_buttons_inside_and_apart() {
        for step in Step::ALL {
            for tried in [false, true] {
                let card = card(step, tried);
                for line in card.lines.iter().chain([&card.heading]) {
                    assert!(line.chars().count() <= 40, "{line:?} is too long");
                }
                let ([px, py, pw, ph], buttons) = layout(&card, (320.0, 180.0));
                assert!(px >= 0.0 && py >= 0.0 && px + pw <= 320.0 && py + ph <= 180.0, "{step:?}");
                for (i, &[x, y, w, h]) in buttons.iter().enumerate() {
                    assert!(x >= px && y >= py && x + w <= px + pw && y + h <= py + ph, "{step:?}");
                    for &other in &buttons[i + 1..] {
                        assert!(!inside(other, (x + w / 2.0, y + h / 2.0)));
                    }
                }
            }
        }
    }
}
