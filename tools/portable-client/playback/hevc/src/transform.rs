const ANGLES: [i32; 33] = [
    64, 90, 90, 90, 89, 88, 87, 85, 83, 82, 80, 78, 75, 73, 70, 67, 64, 61, 57, 54, 50, 46, 43, 38, 36, 31, 25, 22, 18, 13, 9, 4, 0,
];

const MATRIX: [[i32; 32]; 32] = {
    let mut matrix = [[64; 32]; 32];
    let mut row = 1;
    while row < 32 {
        let mut column = 0;
        while column < 32 {
            let turn = row * (2 * column + 1) % 128;
            let turn = if turn > 64 { 128 - turn } else { turn };
            matrix[row][column] = if turn > 32 { -ANGLES[64 - turn] } else { ANGLES[turn] };
            column += 1;
        }
        row += 1;
    }
    matrix
};

pub type Block = [i16; 1024];

#[inline(always)]
fn gather<const L: usize, const N: usize>(rows: &[[i32; L]; 32], from: usize, step: usize, used: usize, scale: usize) -> [[i32; L]; N] {
    let mut out = [[0; L]; N];
    let mut row = from;
    while row < used {
        let factors = &MATRIX[row * scale];
        let values = &rows[row];
        for (at, sums) in out.iter_mut().enumerate() {
            for (sum, value) in sums.iter_mut().zip(values) {
                *sum += factors[at] * value;
            }
        }
        row += step;
    }
    out
}

#[inline(always)]
fn join<const L: usize, const N: usize>(even: &[[i32; L]], odd: &[[i32; L]]) -> [[i32; L]; N] {
    let mut out = [[0; L]; N];
    for at in 0..N / 2 {
        for lane in 0..L {
            out[at][lane] = even[at][lane] + odd[at][lane];
            out[N - 1 - at][lane] = even[at][lane] - odd[at][lane];
        }
    }
    out
}

#[inline(always)]
fn lanes<const L: usize>(rows: &[[i32; L]; 32], log2: usize, used: usize) -> [[i32; L]; 32] {
    let scale = 32 >> log2;
    let top = 1 << (log2 - 2);
    let four: [[i32; L]; 4] = join(&gather::<L, 2>(rows, 0, 2 * top, used, scale), &gather::<L, 2>(rows, top, 2 * top, used, scale));
    if log2 == 2 {
        return join::<L, 32>(&spread(&four), &[[0; L]; 16]);
    }
    let eight: [[i32; L]; 8] = join(&four, &gather::<L, 4>(rows, top / 2, top, used, scale));
    if log2 == 3 {
        return join::<L, 32>(&spread(&eight), &[[0; L]; 16]);
    }
    let sixteen: [[i32; L]; 16] = join(&eight, &gather::<L, 8>(rows, top / 4, top / 2, used, scale));
    if log2 == 4 {
        return join::<L, 32>(&sixteen, &[[0; L]; 16]);
    }
    join(&sixteen, &gather::<L, 16>(rows, 1, 2, used, scale))
}

#[inline(always)]
fn spread<const L: usize>(values: &[[i32; L]]) -> [[i32; L]; 16] {
    let mut out = [[0; L]; 16];
    out[..values.len()].copy_from_slice(values);
    out
}

#[inline(always)]
fn pass<const L: usize>(log2: usize, from: &[i16], used: usize, columns: usize, shift: u32, to: &mut [i16]) {
    let size = 1 << log2;
    let round = 1 << (shift - 1);
    let mut rows = [[0; L]; 32];
    for left in (0..columns).step_by(L) {
        for (row, values) in rows[..used].iter_mut().zip(from.chunks_exact(size)) {
            for (value, source) in row.iter_mut().zip(&values[left..left + L]) {
                *value = i32::from(*source);
            }
        }
        let out = lanes(&rows, log2, used);
        for (at, values) in out[..size].iter().enumerate() {
            for (lane, value) in values.iter().enumerate() {
                to[(left + lane) << log2 | at] = ((value + round) >> shift).clamp(-32768, 32767) as i16;
            }
        }
    }
}

