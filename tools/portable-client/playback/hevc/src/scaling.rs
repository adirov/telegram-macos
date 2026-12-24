use crate::{
    Error,
    bits::Bits,
    tools::{Tool, used},
};

const INTRA: [u8; 64] = [
    16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 17, 16, 17, 16, 17, 18, 17, 18, 18, 17, 18, 21, 19, 20, 21, 20, 19, 21, 24, 22, 22, 24, 24, 22, 22, 24, 25, 25, 27, 30, 27, 25, 25, 29, 31, 35, 35,
    31, 29, 36, 41, 44, 41, 36, 47, 54, 54, 47, 65, 70, 65, 88, 88, 115,
];
const INTER: [u8; 64] = [
    16, 16, 16, 16, 16, 16, 16, 16, 16, 16, 17, 17, 17, 17, 17, 18, 18, 18, 18, 18, 18, 20, 20, 20, 20, 20, 20, 20, 24, 24, 24, 24, 24, 24, 24, 24, 25, 25, 25, 25, 25, 25, 25, 28, 28, 28, 28,
    28, 28, 33, 33, 33, 33, 33, 41, 41, 41, 41, 54, 54, 54, 71, 71, 91,
];

#[derive(Clone, PartialEq)]
pub struct Scaling {
    factors: [Vec<u8>; 4],
}

#[derive(Clone, Copy)]
struct List {
    values: [u8; 64],
    dc: u8,
}

fn preset(size: usize, matrix: usize) -> List {
    let values = match (size, matrix) {
        (0, _) => [16; 64],
        (_, 0..3) => INTRA,
        _ => INTER,
    };
    List { values, dc: 16 }
}

fn diagonal(edge: usize) -> impl Iterator<Item = (usize, usize)> {
    (0..2 * edge - 1).flat_map(move |sum| (0..edge).filter(move |x| *x <= sum && sum - x < edge).map(move |x| (x, sum - x)))
}

impl Scaling {
    pub fn standard() -> Self {
        Self::expand(&std::array::from_fn(|size| std::array::from_fn(|matrix| preset(size, matrix))))
    }

    pub fn read(bits: &mut Bits) -> Result<Self, Error> {
        let mut lists: [[List; 6]; 4] = std::array::from_fn(|size| std::array::from_fn(|matrix| preset(size, matrix)));
        for size in 0..4 {
            let step = if size == 3 { 3 } else { 1 };
            for matrix in (0..6).step_by(step) {
                if !bits.flag()? {
                    let back = bits.at_most((matrix / step) as u32)? as usize * step;
                    if back > 0 {
                        used(Tool::ScalingListCopied);
                        lists[size][matrix] = lists[size][matrix - back];
                    }
                    continue;
                }
                let mut next = 8;
                let list = &mut lists[size][matrix];
                if size > 1 {
                    next = bits.between(-7, 247)? + 8;
                    list.dc = next as u8;
                }
                for value in &mut list.values[..if size == 0 { 16 } else { 64 }] {
                    next = (next + bits.between(-128, 127)?) & 255;
                    if next == 0 {
                        return Err(Error::Damaged);
                    }
                    *value = next as u8;
                }
            }
        }
        Ok(Self::expand(&lists))
    }

    fn expand(lists: &[[List; 6]; 4]) -> Self {
        let factors = std::array::from_fn(|size| {
            let edge = 4usize << size;
            let (coded, shift) = if size == 0 { (4, 0) } else { (8, size - 1) };
            let mut out = Vec::with_capacity(6 * edge * edge);
            for list in &lists[size] {
                let mut table = [0; 64];
                for ((x, y), value) in diagonal(coded).zip(list.values) {
                    table[y * coded + x] = value;
                }
                let start = out.len();
                out.extend((0..edge * edge).map(|at| table[(at / edge >> shift) * coded + (at % edge >> shift)]));
                if size > 1 {
                    out[start] = list.dc;
                }
            }
            out
        });
        Self { factors }
    }

    pub fn matrix(&self, log2: usize, matrix: usize) -> &[u8] {
        let area = 1 << (2 * log2);
        &self.factors[log2 - 2][matrix * area..(matrix + 1) * area]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn standard_lists_follow_the_diagonal() {
        let scaling = Scaling::standard();
        assert!(scaling.matrix(2, 4).iter().all(|value| *value == 16));
        let intra = scaling.matrix(3, 0);
        assert_eq!((intra[7], intra[56], intra[62], intra[55], intra[63]), (24, 24, 88, 88, 115));
        assert_eq!((intra[4 * 8], intra[3 * 8 + 1]), (17, 16));
        let wide = scaling.matrix(5, 3);
        assert_eq!((wide[0], wide[1023], wide[31]), (16, 91, 24));
    }

    #[test]
    fn a_zero_factor_is_refused() {
        assert!(Scaling::read(&mut Bits::new(&[0b1_0000100, 0b01_000000, 0, 0])).is_err());
    }
}
