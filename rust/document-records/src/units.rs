const BLOCK: usize = 32;
const WORD: usize = 8;
const EACH_BYTE: u64 = 0x0101_0101_0101_0101;

fn count_block(bytes: &[u8]) -> usize {
    let is_lead = |byte: u8| u8::from(byte & 0xC0 != 0x80) + u8::from(byte >= 0xF0);
    usize::from(bytes.iter().fold(0u8, |count, &byte| count + is_lead(byte)))
}

fn count_word(word: u64) -> usize {
    let is_high = |bit: u32| word << (7 - bit) >> 7 & EACH_BYTE;
    let is_not_ascii = is_high(7);
    let is_inner = is_not_ascii & !is_high(6);
    let is_long = is_not_ascii & is_high(6) & is_high(5) & is_high(4);
    ((EACH_BYTE - is_inner + is_long).wrapping_mul(EACH_BYTE) >> 56) as usize
}

pub(crate) fn units(text: &str) -> usize {
    let blocks = text.as_bytes().chunks(BLOCK);
    blocks.map(count_block).sum()
}

pub(crate) fn is_within(text: &str, limit: usize) -> bool {
    text.len() <= limit || (text.len() <= limit.saturating_mul(3) && units(text) <= limit)
}

#[derive(Clone)]
pub(crate) struct Place<'a> {
    text: &'a str,
    total: usize,
    at: usize,
    units: usize,
}

impl<'a> Place<'a> {
    pub(crate) fn new(text: &'a str) -> Self {
        Self { text, total: units(text), at: 0, units: 0 }
    }

    pub(crate) fn total(&self) -> usize {
        self.total
    }

    pub(crate) fn is_before(&self, index: usize) -> bool {
        self.units <= index
    }

    pub(crate) fn reach(&mut self, index: usize) -> bool {
        let bytes = self.text.as_bytes();
        if self.total == bytes.len() {
            (self.at, self.units) = (index.min(self.total), index.min(self.total));
            return self.units == index;
        }
        if self.units == index {
            return true;
        }
        while let Some(block) = bytes[self.at..].first_chunk::<BLOCK>() {
            let units = self.units + count_block(block);
            if units > index {
                break;
            }
            (self.at, self.units) = (self.at + BLOCK, units);
        }
        while let Some(word) = bytes[self.at..].first_chunk::<WORD>() {
            let units = self.units + count_word(u64::from_le_bytes(*word));
            if units > index {
                break;
            }
            (self.at, self.units) = (self.at + WORD, units);
        }
        while bytes.get(self.at).is_some_and(|byte| byte & 0xC0 == 0x80) {
            self.at += 1;
        }
        while let Some(&lead) = bytes.get(self.at)
            && self.units < index
        {
            let size = lead.leading_ones().max(1) as usize;
            self.at += size;
            self.units += 1 + usize::from(size == 4);
        }
        self.units == index
    }

    pub(crate) fn offset(&self) -> usize {
        self.at
    }

    pub(crate) fn rest(&self) -> &'a str {
        &self.text[self.at..]
    }
}
