use crate::{
    Error,
    params::{Pps, Sps},
};

pub struct Layout {
    pub columns: usize,
    pub rows: usize,
    pub place: Vec<u32>,
    pub order: Vec<u32>,
    pub tile: Vec<u32>,
    pub is_tile_left: Vec<bool>,
}

fn bounds(count: usize, sizes: Option<&[usize]>, total: usize) -> Result<Vec<usize>, Error> {
    if count > total {
        return Err(Error::Damaged);
    }
    let Some(sizes) = sizes else { return Ok((0..=count).map(|index| index * total / count).collect()) };
    let mut ends = vec![0];
    let mut at = 0;
    for size in sizes {
        at += size;
        ends.push(at);
    }
    if at >= total {
        return Err(Error::Damaged);
    }
    ends.push(total);
    Ok(ends)
}

impl Layout {
    pub fn new(sps: &Sps, pps: &Pps) -> Result<Self, Error> {
        let (columns, rows) = (sps.width.div_ceil(1 << sps.ctb), sps.height.div_ceil(1 << sps.ctb));
        let (across, down) = match &pps.tiles {
            None => (vec![0, columns], vec![0, rows]),
            Some(tiles) => {
                let sizes = tiles.sizes.as_ref();
                (bounds(tiles.columns, sizes.map(|sizes| &sizes.0[..]), columns)?, bounds(tiles.rows, sizes.map(|sizes| &sizes.1[..]), rows)?)
            }
        };
        let mut layout = Self {
            columns,
            rows,
            place: Vec::with_capacity(columns * rows),
            order: vec![0; columns * rows],
            tile: vec![0; columns * rows],
            is_tile_left: (0..columns).map(|column| across.contains(&column)).collect(),
        };
        let mut tile = 0;
        for (top, bottom) in down.iter().zip(&down[1..]) {
            for (left, right) in across.iter().zip(&across[1..]) {
                for row in *top..*bottom {
                    for column in *left..*right {
                        let at = row * columns + column;
                        layout.order[at] = layout.place.len() as u32;
                        layout.tile[at] = tile;
                        layout.place.push(at as u32);
                    }
                }
                tile += 1;
            }
        }
        Ok(layout)
    }
}
