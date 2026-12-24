use crate::{
    Error, Picture, Stored,
    bits::{Bits, unescape},
    hash::Hash,
    layout::Layout,
    params::{Pps, Sps},
    slice::{Header, Opening, kind},
    store::{Pictures, Start, Store},
    tools::{Tool, used, used_if},
};
use std::{collections::VecDeque, sync::Arc};

const MAX_READY: usize = 32;

struct Set<T> {
    source: Vec<u8>,
    parsed: Arc<T>,
}

struct Running {
    sps: Arc<Sps>,
    pps: Arc<Pps>,
    layout: Arc<Layout>,
    is_wide: bool,
    store: Box<dyn Store>,
}

pub struct Decoder {
    prefix: usize,
    sps: [Option<Set<Sps>>; 16],
    pps: [Option<Set<Pps>>; 64],
    running: Option<Running>,
    ready: VecDeque<Picture>,
    unit: Vec<u8>,
    header: Option<Header>,
    is_open: bool,
    is_done: bool,
    awaits_key: bool,
    drops_leading: bool,
    last_order: i32,
    hash: Option<Hash>,
    checks_hashes: bool,
}

impl Default for Decoder {
    fn default() -> Self {
        Self {
            prefix: 4,
            sps: [const { None }; 16],
            pps: [const { None }; 64],
            running: None,
            ready: VecDeque::new(),
            unit: Vec::new(),
            header: None,
            is_open: false,
            is_done: false,
            awaits_key: true,
            drops_leading: false,
            last_order: 0,
            hash: None,
            checks_hashes: false,
        }
    }
}

fn keep<T>(slot: &mut Option<Set<T>>, source: &[u8], parsed: T) {
    if slot.as_ref().is_none_or(|set| set.source != source) {
        *slot = Some(Set { source: source.to_vec(), parsed: Arc::new(parsed) });
    }
}

impl Decoder {
    pub fn new(config: &[u8]) -> Result<Self, Error> {
        let mut decoder = Self::default();
        let head = config.get(..23).filter(|head| head[0] == 1).ok_or(Error::Damaged)?;
        decoder.prefix = usize::from(head[21] & 3) + 1;
        let mut rest = &config[23..];
        let mut take = |count: usize| {
            let (part, after) = rest.split_at_checked(count).ok_or(Error::Damaged)?;
            rest = after;
            Ok::<_, Error>(part)
        };
        for _ in 0..head[22] {
            let array = take(3)?;
            for _ in 0..u16::from_be_bytes([array[1], array[2]]) {
                let length = take(2)?;
                let unit = take(usize::from(u16::from_be_bytes([length[0], length[1]])))?;
                decoder.unit(unit, 0)?;
            }
        }
        Ok(decoder)
    }

    pub fn check_hashes(&mut self, on: bool) {
        self.checks_hashes = on;
    }

    pub fn push(&mut self, sample: &[u8], time: i64) -> Result<(), Error> {
        let mut rest = sample;
        let prefix = self.prefix;
        let mut is_cut = false;
        let units = std::iter::from_fn(|| {
            if rest.is_empty() {
                return None;
            }
            let Some((length, after)) = rest.split_at_checked(prefix) else {
                is_cut = true;
                return None;
            };
            let length = length.iter().fold(0usize, |sum, byte| sum << 8 | usize::from(*byte));
            is_cut = length > after.len();
            let (unit, after) = after.split_at(length.min(after.len()));
            rest = after;
            Some(unit)
        });
        self.push_units(units, time)?;
        if is_cut { Err(Error::Damaged) } else { Ok(()) }
    }

