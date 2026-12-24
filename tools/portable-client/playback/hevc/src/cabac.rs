pub mod context {
    pub const SAO_MERGE: usize = 0;
    pub const SAO_TYPE: usize = 1;
    pub const SPLIT_BLOCK: usize = 2;
    pub const BYPASS: usize = 5;
    pub const PART_MODE: usize = 6;
    pub const MOST_PROBABLE: usize = 7;
    pub const CHROMA_MODE: usize = 8;
    pub const SPLIT_TRANSFORM: usize = 9;
    pub const LUMA_CODED: usize = 12;
    pub const CHROMA_CODED: usize = 14;
    pub const QP_DELTA: usize = 18;
    pub const TRANSFORM_SKIP: usize = 20;
    pub const LAST_X: usize = 22;
    pub const LAST_Y: usize = 40;
    pub const GROUP_CODED: usize = 58;
    pub const SIGNIFICANT: usize = 62;
    pub const ABOVE_ONE: usize = 104;
    pub const ABOVE_TWO: usize = 128;
    pub const COUNT: usize = 134;
}

const INITIAL: [u8; context::COUNT] = [
    153, 200, 139, 141, 157, 154, 184, 184, 63, 153, 138, 138, 111, 141, 94, 138, 182, 154, 154, 154, 139, 139, 110, 110, 124, 125, 140, 153, 125, 127, 140, 109, 111, 143, 127, 111, 79, 108,
    123, 63, 110, 110, 124, 125, 140, 153, 125, 127, 140, 109, 111, 143, 127, 111, 79, 108, 123, 63, 91, 171, 134, 141, 111, 111, 125, 110, 110, 94, 124, 108, 124, 107, 125, 141, 179, 153,
    125, 107, 125, 141, 179, 153, 125, 107, 125, 141, 179, 153, 125, 140, 139, 182, 182, 152, 136, 152, 136, 153, 136, 139, 111, 136, 139, 111, 140, 92, 137, 138, 140, 152, 138, 139, 153, 74,
    149, 92, 139, 107, 122, 152, 140, 179, 166, 182, 140, 227, 122, 197, 138, 153, 136, 167, 152, 152,
];

const LEAST_PROBABLE: [[u8; 4]; 64] = [
    [128, 176, 208, 240], [128, 167, 197, 227], [128, 158, 187, 216], [123, 150, 178, 205], [116, 142, 169, 195], [111, 135, 160, 185], [105, 128, 152, 175], [100, 122, 144, 166],
    [95, 116, 137, 158], [90, 110, 130, 150], [85, 104, 123, 142], [81, 99, 117, 135], [77, 94, 111, 128], [73, 89, 105, 122], [69, 85, 100, 116], [66, 80, 95, 110],
    [62, 76, 90, 104], [59, 72, 86, 99], [56, 69, 81, 94], [53, 65, 77, 89], [51, 62, 73, 85], [48, 59, 69, 80], [46, 56, 66, 76], [43, 53, 63, 72],
    [41, 50, 59, 69], [39, 48, 56, 65], [37, 45, 54, 62], [35, 43, 51, 59], [33, 41, 48, 56], [32, 39, 46, 53], [30, 37, 43, 50], [29, 35, 41, 48],
    [27, 33, 39, 45], [26, 31, 37, 43], [24, 30, 35, 41], [23, 28, 33, 39], [22, 27, 32, 37], [21, 26, 30, 35], [20, 24, 29, 33], [19, 23, 27, 31],
    [18, 22, 26, 30], [17, 21, 25, 28], [16, 20, 23, 27], [15, 19, 22, 25], [14, 18, 21, 24], [14, 17, 20, 23], [13, 16, 19, 22], [12, 15, 18, 21],
    [12, 14, 17, 20], [11, 14, 16, 19], [11, 13, 15, 18], [10, 12, 15, 17], [10, 12, 14, 16], [9, 11, 13, 15], [9, 11, 12, 14], [8, 10, 12, 14],
    [8, 9, 11, 13], [7, 9, 11, 12], [7, 9, 10, 12], [7, 8, 10, 11], [6, 8, 9, 11], [6, 7, 9, 10], [6, 7, 8, 9], [2, 2, 2, 2],
];

const AFTER_LEAST: [u8; 64] = [
    0, 0, 1, 2, 2, 4, 4, 5, 6, 7, 8, 9, 9, 11, 11, 12, 13, 13, 15, 15, 16, 16, 18, 18, 19, 19, 21, 21, 22, 22, 23, 24, 24, 25, 26, 26, 27, 27, 28, 29, 29, 30, 30, 30, 31, 32, 32, 33, 33, 33, 34,
    34, 35, 35, 35, 36, 36, 36, 37, 37, 37, 38, 38, 63,
];

