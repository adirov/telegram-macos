use crate::{
    Error, Picture, Stored,
    ctu::{Active, Walker, Work},
    deblock,
    frame::{Frame, Sample},
    grid::{Grid, NOWHERE},
    hash::Hash,
    layout::Layout,
    params::{Pps, Sps},
    sao,
    slice::Header,
    tools::{Tool, used, used_if},
};
use std::sync::Arc;

const MAX_SPARE: usize = 20;

#[derive(Clone, Copy, PartialEq)]
enum Mark {
    Unused,
    Short,
    Long,
}

struct Entry<P> {
    frame: Arc<Frame<P>>,
    order: i32,
    mark: Mark,
    waits: bool,
    waited: usize,
    picture: Picture,
}

struct Current<P> {
    frame: Frame<P>,
    sps: Arc<Sps>,
    pps: Arc<Pps>,
    layout: Arc<Layout>,
    order: i32,
    is_shown: bool,
    time: i64,
}

pub struct Start<'a> {
    pub sps: &'a Arc<Sps>,
    pub pps: &'a Arc<Pps>,
    pub layout: &'a Arc<Layout>,
    pub header: &'a Header,
    pub order: i32,
    pub is_shown: bool,
    pub time: i64,
    pub begins_sequence: bool,
    pub drops_earlier: bool,
}

pub trait Store: Send {
    fn start(&mut self, start: Start, out: &mut Vec<Picture>);
    fn slice(&mut self, header: &Header, data: &[u8]) -> Result<(), Error>;
    fn finish(&mut self, hash: Option<Hash>, out: &mut Vec<Picture>) -> Result<(), Error>;
    fn drain(&mut self, out: &mut Vec<Picture>);
    fn clear(&mut self);
}

pub struct Pictures<P> {
    entries: Vec<Entry<P>>,
    known: Vec<Arc<Frame<P>>>,
    current: Option<Current<P>>,
    grid: Grid,
    work: Work,
    wrap: fn(Arc<Frame<P>>) -> Stored,
}

impl<P: Sample> Pictures<P> {
    pub fn new(wrap: fn(Arc<Frame<P>>) -> Stored) -> Self {
        Self { entries: Vec::new(), known: Vec::new(), current: None, grid: Grid::default(), work: Work::default(), wrap }
    }

    fn frame(&mut self, sps: &Sps) -> Frame<P> {
        self.known.retain(|frame| frame.fits(sps));
        let free = self.known.iter().position(|frame| Arc::strong_count(frame) == 1);
        free.and_then(|at| Arc::try_unwrap(self.known.swap_remove(at)).ok()).unwrap_or_else(|| Frame::new(sps))
    }

    fn show_next(&mut self, out: &mut Vec<Picture>) -> bool {
        let Some(entry) = self.entries.iter_mut().filter(|entry| entry.waits).min_by_key(|entry| entry.order) else { return false };
        entry.waits = false;
        out.push(entry.picture.clone());
        true
    }

    fn drop_unused(&mut self) {
        self.entries.retain(|entry| entry.waits || entry.mark != Mark::Unused);
    }

    fn is_due(&self, sps: &Sps) -> bool {
        let waiting = self.entries.iter().filter(|entry| entry.waits);
        waiting.clone().count() > sps.reordered || sps.latency.is_some_and(|limit| waiting.clone().any(|entry| entry.waited >= limit))
    }

    fn mark(&mut self, header: &Header, order: i32, sps: &Sps) {
        let cycle = 1i32 << sps.order_bits;
        let mut kept = vec![Mark::Unused; self.entries.len()];
        for picture in &header.long_term {
            let is_same = |entry: &Entry<P>| match picture.high {
                None => entry.order & (cycle - 1) == picture.low,
                Some(high) => {
                    let full = order.wrapping_sub(high.wrapping_mul(cycle)).wrapping_sub(order & (cycle - 1)).wrapping_add(picture.low);
                    entry.order == full
                }
            };
            if let Some(at) = self.entries.iter().position(|entry| entry.mark != Mark::Unused && is_same(entry)) {
                kept[at] = Mark::Long;
            }
        }
        for (distance, _) in header.short_term.before.iter().chain(&header.short_term.after) {
            let wanted = order.wrapping_add(*distance);
            if let Some(at) = self.entries.iter().position(|entry| entry.mark == Mark::Short && entry.order == wanted) {
                if kept[at] == Mark::Unused {
                    kept[at] = Mark::Short;
                }
            }
        }
        for (entry, mark) in self.entries.iter_mut().zip(kept) {
            entry.mark = mark;
        }
    }

