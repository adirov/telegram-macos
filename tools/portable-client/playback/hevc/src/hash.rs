use crate::{
    bits::Bits,
    frame::{Frame, Plane, Sample},
};
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Hash {
    Md5([[u8; 16]; 3]),
    Crc([u16; 3]),
    Sum([u32; 3]),
}

impl Hash {
    pub fn read(data: &[u8]) -> Option<Self> {
        let mut at = 0;
        while at + 2 < data.len() {
            let mut number = || {
                let mut value = 0usize;
                loop {
                    let byte = *data.get(at)?;
                    at += 1;
                    value += usize::from(byte);
                    if byte != 255 {
                        return Some(value);
                    }
                }
            };
            let (kind, size) = (number()?, number()?);
            let body = data.get(at..at.checked_add(size)?)?;
            if kind == 132 {
                return Self::body(body);
            }
            at += size;
        }
        None
    }

    fn body(body: &[u8]) -> Option<Self> {
        let mut bits = Bits::new(body.get(1..)?);
        let mut next = |count| bits.take(count).ok();
        Some(match body[0] {
            0 => {
                let mut digests = [[0; 16]; 3];
                for byte in digests.as_flattened_mut() {
                    *byte = next(8)? as u8;
                }
                Self::Md5(digests)
            }
            1 => Self::Crc([next(16)? as u16, next(16)? as u16, next(16)? as u16]),
            2 => Self::Sum([next(32)?, next(32)?, next(32)?]),
            _ => return None,
        })
    }

    pub fn like<P: Sample>(&self, frame: &Frame<P>, depths: [u32; 2]) -> Self {
        let is_wide = [depths[0] > 8, depths[1] > 8, depths[1] > 8];
        let planes = |index: usize| (&frame.planes[index], is_wide[index]);
        match self {
            Self::Md5(_) => Self::Md5(std::array::from_fn(|index| digest(planes(index)))),
            Self::Crc(_) => Self::Crc(std::array::from_fn(|index| crc(planes(index)))),
            Self::Sum(_) => Self::Sum(std::array::from_fn(|index| sum(planes(index)))),
        }
    }
}

fn sum<P: Sample>((plane, is_wide): (&Plane<P>, bool)) -> u32 {
    let mut total = 0u32;
    for y in 0..plane.height {
        for (x, sample) in plane.row(0, y, plane.width).iter().enumerate() {
            let mask = ((x ^ y ^ (x >> 8) ^ (y >> 8)) & 255) as u32;
            let value = sample.int() as u32;
            total = total.wrapping_add((value & 255) ^ mask);
            if is_wide {
                total = total.wrapping_add((value >> 8) ^ mask);
            }
        }
    }
    total
}

fn crc<P: Sample>((plane, is_wide): (&Plane<P>, bool)) -> u16 {
    let feed = |crc: u32, byte: u32| {
        (0..8).rev().fold(crc, |crc, at| ((crc << 1 | byte >> at & 1) & 0xffff) ^ if crc & 0x8000 != 0 { 0x1021 } else { 0 })
    };
    let mut crc = 0xffff;
    for y in 0..plane.height {
        for sample in plane.row(0, y, plane.width) {
            let value = sample.int() as u32;
            crc = feed(crc, value & 255);
            if is_wide {
                crc = feed(crc, value >> 8);
            }
        }
    }
    feed(feed(crc, 0), 0) as u16
}

fn digest<P: Sample>((plane, is_wide): (&Plane<P>, bool)) -> [u8; 16] {
    let mut md5 = Md5::new();
    let mut bytes = Vec::with_capacity(plane.width * 2);
    for y in 0..plane.height {
        bytes.clear();
        for sample in plane.row(0, y, plane.width) {
            let [low, high, ..] = sample.int().to_le_bytes();
            bytes.push(low);
            if is_wide {
                bytes.push(high);
            }
        }
        md5.feed(&bytes);
    }
    md5.finish()
}

