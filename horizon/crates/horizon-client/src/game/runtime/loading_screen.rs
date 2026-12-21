//! The loading screen while the resources load (`Loading`), the window's app before the game
//! takes over (`App`), and the checks a start makes first: missing or damaged prepared files,
//! an unclean last exit, a fullscreen the window system could not show.
use super::*;
#[path = "loading_screen/app_hook.rs"]
pub(in crate::game) mod app_hook;
use app_hook::GameApp;

/// The window system ended the event loop with a failure (on Linux, a compositor dropping the
/// connection after a protocol error) while fullscreen was on: the next start opens windowed, so a
/// fullscreen the system can't show doesn't crash every launch (#2904).
pub(super) fn leave_fullscreen_after(
    result: &std::result::Result<(), EventLoopError>,
    settings: &mut Settings,
) {
    if matches!(result, Err(EventLoopError::ExitFailure(_))) && settings.fullscreen {
        settings.fullscreen = false;
        settings.save(&Game::options_path());
        log::warn!(
            "the window system closed the game in fullscreen; the next start opens windowed"
        );
    }
}

/// iMC (iOS): a start that failed stays on the screen with its reason (the loop is not asked to exit: nothing ends the
/// app on iOS, so exiting used to leave the last frame frozen and the reason unsaid). Logs and records it once.
#[cfg(target_os = "ios")]
fn ios_hold_failure(reason: String, window: Option<&Arc<Window>>, event_loop: &ActiveEventLoop) {
    if horizon_client_input::ios_hold::note_failure(reason.clone()) {
        log::error!("Horizon: the game could not start: {reason}");
    }
    // A slow redraw is enough for a still message; the loop must not spin on it.
    event_loop.set_control_flow(ControlFlow::WaitUntil(
        Instant::now() + std::time::Duration::from_millis(500),
    ));
    if let Some(w) = window {
        w.request_redraw();
    }
}

pub(super) fn run_event_loop(mut game: Game<'_>) -> Result<()> {
    if game.options.headless {
        // No display to open winit's loop on: the game's own loop.
        game.run_headless();
        // narrator::start ran for it too (options.txt's narrator setting).
        narrator::stop();
        let result =
            write_report(&game).and_then(|()| game.error.take().map_or(Ok(()), |e| Err(e.boxed())));
        if game.options.is_client_start() {
            game.native_client_stopped();
            game.native_game_shutting_down();
        }
        return result;
    }
    let mut app = app_hook::app_for(game);
    let result = EventLoop::new()?.run_app(&mut app);
    game = app.into_game();
    narrator::stop();
    leave_fullscreen_after(&result, &mut game.settings);
    let result = result
        .map_err(Into::into)
        .and_then(|()| write_report(&game))
        .and_then(|()| game.error.take().map_or(Ok(()), |e| Err(e.boxed())));
    if game.options.is_client_start() {
        game.native_client_stopped();
        game.native_game_shutting_down();
    }
    result
}

