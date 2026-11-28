# Extension: fetching hoster links for others (`proxy`)

**Status:** draft 0.2 (2026-11-28). Not implemented. Optional in wire version 1.
**Extends:** [`hoster.md`](hoster.md) §3 and §4, [`credit.md`](credit.md) §3.2 and §5, [`alias.md`](alias.md) §5, [`Protocol.md`](../Protocol.md) §10 and §12. § = this document unless a document is named.
**Capability:** bit 23, `PROXY`. No message types. One field each in `FileRequest`, `FileStatus`, `Record`, `Store`, `KadAnswer`; record kind 17 `PROXY`.
**Needs:** `CREDIT` and `LINKS` on both sides.
**Required of every `ROUTER`:** storing, checking and returning record kind `PROXY` with `Store.proxy` and `KadAnswer.proxies` (§9), whether or not it sets the bit. The rest is optional.

A node with a premium account at a file hoster sells fetches from it: it fetches a link for a
buyer and sends the bytes over the file stream, paid in credits per piece. Login never leaves
the proxy ([`hoster.md`](hoster.md) §3); buyer receives bytes only. A relay, not a shared login:
a login handed out can't be taken back, is used from many addresses, and gets the account banned.

- **Payment** = priority turn of [`credit.md`](credit.md) §5: hold, one piece ahead, `due`,
  late-payment rule. Loss of either side ≤ one piece when the file has a root, a hoster
  checksum or a second proxy to compare with; a single rootless proxy w/o checksum: whole file
  (§6.3).
- **Credits minted only for verified bytes**: `kib` waits for a root (§6.2).
- **Proxy fetches only what is paid**, plus one piece ahead (§5).
- **Daily budget per hoster** caps what the proxy sells of its quota (§3).
- **No root needed.** Proxy signs a commitment per piece; buyer verifies blocks against it at
  once, the file against the hoster or other proxies later (§6, §7).
- **Several proxies, several days** for one file (§7, §8).

Terms: **piece** = 4 MiB aligned file range, **block** = 256 KiB ([`Protocol.md`](../Protocol.md)
§7.2). **link id** = `H("ed3k v1 url", canonical)` of [`hoster.md`](hoster.md) §4, 32 B.

---

## 1. Overview

```
 Buyer B                                     Proxy P                           Hoster X
 ───────                                     ───────                           ────────
 Kad lookup PROXY, target from host X ─────▶ (record + address, §9)
 FileRequest{root = link id or root,
             credit: payer + max_price,
             proxy: link} ─────────────────▶
            ◀── FileStatus{rank, credit: payee/floor/challenge,
                           proxy: CHECKING, quota, resumable}      no size yet (§4)
 Receipt{proof}, hold ─────────────────────▶ (credit.md §3.1, §6.5)
                                             resolver Check(link) ───────────▶
                                                         ◀──────── name, size, checksum?
            ◀── FileStatus{size, have, proxy: state, checksum}
            ◀── FileStatus{rank = 0, credit: price, due}
 Receipt{spent = due} ─────────────────────▶ piece k paid
                                             resolver Open(link, k × 4 MiB) ─▶
                                                         ◀════ piece k, k+1 ══════
                                             hash piece k, sign commitment
            ◀── FileStatus{proxy: commit k}
            ◀══ blocks of piece k ══          verified against commit k
 Receipt{kib = 0, spent = due} ────────────▶  kib once a root verifies (§6.2)
            …                                 budget spent → PAUSED, resume_at (§8)
```

---

## 2. Who proxies

- Only with a **premium account** at the hoster, as the resolver knows it (premium status,
  `trafficLeft`/`trafficMax` or unlimited). Free or no account → no `PROXY` record for that
  hoster, any request → `REFUSED{NO_ACCOUNT}`.
- **Client setting per hoster:** proxy for others on/off; default up to the client. Hoster
  terms usually forbid resale (§10.3); a client SHOULD say so where the setting is.
