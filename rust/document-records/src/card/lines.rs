use crate::signs::{is_alone, trimmed, upper};
use std::borrow::Cow;
use telegram_characters::joins_the_last;

const QUOTED_PRINTABLE: &[u8] = b"QUOTED-PRINTABLE";

pub(crate) struct Lines<'a> {
    rest: &'a str,
}

impl<'a> Lines<'a> {
    pub(crate) fn new(text: &'a str) -> Self {
        Self { rest: text }
    }
}

impl<'a> Iterator for Lines<'a> {
    type Item = Cow<'a, str>;

    fn next(&mut self) -> Option<Cow<'a, str>> {
        let mut line = Cow::Borrowed("");
        let mut has_value = false;
        let mut is_quoted = None;
        while !self.rest.is_empty() {
            let end = self.rest.bytes().position(|byte| matches!(byte, b'\n' | b'\r'));
            let (part, rest) = self.rest.split_at(end.unwrap_or(self.rest.len()));
            line += part;
            has_value = has_value || part.contains(':');
            self.rest = rest.strip_prefix("\r\n").unwrap_or(rest.get(1..).unwrap_or_default());
            if rest.is_empty() {
                break;
            }
            let folded = self.rest.strip_prefix([' ', '\t']);
            let may_go_on = has_value
                && line.ends_with('=')
                && is_alone(&line, line.len() - 1..line.len())
                && !folded.is_some_and(starts_with_a_code);
            if may_go_on && *is_quoted.get_or_insert_with(|| is_quoted_printable(&line)) {
                line = without_the_last(line);
                continue;
            }
            match folded {
                Some(rest) => self.rest = rest,
                None => return Some(line),
            }
        }
        (!line.is_empty()).then_some(line)
    }
}

fn without_the_last(line: Cow<'_, str>) -> Cow<'_, str> {
    match line {
        Cow::Borrowed(line) => line[..line.len() - 1].into(),
        Cow::Owned(mut line) => {
            line.pop();
            line.into()
        }
    }
}

fn starts_with_a_code(text: &str) -> bool {
    text.as_bytes().first_chunk::<2>().is_some_and(|digits| digits.iter().all(u8::is_ascii_hexdigit))
}

fn is_quoted_printable(line: &str) -> bool {
    let starts = line.as_bytes().windows(QUOTED_PRINTABLE.len()).enumerate();
    let mut ends =
        starts.filter(|(_, part)| part.eq_ignore_ascii_case(QUOTED_PRINTABLE)).map(|(start, part)| start + part.len());
    ends.any(|end| !line[end..].starts_with(is_a_mark))
}

fn is_a_mark(character: char) -> bool {
    let only_joins = matches!(
        character,
        '\u{200C}' | '\u{200D}' | '\u{FF9E}' | '\u{FF9F}' | '\u{1F3FB}'..='\u{1F3FF}' | '\u{E0020}'..='\u{E007F}'
    );
    joins_the_last(character) && !only_joins
}

pub(crate) fn is_blank(line: &str) -> bool {
    trimmed(line).is_empty()
}

pub(crate) fn is_boundary(line: &str, name: &str) -> bool {
    let line = line.trim_end_matches([' ', '\t']);
    (name.len()..=2 * name.len()).contains(&line.len()) && line.ends_with(['d', 'D']) && upper(line) == name
}