static CONSTANTS: LazyLock<[u32; 64]> = LazyLock::new(|| std::array::from_fn(|step| ((step as f64 + 1.0).sin().abs() * 4_294_967_296.0) as u32));

pub struct Md5 {
    state: [u32; 4],
    waiting: Vec<u8>,
    length: u64,
}

impl Default for Md5 {
    fn default() -> Self {
        Self::new()
    }
}

impl Md5 {
    pub fn new() -> Self {
        Self { state: [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476], waiting: Vec::new(), length: 0 }
    }

    pub fn feed(&mut self, bytes: &[u8]) {
        self.length += bytes.len() as u64;
        self.waiting.extend_from_slice(bytes);
        let whole = self.waiting.len() / 64 * 64;
        for block in self.waiting[..whole].chunks_exact(64) {
            Self::mix(&mut self.state, block);
        }
        self.waiting.drain(..whole);
    }

    pub fn finish(mut self) -> [u8; 16] {
        let bits = self.length * 8;
        let padding = 64 - (self.length as usize + 8) % 64;
        self.feed(&[&[0x80][..], &[0; 63]].concat()[..padding]);
        self.feed(&bits.to_le_bytes());
        let mut out = [0; 16];
        for (bytes, word) in out.chunks_exact_mut(4).zip(self.state) {
            bytes.copy_from_slice(&word.to_le_bytes());
        }
        out
    }

    fn mix(state: &mut [u32; 4], block: &[u8]) {
        const TURNS: [[u32; 4]; 4] = [[7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]];
        let [mut a, mut b, mut c, mut d] = *state;
        for step in 0..64 {
            let (value, word) = match step / 16 {
                0 => (b & c | !b & d, step),
                1 => (d & b | !d & c, 5 * step + 1),
                2 => (b ^ c ^ d, 3 * step + 5),
                _ => (c ^ (b | !d), 7 * step),
            };
            let at = word % 16 * 4;
            let word = u32::from_le_bytes([block[at], block[at + 1], block[at + 2], block[at + 3]]);
            let sum = a.wrapping_add(value).wrapping_add(CONSTANTS[step]).wrapping_add(word);
            (a, d, c) = (d, c, b);
            b = b.wrapping_add(sum.rotate_left(TURNS[step / 16][step % 4]));
        }
        for (old, new) in state.iter_mut().zip([a, b, c, d]) {
            *old = old.wrapping_add(new);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(bytes: &[u8]) -> String {
        let mut md5 = Md5::new();
        for part in bytes.chunks(37) {
            md5.feed(part);
        }
        md5.finish().iter().map(|byte| format!("{byte:02x}")).collect()
    }

    #[test]
    fn digests_match_known_values() {
        assert_eq!(hex(b""), "d41d8cd98f00b204e9800998ecf8427e");
        assert_eq!(hex(b"abc"), "900150983cd24fb0d6963f7d28e17f72");
        assert_eq!(hex(b"12345678901234567890123456789012345678901234567890123456789012345678901234567890"), "57edf4a22be3c955ac49da2e2107b67a");
    }

    #[test]
    fn a_hash_message_is_read() {
        let mut message = vec![5, 1, 9, 132, 13, 2];
        message.extend([0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 1, 0, 0x80]);
        assert_eq!(Hash::read(&message), Some(Hash::Sum([1, 2, 256])));
        assert_eq!(Hash::read(&message[..12]), None);
        assert_eq!(Hash::read(&[255; 40]), None);
    }

    #[test]
    fn sums_and_checks_cover_both_bytes() {
        let plane = Plane { data: vec![0x31u16, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39], stride: 9, width: 9, height: 1 };
        assert_eq!(crc((&plane, false)), 0xe5cc);
        let plane = Plane { data: vec![0x101u16, 0x203], stride: 2, width: 2, height: 1 };
        assert_eq!(sum((&plane, false)), 1 + 2);
        assert_eq!(sum((&plane, true)), 1 + 2 + 1 + 3);
    }
}
