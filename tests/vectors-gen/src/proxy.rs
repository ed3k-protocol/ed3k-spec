// Hoster proxy (proxy.md §4, §6.2, §9): ProxyAd record target/signature and PieceCommit.
// Prints the section of ../vectors-v1.md as markdown.
use super::*;
use ext::w;

fn sig2(s: &[u8]) -> String { format!("{}\n              {}", hx(&s[..32]), hx(&s[32..])) }

pub fn run(pk1: &[u8], seed1: &[u8], sample: &[u8], dir: &Option<String>) {
    let dump = |name: &str, d: &[u8]| if let Some(dir) = dir { std::fs::write(format!("{dir}/{name}"), d).unwrap() };
    let sk1 = SigningKey::from_bytes(seed1.try_into().unwrap());
    let sign = |m: &[u8]| { let s = sk1.sign(m); sk1.verifying_key().verify_strict(m, &s).unwrap(); s.to_bytes().to_vec() };

    let day: u32 = 20739;
    let exp: u64 = (day as u64 + 1) * 86400; // 1791936000

    // ProxyAd (§9): host "example.com", floor 3,000,000, max_size 1 GiB, quota 10 GiB, resumable = true
    let host = b"example.com";
    let target = h("ed3k v1 proxy", host)[..16].to_vec();
    let ad = cat(&[
        &fb(1, host),
        &fv(2, 3_000_000),
        &fv(3, 1_073_741_824),
        &fv(4, 10_737_418_240),
        &fv(5, 1),
    ]);
    let rec = cat(&[&fv(1, exp), &fm(14, &ad)]);
    let rpre = cat(&[b"ed3k v1 record", &[17u8], &target, &rec]);
    let rsig = sign(&rpre);
    let signed_ad = cat(&[&fb(1, &rec), &fm(3, &sigmsg(&rsig))]);
    dump("proxy_ad_rec.bin", &rec);
    dump("proxy_ad_signed.bin", &signed_ad);

    // PieceCommit (§6.2): single-block 16-byte sample file at https://example.com/file.bin
    let canonical = "example.com/file.bin";
    assert_eq!(ext::canonical("https://example.com/file.bin").as_deref(), Some(canonical));
    let link_id = h("ed3k v1 url", canonical.as_bytes());
    let size: u64 = sample.len() as u64;
    let root = blake3::hash(sample).as_bytes().to_vec();
    let index: u32 = 0;
    let cpre = cat(&[
        b"ed3k v1 proxy commit",
        &link_id,
        &size.to_be_bytes(),
        &index.to_be_bytes(),
        &day.to_be_bytes(),
        &root,
    ]);
    let csig = sign(&cpre);
    // index = 0 is default (omitted in canonical protobuf); for <= 1 block, cv = blocks = root
    let commit = cat(&[
        &fb(2, &root),
        &fb(3, &root),
        &fm(4, &sigmsg(&csig)),
        &fv(5, day as u64),
    ]);
    dump("proxy_commit.bin", &commit);

    println!("
## Hoster proxy (proxy.md §4, §6.2 and §9)

The proxy is the node of the sample key (`{}`). Sample day is `20739` (`00005103`), `expires`
`1791936000`.

**Proxy ad** (proxy.md §9) for `example.com`: `floor` = 3,000,000 µ/MiB, `max_size` = 1 GiB,
`quota` = 10 GiB, `resumable` = true:

```
target      = H(\"ed3k v1 proxy\", \"example.com\")[0..16) = {}
ProxyAd     = {}
              ({} bytes)
Record      = {{ expires = 1791936000, proxy = ProxyAd }}
            = {}
              ({} bytes)
signed      = \"ed3k v1 record\" ‖ 11 (PROXY) ‖ target ‖ Record      ({} bytes)
signature   = {}
Signed      = {}
              ({} bytes)
```

**Piece commitment** (proxy.md §6.2) for the 16-byte sample file at `https://example.com/file.bin`
(`canonical` = `example.com/file.bin`), piece `index` = 0, `day` = 20739. For a file of one block
or less, `cv` and `blocks` are both the file's root; `index` = 0 is default and omitted:

```
link id     = H(\"ed3k v1 url\", \"example.com/file.bin\") = {}
signed      = \"ed3k v1 proxy commit\" ‖ link id ‖ 0000000000000010 ‖ 00000000 ‖ 00005103 ‖ cv      ({} bytes)
signature   = {}
PieceCommit = {{ index = 0, cv = root, blocks = root, sigs, day = 20739 }}
            = {}
              ({} bytes)
```",
        hx(pk1),
        hx(&target), w(&hx(&ad), 14), ad.len(),
        w(&hx(&rec), 14), rec.len(), rpre.len(), sig2(&rsig), w(&hx(&signed_ad), 14), signed_ad.len(),
        hx(&link_id), cpre.len(), sig2(&csig), w(&hx(&commit), 14), commit.len());
}
