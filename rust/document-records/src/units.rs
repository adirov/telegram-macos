const BLOCK: usize = 32;

fn count_block(bytes: &[u8]) -> usize {
    let is_lead = |byte: u8| u8::from(byte & 0xC0 != 0x80) + u8::from(byte >= 0xF0);
    usize::from(bytes.iter().fold(0u8, |count, &byte| count + is_lead(byte)))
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
        while let Some(block) = bytes[self.at..].first_chunk::<BLOCK>() {
            let units = self.units + count_block(block);
            if units > index {
                break;
            }
            (self.at, self.units) = (self.at + BLOCK, units);
        }
        while let Some(&byte) = bytes.get(self.at)
            && (self.units < index || byte & 0xC0 == 0x80)
        {
            self.units += count_block(&[byte]);
            self.at += 1;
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