- `PROXY` bit set while ≥ 1 hoster is switched on and has budget left today.
- A proxy turn is a priority turn: needs a bid ≥ `floor` ([`credit.md`](credit.md) §5.2). No
  free proxy turns. Proxy turns run **inside** the two-thirds lane of
  [`credit.md`](credit.md) §5.1 and §5.3 like any priority turn.
- **Floor per hoster.** On a `proxy` stream `CreditOffer.floor` = the floor of that hoster's
  `ProxyAd` (§9). An entry is eligible only with `max_price` ≥ its own stream's floor; eligible
  entries of all files and hosters are then ranked by `max_price` as in
  [`credit.md`](credit.md) §5.2.
- **One queue entry.** A `proxy` request is a file switch of [`Protocol.md`](../Protocol.md)
  §12.5: it replaces the buyer's request in its one entry at that node, position kept.
  **Exception to §12.5 and [`credit.md`](credit.md) §4.1:** a switch to or from a `proxy`
  `FileRequest` inside a turn ends the turn (`FileStatus` with `rank` ≥ 1); the bid stays with
  the entry but is held to the new stream's floor, and the next turn is a new priority turn.
  Unused payment carries per [`credit.md`](credit.md) §3.2. So no slot or `price` won for one
  file carries to a proxy fetch, or back.
- **Cache hit:** proxy holding the whole file under its root serves it as any source, normal
  rules; `proxy` field then only says so (`state = READY`).

---

## 3. Daily budget

Per hoster (per `canonical` host of [`hoster.md`](hoster.md) §4, a resolver's aliases of one
hoster as one), per **budget day**:

```
sell_max   = share × trafficMax                    share: user setting per hoster, initial 50 %
sell_today = min(sell_max − sold, trafficLeft − reserve)
```

| Term | Meaning |
|---|---|
| `trafficMax`, `trafficLeft` | as the resolver reads them from the account, at each fetch start and at least every 10 min while fetching |
| `reserve` | bytes the user keeps for own downloads; user setting, initial 0 |
| `sold` | hoster bytes fetched for buyers this budget day: paid, prefetched, refetched, failed. Counted as fetched, not as sold |
| budget day | from one hoster refill to the next, when the resolver knows it; else local midnight to midnight |
| unlimited or unknown `trafficMax` | `sell_max` = fallback cap, user setting per hoster, bytes per budget day, initial 40 GiB |

- `sell_today` ≤ 0 → proxy stops fetching for buyers, finishes no piece beyond what is paid,
  answers `PAUSED` with `resume_at` = next budget day (§8). A proxy MUST NOT put in `due` a piece
  it can't fetch within `sell_today`: buyer never prepays a piece the budget won't cover.
- Nothing is handed out, so nothing carries over: next day is a fresh cap.
- Concurrent buyers share one counter. Hoster stream limits ([`hoster.md`](hoster.md) §3
  "links used sparingly") apply over all of them and the user's own downloads.
- `quota` in `ProxyState` and `ProxyAd` = `sell_today`, rounded down to whole pieces. A hint,
  self-reported; buyer's risk is one piece.

---

## 4. Wire

