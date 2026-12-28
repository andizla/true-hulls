//! The tables: where the game (1.0.2.1) keeps them, its own numbers, and what they become.

/// What a look at a table found.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Found {
    /// The game's own numbers. They have been changed now.
    Games,
    /// The numbers this plugin sets.
    Ours,
    /// Anything else: left alone.
    Other,
}

/// A number that could not be written yet: its address, the game's number, ours.
pub type Left = (usize, f32, f32);

/// Four numbers of one record. Of a spray: the distance it is drawn to (m), the boat's speed (m/s) at which it starts and
/// at which it is full, and its size. Of a layer of foam: a small pair of numbers, only to know the layer by, and the pair
/// that makes the trail bigger.
pub type Row = [f32; 4];

pub struct Table {
    pub name: &'static str,
    /// Where the game keeps { pointer to a list of (key, record), number of records (u16) }.
    at: usize,
    /// Each record is a trail that holds its layers: { u32, number of layers (u32), pointer to them }.
    layers: bool,
    /// Where a Row's numbers are in a record (or a layer).
    fields: [usize; 4],
    games: &'static [Row],
    ours: fn(Row) -> Row,
}

pub const TABLES: [Table; 3] = [
    Table {
        name: "bow spray",
        at: 0x9E2_D880,
        layers: false,
        fields: [0x20, 0x24, 0x28, 0x4C],
        games: &[
            [300.0, 1.0, 20.0, 1.0], [400.0, 1.0, 15.0, 1.0], [300.0, 1.0, 20.0, 1.5], [300.0, 1.0, 20.0, 1.5], [500.0, 1.0, 18.0, 1.0],
            [100.0, 0.1, 7.0, 1.0], [400.0, 1.0, 25.0, 1.0], [200.0, 1.0, 20.0, 1.0], [400.0, 1.0, 16.0, 1.3], [500.0, 1.0, 18.0, 1.2],
            [400.0, 1.0, 16.0, 1.0], [300.0, 1.0, 20.0, 1.0], [400.0, 0.01, 5.0, 1.2], FAST, [300.0, 1.0, 25.0, 1.0],
        ],
        ours: |row| if same(&row, &FAST) { [row[0], row[1], 35.0, times(row[3], 1.8)] } else { [row[0], row[1], row[2], times(row[3], 1.6)] },
    },
    Table {
        name: "propeller spray",
        at: 0x9E2_D8C8,
        layers: false,
        fields: [0x04, 0x08, 0x0C, 0x20],
        games: &[
            [500.0, 1.0, 20.0, 1.0], [50.0, 1.0, 20.0, 1.0], [50.0, 0.0, 5.0, 1.0], [250.0, 1.0, 30.0, 1.0], [500.0, 1.0, 20.0, 1.0],
            [200.0, 1.0, 40.0, 1.0], [500.0, 1.0, 30.0, 1.0], [50.0, 0.0, 30.0, 1.0], [500.0, 1.0, 40.0, 1.0],
        ],
        ours: |row| [row[0], row[1], row[2], times(row[3], 1.2)],
    },
    Table {
        name: "foam trail",
        at: 0x90C_72F8,
        layers: true,
        fields: [0x30, 0x34, 0x38, 0x3C],
        games: &[
            [1.0, 1.5, 5.0, 4.0], [1.0, 1.5, 4.5, 3.5], [1.0, 1.0, 6.0, 6.0], [0.75, 1.0, 3.0, 2.0], [1.0, 1.0, 3.0, 4.0],
            [1.0, 1.0, 6.0, 6.0], [1.0, 1.0, 3.0, 5.0], [0.5, 1.0, 6.0, 6.0], [1.0, 1.0, 6.0, 6.0], [0.75, 1.0, 3.0, 2.0],
            [1.0, 1.0, 3.0, 4.0], [1.0, 1.0, 6.0, 6.0], [1.0, 1.0, 5.0, 4.0], [0.5, 1.5, 5.0, 5.0], [1.0, 1.0, 8.0, 8.0],
            [1.0, 1.0, 3.5, 3.5], [1.0, 1.0, 3.0, 5.0], [1.0, 1.0, 3.5, 8.0], [0.3, 0.3, 3.0, 3.0], [0.2, 0.5, 2.0, 4.0],
            [0.2, 0.2, 4.0, 6.0], [1.0, 1.0, 4.0, 4.0], [1.0, 1.5, 4.5, 3.5], [3.0, 3.0, 6.0, 6.0], [0.5, 0.5, 4.0, 4.0],
            [1.0, 1.5, 4.0, 6.0], [2.0, 2.0, 4.0, 4.0],
        ],
        ours: |row| [row[0], row[1], times(row[2], 2.0), times(row[3], 2.0)],
    },
];

