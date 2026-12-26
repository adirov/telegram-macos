use crate::aes::Aes256;
use crate::sha256::{Digest, Mac};
use crate::wipe::wipe;

pub const SALT: usize = 16;
pub const EXPORT_ID: usize = 16;
pub const FILE_ID: usize = 8;
pub const NONCE: usize = 8;
pub const TAG: usize = 32;
pub const OVERHEAD: u64 = 16 + TAG as u64;
pub const HEADER: usize = MAGIC.len() + EXPORT_ID + FILE_ID + 5;

const MAGIC: [u8; 4] = *b"TGX1";

pub struct Keys {
    pub cipher: Aes256,
    pub mac: Mac,
}

impl Keys {
    pub fn derive(password: &str, salt: &[u8], iterations: u32) -> Option<Self> {
        if password.is_empty() || salt.is_empty() || iterations == 0 {
            return None;
        }
        let mut master = Mac::new(password.as_bytes()).stretch(salt, iterations);
        let keys = Self::expand(&master);
        wipe(&mut master);
        Some(keys)
    }

    fn expand(master: &Digest) -> Self {
        let master = Mac::new(master);
        let mut encryption = master.authenticate(b"TGX1 encryption key\x01");
        let mut authentication = master.authenticate(b"TGX1 authentication key\x01");
        let keys = Self { cipher: Aes256::new(&encryption), mac: Mac::new(&authentication) };
        wipe(&mut encryption);
        wipe(&mut authentication);
        keys
    }

    pub fn password_check(&self, export_id: &[u8; EXPORT_ID]) -> Digest {
        self.mac.authenticate(&[b"TGX1 password check", export_id.as_slice()].concat())
    }
}

pub fn header(export_id: &[u8; EXPORT_ID], file_id: [u8; FILE_ID], index: u32, is_last: bool) -> [u8; HEADER] {
    let mut header = [0; HEADER];
    header[..4].copy_from_slice(&MAGIC);
    header[4..20].copy_from_slice(export_id);
    header[20..28].copy_from_slice(&file_id);
    header[28..32].copy_from_slice(&index.to_be_bytes());
    header[32] = u8::from(is_last);
    header
}

pub fn hexadecimal(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}
