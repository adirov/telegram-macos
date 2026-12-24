use crate::params::Sps;

pub trait Sample: Copy + Default + Send + Sync + PartialEq + 'static {
    fn int(self) -> i32;
    fn cut(value: i32) -> Self;
    fn add(row: &mut [Self], change: &[i16], most: i32);
}

impl Sample for u8 {
    #[inline(always)]
    fn int(self) -> i32 {
        i32::from(self)
    }

    #[inline(always)]
    fn cut(value: i32) -> Self {
        value as u8
    }

    #[inline(always)]
    fn add(row: &mut [Self], change: &[i16], _: i32) {
        for (sample, change) in row.iter_mut().zip(change) {
            *sample = i16::from(*sample).saturating_add(*change).clamp(0, 255) as u8;
        }
    }
}

impl Sample for u16 {
    #[inline(always)]
    fn int(self) -> i32 {
        i32::from(self)
    }

    #[inline(always)]
    fn cut(value: i32) -> Self {
        value as u16
    }

    #[inline(always)]
    fn add(row: &mut [Self], change: &[i16], most: i32) {
        for (sample, change) in row.iter_mut().zip(change) {
            *sample = (*sample as i16).saturating_add(*change).clamp(0, most as i16) as u16;
        }
    }
}

#[derive(Clone, Default)]
pub struct Plane<P> {
    pub data: Vec<P>,
    pub stride: usize,
    pub width: usize,
    pub height: usize,
}

impl<P: Sample> Plane<P> {
    fn new(width: usize, height: usize) -> Self {
        let stride = width.next_multiple_of(16);
        Self { data: vec![P::default(); stride * height], stride, width, height }
    }

    #[inline(always)]
    pub fn row(&self, x: usize, y: usize, count: usize) -> &[P] {
        let at = y * self.stride + x;
        &self.data[at..at + count]
    }

    #[inline(always)]
    pub fn row_mut(&mut self, x: usize, y: usize, count: usize) -> &mut [P] {
        let at = y * self.stride + x;
        &mut self.data[at..at + count]
    }

    pub fn fill(&mut self, x: usize, y: usize, width: usize, height: usize, value: P) {
        let (right, bottom) = ((x + width).min(self.width), (y + height).min(self.height));
        for row in y..bottom {
            self.row_mut(x, row, right - x).fill(value);
        }
    }

    pub fn copy(&mut self, from: &Self, x: usize, y: usize, width: usize, height: usize) {
        let (right, bottom) = ((x + width).min(self.width), (y + height).min(self.height));
        for row in y..bottom {
            self.row_mut(x, row, right - x).copy_from_slice(from.row(x, row, right - x));
        }
    }
}

#[derive(Default)]
pub struct Frame<P> {
    pub planes: [Plane<P>; 3],
}

impl<P: Sample> Frame<P> {
    pub fn new(sps: &Sps) -> Self {
        let half = (sps.width / 2, sps.height / 2);
        Self { planes: [Plane::new(sps.width, sps.height), Plane::new(half.0, half.1), Plane::new(half.0, half.1)] }
    }

    pub fn fits(&self, sps: &Sps) -> bool {
        (self.planes[0].width, self.planes[0].height) == (sps.width, sps.height)
    }
}
