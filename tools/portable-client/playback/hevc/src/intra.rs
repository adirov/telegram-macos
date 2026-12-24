use crate::{
    frame::{Plane, Sample},
    tools::{Tool, used, used_if},
};

pub const PLANAR: u8 = 0;
pub const DC: u8 = 1;
pub const HORIZONTAL: u8 = 10;
pub const VERTICAL: u8 = 26;

const STEPS: [i32; 35] = [
    0, 0, 32, 26, 21, 17, 13, 9, 5, 2, 0, -2, -5, -9, -13, -17, -21, -26, -32, -26, -21, -17, -13, -9, -5, -2, 0, 2, 5, 9, 13, 17, 21, 26, 32,
];
const INVERSE_STEPS: [i32; 15] = [-4096, -1638, -910, -630, -482, -390, -315, -256, -315, -390, -482, -630, -910, -1638, -4096];

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Near {
    pub left: u32,
    pub corner: bool,
    pub top: u32,
}

pub struct Site {
    pub x: usize,
    pub y: usize,
    pub log2: usize,
    pub unit: usize,
    pub is_luma: bool,
    pub depth: u32,
    pub is_strong: bool,
}

type Line<P> = [P; 129];

pub fn likely(left: u8, above: u8) -> [u8; 3] {
    if left != above {
        let third = [PLANAR, DC, VERTICAL].into_iter().find(|mode| *mode != left && *mode != above);
        return [left, above, third.unwrap_or(VERTICAL)];
    }
    if left < 2 { [PLANAR, DC, VERTICAL] } else { [left, 2 + (left + 29) % 32, 2 + (left - 2 + 1) % 32] }
}

pub fn remaining(mut likely: [u8; 3], mut mode: u8) -> u8 {
    likely.sort_unstable();
    for candidate in likely {
        mode += u8::from(mode >= candidate);
    }
    mode
}

fn gather<P: Sample>(plane: &Plane<P>, site: &Site, near: Near, line: &mut Line<P>) {
    let size = 1 << site.log2;
    let units = 2 * size / site.unit;
    let (x, y) = (site.x, site.y);
    let full = (1u64 << units) as u32 - 1;
    if near.left == 0 && near.top == 0 && !near.corner {
        used(Tool::IntraNoNeighbours);
        line[..4 * size + 1].fill(P::cut(1 << (site.depth - 1)));
        return;
    }
    for unit in (0..units).filter(|unit| near.left >> unit & 1 == 1) {
        for step in unit * site.unit..(unit + 1) * site.unit {
            line[2 * size - 1 - step] = plane.data[(y + step) * plane.stride + x - 1];
        }
    }
    if near.corner {
        line[2 * size] = plane.data[(y - 1) * plane.stride + x - 1];
    }
    if near.top == full {
        line[2 * size + 1..4 * size + 1].copy_from_slice(plane.row(x, y - 1, 2 * size));
    } else {
        for unit in (0..units).filter(|unit| near.top >> unit & 1 == 1) {
            let at = unit * site.unit;
            line[2 * size + 1 + at..][..site.unit].copy_from_slice(plane.row(x + at, y - 1, site.unit));
        }
    }
    if near.left == full && near.corner && near.top == full {
        return;
    }
    let is_ready = |at: usize| match at.cmp(&(2 * size)) {
        std::cmp::Ordering::Less => near.left >> ((2 * size - 1 - at) / site.unit) & 1 == 1,
        std::cmp::Ordering::Equal => near.corner,
        std::cmp::Ordering::Greater => near.top >> ((at - 2 * size - 1) / site.unit) & 1 == 1,
    };
    let first = (0..4 * size + 1).find(|at| is_ready(*at)).unwrap_or(0);
    let mut value = line[first];
    for at in 0..4 * size + 1 {
        if at > first && is_ready(at) {
            value = line[at];
        } else {
            line[at] = value;
        }
    }
}

