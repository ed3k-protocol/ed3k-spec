// Generator of the values in ../vectors-v1.md that were added on 2026-10-13: routing ID,
// whole datagrams, trees, tokeniser targets, sets, torrent manifest, hidden set, friend
// records, LAN announce, key conversion, hop keys, live segment; ext.rs, paid.rs, reject.rs, pair.rs
// (hop session, friend pair), credit.rs (credit signatures), room.rs (rooms), name.rs (names), mail.rs (offline messages), market.rs (market), gateway.rs (room gateway) and zstd.rs (zstd frames) print
// the later batches as markdown. The older values of that
// file (targets, obfuscation keys, user hash, the signed KEYWORD record) are only asserted
// here where a new value builds on them.
//
//   python3 tok.py words.txt                 words and keywords of the tokeniser cases (§10.1)
//   cargo run -- words.txt [dump-dir]        prints every value; with dump-dir also writes the
//                                            serialised messages, to read back with protoc --decode
//
// Random values of the protocol (salts, padding, nonces, X25519 private values) are fixed.
use blake3::hazmat::{merge_subtrees_non_root, merge_subtrees_root, HasherExt, Mode};
use chacha20::cipher::{KeyIvInit, StreamCipher};
use chacha20poly1305::{aead::{Aead, KeyInit}, ChaCha20Poly1305};
use curve25519_dalek::montgomery::MontgomeryPoint;
use ed25519_dalek::{Signer, SigningKey};
use sha2::Digest;

mod credit;
mod ext;
mod paid;
mod pair;
mod reject;
mod name;
mod room;
mod mail;
mod market;
mod gateway;
mod proxy;
mod service;
mod zstd;

fn hx(b: &[u8]) -> String { b.iter().map(|x| format!("{x:02x}")).collect() }
fn unhex(s: &str) -> Vec<u8> { (0..s.len() / 2).map(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).unwrap()).collect() }
fn h(ctx: &str, d: &[u8]) -> [u8; 32] { blake3::derive_key(ctx, d) }
fn cat(parts: &[&[u8]]) -> Vec<u8> { parts.concat() }
fn wrap(label: &str, b: &[u8]) { let s = hx(b); println!("{label} ({} B)", b.len()); for c in s.as_bytes().chunks(96) { println!("    {}", std::str::from_utf8(c).unwrap()); } }

// protobuf, canonical: caller writes fields in ascending order, defaults left out
fn vint(mut v: u64, o: &mut Vec<u8>) { loop { let b = (v & 0x7f) as u8; v >>= 7; if v == 0 { o.push(b); break } o.push(b | 0x80) } }
fn fb(f: u32, d: &[u8]) -> Vec<u8> { let mut o = vec![]; if d.is_empty() { return o } vint(((f << 3) | 2) as u64, &mut o); vint(d.len() as u64, &mut o); o.extend(d); o }
fn fm(f: u32, d: &[u8]) -> Vec<u8> { let mut o = vec![]; vint(((f << 3) | 2) as u64, &mut o); vint(d.len() as u64, &mut o); o.extend(d); o }
fn fv(f: u32, v: u64) -> Vec<u8> { let mut o = vec![]; if v == 0 { return o } vint((f << 3) as u64, &mut o); vint(v, &mut o); o }
fn fv_opt(f: u32, v: u64) -> Vec<u8> { let mut o = vec![]; vint((f << 3) as u64, &mut o); vint(v, &mut o); o }
fn sigmsg(sig: &[u8]) -> Vec<u8> { cat(&[&fv(1, 1), &fb(2, sig)]) }

