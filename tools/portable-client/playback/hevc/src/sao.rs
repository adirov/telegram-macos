use crate::{
    frame::{Frame, Plane, Sample},
    grid::Grid,
    layout::Layout,
    params::{Pps, Sps},
    tools::{Tool, used, used_if},
};

struct Lines<P> {
    data: Vec<P>,
    stride: usize,
}

struct Part {
    x: usize,
    y: usize,
    width: usize,
    height: usize,
}

pub fn picture<P: Sample>(frame: &mut Frame<P>, grid: &Grid, layout: &Layout, sps: &Sps, pps: &Pps) {
    if grid.sao.iter().all(|sao| sao.kind == [0; 3]) {
        return;
    }
    let has_lossless = pps.has_bypass || sps.pcm.as_ref().is_some_and(|pcm| pcm.is_final);
    for (index, plane) in frame.planes.iter_mut().enumerate() {
        let half = usize::from(index > 0);
        let size = 1usize << sps.ctb >> half;
        let stride = plane.width + 2;
        let mut lines = Lines { data: vec![P::default(); stride * (size + 2)], stride };
        let mut above = vec![P::default(); plane.width];
        for row in 0..layout.rows {
            let height = size.min(plane.height - row * size);
            let places = row * layout.columns..(row + 1) * layout.columns;
            let next = plane.row(0, row * size + height - 1, plane.width).to_vec();
            if grid.sao[places.clone()].iter().any(|sao| sao.kind[index] != 0) {
                lines.data[1..=plane.width].copy_from_slice(&above);
                for (line, y) in (row * size..(row * size + height + 1).min(plane.height)).enumerate() {
                    lines.data[(line + 1) * stride + 1..][..plane.width].copy_from_slice(plane.row(0, y, plane.width));
                }
                for (column, place) in places.enumerate() {
                    let part = Part { x: column * size, y: row * size, width: size.min(plane.width - column * size), height };
                    match grid.sao[place].kind[index] {
                        0 => continue,
                        1 => band(plane, &lines, &part, grid, place, index, sps.depth[half]),
                        _ => {
                            edge(plane, &lines, &part, grid, place, index, sps.depth[half]);
                            keep_borders(plane, &lines, &part, grid.sao[place].place[index], |x, y| is_usable(grid, layout, pps, place, x, y));
                        }
                    }
                    if has_lossless {
                        keep_lossless(plane, &lines, &part, grid, half);
                    }
                }
            }
            above = next;
        }
    }
}

fn is_usable(grid: &Grid, layout: &Layout, pps: &Pps, place: usize, x: isize, y: isize) -> bool {
    let (column, row) = ((place % layout.columns) as isize + x, (place / layout.columns) as isize + y);
    if column < 0 || row < 0 || column as usize >= layout.columns || row as usize >= layout.rows {
        return false;
    }
    let other = row as usize * layout.columns + column as usize;
    if layout.tile[other] != layout.tile[place] && pps.tiles.as_ref().is_some_and(|tiles| !tiles.is_filtered_across) {
        return false;
    }
    if grid.starts[other] == grid.starts[place] {
        return true;
    }
    let later = if layout.order[other] > layout.order[place] { other } else { place };
    grid.slices[grid.applied[later] as usize].is_filtered_across
}

impl<P: Sample> Lines<P> {
    fn row(&self, part: &Part, line: usize, shift: usize) -> &[P] {
        &self.data[line * self.stride + part.x + shift..][..part.width]
    }
}

fn band<P: Sample>(plane: &mut Plane<P>, lines: &Lines<P>, part: &Part, grid: &Grid, place: usize, index: usize, depth: u32) {
    used(Tool::SaoBand);
    used_if(depth > 8, Tool::SaoTenBit);
    let sao = &grid.sao[place];
    let mut table = [0i32; 32];
    for (step, offset) in sao.offsets[index].iter().enumerate() {
        table[(usize::from(sao.place[index]) + step) & 31] = i32::from(*offset);
    }
    let most = (1 << depth) - 1;
    for y in 0..part.height {
        for (out, sample) in plane.row_mut(part.x, part.y + y, part.width).iter_mut().zip(lines.row(part, y + 1, 1)) {
            let value = sample.int();
            *out = P::cut((value + table[(value >> (depth - 5)) as usize & 31]).clamp(0, most));
        }
    }
}

