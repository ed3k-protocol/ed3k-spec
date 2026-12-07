// zstd (§5.3, §12.3): one encoder frame (libzstd as packmule sets it), hand-built frames every
// decoder of the profile reads, and frames it refuses. Each outcome is checked with libzstd.
use zstd_safe::{CCtx, CParameter, DCtx, DParameter, FrameFormat, InBuffer, OutBuffer};
use crate::{cat, hx};

const MIB: usize = 1 << 20;

fn encode(d: &[u8]) -> Vec<u8> {
    let mut c = CCtx::create();
    for p in [CParameter::Format(FrameFormat::Magicless), CParameter::CompressionLevel(3), CParameter::WindowLog(20),
              CParameter::ChecksumFlag(false), CParameter::ContentSizeFlag(false), CParameter::DictIdFlag(false)] { c.set_parameter(p).unwrap(); }
    let mut o = Vec::with_capacity(zstd_safe::compress_bound(d.len()));
    c.compress2(&mut o, d).unwrap();
    o
}

// libzstd, magicless, window ≤ 1 MiB; Err for an error, for bytes after the frame and above max
fn decode(d: &[u8], max: usize) -> Result<Vec<u8>, String> {
    let mut c = DCtx::create();
    c.set_parameter(DParameter::Format(FrameFormat::Magicless)).unwrap();
    c.set_parameter(DParameter::WindowLogMax(20)).unwrap();
    let mut buf = vec![0u8; max + 1];
    let mut out = OutBuffer::around(&mut buf[..]);
    let mut inp = InBuffer::around(d);
    loop {
        let r = c.decompress_stream(&mut out, &mut inp).map_err(|e| zstd_safe::get_error_name(e).to_string())?;
        if out.pos() > max { return Err("output above limit".into()) }
        if r == 0 { break }
        if inp.pos() == d.len() && out.pos() < out.capacity() { return Err("truncated".into()) }
    }
    if inp.pos() != d.len() { return Err("bytes after the frame".into()) }
    let n = out.pos();
    Ok(buf[..n].to_vec())
}

fn row(name: &str, f: &[u8], max: usize, want: &str) {
    let got = match decode(f, max) { Ok(o) => format!("{} B, BLAKE3 `{}`", o.len(), &blake3::hash(&o).to_hex()[..16]), Err(e) => format!("refused ({e})") };
    let w = if f.len() > 48 { format!("`{}…` ({} B)", hx(&f[..24]), f.len()) } else { format!("`{}`", hx(f)) };
    println!("| {name} | {w} | {want} | {got} |");
}

pub fn run(sample: &[u8]) {
    println!("\n## zstd (§5.3 and §12.3)\n");
    let (maj, min, pat) = { let v = zstd_safe::version_number(); (v / 10000, v / 100 % 100, v % 100) };
    println!("libzstd {maj}.{min}.{pat} (`zstd-safe` 8.1.0). Block header = 3 bytes little-endian: bit 0 last,");
    println!("bits 1–2 type (0 raw, 1 RLE, 2 compressed), bits 3–23 size.\n");

    let body = sample.repeat(8);
    let f = encode(&body);
    assert_eq!(decode(&f, MIB).unwrap(), body);
    assert_eq!(f[0], 0x00); // no FCS, no single segment, no checksum, no dict ID
    println!("Encoder: level 3, `windowLog` 20, magicless, no checksum, no content size, no dictionary ID.");
    println!("Input = the sample file 8 times (128 B).\n");
    println!("```\nframe ({} B) = {}", f.len(), hx(&f));
    println!("        {:02x}   descriptor: no content size, no single segment, no checksum, no dictionary ID", f[0]);
    println!("        {:02x}   window descriptor: {} KiB (libzstd shrinks the window to the input)", f[1], 1u32 << ((f[1] >> 3) + 10) >> 10);
    let bh = u32::from_le_bytes([f[2], f[3], f[4], 0]);
    assert_eq!(bh as usize >> 3, f.len() - 5);
    println!("        {}   block header: last, compressed, {} B", hx(&f[2..5]), bh >> 3);
    println!("```\n");
    println!("Another encoder, version or level may write other bytes; what counts is that the frame decodes");
    println!("to the input and the header keeps the profile. The frame starts with no `28 b5 2f fd`.\n");

    let raw = |hdr: &[u8]| cat(&[hdr, &[0x81, 0x00, 0x00], sample]); // raw block, last, 16 B
    let xx = (xxhash_rust::xxh64::xxh64(sample, 0) as u32).to_le_bytes();
    let rle_big = { let mut v = vec![0x00, 0x50]; for i in 0..9 { v.extend([if i == 8 { 0x03 } else { 0x02 }, 0x00, 0x10, 0x61]) } v };
    println!("Hand-built frames, read with a limit of 1 MiB (a frame body, §5.3):\n");
    println!("| Case | Frame | Expected | libzstd |\n|---|---|---|---|");
    row("raw block, 1 KiB window", &raw(&[0x00, 0x00]), MIB, "sample file");
    row("RLE block: 64 × `61`", &[0x00, 0x00, 0x03, 0x02, 0x00, 0x61], MIB, "64 B `61`");
    row("content size 16 + checksum (single segment)", &cat(&[&raw(&[0x24, 0x10]), &xx]), MIB, "sample file (accepted)");
    row("dictionary ID 0 written", &raw(&[0x01, 0x00, 0x00]), MIB, "sample file (accepted)");
    row("window 1 MiB", &raw(&[0x00, 0x50]), MIB, "sample file (accepted)");
    row("standard frame: magic `28b52ffd` first", &cat(&[&[0x28, 0xb5, 0x2f, 0xfd], &raw(&[0x00, 0x00])]), MIB, "`MALFORMED`: reserved bit 3 of `28`");
    row("window 2 MiB", &raw(&[0x00, 0x58]), MIB, "`MALFORMED`");
    row("dictionary ID 1", &raw(&[0x01, 0x00, 0x01]), MIB, "`UNSUPPORTED` (no dictionary held)");
    row("one byte after the frame", &cat(&[&raw(&[0x00, 0x00]), &[0x00]]), MIB, "`MALFORMED`");
    row("bad checksum", &cat(&[&raw(&[0x24, 0x10]), &[xx[0] ^ 1, xx[1], xx[2], xx[3]]]), MIB, "`MALFORMED`");
    row("9 RLE blocks of 128 KiB", &rle_big, MIB, "`MALFORMED`: output > 1 MiB");
    println!("\nThe last frame is `00 50` ‖ (`02 00 10 61`) × 8 ‖ `03 00 10 61`. As a `Block` (§12.3) the raw-block");
    println!("frame is read with `plain = 16`; `plain` 15 or 17 is a protocol fault:\n");
    println!("| `plain` | Expected | libzstd |\n|---|---|---|");
    for p in [16usize, 15, 17] {
        let r = decode(&raw(&[0x00, 0x00]), p);
        let got = match &r { Ok(o) if o.len() == p => format!("{} B", o.len()), Ok(o) => format!("{} B ≠ `plain`", o.len()), Err(e) => format!("refused ({e})") };
        println!("| {p} | {} | {got} |", if p == 16 { "sample file" } else { "protocol fault" });
    }
}