fn crc32c(d: &[u8]) -> u32 { let mut c = !0u32; for &b in d { c ^= b as u32; for _ in 0..8 { c = if c & 1 != 0 { (c >> 1) ^ 0x82F63B78 } else { c >> 1 } } } !c }
fn xof(key: &[u8; 32], n: usize) -> Vec<u8> { let mut o = vec![0u8; n]; blake3::Hasher::new_keyed(key).finalize_xof().fill(&mut o); o }
fn mask(key: &[u8; 32], x: &[u8], n: usize) -> Vec<u8> { let s = xof(key, n.min(x.len())); x.iter().enumerate().map(|(i, b)| if i < s.len() { b ^ s[i] } else { *b }).collect() }
fn x25519(k: &[u8], u: &[u8]) -> [u8; 32] { MontgomeryPoint(u.try_into().unwrap()).mul_clamped(k.try_into().unwrap()).0 }
fn x25519_base(k: &[u8]) -> [u8; 32] { MontgomeryPoint::mul_base_clamped(k.try_into().unwrap()).0 }
fn chacha(key: &[u8; 32], nonce: &[u8], data: &[u8]) -> Vec<u8> { let mut o = data.to_vec(); chacha20::ChaCha20::new(key.into(), nonce.into()).apply_keystream(&mut o); o }
fn aead(key: &[u8; 32], nonce: &[u8], plain: &[u8]) -> Vec<u8> { ChaCha20Poly1305::new(key.into()).encrypt(nonce.into(), plain).unwrap() }
fn aead_aad(key: &[u8; 32], nonce: &[u8], aad: &[u8], plain: &[u8]) -> Vec<u8> { ChaCha20Poly1305::new(key.into()).encrypt(nonce.into(), chacha20poly1305::aead::Payload { msg: plain, aad }).unwrap() }

const BLK: usize = 262144;
fn pattern(n: usize) -> Vec<u8> { (0..n).map(|i| ((i / 256) % 251) as u8).collect() }
fn block_cvs(f: &[u8]) -> Vec<[u8; 32]> { f.chunks(BLK).enumerate().map(|(b, d)| blake3::Hasher::new().set_input_offset((b * BLK) as u64).update(d).finalize_non_root()).collect() }
// levels below the root, as §12.4 defines them
fn levels(cvs: &[[u8; 32]]) -> Vec<Vec<[u8; 32]>> {
    let mut l = vec![cvs.to_vec()];
    while l.last().unwrap().len() > 2 { let p = l.last().unwrap(); l.push(p.chunks(2).map(|c| if c.len() == 2 { merge_subtrees_non_root(&c[0], &c[1], Mode::Hash) } else { c[0] }).collect()); }
    l
}
fn root_of(l: &[Vec<[u8; 32]>]) -> [u8; 32] { let t = l.last().unwrap(); *merge_subtrees_root(&t[0], &t[1], Mode::Hash).as_bytes() }
fn proof(l: &[Vec<[u8; 32]>], first: usize, count: usize) -> Vec<(usize, usize)> {
    let (mut a, mut b, mut p) = (first, first + count - 1, vec![]);
    for (k, lv) in l.iter().enumerate() { if a % 2 == 1 { p.push((k, a - 1)) } if b % 2 == 0 && b + 1 < lv.len() { p.push((k, b + 1)) } a /= 2; b /= 2; }
    p
}
// receiver: rebuild the root from cvs and proof alone, knowing n
fn rebuild(n: usize, first: usize, cvs: &[[u8; 32]], pr: &[[u8; 32]]) -> [u8; 32] {
    let (mut a, mut cnt, mut cur, mut pi) = (first, n, cvs.to_vec(), 0);
    loop {
        let b = a + cur.len() - 1;
        if a % 2 == 1 { cur.insert(0, pr[pi]); pi += 1; a -= 1 }
        if b % 2 == 0 && b + 1 < cnt { cur.push(pr[pi]); pi += 1 }
        if cnt == 2 { assert_eq!(pi, pr.len()); assert_eq!(cur.len(), 2); return *merge_subtrees_root(&cur[0], &cur[1], Mode::Hash).as_bytes() }
        cur = cur.chunks(2).map(|c| if c.len() == 2 { merge_subtrees_non_root(&c[0], &c[1], Mode::Hash) } else { c[0] }).collect();
        a /= 2; cnt = (cnt + 1) / 2;
    }
}
fn tree(size: usize, reqs: &[(usize, usize)]) {
    let f = pattern(size); let cvs = block_cvs(&f); let n = cvs.len();
    println!("\n-- tree: size {size}, n = {n}, last block {} B", size - (n - 1) * BLK);
    let root = *blake3::hash(&f).as_bytes(); println!("root {}", hx(&root));
    if n == 1 { return }
    let l = levels(&cvs); assert_eq!(root_of(&l), root);
    for (i, c) in cvs.iter().enumerate() { println!("block {i} cv {}", hx(c)); }
    for (k, lv) in l.iter().enumerate().skip(1) { for (j, c) in lv.iter().enumerate() { println!("node({k},{j}) {}", hx(c)); } }
    for &(first, count) in reqs {
        let p = proof(&l, first, count);
        let pv: Vec<[u8; 32]> = p.iter().map(|&(k, j)| l[k][j]).collect();
        assert_eq!(rebuild(n, first, &cvs[first..first + count], &pv), root);
        println!("HashRequest{{first={first}, count={count}}} proof = {:?}", p);
    }
}