fn smooth<P: Sample>(site: &Site, line: &mut Line<P>) {
    let size = 1 << site.log2;
    let source = *line;
    let count = 4 * size + 1;
    let [start, corner, end] = [source[0], source[2 * size], source[count - 1]].map(P::int);
    if site.is_strong && site.is_luma && size == 32 {
        let limit = 1 << (site.depth - 5);
        let is_flat = |end: i32, middle: P| (corner + end - 2 * middle.int()).abs() < limit;
        if is_flat(start, source[size]) && is_flat(end, source[3 * size]) {
            used(Tool::IntraStrongSmoothing);
            for step in 1..64 {
                line[step] = P::cut(((64 - step as i32) * start + step as i32 * corner + 32) >> 6);
                line[64 + step] = P::cut(((64 - step as i32) * corner + step as i32 * end + 32) >> 6);
            }
            return;
        }
    }
    used(Tool::IntraSmoothing);
    for (out, near) in line[1..count - 1].iter_mut().zip(source[..count].windows(3)) {
        *out = P::cut((near[0].int() + 2 * near[1].int() + near[2].int() + 2) >> 2);
    }
}

pub fn predict<P: Sample>(plane: &mut Plane<P>, site: &Site, near: Near, mode: u8) {
    let size = 1usize << site.log2;
    let mut line = [P::default(); 129];
    gather(plane, site, near, &mut line);
    if site.is_luma && size > 4 && mode != DC {
        let distance = mode.abs_diff(VERTICAL).min(mode.abs_diff(HORIZONTAL));
        if distance > [7, 1, 0][site.log2 - 3] {
            smooth(site, &mut line);
        }
    }
    match mode {
        PLANAR => planar(plane, site, &line),
        DC => flat(plane, site, &line),
        _ => angular(plane, site, &line, mode.min(34)),
    }
}

fn planar<P: Sample>(plane: &mut Plane<P>, site: &Site, line: &Line<P>) {
    used(Tool::IntraPlanar);
    let size = 1usize << site.log2;
    let (left, top) = (&line[..2 * size], &line[2 * size + 1..]);
    let (below, right) = (left[size - 1].int(), top[size].int());
    let top = &top[..size];
    for y in 0..size {
        let start = left[2 * size - 1 - y].int();
        let down = (y + 1) as i32;
        for (x, (out, above)) in plane.row_mut(site.x, site.y + y, size).iter_mut().zip(top).enumerate() {
            let along = (x + 1) as i32;
            let sum = (size as i32 - along) * start + along * right + (size as i32 - down) * above.int() + down * below;
            *out = P::cut((sum + size as i32) >> (site.log2 + 1));
        }
    }
}

fn flat<P: Sample>(plane: &mut Plane<P>, site: &Site, line: &Line<P>) {
    used(Tool::IntraDc);
    let size = 1usize << site.log2;
    let (left, top) = (&line[size..2 * size], &line[2 * size + 1..3 * size + 1]);
    let sum: i32 = left.iter().chain(top).map(|sample| sample.int()).sum();
    let value = (sum + size as i32) >> (site.log2 + 1);
    for y in 0..size {
        plane.row_mut(site.x, site.y + y, size).fill(P::cut(value));
    }
    if site.is_luma && size < 32 {
        for (out, above) in plane.row_mut(site.x, site.y, size).iter_mut().zip(top) {
            *out = P::cut((above.int() + 3 * value + 2) >> 2);
        }
        for y in 1..size {
            plane.row_mut(site.x, site.y + y, 1)[0] = P::cut((left[size - 1 - y].int() + 3 * value + 2) >> 2);
        }
        plane.row_mut(site.x, site.y, 1)[0] = P::cut((left[size - 1].int() + 2 * value + top[0].int() + 2) >> 2);
    }
}