/// The loading screen's state while the worker loads the resources.
pub(super) struct Loading {
    pub(super) window: Option<Arc<Window>>,
    // Boxed: a `Renderer` is 70 KB and `Loading` lives in `run_with`'s frame (docs/IOS_CRASH_STACK.md).
    pub(super) renderer: Option<Box<Renderer>>,
    /// The boot screen's atlas, until the pack's GUI atlas replaces it.
    pub(super) boot: horizon_client::hud::HudAtlas,
    pub(super) gui: Option<UiResources>,
    pub(super) settings: Settings,
    pub(super) fullscreen: horizon_client::window::FullscreenState,
    pub(super) video_modes: horizon_client::window::VideoModeList,
    pub(super) options: Option<Options>,
    pub(super) vanilla_root: PathBuf,
    pub(super) pack_error: Option<String>,
    pub(super) started: Instant,
    pub(super) panorama_rotation: horizon_client::gfx::panorama::Rotation,
    pub(super) progress: Progress,
    pub(super) receiver: Receiver<LoaderMsg>,
    pub(super) loaded: Option<std::result::Result<Loaded, String>>,
    /// The loader's `Done` arrived: its channel closing afterwards is expected.
    pub(super) delivered: bool,
    pub(super) handle: Option<JoinHandle<()>>,
    pub(super) shown: bool,
    /// When the menu bundle arrived (`set_ui`), and whether a title frame with
    /// it was presented since: the world renderer waits for that frame
    /// (`ready_for_handoff`).
    pub(super) ui_at: Option<Instant>,
    pub(super) title_drawn: bool,
    pub(super) menu: startup_menu::StartupMenu,
    pub(super) error: Option<Box<dyn std::error::Error>>,
}
/// How long the handoff waits for the first title frame before building the
/// world renderer anyway (a hidden window may never be asked to redraw).
pub(super) const TITLE_FRAME_WAIT: Duration = Duration::from_secs(1);
impl Loading {
    /// The world renderer is built on the main thread, so building it before
    /// the title is on the screen holds the title back by that build. Wait for
    /// one title frame first, unless a world is waiting to open.
    pub(super) fn ready_for_handoff(&self) -> bool {
        self.title_drawn
            || self.menu.pending.is_some()
            || self.ui_at.is_none_or(|at| at.elapsed() >= TITLE_FRAME_WAIT)
    }
    /// `start_game` joins the world resources before the mods hear `client_setup`, and that join
    /// blocks the event loop. The game takes over only once their worker is done, so the title
    /// keeps answering meanwhile (#21696). A failed worker is done as well: the join reports it.
    fn world_resources_done(&self) -> bool {
        match &self.loaded {
            Some(Ok(loaded)) => loaded
                .rest_loader
                .as_ref()
                .is_none_or(|loader| loader.handle.is_finished()),
            _ => true,
        }
    }
    pub(super) fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.window.is_some() {
            return;
        }
        // The Window constructor: created fullscreen when options.txt or --fullscreen says so.
        let fullscreen =
            self.settings.fullscreen || self.options.as_ref().is_some_and(|o| o.fullscreen);
        let size = self
            .options
            .as_ref()
            .map_or([1280, 720], |o| o.window_size)
            .map(f64::from);
        self.fullscreen = horizon_client::window::FullscreenState::new(fullscreen);
        let attributes =
            horizon_client::window::with_icon(Window::default_attributes().with_title("Horizon"));
        // Wayland names the window by its app id, which the horizon.desktop entry matches.
        #[cfg(target_os = "linux")]
        let attributes = winit::platform::wayland::WindowAttributesExtWayland::with_name(
            attributes, "horizon", "horizon",
        );
        // `--offscreen` renders into a texture: its window would only show white.
        let window_step = startup::step("window.create");
        let attributes = match horizon_client::window::creation_size(
            winit::dpi::LogicalSize::new(size[0], size[1]),
        ) {
            Some(size) => attributes.with_inner_size(size),
            None => attributes,
        };
        let window = match event_loop.create_window(
            attributes
                .with_fullscreen(fullscreen.then_some(winit::window::Fullscreen::Borderless(None)))
                .with_visible(!self.options.as_ref().is_some_and(|o| o.offscreen)),
        ) {
            Ok(w) => Arc::new(w),
            Err(e) => {
                self.error = Some(e.into());
                event_loop.exit();
                return;
            }
        };
        horizon_client::window::settle_created_fullscreen(&window, fullscreen);
        #[cfg(target_os = "windows")]
        if let Some(hwnd) = hwnd(&window) {
            horizon_threads::system_menu::suppress(hwnd);
        }
        drop(window_step);
        // The renderer takes seconds to build and winit's window sits white
        // until the first frame presents, so paint the boot screen on it and
        // keep repainting it as the console's lines arrive; the wgpu frames
        // redraw the same design when they start. GDI is unsafe:
        // horizon-threads holds it (this crate forbids unsafe code).
        #[cfg(target_os = "windows")]
        // In the fonts given to `menu_style`; with none, the window stays as it is.
        let boot_paint_stop = hwnd(&window)
            .zip(horizon_client::menu_style::get().fonts)
            .map(|(hwnd, fonts)| {
                let stop = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false));
                let repaint_stop = stop.clone();
                std::thread::spawn(move || {
                    while !repaint_stop.load(std::sync::atomic::Ordering::Relaxed) {
                        horizon_threads::boot_paint::paint(
                            hwnd,
                            fonts.semibold,
                            fonts.mono,
                            &horizon_client::logging::recent_lines(),
                        );
                        std::thread::sleep(std::time::Duration::from_millis(300));
                    }
                });
                stop
            });
        let offscreen = self.options.as_ref().is_some_and(|o| o.offscreen);
        let boot_step = startup::step("renderer.boot");
        match loading_renderer(
            window.clone(),
            offscreen,
            Some(&self.boot),
            None,
            None,
            self.settings.horizon.effective_api(),
            shader_packs::picked_pack_shape(&self.settings).ray_tracing,
            self.settings.horizon.ray_tracing,
        ) {
            Ok(r) => self.renderer = Some(Box::new(r)),
            Err(e) => {
                #[cfg(target_os = "windows")]
                if let Some(stop) = &boot_paint_stop {
                    stop.store(true, std::sync::atomic::Ordering::Relaxed);
                }
                self.error = Some(e);
                #[cfg(not(target_os = "ios"))]
                event_loop.exit();
                return;
            }
        }
        drop(boot_step);
        // The wgpu frames take the window over: stop the boot paint thread
        // before the first one presents.
        #[cfg(target_os = "windows")]
        if let Some(stop) = &boot_paint_stop {
            stop.store(true, std::sync::atomic::Ordering::Relaxed);
        }

        self.window = Some(window);
    }
    pub(super) fn window_event(
        &mut self,
        event_loop: &ActiveEventLoop,
        id: WindowId,
        mut event: WindowEvent,
    ) {
        if self.window.as_ref().is_none_or(|w| w.id() != id) {
            return;
        }
        follow_keymap(&mut event);
        if let Err(error) = self.menu_event(event_loop, event) {
            self.error = Some(error);
            event_loop.exit();
        }
    }
    /// The menu bundle arrived: rebuild the loading screen with the real atlas
    /// and title panorama.
