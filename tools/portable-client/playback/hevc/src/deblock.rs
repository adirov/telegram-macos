use crate::{
    ctu::chroma_qp,
    frame::{Frame, Plane, Sample},
    grid::Grid,
    layout::Layout,
    params::{Pps, Sps},
    tools::{Tool, used, used_if},
};

const BETA: [u8; 52] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 26, 28, 30, 32, 34, 36, 38, 40, 42, 44, 46, 48, 50, 52, 54, 56, 58, 60, 62, 64,
];
const TC: [u8; 54] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 9, 10, 11, 13, 14, 16, 18, 20, 22, 24,
];

struct Strength {
    beta: i32,
    tc: i32,
    most: i32,
    keeps: [bool; 2],
}

pub fn picture<P: Sample>(frame: &mut Frame<P>, grid: &Grid, layout: &Layout, sps: &Sps, pps: &Pps) {
    for is_upright in [true, false] {
        let strengths = if is_upright { &grid.upright } else { &grid.level };
        for row in 0..grid.down {
            if !is_upright && row % 2 != 0 {
                continue;
            }
            let line = &strengths[row * grid.across..(row + 1) * grid.across];
            for (column, strength) in line.iter().enumerate().filter(|(_, strength)| **strength > 0) {
                edge(frame, grid, layout, sps, pps, (column * 4, row * 4), is_upright, i32::from(*strength));
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
#[inline(always)]
fn edge<P: Sample>(frame: &mut Frame<P>, grid: &Grid, layout: &Layout, sps: &Sps, pps: &Pps, (x, y): (usize, usize), is_upright: bool, strength: i32) {
    let after = grid.coarse(x, y);
    let before = if is_upright { grid.coarse(x - 1, y) } else { grid.coarse(x, y - 1) };
    let place = (y >> sps.ctb) * layout.columns + (x >> sps.ctb);
    let deblocking = &grid.slices[grid.applied[place] as usize].deblocking;
    let qp = (i32::from(grid.qp[before]) + i32::from(grid.qp[after]) + 1) >> 1;
    let keeps = [grid.lossless[before], grid.lossless[after]];
    let tc = |qp: i32, depth: u32| i32::from(TC[(qp + 2 * (strength - 1) + deblocking.tc).clamp(0, 53) as usize]) << (depth - 8);
    let step = |plane: &Plane<P>| if is_upright { (1, plane.stride) } else { (plane.stride, 1) };

    let depth = sps.depth[0];
    let luma = Strength {
        beta: i32::from(BETA[(qp + deblocking.beta).clamp(0, 51) as usize]) << (depth - 8),
        tc: tc(qp, depth),
        most: (1 << depth) - 1,
        keeps,
    };
    let plane = &mut frame.planes[0];
    let (across, along) = step(plane);
    smooth_luma(&mut plane.data[y * plane.stride + x - 4 * across..], across, along, &luma);

    if strength < 2 || (if is_upright { x } else { y }) % 16 != 0 {
        return;
    }
    let depth = sps.depth[1];
    for (plane, offset) in frame.planes[1..].iter_mut().zip(pps.chroma_qp) {
        let chroma = Strength { beta: 0, tc: tc(chroma_qp(qp + offset), depth), most: (1 << depth) - 1, keeps };
        let (across, along) = step(plane);
        smooth_chroma(&mut plane.data[y / 2 * plane.stride + x / 2 - 2 * across..], across, along, &chroma);
    }
}

#[inline(always)]
fn smooth_luma<P: Sample>(data: &mut [P], across: usize, along: usize, strength: &Strength) {
    let Strength { beta, tc, most, keeps } = *strength;
    let mut lines = [[0i32; 8]; 4];
    for (at, line) in lines.iter_mut().enumerate() {
        for (step, value) in line.iter_mut().enumerate() {
            *value = data[at * along + step * across].int();
        }
    }
    let bend = |line: &[i32; 8]| ((line[1] - 2 * line[2] + line[3]).abs(), (line[6] - 2 * line[5] + line[4]).abs());
    let (first, last) = (bend(&lines[0]), bend(&lines[3]));
    let (sides, ends) = ((first.0 + last.0, first.1 + last.1), (first.0 + first.1, last.0 + last.1));
    if ends.0 + ends.1 >= beta || tc == 0 {
        return;
    }
    let is_flat = |line: &[i32; 8], bend: i32| {
        2 * bend < beta >> 2 && (line[0] - line[3]).abs() + (line[4] - line[7]).abs() < beta >> 3 && (line[3] - line[4]).abs() < (5 * tc + 1) >> 1
    };
    let is_strong = is_flat(&lines[0], ends.0) && is_flat(&lines[3], ends.1);
    let limit = (beta + (beta >> 1)) >> 3;
    let near = [sides.0 < limit, sides.1 < limit];
    used(if is_strong { Tool::DeblockLumaStrong } else { Tool::DeblockLumaNormal });
    used_if(!is_strong && (near[0] || near[1]), Tool::DeblockLumaNormalSide);
    used_if(keeps[0] || keeps[1], Tool::DeblockKeepsLossless);
    for (at, line) in lines.iter().enumerate() {
        let [p3, p2, p1, p0, q0, q1, q2, q3] = *line;
        let mut out = *line;
        if is_strong {
            let near = |value: i32, old: i32| value.clamp(old - 2 * tc, old + 2 * tc);
            out[3] = near((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3, p0);
            out[2] = near((p2 + p1 + p0 + q0 + 2) >> 2, p1);
            out[1] = near((2 * p3 + 3 * p2 + p1 + p0 + q0 + 4) >> 3, p2);
            out[4] = near((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3, q0);
            out[5] = near((p0 + q0 + q1 + q2 + 2) >> 2, q1);
            out[6] = near((p0 + q0 + q1 + 3 * q2 + 2 * q3 + 4) >> 3, q2);
        } else {
            let change = (9 * (q0 - p0) - 3 * (q1 - p1) + 8) >> 4;
            if change.abs() >= tc * 10 {
                continue;
            }
            let change = change.clamp(-tc, tc);
            out[3] = p0 + change;
            out[4] = q0 - change;
            if near[0] {
                out[2] = p1 + ((((p2 + p0 + 1) >> 1) - p1 + change) >> 1).clamp(-(tc >> 1), tc >> 1);
            }
            if near[1] {
                out[5] = q1 + ((((q2 + q0 + 1) >> 1) - q1 - change) >> 1).clamp(-(tc >> 1), tc >> 1);
            }
        }
        for step in 1..7 {
            if !keeps[usize::from(step > 3)] {
                data[at * along + step * across] = P::cut(out[step].clamp(0, most));
            }
        }
    }
}

#[inline(always)]
fn smooth_chroma<P: Sample>(data: &mut [P], across: usize, along: usize, strength: &Strength) {
    let Strength { tc, most, keeps, .. } = *strength;
    if tc == 0 {
        return;
    }
    used(Tool::DeblockChroma);
    for at in 0..2 {
        let [p1, p0, q0, q1] = std::array::from_fn(|step| data[at * along + step * across].int());
        let change = ((((q0 - p0) << 2) + p1 - q1 + 4) >> 3).clamp(-tc, tc);
        if !keeps[0] {
            data[at * along + across] = P::cut((p0 + change).clamp(0, most));
        }
        if !keeps[1] {
            data[at * along + 2 * across] = P::cut((q0 - change).clamp(0, most));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn filtered(line: [u8; 8], beta: i32, tc: i32, keeps: [bool; 2]) -> [u8; 8] {
        let mut data: Vec<u8> = (0..4).flat_map(|_| line).collect();
        smooth_luma(&mut data, 1, 8, &Strength { beta, tc, most: 255, keeps });
        assert!(data.chunks(8).all(|row| row == &data[..8]));
        data[..8].try_into().unwrap()
    }

    #[test]
    fn a_small_step_between_flat_blocks_becomes_a_ramp() {
        assert_eq!(filtered([100, 100, 100, 100, 108, 108, 108, 108], 64, 24, [false; 2]), [100, 101, 102, 103, 105, 106, 107, 108]);
        assert_eq!(filtered([100, 100, 100, 100, 108, 108, 108, 108], 64, 24, [true, false]), [100, 100, 100, 100, 105, 106, 107, 108]);
    }

    #[test]
    fn a_real_edge_stays() {
        let line = [20, 20, 20, 20, 220, 220, 220, 220];
        assert_eq!(filtered(line, 64, 10, [false; 2]), line);
        let rough = [20, 90, 20, 90, 20, 90, 20, 90];
        assert_eq!(filtered(rough, 64, 10, [false; 2]), rough);
    }
}