const NEXT: [[u8; 2]; 128] = {
    let mut next = [[0; 2]; 128];
    let mut state = 0;
    while state < 128 {
        let (index, likely) = (state >> 1, state as u8 & 1);
        let after = AFTER_LEAST[index] << 1;
        next[state][0] = if index >= 62 { state as u8 } else { state as u8 + 2 };
        next[state][1] = if index == 0 { likely ^ 1 } else { after | likely };
        state += 1;
    }
    next
};

pub type States = [u8; context::COUNT];

pub fn initial(qp: i32) -> States {
    INITIAL.map(|value| {
        let slope = i32::from(value >> 4) * 5 - 45;
        let offset = (i32::from(value & 15) << 3) - 16;
        let state = (((slope * qp.clamp(0, 51)) >> 4) + offset).clamp(1, 126);
        if state > 63 { ((state - 64) << 1 | 1) as u8 } else { ((63 - state) << 1) as u8 }
    })
}

pub struct Cabac<'a> {
    data: &'a [u8],
    next: usize,
    value: u64,
    range: u32,
    spare: u32,
    pub states: States,
}

impl<'a> Cabac<'a> {
    pub fn new(data: &'a [u8], states: States) -> Self {
        let mut cabac = Self { data, next: 0, value: 0, range: 0, spare: 0, states };
        cabac.restart(0);
        cabac
    }

    pub fn restart(&mut self, at: usize) {
        self.next = at;
        self.range = 510;
        self.value = 0;
        for _ in 0..5 {
            self.value = self.value << 8 | u64::from(self.data.get(self.next).copied().unwrap_or(0));
            self.next += 1;
        }
        self.spare = 31;
    }

    #[inline(always)]
    fn refill(&mut self) {
        if self.spare < 16 {
            self.load();
        }
    }

