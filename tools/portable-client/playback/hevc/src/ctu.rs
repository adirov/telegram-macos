use crate::{
    Error,
    bits::Bits,
    cabac::{Cabac, States, context as at, initial},
    frame::{Frame, Sample},
    grid::{Applied, Grid, NOWHERE, Sao},
    intra::{self, DC, Near, Site},
    layout::Layout,
    params::{Pps, Sps},
    scaling::Scaling,
    slice::Header,
    tools::{Tool, used, used_if},
    transform::{self, Block},
};

type Place = [u8; 2];

const fn diagonal(edge: u8) -> [Place; 64] {
    let mut out = [[0; 2]; 64];
    let (mut count, mut sum) = (0, 0);
    while sum < 2 * edge - 1 {
        let mut x = 0;
        while x < edge {
            if x <= sum && sum - x < edge {
                out[count] = [x, sum - x];
                count += 1;
            }
            x += 1;
        }
        sum += 1;
    }
    out
}

const fn lines(edge: u8, is_upright: bool) -> [Place; 64] {
    let mut out = [[0; 2]; 64];
    let mut count = 0;
    while count < edge as usize * edge as usize {
        let (long, short) = (count as u8 / edge, count as u8 % edge);
        out[count] = if is_upright { [long, short] } else { [short, long] };
        count += 1;
    }
    out
}

const fn inverse(scan: &[Place; 64]) -> [u8; 64] {
    let mut out = [0; 64];
    let mut index = 64;
    while index > 0 {
        index -= 1;
        out[scan[index][1] as usize * 8 + scan[index][0] as usize] = index as u8;
    }
    out
}

const SCANS: [[[Place; 64]; 4]; 3] = [
    [diagonal(1), diagonal(2), diagonal(4), diagonal(8)],
    [lines(1, false), lines(2, false), lines(4, false), lines(8, false)],
    [lines(1, true), lines(2, true), lines(4, true), lines(8, true)],
];
const ORDERS: [[[u8; 64]; 4]; 3] = {
    let mut out = [[[0; 64]; 4]; 3];
    let mut scan = 0;
    while scan < 3 {
        let mut size = 0;
        while size < 4 {
            out[scan][size] = inverse(&SCANS[scan][size]);
            size += 1;
        }
        scan += 1;
    }
    out
};

const SMALL_CONTEXTS: [u8; 16] = [0, 1, 4, 5, 2, 3, 4, 5, 6, 6, 8, 8, 7, 7, 8, 8];
const GROUP_CONTEXTS: [[u8; 16]; 4] =
    [[2, 1, 1, 0, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0], [2, 2, 2, 2, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0], [2, 1, 0, 0, 2, 1, 0, 0, 2, 1, 0, 0, 2, 1, 0, 0], [2; 16]];

const MORTON: [u8; 256] = {
    let mut out = [0; 256];
    let mut index = 0;
    while index < 256 {
        let mut bit = 0;
        while bit < 4 {
            out[index] |= ((index >> bit & 1) << (2 * bit) | (index >> (4 + bit) & 1) << (2 * bit + 1)) as u8;
            bit += 1;
        }
        index += 1;
    }
    out
};

const LEVEL_SCALE: [i64; 6] = [40, 45, 51, 57, 64, 72];

pub fn chroma_qp(luma: i32) -> i32 {
    match luma {
        ..30 => luma,
        30..43 => [29, 30, 31, 32, 33, 33, 34, 34, 35, 35, 36, 36, 37][luma as usize - 30],
        _ => luma - 6,
    }
}

pub struct Work {
    block: Block,
    middle: Block,
    row_states: States,
    slice_states: States,
    qp: i32,
    start: u32,
    next: usize,
}

impl Default for Work {
    fn default() -> Self {
        Self { block: [0; 1024], middle: [0; 1024], row_states: [0; at::COUNT], slice_states: [0; at::COUNT], qp: 0, start: 0, next: 0 }
    }
}

impl Work {
    pub fn begin(&mut self) {
        self.next = 0;
    }
}

