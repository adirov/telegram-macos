use crate::{layout::Layout, params::Deblocking, params::Sps};

pub const NOWHERE: u32 = u32::MAX;

#[derive(Clone, Copy, Default)]
pub struct Sao {
    pub kind: [u8; 3],
    pub place: [u8; 3],
    pub offsets: [[i8; 4]; 3],
}

pub struct Applied {
    pub deblocking: Deblocking,
    pub is_filtered_across: bool,
}

#[derive(Default)]
pub struct Grid {
    pub across: usize,
    pub down: usize,
    pub upright: Vec<u8>,
    pub level: Vec<u8>,
    pub modes: Vec<u8>,
    pub lossless: Vec<bool>,
    pub qp: Vec<i8>,
    pub depths: Vec<u8>,
    pub starts: Vec<u32>,
    pub applied: Vec<u32>,
    pub sao: Vec<Sao>,
    pub slices: Vec<Applied>,
}

fn refill<T: Clone>(cells: &mut Vec<T>, count: usize, value: T) {
    cells.clear();
    cells.resize(count, value);
}

impl Grid {
    pub fn reset(&mut self, sps: &Sps, layout: &Layout) {
        (self.across, self.down) = (sps.width / 4, sps.height / 4);
        let blocks = layout.columns * layout.rows;
        for strengths in [&mut self.upright, &mut self.level] {
            refill(strengths, self.across * self.down, 0);
        }
        refill(&mut self.modes, self.across * self.down, 1);
        refill(&mut self.lossless, self.across * self.down / 4, false);
        refill(&mut self.qp, self.across * self.down / 4, 0);
        refill(&mut self.depths, self.across * self.down / 4, 0);
        refill(&mut self.starts, blocks, NOWHERE);
        refill(&mut self.applied, blocks, 0);
        refill(&mut self.sao, blocks, Sao::default());
        self.slices.clear();
    }

    pub fn coarse(&self, x: usize, y: usize) -> usize {
        (y >> 3) * (self.across / 2) + (x >> 3)
    }

    pub fn fine(&self, x: usize, y: usize) -> usize {
        (y >> 2) * self.across + (x >> 2)
    }

    pub fn set_block(&mut self, x: usize, y: usize, size: usize, qp: i8, depth: u8, is_lossless: bool) {
        for row in (y..y + size).step_by(8) {
            let at = self.coarse(x, row);
            let cells = at..at + size / 8;
            self.qp[cells.clone()].fill(qp);
            self.depths[cells.clone()].fill(depth);
            if is_lossless {
                self.lossless[cells].fill(true);
            }
        }
    }

    pub fn set_mode(&mut self, x: usize, y: usize, size: usize, mode: u8) {
        for row in (y..y + size).step_by(4) {
            let at = self.fine(x, row);
            self.modes[at..at + size / 4].fill(mode);
        }
    }

    pub fn is_whole(&self) -> bool {
        self.starts.iter().all(|start| *start != NOWHERE)
    }
}