/// The bow of the fast boats (Blade 500, Speeder 700 GT, Clarion and four more). Its spray is full at a higher speed than
/// the game's, so that it keeps growing for longer, and it is a little bigger than the others' in the end.
const FAST: Row = [120.0, 1.0, 20.0, 0.9];

fn times(a: f32, b: f64) -> f32 {
    (a as f64 * b) as f32
}

fn same(a: &Row, b: &Row) -> bool {
    a.iter().zip(b).all(|(a, b)| (a - b).abs() < 1e-3)
}

/// The size of a layer of foam in memory.
const LAYER: usize = 0x88;

/// Whether both have the same rows, in any order.
fn alike(a: &[Row], b: &[Row]) -> bool {
    let mut left = b.to_vec();
    a.len() == b.len() && a.iter().all(|row| left.iter().position(|other| same(row, other)).map(|n| left.swap_remove(n)).is_some())
}

impl Table {
    /// The records' addresses; None while the game has not loaded them.
    pub fn records(&self, game: usize) -> Option<Vec<usize>> {
        let head = memory::read::<16>(game.checked_add(self.at)?)?;
        let (list, count) = (usize_at(&head, 0)?, usize_at(&head, 8)? & 0xFFFF);
        if list == 0 || count == 0 || count > 256 {
            return None;
        }
        let entry = |n: usize| usize_at(&memory::read::<16>(list.checked_add(16 * n)?)?, 8);
        let records = (0..count).map(entry).collect::<Option<Vec<usize>>>()?;
        if !self.layers {
            return Some(records);
        }
        let mut all = Vec::new();
        for trail in records {
            let trail = memory::read::<16>(trail)?;
            let (count, first) = (usize_at(&trail, 0)? >> 32, usize_at(&trail, 8)?);
            all.extend((0..count.min(16)).map(|n| first.wrapping_add(n * LAYER)));
        }
        (!all.is_empty()).then_some(all)
    }

    /// The numbers of all records; None if one of them cannot be read at the moment.
    pub fn read(&self, records: &[usize]) -> Option<Vec<Row>> {
        records.iter().map(|&record| self.row(record)).collect()
    }

    fn row(&self, record: usize) -> Option<Row> {
        let mut bytes = [0; 0x50];
        // No further than the last number: there may be nothing behind the record.
        memory::fill(record, bytes.get_mut(..self.fields[3] + 4)?).then_some(())?;
        let mut row = [0.0; 4];
        for (value, field) in row.iter_mut().zip(self.fields) {
            *value = f32::from_le_bytes(bytes.get(field..field + 4)?.try_into().ok()?);
        }
        Some(row)
    }

    /// Sets the numbers if they are all the game's own. What could not be written is added to `left`. None if the table
    /// cannot be read at the moment.
    pub fn apply(&self, records: &[usize], left: &mut Vec<Left>) -> Option<Found> {
        let now = self.read(records)?;
        if alike(&now, self.games) {
            for (&record, row) in records.iter().zip(&now) {
                for ((value, old), field) in (self.ours)(*row).into_iter().zip(*row).zip(self.fields) {
                    if value != old {
                        left.push((record.wrapping_add(field), old, value));
                    }
                }
            }
            write(left);
            return Some(Found::Games);
        }
        let ours: Vec<Row> = self.games.iter().map(|&row| (self.ours)(row)).collect();
        Some(if alike(&now, &ours) { Found::Ours } else { Found::Other })
    }
}

/// Writes what is left to write, and keeps what cannot be written now. A number that is no longer the game's is let go.
pub fn write(left: &mut Vec<Left>) {
    left.retain(|&(at, old, new)| match memory::read::<4>(at) {
        Some(now) if now == old.to_le_bytes() => !memory::write(at, new),
        Some(_) => false,
        None => true,
    });
}

fn usize_at(bytes: &[u8], at: usize) -> Option<usize> {
    Some(usize::from_le_bytes(bytes.get(at..at + 8)?.try_into().ok()?))
}

/// The game's memory, by way of Windows: an address that is not there gives None and not a crash. (Asking VirtualQuery
/// first is slow where the memory is one big piece.)
mod memory {
    use std::ffi::c_void;

    #[link(name = "kernel32")]
    extern "system" {
        fn GetCurrentProcess() -> *mut c_void;
        fn ReadProcessMemory(process: *mut c_void, from: *const c_void, to: *mut c_void, size: usize, done: *mut usize) -> i32;
        fn WriteProcessMemory(process: *mut c_void, to: *mut c_void, from: *const c_void, size: usize, done: *mut usize) -> i32;
    }

    pub fn read<const N: usize>(address: usize) -> Option<[u8; N]> {
        let mut bytes = [0; N];
        fill(address, &mut bytes).then_some(bytes)
    }