pub struct Active<'a> {
    pub sps: &'a Sps,
    pub pps: &'a Pps,
    pub layout: &'a Layout,
    pub header: &'a Header,
}

struct Unit {
    x: usize,
    y: usize,
    log2: usize,
    modes: [u8; 4],
    is_split: bool,
    chroma: u8,
    is_lossless: bool,
}

pub struct Walker<'a, P> {
    sps: &'a Sps,
    pps: &'a Pps,
    layout: &'a Layout,
    header: &'a Header,
    scaling: Option<&'a Scaling>,
    grid: &'a mut Grid,
    frame: &'a mut Frame<P>,
    work: &'a mut Work,
    cabac: Cabac<'a>,
    ctb: usize,
    column: usize,
    row: usize,
    has_left: bool,
    has_up: bool,
    has_up_left: bool,
    has_up_right: bool,
    edges: [bool; 2],
    qp: i32,
    group: usize,
    needs_delta: bool,
}

impl<'a, P: Sample> Walker<'a, P> {
    pub fn new(active: Active<'a>, data: &'a [u8], grid: &'a mut Grid, frame: &'a mut Frame<P>, work: &'a mut Work) -> Self {
        let Active { sps, pps, layout, header } = active;
        let ctb = sps.ctb as usize;
        Self {
            sps,
            pps,
            layout,
            header,
            scaling: sps.scaling.as_ref().map(|scaling| pps.scaling.as_ref().unwrap_or(scaling)),
            cabac: Cabac::new(data, initial(header.qp)),
            grid,
            frame,
            work,
            ctb,
            column: 0,
            row: 0,
            has_left: false,
            has_up: false,
            has_up_left: false,
            has_up_right: false,
            edges: [false; 2],
            qp: header.qp,
            group: ctb - pps.qp_delta_depth.unwrap_or(0) as usize,
            needs_delta: false,
        }
    }

    pub fn run(mut self) -> Result<(), Error> {
        let (layout, header) = (self.layout, self.header);
        let mut order = layout.order[header.start] as usize;
        if order < self.work.next || header.is_dependent && order != self.work.next {
            return Err(Error::Damaged);
        }
        if header.is_dependent {
            self.qp = self.work.qp;
            self.cabac.states = self.work.slice_states;
        } else {
            self.work.start = header.start as u32;
        }
        used_if(header.start > 0, Tool::SliceFurther);
        self.grid.slices.push(Applied { deblocking: header.deblocking.clone(), is_filtered_across: header.is_filtered_across });
        loop {
            let place = layout.place[order] as usize;
            self.enter(place);
            let is_new_tile = order == 0 || layout.tile[place] != layout.tile[layout.place[order - 1] as usize];
            let is_new_row = self.pps.has_wavefront && layout.is_tile_left[self.column];
            if is_new_tile || is_new_row {
                self.qp = header.qp;
                self.cabac.states = if !is_new_tile && self.has_up_right {
                    used(Tool::WavefrontInherited);
                    self.work.row_states
                } else {
                    initial(header.qp)
                };
            }
            self.tree(self.column << self.ctb, self.row << self.ctb, self.ctb, 0);
            if self.pps.has_wavefront && self.column > 0 && layout.is_tile_left[self.column - 1] {
                self.work.row_states = self.cabac.states;
            }
            let is_end = self.cabac.last();
            order += 1;
            self.work.next = order;
            if self.cabac.is_past_end() {
                return Err(Error::Damaged);
            }
            if is_end {
                self.work.qp = self.qp;
                self.work.slice_states = self.cabac.states;
                return Ok(());
            }
            let next = *layout.place.get(order).ok_or(Error::Damaged)? as usize;
            let is_tile_end = layout.tile[next] != layout.tile[place];
            if is_tile_end || self.pps.has_wavefront && layout.is_tile_left[next % layout.columns] {
                used(if is_tile_end { Tool::Tiles } else { Tool::Wavefront });
                if !self.cabac.last() {
                    return Err(Error::Damaged);
                }
                self.cabac.restart(self.cabac.position());
            }
        }
    }