<<<<<<< b73497487e5c8a56ced61fd35c499fcced7ae01f
    // Not inlined: on iOS the main thread has 1 MB of stack, and this builds the second renderer.
    // Its callers' frames must not grow by what it holds (see docs/IOS_CRASH_STACK.md).
    #[inline(never)]
    pub(super) fn set_ui(&mut self, gui: UiResources, root: PathBuf) {
=======
    pub(super) fn set_ui(
        &mut self,
        gui: UiResources,
        root: PathBuf,
        source: horizon_assets::resource_source::ResourceSource,
    ) {
>>>>>>> 3824754c2abdf4d0108d860ab12a3e75e1f0d185
        log::info!(
            "Horizon: loading the title artwork after {} ms",
            self.started.elapsed().as_millis()
        );
        horizon_client::gfx::breadcrumb("set_ui: title artwork arrived");
        let additional = self
            .options
            .as_ref()
            .map_or_else(Vec::new, |options| pack_finders::data_packs(&options.mods));
        super::startup_menu::list_menu_mods(&mut self.settings.mods);
        self.menu
            .set_root(root, source, &self.settings, additional.into(), &gui.splashes);
        self.gui = Some(gui);
        self.title_drawn = false;
        horizon_client::ui_theme::reset_atlas();
        self.apply_menu_settings();
        let Some(window) = self.window.clone() else {
            return;
        };
        let offscreen = self.options.as_ref().is_some_and(|o| o.offscreen);
        if let Some(renderer) = &mut self.renderer {
            renderer.release_surface();
        }
        let bundle = self.gui.as_ref().expect("the menu bundle was just set");
        horizon_client::gfx::breadcrumb("set_ui: building the title renderer");
        let _step = startup::step("renderer.title_artwork");
        match loading_renderer(
            window,
            offscreen,
            Some(&bundle.atlas),
            Some(&bundle.panorama),
            self.renderer.as_deref(),
            self.settings.horizon.effective_api(),
            shader_packs::picked_pack_shape(&self.settings).ray_tracing,
            self.settings.horizon.ray_tracing,
        ) {
            Ok(r) => {
                horizon_client::gfx::breadcrumb("set_ui: title renderer ready");
                self.renderer = Some(Box::new(r));
                // The GPU holds the atlas now: keep its copy compressed until the world
                // renderer reads it at the handoff, as the game does after its first frame.
                if let Some(gui) = &mut self.gui {
                    gui.atlas.pack_pixels();
                }
            }
            Err(e) => self.error = Some(e),
        }
        // The title frame's wait starts once its renderer is built.
        self.ui_at = Some(Instant::now());
    }
    pub(super) fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        // iMC (iOS): the loader's watchdog thread reads this to say whether the main thread still turns.
        #[cfg(target_os = "ios")]
        horizon_client_input::ios_hold::note_loop_turn();
        // The loop may run once more after exit(): keep the first error, the
        // one that ended loading.
        if let Some(error) = &self.error {
            #[cfg(target_os = "ios")]
            {
                ios_hold_failure(error.to_string(), self.window.as_ref(), event_loop);
                return;
            }
            #[cfg(not(target_os = "ios"))]
            {
                let _ = error;
                event_loop.exit();
                return;
            }
        }
        if horizon_threads::stop_requests() > 0 {
            // No world is open yet: nothing to save.
            event_loop.exit();
            return;
        }
        // iMC (iOS): while the loader works, the log says every 5 s which stage it is at, so a load that
        // stops moving names where (the stall seen on a phone left no line after the menu bundle).
        #[cfg(target_os = "ios")]
        {
            thread_local! {
                static LAST: std::cell::Cell<Option<Instant>> = const { std::cell::Cell::new(None) };
            }
            if horizon_client_input::ios_hold::state() != horizon_client_input::ios_hold::State::Waiting {
                LAST.with(|last| {
                    if last.get().is_none_or(|at| at.elapsed() >= std::time::Duration::from_secs(5)) {
                        last.set(Some(Instant::now()));
                        log::info!(
                            "Horizon: still loading after {} ms: {} (ui {}, loader {})",
                            self.started.elapsed().as_millis(),
                            self.progress.line(),
                            if self.gui.is_some() { "ready" } else { "not yet" },
                            if self.loaded.is_some() { "done" } else { "running" },
                        );
                    }
                });
            }
        }
        // iMC (iOS): the window waited for Play as a portrait window; the game is landscape (ios_hold).
        #[cfg(target_os = "ios")]
        if horizon_client_input::ios_hold::take_landscape_switch()
            && let Some(w) = &self.window
        {
            winit::platform::ios::WindowExtIOS::set_valid_orientations(
                &**w,
                winit::platform::ios::ValidOrientations::Landscape,
            );
        }
        if let Err(error) = self.poll_menu_resources() {
            self.error = Some(error);
            // iOS: the next turn shows the reason (the top of this function); exiting would freeze the frame.
            #[cfg(not(target_os = "ios"))]
            event_loop.exit();
            return;
        }
        self.poll_menu_realms(event_loop);
        // iMC (iOS, Play without closing the app): while the engine waits for Play the launcher covers this window, so
        // nothing is drawn and the loop wakes only a few times a second. It used to render the title panorama at full
        // speed behind the launcher, which heated the phone and competed with the launcher's own drawing. Never true
        // unless the shell armed the hold, so every other build and run behaves as before.
        if horizon_client_input::ios_hold::state() == horizon_client_input::ios_hold::State::Waiting {
            event_loop.set_control_flow(ControlFlow::WaitUntil(
                Instant::now() + std::time::Duration::from_millis(50),
            ));
            return;
        }
        if self.title_drawn
            && self
                .options
                .as_ref()
                .is_some_and(|o| o.benchmark.is_none() && !o.offscreen)
        {
            super::graphics_tuning::ready_at_title(&self.vanilla_root, &self.settings);
        }
        if let Some((redraw, next)) = super::graphics_tuning::title_redraw() {
            if redraw && let Some(w) = &self.window {
                w.request_redraw();
            }
            event_loop.set_control_flow(ControlFlow::WaitUntil(next));
            return;
        }
        if let Some(w) = &self.window {
            if self.options.as_ref().is_some_and(|o| o.offscreen) {
                self.draw();
            } else {
                w.request_redraw();
            }
        }
        // iMC (iOS): not `Poll`, which spun the main thread at ~100k turns a second for the whole load (see `loading_flow`).
        #[cfg(target_os = "ios")]
        event_loop.set_control_flow(super::event_loop::loading_flow(Instant::now()));
        #[cfg(not(target_os = "ios"))]
        event_loop.set_control_flow(ControlFlow::Poll);
    }
    pub(super) fn draw(&mut self) {
        // iMC (iOS): nothing is drawn while the hold waits for Play (see about_to_wait).
        if horizon_client_input::ios_hold::state() == horizon_client_input::ios_hold::State::Waiting {
            return;
        }
        let Some(size) = self
            .renderer
            .as_ref()
            .map(|r| [r.config.width, r.config.height])
        else {
            return;
        };
        let mut batch = HudBatch::new(size, self.settings.gui_scale_inputs());
        self.draw_menu(&mut batch);
        self.menu.frame_drawn((batch.width, batch.height));
        let mut frame = loading_frame(&batch);
        frame.yaw = self.panorama_rotation.update(
            self.started.elapsed().as_secs_f32(),
            self.settings.file.double("panoramaScrollSpeed") as f32,
        );
        if let Some(renderer) = &mut self.renderer {
            match renderer.render(&frame) {
                Ok(true) if self.gui.is_some() && self.menu.pending.is_none() => {
                    self.title_drawn = true;
                }
                Ok(_) => {}
                Err(e) => log::warn!("Horizon: loading screen frame failed: {e}"),
            }
        }
        if !self.shown {
            self.shown = true;
            startup::mark("loading_screen.shown");
            log::info!(
                "Horizon: loading screen shown after {} ms",
                self.started.elapsed().as_millis()
            );
        }
    }
    // Not inlined, and small: it builds the world renderer, so on iOS (1 MB of main-thread stack)
    // it must not hold the `Game` that `finish_game` creates afterwards. rustc reserves a
    // function's whole frame on entry, so the two halves are two functions
    // (docs/IOS_CRASH_STACK.md).
    #[inline(never)]
    pub(super) fn finish(
        &mut self,
        loaded: Loaded,
    ) -> Result<Option<Box<dyn GameApp<'static>>>> {
        horizon_client::gfx::breadcrumb("finish: starting the game");
        let handoff_at = Instant::now();
        let mut options = self.options.take().ok_or("loading already finished")?;
        // iMC (iOS): the account the launcher wrote at Play (a no-op unless the hold was armed).
        options.apply_late_session();
        // iMC (iOS): the launcher's settings files, as they are now (a no-op unless the hold was armed).
        if horizon_client_input::ios_hold::armed() {
            self.settings.reload_launcher_files(&Game::options_path());
        }
        options.resources = loaded.root.clone();
        // StartupMenu owns world selection until it can hand it to Game.
        options.world = None;
        options.server = None;
        let gui = self.gui.take().ok_or("missing menu bundle")?;
        let window = self.window.clone().ok_or("window closed")?;
        // Keep the loader's device and swap in the real textures in one step. The loading
        // screen draws no frame after this: its atlas texture is freed before the world
        // renderer uploads its own, so a phone never holds both (#15608).
        let mut previous = self.renderer.take();
        if let Some(renderer) = &mut previous {
            renderer.release_surface();
            if let Some(atlas) = &renderer.hud.atlas_texture {
                atlas.destroy();
            }
        }
        let renderer_at = Instant::now();
        horizon_client::gfx::breadcrumb("finish: building the world renderer");
        let renderer = startup::time("renderer.world", || {
            build_renderer(
                window.clone(),
                options.offscreen,
                &loaded.pack,
                &gui,
                previous.as_deref(),
                loaded.renderer_cpu,
                self.settings.horizon.effective_api(),
                self.settings.horizon.translucent_batching,
                self.settings.vsync,
                &self.settings.horizon,
                shader_packs::picked_pack_shape(&self.settings),
                previous
                    .as_ref()
                    .map(|r| r.display_reading())
                    .unwrap_or_default(),
                (
                    self.settings.file.int("textureFiltering"),
                    self.settings.file.int("maxAnisotropyBit"),
                ),
            )
        })?;
        log::info!(
            "Horizon: world renderer ready after {} ms",
            self.started.elapsed().as_millis()
        );
        horizon_client::gfx::breadcrumb("finish: world renderer ready");
        let renderer_ms = renderer_at.elapsed().as_millis();
        self.finish_game(
            Handoff {
                options,
                gui,
                window,
                renderer,
                handoff_at,
                renderer_ms,
            },
            Loaded {
                renderer_cpu: None,
                ..loaded
            },
        )
    }
    /// The second half of `finish`: the audio device and the game itself. Its frame holds the
    /// `Game` (hundreds of kilobytes), which is why it is not part of `finish`: the world
    /// renderer above is built while that frame does not exist yet.
    #[inline(never)]
    fn finish_game(
        &mut self,
        handoff: Handoff,
        mut loaded: Loaded,
    ) -> Result<Option<Box<dyn GameApp<'static>>>> {
        let Handoff {
            options,
            gui,
            window,
            renderer,
            handoff_at,
            renderer_ms,
        } = handoff;
        // Audio is created on the main thread, after the core is ready.
        let audio = if !options.execution_role.is_client() {
            Audio::silent(&loaded.pack.source)
        } else {
            Audio::with_device(
                &loaded.pack.source,
                &self.settings.sound_device,
                self.settings.directional_audio(),
            )
        };
        // The menu read its language from the prepared root alone (`set_root`) and
        // `load_resources` skips it on this path: read it again with the mods' layers, in the
        // language picked in the menu.
        horizon_client::lang::set(horizon_client::lang::Language::load(
            &[&loaded.pack.source],
            &horizon_client::lang::code(),
        ));
        let pack_error = loaded.pack_error.or_else(|| self.pack_error.take());
        // The game borrows its shared resources for the process's lifetime,
        // like the single copy an integrated server would share.
        // iMC (iOS, Play without closing the app): a leaked copy per Play would stay in memory through every Quit Game.
        // When the hold is armed the first Play's copy is kept in a static and every later Play uses it (the prepared
        // game files do not change inside one run of the app; the packs are loaded separately). Unarmed, as always.
        let res: &'static Arc<Resources> = if horizon_client_input::ios_hold::armed() {
            static SHARED: std::sync::OnceLock<Arc<Resources>> = std::sync::OnceLock::new();
            SHARED.get_or_init(|| loaded.resources)
        } else {
            Box::leak(Box::new(loaded.resources))
        };
        let game_at = Instant::now();
        let game_step = startup::step("handoff.start_game");
        // The `Game` is on the heap from `Game::new_boxed` on, so this frame only holds a pointer
        // while `start_game` runs (docs/IOS_CRASH_STACK.md).
        let started = start_boxed(
            res,
            loaded.pack,
            gui,
            options,
            pack_error,
            audio,
            self.vanilla_root.clone(),
            self.started,
            loaded.rest_loader,
            Some(self.settings.clone()),
            loaded.game_cpu,
            std::mem::take(&mut loaded.client_applies),
            loaded.entity_models,
        )?;
        let Some(game) = started else {
            return Ok(None);
        };
        drop(game_step);
