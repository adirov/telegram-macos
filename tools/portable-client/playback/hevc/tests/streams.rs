use client_hevc::{Decoder, Error, Md5, Picture, Samples};
use std::{
    env, fs,
    path::Path,
    time::{Duration, Instant},
};

struct Stream {
    name: String,
    config: Vec<u8>,
    samples: Vec<(i64, Vec<u8>)>,
    expected: String,
}

fn number(data: &[u8]) -> usize {
    data.iter().fold(0, |sum, byte| sum << 8 | usize::from(*byte))
}

fn streams() -> Vec<Stream> {
    let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/streams");
    let mut paths: Vec<_> = fs::read_dir(folder).unwrap().map(|entry| entry.unwrap().path()).filter(|path| path.extension().is_some_and(|kind| kind == "hvs")).collect();
    paths.sort();
    paths.iter().map(|path| {
        let data = fs::read(path).unwrap();
        let (config, mut rest) = data[4..].split_at(number(&data[..4]));
        let mut samples = Vec::new();
        while !rest.is_empty() {
            let end = 12 + number(&rest[8..12]);
            samples.push((number(&rest[..8]) as i64, rest[12..end].to_vec()));
            rest = &rest[end..];
        }
        let expected = fs::read_to_string(path.with_extension("md5")).unwrap();
        Stream { name: path.file_stem().unwrap().to_string_lossy().into(), config: config.to_vec(), samples, expected }
    }).collect()
}

fn describe(picture: &Picture) -> String {
    let mut md5 = Md5::new();
    for index in 0..3 {
        let plane = picture.plane(index);
        for row in 0..plane.height {
            let line = row * plane.stride..row * plane.stride + plane.width;
            match plane.samples {
                Samples::Bytes(samples) => md5.feed(&samples[line]),
                Samples::Wide(samples) => md5.feed(&samples[line].iter().flat_map(|sample| sample.to_le_bytes()).collect::<Vec<_>>()),
            }
        }
    }
    let digest: String = md5.finish().iter().map(|byte| format!("{byte:02x}")).collect();
    format!("{} {}x{} {digest}\n", picture.time, picture.width, picture.height)
}

fn take(decoder: &mut Decoder) -> String {
    std::iter::from_fn(|| decoder.next_picture()).map(|picture| describe(&picture)).collect()
}

fn decoded(decoder: &mut Decoder, stream: &Stream) -> String {
    let mut out = String::new();
    for (time, sample) in &stream.samples {
        decoder.push(sample, *time).unwrap();
        out += &take(decoder);
    }
    decoder.flush();
    out + &take(decoder)
}

#[test]
fn pictures_equal_the_reference() {
    let streams = streams();
    assert!(!streams.is_empty());
    for stream in &streams {
        let mut decoder = Decoder::new(&stream.config).unwrap();
        assert_eq!(decoded(&mut decoder, stream), stream.expected, "{}", stream.name);
        decoder.reset();
        assert_eq!(decoded(&mut decoder, stream), stream.expected, "{} again", stream.name);
    }
}

#[test]
fn a_damaged_sample_leaves_the_others_intact() {
    for stream in streams().iter().filter(|stream| stream.samples.len() > 1) {
        let mut decoder = Decoder::new(&stream.config).unwrap();
        let (time, first) = &stream.samples[0];
        assert_eq!(decoder.push(&first[..first.len() / 2], *time), Err(Error::Damaged));
        for (time, sample) in &stream.samples[1..] {
            decoder.push(sample, *time).unwrap();
        }
        decoder.flush();
        let all = take(&mut decoder);
        let lines: Vec<_> = all.lines().collect();
        assert_eq!(lines.len(), stream.samples.len(), "{}", stream.name);
        assert_eq!(lines[1..], stream.expected.lines().collect::<Vec<_>>()[1..], "{}", stream.name);
    }
}

#[test]
fn pictures_that_nobody_takes_stop_the_decoder() {
    let stream = &streams()[0];
    let mut decoder = Decoder::new(&stream.config).unwrap();
    let results: Vec<_> = (0..64).map(|_| decoder.push(&stream.samples[0].1, 0)).collect();
    assert_eq!(results[0], Ok(()));
    assert_eq!(results[63], Err(Error::Full));
}

struct Random(u64);

impl Random {
    fn below(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 16) as usize % limit.max(1)
    }

    fn damage(&mut self, data: &mut Vec<u8>, most: usize) {
        for _ in 0..self.below(most) + 1 {
            if data.is_empty() {
                return;
            }
            let reach = if self.below(2) == 0 { data.len() } else { data.len().min(40) };
            let at = self.below(reach);
            match self.below(8) {
                0 => data[at] = self.below(256) as u8,
                1 => data[at] = [0, 1, 3, 0x7f, 0x80, 0xff][self.below(6)],
                2 => data.truncate(at),
                3 => {
                    let end = (at + self.below(24)).min(data.len());
                    data.drain(at..end);
                }
                4 => {
                    let end = (at + self.below(24)).min(data.len());
                    let copy = data[at..end].to_vec();
                    data.splice(at..at, copy);
                }
                _ => data[at] ^= 1 << self.below(8),
            }
        }
    }
}

#[test]
fn damaged_streams_never_panic() {
    let seconds = env::var("HEVC_FUZZ_SECONDS").ok().and_then(|value| value.parse().ok()).unwrap_or(3);
    let first = env::var("HEVC_FUZZ_SEED").ok().and_then(|value| value.parse().ok()).unwrap_or(1u64);
    let streams = streams();
    let begun = Instant::now();
    let (mut seed, mut pictures, mut errors, mut refused) = (first, 0usize, 0usize, 0usize);
    let mut slowest = (Duration::ZERO, 0);
    while begun.elapsed() < Duration::from_secs(seconds) {
        let started = begun.elapsed();
        let result = std::panic::catch_unwind(|| {
            let mut random = Random(seed.wrapping_mul(0x9e37_79b9_7f4a_7c15) | 1);
            let stream = &streams[random.below(streams.len())];
            let mut config = stream.config.clone();
            let mut samples: Vec<_> = stream.samples.iter().take(4).cloned().collect();
            let place = random.below(3);
            if place > 0 {
                random.damage(&mut config, 3);
            }
            if place < 2 {
                for (_, sample) in &mut samples {
                    random.damage(sample, 6);
                }
            }
            let Ok(mut decoder) = Decoder::new(&config) else { return (0, 0, 1) };
            let (mut pictures, mut errors) = (0, 0);
            for (time, sample) in &samples {
                errors += usize::from(decoder.push(sample, *time).is_err());
                while let Some(picture) = decoder.next_picture() {
                    assert!(picture.width * picture.height <= 4096 * 2176);
                    let last = picture.plane(2);
                    let length = match last.samples {
                        Samples::Bytes(samples) => samples.len(),
                        Samples::Wide(samples) => samples.len(),
                    };
                    assert!(length >= last.stride * (last.height - 1) + last.width);
                    pictures += 1;
                }
            }
            decoder.flush();
            pictures += std::iter::from_fn(|| decoder.next_picture()).count();
            (pictures, errors, 0)
        });
        let Ok((shown, failed, unopened)) = result else { panic!("seed {seed} panicked") };
        pictures += shown;
        errors += failed;
        refused += unopened;
        slowest = slowest.max((begun.elapsed() - started, seed));
        seed += 1;
    }
    println!("{} streams from seed {first}, {refused} refused at once, {pictures} pictures, {errors} samples with errors, slowest {slowest:?}", seed - first);
}
