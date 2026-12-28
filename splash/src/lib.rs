//! True Hulls, the splashes: a VISE plugin that makes the spray of boats bigger. Part of True Hulls.
//! Copyright (C) 2026 thereal10. SPDX-License-Identifier: AGPL-3.0-or-later
//!
//! The game keeps the size of each spray in tables it loads at the start. This changes those numbers in memory, once the
//! game has loaded them, and only when they are exactly the game's own. No file is changed: without this plugin the next
//! start of the game has its own splashes again. The tables are in splash.rs.
mod splash;

use splash::{Found, Left, Table, TABLES};
use std::ffi::c_void;
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

/// The one version of the game whose tables are known: 1.0.2.1.
const GAME_STAMP: u32 = 0x6AF7_83D4;
const GAME_SIZE: u64 = 184_995_840;
/// Seconds between two looks at the tables, until all are set and after that. The game can load them again.
const SOON: f64 = 1.0;
const LATER: f64 = 5.0;

// VISE's plugin interface (its vise.h, MIT), as far as it is used here.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct Text(*const u8, usize);
impl Text {
    const fn new(text: &'static str) -> Self {
        Self(text.as_ptr(), text.len())
    }
}
#[repr(C)]
pub struct Image {
    pub size: u32,
    pub stamp: u32,
    pub base: u64,
    pub image_size: u64,
    pub build: Text,
}
pub type Tick = unsafe extern "C" fn(*mut c_void, f64);
#[repr(C)]
pub struct Host {
    pub size: u32,
    pub major: u16,
    pub minor: u16,
    pub ctx: *mut c_void,
    pub log: unsafe extern "C" fn(*mut c_void, i32, Text),
    pub register_tick: unsafe extern "C" fn(*mut c_void, Tick, *mut c_void, *mut u64) -> i32,
    pub unregister_tick: unsafe extern "C" fn(*mut c_void, u64) -> i32,
    pub not_used: [usize; 7],
    pub target_image: unsafe extern "C" fn(*mut c_void, *mut Image) -> i32,
}
#[repr(C)]
pub struct Info {
    pub size: u32,
    pub major: u16,
    pub minor: u16,
    pub name: Text,
    pub version: Text,
    pub author: Text,
}
const OK: i32 = 0;
const INVALID: i32 = 1;
const WRONG_ABI: i32 = 2;
const INFO: i32 = 2;
const WARN: i32 = 3;

static TICK: AtomicU64 = AtomicU64::new(0);

struct State {
    host: *const Host,
    wait: f64,
    /// The start of the game in memory, once it is known to be the right version.
    game: Option<usize>,
    off: bool,
    tables: [Known; TABLES.len()],
}

/// What is known of one table.
#[derive(Default)]
struct Known {
    last: Option<Found>,
    said: Option<Found>,
    records: Vec<usize>,
    left: Vec<Left>,
}

impl State {
    fn log(&self, level: i32, line: &str) {
        let line = format!("true hulls splash: {line}");
        // SAFETY: VISE's own function; it reads the line during the call only.
        unsafe { ((*self.host).log)((*self.host).ctx, level, Text(line.as_ptr(), line.len())) }
    }

    /// Whether every table is as it should be.
    fn look(&mut self) -> bool {
        let Some(game) = self.game.or_else(|| self.find()) else { return false };
        self.game = Some(game);
        let mut tables = std::mem::take(&mut self.tables);
        for (table, known) in TABLES.iter().zip(&mut tables) {
            self.table(game, table, known);
        }
        self.tables = tables;
        self.tables.iter().all(|known| known.last == Some(Found::Ours) && known.left.is_empty())
    }

    fn table(&self, game: usize, table: &Table, known: &mut Known) {
        let Some(records) = table.records(game) else { return };
        if records != known.records {
            (known.records, known.left) = (records, Vec::new());
        }
        if !known.left.is_empty() {
            return splash::write(&mut known.left);
        }
        let Some(found) = table.apply(&known.records, &mut known.left) else { return };
        // Other numbers count once two looks in a row find them: the game may be in the middle of loading the table.
        if known.said != Some(found) && (found != Found::Other || known.last == Some(found)) {
            self.tell(table, found, &known.records);
            known.said = Some(found);
        }
        known.last = Some(found);
        if found == Found::Games {
            // Found as ours at the next look: that is no news.
            known.said = Some(Found::Ours);
        }
    }

    fn tell(&self, table: &Table, found: Found, records: &[usize]) {
        match found {
            Found::Games => self.log(INFO, &format!("{}: set ({} records)", table.name, records.len())),
            Found::Ours => self.log(INFO, &format!("{}: already at these sizes", table.name)),
            Found::Other => self.log(WARN, &format!("{}: left alone, another mod or game version has other numbers: {:?}", table.name, table.read(records).unwrap_or_default())),
        }
    }

    fn find(&mut self) -> Option<usize> {
        let mut image = Image { size: size_of::<Image>() as u32, stamp: 0, base: 0, image_size: 0, build: Text::new("") };
        // SAFETY: VISE's own function, with a struct of the size it names.
        if unsafe { ((*self.host).target_image)((*self.host).ctx, &mut image) } != OK {
            return None;
        }
        if (image.stamp, image.image_size) != (GAME_STAMP, GAME_SIZE) {
            self.off = true;
            self.log(WARN, "off: made for game version 1.0.2.1 only");
            return None;
        }
        Some(image.base as usize)
    }
}

unsafe extern "C" fn tick(state: *mut c_void, seconds: f64) {
    // SAFETY: the pointer given to register_tick. VISE calls ticks one at a time.
    let state = &mut *state.cast::<State>();
    state.wait -= seconds;
    if !state.off && state.wait <= 0.0 {
        state.wait = if state.look() { LATER } else { SOON };
    }
}

/// # Safety
/// Called by VISE, with its own table and a struct to fill in.
#[no_mangle]
pub unsafe extern "C" fn vise_plugin_init(host: *const Host, info: *mut Info) -> i32 {
    if host.is_null() || info.is_null() {
        return INVALID;
    }
    if (*host).major != 1 || (*host).minor < 2 || ((*host).size as usize) < size_of::<Host>() {
        return WRONG_ABI;
    }
    let (name, version, author) = (Text::new("True Hulls splash"), Text::new(env!("CARGO_PKG_VERSION")), Text::new("thereal10"));
    info.write(Info { size: size_of::<Info>() as u32, major: 1, minor: 2, name, version, author });
    let state = Box::into_raw(Box::new(State { host, wait: 0.0, game: None, off: false, tables: Default::default() }));
    let mut handle = 0;
    let status = ((*host).register_tick)((*host).ctx, tick, state.cast(), &mut handle);
    if status == OK {
        TICK.store(handle, Relaxed);
    }
    status
}

/// # Safety
/// Called by VISE before it lets go of the plugin.
#[no_mangle]
pub unsafe extern "C" fn vise_plugin_shutdown(host: *const Host) {
    let handle = TICK.swap(0, Relaxed);
    if handle != 0 && !host.is_null() {
        ((*host).unregister_tick)((*host).ctx, handle);
    }
}