pub fn cosine(log2: usize, block: &mut Block, last: (usize, usize), depth: u32, middle: &mut Block) {
    let area = 1 << (2 * log2);
    let shift = 20 - depth;
    if last == (0, 0) {
        let first = (i32::from(block[0]) + 1) >> 1;
        let value = (64 * first + (1 << (shift - 1))) >> shift;
        block[..area].fill(value.clamp(-32768, 32767) as i16);
        return;
    }
    if log2 == 2 {
        pass::<4>(log2, &block[..area], last.1 + 1, last.0 + 1, 7, middle);
        pass::<4>(log2, &middle[..area], last.0 + 1, 4, shift, block);
    } else {
        pass::<8>(log2, &block[..area], last.1 + 1, last.0 + 1, 7, middle);
        pass::<8>(log2, &middle[..area], last.0 + 1, 1 << log2, shift, block);
    }
}

pub fn sine(block: &mut Block, depth: u32) {
    let turn = |from: &[i16; 16], shift: u32| {
        let mut out = [0; 16];
        for column in 0..4 {
            let [a, b, c, d] = [0, 4, 8, 12].map(|row| i32::from(from[row + column]));
            let sums = [
                29 * a + 74 * b + 84 * c + 55 * d,
                55 * a + 74 * b - 29 * c - 84 * d,
                74 * a - 74 * c + 74 * d,
                84 * a - 74 * b + 55 * c - 29 * d,
            ];
            for (at, sum) in sums.into_iter().enumerate() {
                out[column * 4 + at] = ((sum + (1 << (shift - 1))) >> shift).clamp(-32768, 32767) as i16;
            }
        }
        out
    };
    let mut first = [0; 16];
    first.copy_from_slice(&block[..16]);
    block[..16].copy_from_slice(&turn(&turn(&first, 7), 20 - depth));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn slow(log2: usize, block: &Block, depth: u32) -> Vec<i16> {
        let size = 1usize << log2;
        let factor = |row: usize, column: usize| i64::from(MATRIX[row * (32 >> log2)][column]);
        let clip = |sum: i64, shift: u32| ((sum + (1 << (shift - 1))) >> shift).clamp(-32768, 32767);
        let mut middle = vec![0; size * size];
        for x in 0..size {
            for y in 0..size {
                middle[y * size + x] = clip((0..size).map(|row| factor(row, y) * i64::from(block[row * size + x])).sum(), 7);
            }
        }
        let mut out = vec![0; size * size];
        for y in 0..size {
            for x in 0..size {
                out[y * size + x] = clip((0..size).map(|column| factor(column, x) * middle[y * size + column]).sum(), 20 - depth) as i16;
            }
        }
        out
    }

    #[test]
    fn the_matrix_has_the_known_rows() {
        assert_eq!(MATRIX[1][..16], [90, 90, 88, 85, 82, 78, 73, 67, 61, 54, 46, 38, 31, 22, 13, 4]);
        assert_eq!(MATRIX[8][..4], [83, 36, -36, -83]);
        assert_eq!(MATRIX[4][..8], [89, 75, 50, 18, -18, -50, -75, -89]);
        assert_eq!(MATRIX[16][..4], [64, -64, -64, 64]);
    }

    #[test]
    fn the_fast_transform_equals_the_definition() {
        let mut seed = 5u32;
        for round in 0..400 {
            let log2 = 2 + round % 4;
            let size = 1 << log2;
            let mut next = || {
                seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                (seed >> 8) as usize
            };
            let last = (next() % size, next() % size);
            let mut block = [0; 1024];
            for y in 0..=last.1 {
                for x in 0..=last.0 {
                    let scale = if round % 3 == 0 { 0 } else { 5 };
                    block[y * size + x] = next() as i16 >> scale;
                }
            }
            for depth in [8, 10] {
                let mut fast = block;
                cosine(log2, &mut fast, last, depth, &mut [0; 1024]);
                assert_eq!(fast[..size * size], slow(log2, &block, depth), "{size} {last:?} {depth}");
            }
        }
    }
}
