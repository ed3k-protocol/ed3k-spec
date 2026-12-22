// Routed services (service.md §1, §4.4, §4.5, §5.1). Prints the section of ../vectors-v1.md as markdown.
use super::*;
use ext::w;
use std::sync::atomic::{AtomicU64, Ordering};

fn sig2(s: &[u8]) -> String { format!("{}\n               {}", hx(&s[..32]), hx(&s[32..])) }
fn argon(pwd: &[u8]) -> [u8; 32] {
    let mut out = [0u8; 32];
    argon2::Argon2::new(argon2::Algorithm::Argon2id, argon2::Version::V0x13, argon2::Params::new(65536, 1, 1, Some(32)).unwrap()).hash_password_into(pwd, b"ed3k v1 svc puzzle", &mut out).unwrap();
    out
}
fn zero_bits(o: &[u8]) -> u32 { let mut n = 0; for b in o { if *b == 0 { n += 8 } else { n += b.leading_zeros(); break } } n }
const SVC_PUZZLE_BITS: u32 = 8;
const SVC_PUZZLE_NONCE: u64 = 3; // lowest valid nonce, found with PUZZLE_SEARCH=1

pub fn run(pk1: &[u8], seed1: &[u8], pk2: &[u8], seed2: &[u8]) {
    let sign = |seed: &[u8], m: &[u8]| { let sk = SigningKey::from_bytes(seed.try_into().unwrap()); let s = sk.sign(m); sk.verifying_key().verify_strict(m, &s).unwrap(); s.to_bytes().to_vec() };
    let provider_id = h("ed3k v1 node id", pk1)[..16].to_vec();
    let consumer_id = h("ed3k v1 node id", pk2)[..16].to_vec();
    let t: u64 = 1791849600;
    let day = (t / 86400) as u32;

    // targets (§1): shard from the publisher's node ID
    let svc = "jsonrpc/eth@1";
    let shard = provider_id[0] % 8;
    let tgt = |s: u8| h("ed3k v1 service", &cat(&[svc.as_bytes(), &[s]]))[..16].to_vec();
    let target = tgt(shard);
    let target0 = tgt(0);
    let proxy_target = h("ed3k v1 proxy", b"example.com")[..16].to_vec();

    // ad (§5.1): Record { expires, service = ServiceAd { svc, unit CALL, price, ahead, max_units, calls_max, pay CREDIT, hold_units } }
    let expires = t + 5 * 3600;
    let ad = cat(&[&fb(1, svc.as_bytes()), &fv(2, 1), &fv(3, 2_000), &fv(4, 8), &fv(5, 1), &fv(6, 8), &fv(11, 1), &fv(14, 160)]);
    let body = cat(&[&fv(1, expires), &fm(15, &ad)]);
    let rpre = cat(&[b"ed3k v1 record", &[18u8], &target, &body]);
    let rsig = sign(seed1, &rpre);
    let signed = cat(&[&fb(1, &body), &fm(3, &sigmsg(&rsig))]);

    // balance key proof (§4.4): balance key = second key, consumer node = second key's node ID, provider = sample key
    let apre = cat(&[b"ed3k v1 svc account", &provider_id, &consumer_id, &day.to_be_bytes()]);
    let asig = sign(seed2, &apre);

    // free-use puzzle (§4.5): consumer = second key, provider = sample key
    let epoch = (t / 86400 * 86400 / 2_592_000) as u32;
    let pre = cat(&[pk2, &provider_id, &epoch.to_be_bytes()]);
    let mut nonce = SVC_PUZZLE_NONCE;
    if std::env::var("PUZZLE_SEARCH").is_ok() {
        let best = AtomicU64::new(u64::MAX); let n_t = 12u64;
        std::thread::scope(|s| for i in 1..=n_t { let (best, pre) = (&best, &pre); s.spawn(move || { let mut n = i; while n < best.load(Ordering::Relaxed) { if zero_bits(&argon(&cat(&[pre, &n.to_be_bytes()]))) >= SVC_PUZZLE_BITS { best.fetch_min(n, Ordering::Relaxed); } n += n_t; } }); });
        nonce = best.load(Ordering::Relaxed); eprintln!("lowest valid service nonce: {nonce}");
    }
    let o0 = argon(&cat(&[&pre, &0u64.to_be_bytes()]));
    let o = argon(&cat(&[&pre, &nonce.to_be_bytes()]));
    assert!(nonce > 0 && zero_bits(&o) >= SVC_PUZZLE_BITS, "set PUZZLE_SEARCH=1");

    println!("
## Routed services (service.md §1, §4.4, §4.5, §5.1)

The provider is the node of the sample key, node ID `{}`; the consumer, and its balance key,
is the second key, node ID `{}`. The reuse of the second key as balance key is for the vectors
only. Sample time as in *Room gateway*, day {}, epoch {}.

**Targets** (§1). `svc` = `\"{}\"`, shard = provider node ID[0] mod 8 = {}:

```
target, shard {}  = H(\"ed3k v1 service\", svc ‖ {:02x})[0..16) = {}
target, shard 0  = H(\"ed3k v1 service\", svc ‖ 00)[0..16) = {}
```

**Ad** (§5.1). `Record {{ expires = time + 5 h, service = ServiceAd {{ svc, unit = CALL, price = 2,000,
ahead = 8, max_units = 1, calls_max = 8, pay = 1 (CREDIT), hold_units = 160 }} }}`, kind 18, signed by
the provider under the shard-{} target:

```
Record       = {}
               ({} bytes)
signed       = \"ed3k v1 record\" ‖ 12 ‖ target ‖ Record      ({} bytes)
signature    = {}
Signed       = {}
               ({} bytes)
```

**Balance key proof** (§4.4), by the balance key:

```
signed       = \"ed3k v1 svc account\" ‖ provider node ID ‖ consumer node ID ‖ {}      ({} bytes)
account_sigs = Signature{{alg 1}}, sig = {}
```

**Free-use puzzle** (§4.5), at {} bits:

```
password = consumer node key ‖ provider node ID ‖ {} ‖ nonce      (60 bytes)
salt     = \"ed3k v1 svc puzzle\", t = 1, m = 65536 KiB, p = 1, 32 bytes out, Argon2id version 0x13

nonce 0000000000000000: out = {}      {} zero bits{}
nonce {}: out = {}      {} zero bits, valid
```

The second nonce is the lowest one, counted from 1, that gives {} zero bits; nonce 0 means none
and is never valid.",
        hx(&provider_id), hx(&consumer_id), day, epoch,
        svc, shard, shard, shard, hx(&target), hx(&target0),
        shard, w(&hx(&body), 15), body.len(), rpre.len(), sig2(&rsig), w(&hx(&signed), 15), signed.len(),
        hx(&day.to_be_bytes()), apre.len(), sig2(&asig),
        SVC_PUZZLE_BITS, hx(&epoch.to_be_bytes()), hx(&o0), zero_bits(&o0), if zero_bits(&o0) >= SVC_PUZZLE_BITS { ", but nonce 0 is invalid" } else { ", not valid" },
        hx(&nonce.to_be_bytes()), hx(&o), zero_bits(&o), SVC_PUZZLE_BITS);
    eprintln!("PROXY target, host \"example.com\": {}", hx(&proxy_target));
}