    #[inline]
    fn load(&mut self) {
        let word = match self.data.get(self.next..self.next + 4) {
            Some(bytes) => u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]),
            None => (0..4).fold(0, |word, step| word << 8 | u32::from(self.data.get(self.next + step).copied().unwrap_or(0))),
        };
        self.value = self.value << 32 | u64::from(word);
        self.next += 4;
        self.spare += 32;
    }

    #[inline(always)]
    pub fn bin(&mut self, index: usize) -> bool {
        let state = self.states[index] & 127;
        let least = u32::from(LEAST_PROBABLE[usize::from(state >> 1)][(self.range >> 6 & 3) as usize]);
        let most = self.range - least;
        let edge = u64::from(most) << self.spare;
        let bit;
        if self.value < edge {
            let shift = u32::from(most < 256);
            self.range = most << shift;
            self.spare -= shift;
            self.states[index] = NEXT[usize::from(state)][0];
            bit = state & 1;
        } else {
            self.value -= edge;
            let shift = least.leading_zeros() - 23;
            self.range = least << shift;
            self.spare -= shift;
            self.states[index] = NEXT[usize::from(state)][1];
            bit = state & 1 ^ 1;
        }
        self.refill();
        bit == 1
    }

    #[inline(always)]
    pub fn even(&mut self) -> bool {
        self.evens(1) == 1
    }

    #[inline(always)]
    pub fn evens(&mut self, count: u32) -> u32 {
        let mut bits = 0;
        for _ in 0..count.min(16) {
            self.spare -= 1;
            let edge = u64::from(self.range) << self.spare;
            let bit = self.value >= edge;
            self.value -= if bit { edge } else { 0 };
            bits = bits << 1 | u32::from(bit);
        }
        self.refill();
        bits
    }

    pub fn last(&mut self) -> bool {
        self.range -= 2;
        let edge = u64::from(self.range) << self.spare;
        if self.value >= edge {
            return true;
        }
        if self.range < 256 {
            self.range <<= 1;
            self.spare -= 1;
            self.refill();
        }
        false
    }

    pub fn position(&self) -> usize {
        (self.next * 8 - self.spare as usize).div_ceil(8)
    }

    pub fn is_past_end(&self) -> bool {
        self.position() > self.data.len()
    }

    pub fn rest(&self) -> &'a [u8] {
        self.data.get(self.position()..).unwrap_or(&[])
    }

    #[inline]
    pub fn remaining_level(&mut self, rice: u32) -> i32 {
        let mut prefix = 0;
        while prefix < 24 && self.even() {
            prefix += 1;
        }
        if prefix <= 3 {
            return (prefix << rice | self.evens(rice)) as i32;
        }
        let length = prefix - 3 + rice;
        let high = if length > 16 { self.evens(length - 16) } else { 0 };
        let low = self.evens(length.min(16));
        ((((1 << (prefix - 3)) + 2) << rice) + (high << 16 | low)) as i32
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    pub struct Writer {
        out: Vec<bool>,
        low: u32,
        range: u32,
        waiting: u32,
        is_first: bool,
        states: States,
    }

    impl Writer {
        pub fn new(states: States) -> Self {
            Self { out: Vec::new(), low: 0, range: 510, waiting: 0, is_first: true, states }
        }

        fn put(&mut self, bit: bool) {
            if self.is_first {
                self.is_first = false;
            } else {
                self.out.push(bit);
            }
            self.out.extend(std::iter::repeat_n(!bit, self.waiting as usize));
            self.waiting = 0;
        }

        fn shift(&mut self) {
            if self.low < 256 {
                self.put(false);
            } else if self.low >= 512 {
                self.low -= 512;
                self.put(true);
            } else {
                self.low -= 256;
                self.waiting += 1;
            }
            self.low <<= 1;
        }

        fn renormalize(&mut self) {
            while self.range < 256 {
                self.shift();
                self.range <<= 1;
            }
        }

        pub fn bin(&mut self, index: usize, bit: bool) {
            let state = self.states[index];
            let least = u32::from(LEAST_PROBABLE[usize::from(state >> 1)][(self.range >> 6 & 3) as usize]);
            self.range -= least;
            let is_least = bit != (state & 1 == 1);
            if is_least {
                self.low += self.range;
                self.range = least;
            }
            self.states[index] = NEXT[usize::from(state)][usize::from(is_least)];
            self.renormalize();
        }

        pub fn even(&mut self, bit: bool) {
            self.low <<= 1;
            if bit {
                self.low += self.range;
            }
            if self.low >= 1024 {
                self.put(true);
                self.low -= 1024;
            } else if self.low < 512 {
                self.put(false);
            } else {
                self.low -= 512;
                self.waiting += 1;
            }
        }

        pub fn last(&mut self, bit: bool) {
            self.range -= 2;
            if bit {
                self.low += self.range;
                self.range = 2;
                self.renormalize();
                self.put(self.low >> 9 & 1 == 1);
                self.out.push(self.low >> 8 & 1 == 1);
                self.out.push(true);
                while self.out.len() % 8 != 0 {
                    self.out.push(false);
                }
                (self.low, self.range, self.is_first) = (0, 510, true);
            } else {
                self.renormalize();
            }
        }

        pub fn raw(&mut self, bytes: &[u8]) {
            for byte in bytes {
                self.out.extend((0..8).rev().map(|at| byte >> at & 1 == 1));
            }
        }

        pub fn bytes(&self) -> Vec<u8> {
            self.out.chunks(8).map(|bits| bits.iter().fold(0, |byte, bit| byte << 1 | u8::from(*bit)) << (8 - bits.len())).collect()
        }
    }

    #[test]
    fn reads_back_what_a_coder_wrote() {
        for qp in [0, 22, 51] {
            let states = initial(qp);
            let mut writer = Writer::new(states);
            let mut seed = 7u32 + qp as u32;
            let mut next = || {
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                seed >> 16
            };
            let steps: Vec<_> = (0..20_000).map(|_| (next() % 8, next() as usize % context::COUNT, next() % 5 == 0)).collect();
            for (kind, index, bit) in &steps {
                match kind {
                    0 | 1 => writer.even(*bit),
                    2 => {
                        writer.last(*bit);
                        if *bit {
                            writer.raw(&[0xa5, 0]);
                        }
                    }
                    _ => writer.bin(*index, *bit),
                }
            }
            writer.last(true);
            let bytes = writer.bytes();
            let mut cabac = Cabac::new(&bytes, states);
            for (kind, index, bit) in &steps {
                match kind {
                    0 | 1 => assert_eq!(cabac.even(), *bit),
                    2 => {
                        assert_eq!(cabac.last(), *bit);
                        if *bit {
                            assert_eq!(cabac.rest()[..2], [0xa5, 0]);
                            cabac.restart(cabac.position() + 2);
                        }
                    }
                    _ => assert_eq!(cabac.bin(*index), *bit),
                }
            }
            assert!(cabac.last());
            assert_eq!(cabac.position(), bytes.len());
            assert!(!cabac.is_past_end());
        }
    }

    #[test]
    fn ends_on_missing_data() {
        let mut cabac = Cabac::new(&[], initial(30));
        for index in 0..5000 {
            cabac.bin(index % context::COUNT);
            assert!(cabac.remaining_level(4) >= 0);
        }
        assert!(cabac.is_past_end());
    }
}