    pub fn push_units<'a>(&mut self, units: impl Iterator<Item = &'a [u8]>, time: i64) -> Result<(), Error> {
        if self.ready.len() >= MAX_READY {
            return Err(Error::Full);
        }
        self.is_done = false;
        let mut result = Ok(());
        for unit in units {
            result = result.and(self.unit(unit, time));
        }
        result.and(self.close())
    }

    pub fn next_picture(&mut self) -> Option<Picture> {
        self.ready.pop_front()
    }

    pub fn flush(&mut self) {
        let mut out = Vec::new();
        if let Some(running) = &mut self.running {
            running.store.drain(&mut out);
        }
        self.ready.extend(out);
        self.awaits_key = true;
    }

    pub fn reset(&mut self) {
        if let Some(running) = &mut self.running {
            running.store.clear();
        }
        self.ready.clear();
        self.awaits_key = true;
        self.is_open = false;
    }

    fn close(&mut self) -> Result<(), Error> {
        self.header = None;
        let hash = self.hash.take();
        if !std::mem::take(&mut self.is_open) {
            return Ok(());
        }
        self.is_done = true;
        let mut out = Vec::new();
        let result = self.running.as_mut().map_or(Ok(()), |running| running.store.finish(hash, &mut out));
        self.ready.extend(out);
        result
    }

    fn unit(&mut self, unit: &[u8], time: i64) -> Result<(), Error> {
        let Some((head, body)) = unit.split_at_checked(2) else { return Err(Error::Damaged) };
        let (sort, layer, temporal) = (head[0] >> 1 & 63, (head[0] & 1) << 5 | head[1] >> 3, head[1] & 7);
        if head[0] & 0x80 != 0 || temporal == 0 {
            return Err(Error::Damaged);
        }
        if layer > 0 {
            return Ok(());
        }
        let mut data = std::mem::take(&mut self.unit);
        let result = match sort {
            0..=9 | kind::BLA_W_LP..=kind::CRA => {
                unescape(body, &mut data);
                self.slice(&data, sort, temporal, time)
            }
            kind::SPS => {
                unescape(body, &mut data);
                Sps::read(&data).map(|sps| keep(&mut self.sps[sps.id], &data, sps))
            }
            kind::PPS => {
                unescape(body, &mut data);
                Pps::read(&data).map(|pps| keep(&mut self.pps[pps.id], &data, pps))
            }
            kind::SEI_AFTER if self.checks_hashes && self.is_open => {
                unescape(body, &mut data);
                self.hash = self.hash.or_else(|| Hash::read(&data));
                Ok(())
            }
            kind::END_OF_SEQUENCE | kind::END_OF_STREAM => {
                let result = self.close();
                self.awaits_key = true;
                result
            }
            _ => Ok(()),
        };
        self.unit = data;
        result
    }

    fn slice(&mut self, data: &[u8], sort: u8, temporal: u8, time: i64) -> Result<(), Error> {
        let mut bits = Bits::new(data);
        let opening = Opening::read(&mut bits, sort)?;
        if opening.is_first {
            if self.is_open || self.is_done {
                return Err(Error::Damaged);
            }
            return self.open(&mut bits, data, &opening, sort, temporal, time);
        }
        if !self.is_open {
            return if self.awaits_key || matches!(sort, kind::RASL_N | kind::RASL_R) { Ok(()) } else { Err(Error::Damaged) };
        }
        let running = self.running.as_mut().ok_or(Error::Damaged)?;
        if opening.pps != running.pps.id {
            return Err(Error::Unsupported);
        }
        let blocks = running.layout.place.len();
        let header = Header::read(&mut bits, sort, &opening, &running.sps, &running.pps, blocks, self.header.as_ref())?;
        let result = running.store.slice(&header, &data[header.data.min(data.len())..]);
        self.header = Some(header);
        result
    }

    fn open(&mut self, bits: &mut Bits, data: &[u8], opening: &Opening, sort: u8, temporal: u8, time: i64) -> Result<(), Error> {
        let is_key = (kind::BLA_W_LP..=kind::LAST_KEY).contains(&sort);
        if self.awaits_key && !is_key {
            return Ok(());
        }
        let is_leading_dropped = self.drops_leading && matches!(sort, kind::RASL_N | kind::RASL_R);
        if is_leading_dropped {
            used(Tool::SliceLeadingDropped);
            self.is_done = true;
            return Ok(());
        }
        let pps = self.pps[opening.pps].as_ref().ok_or(Error::Damaged)?.parsed.clone();
        let sps = self.sps[pps.sps].as_ref().ok_or(Error::Damaged)?.parsed.clone();
        self.activate(&sps, &pps)?;
        let running = self.running.as_mut().ok_or(Error::Damaged)?;
        let header = Header::read(bits, sort, opening, &sps, &pps, running.layout.place.len(), None)?;

        let begins_sequence = is_key && (self.awaits_key || sort <= kind::IDR_N_LP);
        if is_key {
            self.drops_leading = begins_sequence;
        }
        let cycle = 1i32 << sps.order_bits;
        let high = if begins_sequence {
            0
        } else {
            let (last_low, last_high) = (self.last_order & (cycle - 1), self.last_order & !(cycle - 1));
            if header.order_low < last_low && last_low - header.order_low >= cycle / 2 {
                last_high.wrapping_add(cycle)
            } else if header.order_low > last_low && header.order_low - last_low > cycle / 2 {
                last_high.wrapping_sub(cycle)
            } else {
                last_high
            }
        };
        let order = high.wrapping_add(header.order_low);
        let is_reference = sort > kind::LAST_SUB_LAYER_NON_REFERENCE || sort % 2 == 1;
        if temporal == 1 && is_reference && !(kind::RADL_N..=kind::RASL_R).contains(&sort) {
            self.last_order = order;
        }
        used(match sort {
            kind::IDR_W_RADL | kind::IDR_N_LP => Tool::SliceIdr,
            kind::CRA => Tool::SliceCra,
            kind::BLA_W_LP..=kind::BLA_N_LP => Tool::SliceBla,
            _ => Tool::SliceTrailing,
        });
        used_if(header.is_filtered_across && pps.tiles.is_some(), Tool::Tiles);
        self.awaits_key = false;
        let mut out = Vec::new();
        let start = Start {
            sps: &sps,
            pps: &pps,
            layout: &running.layout,
            header: &header,
            order,
            is_shown: header.is_shown,
            time,
            begins_sequence,
            drops_earlier: opening.drops_earlier && sort <= kind::IDR_N_LP,
        };
        running.store.start(start, &mut out);
        self.ready.extend(out);
        self.is_open = true;
        let result = running.store.slice(&header, &data[header.data.min(data.len())..]);
        self.header = Some(header);
        result
    }

    fn activate(&mut self, sps: &Arc<Sps>, pps: &Arc<Pps>) -> Result<(), Error> {
        if self.running.as_ref().is_some_and(|running| Arc::ptr_eq(&running.sps, sps) && Arc::ptr_eq(&running.pps, pps)) {
            return Ok(());
        }
        if pps.qp_delta_depth.is_some_and(|depth| depth > sps.ctb - sps.min_block) {
            return Err(Error::Damaged);
        }
        let layout = Arc::new(Layout::new(sps, pps)?);
        let is_wide = sps.depth.iter().any(|depth| *depth > 8);
        match &mut self.running {
            Some(running) if running.is_wide == is_wide => {
                if (running.sps.width, running.sps.height) != (sps.width, sps.height) {
                    let mut out = Vec::new();
                    running.store.drain(&mut out);
                    self.ready.extend(out);
                }
                (running.sps, running.pps, running.layout) = (sps.clone(), pps.clone(), layout);
            }
            running => {
                let mut out = Vec::new();
                if let Some(running) = running {
                    running.store.drain(&mut out);
                }
                self.ready.extend(out);
                let store: Box<dyn Store> = if is_wide { Box::new(Pictures::new(Stored::Wide)) } else { Box::new(Pictures::new(Stored::Bytes)) };
                *running = Some(Running { sps: sps.clone(), pps: pps.clone(), layout, is_wide, store });
            }
        }
        Ok(())
    }
}
