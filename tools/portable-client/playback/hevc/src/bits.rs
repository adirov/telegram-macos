use crate::Error;

#[derive(Clone)]
pub struct Bits<'a> {
    data: &'a [u8],
    at: usize,
}

impl<'a> Bits<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { data, at: 0 }
    }

    pub fn flag(&mut self) -> Result<bool, Error> {
        let byte = *self.data.get(self.at / 8).ok_or(Error::Damaged)?;
        let bit = byte >> (7 - self.at % 8) & 1;
        self.at += 1;
        Ok(bit == 1)
    }

    pub fn take(&mut self, count: u32) -> Result<u32, Error> {
        let mut value = 0;
        for _ in 0..count.min(32) {
            value = value << 1 | u32::from(self.flag()?);
        }
        Ok(value)
    }

    pub fn skip(&mut self, count: usize) -> Result<(), Error> {
        self.at = self.at.checked_add(count).filter(|at| *at <= self.data.len() * 8).ok_or(Error::Damaged)?;
        Ok(())
    }

    pub fn unsigned(&mut self) -> Result<u32, Error> {
        let mut zeros = 0;
        while !self.flag()? {
            zeros += 1;
            if zeros > 31 {
                return Err(Error::Damaged);
            }
        }
        Ok((1u32 << zeros) - 1 + self.take(zeros)?)
    }

    pub fn at_most(&mut self, most: u32) -> Result<u32, Error> {
        self.unsigned().and_then(|value| if value <= most { Ok(value) } else { Err(Error::Damaged) })
    }

    pub fn signed(&mut self) -> Result<i32, Error> {
        let code = self.unsigned()?;
        let half = (code >> 1) as i32;
        Ok(if code & 1 == 1 { half + 1 } else { -half })
    }

    pub fn between(&mut self, least: i32, most: i32) -> Result<i32, Error> {
        self.signed().and_then(|value| if (least..=most).contains(&value) { Ok(value) } else { Err(Error::Damaged) })
    }

    pub fn align(&mut self) -> Result<usize, Error> {
        if !self.flag()? {
            return Err(Error::Damaged);
        }
        self.at = self.at.next_multiple_of(8);
        Ok(self.at / 8)
    }
}

pub fn unescape(unit: &[u8], out: &mut Vec<u8>) {
    out.clear();
    out.reserve(unit.len());
    let (mut from, mut at) = (0, 2);
    while at < unit.len() {
        if unit[at] > 3 {
            at += 3;
        } else if unit[at - 2] == 0 && unit[at - 1] == 0 && unit[at] == 3 {
            out.extend_from_slice(&unit[from..at]);
            from = at + 1;
            at += 3;
        } else {
            at += 1;
        }
    }
    out.extend_from_slice(&unit[from.min(unit.len())..]);
}

pub fn split(stream: &[u8]) -> impl Iterator<Item = &[u8]> {
    let mut rest = after_code(stream);
    std::iter::from_fn(move || {
        let data = rest?;
        let end = data.windows(3).position(|bytes| bytes == [0, 0, 1] || bytes == [0, 0, 0]).unwrap_or(data.len());
        rest = after_code(&data[end..]);
        Some(&data[..end])
    })
    .filter(|unit| !unit.is_empty())
}

fn after_code(data: &[u8]) -> Option<&[u8]> {
    data.windows(3).position(|bytes| bytes == [0, 0, 1]).map(|at| &data[at + 3..])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_exponential_golomb_codes() {
        let mut bits = Bits::new(&[0b1_010_011_0, 0b0100_0010, 0b1_0000000]);
        assert_eq!([bits.unsigned(), bits.unsigned(), bits.unsigned(), bits.unsigned()], [Ok(0), Ok(1), Ok(2), Ok(3)]);
        assert_eq!(bits.signed(), Ok(-2));
        assert_eq!(bits.unsigned(), Err(Error::Damaged));
        assert_eq!(Bits::new(&[0; 8]).unsigned(), Err(Error::Damaged));
        assert_eq!(Bits::new(&[0b0010_1000]).at_most(3), Err(Error::Damaged));
    }

    #[test]
    fn removes_emulation_prevention() {
        let mut out = Vec::new();
        for (unit, plain) in [
            (&[0, 0, 3, 1, 0, 0, 3, 0, 0, 3][..], &[0, 0, 1, 0, 0, 0, 0][..]),
            (&[7, 0, 0, 3, 3, 9][..], &[7, 0, 0, 3, 9][..]),
            (&[0, 0][..], &[0, 0][..]),
            (&[][..], &[][..]),
            (&[1, 2, 4, 0, 0, 3][..], &[1, 2, 4, 0, 0][..]),
        ] {
            unescape(unit, &mut out);
            assert_eq!(out, plain);
        }
    }

    #[test]
    fn splits_a_byte_stream() {
        let stream = [0, 0, 0, 1, 64, 1, 2, 0, 0, 1, 66, 5, 0, 0, 0, 1, 68];
        assert_eq!(split(&stream).collect::<Vec<_>>(), [&[64, 1, 2][..], &[66, 5], &[68]]);
        assert_eq!(split(&[1, 2, 3]).count(), 0);
    }
}
