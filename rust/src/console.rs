//! Console colour abstraction: the 16-colour VGA palette as ANSI sequences.
pub const CLEAR: &str = "\x1b[2J\x1b[H";
pub const RESET: &str = "\x1b[0m";

/// Classic QBASIC palette, RGB.
pub fn rgb(n: u8) -> u32 {
    // returns 0x00BBGGRR
    let (r, g, b): (u32, u32, u32) = match n {
        0 => (0, 0, 0),
        1 => (0, 0, 170),
        2 => (0, 170, 0),
        3 => (0, 170, 170),
        4 => (170, 0, 0),
        5 => (170, 0, 170),
        6 => (170, 85, 0),
        7 => (170, 170, 170),
        8 => (85, 85, 85),
        9 => (85, 85, 255),
        10 => (85, 255, 85),
        11 => (85, 255, 255),
        12 => (255, 85, 85),
        13 => (255, 85, 255),
        14 => (255, 255, 85),
        _ => (255, 255, 255),
    };
    r | (g << 8) | (b << 16)
}

pub fn lookup_color(name: &str) -> Option<u8> {
    Some(match name {
        "black" => 0,
        "blue" => 1,
        "green" => 2,
        "cyan" => 3,
        "red" => 4,
        "magenta" => 5,
        "brown" => 6,
        "darkblue" => 1,
        "lightgray" => 7,
        "darkgray" => 8,
        "lightblue" => 9,
        "lightgreen" => 10,
        "lightcyan" => 11,
        "lightred" => 12,
        "lightmagenta" => 13,
        "yellow" => 14,
        "white" => 15,
        _ => return None,
    })
}

pub fn fg_sequence(n: u8) -> String {
    ansi(n, false)
}

pub fn bg_sequence(n: u8) -> String {
    ansi(n, true)
}

const ANSI_FG: [u8; 16] = [30, 34, 32, 36, 31, 35, 33, 37, 90, 94, 92, 96, 91, 95, 93, 97];

fn ansi(n: u8, background: bool) -> String {
    format!("\x1b[{}m", ANSI_FG[(n % 16) as usize] as u16 + if background { 10 } else { 0 })
}