    pub fn fill(address: usize, bytes: &mut [u8]) -> bool {
        let mut done = 0;
        // SAFETY: Windows checks the address; the buffer has the size given.
        let good = unsafe { ReadProcessMemory(GetCurrentProcess(), address as *const c_void, bytes.as_mut_ptr().cast(), bytes.len(), &mut done) } != 0;
        good && done == bytes.len()
    }

    pub fn write(address: usize, value: f32) -> bool {
        let (bytes, mut done) = (value.to_le_bytes(), 0);
        // SAFETY: Windows checks the address; the address is that of a number of the game's, read just before.
        let good = unsafe { WriteProcessMemory(GetCurrentProcess(), address as *mut c_void, bytes.as_ptr().cast(), 4, &mut done) } != 0;
        good && done == 4
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A table as the game keeps it: the list, and each record on its own.
    struct Fake {
        records: Vec<Box<[f32; 32]>>,
    }
    impl Fake {
        fn new(table: &Table, rows: &[Row]) -> Self {
            let record = |row: &Row| {
                let mut r = Box::new([7.0; 32]);
                for (v, f) in row.iter().zip(table.fields) {
                    r[f / 4] = *v;
                }
                r
            };
            Self { records: rows.iter().map(record).collect() }
        }
        fn at(&self) -> Vec<usize> {
            self.records.iter().map(|r| r.as_ptr() as usize).collect()
        }
    }

    #[test]
    fn the_games_numbers_are_changed_once() {
        for table in &TABLES {
            let mut rows = table.games.to_vec();
            rows.reverse(); // the game sorts them by key
            let fake = Fake::new(table, &rows);
            assert_eq!(table.apply(&fake.at(), &mut Vec::new()), Some(Found::Games), "{}", table.name);
            let wish: Vec<Row> = rows.iter().map(|&r| (table.ours)(r)).collect();
            assert_eq!(table.read(&fake.at()), Some(wish.clone()), "{}", table.name);
            assert_eq!(table.apply(&fake.at(), &mut Vec::new()), Some(Found::Ours), "{}", table.name);
            assert_eq!(table.read(&fake.at()), Some(wish.clone()), "{}", table.name);
            let others = fake.records.iter().flat_map(|r| r.iter().enumerate().filter(|(n, _)| !table.fields.contains(&(n * 4))));
            assert!(others.into_iter().all(|(_, v)| *v == 7.0), "nothing else is touched");
        }
    }

    #[test]
    fn anything_else_is_left_alone() {
        for table in &TABLES {
            for change in 0..3 {
                let mut rows = table.games.to_vec();
                match change {
                    0 => rows[3][3] = 2.5,
                    1 => drop(rows.pop()),
                    _ => rows[0][0] = f32::NAN,
                }
                let fake = Fake::new(table, &rows);
                assert_eq!(table.apply(&fake.at(), &mut Vec::new()), Some(Found::Other));
                assert_eq!(format!("{:?}", table.read(&fake.at()).unwrap()), format!("{rows:?}"));
            }
        }
    }

    #[test]
    fn the_sizes() {
        let bow = &TABLES[0];
        assert_eq!((bow.ours)(FAST), [120.0, 1.0, 35.0, 1.62]);
        assert_eq!((bow.ours)([300.0, 1.0, 20.0, 1.0]), [300.0, 1.0, 20.0, 1.6]);
        assert_eq!((TABLES[1].ours)([500.0, 1.0, 20.0, 1.0]), [500.0, 1.0, 20.0, 1.2]);
        assert_eq!((TABLES[2].ours)([1.0, 1.5, 5.0, 4.0]), [1.0, 1.5, 10.0, 8.0]);
        assert_eq!(TABLES.map(|t| t.games.len()), [15, 9, 27]);
    }

    #[test]
    fn memory_that_is_not_there_is_not_used() {
        assert_eq!(memory::read::<4>(0), None);
        assert_eq!(memory::read::<16>(usize::MAX - 7), None);
        assert!(!memory::write(0x10, 1.0));
        assert_eq!(TABLES[0].records(0x1000), None);
        let (table, mut left) = (&TABLES[0], Vec::new());
        let mut at = Fake::new(table, table.games).at();
        at[3] = 0x10;
        assert_eq!((table.apply(&at, &mut left), left.len()), (None, 0), "one record cannot be read: not now");
    }

    #[test]
    fn what_could_not_be_written_is_written_later() {
        let numbers = Box::new([1.0f32, 1.0, 5.0]);
        let at = |n: usize| &numbers[n] as *const f32 as usize;
        let mut left = vec![(at(0), 1.0, 2.0), (0x10, 1.0, 2.0), (at(2), 1.0, 2.0)];
        write(&mut left);
        assert_eq!(left, [(0x10, 1.0, 2.0)], "the one that is not there stays, the one that is not the game's goes");
        assert_eq!(memory::read::<12>(at(0)), Some([2.0f32, 1.0, 5.0].map(f32::to_le_bytes).concat().try_into().unwrap()));
    }
}
