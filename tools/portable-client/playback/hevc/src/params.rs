use crate::{
    Colour, Crop, Error,
    bits::Bits,
    scaling::Scaling,
    tools::{Tool, used},
};

const MAX_EDGE: u32 = 8192;
const MAX_AREA: u32 = 4096 * 2176;
const MAX_STORED: usize = 16;

#[derive(Clone, PartialEq)]
pub struct Pcm {
    pub bits: [u32; 2],
    pub sizes: std::ops::RangeInclusive<u32>,
    pub is_final: bool,
}

#[derive(Clone, Default, PartialEq)]
pub struct ReferenceSet {
    pub before: Vec<(i32, bool)>,
    pub after: Vec<(i32, bool)>,
}

#[derive(Clone, PartialEq)]
pub struct Sps {
    pub id: usize,
    pub width: usize,
    pub height: usize,
    pub crop: Crop,
    pub depth: [u32; 2],
    pub order_bits: u32,
    pub stored: usize,
    pub reordered: usize,
    pub latency: Option<usize>,
    pub min_block: u32,
    pub ctb: u32,
    pub min_transform: u32,
    pub max_transform: u32,
    pub intra_splits: u32,
    pub scaling: Option<Scaling>,
    pub has_sao: bool,
    pub pcm: Option<Pcm>,
    pub reference_sets: Vec<ReferenceSet>,
    pub long_term: Option<Vec<(u32, bool)>>,
    pub has_motion_from_pictures: bool,
    pub strong_smoothing: bool,
    pub colour: Colour,
}

#[derive(Clone, PartialEq)]
pub struct Tiles {
    pub columns: usize,
    pub rows: usize,
    pub sizes: Option<(Vec<usize>, Vec<usize>)>,
    pub is_filtered_across: bool,
}

#[derive(Clone, PartialEq)]
pub struct Deblocking {
    pub is_off: bool,
    pub beta: i32,
    pub tc: i32,
}

#[derive(Clone, PartialEq)]
pub struct Pps {
    pub id: usize,
    pub sps: usize,
    pub has_dependent_slices: bool,
    pub has_output_flag: bool,
    pub extra_bits: u32,
    pub hides_signs: bool,
    pub qp: i32,
    pub is_intra_constrained: bool,
    pub has_transform_skip: bool,
    pub qp_delta_depth: Option<u32>,
    pub chroma_qp: [i32; 2],
    pub has_slice_chroma_qp: bool,
    pub has_bypass: bool,
    pub tiles: Option<Tiles>,
    pub has_wavefront: bool,
    pub is_filtered_across_slices: bool,
    pub can_override_deblocking: bool,
    pub deblocking: Deblocking,
    pub scaling: Option<Scaling>,
    pub has_header_extension: bool,
}

pub fn ceil_log2(count: usize) -> u32 {
    count.next_power_of_two().trailing_zeros()
}

fn skip_profile(bits: &mut Bits, more_layers: u32) -> Result<(), Error> {
    bits.skip(96)?;
    let mut present = Vec::with_capacity(8);
    for _ in 0..more_layers {
        present.push((bits.flag()?, bits.flag()?));
    }
    if more_layers > 0 {
        bits.skip(2 * (8 - more_layers as usize))?;
    }
    for (has_profile, has_level) in present {
        bits.skip(if has_profile { 88 } else { 0 } + if has_level { 8 } else { 0 })?;
    }
    Ok(())
}

impl ReferenceSet {
    pub fn read(bits: &mut Bits, known: &[ReferenceSet], is_in_slice: bool) -> Result<Self, Error> {
        if !known.is_empty() && bits.flag()? {
            used(Tool::ReferenceSetPredicted);
            let back = if is_in_slice { bits.at_most(known.len() as u32 - 1)? as usize + 1 } else { 1 };
            return Self::predicted(bits, &known[known.len() - back]);
        }
        let counts = [bits.at_most(MAX_STORED as u32)?, bits.at_most(MAX_STORED as u32)?];
        if counts[0] + counts[1] > MAX_STORED as u32 {
            return Err(Error::Damaged);
        }
        let mut side = |count: u32, sign: i32| {
            let mut distance = 0;
            (0..count).map(|_| {
                distance += sign * (bits.at_most(0x7fff)? as i32 + 1);
                Ok((distance, bits.flag()?))
            }).collect::<Result<Vec<_>, Error>>()
        };
        Ok(Self { before: side(counts[0], -1)?, after: side(counts[1], 1)? })
    }