```protobuf
// in FileRequest (Protocol.md §12.1):
  ProxyAsk proxy = 11;

// in FileStatus:
  ProxyState proxy = 14;

message ProxyAsk {
  string link = 1;            // the hoster link as pasted, ≤ 1,024 B (hoster.md §1); first FileRequest of the stream only
  optional uint64 size = 2;   // size the buyer expects; absent = unknown
  bool   rooted = 3;          // buyer verifies under FileRequest.root, which is the file's root, not the link id
  bool   share = 4;           // proxy may publish the link once it holds the file (§6.3); default: held back
}

message ProxyState {
  State  state = 1;
  Reason reason = 2;          // REFUSED only
  uint64 quota = 3;           // §3, bytes; hint
  bool   resumable = 4;       // hoster resumes at an offset (§8)
  uint64 resume_at = 5;       // PAUSED: unix seconds when budget returns; else 0
  repeated PieceCommit commits = 6;  // §6.2; at most 64 per FileStatus; only for pieces not yet committed on this stream
  bytes  root = 7;            // 32 B; once the proxy holds the whole file and knows its root
  uint32 keep = 8;            // days the proxy pins fetched pieces of this link after the last paid one (§8); kept longer while its cache has room (§10.1)
  string checksum = 9;        // hoster's checksum from Check, "md5:", "sha1:" or "sha256:" + lower-case hex; a claim; empty = none

  enum State { STATE_NONE = 0; CHECKING = 1; FETCHING = 2; READY = 3; PAUSED = 4; REFUSED = 5; CHANGED = 6; }
  enum Reason { REASON_NONE = 0; NO_ACCOUNT = 1; NO_RESOLVER = 2; GONE = 3; TOO_LARGE = 4; FILTERED = 5; NOT_RESUMABLE = 6; BUSY = 7; LIMIT = 8; }
}

message PieceCommit {
  uint32 index = 1;           // piece number, offset = index × 4 MiB
  bytes  cv = 2;              // 32 B, BLAKE3 chaining value of the piece (§6.2)
  bytes  blocks = 3;          // n × 32 B, chaining values of its blocks, n = blocks in the piece (16, the last piece fewer)
  bytes  sig = 4;             // 64 B, Ed25519 by the proxy's node key (§6.2)
  uint32 day = 5;             // day the piece was fetched from the hoster, Unix time / 86,400 (§6.2)
}
```

- `FileRequest.root` in the stream's first request = file's root if the buyer knows one
  (`rooted` = true), else the link id. Proxy MUST NOT take a link id root as a file it holds.
  `root` = link id without `proxy` field → `Error{NOT_FOUND}`, as for any unknown root.
- First `FileStatus` of a `proxy` stream carries `proxy`, `rank`, `recheck`, `credit`.
  **Exception to [`Protocol.md`](../Protocol.md) §12.1:** while `CHECKING` it carries no
  `size` and no `have`; they come once, in the `FileStatus` ending `CHECKING`. `size`: from
  resolver Check; `have` = pieces the proxy holds of this link; `name` as the hoster tells it, a
  claim. No `BlockRequest` before `size`; no slot granted before it either.
- **Check only for a bidder.** Proxy asks its resolver to Check only after a receipt with
  verifying `proof` ([`credit.md`](credit.md) §4.2) arrived on this queue entry, from an
  eligible bid (§2). Before that: `CHECKING`, nothing asked of the hoster. At most 10 Checks per
  buyer node ID per hour *(initial)*; beyond → `REFUSED{LIMIT}`. Link checks of
  [`hoster.md`](hoster.md) §3 (those of [`http-source.md`](http-source.md) §5) apply to
  `ProxyAsk.link` before Check; a link whose host (per `canonical`, [`hoster.md`](hoster.md) §4)
  isn't a hoster switched on for proxying → `REFUSED{NO_ACCOUNT}`. Check ends within 60 s
  *(initial)*, else `REFUSED{NO_RESOLVER}`.
- `recheck` per [`Protocol.md`](../Protocol.md) §12.5.
- `state` changes and `commits` go in a further `FileStatus` (as `due` does,
  [`credit.md`](credit.md) §3.2). Each commit at most once per stream, at most 64 per
  `FileStatus` *(initial)*. On a new stream proxy sends commits only for pieces it sends on it;
  buyer keeps the earlier ones (§8).
- `ProxyAsk.size` ≠ resolver's size → `FileStatus.size` tells; buyer decides (two sizes, two
  files, [`Protocol.md`](../Protocol.md) §12.1).
- `REFUSED` ends the stream with the `FileStatus`. Reasons: `TOO_LARGE` above the proxy's
  max size or above what it can fetch (`NOT_RESUMABLE` + not fitting today, §8); `FILTERED` by
  the proxy's filter (§10); `BUSY` no proxy turn free and none queued; `LIMIT` over the Check
  rate.

---

## 5. Fetching

