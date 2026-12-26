#![forbid(unsafe_code)]

mod single;
mod wide;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Charset {
    Iso8859_1,
    Iso8859_2,
    Iso8859_5,
    Iso8859_7,
    Iso8859_9,
    Iso8859_15,
    Windows1250,
    Windows1251,
    Windows1252,
    Windows1253,
    Windows1254,
    Koi8R,
    Koi8U,
    MacRoman,
    ShiftJis,
    EucJp,
    Gb18030,
    Big5,
    EucKr,
}

impl Charset {
    pub fn decode(self, bytes: &[u8]) -> Option<String> {
        if bytes.is_ascii() {
            return String::from_utf8(bytes.to_vec()).ok();
        }
        match self {
            Self::Iso8859_1 => single::decode("", bytes),
            Self::Iso8859_2 => single::decode(single::ISO_8859_2, bytes),
            Self::Iso8859_5 => single::decode(single::ISO_8859_5, bytes),
            Self::Iso8859_7 => single::decode(single::ISO_8859_7, bytes),
            Self::Iso8859_9 => single::decode(single::ISO_8859_9, bytes),
            Self::Iso8859_15 => single::decode(single::ISO_8859_15, bytes),
            Self::Windows1250 => single::decode(single::WINDOWS_1250, bytes),
            Self::Windows1251 => single::decode(single::WINDOWS_1251, bytes),
            Self::Windows1252 => single::decode(single::WINDOWS_1252, bytes),
            Self::Windows1253 => single::decode(single::WINDOWS_1253, bytes),
            Self::Windows1254 => single::decode(single::WINDOWS_1254, bytes),
            Self::Koi8R => single::decode(single::KOI8_R, bytes),
            Self::Koi8U => single::decode(single::KOI8_U, bytes),
            Self::MacRoman => single::decode(single::MAC_ROMAN, bytes),
            Self::ShiftJis => wide::SHIFT_JIS.decode(bytes),
            Self::EucJp => wide::SHIFT_JIS.decode(&shift_jis(bytes)?),
            Self::Gb18030 => wide::GB_18030.decode(bytes),
            Self::Big5 => wide::BIG_5.decode(bytes),
            Self::EucKr => wide::EUC_KR.decode(bytes),
        }
    }
}

fn shift_jis(euc_jp: &[u8]) -> Option<Vec<u8>> {
    let mut result = Vec::with_capacity(euc_jp.len());
    let mut rest = euc_jp;
    loop {
        rest = match *rest {
            [] => return Some(result),
            [byte @ 0..=0x7F, ref rest @ ..] | [0x8E, byte @ 0xA1..=0xDF, ref rest @ ..] => {
                result.push(byte);
                rest
            }
            [lead @ 0xA1..=0xFE, trail @ 0xA1..=0xFE, ref rest @ ..] => {
                let (row, cell) = (lead - 0xA1, trail - 0xA1);
                let first = if row < 62 { 0x81 } else { 0xC1 };
                let start = match cell {
                    _ if row % 2 == 1 => 0x9F,
                    0..63 => 0x40,
                    _ => 0x41,
                };
                result.extend([first + row / 2, start + cell]);
                rest
            }
            _ => return None,
        }
    }
}
