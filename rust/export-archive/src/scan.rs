use crate::error::Error;
use crate::files::{self, Kind, NOT_FOUND};
use std::fs;
use std::path::Path;

pub struct Item {
    pub path: String,
    pub size: u64,
}

pub fn scan(folder: &Path) -> Result<Vec<Item>, Error> {
    if !files::is_folder(folder) {
        return Err(Error::NotAFolder(folder.into()));
    }
    let mut items = Vec::new();
    walk(folder, "", &mut items)?;
    Ok(items)
}

fn walk(folder: &Path, prefix: &str, items: &mut Vec<Item>) -> Result<(), Error> {
    let failed = |error| Error::io("list", folder, &error);
    let mut names = Vec::new();
    for entry in fs::read_dir(folder).map_err(failed)? {
        let name = entry.map_err(failed)?.file_name();
        names.push(name.into_string().map_err(|name| Error::code("stat", &folder.join(name), NOT_FOUND))?);
    }
    names.sort_unstable();
    for name in names {
        let path = folder.join(&name);
        let info = files::info(&path, "stat")?;
        let name = format!("{prefix}{name}");
        match info.kind {
            Kind::Folder => walk(&path, &format!("{name}/"), items)?,
            Kind::File => items.push(Item { path: name, size: info.size }),
            Kind::Other => {}
        }
    }
    Ok(())
}