    fn enter(&mut self, place: usize) {
        let columns = self.layout.columns;
        (self.column, self.row) = (place % columns, place / columns);
        self.grid.starts[place] = self.work.start;
        self.grid.applied[place] = self.grid.slices.len() as u32 - 1;
        let starts = &self.grid.starts;
        let tile = &self.layout.tile;
        let is_near = |other: usize| starts[other] == starts[place] && tile[other] == tile[place];
        self.has_left = self.column > 0 && is_near(place - 1);
        self.has_up = self.row > 0 && is_near(place - columns);
        self.has_up_left = self.column > 0 && self.row > 0 && is_near(place - columns - 1);
        self.has_up_right = self.column + 1 < columns && self.row > 0 && is_near(place - columns + 1);
        let across_tiles = self.pps.tiles.as_ref().is_none_or(|tiles| tiles.is_filtered_across);
        used_if(!across_tiles, Tool::FilterAcrossTilesOff);
        let is_filtered = |other: usize| {
            starts[other] != NOWHERE && (starts[other] == starts[place] || self.header.is_filtered_across) && (tile[other] == tile[place] || across_tiles)
        };
        self.edges = [self.column > 0 && is_filtered(place - 1), self.row > 0 && is_filtered(place - columns)];
        if self.header.sao != [false; 2] {
            self.grid.sao[place] = self.sao(place);
        }
    }

    fn sao(&mut self, place: usize) -> Sao {
        if self.has_left && self.cabac.bin(at::SAO_MERGE) {
            used(Tool::SaoMergeLeft);
            return self.grid.sao[place - 1];
        }
        if self.has_up && self.cabac.bin(at::SAO_MERGE) {
            used(Tool::SaoMergeUp);
            return self.grid.sao[place - self.layout.columns];
        }
        let mut sao = Sao::default();
        for plane in 0..3 {
            let is_chroma = usize::from(plane > 0);
            if !self.header.sao[is_chroma] {
                continue;
            }
            if plane == 2 {
                (sao.kind[2], sao.place[2]) = (sao.kind[1], sao.place[1]);
            } else if self.cabac.bin(at::SAO_TYPE) {
                sao.kind[plane] = 1 + self.cabac.even() as u8;
            }
            if sao.kind[plane] == 0 {
                continue;
            }
            let most = (1 << (self.sps.depth[is_chroma] - 5)) - 1;
            for offset in &mut sao.offsets[plane] {
                while *offset < most && self.cabac.even() {
                    *offset += 1;
                }
            }
            if sao.kind[plane] == 1 {
                for offset in sao.offsets[plane].iter_mut().filter(|offset| **offset != 0) {
                    if self.cabac.even() {
                        *offset = -*offset;
                    }
                }
                sao.place[plane] = self.cabac.evens(5) as u8;
            } else {
                sao.offsets[plane][2] *= -1;
                sao.offsets[plane][3] *= -1;
                if plane < 2 {
                    sao.place[plane] = self.cabac.evens(2) as u8;
                }
            }
        }
        sao
    }

    fn is_ready(&self, x: usize, y: usize, other_x: isize, other_y: isize) -> bool {
        if other_x < 0 || other_y < 0 || other_x as usize >= self.sps.width || other_y as usize >= self.sps.height {
            return false;
        }
        let (other_x, other_y) = (other_x as usize, other_y as usize);
        let mask = (1 << self.ctb) - 1;
        let order = |x: usize, y: usize| MORTON[(y & mask) >> 2 << 4 | (x & mask) >> 2];
        let (column, row) = (other_x >> self.ctb, other_y >> self.ctb);
        if row == self.row {
            return if column == self.column { order(other_x, other_y) <= order(x, y) } else { column < self.column && self.has_left };
        }
        row < self.row
            && match column as isize - self.column as isize {
                0 => self.has_up,
                1 => self.has_up_right,
                -1 => self.has_up_left,
                _ => false,
            }
    }

