//! The touch controls editor (iMC Settings > Edit touch controls, or the Guide): the on-screen buttons drawn
//! exactly as they are in play, over the world or the title screen, and dragged around the whole screen.
//! A small movable panel sets the size and opacity of the one picked, hides it, undoes or resets.
//! The arrangement is `settings.touch_layout`; the pure parts (the panel's places, the steps, the
//! file) are `horizon_client_input::touch_layout`. Nothing here reaches a server.
//!
//! Done keeps the arrangement. Cancel, and Back, put back the one the editor opened with.
use super::touch::{PadKind, faded};
use super::{Game, Screen};
use horizon_client::{
    hud::{HudBatch, rgba},
    text::Text,
    ui,
};
use horizon_client_input::touch_editor_tools::{
    self as tools, Guide,
    panel2::{self, Control},
};
use horizon_client_input::touch_layout::{ControlLayout, Slot};

/// What the editor holds while it is open.
pub(super) struct TouchEditor {
    /// The arrangement when the editor opened, for Cancel.
    before: ControlLayout,
    /// The button picked, as an index into the pads.
    picked: usize,
    /// While a finger drags the picked button: where in the button it took hold, in GUI units.
    grab: Option<(f32, f32)>,
    /// Opened from iMC Settings: Done and Cancel go back there.
    from_options: bool,
    /// The panel is open; folded, it is a small bar.
    panel_open: bool,
    /// Where the panel was dragged to (its top left); `None` until it is.
    panel_at: Option<(f32, f32)>,
    /// While a finger drags the panel: where in it the finger took hold.
    panel_grab: Option<(f32, f32)>,
    /// Where the finger went down, and whether it has moved far enough to be a drag: a tap only picks.
    pressed_at: (f32, f32),
    moving: bool,
    /// Earlier arrangements, for Undo.
    history: Vec<ControlLayout>,
    /// The destructive control pressed once, waiting for the second press.
    armed: Option<Control>,
    /// Snapping to the grid (edges and other buttons always pull).
    snap_grid: bool,
    /// The slider a finger is dragging, if any.
    slider: Option<Control>,
    /// Which layout the list is on, an index into `Presets::names`.
    preset: usize,
    /// The lines the last snap landed on, drawn while the button is held.
    guides: Vec<Guide>,
    /// What the last Save, Delete or layout change did, shown under the button's name so a press
    /// that worked says so and one that could not says why.
    notice: Option<String>,
    /// World controls as they were on opening, for Cancel (the Bedrock layout switches them on).
    bedrock_before: bool,
}

/// A frame's colour for the picked button and for the others.
const FRAME_PICKED: u32 = 0xFFFF_FF55;
const FRAME: u32 = 0x60FF_FFFF;
/// A button that overlaps another or leaves the safe area.
const FRAME_PROBLEM: u32 = 0xFFFF_4040;
const STAGE_TINT: u32 = 0x4000_0000;
/// How far a finger moves, in GUI units, before a press on a button is a drag.
const DRAG_START: f32 = 3.0;
/// How far outside a button a finger still takes hold of it, in GUI units.
const SLOP: f32 = 6.0;
/// The arrangements Undo remembers.
const HISTORY: usize = 40;

/// A value as the percentage the panel shows.
fn percent(v: f32) -> String {
    format!("{}%", (v * 100.0).round() as i32)
}