    fn predicted(bits: &mut Bits, base: &Self) -> Result<Self, Error> {
        let is_negative = bits.flag()?;
        let size = bits.at_most(0x7fff)? as i32 + 1;
        let shift = if is_negative { -size } else { size };
        let mut kept = Vec::with_capacity(MAX_STORED + 1);
        for distance in base.before.iter().chain(&base.after).map(|(distance, _)| *distance).chain([0]) {
            let is_used = bits.flag()?;
            if is_used || bits.flag()? {
                kept.push((distance + shift, is_used));
            }
        }
        let mut set = Self::default();
        for picture in kept {
            if picture.0 < 0 {
                set.before.push(picture);
            } else if picture.0 > 0 {
                set.after.push(picture);
            }
        }
        set.before.sort_by_key(|picture| -picture.0);
        set.after.sort_by_key(|picture| picture.0);
        if set.before.len() + set.after.len() > MAX_STORED {
            return Err(Error::Damaged);
        }
        Ok(set)
    }
}

impl Sps {
    pub fn read(data: &[u8]) -> Result<Self, Error> {
        let mut bits = Bits::new(data);
        let bits = &mut bits;
        bits.skip(4)?;
        let more_layers = bits.take(3)?;
        if more_layers > 6 {
            return Err(Error::Damaged);
        }
        bits.skip(1)?;
        skip_profile(bits, more_layers)?;
        let id = bits.at_most(15)? as usize;
        if bits.unsigned()? != 1 {
            return Err(Error::Unsupported);
        }
        let (width, height) = (bits.unsigned()?, bits.unsigned()?);
        if width == 0 || height == 0 {
            return Err(Error::Damaged);
        }
        if width > MAX_EDGE || height > MAX_EDGE || width * height > MAX_AREA {
            return Err(Error::Unsupported);
        }
        let mut crop = Crop::default();
        if bits.flag()? {
            let mut side = || bits.at_most(MAX_EDGE / 2).map(|units| units as usize * 2);
            crop = Crop { left: side()?, right: side()?, top: side()?, bottom: side()? };
            if crop.left + crop.right >= width as usize || crop.top + crop.bottom >= height as usize {
                return Err(Error::Damaged);
            }
        }
        let depth = [bits.unsigned()?, bits.unsigned()?].map(|more| more.saturating_add(8));
        if depth.iter().any(|depth| *depth > 10) {
            return Err(Error::Unsupported);
        }
        let order_bits = bits.at_most(12)? + 4;
        let from = if bits.flag()? { 0 } else { more_layers };
        let (mut stored, mut reordered, mut latency) = (0, 0, 0);
        for _ in from..=more_layers {
            stored = bits.at_most(MAX_STORED as u32 - 1)? as usize + 1;
            reordered = bits.at_most(stored as u32 - 1)? as usize;
            latency = bits.unsigned()? as usize;
        }
        let min_block = bits.at_most(3)? + 3;
        let ctb = min_block + bits.at_most(3)?;
        let min_transform = bits.at_most(3)? + 2;
        let max_transform = min_transform + bits.at_most(3)?;
        if !(4..=6).contains(&ctb) || min_transform >= min_block || max_transform > ctb.min(5) {
            return Err(Error::Damaged);
        }
        if width % (1 << min_block) != 0 || height % (1 << min_block) != 0 {
            return Err(Error::Damaged);
        }
        bits.at_most(ctb - min_transform)?;
        let intra_splits = bits.at_most(ctb - min_transform)?;
        let scaling = match bits.flag()? {
            false => None,
            true if bits.flag()? => {
                used(Tool::ScalingListInSps);
                Some(Scaling::read(bits)?)
            }
            true => {
                used(Tool::ScalingListDefault);
                Some(Scaling::standard())
            }
        };
        bits.skip(1)?;
        let has_sao = bits.flag()?;
        let pcm = if bits.flag()? { Some(Self::pcm(bits, depth, min_block, ctb)?) } else { None };
        let count = bits.at_most(64)? as usize;
        let mut reference_sets = Vec::with_capacity(count);
        for _ in 0..count {
            reference_sets.push(ReferenceSet::read(bits, &reference_sets, false)?);
        }
        let long_term = match bits.flag()? {
            false => None,
            true => {
                let count = bits.at_most(32)?;
                Some((0..count).map(|_| Ok((bits.take(order_bits)?, bits.flag()?))).collect::<Result<Vec<_>, Error>>()?)
            }
        };
        let has_motion_from_pictures = bits.flag()?;
        let strong_smoothing = bits.flag()?;
        let mut colour = Colour::default();
        if bits.flag()? {
            if skip_vui(bits, more_layers, &mut colour).is_ok() {
                check_extensions(bits)?;
            }
        } else {
            check_extensions(bits)?;
        }
        Ok(Self {
            id,
            width: width as usize,
            height: height as usize,
            crop,
            depth,
            order_bits,
            stored,
            reordered,
            latency: latency.checked_sub(1).map(|more| reordered + more),
            min_block,
            ctb,
            min_transform,
            max_transform,
            intra_splits,
            scaling,
            has_sao,
            pcm,
            reference_sets,
            long_term,
            has_motion_from_pictures,
            strong_smoothing,
            colour,
        })
    }

