#![forbid(unsafe_code)]

mod bits;
mod cabac;
mod ctu;
mod deblock;
mod decoder;
mod frame;
mod grid;
mod hash;
mod intra;
mod layout;
mod params;
mod sao;
mod scaling;
mod slice;
mod store;
mod tools;
mod transform;

pub use bits::split;
pub use decoder::Decoder;
pub use hash::Md5;
#[cfg(debug_assertions)]
pub use tools::coverage;

use frame::Frame;
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Error {
    Damaged,
    Unsupported,
    Full,
}

impl std::fmt::Display for Error {
    fn fmt(&self, out: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        out.write_str(match self {
            Self::Damaged => "the video data is damaged",
            Self::Unsupported => "the video uses an unsupported feature",
            Self::Full => "decoded pictures were not taken",
        })
    }
}

impl std::error::Error for Error {}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Crop {
    pub left: usize,
    pub right: usize,
    pub top: usize,
    pub bottom: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Colour {
    pub primaries: u8,
    pub transfer: u8,
    pub matrix: u8,
    pub is_full_range: bool,
}

impl Default for Colour {
    fn default() -> Self {
        Self { primaries: 2, transfer: 2, matrix: 2, is_full_range: false }
    }
}

#[derive(Clone)]
enum Stored {
    Bytes(Arc<Frame<u8>>),
    Wide(Arc<Frame<u16>>),
}

#[derive(Clone, Copy)]
pub enum Samples<'a> {
    Bytes(&'a [u8]),
    Wide(&'a [u16]),
}

#[derive(Clone, Copy)]
pub struct PlaneView<'a> {
    pub samples: Samples<'a>,
    pub stride: usize,
    pub width: usize,
    pub height: usize,
}

#[derive(Clone)]
pub struct Picture {
    pub time: i64,
    pub width: usize,
    pub height: usize,
    pub crop: Crop,
    pub depth: [u32; 2],
    pub colour: Colour,
    pub is_verified: Option<bool>,
    stored: Stored,
}

impl Picture {
    pub fn plane(&self, index: usize) -> PlaneView<'_> {
        fn cropped<P: frame::Sample>(plane: &frame::Plane<P>, left: usize, top: usize) -> (&[P], usize) {
            (&plane.data[top * plane.stride + left..], plane.stride)
        }
        let index = index.min(2);
        let half = usize::from(index > 0);
        let (left, top) = (self.crop.left >> half, self.crop.top >> half);
        let (samples, stride) = match &self.stored {
            Stored::Bytes(frame) => {
                let (samples, stride) = cropped(&frame.planes[index], left, top);
                (Samples::Bytes(samples), stride)
            }
            Stored::Wide(frame) => {
                let (samples, stride) = cropped(&frame.planes[index], left, top);
                (Samples::Wide(samples), stride)
            }
        };
        PlaneView { samples, stride, width: self.width >> half, height: self.height >> half }
    }
}