    fn near(&self, x: usize, y: usize, size: usize) -> Near {
        let (left, up) = (x as isize - 1, y as isize - 1);
        let units = |from: usize, limit: usize| {
            let count = size.min(limit.saturating_sub(from)) / 4;
            (1u32 << count) - 1
        };
        let mut near = Near { left: 0, corner: self.is_ready(x, y, left, up), top: 0 };
        if self.is_ready(x, y, left, y as isize) {
            near.left = units(y, self.sps.height);
            if self.is_ready(x, y, left, (y + size) as isize) {
                near.left |= units(y + size, self.sps.height) << (size / 4);
            }
        }
        if self.is_ready(x, y, x as isize, up) {
            near.top = units(x, self.sps.width);
            if self.is_ready(x, y, (x + size) as isize, up) {
                near.top |= units(x + size, self.sps.width) << (size / 4);
            }
        }
        near
    }

    fn tree(&mut self, x: usize, y: usize, log2: usize, depth: u8) {
        let size = 1usize << log2;
        let (width, height) = (self.sps.width, self.sps.height);
        let can_split = log2 > self.sps.min_block as usize;
        let is_split = if x + size <= width && y + size <= height && can_split {
            used(Tool::SplitFlag);
            let mask = (1 << self.ctb) - 1;
            let left = (x & mask != 0 || self.has_left) && self.grid.depths[self.grid.coarse(x.wrapping_sub(1), y)] > depth;
            let up = (y & mask != 0 || self.has_up) && self.grid.depths[self.grid.coarse(x, y.wrapping_sub(1))] > depth;
            self.cabac.bin(at::SPLIT_BLOCK + usize::from(left) + usize::from(up))
        } else {
            used_if(can_split, Tool::SplitForced);
            can_split
        };
        if self.pps.qp_delta_depth.is_some() && log2 >= self.group && (!is_split || log2 == self.group) {
            self.qp = self.expected_qp(x, y);
            self.needs_delta = true;
        }
        if !is_split {
            return self.unit(x, y, log2, depth);
        }
        let half = size / 2;
        for (x, y) in [(x, y), (x + half, y), (x, y + half), (x + half, y + half)] {
            if x < width && y < height {
                self.tree(x, y, log2 - 1, depth + 1);
            }
        }
    }

    fn expected_qp(&self, x: usize, y: usize) -> i32 {
        let mask = (1 << self.ctb) - 1;
        let left = if x & mask != 0 { i32::from(self.grid.qp[self.grid.coarse(x - 1, y)]) } else { self.qp };
        let up = if y & mask != 0 { i32::from(self.grid.qp[self.grid.coarse(x, y - 1)]) } else { self.qp };
        (left + up + 1) >> 1
    }

    fn unit(&mut self, x: usize, y: usize, log2: usize, depth: u8) {
        let size = 1usize << log2;
        let is_lossless = self.pps.has_bypass && self.cabac.bin(at::BYPASS);
        used_if(is_lossless, Tool::TransquantBypass);
        let is_split = log2 == self.sps.min_block as usize && !self.cabac.bin(at::PART_MODE);
        used_if(is_split, Tool::PartNxN);
        if let Some(pcm) = self.sps.pcm.as_ref().filter(|pcm| !is_split && pcm.sizes.contains(&(log2 as u32))) {
            if self.cabac.last() {
                used(Tool::Pcm);
                self.raw(x, y, size, pcm.bits);
                self.mark(x, y, size);
                self.grid.set_mode(x, y, size, DC);
                self.grid.set_block(x, y, size, self.qp as i8, depth, is_lossless || pcm.is_final);
                return;
            }
        }
        let mut unit = Unit { x, y, log2, modes: [DC; 4], is_split, chroma: DC, is_lossless };
        self.modes(&mut unit);
        let splits = self.sps.intra_splits as usize + usize::from(is_split);
        self.transforms(&unit, x, y, log2, 0, splits, 0, [true; 2]);
        self.grid.set_block(x, y, size, self.qp as i8, depth, is_lossless);
    }