    fn pcm(bits: &mut Bits, depth: [u32; 2], min_block: u32, ctb: u32) -> Result<Pcm, Error> {
        let sample_bits = [bits.take(4)? + 1, bits.take(4)? + 1];
        let least = bits.at_most(2)? + 3;
        let most = least + bits.at_most(2)?;
        if sample_bits[0] > depth[0] || sample_bits[1] > depth[1] || least < min_block.min(5) || most > ctb.min(5) {
            return Err(Error::Damaged);
        }
        Ok(Pcm { bits: sample_bits, sizes: least..=most, is_final: bits.flag()? })
    }

    pub fn store_limit(&self) -> usize {
        let area = (self.width * self.height) as u32;
        let limit = if area <= MAX_AREA / 4 {
            16
        } else if area <= MAX_AREA / 2 {
            12
        } else {
            8
        };
        self.stored.min(limit)
    }
}

fn check_extensions(bits: &mut Bits) -> Result<(), Error> {
    if !bits.flag().unwrap_or(false) {
        return Ok(());
    }
    let kinds = bits.take(8)?;
    let has_range_tools = kinds & 0x80 != 0 && bits.take(9)? != 0;
    if has_range_tools || kinds & 0x10 != 0 { Err(Error::Unsupported) } else { Ok(()) }
}

fn skip_vui(bits: &mut Bits, more_layers: u32, colour: &mut Colour) -> Result<(), Error> {
    if bits.flag()? && bits.take(8)? == 255 {
        bits.skip(32)?;
    }
    if bits.flag()? {
        bits.skip(1)?;
    }
    if bits.flag()? {
        bits.skip(3)?;
        colour.is_full_range = bits.flag()?;
        if bits.flag()? {
            colour.primaries = bits.take(8)? as u8;
            colour.transfer = bits.take(8)? as u8;
            colour.matrix = bits.take(8)? as u8;
        }
    }
    if bits.flag()? {
        bits.unsigned()?;
        bits.unsigned()?;
    }
    bits.skip(3)?;
    if bits.flag()? {
        for _ in 0..4 {
            bits.unsigned()?;
        }
    }
    if bits.flag()? {
        bits.skip(64)?;
        if bits.flag()? {
            bits.unsigned()?;
        }
        if bits.flag()? {
            skip_buffering(bits, more_layers)?;
        }
    }
    if bits.flag()? {
        bits.skip(3)?;
        for _ in 0..5 {
            bits.unsigned()?;
        }
    }
    Ok(())
}