    fn conceal(current: &mut Current<P>, grid: &Grid, earlier: Option<&Frame<P>>) {
        let size = 1usize << current.sps.ctb;
        for place in (0..grid.starts.len()).filter(|place| grid.starts[*place] == NOWHERE) {
            let (x, y) = (place % current.layout.columns * size, place / current.layout.columns * size);
            for (index, plane) in current.frame.planes.iter_mut().enumerate() {
                let half = usize::from(index > 0);
                match earlier {
                    Some(earlier) => plane.copy(&earlier.planes[index], x >> half, y >> half, size >> half, size >> half),
                    None => plane.fill(x >> half, y >> half, size >> half, size >> half, P::cut(1 << (current.sps.depth[half] - 1))),
                }
            }
        }
    }
}

impl<P: Sample> Store for Pictures<P> {
    fn start(&mut self, start: Start, out: &mut Vec<Picture>) {
        let sps = start.sps;
        if start.begins_sequence {
            if start.drops_earlier {
                self.entries.clear();
            }
            self.drain(out);
        } else {
            self.mark(start.header, start.order, sps);
            self.drop_unused();
            while (self.is_due(sps) || self.entries.len() >= sps.store_limit()) && self.show_next(out) {
                self.drop_unused();
            }
            while self.entries.len() >= sps.store_limit() {
                let oldest = (0..self.entries.len()).min_by_key(|at| self.entries[*at].order).unwrap_or(0);
                self.entries.swap_remove(oldest);
            }
        }
        self.grid.reset(sps, start.layout);
        self.work.begin();
        self.current = Some(Current {
            frame: self.frame(sps),
            sps: sps.clone(),
            pps: start.pps.clone(),
            layout: start.layout.clone(),
            order: start.order,
            is_shown: start.is_shown,
            time: start.time,
        });
    }

    fn slice(&mut self, header: &Header, data: &[u8]) -> Result<(), Error> {
        let current = self.current.as_mut().ok_or(Error::Damaged)?;
        let active = Active { sps: &current.sps, pps: &current.pps, layout: &current.layout, header };
        Walker::new(active, data, &mut self.grid, &mut current.frame, &mut self.work).run()
    }

    fn finish(&mut self, hash: Option<Hash>, out: &mut Vec<Picture>) -> Result<(), Error> {
        let Some(mut current) = self.current.take() else { return Ok(()) };
        let is_whole = self.grid.is_whole();
        if !is_whole {
            let earlier = self.entries.iter().filter(|entry| entry.frame.fits(&current.sps)).max_by_key(|entry| entry.order);
            Self::conceal(&mut current, &self.grid, earlier.map(|entry| &*entry.frame));
        }
        let Current { mut frame, sps, pps, layout, order, is_shown, time } = current;
        deblock::picture(&mut frame, &self.grid, &layout, &sps, &pps);
        sao::picture(&mut frame, &self.grid, &layout, &sps, &pps);
        let is_verified = hash.map(|hash| hash.like(&frame, sps.depth) == hash);
        used_if(hash.is_some(), Tool::HashChecked);
        if sps.crop != Default::default() {
            used(Tool::CroppedPicture);
        }
        let frame = Arc::new(frame);
        if self.known.len() < MAX_SPARE {
            self.known.push(frame.clone());
        }
        let picture = Picture {
            time,
            width: sps.width - sps.crop.left - sps.crop.right,
            height: sps.height - sps.crop.top - sps.crop.bottom,
            crop: sps.crop,
            depth: sps.depth,
            colour: sps.colour,
            is_verified,
            stored: (self.wrap)(frame.clone()),
        };
        if is_shown {
            for entry in self.entries.iter_mut().filter(|entry| entry.waits) {
                entry.waited += 1;
            }
        }
        self.entries.push(Entry { frame, order, mark: Mark::Short, waits: is_shown, waited: 0, picture });
        while self.is_due(&sps) && self.show_next(out) {}
        if is_whole { Ok(()) } else { Err(Error::Damaged) }
    }

    fn drain(&mut self, out: &mut Vec<Picture>) {
        while self.show_next(out) {}
        self.entries.clear();
    }

    fn clear(&mut self) {
        self.entries.clear();
        self.current = None;
    }
}