<<<<<<< b73497487e5c8a56ced61fd35c499fcced7ae01f
        horizon_client::gfx::breadcrumb("finish: game started");
        self.finish_started(
            game,
            window,
            renderer,
            handoff_at,
            renderer_ms,
            game_at.elapsed().as_millis(),
        )
    }
    /// The last part of `finish`: the world renderer and the window go into the game, and the
    /// game becomes the application. Not part of `finish_game`, so that `start_game` runs without
    /// this frame beneath it.
    #[inline(never)]
    fn finish_started(
        &mut self,
        mut game: Box<Game<'static>>,
        window: Arc<Window>,
        renderer: Box<Renderer>,
        handoff_at: Instant,
        renderer_ms: u128,
        game_ms: u128,
    ) -> Result<Option<Box<dyn GameApp<'static>>>> {
=======
        let game_ms = game_at.elapsed().as_millis();
        game.dynamic_textures
            .set_max_side(renderer.max_texture_side());
>>>>>>> 3824754c2abdf4d0108d860ab12a3e75e1f0d185
        game.renderer = Some(renderer);
        game.apply_first_launch_preset();
        game.resize_state = Some(game.resize_state_of(window.inner_size()));
        game.window = Some(window);
        game.world_renderer_ready = true;
        game.fullscreen = self.fullscreen;
        game.panorama_rotation = self.panorama_rotation;
        self.menu.handoff(&mut game);
        if game.title.is_some() && game.options.benchmark.is_none() && !game.options.offscreen {
            super::graphics_tuning::ready_at_title(&self.vanilla_root, &game.settings);
        }
        game.apply_settings();
        game.previous = Instant::now();
        // Minecraft.onGameLoadFinished: a start that made it this far is clean.
        game.settings.file.set(
            "startedCleanly",
            horizon_client::options_file::V::Bool(true),
        );
        game.settings.save(&Game::options_path());
        log::info!(
            "Horizon: startup handoff {} ms (renderer {} ms, start_game {} ms)",
            handoff_at.elapsed().as_millis(),
            renderer_ms,
            game_ms
        );
        // iMC (iOS): the start's watchdog stands down.
        #[cfg(target_os = "ios")]
        horizon_client_input::ios_hold::note_started();
        Ok(Some(app_hook::app_for_boxed(game)))
    }
}