fn skip_buffering(bits: &mut Bits, more_layers: u32) -> Result<(), Error> {
    let kinds = usize::from(bits.flag()?) + usize::from(bits.flag()?);
    let mut has_parts = false;
    if kinds > 0 {
        has_parts = bits.flag()?;
        if has_parts {
            bits.skip(19)?;
        }
        bits.skip(8)?;
        if has_parts {
            bits.skip(4)?;
        }
        bits.skip(15)?;
    }
    for _ in 0..=more_layers {
        let is_fixed = bits.flag()?;
        let is_fixed_here = is_fixed || bits.flag()?;
        let mut is_low_delay = false;
        if is_fixed_here {
            bits.unsigned()?;
        } else {
            is_low_delay = bits.flag()?;
        }
        let buffers = if is_low_delay { 1 } else { bits.at_most(31)? + 1 };
        for _ in 0..kinds {
            for _ in 0..buffers {
                for _ in 0..if has_parts { 4 } else { 2 } {
                    bits.unsigned()?;
                }
                bits.skip(1)?;
            }
        }
    }
    Ok(())
}

impl Deblocking {
    pub fn read(bits: &mut Bits) -> Result<Self, Error> {
        if bits.flag()? {
            return Ok(Self { is_off: true, beta: 0, tc: 0 });
        }
        Ok(Self { is_off: false, beta: bits.between(-6, 6)? * 2, tc: bits.between(-6, 6)? * 2 })
    }
}

impl Pps {
    pub fn read(data: &[u8]) -> Result<Self, Error> {
        let mut bits = Bits::new(data);
        let bits = &mut bits;
        let id = bits.at_most(63)? as usize;
        let sps = bits.at_most(15)? as usize;
        let has_dependent_slices = bits.flag()?;
        let has_output_flag = bits.flag()?;
        let extra_bits = bits.take(3)?;
        let hides_signs = bits.flag()?;
        bits.skip(1)?;
        bits.at_most(14)?;
        bits.at_most(14)?;
        let qp = 26 + bits.between(-38, 25)?;
        let is_intra_constrained = bits.flag()?;
        let has_transform_skip = bits.flag()?;
        let qp_delta_depth = if bits.flag()? { Some(bits.at_most(3)?) } else { None };
        let chroma_qp = [bits.between(-12, 12)?, bits.between(-12, 12)?];
        let has_slice_chroma_qp = bits.flag()?;
        bits.skip(2)?;
        let has_bypass = bits.flag()?;
        let has_tiles = bits.flag()?;
        let has_wavefront = bits.flag()?;
        let tiles = if has_tiles { Some(Self::tiles(bits)?) } else { None };
        let is_filtered_across_slices = bits.flag()?;
        let mut can_override_deblocking = false;
        let mut deblocking = Deblocking { is_off: false, beta: 0, tc: 0 };
        if bits.flag()? {
            can_override_deblocking = bits.flag()?;
            deblocking = Deblocking::read(bits)?;
        }
        let mut scaling = None;
        if bits.flag()? {
            used(Tool::ScalingListInPps);
            scaling = Some(Scaling::read(bits)?);
        }
        bits.skip(1)?;
        bits.at_most(4)?;
        let has_header_extension = bits.flag()?;
        if bits.flag()? && bits.flag()? {
            bits.skip(7)?;
            if has_transform_skip && bits.unsigned()? != 0 || bits.flag()? || bits.flag()? || bits.unsigned()? != 0 || bits.unsigned()? != 0 {
                return Err(Error::Unsupported);
            }
        }
        Ok(Self {
            id,
            sps,
            has_dependent_slices,
            has_output_flag,
            extra_bits,
            hides_signs,
            qp,
            is_intra_constrained,
            has_transform_skip,
            qp_delta_depth,
            chroma_qp,
            has_slice_chroma_qp,
            has_bypass,
            tiles,
            has_wavefront,
            is_filtered_across_slices,
            can_override_deblocking,
            deblocking,
            scaling,
            has_header_extension,
        })
    }

    fn tiles(bits: &mut Bits) -> Result<Tiles, Error> {
        let columns = bits.at_most(MAX_EDGE / 16 - 1)? as usize + 1;
        let rows = bits.at_most(MAX_EDGE / 16 - 1)? as usize + 1;
        let sizes = if bits.flag()? {
            None
        } else {
            let mut read = |count: usize| (1..count).map(|_| Ok(bits.at_most(MAX_EDGE / 16)? as usize + 1)).collect::<Result<Vec<_>, Error>>();
            Some((read(columns)?, read(rows)?))
        };
        Ok(Tiles { columns, rows, sizes, is_filtered_across: bits.flag()? })
    }
}