impl Game<'_> {
    /// Opens the editor, over the game or over the title screen (where the panorama stands in for the view).
    pub(super) fn open_touch_editor(&mut self, from_options: bool) {
        self.keys.clear();
        // The buttons are drawn from the first touch; the editor shows them whatever came first.
        self.touch.seen = true;
        self.touch_editor = Some(TouchEditor {
            before: self.settings.touch_layout.clone(),
            picked: 0,
            grab: None,
            from_options,
            panel_open: true,
            panel_at: None,
            panel_grab: None,
            pressed_at: (0.0, 0.0),
            moving: false,
            history: Vec::new(),
            armed: None,
            snap_grid: true,
            slider: None,
            preset: 0,
            guides: Vec::new(),
            notice: None,
            bedrock_before: self.settings.imc.bedrock_controls,
        });
        self.screen = Screen::TouchEditor;
        self.capture(false);
    }

    /// Leaves the editor: `keep` is Done, anything else puts the opening arrangement back.
    pub(super) fn close_touch_editor(&mut self, keep: bool) {
        let Some(editor) = self.touch_editor.take() else {
            self.screen = Screen::Playing;
            return;
        };
        if !keep {
            self.settings.touch_layout = editor.before;
            self.settings.imc.bedrock_controls = editor.bedrock_before;
        }
        self.settings.save(&Self::options_path());
        if editor.from_options {
            self.open_options_at(self.title.is_some(), horizon_client::options_ui::Page::ControlsTouch);
        } else {
            self.screen = Screen::Playing;
            self.capture(self.title.is_none());
        }
    }

    /// The button under the finger: the picked one first, then the topmost, then the nearest within [`SLOP`].
    /// Hidden ones count: a hidden button is shown faintly on the stage so it can be picked and shown again.
    fn editor_pad_at(&self) -> Option<usize> {
        let size = self.gui_size();
        let kinds = self.editor_kinds();
        let (cx, cy) = self.cursor;
        // How far the finger is outside a button: zero inside it.
        let gap = |i: usize| {
            let r = self.editor_pad_rect(kinds[i], size);
            let dx = (r[0] - cx).max(cx - r[0] - r[2]).max(0.0);
            let dy = (r[1] - cy).max(cy - r[1] - r[3]).max(0.0);
            dx.hypot(dy)
        };
        let picked = self.touch_editor.as_ref().map(|e| e.picked);
        if let Some(i) = picked.filter(|&i| i < kinds.len() && gap(i) == 0.0) {
            return Some(i);
        }
        (0..kinds.len())
            .rev()
            .map(|i| (i, gap(i)))
            .filter(|(_, d)| *d <= SLOP)
            .min_by(|a, b| a.1.total_cmp(&b.1))
            .map(|(i, _)| i)
    }

    /// Keeps the arrangement as it is now for Undo.
    fn editor_remember(&mut self) {
        let layout = self.settings.touch_layout.clone();
        if let Some(e) = &mut self.touch_editor
            && e.history.last() != Some(&layout)
        {
            e.history.push(layout);
            if e.history.len() > HISTORY {
                e.history.remove(0);
            }
        }
    }

    /// A pad's rectangle in GUI units, shown or not.
    fn editor_pad_rect(&self, kind: PadKind, size: (f32, f32)) -> [f32; 4] {
        let slot = Slot {
            shown: true,
            ..self.settings.touch_layout.slot(kind.slot())
        };
        slot.place(kind.base(size, self.settings.imc.safe_margin_scale()), size)
    }

    /// The button the editor has picked, or the first if the list got shorter under it.
    fn editor_kind(&self, picked: usize) -> PadKind {
        let kinds = self.editor_kinds();
        kinds.get(picked).or(kinds.first()).copied().unwrap_or(PadKind::Fixed(0))
    }

    /// The safe area for the problem check, the same margins touch lays the buttons out in.
    fn editor_safe(&self, size: (f32, f32)) -> [f32; 4] {
        let m = self.settings.imc.safe_margin_scale();
        tools::safe_area(size, super::touch::SAFE_SIDE * m, super::touch::SAFE_TOP * m, super::touch::SAFE_BOTTOM * m)
    }

    /// Where every button stands now, `None` for a hidden one.
    fn editor_rects(&self, size: (f32, f32)) -> Vec<Option<[f32; 4]>> {
        self.editor_kinds()
            .into_iter()
            .map(|k| {
                self.settings
                    .touch_layout
                    .slot(k.slot())
                    .shown
                    .then(|| self.editor_pad_rect(k, size))
            })
            .collect()
    }

    pub(super) fn draw_touch_editor(&mut self, batch: &mut HudBatch) {
        let size = (batch.width, batch.height);
        let atlas = &self.gui.atlas;
        let colour = |c: u32| {
            let [a, r, g, b] = c.to_be_bytes();
            rgba(r, g, b, a)
        };
        let Some(editor) = self.touch_editor.as_ref() else {
            return;
        };
        let (picked, open, snap_grid, preset) = (editor.picked, editor.panel_open, editor.snap_grid, editor.preset);
        let guides = editor.guides.clone();
        batch.fill(atlas, 0.0, 0.0, size.0, size.1, colour(STAGE_TINT));
        // The safe area, so a button's place against the notch and the home bar is visible.
        let safe = self.editor_safe(size);
        let edge = colour(0x40FF_FFFF);
        batch.fill(atlas, safe[0], safe[1], safe[2], 1.0, edge);
        batch.fill(atlas, safe[0], safe[1] + safe[3], safe[2], 1.0, edge);
        batch.fill(atlas, safe[0], safe[1], 1.0, safe[3], edge);
        batch.fill(atlas, safe[0] + safe[2], safe[1], 1.0, safe[3], edge);

        // The play buttons are checked against each other and the menu buttons against each other:
        // they are never on screen together, so one over the other is no problem.
        let rects = self.editor_rects(size);
        let play = self.pad_kinds().len();
        let mut flagged: Vec<usize> = tools::problems(&rects[..play], safe)
            .into_iter()
            .map(|(i, _)| i)
            .collect();
        flagged.extend(
            tools::problems(&rects[play..], safe)
                .into_iter()
                .map(|(i, _)| i + play),
        );
        for (i, kind) in self.editor_kinds().into_iter().enumerate() {
            let slot = self.settings.touch_layout.slot(kind.slot());
            let [x, y, w, h] = self.editor_pad_rect(kind, size);
            // A hidden button is drawn faintly, outlined, so it can still be found.
            let opacity = if slot.shown { slot.opacity } else { 0.25 };
            batch.fill(atlas, x, y, w, h, faded(0x5000_0000, opacity));
            let label = kind.label();
            let tw = HudBatch::text_width(atlas, label);
            batch.text(
                atlas,
                label,
                x + (w - tw) / 2.0,
                y + (h - 8.0) / 2.0,
                faded(0xFFFF_FFFF, opacity),
                true,
            );
            // Red for a button that overlaps another or leaves the safe area, yellow for the
            // one picked, white for the rest.
            let c = colour(if flagged.contains(&i) {
                FRAME_PROBLEM
            } else if i == picked {
                FRAME_PICKED
            } else {
                FRAME
            });
            batch.fill(atlas, x - 1.0, y - 1.0, w + 2.0, 1.0, c);
            batch.fill(atlas, x - 1.0, y + h, w + 2.0, 1.0, c);
            batch.fill(atlas, x - 1.0, y, 1.0, h, c);
            batch.fill(atlas, x + w, y, 1.0, h, c);
            if i == picked && flagged.contains(&i) {
                let c = colour(FRAME_PICKED);
                batch.fill(atlas, x + 1.0, y + 1.0, w - 2.0, 1.0, c);
            }
        }
        // The lines a snap landed on, while the button is held.
        let guide = colour(0xC055_FFFF);
        for g in &guides {
            match *g {
                Guide::Vertical(x) => batch.fill(atlas, x, 0.0, 1.0, size.1, guide),
                Guide::Horizontal(y) => batch.fill(atlas, 0.0, y, size.0, 1.0, guide),
            }
        }

        // The panel gets out of the way while a button is being dragged.
        if editor.grab.is_some() && editor.moving {
            return;
        }
        let picked_kind = self.editor_kind(picked);
        let slot = self.settings.touch_layout.slot(picked_kind.slot());
        let names = self.settings.touch_presets.names();
        let preset_name = names.get(preset).cloned().unwrap_or_default();
        let [px, py, pw, ph] = panel2::panel(size, open, editor.panel_at);
        batch.fill(atlas, px - 1.0, py - 1.0, pw + 2.0, ph + 2.0, colour(0xFF55_5560));
        batch.fill(atlas, px, py, pw, ph, colour(0xE818_1820));
        for (control, [x, y, w, h]) in panel2::layout(size, open, editor.panel_at) {
            let hover = ui::hovered(self.cursor, x, y, w, h);
            let armed = editor.armed == Some(control);
            match control {
                Control::Move => {
                    // The header: the picked button's name, with a grip so it reads as draggable.
                    for i in 0..3 {
                        batch.fill(atlas, x + 2.0, y + 6.0 + 3.0 * i as f32, 8.0, 1.0, colour(0x90FF_FFFF));
                    }
                    if open {
                        let name = format!("{}{}", picked_kind.label(), if slot.shown { "" } else { "  (hidden)" });
                        batch.text(atlas, &name, x + 14.0, y + (h - 8.0) / 2.0, 0xFFFF_FF55, true);
                    }
                }
                Control::SizeSlider | Control::FadeSlider => {
                    let (frac, label) = if control == Control::SizeSlider {
                        (panel2::scale_fraction(slot.scale), format!("Size {}", percent(slot.scale)))
                    } else {
                        (panel2::opacity_fraction(slot.opacity), format!("Opacity {}", percent(slot.opacity)))
                    };
                    batch.fill(atlas, x, y, w, h, colour(0xFF30_3030));
                    batch.fill(atlas, x, y, w * frac, h, colour(0xFF4A_7A4A));
                    let hx = x + (w - 4.0) * frac;
                    batch.fill(atlas, hx, y, 4.0, h, colour(0xFFFF_FFFF));
                    let tw = HudBatch::text_width(atlas, &label);
                    batch.text(atlas, &label, x + (w - tw) / 2.0, y + (h - 8.0) / 2.0, u32::MAX, true);
                }
                _ => {
                    let label = match control {
                        Control::Fold => if open { "-" } else { "Edit" }.to_owned(),
                        Control::ToggleShown => if slot.shown { "Hide" } else { "Show" }.to_owned(),
                        Control::ToggleSnap => format!("Grid {}", if snap_grid { "on" } else { "off" }),
                        Control::Undo => "Undo".to_owned(),
                        Control::NextPreset => preset_name.clone(),
                        Control::SavePreset => "Save".to_owned(),
                        Control::DeletePreset => if armed { "Sure?" } else { "Del" }.to_owned(),
                        Control::ResetButton => "Reset".to_owned(),
                        Control::ResetAll => if armed { "Sure?" } else { "Reset all" }.to_owned(),
                        Control::Cancel => "Cancel".to_owned(),
                        _ => "Done".to_owned(),
                    };
                    // Delete is only live on a saved layout, Undo only with something to take back.
                    let live = match control {
                        Control::DeletePreset => !tools::BUILT_IN.contains(&preset_name.as_str()),
                        Control::Undo => !editor.history.is_empty(),
                        _ => true,
                    };
                    ui::button(batch, atlas, x, y, w, h, &Text::literal(&label), live, hover && live);
                }
            }
        }
        if let Some(n) = &editor.notice {
            // Under the panel, or over it where there is no room below.
            let tw = HudBatch::text_width(atlas, n);
            let y = if py + ph + 12.0 <= size.1 { py + ph + 3.0 } else { py - 11.0 };
            batch.text(atlas, n, px + (pw - tw) / 2.0, y, 0xFF55_FF55, true);
        }
    }

    /// A press: a panel control, else the button under the finger, which is picked and held.
    pub(super) fn touch_editor_press(&mut self) {
        let size = self.gui_size();
        let cursor = self.cursor;
        let Some(e) = &mut self.touch_editor else {
            return;
        };
        let (open, at) = (e.panel_open, e.panel_at);
        e.pressed_at = cursor;
        e.moving = false;
        if let Some(control) = panel2::control_at(size, open, at, cursor) {
            if control != Control::Move {
                self.audio.play_button_click();
            }
            self.touch_editor_act(control, size);
            return;
        }
        // A press on the panel between its controls does nothing to what is behind it.
        let [px, py, pw, ph] = panel2::panel(size, open, at);
        if cursor.0 >= px && cursor.0 < px + pw && cursor.1 >= py && cursor.1 < py + ph {
            return;
        }
        if let Some(i) = self.editor_pad_at() {
            let r = self.editor_pad_rect(self.editor_kind(i), size);
            let grab = (cursor.0 - r[0], cursor.1 - r[1]);
            if let Some(e) = &mut self.touch_editor {
                e.picked = i;
                e.grab = Some(grab);
                e.armed = None;
                e.notice = None;
            }
        }
    }

    /// The track of a slider, for a finger that is dragging it.
    fn editor_track(&self, control: Control, size: (f32, f32)) -> Option<[f32; 4]> {
        let at = self.touch_editor.as_ref().and_then(|e| e.panel_at);
        panel2::layout(size, true, at)
            .into_iter()
            .find_map(|(c, r)| (c == control).then_some(r))
    }

    /// Sets the picked button's size or fade from where the finger is on the slider.
    fn editor_slide(&mut self, control: Control, size: (f32, f32)) {
        let Some(track) = self.editor_track(control, size) else {
            return;
        };
        let Some(picked) = self.touch_editor.as_ref().map(|e| e.picked) else {
            return;
        };
        let index = self.editor_kind(picked).slot();
        let f = panel2::track_fraction(track, self.cursor.0);
        let mut slot = self.settings.touch_layout.slot(index);
        if control == Control::SizeSlider {
            slot.scale = panel2::scale_at(f);
        } else {
            slot.opacity = panel2::opacity_at(f);
        }
        self.settings.touch_layout.slots[index] = slot.clamped();
    }

    fn touch_editor_act(&mut self, control: Control, size: (f32, f32)) {
        let Some(picked) = self.touch_editor.as_ref().map(|e| e.picked) else {
            return;
        };
        let index = self.editor_kind(picked).slot();
        let names = self.settings.touch_presets.names();
        // Reset all and Delete ask to be pressed twice.
        let confirmed = self.touch_editor.as_ref().is_some_and(|e| e.armed == Some(control));
        if let Some(e) = &mut self.touch_editor {
            e.armed = None;
            e.notice = None;
        }
        let deletable = control == Control::DeletePreset
            && names
                .get(self.touch_editor.as_ref().map_or(0, |e| e.preset))
                .is_some_and(|n| !tools::BUILT_IN.contains(&n.as_str()));
        if !confirmed && (control == Control::ResetAll || deletable) {
            if let Some(e) = &mut self.touch_editor {
                e.armed = Some(control);
            }
            return;
        }
        if matches!(
            control,
            Control::SizeSlider
                | Control::FadeSlider
                | Control::ToggleShown
                | Control::NextPreset
                | Control::ResetButton
                | Control::ResetAll
        ) {
            self.editor_remember();
        }
        match control {
            Control::Move => {
                let cursor = self.cursor;
                if let Some(e) = &mut self.touch_editor {
                    let [x, y, ..] = panel2::panel(size, e.panel_open, e.panel_at);
                    e.panel_grab = Some((cursor.0 - x, cursor.1 - y));
                }
            }
            Control::Undo => {
                if let Some(layout) = self.touch_editor.as_mut().and_then(|e| e.history.pop()) {
                    self.settings.touch_layout = layout;
                }
            }
            Control::Fold => {
                if let Some(e) = &mut self.touch_editor {
                    e.panel_open = !e.panel_open;
                }
            }
            Control::SizeSlider | Control::FadeSlider => {
                if let Some(e) = &mut self.touch_editor {
                    e.slider = Some(control);
                }
                self.editor_slide(control, size);
            }
            Control::ToggleShown => {
                let mut s = self.settings.touch_layout.slot(index);
                s.shown = !s.shown;
                self.settings.touch_layout.slots[index] = s;
            }
            Control::ToggleSnap => {
                if let Some(e) = &mut self.touch_editor {
                    e.snap_grid = !e.snap_grid;
                }
            }
            Control::NextPreset => {
                // Stepping to a layout puts it on the screen at once; Cancel undoes it.
                let next = self
                    .touch_editor
                    .as_ref()
                    .map_or(0, |e| (e.preset + 1) % names.len().max(1));
                if let Some(e) = &mut self.touch_editor {
                    e.preset = next;
                }
                let name = names.get(next).cloned().unwrap_or_default();
                let mut notice = None;
                if let Some(layout) = self.settings.touch_presets.get(&name) {
                    self.settings.touch_layout = layout;
                }
                // The Bedrock layout has no Use button because a tap places: it only works with
                // Bedrock world controls, so choosing it turns them on.
                if tools::wants_bedrock_controls(&name) && !self.settings.imc.bedrock_controls {
                    self.settings.imc.bedrock_controls = true;
                    notice = Some("World controls set to Bedrock".to_owned());
                }
                if let Some(e) = &mut self.touch_editor {
                    e.notice = notice;
                }
            }
            Control::SavePreset => {
                // A new layout gets the next free "Layout N"; a saved one is kept under its name.
                let current = names
                    .get(self.touch_editor.as_ref().map_or(0, |e| e.preset))
                    .cloned()
                    .unwrap_or_default();
                let name = if tools::BUILT_IN.contains(&current.as_str()) {
                    (1..=tools::MAX_SAVED + 1)
                        .map(|n| format!("Layout {n}"))
                        .find(|n| !names.contains(n))
                        .unwrap_or_else(|| "Layout".to_owned())
                } else {
                    current
                };
                let layout = self.settings.touch_layout.clone();
                let saved = self.settings.touch_presets.save(&name, &layout);
                let notice = if saved {
                    let at = self
                        .settings
                        .touch_presets
                        .names()
                        .iter()
                        .position(|n| *n == name)
                        .unwrap_or(0);
                    if let Some(e) = &mut self.touch_editor {
                        e.preset = at;
                    }
                    self.settings.save(&Self::options_path());
                    format!("Saved as {name}")
                } else {
                    format!("Not saved: {} layouts kept, delete one first", tools::MAX_SAVED)
                };
                if let Some(e) = &mut self.touch_editor {
                    e.notice = Some(notice);
                }
            }
            Control::DeletePreset => {
                let current = names
                    .get(self.touch_editor.as_ref().map_or(0, |e| e.preset))
                    .cloned()
                    .unwrap_or_default();
                let notice = if self.settings.touch_presets.delete(&current) {
                    if let Some(e) = &mut self.touch_editor {
                        e.preset = 0;
                    }
                    self.settings.save(&Self::options_path());
                    format!("Deleted {current}")
                } else {
                    "The built-in layouts stay".to_owned()
                };
                if let Some(e) = &mut self.touch_editor {
                    e.notice = Some(notice);
                }
            }
            Control::Done => self.close_touch_editor(true),
            Control::Cancel => self.close_touch_editor(false),
            Control::ResetAll => {
                self.settings.touch_layout.reset();
                if let Some(e) = &mut self.touch_editor {
                    e.preset = 0;
                    e.notice = None;
                }
            }
            Control::ResetButton => self.settings.touch_layout.reset_slot(index),
        }
    }

    /// The finger moved: the panel or a slider follows it, else the held button, snapped and kept on the screen.
    pub(super) fn touch_editor_drag(&mut self) {
        let size = self.gui_size();
        let cursor = self.cursor;
        if let Some(e) = &mut self.touch_editor
            && let Some((gx, gy)) = e.panel_grab
        {
            e.panel_at = Some((cursor.0 - gx, cursor.1 - gy));
            return;
        }
        if let Some(control) = self.touch_editor.as_ref().and_then(|e| e.slider) {
            self.editor_slide(control, size);
            return;
        }
        let Some((picked, (gx, gy), grid, moving, from)) = self
            .touch_editor
            .as_ref()
            .and_then(|e| e.grab.map(|g| (e.picked, g, e.snap_grid, e.moving, e.pressed_at)))
        else {
            return;
        };
        if !moving {
            if (cursor.0 - from.0).hypot(cursor.1 - from.1) < DRAG_START {
                return;
            }
            self.editor_remember();
            if let Some(e) = &mut self.touch_editor {
                e.moving = true;
            }
        }
        let kind = self.editor_kind(picked);
        let index = kind.slot();
        let slot = self.settings.touch_layout.slot(index);
        let base = kind.base(size, self.settings.imc.safe_margin_scale());
        // The size the button has now, held where the finger took it.
        let centred = Slot {
            dx: 0.0,
            dy: 0.0,
            ..slot
        }
        .place(base, size);
        let target = [
            (cursor.0 - gx).clamp(0.0, size.0 - centred[2]),
            (cursor.1 - gy).clamp(0.0, size.1 - centred[3]),
            centred[2],
            centred[3],
        ];
        // Snap to the screen, the grid and the other buttons that show.
        let others: Vec<[f32; 4]> = self
            .editor_rects(size)
            .into_iter()
            .enumerate()
            .filter(|(i, _)| *i != picked)
            .filter_map(|(_, r)| r)
            .collect();
        let snapped = tools::snap(target, &others, size, grid);
        let moved = slot.moved_to(centred, snapped.rect, size);
        self.settings.touch_layout.slots[index] = Slot {
            shown: slot.shown,
            ..moved
        };
        if let Some(e) = &mut self.touch_editor {
            e.guides = snapped.guides;
        }
    }

    pub(super) fn touch_editor_release(&mut self) {
        if let Some(e) = &mut self.touch_editor {
            e.guides.clear();
            e.panel_grab = None;
            let slid = e.slider.take().is_some();
            let moved = e.grab.take().is_some() && std::mem::take(&mut e.moving);
            if moved || slid {
                self.settings.save(&Self::options_path());
            }
        }
    }
}
