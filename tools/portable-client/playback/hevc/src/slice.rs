use crate::{
    Error,
    bits::Bits,
    params::{Deblocking, Pps, ReferenceSet, Sps, ceil_log2},
    tools::{Tool, used, used_if},
};

pub mod kind {
    pub const RADL_N: u8 = 6;
    pub const RASL_N: u8 = 8;
    pub const RASL_R: u8 = 9;
    pub const LAST_SUB_LAYER_NON_REFERENCE: u8 = 14;
    pub const BLA_W_LP: u8 = 16;
    pub const BLA_N_LP: u8 = 18;
    pub const IDR_W_RADL: u8 = 19;
    pub const IDR_N_LP: u8 = 20;
    pub const CRA: u8 = 21;
    pub const LAST_KEY: u8 = 23;
    pub const LAST_SLICE: u8 = 31;
    pub const VPS: u8 = 32;
    pub const SPS: u8 = 33;
    pub const PPS: u8 = 34;
    pub const END_OF_SEQUENCE: u8 = 36;
    pub const END_OF_STREAM: u8 = 37;
    pub const SEI_BEFORE: u8 = 39;
    pub const SEI_AFTER: u8 = 40;
}

#[derive(Clone, Copy, Default)]
pub struct LongTerm {
    pub low: i32,
    pub high: Option<i32>,
    pub is_used: bool,
}

#[derive(Clone)]
pub struct Header {
    pub start: usize,
    pub is_dependent: bool,
    pub is_shown: bool,
    pub order_low: i32,
    pub short_term: ReferenceSet,
    pub long_term: Vec<LongTerm>,
    pub sao: [bool; 2],
    pub qp: i32,
    pub chroma_qp: [i32; 2],
    pub deblocking: Deblocking,
    pub is_filtered_across: bool,
    pub data: usize,
}

pub struct Opening {
    pub is_first: bool,
    pub drops_earlier: bool,
    pub pps: usize,
}

impl Opening {
    pub fn read(bits: &mut Bits, unit: u8) -> Result<Self, Error> {
        let is_first = bits.flag()?;
        let drops_earlier = (kind::BLA_W_LP..=kind::LAST_KEY).contains(&unit) && bits.flag()?;
        Ok(Self { is_first, drops_earlier, pps: bits.at_most(63)? as usize })
    }
}

impl Header {
    pub fn read(bits: &mut Bits, unit: u8, opening: &Opening, sps: &Sps, pps: &Pps, blocks: usize, earlier: Option<&Self>) -> Result<Self, Error> {
        let mut is_dependent = false;
        let mut start = 0;
        if !opening.is_first {
            is_dependent = pps.has_dependent_slices && bits.flag()?;
            start = bits.take(ceil_log2(blocks))? as usize;
            if start == 0 || start >= blocks {
                return Err(Error::Damaged);
            }
        }
        let mut header = if is_dependent {
            used(Tool::SliceDependent);
            Self { start, is_dependent, ..earlier.ok_or(Error::Damaged)?.clone() }
        } else {
            Self::independent(bits, unit, start, sps, pps)?
        };
        if pps.tiles.is_some() || pps.has_wavefront {
            let count = bits.at_most(blocks as u32)?;
            if count > 0 {
                let length = bits.at_most(31)? as usize + 1;
                bits.skip(count as usize * length)?;
            }
        }
        if pps.has_header_extension {
            let length = bits.at_most(256)? as usize;
            bits.skip(length * 8)?;
        }
        header.data = bits.align()?;
        Ok(header)
    }

    fn independent(bits: &mut Bits, unit: u8, start: usize, sps: &Sps, pps: &Pps) -> Result<Self, Error> {
        bits.skip(pps.extra_bits as usize)?;
        if bits.at_most(2)? != 2 {
            return Err(Error::Unsupported);
        }
        let is_shown = !pps.has_output_flag || bits.flag()?;
        let mut order_low = 0;
        let mut short_term = ReferenceSet::default();
        let mut long_term = Vec::new();
        if !matches!(unit, kind::IDR_W_RADL | kind::IDR_N_LP) {
            order_low = bits.take(sps.order_bits)? as i32;
            let known = &sps.reference_sets;
            short_term = if !bits.flag()? {
                ReferenceSet::read(bits, known, true)?
            } else {
                let index = bits.take(ceil_log2(known.len().max(1)))? as usize;
                known.get(index).ok_or(Error::Damaged)?.clone()
            };
            if let Some(known) = &sps.long_term {
                long_term = Self::long_term(bits, sps.order_bits, known)?;
                used_if(!long_term.is_empty(), Tool::LongTermPictures);
            }
            if sps.has_motion_from_pictures {
                bits.skip(1)?;
            }
        }
        let sao = if sps.has_sao { [bits.flag()?, bits.flag()?] } else { [false; 2] };
        let delta = bits.between(-87, 87)?;
        used_if(delta != 0, Tool::SliceQpDelta);
        let qp = pps.qp + delta;
        if !(-6 * (sps.depth[0] as i32 - 8)..=51).contains(&qp) {
            return Err(Error::Damaged);
        }
        let mut chroma_qp = pps.chroma_qp;
        if pps.has_slice_chroma_qp {
            used(Tool::SliceChromaQpOffset);
            for offset in &mut chroma_qp {
                *offset += bits.between(-12, 12)?;
                if !(-12..=12).contains(offset) {
                    return Err(Error::Damaged);
                }
            }
        }
        let mut deblocking = pps.deblocking.clone();
        if pps.can_override_deblocking && bits.flag()? {
            used(Tool::DeblockingOverride);
            deblocking = Deblocking::read(bits)?;
        }
        used_if(deblocking.is_off, Tool::DeblockingOff);
        let mut is_filtered_across = pps.is_filtered_across_slices;
        if is_filtered_across && (sao[0] || sao[1] || !deblocking.is_off) {
            is_filtered_across = bits.flag()?;
        }
        used_if(!is_filtered_across, Tool::DeblockingAcrossSlicesOff);
        Ok(Self { start, is_dependent: false, is_shown, order_low, short_term, long_term, sao, qp, chroma_qp, deblocking, is_filtered_across, data: 0 })
    }

    fn long_term(bits: &mut Bits, order_bits: u32, known: &[(u32, bool)]) -> Result<Vec<LongTerm>, Error> {
        let from_sps = if known.is_empty() { 0 } else { bits.at_most(16)? as usize };
        let count = from_sps + bits.at_most(16)? as usize;
        if count > 16 {
            return Err(Error::Damaged);
        }
        let mut pictures: Vec<LongTerm> = Vec::with_capacity(count);
        let mut cycle = 0i32;
        for index in 0..count {
            let (low, is_used) = if index < from_sps {
                *known.get(bits.take(ceil_log2(known.len()))? as usize).ok_or(Error::Damaged)?
            } else {
                (bits.take(order_bits)?, bits.flag()?)
            };
            if index == from_sps {
                cycle = 0;
            }
            let has_high = bits.flag()?;
            if has_high {
                cycle = cycle.checked_add(bits.at_most(1 << 28)? as i32).ok_or(Error::Damaged)?;
            }
            pictures.push(LongTerm { low: low as i32, high: has_high.then_some(cycle), is_used });
        }
        Ok(pictures)
    }
}
