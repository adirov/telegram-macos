#![forbid(unsafe_code)]

mod canonical;
mod clusters;
mod decompositions;
mod properties;

pub use canonical::{decomposed, is_same};
pub use clusters::{cluster_end, combining_class, joins_the_last, joins_the_next};