/// `start_game`, in a frame of its own so `finish_game` stays small beneath it. `start_game` and
/// `Game::new_boxed` build the `Game` on the heap, so nothing here holds one by value.
#[inline(never)]
#[allow(clippy::too_many_arguments)]
fn start_boxed(
    res: &'static Arc<Resources>,
    pack: PackResources,
    gui: UiResources,
    options: Options,
    pack_error: Option<String>,
    audio: Audio,
    vanilla_root: PathBuf,
    started: Instant,
    rest_loader: Option<WorldRestLoader>,
    settings: Option<Settings>,
    prepared: Option<GameCpuResources>,
    client_applies: Vec<client_reload::PreparedClientReload>,
    entity_models: Option<Arc<horizon_client::mobs::EntityModelDocument>>,
) -> Result<Option<Box<Game<'static>>>> {
    start_game(
        res,
        pack,
        gui,
        options,
        pack_error,
        audio,
        vanilla_root,
        started,
        rest_loader,
        settings,
        prepared,
        client_applies,
        entity_models,
    )
}

/// What `finish` hands to `finish_game`: the values it made or took before the world renderer.
struct Handoff {
    options: Options,
    gui: UiResources,
    window: Arc<Window>,
    renderer: Box<Renderer>,
    handoff_at: Instant,
    renderer_ms: u128,
}

