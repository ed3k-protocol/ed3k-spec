// Room gateway (gateway.md §1.1, §3). Prints the section of ../vectors-v1.md as markdown.
use super::*;
use ext::w;
use std::sync::atomic::{AtomicU64, Ordering};

fn sig2(s: &[u8]) -> String { format!("{}\n               {}", hx(&s[..32]), hx(&s[32..])) }
fn argon(pwd: &[u8]) -> [u8; 32] {
    let mut out = [0u8; 32];
    argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, argon2::Params::new(65536, 1, 1, Some(32)).unwrap()).hash_password_into(pwd, b"ed3k v1 gw puzzle", &mut out).unwrap();
    out
}
fn zero_bits(o: &[u8]) -> u32 { let mut n = 0; for b in o { if *b == 0 { n += 8 } else { n += b.leading_zeros(); break } } n }
const GW_PUZZLE_BITS: u32 = 13;
const GW_PUZZLE_NONCE: u64 = 6569; // lowest valid nonce, found with PUZZLE_SEARCH=1

pub fn run(pk1: &[u8], seed1: &[u8], pk2: &[u8], seed2: &[u8]) {
    let sign = |seed: &[u8], m: &[u8]| { let sk = SigningKey::from_bytes(seed.try_into().unwrap()); let s = sk.sign(m); sk.verifying_key().verify_strict(m, &s).unwrap(); s.to_bytes().to_vec() };
    let secret: Vec<u8> = std::iter::once(2).chain((0..32u8).map(|i| 0x37 ^ i)).collect();
    let k = h("ed3k v1 room private 2", &cat(&[&secret, pk1, b"sid1"]));
    let room = h("ed3k v1 room private name", &k)[..16].to_vec();
    let gw_id = h("ed3k v1 node id", pk1)[..16].to_vec();
    let t: u64 = 1791849600;
    let not_after = t + 7 * 86400;

    // delegation (§3): member = second key, gateway = sample key
    let dpre = cat(&[b"ed3k v1 room delegation", &room, pk2, pk1, &t.to_be_bytes(), &not_after.to_be_bytes()]);
    let dsig = sign(seed2, &dpre);
    let deleg = cat(&[&fb(1, &room), &fb(2, pk2), &fb(3, pk1), &fv(4, t), &fv(5, not_after), &fm(6, &sigmsg(&dsig))]);

    // delegated presence (§3.2): signed by the gateway, key = member, Presence.member = member
    let presence = cat(&[&fv(1, t), &fv(2, t + 900), &fb(3, b"phone"), &fb(7, pk2)]);
    let body = fm(4, &presence);
    let ipre = cat(&[b"ed3k v1 room item", &room, &body]);
    let isig = sign(seed1, &ipre);
    let item = cat(&[&fb(1, &body), &fb(2, pk2), &fm(3, &sigmsg(&isig)), &fm(4, &deleg)]);

    // delegated closed-room proof (§3.2): sender = gateway (sample key), receiver = peer of second key
    let peer_id = h("ed3k v1 node id", pk2)[..16].to_vec();
    let minute = (t / 60).to_be_bytes();
    let ppre = cat(&[b"ed3k v1 room delegated proof", &room, pk2, &gw_id, &peer_id, &minute]);
    let psig = sign(seed1, &ppre);
    let proof_msg = cat(&[&fv(1, t / 60), &fm(2, &sigmsg(&psig))]);

    // account puzzle (§1.1)
    let epoch = (t / 86400 * 86400 / 2_592_000) as u32;
    let pre = cat(&[pk2, &gw_id, &epoch.to_be_bytes()]);
    let mut nonce = GW_PUZZLE_NONCE;
    if std::env::var("PUZZLE_SEARCH").is_ok() {
        let best = AtomicU64::new(u64::MAX); let n_t = 12u64;
        std::thread::scope(|s| for i in 0..n_t { let (best, pre) = (&best, &pre); s.spawn(move || { let mut n = i + 1; while n < best.load(Ordering::Relaxed) { if zero_bits(&argon(&cat(&[pre, &n.to_be_bytes()]))) >= GW_PUZZLE_BITS { best.fetch_min(n, Ordering::Relaxed); } n += n_t; } }); });
        nonce = best.load(Ordering::Relaxed); eprintln!("lowest valid gateway nonce: {nonce}");
    }
    let o0 = argon(&cat(&[&pre, &0u64.to_be_bytes()]));
    let o = argon(&cat(&[&pre, &nonce.to_be_bytes()]));
    assert!(zero_bits(&o) >= GW_PUZZLE_BITS, "set PUZZLE_SEARCH=1");
    let hello = fm(2, &cat(&[&{ let mut v = vec![9u8]; v.extend(nonce.to_le_bytes()); v }, &fv(2, epoch as u64), &fv(5, 1)]));
    let req = cat(&[&fv(1, 1), &hello]);
    let mut frame = vec![]; vint(64 << 1, &mut frame); vint(req.len() as u64, &mut frame); frame.extend(&req);

    if let Some(d) = std::env::args().nth(2) {
        std::fs::write(format!("{d}/gw_deleg.bin"), &deleg).unwrap();
        std::fs::write(format!("{d}/gw_item.bin"), &item).unwrap();
        std::fs::write(format!("{d}/gw_proof.bin"), &proof_msg).unwrap();
        std::fs::write(format!("{d}/gw_req.bin"), &req).unwrap();
    }

    println!("
## Room gateway (gateway.md §1.1, §2, §3)

The room is the private room of *Rooms*. The thin client's member key, and its node key, is the
second key; the gateway is the node of the sample key, `{}`. The sample
key is the room key there as well; the reuse is for the vectors only. Sample time as in *Rooms*,
day 20739, epoch {}.

**Delegation** (gateway.md §3), signed by the member key:

```
signed       = \"ed3k v1 room delegation\" ‖ room ‖ member key ‖ gateway key ‖ issued ‖ not_after      ({} bytes)
issued       = {}
not_after    = {}      issued + 7 d
signature    = {}
GwDelegation = {}
               ({} bytes)
```

**Delegated presence** (gateway.md §3.2). `Presence {{ issued = time, expires = time + 15 min,
nick \"phone\", member = member key }}`, signed by the gateway's key; `key` is the member key:

```
RoomBody     = {}
signed       = \"ed3k v1 room item\" ‖ room ‖ RoomBody      ({} bytes)
signature    = {}
RoomItem     = {}
               ({} bytes)
```

**Delegated closed-room proof** (gateway.md §3.2), sent by the gateway (`{}`) to the
peer of the second key (`{}`) on behalf of `member key`, at minute 29864160:

```
signed       = \"ed3k v1 room delegated proof\" ‖ room ‖ member key ‖ gateway node ID ‖ peer node ID ‖ {}      ({} bytes)
signature    = {}
RoomProof    = {}
               ({} bytes)
```

**Account puzzle** (gateway.md §1.1), at {} bits:

```
password = account key ‖ gateway node ID ‖ {} ‖ nonce      (60 bytes)
salt     = \"ed3k v1 gw puzzle\", t = 1, m = 65536 KiB, p = 1, 32 bytes out, Argon2id version 0x13

nonce 0000000000000000: out = {}      {} zero bits, not valid
nonce {}: out = {}      {} zero bits, valid
```

The second nonce is the lowest one, counted as a big-endian number from 1, that gives {} zero
bits. The first `GwRequest` with it, `{{ seq = 1, hello {{ nonce, epoch, paged = true }} }}`, as a
frame; type 64 takes a two-byte tag (Protocol.md §5.1):

```
frame        = {}
```",
        hx(&gw_id), epoch,
        dpre.len(), hx(&t.to_be_bytes()), hx(&not_after.to_be_bytes()), sig2(&dsig), w(&hx(&deleg), 15), deleg.len(),
        w(&hx(&body), 15), ipre.len(), sig2(&isig), w(&hx(&item), 15), item.len(),
        hx(&gw_id), hx(&peer_id), hx(&minute), ppre.len(), sig2(&psig), w(&hx(&proof_msg), 15), proof_msg.len(),
        GW_PUZZLE_BITS, hx(&epoch.to_be_bytes()), hx(&o0), zero_bits(&o0), hx(&nonce.to_be_bytes()), hx(&o), zero_bits(&o), GW_PUZZLE_BITS,
        w(&hx(&frame), 15));
}
