//! iMC (iOS): the title menu while the game files are still loading.
//!
//! The startup menu is drawn as soon as its artwork arrives, but a finger does nothing on it until the game
//! itself is built (touch is only read by `Game`), so a live-looking title screen read as a frozen one. While
//! the loading screen shows the menu on iOS, this veil greys it out and says what is happening in the bottom
//! right corner: "Loading game files..." with a turning ring of dots. Drawn by `Loading::draw_menu` only.
use horizon_client::hud::{HudAtlas, HudBatch};

/// What the corner says. Its dots count up and start again (`dots_shown`).
const LABEL: &str = "Loading game files";
/// Dots in the ring, and how many turns it makes in a second.
const RING_DOTS: usize = 12;
const TURNS_PER_SECOND: f32 = 1.0;
/// The ring's radius and a dot's side, in GUI pixels, and the gap to the screen's corner.
const RING_RADIUS: f32 = 6.0;
const DOT_SIDE: f32 = 2.5;
const MARGIN: f32 = 10.0;
/// The grey the menu is dimmed with (black at about 60 %).
const DIM: u32 = 0x9900_0000;

/// How many of the label's three dots show `secs` into the load: 0, 1, 2, 3, 0 ... every 0.4 s.
pub(super) fn dots_shown(secs: f32) -> usize {
    ((secs.max(0.0) / 0.4) as usize) % 4
}

/// The ring's alpha for dot `i` when dot `head` leads: the head is solid and the dots behind it fade out.
pub(super) fn dot_alpha(head: usize, i: usize) -> u32 {
    let behind = (head + RING_DOTS - i % RING_DOTS) % RING_DOTS;
    let fade = 1.0 - behind as f32 / RING_DOTS as f32;
    (48.0 + 207.0 * fade).round() as u32
}

/// Dims the whole screen and draws the label and the ring bottom right. `secs` is any steadily growing
/// time (the loading screen's age), which turns the ring.
pub(super) fn draw(batch: &mut HudBatch, atlas: &HudAtlas, secs: f32) {
    let (w, h) = (batch.width, batch.height);
    batch.fill(atlas, 0.0, 0.0, w, h, DIM);
    // The ring's centre, and the label to its left, both clear of the corner.
    let centre = (
        w - MARGIN - RING_RADIUS - DOT_SIDE / 2.0,
        h - MARGIN - RING_RADIUS - DOT_SIDE / 2.0,
    );
    let head = ((secs.max(0.0) * TURNS_PER_SECOND * RING_DOTS as f32) as usize) % RING_DOTS;
    for i in 0..RING_DOTS {
        // Dot 0 is at the top; the ring turns clockwise as the head's index grows.
        let angle = std::f32::consts::TAU * i as f32 / RING_DOTS as f32;
        let x = centre.0 + RING_RADIUS * angle.sin() - DOT_SIDE / 2.0;
        let y = centre.1 - RING_RADIUS * angle.cos() - DOT_SIDE / 2.0;
        let colour = (dot_alpha(head, i) << 24) | 0x00FF_FFFF;
        batch.fill(atlas, x, y, DOT_SIDE, DOT_SIDE, colour);
    }
    // The label is placed for all three dots, so it does not shift as they come and go.
    let full = format!("{LABEL}...");
    let shown = format!("{LABEL}{}", ".".repeat(dots_shown(secs)));
    let width = HudBatch::text_width(atlas, &full);
    let x = centre.0 - RING_RADIUS - DOT_SIDE - 6.0 - width;
    let y = centre.1 - 4.0;
    batch.text(atlas, &shown, x, y, 0xFFFF_FFFF, true);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_label_dots_count_up_and_start_again() {
        let shown: Vec<usize> = [0.0, 0.5, 0.9, 1.3, 1.7, 2.1].map(dots_shown).to_vec();
        assert_eq!(shown, [0, 1, 2, 3, 0, 1]);
        assert_eq!(dots_shown(-1.0), 0, "a clock that ran backwards shows no dots");
    }

    #[test]
    fn the_ring_is_solid_at_the_head_and_fades_behind_it() {
        assert_eq!(dot_alpha(4, 4), 0xFF);
        assert!(dot_alpha(4, 3) < dot_alpha(4, 4), "the dot behind the head is dimmer");
        assert!(dot_alpha(4, 5) < dot_alpha(4, 3), "the one ahead of it has faded the most");
        // Wrapping round the ring: the head at 0 has dot 11 right behind it.
        assert!(dot_alpha(0, RING_DOTS - 1) > dot_alpha(0, 1));
        for head in 0..RING_DOTS {
            for i in 0..RING_DOTS {
                assert!((0x30..=0xFF).contains(&dot_alpha(head, i)));
            }
        }
    }
}