    fn raw(&mut self, x: usize, y: usize, size: usize, depths: [u32; 2]) {
        let mut bits = Bits::new(self.cabac.rest());
        for (plane, size, x, y, depth) in [(0, size, x, y, 0), (1, size / 2, x / 2, y / 2, 1), (2, size / 2, x / 2, y / 2, 1)] {
            let shift = self.sps.depth[depth] - depths[depth];
            for row in 0..size {
                for sample in self.frame.planes[plane].row_mut(x, y + row, size) {
                    *sample = P::cut((bits.take(depths[depth]).unwrap_or(0) << shift) as i32);
                }
            }
        }
        let used = (size * size * depths[0] as usize + size * size / 2 * depths[1] as usize) / 8;
        self.cabac.restart(self.cabac.position() + used);
    }

    fn modes(&mut self, unit: &mut Unit) {
        let parts = if unit.is_split { 4 } else { 1 };
        let size = (1 << unit.log2) / if unit.is_split { 2 } else { 1 };
        let mut are_likely = [false; 4];
        for is_likely in &mut are_likely[..parts] {
            *is_likely = self.cabac.bin(at::MOST_PROBABLE);
        }
        let mask = (1 << self.ctb) - 1;
        for part in 0..parts {
            let (x, y) = (unit.x + part % 2 * size, unit.y + part / 2 * size);
            let left = if x & mask != 0 || self.has_left { self.grid.modes[self.grid.fine(x - 1, y)] } else { DC };
            let up = if y & mask != 0 { self.grid.modes[self.grid.fine(x, y - 1)] } else { DC };
            let likely = intra::likely(left, up);
            let mode = if are_likely[part] {
                used(Tool::IntraMostProbable);
                let index = if self.cabac.even() { 1 + usize::from(self.cabac.even()) } else { 0 };
                likely[index]
            } else {
                used(Tool::IntraRemaining);
                intra::remaining(likely, self.cabac.evens(5) as u8)
            };
            unit.modes[part] = mode;
            self.grid.set_mode(x, y, size, mode);
        }
        if parts == 1 {
            unit.modes = [unit.modes[0]; 4];
        }
        let code = if self.cabac.bin(at::CHROMA_MODE) { self.cabac.evens(2) } else { 4 };
        unit.chroma = intra::chroma_mode(code, unit.modes[0]);
    }