fn main() {
    let dir = std::env::args().nth(2);
    let dump = |name: &str, d: &[u8]| if let Some(dir) = &dir { std::fs::write(format!("{dir}/{name}"), d).unwrap() };
    let pk1 = unhex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a");
    let seed1 = unhex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60");
    let sk1 = SigningKey::from_bytes(seed1.as_slice().try_into().unwrap()); assert_eq!(sk1.verifying_key().to_bytes().to_vec(), pk1);
    let seed2 = unhex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb");
    let pk2 = unhex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c");
    let sk2 = SigningKey::from_bytes(seed2.as_slice().try_into().unwrap()); assert_eq!(sk2.verifying_key().to_bytes().to_vec(), pk2);
    let sign = |sk: &SigningKey, m: &[u8]| { let s = sk.sign(m); sk.verifying_key().verify_strict(m, &s).unwrap(); s.to_bytes().to_vec() };
    let node_id = h("ed3k v1 node id", &pk1)[..16].to_vec(); assert_eq!(hx(&node_id), "cf617f4479e97358c9d31741900a90ae");
    let obf = &node_id[..12];
    let sample = b"ed3k test vector"; let root = blake3::hash(sample).as_bytes().to_vec();
    let secret: Vec<u8> = (0..32u8).map(|i| 0x37 ^ i).collect();
    let t0: u64 = 20739 * 86400; let exp: u64 = t0 + 86400;
    let salt = unhex("0102030405060708");

    println!("== routing id");
    let r = node_id[15] & 7; let ip = [21u8, 75, 31, 124]; let mut m = [ip[0] & 3, ip[1] & 0x0f, ip[2] & 0x3f, ip[3]]; m[0] |= r << 5;
    let c = crc32c(&m).to_be_bytes(); let mut rid = node_id.clone(); rid[0] = c[0]; rid[1] = c[1]; rid[2] = (c[2] & 0xf8) | (node_id[2] & 7);
    println!("r {r} masked {} crc {} routing {}", hx(&m), hx(&c), hx(&rid));
    assert_eq!(hx(&crc32c(&[0xc0, 0x0f, 0x0b, 0x15]).to_be_bytes()), "719c3fe1");

    println!("\n== datagrams");
    let key = |dir: u8, salt: &[u8]| h("ed3k v1 obfs", &cat(&[obf, &[dir], salt]));
    assert_eq!(hx(&key(0, &salt)), "015bc0e543423a9ede489325944e161ff19848369026217d2944ecd547e08588");
    let magic = [0x65u8, 0x33, 0x6b, 0x01];
    let dgram = |name: &str, dir: u8, salt: &[u8], kind: u8, pad: &[u8], body: &[u8], nmask: usize| {
        let plain = cat(&[&magic, &[(kind << 6) | pad.len() as u8], pad, body]);
        let k = key(dir, salt); let d = cat(&[salt, &mask(&k, &plain, nmask)]);
        println!("{name}: dir {dir:02x} salt {} key {}", hx(salt), hx(&k)); wrap("  plain", &plain); wrap("  datagram", &d);
    };
    let mut hs: Vec<u8> = (0..40u8).collect(); hs[0] = 0xc3;
    dgram("HANDSHAKE", 0, &salt, 1, &[0xaa, 0xbb, 0xcc], &hs, usize::MAX);
    dgram("FRAGMENT 0/2", 0, &unhex("1112131415161718"), 2, &[0xdd, 0xee], &cat(&[&[0x5c, 0x02], &hs[..15]]), usize::MAX);
    dgram("FRAGMENT 1/2", 0, &unhex("2122232425262728"), 2, &[], &cat(&[&[0x5c, 0x12], &hs[15..]]), usize::MAX);
    let mut data: Vec<u8> = (0..80u8).collect(); data[0] = 0x40;
    dgram("DATA", 1, &unhex("3132333435363738"), 0, &[0xf0, 0x0f], &data, 5 + 2 + 64);
    dgram("PROBE", 0, &unhex("4142434445464748"), 3, &[0x99], &unhex("a1a2a3a4a5a6a7a8"), usize::MAX);

    println!("\n== trees");
    tree(100_000, &[]);
    tree(BLK + 1, &[(0, 1), (1, 1)]);
    tree(5 * BLK + 1000, &[(4, 1), (2, 2), (5, 1)]);
    tree(7 * BLK, &[(6, 1), (5, 1), (0, 7)]);
    tree(5 * BLK, &[(1, 3)]);

    println!("\n== keywords");
    for w in std::fs::read_to_string(std::env::args().nth(1).unwrap()).unwrap().lines() {
        println!("{w}\t{}\t{}", hx(w.as_bytes()), hx(&h("ed3k v1 keyword", &cat(&[&[0], w.as_bytes()]))[..16]));
    }

    println!("\n== sets");
    let member = cat(&[&fb(1, &root), &fv(2, 16), &fb(3, b"sample.txt")]);
    let body = cat(&[&fb(1, b"vectors"), &fb(3, &member), &fb(6, b"sid1"), &fv(7, 1)]);
    wrap("FileSet body", &body);
    let msig = sign(&sk1, &cat(&[b"ed3k v1 set manifest", &body])); println!("manifest sig {}", hx(&msig));
    let head8 = unhex("6564336b73657401");
    let sole = cat(&[&head8, &fb(1, &body), &fb(2, &pk1), &fm(3, &sigmsg(&msig))]);
    wrap("signed manifest file", &sole); println!("root {}", blake3::hash(&sole).to_hex());
    dump("sole.bin", &sole[8..]);
    let grant = cat(&[&fb(1, b"sid1"), &fv(2, 1), &fb(3, &pk1), &fb(3, &pk2), &fv(4, 2)]);
    wrap("Grant", &grant);
    let gsig = sign(&sk1, &cat(&[b"ed3k v1 set grant", &grant])); println!("grant sig {}", hx(&gsig));
    let sgrant = cat(&[&fb(1, &grant), &fb(2, &pk1), &fm(3, &sigmsg(&gsig))]);
    let cpre = cat(&[b"ed3k v1 set cosig", &pk1, &1u64.to_be_bytes(), &body]);
    let (c0, c1) = (sign(&sk1, &cpre), sign(&sk2, &cpre)); println!("cosig 0 {}\ncosig 1 {}", hx(&c0), hx(&c1));
    let cos = |s: u64, sig: &[u8]| cat(&[&fv(1, s), &fm(2, &sigmsg(sig))]);
    let joint = cat(&[&head8, &fb(1, &body), &fb(2, &pk1), &fm(4, &sgrant), &fm(5, &cos(0, &c0)), &fm(5, &cos(1, &c1))]);
    wrap("joint manifest file", &joint); let jroot = blake3::hash(&joint); println!("root {}", jroot.to_hex());
    dump("joint.bin", &joint[8..]);
    let head = cat(&[&fb(1, b"sid1"), &fv(2, 1), &fb(3, jroot.as_bytes()), &fv(4, joint.len() as u64)]);
    wrap("Head", &head);
    let target = h("ed3k v1 set head", &cat(&[&pk1, b"sid1"]))[..16].to_vec(); assert_eq!(hx(&target), "db35cab4ac16050fa47f13fbcc4fe600");
    let jpre = cat(&[b"ed3k v1 joint head", &target, &1u64.to_be_bytes(), &head]);
    wrap("joint head preimage", &jpre);
    println!("head cosig 0 {}\nhead cosig 1 {}", hx(&sign(&sk1, &jpre)), hx(&sign(&sk2, &jpre)));

    println!("\n== torrent");
    let fa = sample.to_vec(); let fbn = b"hello".to_vec();
    let pieces = sha1::Sha1::digest(cat(&[&fa, &fbn]));
    let info = cat(&[b"d5:filesld6:lengthi16e4:pathl5:a.txteed6:lengthi5e4:pathl3:sub5:b.bineee4:name8:ed3k vec12:piece lengthi16384e6:pieces20:", &pieces, b"e"]);
    wrap("info", &info); println!("pieces {}", hx(&pieces));
    let btih = sha1::Sha1::digest(&info); println!("btih {}", hx(&btih));
    let iroot = blake3::hash(&info); println!("info root {} size {}", iroot.to_hex(), info.len());
    println!("root a {} root b {}", blake3::hash(&fa).to_hex(), blake3::hash(&fbn).to_hex());
    let m1 = cat(&[&fb(1, blake3::hash(&fa).as_bytes()), &fv(2, 16), &fb(3, b"a.txt")]);
    let m2 = cat(&[&fb(1, blake3::hash(&fbn).as_bytes()), &fv(2, 5), &fb(3, b"b.bin"), &fv(4, 1)]);
    let tor = cat(&[&fb(1, &btih), &fb(3, iroot.as_bytes()), &fv(4, info.len() as u64)]);
    let tbody = cat(&[&fb(1, b"ed3k vec"), &fb(2, b"sub"), &fb(3, &m1), &fb(3, &m2), &fm(9, &tor)]);
    let tfile = cat(&[&head8, &fb(1, &tbody)]);
    wrap("canonical manifest", &tfile); println!("root {}", blake3::hash(&tfile).to_hex());
    dump("torrent.bin", &tfile[8..]);

    println!("\n== hidden set");
    let k = h("ed3k v1 hidden set", &cat(&[&secret, &pk1])); let k_head = h("ed3k v1 hidden set head", &k); let k_data = h("ed3k v1 hidden set data", &k);
    println!("k {}\nk_head {}\nk_data {}", hx(&k), hx(&k_head), hx(&k_data));
    let base = h("ed3k v1 hidden head", &pk1)[..16].to_vec(); assert_eq!(hx(&base), "08299d3a4b291d676e0ecd0d39db534a");
    let hhead = cat(&[&fb(1, b"sid1"), &fv(2, 1), &fb(3, &root), &fv(4, 16)]);
    // hidden-set.md §2: the head nonce is derived from k_head and canonical Head bytes
    let hnonce = h("ed3k v1 hidden head nonce", &cat(&[&k_head, &hhead]))[..12].to_vec();
    println!("head nonce {}", hx(&hnonce));
    let sealed = cat(&[&hnonce, &chacha(&k_head, &hnonce, &hhead)]);
    wrap("Head", &hhead); wrap("data", &sealed);
    let rbody = cat(&[&fv(1, exp), &fm(7, &cat(&[&fv(1, 1), &fb(2, &sealed)]))]);
    wrap("Record body", &rbody);
    let rpre = cat(&[b"ed3k v1 record", &[8], &base, &rbody]);
    println!("signed {} B, signature {}", rpre.len(), hx(&sign(&sk1, &rpre)));

    println!("\n== friend");
    let nonce: Vec<u8> = (0..12u8).collect();
    let kf = h("ed3k v1 friend", &cat(&[&secret, &pk1])); let k_rec = h("ed3k v1 friend record", &kf);
    assert_eq!(hx(&k_rec), "2bcb004f2be3afb67b17062739acc35606912f4bc2eef1a2337dd3ea99ad16ce");
    let ep4 = [124u8, 31, 75, 21, 0x12, 0x40];
    let frec = cat(&[&fm(1, &fb(2, &ep4)), &fv(2, t0)]);
    let mut plain = cat(&[&(frec.len() as u16).to_be_bytes(), &frec]); plain.resize(356, 0);
    let fs = cat(&[&nonce, &aead(&k_rec, &nonce, &plain)]); assert_eq!(fs.len(), 384);
    wrap("FriendRecord", &frec); wrap("sealed record", &fs); println!("blake3 {}", blake3::hash(&fs).to_hex());
    let x = unhex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a");
    let e = x25519_base(&x); assert_eq!(hx(&e), "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a");
    let conv_pub = sk1.verifying_key().to_montgomery().0;
    let mut conv_priv = sha2::Sha512::digest(&seed1)[..32].to_vec(); conv_priv[0] &= 248; conv_priv[31] &= 127; conv_priv[31] |= 64;
    assert_eq!(x25519_base(&conv_priv), conv_pub);
    println!("converted public {}\nconverted private {}", hx(&conv_pub), hx(&conv_priv));
    let ss = x25519(&x, &conv_pub); assert_eq!(ss, x25519(&conv_priv, &e));
    let k_req = h("ed3k v1 friend request", &cat(&[&ss, &e, &pk1]));
    println!("ss {}\nk_req {}", hx(&ss), hx(&k_req));
    let text = b"hi from the vectors";
    let qpre = cat(&[b"ed3k v1 friend request signature", &pk1, &t0.to_be_bytes(), text]);
    let qsig = sign(&sk2, &qpre);
    let freq = cat(&[&fb(1, &pk2), &fb(2, text), &fv(3, t0), &fm(4, &sigmsg(&qsig))]);
    let mut plain = cat(&[&(freq.len() as u16).to_be_bytes(), &freq]); plain.resize(324, 0);
    let qs = cat(&[&e, &nonce, &aead(&k_req, &nonce, &plain)]); assert_eq!(qs.len(), 384);
    println!("request sig preimage {} B, sig {}", qpre.len(), hx(&qsig));
    wrap("FriendRequest", &freq); wrap("sealed request", &qs); println!("blake3 {}", blake3::hash(&qs).to_hex());
    dump("frec.bin", &frec); dump("freq.bin", &freq);

    println!("\n== lan");
    let net_id = h("ed3k v1 net", b"ed3k test")[..16].to_vec();
    let la = cat(&[&fb(1, &node_id), &fv(2, 4672)]);
    for (n, nid) in [("public", &[][..]), ("test", &net_id[..])] {
        let k = h("ed3k v1 lan", &cat(&[nid, &salt]));
        let pl = cat(&[&[0x65, 0x33, 0x6c, 0x01], &la]);
        println!("{n}: key {}", hx(&k)); wrap("  plain", &pl); wrap("  datagram", &cat(&[&salt, &mask(&k, &pl, usize::MAX)]));
    }

    println!("\n== hop");
    let y = unhex("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb");
    let f = x25519_base(&y); assert_eq!(hx(&f), "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f");
    let ss1 = x25519(&x, &conv_pub); assert_eq!(ss1, x25519(&conv_priv, &e));
    let ss2 = x25519(&x, &f); assert_eq!(ss2, x25519(&y, &e)); assert_eq!(hx(&ss2), "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");
    let mut kb3 = [0u8; 96];
    blake3::Hasher::new_derive_key("ed3k v1 hop build").update(&cat(&[&ss1, &e, &pk1])).finalize_xof().fill(&mut kb3);
    let (kr, ka, kb): ([u8; 32], [u8; 32], [u8; 32]) = (kb3[..32].try_into().unwrap(), kb3[32..64].try_into().unwrap(), kb3[64..].try_into().unwrap());
    println!("kr {}\nka {}\nkb {}", hx(&kr), hx(&ka), hx(&kb));
    // record in slot 1: end = 1, time = t0, no next, no relays; AAD = slot_index(1) = 0x01
    let mut body = vec![0u8; 192]; body[0] = 1; body[1..9].copy_from_slice(&t0.to_be_bytes());
    let rec = cat(&[&node_id[..16], &e, &aead_aad(&kr, &[0u8; 12], &[1u8], &body)]); assert_eq!(rec.len(), 256);
    println!("record body {}", hx(&body[..9])); wrap("record (slot 1)", &rec);
    let mut ab = vec![0u8; 192]; ab[1..33].copy_from_slice(&f);
    let ans = cat(&[&[0u8; 48][..], &aead_aad(&ka, &[0u8; 12], &[1u8], &ab)]); assert_eq!(ans.len(), 256);
    wrap("answer (slot 1, random part zero)", &ans);
    for si in [0u64, 2] {
        let nf = cat(&[&[0u8; 4], &si.to_be_bytes()]);
        let nb = cat(&[&1u32.to_be_bytes(), &si.to_be_bytes()]);
        println!("build layer fwd slot {si}: {}", hx(&chacha(&kb, &nf, &[0u8; 16])));
        println!("build layer bwd slot {si}: {}", hx(&chacha(&kb, &nb, &[0u8; 16])));
    }
    let kh = h("ed3k v1 hop", &cat(&[&ss1, &ss2, &e, &f, &pk1]));
    let (ko, ki) = (h("ed3k v1 hop out", &kh), h("ed3k v1 hop in", &kh));
    println!("ss1 {}\nss2 {}\nk {}\nk_out {}\nk_in {}", hx(&ss1), hx(&ss2), hx(&kh), hx(&ko), hx(&ki));
    let cell_keys = |k_dir: &[u8; 32]| -> ([u8; 32], [u8; 32], [u8; 32]) {
        let mut out = [0u8; 96];
        blake3::Hasher::new_derive_key("ed3k v1 hop cell").update(k_dir).finalize_xof().fill(&mut out);
        (out[..32].try_into().unwrap(), out[32..64].try_into().unwrap(), out[64..].try_into().unwrap())
    };
    let feistel_fwd = |kf: &[u8; 32], u: [u8; 32]| -> [u8; 32] {
        let (mut a, mut b): ([u8; 16], [u8; 16]) = (u[..16].try_into().unwrap(), u[16..].try_into().unwrap());
        let round = |r: u8, x: &[u8; 16]| -> [u8; 16] {
            let mut h = blake3::Hasher::new_keyed(kf);
            h.update(&[r]); h.update(x);
            h.finalize().as_bytes()[..16].try_into().unwrap()
        };
        for (i, byte) in round(0, &b).iter().enumerate() { a[i] ^= byte; }
        for (i, byte) in round(1, &a).iter().enumerate() { b[i] ^= byte; }
        for (i, byte) in round(2, &b).iter().enumerate() { a[i] ^= byte; }
        for (i, byte) in round(3, &a).iter().enumerate() { b[i] ^= byte; }
        let mut s = [0u8; 32]; s[..16].copy_from_slice(&a); s[16..].copy_from_slice(&b); s
    };
    let feistel_inv = |kf: &[u8; 32], s: [u8; 32]| -> [u8; 32] {
        let (mut a, mut b): ([u8; 16], [u8; 16]) = (s[..16].try_into().unwrap(), s[16..].try_into().unwrap());
        let round = |r: u8, x: &[u8; 16]| -> [u8; 16] {
            let mut h = blake3::Hasher::new_keyed(kf);
            h.update(&[r]); h.update(x);
            h.finalize().as_bytes()[..16].try_into().unwrap()
        };
        for (i, byte) in round(3, &a).iter().enumerate() { b[i] ^= byte; }
        for (i, byte) in round(2, &b).iter().enumerate() { a[i] ^= byte; }
        for (i, byte) in round(1, &a).iter().enumerate() { b[i] ^= byte; }
        for (i, byte) in round(0, &b).iter().enumerate() { a[i] ^= byte; }
        let mut u = [0u8; 32]; u[..16].copy_from_slice(&a); u[16..].copy_from_slice(&b); u
    };
    let cell_enc = |k_dir: &[u8; 32], stream: u64, seq: u64, chain: &[u8; 32], plain: &[u8; 1024]| -> ([u8; 1024], [u8; 32]) {
        let (kh, kf, ks) = cell_keys(k_dir);
        let t = cat(&[&stream.to_be_bytes(), &seq.to_be_bytes(), chain]);
        let mut h0 = blake3::Hasher::new_keyed(&kh); h0.update(&[0u8]); h0.update(&t); h0.update(&plain[32..]);
        let mut u = [0u8; 32]; let d0 = h0.finalize();
        for i in 0..32 { u[i] = plain[i] ^ d0.as_bytes()[i]; }
        let s = feistel_fwd(&kf, u);
        let mut mask = [0u8; 992];
        let mut xof = blake3::Hasher::new_keyed(&ks); xof.update(&s); xof.update(&u); xof.finalize_xof().fill(&mut mask);
        let mut c = [0u8; 1024];
        for i in 0..992 { c[32 + i] = plain[32 + i] ^ mask[i]; }
        let mut h1 = blake3::Hasher::new_keyed(&kh); h1.update(&[1u8]); h1.update(&t); h1.update(&c[32..]);
        let d1 = h1.finalize();
        for i in 0..32 { c[i] = s[i] ^ d1.as_bytes()[i]; }
        (c, s)
    };
    let cell_dec = |k_dir: &[u8; 32], stream: u64, seq: u64, chain: &[u8; 32], ct: &[u8; 1024]| -> ([u8; 1024], [u8; 32]) {
        let (kh, kf, ks) = cell_keys(k_dir);
        let t = cat(&[&stream.to_be_bytes(), &seq.to_be_bytes(), chain]);
        let mut h1 = blake3::Hasher::new_keyed(&kh); h1.update(&[1u8]); h1.update(&t); h1.update(&ct[32..]);
        let mut s = [0u8; 32]; let d1 = h1.finalize();
        for i in 0..32 { s[i] = ct[i] ^ d1.as_bytes()[i]; }
        let u = feistel_inv(&kf, s);
        let mut mask = [0u8; 992];
        let mut xof = blake3::Hasher::new_keyed(&ks); xof.update(&s); xof.update(&u); xof.finalize_xof().fill(&mut mask);
        let mut p = [0u8; 1024];
        for i in 0..992 { p[32 + i] = ct[32 + i] ^ mask[i]; }
        let mut h0 = blake3::Hasher::new_keyed(&kh); h0.update(&[0u8]); h0.update(&t); h0.update(&p[32..]);
        let d0 = h0.finalize();
        for i in 0..32 { p[i] = u[i] ^ d0.as_bytes()[i]; }
        (p, s)
    };
    let pack_cell = |data: &[u8]| -> [u8; 1024] {
        let mut p = [0u8; 1024];
        p[16..18].copy_from_slice(&(data.len() as u16).to_be_bytes());
        p[18..18 + data.len()].copy_from_slice(data);
        p
    };
    let (koh, kof, kos) = cell_keys(&ko);
    let (kih, kif, kis) = cell_keys(&ki);
    println!("k_out cell keys:\n  k_h {}\n  k_f {}\n  k_s {}", hx(&koh), hx(&kof), hx(&kos));
    println!("k_in  cell keys:\n  k_h {}\n  k_f {}\n  k_s {}", hx(&kih), hx(&kif), hx(&kis));
    // Stream 0, cell 0: HopGate{} frame (3a 00), then cell 1: "hi" (68 69), under k_out
    let p0 = pack_cell(&[0x3a, 0x00]);
    let (c0, s0) = cell_enc(&ko, 0, 0, &[0u8; 32], &p0);
    let (p0_dec, s0_dec) = cell_dec(&ko, 0, 0, &[0u8; 32], &c0);
    assert_eq!(p0_dec, p0); assert_eq!(s0_dec, s0);
    println!("cell out stream 0 seq 0: S {} C[0..32] {} C[32..64] {} C[992..1024] {} blake3 {}",
        hx(&s0), hx(&c0[..32]), hx(&c0[32..64]), hx(&c0[992..]), hx(blake3::hash(&c0).as_bytes()));
    let p1 = pack_cell(b"hi");
    let (c1, s1) = cell_enc(&ko, 0, 1, &s0, &p1);
    let (p1_dec, s1_dec) = cell_dec(&ko, 0, 1, &s0, &c1);
    assert_eq!(p1_dec, p1); assert_eq!(s1_dec, s1);
    println!("cell out stream 0 seq 1: S {} C[0..32] {} blake3 {}",
        hx(&s1), hx(&c1[..32]), hx(blake3::hash(&c1).as_bytes()));
    // Stream 5, cell 0: "ed3k" under k_in
    let pin = pack_cell(b"ed3k");
    let (cin, sin) = cell_enc(&ki, 5, 0, &[0u8; 32], &pin);
    let (pin_dec, sin_dec) = cell_dec(&ki, 5, 0, &[0u8; 32], &cin);
    assert_eq!(pin_dec, pin); assert_eq!(sin_dec, sin);
    println!("cell in  stream 5 seq 0: S {} C[0..32] {} blake3 {}",
        hx(&sin), hx(&cin[..32]), hx(blake3::hash(&cin).as_bytes()));

    println!("\n== live");
    let stream = h("ed3k v1 live", &cat(&[&pk1, b"sid1"]))[..16].to_vec(); assert_eq!(hx(&stream), "d6c1deaa5cf816f5f5430d7dd6c0e59a");
    let seg = cat(&[&fv(1, t0), &fv(2, 7), &fb(3, &root), &fv(4, 16), &fv(5, 4000)]);
    let lpre = cat(&[b"ed3k v1 live segment", &stream, &seg]);
    wrap("LiveSegment", &seg); println!("signed {} B, signature {}", lpre.len(), hx(&sign(&sk1, &lpre)));
    dump("seg.bin", &seg);

    ext::run(&pk1, &seed1, &pk2, &seed2, &node_id, sample);
    paid::run(&pk1, &seed1, &node_id, &pk2, sample, &dir);
    reject::run(&pk1, &seed1, &root);
    pair::run(&pk1, &seed1, &pk2, &seed2);
    credit::run();
    room::run(&pk1, &pk2, &seed2);
    name::run(&pk1, &seed1, &pk2, &seed2);
    mail::run(&pk1, &seed1, &pk2, &seed2);
    market::run(&pk1, &seed1, &pk2, &seed2);
    gateway::run(&pk1, &seed1, &pk2, &seed2);
    proxy::run(&pk1, &seed1, sample, &dir);
    service::run(&pk1, &seed1, &pk2, &seed2);
    zstd::run(sample);
}