- **Pieces, aligned.** A proxy turn serves whole pieces. Payment per tranche of
  [`credit.md`](credit.md) §3.2 with tranche = piece: turn starts at a piece boundary,
  `BlockRequest` ranges inside paid pieces. Own rule here (credit.md counts bytes, not pieces):
  a range in a piece not yet paid is held, counting among the 16 outstanding, until the whole
  piece is paid.
- **Paid + 1 ahead.** Proxy opens the hoster at the first paid piece it doesn't hold yet,
  fetches it and at most one more. Loss on a vanishing buyer ≤ one piece of hoster traffic.
- **Ranges wait for the fetch.** **Exception to [`Protocol.md`](../Protocol.md) §12.2:** on a
  `proxy` stream a range in a paid piece not in `have` is not answered with `have`; it stays
  outstanding until the piece is fetched and committed, then is sent. A piece the proxy can't
  fetch (hoster error) → `FileStatus` with `have` and new `state`, ranges void as in §12.2.
- **Commit before sending.** A piece's commitment (§6.2) goes out before any block of it, so a
  piece is fetched whole before its first block is sent. Streaming latency +1 piece.
- **Order** = buyer's `BlockRequest` order. A seek = new hoster stream at the new offset, if
  `resumable`. **Not resumable:** buyer asks pieces in order from piece 0 only; a range ahead of
  the next unfetched piece → `Error{DENIED}`, so the proxy never fetches unpaid pieces to reach
  an offset.
- One hoster stream per link shared by all buyers of that link at that offset.
- Pieces fetched stay in the proxy's store (§10.1), counted in `have`, sold again to the next
  buyer without hoster traffic.

---

## 6. Verification

### 6.1 Root known

`rooted` = true: per block under the root, block hashes via `HashRequest` from any ed3k source
([`Protocol.md`](../Protocol.md) §12.4). A failing block → stop paying, drop proxy. Commitments
optional; proxy MAY send them anyway. Receipts count `kib` per verified block as usual
([`credit.md`](credit.md) §3).

### 6.2 No root: piece commitments

BLAKE3 gives every aligned 2ᵏ-chunk range a chaining value ([`Protocol.md`](../Protocol.md) §7.2),
so a piece's `cv` is a node of the file's tree whatever the file's root turns out to be.

```
signed = "ed3k v1 proxy commit" ‖ link id(32) ‖ size(8) ‖ index(4) ‖ day(4) ‖ cv(32)        sizes in bytes, big-endian
```

- `cv` = chaining value of the piece as non-root node; for a file of one piece or less it is
  the root itself (root flag set). `blocks` = its 16 block chaining values (fewer for the
  last piece); for a file of one block or less `blocks` = `cv`, the root.
- `day` = day the proxy fetched the piece from the hoster. A piece taken from the store keeps
  its fetch day.
- Buyer checks: signature by the stream's node key; `blocks` combine to `cv` (BLAKE3 parent
  nodes); each received block against its value in `blocks`. Failing block → proxy sent other
  than it committed → stop paying, drop proxy.
- So a commitment binds the proxy to bytes before the buyer pays the next piece. It does **not**
  show the bytes are the hoster's. That needs §6.3 or §7.
- **Receipts: `spent` per piece, `kib` = 0** for blocks checked only against a commitment: a
  commitment is not verification ([`credit.md`](credit.md) §3), and a mint can't be undone.
  Once the buyer verifies a root (hoster checksum match, §6.3, or block hashes from ed3k
  sources, §6.4), it signs a **late receipt**: `kib` raised by the verified bytes, `spent`
  unchanged, dated its day of verification. Holder accepts it as any receipt: `day` today,
  yesterday or tomorrow by its clock, `kib` growth within its uncovered-bytes counter for this
  issuer, which counts over all days ([`credit.md`](credit.md) §4.2). Proxy keeps that counter
  `keep` days (§8) after the buyer's last paid piece; a later verification mints nothing.
  Buyer sends it on a new file stream to the proxy (first `FileRequest` as for the download:
  link id, `proxy.link`, `brief`; then `Receipt`, then closes), or settles it via
  [`credit.md`](credit.md) §4.3. A rootless
  download never verified mints nothing.