fn angular<P: Sample>(plane: &mut Plane<P>, site: &Site, line: &Line<P>, mode: u8) {
    let size = 1usize << site.log2;
    let corner = 2 * size;
    let is_vertical = mode >= 18;
    let step = STEPS[usize::from(mode)];
    used(match (mode, step < 0) {
        (HORIZONTAL, _) => Tool::IntraHorizontal,
        (VERTICAL, _) => Tool::IntraVertical,
        (_, true) => Tool::IntraAngularNegative,
        _ => Tool::IntraAngular,
    });
    let main = |at: usize| if is_vertical { line[corner + at] } else { line[corner - at] };
    let mut around = [P::default(); 97];
    let reach = if step < 0 { size } else { 2 * size };
    for (at, out) in around[32..=32 + reach].iter_mut().enumerate() {
        *out = main(at);
    }
    let furthest = (size as i32 * step) >> 5;
    if furthest < -1 {
        let inverse = INVERSE_STEPS[usize::from(mode) - 11];
        for at in furthest..0 {
            let side = ((at * inverse + 128) >> 8) as usize;
            around[(32 + at) as usize] = if is_vertical { line[corner - side] } else { line[corner + side] };
        }
    }
    let mut turned = [P::default(); 1024];
    for y in 0..size {
        let offset = (y as i32 + 1) * step;
        let (whole, part) = (offset >> 5, offset & 31);
        let source = &around[(33 + whole) as usize..];
        let out = if is_vertical { plane.row_mut(site.x, site.y + y, size) } else { &mut turned[y * size..(y + 1) * size] };
        if part == 0 {
            out.copy_from_slice(&source[..size]);
        } else {
            for (out, (near, far)) in out.iter_mut().zip(source[..size].iter().zip(&source[1..=size])) {
                *out = P::cut(((32 - part) * near.int() + part * far.int() + 16) >> 5);
            }
        }
    }
    let has_edge = step == 0 && site.is_luma && size < 32;
    let most = (1 << site.depth) - 1;
    let edge = |at: usize| {
        let side = if is_vertical { line[corner - 1 - at] } else { line[corner + 1 + at] };
        P::cut((main(1).int() + ((side.int() - line[corner].int()) >> 1)).clamp(0, most))
    };
    if is_vertical {
        for y in (0..size).filter(|_| has_edge) {
            plane.row_mut(site.x, site.y + y, 1)[0] = edge(y);
        }
        return;
    }
    for (x, out) in turned[..size].iter_mut().enumerate().filter(|_| has_edge) {
        *out = edge(x);
    }
    for y in 0..size {
        for (x, out) in plane.row_mut(site.x, site.y + y, size).iter_mut().enumerate() {
            *out = turned[x * size + y];
        }
    }
}

pub fn chroma_mode(code: u32, luma: u8) -> u8 {
    let mode = match code {
        0 => PLANAR,
        1 => VERTICAL,
        2 => HORIZONTAL,
        3 => DC,
        _ => {
            used(Tool::IntraChromaDerived);
            return luma;
        }
    };
    used_if(mode == luma, Tool::IntraChromaMode34);
    used_if(mode != luma, Tool::IntraChromaExplicit);
    if mode == luma { 34 } else { mode }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn likely_modes_are_distinct() {
        assert_eq!(likely(0, 0), [0, 1, 26]);
        assert_eq!(likely(10, 10), [10, 9, 11]);
        assert_eq!(likely(2, 2), [2, 33, 3]);
        assert_eq!(likely(34, 34), [34, 33, 3]);
        assert_eq!(likely(0, 1), [0, 1, 26]);
        assert_eq!(likely(26, 0), [26, 0, 1]);
        assert_eq!(remaining([26, 0, 1], 0), 2);
        assert_eq!(remaining([26, 0, 1], 31), 34);
        assert_eq!(chroma_mode(1, 26), 34);
        assert_eq!(chroma_mode(4, 17), 17);
    }

    #[test]
    fn missing_neighbours_take_the_nearest_value() {
        let plane = Plane { data: (0..64u8).collect(), stride: 8, width: 8, height: 8 };
        let site = Site { x: 4, y: 4, log2: 2, unit: 4, is_luma: true, depth: 8, is_strong: false };
        let mut line = [0; 129];
        gather(&plane, &site, Near { left: 1, corner: false, top: 0 }, &mut line);
        assert_eq!(line[..17], [59, 59, 59, 59, 59, 51, 43, 35, 35, 35, 35, 35, 35, 35, 35, 35, 35]);
        gather(&plane, &site, Near { left: 0, corner: false, top: 1 }, &mut line);
        assert_eq!(line[..17], [28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 29, 30, 31, 31, 31, 31, 31]);
    }

    #[test]
    fn a_flat_neighbourhood_stays_flat_in_every_mode() {
        for log2 in 2..=5 {
            for mode in 0..35 {
                let mut plane = Plane { data: vec![77u16; 96 * 96], stride: 96, width: 96, height: 96 };
                plane.fill(32, 32, 1 << log2, 1 << log2, 0);
                let site = Site { x: 32, y: 32, log2, unit: 4, is_luma: true, depth: 10, is_strong: true };
                let units = (1u64 << (2 << log2 >> 2)) as u32 - 1;
                predict(&mut plane, &site, Near { left: units, corner: true, top: units }, mode);
                assert!(plane.data.iter().all(|sample| *sample == 77), "{log2} {mode}");
            }
        }
    }
}