    fn mark(&mut self, x: usize, y: usize, size: usize) {
        if self.header.deblocking.is_off {
            return;
        }
        let mask = (1 << self.ctb) - 1;
        if x % 8 == 0 && (x & mask != 0 || self.edges[0]) {
            for row in (y..y + size).step_by(4) {
                let at = self.grid.fine(x, row);
                self.grid.upright[at] = 2;
            }
        }
        if y % 8 == 0 && (y & mask != 0 || self.edges[1]) {
            let at = self.grid.fine(x, y);
            self.grid.level[at..at + size / 4].fill(2);
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn transforms(&mut self, unit: &Unit, x: usize, y: usize, log2: usize, depth: usize, splits: usize, index: usize, parent: [bool; 2]) {
        let is_forced = unit.is_split && depth == 0;
        let is_split = if log2 <= self.sps.max_transform as usize && log2 > self.sps.min_transform as usize && depth < splits && !is_forced {
            self.cabac.bin(at::SPLIT_TRANSFORM + 5 - log2)
        } else {
            is_forced || log2 > self.sps.max_transform as usize
        };
        let mut chroma = parent;
        if log2 > 2 {
            chroma = parent.map(|parent| parent && self.cabac.bin(at::CHROMA_CODED + depth));
        }
        if is_split {
            used(Tool::TransformSplit);
            let half = 1 << (log2 - 1);
            for (index, (x, y)) in [(x, y), (x + half, y), (x, y + half), (x + half, y + half)].into_iter().enumerate() {
                self.transforms(unit, x, y, log2 - 1, depth + 1, splits, index, chroma);
            }
            return;
        }
        let luma = self.cabac.bin(at::LUMA_CODED + usize::from(depth == 0));
        self.mark(x, y, 1 << log2);
        if (luma || chroma != [false; 2]) && self.pps.qp_delta_depth.is_some() && self.needs_delta {
            self.delta();
        }
        let half = 1 << (unit.log2 - 1);
        let mode = unit.modes[usize::from(x >= unit.x + half) + 2 * usize::from(y >= unit.y + half)];
        self.square(unit, 0, x, y, log2, mode, luma);
        if log2 > 2 {
            for plane in 1..3 {
                self.square(unit, plane, x, y, log2 - 1, unit.chroma, chroma[plane - 1]);
            }
        } else if index == 3 {
            for plane in 1..3 {
                self.square(unit, plane, x - 4, y - 4, 2, unit.chroma, chroma[plane - 1]);
            }
        }
    }

    fn delta(&mut self) {
        self.needs_delta = false;
        let mut size = 0;
        while size < 5 && self.cabac.bin(at::QP_DELTA + usize::from(size > 0)) {
            size += 1;
        }
        if size == 5 {
            let mut length = 0;
            while length < 7 && self.cabac.even() {
                size += 1 << length;
                length += 1;
            }
            size += self.cabac.evens(length) as i32;
        }
        let delta = if size > 0 && self.cabac.even() { -size } else { size };
        used_if(delta != 0, Tool::QpDelta);
        let more = 6 * (self.sps.depth[0] as i32 - 8);
        self.qp = (self.qp + delta + 52 + 2 * more).rem_euclid(52 + more) - more;
    }

    #[allow(clippy::too_many_arguments)]
    fn square(&mut self, unit: &Unit, plane: usize, x: usize, y: usize, log2: usize, mode: u8, is_coded: bool) {
        let is_luma = plane == 0;
        let half = usize::from(!is_luma);
        let near = self.near(x, y, 1 << (log2 + half));
        let (x, y) = (x >> half, y >> half);
        let site = Site { x, y, log2, unit: 4 >> half, is_luma, depth: self.sps.depth[half], is_strong: self.sps.strong_smoothing };
        intra::predict(&mut self.frame.planes[plane], &site, near, mode);
        if is_coded {
            self.residual(plane, x, y, log2, mode, unit.is_lossless);
        }
    }

    fn scale(&self, plane: usize) -> i32 {
        if plane == 0 {
            return self.qp + 6 * (self.sps.depth[0] as i32 - 8);
        }
        let offset = self.header.chroma_qp[plane - 1];
        used_if(offset != 0, Tool::ChromaQpOffset);
        let more = 6 * (self.sps.depth[1] as i32 - 8);
        chroma_qp((self.qp + offset).clamp(-more, 57)) + more
    }

    fn last(&mut self, log2: usize, is_luma: bool) -> [usize; 2] {
        let (offset, shift) = if is_luma { (3 * (log2 - 2) + (log2 - 1) / 4, (log2 + 1) / 4) } else { (15, log2 - 2) };
        let prefixes = [at::LAST_X, at::LAST_Y].map(|base| {
            let mut count = 0;
            while count < 2 * log2 - 1 && self.cabac.bin(base + offset + (count >> shift)) {
                count += 1;
            }
            count
        });
        prefixes.map(|prefix| {
            if prefix < 4 {
                return prefix;
            }
            used(Tool::LastPositionSuffix);
            let length = prefix / 2 - 1;
            ((2 + prefix % 2) << length) + self.cabac.evens(length as u32) as usize
        })
    }

    fn residual(&mut self, plane: usize, x: usize, y: usize, log2: usize, mode: u8, is_lossless: bool) {
        let is_luma = plane == 0;
        let chroma = usize::from(!is_luma);
        let is_untransformed = self.pps.has_transform_skip && !is_lossless && log2 == 2 && self.cabac.bin(at::TRANSFORM_SKIP + chroma);
        let scan = match mode {
            6..=14 if log2 == 2 || log2 == 3 && is_luma => 2,
            22..=30 if log2 == 2 || log2 == 3 && is_luma => 1,
            _ => 0,
        };
        used([Tool::ScanDiagonal, Tool::ScanHorizontal, Tool::ScanVertical][scan]);
        let mut last = self.last(log2, is_luma);
        if scan == 2 {
            last.swap(0, 1);
        }
        let depth = self.sps.depth[chroma];
        let qp = self.scale(plane);
        let shift = depth + log2 as u32 - 5;
        let factor = LEVEL_SCALE[qp as usize % 6] << (qp / 6);
        let matrix = self.scaling.map(|scaling| scaling.matrix(log2, if log2 == 5 { 0 } else { plane }));
        used_if(matrix.is_some() && !is_lossless, Tool::ScaledTransform);

        let groups = &SCANS[scan][log2 - 2];
        let places = &SCANS[scan][2];
        let last_group = usize::from(ORDERS[scan][log2 - 2][last[1] / 4 * 8 + last[0] / 4]);
        let last_place = usize::from(ORDERS[scan][2][last[1] % 4 * 8 + last[0] % 4]);
        let hides_signs = self.pps.hides_signs && !is_lossless;
        let mut coded = [0u16; 9];
        let mut reach = (0, 0);
        let mut state = 1;
        for group in (0..=last_group).rev() {
            let [left, top] = groups[group].map(usize::from);
            let near = coded[top] >> (left + 1) & 1 | (coded[top + 1] >> left & 1) << 1;
            let is_middle = group > 0 && group < last_group;
            if is_middle && !self.cabac.bin(at::GROUP_CODED + usize::from(near != 0) + 2 * chroma) {
                continue;
            }
            coded[top] |= 1 << left;
            let (contexts, offset) = match (log2, is_luma) {
                (2, _) => (&SMALL_CONTEXTS, 0),
                (3, true) => (&GROUP_CONTEXTS[usize::from(near)], if scan == 0 { 9 } else { 15 } + if group > 0 { 3 } else { 0 }),
                (_, true) => (&GROUP_CONTEXTS[usize::from(near)], 21 + if group > 0 { 3 } else { 0 }),
                (3, false) => (&GROUP_CONTEXTS[usize::from(near)], 9),
                _ => (&GROUP_CONTEXTS[usize::from(near)], 12),
            };
            let base = at::SIGNIFICANT + 27 * chroma;
            let mut found = [0u8; 16];
            let mut count = 0;
            let mut from = 16;
            if group == last_group {
                found[0] = last_place as u8;
                count = 1;
                from = last_place;
            }
            for place in (1..from).rev() {
                let [x, y] = places[place];
                if self.cabac.bin(base + offset + usize::from(contexts[usize::from(y * 4 + x) & 15])) {
                    found[count & 15] = place as u8;
                    count += 1;
                }
            }
            if from > 0 {
                let is_first = group == 0;
                let context = if is_first { 0 } else { offset + usize::from(contexts[0]) };
                if is_middle && count == 0 || self.cabac.bin(base + context) {
                    found[count & 15] = 0;
                    count += 1;
                }
            }
            if count == 0 {
                continue;
            }

            let set = if group == 0 || !is_luma { 0 } else { 2 } + usize::from(state == 0);
            state = 1;
            let mut above_one = 0u32;
            let mut first_above = 16;
            for index in 0..count.min(8) {
                if self.cabac.bin(at::ABOVE_ONE + 16 * chroma + 4 * set + state.min(3)) {
                    above_one |= 1 << index;
                    first_above = first_above.min(index);
                    state = 0;
                } else if state > 0 {
                    state += 1;
                }
            }
            let is_above_two = first_above < 16 && self.cabac.bin(at::ABOVE_TWO + 4 * chroma + set);
            let is_hidden = hides_signs && found[0] - found[count - 1] > 3;
            used_if(is_hidden, Tool::SignHiding);
            let sign_count = count as u32 - u32::from(is_hidden);
            let signs = self.cabac.evens(sign_count) << (16 - sign_count);
            let mut rice = 0;
            let mut sum = 0;
            for (index, place) in found[..count].iter().enumerate() {
                let mut level = 1 + (above_one >> index & 1) as i32 + i32::from(index == first_above && is_above_two);
                let limit = if index >= 8 {
                    1
                } else if index == first_above {
                    3
                } else {
                    2
                };
                if level == limit {
                    let more = self.cabac.remaining_level(rice);
                    used(Tool::LevelRemaining);
                    used_if(more >= 4 << rice, Tool::LevelEscape);
                    level += more;
                    if level > 3 << rice {
                        rice = (rice + 1).min(4);
                    }
                }
                sum += level;
                if signs >> (15 - index) & 1 == 1 || is_hidden && index == count - 1 && sum & 1 == 1 {
                    level = -level;
                }
                let level = level.clamp(-32768, 32767);
                let [x, y] = places[usize::from(*place) & 15];
                let (x, y) = (left * 4 + usize::from(x), top * 4 + usize::from(y));
                reach = (reach.0.max(x), reach.1.max(y));
                let place = (y << log2 | x) & 1023;
                self.work.block[place] = if is_lossless {
                    level as i16
                } else {
                    let weight = matrix.map_or(16, |matrix| i64::from(matrix[place]));
                    ((i64::from(level) * weight * factor + (1 << (shift - 1))) >> shift).clamp(-32768, 32767) as i16
                };
            }
        }
        self.restore(plane, x, y, log2, reach, is_lossless, is_untransformed);
    }

    #[allow(clippy::too_many_arguments)]
    fn restore(&mut self, plane: usize, x: usize, y: usize, log2: usize, reach: (usize, usize), is_lossless: bool, is_untransformed: bool) {
        let depth = self.sps.depth[usize::from(plane > 0)];
        let size = 1usize << log2;
        let Work { block, middle, .. } = &mut *self.work;
        if is_untransformed {
            used(Tool::TransformSkip);
            for value in &mut block[..size * size] {
                *value = (((i32::from(*value) << 7) + (1 << (19 - depth))) >> (20 - depth)) as i16;
            }
        } else if !is_lossless && log2 == 2 && plane == 0 {
            used(Tool::Dst4);
            transform::sine(block, depth);
        } else if !is_lossless {
            used([Tool::Dct4, Tool::Dct8, Tool::Dct16, Tool::Dct32][log2 - 2]);
            used_if(reach == (0, 0), Tool::DcOnly);
            transform::cosine(log2, block, reach, depth, middle);
        }
        let most = (1 << depth) - 1;
        for (row, change) in block[..size * size].chunks_exact(size).enumerate() {
            P::add(self.frame.planes[plane].row_mut(x, y + row, size), change, most);
        }
        block[..size * size].fill(0);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scans_follow_the_standard() {
        assert_eq!(SCANS[0][2][..6], [[0, 0], [0, 1], [1, 0], [0, 2], [1, 1], [2, 0]]);
        assert_eq!(SCANS[1][1][..4], [[0, 0], [1, 0], [0, 1], [1, 1]]);
        assert_eq!(SCANS[2][1][..4], [[0, 0], [0, 1], [1, 0], [1, 1]]);
        for scan in 0..3 {
            for (index, place) in SCANS[scan][2][..16].iter().enumerate() {
                assert_eq!(usize::from(ORDERS[scan][2][usize::from(place[1] * 8 + place[0])]), index);
            }
        }
    }

    #[test]
    fn the_chroma_scale_flattens() {
        assert_eq!([-12, 29, 30, 34, 35, 42, 43, 57].map(chroma_qp), [-12, 29, 29, 33, 33, 37, 37, 51]);
    }

    #[test]
    fn blocks_are_ordered_in_z() {
        assert_eq!((MORTON[1], MORTON[16], MORTON[17], MORTON[2], MORTON[255]), (1, 2, 3, 4, 255));
    }
}