fn edge<P: Sample>(plane: &mut Plane<P>, lines: &Lines<P>, part: &Part, grid: &Grid, place: usize, index: usize, depth: u32) {
    let sao = &grid.sao[place];
    used([Tool::SaoEdge0, Tool::SaoEdge90, Tool::SaoEdge135, Tool::SaoEdge45][usize::from(sao.place[index] & 3)]);
    used_if(depth > 8, Tool::SaoTenBit);
    let [a, b, c, d] = sao.offsets[index].map(i32::from);
    let most = (1 << depth) - 1;
    for y in 0..part.height {
        let (before, after) = match sao.place[index] {
            0 => (lines.row(part, y + 1, 0), lines.row(part, y + 1, 2)),
            1 => (lines.row(part, y, 1), lines.row(part, y + 2, 1)),
            2 => (lines.row(part, y, 0), lines.row(part, y + 2, 2)),
            _ => (lines.row(part, y, 2), lines.row(part, y + 2, 0)),
        };
        let here = lines.row(part, y + 1, 1);
        let out = plane.row_mut(part.x, part.y + y, part.width);
        for (out, (here, (before, after))) in out.iter_mut().zip(here.iter().zip(before.iter().zip(after))) {
            let value = here.int();
            let slope = (value - before.int()).signum() + (value - after.int()).signum();
            let change = if slope == -2 { a } else { 0 } + if slope == -1 { b } else { 0 } + if slope == 1 { c } else { 0 } + if slope == 2 { d } else { 0 };
            *out = P::cut((value + change).clamp(0, most));
        }
    }
}

fn keep_borders<P: Sample>(plane: &mut Plane<P>, lines: &Lines<P>, part: &Part, class: u8, is_usable: impl Fn(isize, isize) -> bool) {
    let (right, bottom) = (part.width - 1, part.height - 1);
    let mut keep = |x: usize, y: usize, width: usize, height: usize| {
        for row in y..y + height {
            let source = &lines.data[(row + 1) * lines.stride + part.x + x + 1..][..width];
            plane.row_mut(part.x + x, part.y + row, width).copy_from_slice(source);
        }
    };
    let sides = [(-1, 0), (1, 0), (0, -1), (0, 1)].map(|(x, y)| is_usable(x, y));
    if class != 1 {
        let (first, last) = [(0, part.height), (0, 0), (1, part.height - 1), (0, bottom)][usize::from(class & 3)];
        if !sides[0] {
            keep(0, first, 1, last);
        }
        let (first, last) = [(0, part.height), (0, 0), (0, bottom), (1, part.height - 1)][usize::from(class & 3)];
        if !sides[1] {
            keep(right, first, 1, last);
        }
    }
    if class != 0 {
        let (first, width) = [(0, 0), (0, part.width), (1, part.width - 1), (0, right)][usize::from(class & 3)];
        if !sides[2] {
            keep(first, 0, width, 1);
        }
        let (first, width) = [(0, 0), (0, part.width), (0, right), (1, part.width - 1)][usize::from(class & 3)];
        if !sides[3] {
            keep(first, bottom, width, 1);
        }
    }
    let corners = match class {
        2 => [(0, 0, -1, -1), (right, bottom, 1, 1)],
        3 => [(right, 0, 1, -1), (0, bottom, -1, 1)],
        _ => return,
    };
    for (x, y, across, down) in corners {
        if !is_usable(across, down) {
            keep(x, y, 1, 1);
        }
    }
}

fn keep_lossless<P: Sample>(plane: &mut Plane<P>, lines: &Lines<P>, part: &Part, grid: &Grid, half: usize) {
    let size = 8 >> half;
    for y in (0..part.height).step_by(size) {
        for x in (0..part.width).step_by(size) {
            if !grid.lossless[grid.coarse((part.x + x) << half, (part.y + y) << half)] {
                continue;
            }
            used(Tool::SaoKeepsLossless);
            for row in y..y + size {
                let source = &lines.data[(row + 1) * lines.stride + part.x + x + 1..][..size];
                plane.row_mut(part.x + x, part.y + row, size).copy_from_slice(source);
            }
        }
    }
}
