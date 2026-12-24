use client_hevc::{Decoder, Error, Md5, Picture, Samples, split};
use std::{env, fs, process::ExitCode, time::Instant};

struct Options {
    is_quiet: bool,
    checks_hashes: bool,
    raw: Option<String>,
    bytes: Vec<u8>,
    shown: usize,
    failed: usize,
    checked: usize,
}

impl Options {
    fn show(&mut self, picture: &Picture) {
        self.shown += 1;
        self.checked += usize::from(picture.is_verified.is_some());
        self.failed += usize::from(picture.is_verified == Some(false));
        if self.is_quiet && self.raw.is_none() {
            return;
        }
        let mut raw = Vec::new();
        for index in 0..3 {
            let plane = picture.plane(index);
            for row in 0..plane.height {
                let line = row * plane.stride..row * plane.stride + plane.width;
                match plane.samples {
                    Samples::Bytes(samples) => raw.extend_from_slice(&samples[line]),
                    Samples::Wide(samples) => raw.extend(samples[line].iter().flat_map(|sample| sample.to_le_bytes())),
                }
            }
        }
        if !self.is_quiet {
            let mut md5 = Md5::new();
            md5.feed(&raw);
            let digest: String = md5.finish().iter().map(|byte| format!("{byte:02x}")).collect();
            let verdict = match picture.is_verified {
                None => "",
                Some(true) => " verified",
                Some(false) => " WRONG",
            };
            println!("{} {}x{} {digest}{verdict}", picture.time, picture.width, picture.height);
        }
        if self.raw.is_some() {
            self.bytes.extend(raw);
        }
    }

    fn drain(&mut self, decoder: &mut Decoder) {
        while let Some(picture) = decoder.next_picture() {
            self.show(&picture);
        }
    }
}

fn number(data: &[u8]) -> usize {
    data.iter().fold(0, |sum, byte| sum << 8 | usize::from(*byte))
}

fn access_units(stream: &[u8]) -> Vec<Vec<&[u8]>> {
    let mut groups: Vec<Vec<&[u8]>> = vec![Vec::new()];
    let mut has_slice = false;
    for unit in split(stream).filter(|unit| unit.len() > 2) {
        let kind = unit[0] >> 1 & 63;
        let is_slice = kind < 32;
        let starts = if is_slice { unit[2] & 0x80 != 0 } else { matches!(kind, 32..=35 | 39 | 41..=44 | 48..=55) };
        if has_slice && starts {
            groups.push(Vec::new());
            has_slice = false;
        }
        has_slice |= is_slice;
        groups.last_mut().unwrap().push(unit);
    }
    groups
}

fn report(result: Result<(), Error>, time: i64) {
    if let Err(error) = result {
        eprintln!("sample {time}: {error}");
    }
}

fn main() -> ExitCode {
    let mut path = None;
    let mut options = Options { is_quiet: false, checks_hashes: false, raw: None, bytes: Vec::new(), shown: 0, failed: 0, checked: 0 };
    let mut arguments = env::args().skip(1);
    while let Some(argument) = arguments.next() {
        match argument.as_str() {
            "--quiet" => options.is_quiet = true,
            "--hash" => options.checks_hashes = true,
            "--raw" => options.raw = arguments.next(),
            _ => path = Some(argument),
        }
    }
    let Some(path) = path else {
        eprintln!("usage: sums [--quiet] [--hash] [--raw out.yuv] stream.hevc | samples.hvs");
        return ExitCode::from(2);
    };
    let data = match fs::read(&path) {
        Ok(data) => data,
        Err(error) => {
            eprintln!("{path}: {error}");
            return ExitCode::from(2);
        }
    };
    let begun = Instant::now();
    let is_stream = data.starts_with(&[0, 0, 1]) || data.starts_with(&[0, 0, 0, 1]);
    let mut decoder = Decoder::default();
    if is_stream {
        decoder.check_hashes(options.checks_hashes);
        for (time, units) in access_units(&data).into_iter().enumerate() {
            report(decoder.push_units(units.into_iter(), time as i64), time as i64);
            options.drain(&mut decoder);
        }
    } else {
        let Some((config, mut rest)) = data.split_at_checked(4).and_then(|(length, rest)| rest.split_at_checked(number(length))) else {
            eprintln!("{path}: not an Annex B stream or a sample dump");
            return ExitCode::from(2);
        };
        match Decoder::new(config) {
            Ok(made) => decoder = made,
            Err(error) => {
                eprintln!("{path}: {error}");
                return ExitCode::FAILURE;
            }
        }
        decoder.check_hashes(options.checks_hashes);
        while let Some((head, body)) = rest.split_at_checked(12) {
            let time = number(&head[..8]) as i64;
            let Some((sample, after)) = body.split_at_checked(number(&head[8..])) else { break };
            report(decoder.push(sample, time), time);
            options.drain(&mut decoder);
            rest = after;
        }
    }
    decoder.flush();
    options.drain(&mut decoder);
    let spent = begun.elapsed().as_secs_f64() * 1000.0;
    eprintln!("{} pictures, {:.2} ms each, {} hashes checked, {} wrong", options.shown, spent / options.shown.max(1) as f64, options.checked, options.failed);
    if let Some(path) = &options.raw {
        if let Err(error) = fs::write(path, &options.bytes) {
            eprintln!("{path}: {error}");
        }
    }
    #[cfg(debug_assertions)]
    if env::var_os("HEVC_TOOLS").is_some() {
        for (name, count) in client_hevc::coverage() {
            eprintln!("tool {name} {count}");
        }
    }
    if options.failed > 0 { ExitCode::FAILURE } else { ExitCode::SUCCESS }
}