- Buyer keeps all commitments of a download (§8: across days and proxies).

### 6.3 At completion

Buyer computes the root from the pieces (= from the `cv`s). Then, as available:

| Check | Outcome |
|---|---|
| hoster checksum from resolver Check (buyer's own resolver, or `ProxyState.checksum`, a claim) | match → file *checked* ([`hoster.md`](hoster.md) §4.1); a proxy's own claim only counts when two proxies' checksums agree or the buyer's resolver confirms it |
| `ALIAS SAME` records for the link id, from others | same root → as for `hoster.md` §4; other root → §7 cross-check, or fetch one piece from the link itself |
| `ProxyState.root` of another proxy holding the whole file | same root → agreement of two proxies |

Mismatch → **evidence**: signed commitments of the piece(s) that differ. Anyone fetching that
range from the link checks it. Counts only against a fetch the same `day`, or a hoster
checksum; against a fetch on a later day inconclusive (hoster may have replaced the file, §8).
Consequence is local (proxy dropped, never asked again); the ledger knows no proxy, slashes
nothing.

**Single proxy, no root, no hoster checksum:** nothing to compare against. Buyer's risk = the
whole paid file. Client SHOULD cap the size of such a download (initial 4 GiB, user setting)
and prefer §7 with a second proxy for one sample.

**Publishing the link.** Buyer publishes `ALIAS SAME` for the link only after a hoster checksum
match (from its own resolver) or its own fetch of ≥ 1 block from the link verified under the
computed root ([`hoster.md`](hoster.md) §4 "Publisher"); never on agreement of proxies or on
others' `ALIAS` records alone. Proxy holds back every link it fetched for a buyer
([`hoster.md`](hoster.md) §4.1 "Holding links back", for that link only): no `ALIAS`, no link
at its `SOURCE` record, none handed out, unless that buyer's `ProxyAsk.share` was set; then it
publishes per [`hoster.md`](hoster.md) §4 (it fetched the whole file from the link).

**Rootless pieces stay with the buyer.** Until a root is verified (hoster checksum match of
the whole file, or block hashes under a root, §6.4), a buyer MUST
NOT put rootless pieces in a `have` sent to anyone but proxies of this link, nor serve them, nor
publish a source record for them ([`alias.md`](alias.md) §5 rule 5 and its exception).

### 6.4 Root learnt later

A root found mid-download (an `ALIAS` record appears, a proxy reports `root`): buyer asks an
ed3k source for block hashes, recomputes piece `cv`s, compares with the commitments it holds.
Equal → switch to §6.1. Different → the committing proxy lied or the record is false;
§6.3 table decides.

---

## 7. Several proxies

A file larger than one proxy's day, or faster: buyer splits it.

- **Same link, same size.** Proxies reporting different `size` serve different files; not mixed.
- Buyer gives each proxy its own pieces (one queue entry per proxy, its own payment, its own
  commitments). Assignment local; for streaming the next pieces in play order go to the
  fastest proxy.
- **Only resumable proxies** are split across or sampled: a non-resumable one would fetch
  unpaid pieces from 0 to reach an offset (§5). A file at non-resumable proxies only: whole,
  from one proxy, in one day (§8); no cross-check.
- **Cross-check.** For each proxy, buyer also requests a random sample of that proxy's pieces
  from another one, at another site ([`ip-diversity.md`](ip-diversity.md) §1): at least 1, initial 1 per 64 pieces, chosen after the first proxy committed
  them. Sample requests look like any other piece request; a proxy cannot tell them apart.
  Same `cv` → that proxy's other pieces gain confidence; different → one of the two lies: a
  third source decides (third proxy, hoster checksum at the end, own fetch of that piece);
  liar dropped, all its pieces fetched again elsewhere, its commitments kept as evidence.
- A proxy corrupting a share *f* of its pieces escapes *s* samples with probability ≈ (1 − f)ˢ.
  One wholly false proxy is caught by the first sample. Two colluding proxies can agree on
  false pieces; §6.3 at the end still catches them if a checksum or root exists.
- Sample cost: ~1.6 % extra plus ≥ 1 piece per proxy, paid as any piece.
- **Streaming without root:** buyer MAY play pieces as they arrive (block-checked against
  their commitment, not against the hoster). A client SHOULD mark such playback as unverified.
- A proxy in `PAUSED` (§8) hands its remaining pieces to the others; nothing to settle between
  proxies.

---

## 8. Several days

One proxy, one file, budget for part of it:

- **Proxy runs out** (§3): finishes the paid piece, sends `PAUSED` with `resume_at`, ends the
  turn ([`Protocol.md`](../Protocol.md) §12.5). Its last `due` covers no piece beyond the
  budget (§3), so the buyer prepaid nothing it won't get today. Any other unused payment
  carries as in [`credit.md`](credit.md) §3.2: same day only.
- **Proxy keeps** fetched pieces and their commitments under (link id, size) in its cache
  (§10.1), **pinned** against eviction for `keep` days after the last paid piece (initial 7,
  local); after that until evicted. Store survives restarts.
- **Buyer keeps** its pieces, commitments, link and the proxy's node ID; comes back at or after
  `resume_at` with a new queue entry: `FileRequest` with same `proxy.link`, its `have` bitmap.
  Hold and bid anew: a hold lasts 6 h ([`credit.md`](credit.md) §6.5).
- **Proxy resumes** the hoster at the first missing piece: resolver re-logs in, re-resolves the
  link (download addresses expire), `Open(link, offset)`. New pieces get new commitments;
  earlier ones stay valid: they name piece index and fetch `day`, not session.
- **Resume needs a hoster that resumes.** Resolver tells per hoster/link whether it honours a
  start offset → `resumable`. Not resumable: proxy accepts only a file whose remaining size fits
  `sell_today`, else `REFUSED{NOT_RESUMABLE}`; buyer may take such a file only whole from one
  proxy in one day.
- **File changed at the hoster.** Proxy re-fetching a piece it already committed (after a store
  loss, or a re-open overlapping) and getting another `cv` → hoster replaced the file: proxy
  sends `CHANGED`, stops, drops the store of that link. Buyer stops: its earlier pieces belong
  to another file. Size differing from the earlier Check → same.
- **Another proxy next day** is §7: commitments from day one stay the buyer's evidence; the new
  proxy fetches only the missing pieces.
- Day boundary inside a turn: as [`credit.md`](credit.md) §3.2 "A new day inside a turn".

---

## 9. Finding proxies: record `PROXY`

```
target = H("ed3k v1 proxy", canonical host)[0..16)        canonical host: step 2–6 of hoster.md §4
```

```protobuf
// in Record (Protocol.md §10.7):
  ProxyAd proxy = 14;         // PROXY

// in Store (Protocol.md §10.3):
  Signed proxy = 16;          // PROXY: the ad; with `source`, which gives its address

// in KadAnswer:
  repeated Signed proxies = 26;   // PROXY search: one per entry of `sources`, in order

message ProxyAd {
  string host = 1;            // canonical host, as hashed
  uint64 floor = 2;           // µ per MiB, lowest bid taken (credit.md §4.1)
  uint64 max_size = 3;        // bytes; 0 = no limit
  uint64 quota = 4;           // §3, hint
  bool   resumable = 5;       // hoster resumes, as the proxy's resolver knows it
}
```

**One record = ad + address.** A `Store` of kind `PROXY` carries `source` (a `Peer`) and
`proxy` (the signed `ProxyAd`), both required. `source` follows the `SOURCE` rules of
[`Protocol.md`](../Protocol.md) §10.3: node ID and endpoint from the authenticated connection,
claimed endpoint and relays checked, no record from a connection without observed address (a
hiding node can't proxy). `proxy` is signed under the connection's key; `Store.signer` ignored.
`results` has one entry, for `source`; `proxy` belongs to it, as `links` do.

**Storing node checks**, any failure → `REJECTED`:

- `source` and `proxy` both present; `proxy.body` parses as a `Record` with `proxy` set and no
  other of fields 2–13; `host` 1 to 253 bytes;
- `H("ed3k v1 proxy", host)[0..16)` = request's target;
- signature valid under the connection's key; `expires` later than now and ≤ 24 h + 1 h
  *(initial)* ahead; `Signed` ≤ 1 KiB ([`Protocol.md`](../Protocol.md) §10.7).

**Limits.** One record per publisher (node ID) and target; later `expires` is newer
(§10.7 there). ≤ 64 *(initial)* records per target; a further publisher → `FULL`, held ones
renewed. ≤ 4 *(initial)* from one publisher host address and ≤ 8 *(initial)* from one site
([`ip-diversity.md`](ip-diversity.md) §1), site as in [`Protocol.md`](../Protocol.md) §10.8;
further → `REJECTED`. Storing node deletes a record at `expires`, the address with it.

**Search.** `KadAnswer.sources` + `proxies`, one ad per source, paged as `sources`
(`H("ed3k v1 page", secret ‖ node ID)`, [`Protocol.md`](../Protocol.md) §10.3); 64 fit one
answer. Searcher checks `sources` as for `SOURCE`, drops an ad whose signature fails under its
key, whose `host` doesn't hash to the target, or whose signer's node ID isn't its source's.

- Proxy publishes per hoster switched on; `expires` ≤ 24 h *(initial)*. Republishes after each
  budget day starts; drops it (lets it expire) when the hoster is switched off or the budget is
  spent.
- Buyer looks up the link's host, ranks by `floor`, `quota`, `resumable`, own history; asks
  connected peers with `PROXY` too. Record values are claims; the `FileStatus` counts. Ads of
  many node IDs may be one operator: §7 cross-check picks proxies of different sites.

---

## 10. Protecting the proxy

### 10.1 The store

The proxy never opens what it fetches. Pieces go to a **blob store**, not to the user's
download or shared folders:

- One file per (link id, size), named by the link id in hex, no extension, in a folder of its
  own.
- **Encrypted at rest**: keystream = BLAKE3 XOF keyed by a random per-blob key kept in the
  proxy's state, never sent. Operating-system indexers, thumbnail and preview handlers, media
  scanners and virus scanners see noise: nothing parses a hostile file, nothing quarantines it
  mid-serve.
- Never unpacked ([`hoster.md`](hoster.md) §6), previewed, executed, listed as an ordinary
  shared file or published under its name. Served by decrypting on read.

**Cache.** The store is a cache: a finished download is **not** deleted.

- Size cap, user setting (initial 50 GiB); 0 = no cache: a blob is deleted once no download
  pins it.
- **Eviction least recently used**, whole blobs: last use = fetched from the hoster, served to a
  buyer, or served to an ed3k downloader (below). Evicted at the cap, never a **pinned** blob:
  one with pieces within `keep` of a buyer's last paid piece (§8). Pinned blobs alone at the cap
  → new links refused (`REFUSED{BUSY}`) until one unpins.
- **Cache hit**: a link whose blob is whole and has a root → `READY`, served with no hoster
  traffic, not counted in `sold` (§3). Partial blob → its pieces in `have` (§5); only missing
  ones fetched.
- **Seeding.** A whole blob whose root the proxy computed from its own fetch is shared as an
  ordinary ed3k source under that root: `SOURCE` record, normal upload queue and rules,
  bytes decrypted on read. User setting, initial on. The link stays held back unless a buyer set
  `ProxyAsk.share` (§6.3); the root is published. Partial or rootless blobs go only to proxy
  buyers of that link (§6.3 "Rootless pieces").
- `CHANGED` (§8) drops the blob, seeded or not.
- **Client view.** A client MAY show the store in a view of its own (e.g. a node of its
  shared-files tree): name as the hoster claims it, size, host, have, last use, pinned, seeded.
  Actions: remove, seeding on/off, export a decrypted copy to a folder the user picks (user act;
  then an ordinary download, with the client's usual warnings and filters). No preview, open
  in place or thumbnail from the store.

### 10.2 What a filter is for

An extension or name filter doesn't protect the proxy's machine: the proxy never runs the file
(§10.1), and the name is the hoster's claim. Filters serve the proxy's **liability and account**:

- **Hoster allow-list:** proxying is per hoster, switched on by the user (§2).
- **Size cap** per file, local.
- **Filter lists** ([`filter-list.md`](filter-list.md)) on name and link: `REFUSED{FILTERED}`.
- Optional name-pattern deny list, local; none by default.

### 10.3 Risks not technical

- **Hoster terms:** resale of premium traffic forbidden almost everywhere; heavy volume can get
  the account banned. Budget (§3) and stream limits keep the pattern close to one user's.
- **The proxy fetches what the buyer picks.** Hoster logs show the proxy's account and address
  fetching that link. Mitigation: §10.2, and the proxy can see each link before fetching it
  (local log). A client SHOULD say this where the setting is.
- **Seeding** (§10.1) makes the proxy an ordinary source of cached files, under its node ID and
  independent of any buyer: same liability as any shared file. A client SHOULD say so where the
  setting is.
- The resolver runs apart from the node ([`hoster.md`](hoster.md) §3).

---

## 11. What a modified client can do

| Who | Does | Gains | Bound |
|---|---|---|---|
| Proxy | sends garbage, rootless | payment for pieces; no mint (`kib` waits for a root, §6.2) | commitments + §7 sample + §6.3 at end; single proxy w/o checksum: whole file (cap §6.3) |
| Proxy | many node IDs filling the ads of a host | all buyers, collusion on samples | per-address and per-site limits (§9); samples from other sites (§9) |
| Proxy | sends other than committed | one piece | block check against commitment (§6.2) |
| Proxy | claims high `quota` in record | buyers come | `FileStatus` counts; buyer loses nothing |
| Proxy | `PAUSED` early | nothing | buyer goes to another proxy |
| Buyer | stops paying | one piece of hoster traffic | paid + 1 ahead (§5) |
| Buyer | many proxy requests, no bid | proxy load, Checks on the proxy's account | no Check before an eligible bid with `proof`, Checks per node rate-limited (§4); no turn without bid ≥ `floor` (§2); hold before fetch (§1) |
| Buyer | switches a cheap turn to a proxy request | proxy fetch at another file's price | switch ends the turn (§2) |
| Buyer | fake samples / false evidence | nothing | evidence is signed by the proxy; only real `cv` mismatches count |

---

## 12. What others learn

- Proxy learns link, buyer's node and credit address, what it paid. Buyer hiding behind a path
  ([`hops.md`](hops.md)) stays hidden, paying with its anonymous credit address
  ([`credit.md`](credit.md) §9.1); proxy fetches openly.
- **The buyer's link** stays with the proxy by default (§6.3); with `ProxyAsk.share` set, the
  proxy publishes it once it holds the file: Kad and its downloaders learn link and root, tied
  to the proxy's node ID.
- Kad learns which nodes proxy which hosts, at what floor, at which address; with seeding
  (§10.1), which roots the proxy holds.
- Ledger sees an ordinary priority payment.
- Hoster sees the proxy's account, not the buyer.

---

## 13. Open points

- **Evidence is local.** No shared reputation or stake for proxies; a stake slash on a fraud
  proof would need the ledger to verify a hoster's bytes (zkTLS), out of scope.
- **Two colluding proxies** pass the cross-check on false pieces; only a checksum or root at
  the end finds them.
- **Sample rate** 1/64 not modelled against a cheating share.
- **Link held back** is the default (§6.3) but can't be enforced: a modified proxy may publish
  it anyway.
- **Price** of a proxy turn vs normal priority: market via [`credit.md`](credit.md) §5.2, floor
  per hoster (§2); not tested.
- **Late `kib`** (§6.2) is lost when verification comes after `keep`; whether 7 days suffice
  for slow multi-day downloads not tested.
- **Cache size** 50 GiB and LRU not modelled against a proxy's hit rate.
- **Barter** (two premium holders fetching for each other w/o credits): dropped; credits cover it.