/// The application: the loading screen until the resources are ready, then
/// the game itself, on the same event loop and window.
pub(super) enum App {
    Loading(Box<Loading>),
    Ready(Box<dyn GameApp<'static>>),
    /// iMC (iOS, Play without closing the app): Quit Game took the engine back here. No game, no window, nothing
    /// loaded: the launcher is showing and the engine waits (waking every 50 ms) for the next Play, which builds a new
    /// `Loading` exactly as a first start does. Never entered unless the shell allowed it (`ios_hold`), so every
    /// other build and run only ever has the two states above (docs/IN_PROCESS_PLAY_DESIGN.md).
    Idle,
}

/// What a new `Loading` needs, kept from the first start of an armed (in-process) run, so Quit Game can come back
/// here and the next Play can start over. The main thread owns it (winit's loop), hence a thread-local.
#[derive(Clone)]
pub(super) struct Relaunch {
    pub(super) options: Options,
    pub(super) settings: Settings,
    pub(super) vanilla_root: PathBuf,
    pub(super) started: Instant,
}
thread_local! {
    static RELAUNCH: RefCell<Option<Relaunch>> = const { RefCell::new(None) };
}
/// Called once by the first start when the hold is armed.
pub(super) fn keep_relaunch(relaunch: Relaunch) {
    RELAUNCH.with(|slot| *slot.borrow_mut() = Some(relaunch));
}

/// Quit Game under the iOS in-process Play: end the game (or the loading screen) cleanly, drop it and its window, and
/// wait for the next Play. Its own frame so `about_to_wait`'s stays small (docs/IOS_CRASH_STACK.md).
#[inline(never)]
fn go_idle(app: &mut App, event_loop: &ActiveEventLoop) {
    if let App::Ready(game) = app {
        // The same clean stop the process end runs: pads closed, world saved (none is open at the title), reports.
        game.exiting(event_loop);
    }
    // Dropping the old value frees the game, its renderer and its window.
    *app = App::Idle;
    event_loop.set_control_flow(ControlFlow::WaitUntil(
        Instant::now() + std::time::Duration::from_millis(50),
    ));
    log::info!("Horizon: back to Idle (Quit Game), waiting for Play");
    if !horizon_client_input::ios_hold::enter_idle() {
        // The hold was cancelled: the app is leaving for good.
        event_loop.exit();
    }
}

/// Play was pressed while Idle: a new `Loading`, its window and boot renderer made now.
#[inline(never)]
fn play_again(app: &mut App, event_loop: &ActiveEventLoop) {
    let Some(r) = RELAUNCH.with(|slot| slot.borrow().clone()) else {
        log::error!("Horizon: Play while Idle, but the first start's options were not kept");
        event_loop.exit();
        return;
    };
    log::info!("Horizon: Play after Idle, loading again");
    // iMC (iOS): the settings as the files hold them now. `r.settings` is the app's start; the game session that just ended
    // saved its own changes, and the launcher may have changed more, so a Play after Quit Game started from stale values.
    let settings = Settings::load(&Game::options_path());
    match loading_app(r.options, settings, r.vanilla_root, None, r.started) {
        Ok(mut fresh) => {
            if let App::Loading(loading) = &mut fresh {
                loading.resumed(event_loop);
            }
            *app = fresh;
        }
        Err(e) => {
            log::error!("Horizon: could not start loading again: {e}");
            event_loop.exit();
        }
    }
}

impl ApplicationHandler for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        match self {
            App::Loading(loading) => loading.resumed(event_loop),
            App::Ready(game) => game.resumed(event_loop),
            App::Idle => {}
        }
    }
    fn suspended(&mut self, event_loop: &ActiveEventLoop) {
        if let App::Ready(game) = self {
            game.suspended(event_loop);
        }
    }
    fn memory_warning(&mut self, event_loop: &ActiveEventLoop) {
        if let App::Ready(game) = self {
            game.memory_warning(event_loop);
        }
    }
    fn window_event(&mut self, event_loop: &ActiveEventLoop, id: WindowId, event: WindowEvent) {
        match self {
            App::Loading(loading) => loading.window_event(event_loop, id, event),
            App::Ready(game) => game.window_event(event_loop, id, event),
            App::Idle => {}
        }
    }
    fn device_event(&mut self, event_loop: &ActiveEventLoop, id: DeviceId, event: DeviceEvent) {
        if let App::Ready(game) = self {
            game.device_event(event_loop, id, event);
        }
    }
    fn about_to_wait(&mut self, event_loop: &ActiveEventLoop) {
        enum Step {
            Waiting,
            Ready(Box<dyn GameApp<'static>>),
            Done,
            Failed(Box<dyn std::error::Error>),
            /// iMC (iOS): Quit Game under in-process Play.
            Idle,
            /// iMC (iOS): Play was pressed while Idle.
            Play,
        }
        let step = match self {
            App::Ready(game) => {
                game.about_to_wait(event_loop);
                if !horizon_client_input::ios_hold::take_quit_request() {
                    return;
                }
                Step::Idle
            }
            App::Idle => {
                if horizon_client_input::ios_hold::state()
                    == horizon_client_input::ios_hold::State::Released
                {
                    Step::Play
                } else {
                    // Nothing to draw or load: the launcher covers the screen. A few wake-ups a second.
                    event_loop.set_control_flow(ControlFlow::WaitUntil(
                        Instant::now() + std::time::Duration::from_millis(50),
                    ));
                    return;
                }
            }
            App::Loading(loading) => {
                loading.about_to_wait(event_loop);
                if loading.error.is_some() {
                    // iOS: `about_to_wait` above keeps the reason on screen; the loop is not asked to exit.
                    if !cfg!(target_os = "ios") {
                        event_loop.exit();
                    }
                    return;
                }
<<<<<<< b73497487e5c8a56ced61fd35c499fcced7ae01f
                if horizon_client_input::ios_hold::take_quit_request() {
                    Step::Idle
=======
                match if loading.menu.reload_packs
                    || !loading.ready_for_handoff()
                    || !loading.world_resources_done()
                {
                    None
>>>>>>> 3824754c2abdf4d0108d860ab12a3e75e1f0d185
                } else {
                    match if loading.menu.reload_packs || !loading.ready_for_handoff() {
                        None
                    } else {
                        loading.loaded.take()
                    } {
                        None => Step::Waiting,
                        Some(Err(e)) => Step::Failed(e.into()),
                        Some(Ok(loaded)) => match loading.finish(loaded) {
                            Ok(Some(game)) => Step::Ready(game),
                            Ok(None) => Step::Done,
                            Err(e) => Step::Failed(e),
                        },
                    }
                }
            }
        };
        match step {
            Step::Idle => go_idle(self, event_loop),
            Step::Play => play_again(self, event_loop),
            Step::Waiting => {}
            Step::Ready(game) => *self = App::Ready(game),
            Step::Done => event_loop.exit(),
            Step::Failed(e) => {
                if let App::Loading(loading) = self {
                    loading.error = Some(e);
                    // iOS: show the reason now, and keep showing it (`Loading::about_to_wait`).
                    #[cfg(target_os = "ios")]
                    if let Some(error) = &loading.error {
                        ios_hold_failure(error.to_string(), loading.window.as_ref(), event_loop);
                    }
                }
                #[cfg(not(target_os = "ios"))]
                event_loop.exit();
            }
        }
    }
    fn exiting(&mut self, event_loop: &ActiveEventLoop) {
        if let App::Ready(game) = self {
            game.exiting(event_loop);
        }
    }
}

/// Every launch reads the prepared game files (`horizon-prepare`'s output, whose
/// manifest is `horizon-resources.json`): without them, say where they were
/// looked for and how to get them, before a window or a loader starts. `get` is
/// the page a hook sends the player to (`horizon_hooks::engine::get_the_game`).
pub(super) fn missing_resources(
    root: &std::path::Path,
    get: Option<horizon_hooks::GetTheGame>,
) -> Option<String> {
    let shown = std::path::absolute(root).unwrap_or_else(|_| root.to_path_buf());
    if !root.join("horizon-resources.json").is_file() {
        let launcher = get.map_or(String::new(), |get| {
            format!(
                "Horizon is started from its launcher: download it at {} (Download). It needs \
                 your own Minecraft: Java Edition; the launcher signs you in and prepares the \
                 game files.\nDevelopers: ",
                get.address
            )
        });
        return Some(format!(
            "Horizon's prepared game files are missing: no horizon-resources.json in {}\n\
             {launcher}horizon-prepare --prepare, or pass --resources <folder>",
            shown.display(),
        ));
    }
    damaged_prepared(root).map(|problem| {
        format!(
            "Horizon's prepared game files are damaged: {problem} in {}\n\
             Prepare them again with the launcher, or: horizon-prepare --prepare",
            shown.display()
        )
    })
}

/// Which top-level prepared file a killed preparation or an interrupted copy
/// left unusable. The loader parses these before it can start; naming one
/// beats serde's bare "expected value at line 1 column 1".
pub(super) fn damaged_prepared(root: &std::path::Path) -> Option<String> {
    let manifest = root.join("horizon-resources.json");
    let bytes = std::fs::read(&manifest).ok()?;
    if bytes.iter().all(u8::is_ascii_whitespace) {
        return Some("horizon-resources.json is empty".into());
    }
    if serde_json::from_slice::<serde_json::Value>(&bytes).is_err() {
        return Some("horizon-resources.json is not valid JSON".into());
    }
    for entry in std::fs::read_dir(root).ok()?.flatten() {
        let path = entry.path();
        if path.extension() != Some(std::ffi::OsStr::new("json")) {
            continue;
        }
        if std::fs::metadata(&path).is_ok_and(|meta| meta.len() == 0) {
            return Some(format!("{} is empty", entry.file_name().to_string_lossy()));
        }
    }
    None
}

/// `Minecraft.<init>`: `startedCleanly` left false means the previous start
/// died before `onGameLoadFinished`. Vanilla then leaves fullscreen
/// ("resetting fullscreen mode") so a start that died on the display mode can
/// come back; the resource packs are rolled back only when their load fails
/// (`rollbackResourcePacks`), not here. True when the last start was unclean.
pub(super) fn unclean_start_recovery(settings: &mut Settings) -> bool {
    // Vanilla's field defaults true: only an explicit `false` is an unclean
    // start; an options file that never had the key is not one.
    let unclean = matches!(
        settings.file.get("startedCleanly"),
        Some(horizon_client::options_file::V::Bool(false))
    );
    if unclean {
        settings.fullscreen = false;
        settings.file.fullscreen_resolution = None;
        settings.horizon.msaa4x = false;
    }
    unclean
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unclean_start_recovery_resets_msaa4x() {
        let mut settings = Settings::default();
        settings.horizon.msaa4x = true;
        // Clean start leaves msaa4x untouched.
        assert!(!unclean_start_recovery(&mut settings));
        assert!(settings.horizon.msaa4x);

        // Unclean start resets msaa4x to false.
        settings.file.set(
            "startedCleanly",
            horizon_client::options_file::V::Bool(false),
        );
        assert!(unclean_start_recovery(&mut settings));
        assert!(!settings.horizon.msaa4x);
    }
}
