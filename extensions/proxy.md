# Extension: fetching hoster links for others (`proxy`)

**Status:** draft 0.3 (2026-11-29). Both sides and the `PROXY` record implemented (packmule + eMuleQt, 2026-11-29), tested on loopback with a stand-in ledger; holds and settlement also against the real contract on a local test chain. Optional in wire version 1.
**Extends:** [`hoster.md`](hoster.md) §3 and §4, [`credit.md`](credit.md) §3.2 and §5 (§5.3 exception, §2), [`alias.md`](alias.md) §5, [`Protocol.md`](../Protocol.md) §10 and §12. § = this document unless a document is named.
**Capability:** bit 23, `PROXY`. No message types. One field each in `FileRequest`, `FileStatus`, `Record`, `Store`, `KadAnswer`; record kind 17 `PROXY`.
**Needs:** `CREDIT` and `LINKS` on both sides.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Hoster proxy*.
**Required of every `ROUTER`:** storing, checking and returning record kind `PROXY` with `Store.proxy` and `KadAnswer.proxies` (§9), whether or not it sets the bit. The rest is optional.

A node with a premium account at a file hoster sells fetches from it: it fetches a link for a
buyer and sends the bytes over the file stream, paid in credits per piece. Login never leaves
the proxy ([`hoster.md`](hoster.md) §3); buyer receives bytes only. A relay, not a shared login:
a login handed out can't be taken back, is used from many addresses, and gets the account banned.

- **Payment** = priority turn of [`credit.md`](credit.md) §5: hold, one piece ahead, `due`,
  late-payment rule. Loss of either side ≤ one piece when the file has a root, a hoster
  checksum or a second proxy to compare with; a single rootless proxy w/o checksum: whole file
  (§6.3).
- **Credits minted only for verified bytes**: `kib` waits for an independent root, never one
  from the proxies themselves (§6.2, §6.3).
- **Proxy fetches only what is paid**, plus one piece ahead, two for a non-resumable link (§5);
  a non-resumable fetch whose turn ended early may be finished for the cache (§8).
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
- `PROXY` bit = speaks this extension; set while ≥ 1 hoster is switched on for proxying. Bit
  is fixed for the session (`caps` in `Hello` only, [`Protocol.md`](../Protocol.md) §2);
  selling state comes via ad (§9) and `ProxyState` (`PAUSED`, `quota`).
- A proxy turn is a priority turn: needs a bid ≥ `floor` ([`credit.md`](credit.md) §5.2). No
  free proxy turns. Proxy turns run **inside** the two-thirds lane of
  [`credit.md`](credit.md) §5.1 and §5.3 like any priority turn.
- **Floor per hoster.** On a `proxy` stream `CreditOffer.floor` = the floor of that hoster's
  `ProxyAd` (§9). An entry is eligible only with `max_price` ≥ its own stream's floor; eligible
  entries of all files and hosters are then ranked by `max_price` as in
  [`credit.md`](credit.md) §5.2. In its `price` formula `floor` = the winning entry's stream
  floor; `clearing` per stream = `max(stream floor, highest waiting eligible bid + tick)`, the
  stream floor alone when no eligible bid waits, so a lower-floor bidder
  never pushes a hoster stream's `clearing` below its floor.
- **One queue entry.** A `proxy` request is a file switch of [`Protocol.md`](../Protocol.md)
  §12.5: it replaces the buyer's request in its one entry at that node, position kept.
  **Exception to §12.5 and [`credit.md`](credit.md) §4.1:** a switch to or from a `proxy`
  `FileRequest` inside a turn ends the turn (`FileStatus` with `rank` ≥ 1); the bid stays with
  the entry but is held to the new stream's floor, and the next turn is a new priority turn.
  Unused payment carries per [`credit.md`](credit.md) §3.2. So no slot or `price` won for one
  file carries to a proxy fetch, or back.
- **Cache hit:** on a `proxy` stream still a proxy turn: bid, `proof` and Check as §4 (Check
  costs no traffic, catches a link gone or replaced, §8); then `READY`, served from the store
  with no hoster traffic (§10.1). A downloader asking under the root, without `proxy`, gets the
  seeded file under normal rules (§10.1 "Seeding").
- **Non-resumable hoster: one unbroken turn.** A proxy turn on a stream with `resumable` =
  false runs until the file is sent: **exception to [`credit.md`](credit.md) §5.3** (no bid
  ends it) and to the 1 h cap of [`credit.md`](credit.md) §5.1 and
  [`Protocol.md`](../Protocol.md) §12.5. Still paid piece by piece; late payment or no
  outstanding range ends it as any turn (§8). **Too slow:** buyer takes < 4 MiB in 5 min
  *(initial)* → proxy ends it like a late payment. Only time counts in which paid, fetched bytes
  wait for the buyer: not waiting for hoster, payment or hold, nor the proxy's own upload limit. I.e. any time
  queued bytes don't go out and no upload grant is awaited; a slow line counts as a slow reader. Proxy may refuse such files above a max size of
  its choice (initial 8 GiB) → `REFUSED{TOO_LARGE}`; at most 1 *(initial)* such link reserved
  at a time (§3, queued entries included), further → `REFUSED{BUSY}` unless it displaces a queued
  one (§3). Only while fetched from
  the hoster: a whole blob from the store is sent with `resumable` = true, an ordinary proxy
  turn, no reserve (§10.1).

---

## 3. Daily budget

Per hoster (per `canonical` host of [`hoster.md`](hoster.md) §4, a resolver's aliases of one
hoster as one), per **budget day**:

```
sell_max   = share × trafficMax                    share: user setting per hoster, initial 50 %
sell_today = min(sell_max − sold, trafficLeft − fetched − reserve) − promised
```

| Term | Meaning |
|---|---|
| `trafficMax`, `trafficLeft` | as the resolver reads them from the account, at each fetch start and at least every 10 min while fetching |
| `reserve` | bytes the user keeps for own downloads; user setting, initial 0 |
| `sold` | hoster bytes fetched for buyers this budget day: paid, prefetched, refetched, failed. Counted as fetched, not as sold |
| `fetched` | hoster bytes fetched, for buyers or the user, since `trafficLeft` was read |
| `promised` | hoster bytes promised and not fetched yet: reserves of non-resumable links, and pieces (other links) in an open `due` or paid and not held. Kept across a budget-day change |
| budget day | from one hoster refill to the next, when the resolver knows it; else local midnight to midnight |
| unlimited or unknown `trafficMax` | `sell_max` = fallback cap, user setting per hoster, bytes per budget day, initial 40 GiB |

- **Non-resumable: reserve at accept.** Accept = the `FileStatus` ending `CHECKING` (§4).
  Proxy accepts a non-resumable link only when its remaining size fits `sell_today`, and then
  reserves it: counted in `promised` at once, held while the entry waits queued, its unfetched rest released
  when the entry leaves or the fetch ends early. So concurrent buyers can't spend it
  mid-file.
- **A queued reserve can be lost**, only until its turn starts: entry → `REFUSED{BUSY}`, reserve released, when
  (a) it is no longer eligible ([`credit.md`](credit.md) §5.2), or (b) an eligible entry (hold
  included) with higher `max_price` asks a non-resumable link, the same or another: that one is
  accepted in its place, if its size then fits. Equal bid displaces nothing. The displacing entry withdrawing,
  lowering below the displaced bid, or leaving before its turn's first payment = a void bid ([`credit.md`](credit.md) §5.2), counted when the entry ends (30 min after a lost
  connection) or at a switch; never when the proxy ends it, nor twice with a void turn of the same entry. For (a): hold too low
  after a raised bid or a settlement → 5 min *(initial)* to raise it. A ledger read that aged out
  isn't ineligibility by itself (RPC down), but ends the reserve 2 h before the `until` last read.
- `sell_today` ≤ 0 (or smaller than the next unpaid piece's size, e.g. `0 < sell_today < 4 MiB`
  for a full piece) → proxy fetches for buyers only what is promised already (a reserved turn runs
  on), else answers `PAUSED` with `resume_at` = next budget day (§8). A proxy MUST NOT put in `due`
  a piece it can't fetch within `sell_today`: buyer never prepays a piece the budget won't cover.
  `promised` counts pieces from the `due` on (released if
  the `due` lapses unpaid or the entry leaves), so two `due`s never promise the same bytes. Room missing **only** because of
  other streams' open `due`s: proxy waits with its `due`, or keeps the entry queued; they are paid
  or lapse within the 30 s of [`credit.md`](credit.md) §5.2. `PAUSED` only if it is missing then too.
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
  string link = 1;            // the hoster link, ≤ 1,024 B (hoster.md §1), w/o the buyer's login or session data (§12); first FileRequest of the stream only
  optional uint64 size = 2;   // size the buyer expects; absent = unknown
  bool   rooted = 3;          // buyer verifies under FileRequest.root, which is the file's root, not the link id
  bool   share = 4;           // proxy may publish the link once it holds the file (§6.3); default: held back
}

message ProxyState {
  State  state = 1;
  Reason reason = 2;          // REFUSED only
  uint64 quota = 3;           // §3, bytes; hint
  bool   resumable = 4;       // hoster resumes at an offset (§8)
  uint64 resume_at = 5;       // PAUSED: unix seconds when budget returns; REFUSED{BUSY}, {FETCH_FAILED}: when room is expected, 0 = unknown; else 0
  repeated PieceCommit commits = 6;  // §6.2; at most 64 per FileStatus; only for pieces not yet committed on this stream
  bytes  root = 7;            // 32 B; once the proxy holds the whole file and knows its root
  uint32 keep = 8;            // days the proxy keeps commitments and the uncovered-bytes counter after the buyer's last paid piece (§6.2, §8); not the pieces: those stay as the cache allows (§10.1)
  string checksum = 9;        // hoster's checksum from Check, "md5:", "sha1:" or "sha256:" + lower-case hex; a claim; empty = none

  enum State { STATE_NONE = 0; CHECKING = 1; FETCHING = 2; READY = 3; PAUSED = 4; REFUSED = 5; CHANGED = 6; }
  enum Reason { REASON_NONE = 0; NO_ACCOUNT = 1; NO_RESOLVER = 2; GONE = 3; TOO_LARGE = 4; FILTERED = 5; NOT_RESUMABLE = 6; BUSY = 7; LIMIT = 8; FETCH_FAILED = 9; SIZE = 10; }
}

message PieceCommit {
  uint32 index = 1;           // piece number, offset = index × 4 MiB
  bytes  cv = 2;              // 32 B, BLAKE3 chaining value of the piece (§6.2)
  bytes  blocks = 3;          // n × 32 B, chaining values of its blocks, n = blocks in the piece (16, the last piece fewer)
  repeated Signature sigs = 4;  // by the proxy's node key (§6.2; Protocol.md §10.7)
  uint32 day = 5;             // day the piece was fetched from the hoster, Unix time / 86,400 (§6.2)
}
```

- `FileRequest.root` in the stream's first request = file's root when `rooted` = true
  (conditions: §6.1), else the link id, also when the buyer knows a root but not its block hashes. Proxy MUST NOT take a link id root as a file it holds.
  `root` = link id without `proxy` field → `Error{NOT_FOUND}`, as for any unknown root.
- Proxy computes the link id from `ProxyAsk.link` itself; commitments name only that one.
  `rooted` = false and `root` ≠ it → `Error{MALFORMED}`. Link invalid per
  [`hoster.md`](hoster.md) §4 (above 1,024 B, failing `canonical`) → `Error{MALFORMED}`.
- **Late receipt only:** first `FileRequest` with `root` = link id, `credit` with `payer`,
  `brief`, and `proxy` with empty `link` (not invalid here; `root` must be a link id the proxy
  fetched for this `payer` on a stream of this node ID, else `Error{NOT_FOUND}`: `payer` is unsigned, so anyone could else ask what an address bought). Proxy rate-limits late-receipt streams to at most 6 per node ID per minute *(initial)* (`Error{BUSY}` beyond). Proxy answers a `FileStatus` with `credit` (`payee`, `last`) and `rank` = 1 (no meaning here),
  no `proxy`, `size` or `have`; takes the `Receipt` (§6.2), answers a further `FileStatus` whose
  `credit.last` = the receipt it now holds for that `day` (not covering the sent one → dropped); touches no
  queue entry, asks no Check; then the buyer closes. Not a file stream of the entry: replaces and closes none, no
  switch (§2), also inside a turn. **Until answered the buyer signs no other receipt to that holder** (a turn's `due` waits, within its 30 s):
  one on top of a dropped one fails too, and so its payment. **Dropped** → buyer takes those bytes off its `kib` for that `day` again:
  a `kib` too high fails every later receipt. No answer in time → it closes, and before any other receipt reads the next `credit.last`
  (new stream). **Answer lost** → buyer sends the same signed
  receipt again (counters are cumulative, nothing counts twice), unless the first `FileStatus.credit.last`
  covers it: same `day`, `kib` and `spent` not lower (`last` of another day shows nothing); past its accepted days a new-dated one for the same bytes, only if no bytes not in a receipt were
  delivered since (the uncovered-bytes counter then drops it if the first was taken), else it forgoes them. MUST NOT add the bytes to its counters again.
- First `FileStatus` of a `proxy` stream (late receipt apart) carries `proxy`, `rank`, `recheck`,
  `credit`. A `proxy` stream whose first `FileRequest` lacks `credit` (or has an empty `payer`) is
  refused immediately with `Error{MALFORMED}` (never held in `CHECKING`).
  **Exception to [`Protocol.md`](../Protocol.md) §12.1:** while `CHECKING` it carries no
  `size` and no `have`; they come once, in the `FileStatus` ending `CHECKING`. `size`: from
  resolver Check (`size == 0` → `REFUSED{GONE}`); `have` = pieces the proxy holds of this link;
  `name` as the hoster tells it, a claim. No `BlockRequest` before `size`; no slot granted before
  it either. `have` sent explicitly, all bits set to 0 when the proxy holds nothing (an empty one
  means whole file).
- **Check only for a bidder.** Proxy asks its resolver to Check only after a receipt with
  verifying `proof` ([`credit.md`](credit.md) §4.2) arrived on this queue entry, from an
  eligible bid (§2). Before that: `CHECKING`, nothing asked of the hoster. At most 10 Checks per
  buyer node ID and 10 per `payer` credit address per hour *(initial)*, plus a global cap of 60
  Checks per hoster per minute *(initial)* across all buyers; beyond → `REFUSED{LIMIT}`. Link
  checks of [`hoster.md`](hoster.md) §3 (those of [`http-source.md`](http-source.md) §5) apply to
  `ProxyAsk.link` before Check; furthermore, `ProxyAsk.link` MUST carry no userinfo and MUST use
  `http` or `https` with that scheme's default port (80, 443), preventing port-colliding URLs from
  evicting the `(link_id, size)` cache. Many hosters still hand out `http` links; the resolver
  fetches through the hoster's own login flow, so the link's scheme carries no account
  credentials. Any URL failing these checks →
  `REFUSED{FILTERED}` (or `Error{MALFORMED}` for invalid syntax); host not resolving →
  `REFUSED{NO_RESOLVER}`. A resolver used for proxying MUST enforce `http-source.md` §5 connect-IP
  and redirect checks on every request it makes (a resolver unable to do so MUST NOT be used for
  proxying). A link whose host (per `canonical`, [`hoster.md`](hoster.md) §4) isn't a hoster
  switched on for proxying → `REFUSED{NO_ACCOUNT}`. Check ends within 60 s *(initial)*, else
  `REFUSED{NO_RESOLVER}`.
- `recheck` per [`Protocol.md`](../Protocol.md) §12.5.
- **State transitions and snapshots.** End of `CHECKING`, `state` changes and `commits` go in a
  further `FileStatus`, also while queued: an added case of [`Protocol.md`](../Protocol.md) §12.5
  "While connected". Because `ProxyState` fields are non-`optional` proto3 fields, every
  `FileStatus` carrying `proxy` MUST populate the full current `ProxyState` snapshot (`state`,
  `quota`, `resumable`, `resume_at`, `keep`, `root`, `checksum`, plus any newly issued `commits`)
  so receivers never read omitted fields as zeroed defaults. `state` transitions from `CHECKING`:
  to `READY` when the proxy already holds the complete blob in its cache, to `FETCHING` when the
  proxy holds only part or none and will fetch missing pieces from the hoster (and stays `FETCHING`
  while fetching until `READY` once complete, or `PAUSED` / `REFUSED` / `CHANGED`), or directly to
  `PAUSED` / `REFUSED` / `CHANGED`. Each commit at most once per stream, at most 64 per
  `FileStatus` *(initial)*. On a new stream proxy sends commits only for pieces it sends on it;
  buyer keeps the earlier ones (§8).
- `ProxyAsk.size` ≠ resolver's size → `REFUSED{SIZE}`, that `FileStatus` carrying the real `size`; before any reserve,
  displacement or slot, so no void bid. Two sizes, two files ([`Protocol.md`](../Protocol.md) §12.1): a buyer wanting that one asks anew
  with its size. `have` with pieces of this proxy: `CHANGED` instead, on that stream alone and dropping nothing from the store
  (the size is the buyer's claim, not the hoster's as in §8). Any other reason that fits goes before `SIZE`.
- `REFUSED` ends the stream with the `FileStatus`. Reasons: `NO_ACCOUNT` above; `NO_RESOLVER`
  no resolver for the hoster, link host not resolving, or Check over time; `GONE` hoster says file gone; `TOO_LARGE`
  above the proxy's max size (§2 non-resumable max included); `NOT_RESUMABLE` not resumable and
  not fitting `sell_today` (§3, §8); `FILTERED` by the proxy's filter or the link checks
  (§10.2); `BUSY` no proxy turn free and none queued, store full of pinned blobs (§10.1), or a
  non-resumable link already reserved, or this entry's reserve lost (§2, §3), `resume_at` a hint; `LIMIT` over the Check rate;
  `FETCH_FAILED` fetch from the hoster failed for good (§5), `resume_at` a hint; `SIZE` above.
- **Queue entry after the end.** `REFUSED`, `CHANGED` and `PAUSED` each end the stream with that
  `FileStatus` and remove the entry, bid with it. `PAUSED` carries `recheck` = `resume_at` − now
  within the bounds of [`Protocol.md`](../Protocol.md) §12.5, but with no entry it schedules
  nothing: buyer comes back with a new one at or after `resume_at`, which wins (§8).

---

## 5. Fetching

- **Pieces, aligned.** A proxy turn serves whole pieces. Payment per tranche of
  [`credit.md`](credit.md) §3.2 with tranche = piece: turn starts at a piece boundary,
  `BlockRequest` ranges inside paid pieces. Own rule here (credit.md counts bytes, not pieces):
  a range in a piece not yet paid is held, counting among the 16 outstanding, until the whole
  piece is paid. **Part of a piece:** buyer SHOULD ask whole pieces. A piece is charged whole once
  a range of it is sent (hoster traffic was spent); next `due` advances once the full piece (or all
  blocks requested in it when the buyer requests beyond that piece) has been sent, so a streaming
  buyer requesting 2 blocks at a time (`Protocol.md` §12.6) is not billed prematurely; toward the
  buyer's bound it counts whole once every range asked in it verified. **Proxy** ending the turn
  before (higher bid, budget, hoster error) → unsent rest is unused payment (carry); **buyer**
  ending it (stream closed, file switch, connection lost, late payment, no outstanding range, too
  slow) → piece stays charged whole, no carry from it (a paid piece with nothing sent: carry either
  way); asking the piece in another turn charges it anew. `ahead` while the next piece is
  unknown: credit.md §3.2 as is, file bytes after the paid mark = bytes the `have` sent lacks, less
  those sent on the stream (`have` lists only this proxy's pieces, §7, so it may overcount); what a
  short piece leaves over counts toward the next `due`, ≤ one tranche. The last piece is one
  tranche of its own size, charged by its bytes ([`credit.md`](credit.md) §3.2).
- **Paid + 1 ahead.** Proxy opens the hoster at the first paid piece it doesn't hold yet,
  fetches it and at most one more. Loss on a vanishing buyer ≤ one piece of hoster traffic.
  **Except non-resumable:** proxy MAY fetch at most 2 *(initial)* pieces ahead of the paid piece at
  its own risk (buffering briefly while payment or hold renewal settles, without risking the entire
  file's hoster quota on a vanishing buyer). Pieces ahead are committed and sent only once paid.
- **Ranges wait for the fetch.** **Exception to [`Protocol.md`](../Protocol.md) §12.2:** on a
  `proxy` stream a range in a paid piece not in `have` is not answered with `have`; it stays
  outstanding until the piece is fetched and committed, then is sent. A piece the proxy can't
  fetch: tried ≤ 3 times *(initial)*, within 2 min, traffic counted in `sold`; a non-resumable stream that broke isn't tried again. Waiting
  for a free hoster stream (§3) is no try, ≤ 5 min *(initial)*; a hoster's "wait n" not naming used-up traffic ends the tries. Then
  `REFUSED{FETCH_FAILED}` (file gone: `GONE`; `trafficLeft` used up: `PAUSED`): turn ended by the proxy, ranges void, unserved paid piece = carry. Buyer SHOULD
  ask that piece elsewhere, and this proxy at `resume_at`, else after 10 min *(initial)*.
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

`rooted` = true ONLY when **both** hold: (a) the root is one the user started from or an
independent root (§6.3), **and** (b) the buyer currently holds verified block hashes
(`Protocol.md` §12.4 or `http-source.md` §3.1) for the pieces it will request on this stream.
Otherwise — including when starting from an `ed3k:file?b3=<root>&sz=<size>&hl=<link>` link with no
online ed3k hash source (nor `wh=` hash URL), when a root is only claimed by an `ALIAS` record, or
when hash sources go offline mid-download — the buyer MUST set `rooted` = false so the proxy sends
piece commitments (§6.2) and payment does not deadlock after piece 0.

`rooted` = true: per block under the root, using the verified block hashes. A failing block → stop
paying, drop proxy. Commitments optional; proxy MAY send them anyway. Receipts count `kib` per
verified block as usual ([`credit.md`](credit.md) §3).

### 6.2 No root: piece commitments

BLAKE3 gives every aligned 2ᵏ-chunk range a chaining value ([`Protocol.md`](../Protocol.md) §7.2),
so a piece's `cv` is a node of the file's tree whatever the file's root turns out to be.

```
signed = "ed3k v1 proxy commit" ‖ link id(32) ‖ size(8) ‖ index(4) ‖ day(4) ‖ cv(32)        sizes in bytes, big-endian
```

- `cv` = chaining value of the piece as non-root node; for a file of one piece or less it is
  the root itself (root flag set). `blocks` = its 16 block chaining values (fewer for the
  last piece); for a file of one block or less `blocks` = `cv`: the one block's value,
  finalised as root.
- `day` = day the proxy fetched the piece from the hoster. A piece taken from the store keeps
  its fetch day.
- Buyer checks: `sigs` valid under the stream's node key (`Protocol.md` §10.7; `sigs` ≤ 1 KiB); `index` < pieces of `size`; `blocks` =
  32 B × blocks in that piece; `blocks` combine to `cv` (BLAKE3 parent nodes); `day` of a piece
  fetched for this turn = buyer's today ±1 (store pieces, i.e. in `have` at the end of `CHECKING`: ≤ today + 1); each received block
  against its value in `blocks`. A duplicate `PieceCommit` for an already-committed `index` with
  identical `cv` is ignored; a differing `cv` for the same `index` or any other failure → proxy
  sent other than it committed, or a bad commitment → stop paying, drop proxy.
- So a commitment binds the proxy to bytes before the buyer pays the next piece. It does **not**
  show the bytes are the hoster's. That needs §6.3 or §7.
- **Receipts: `spent` per piece, `kib` = 0** for blocks checked only against a commitment: a
  commitment is not verification ([`credit.md`](credit.md) §3), and a mint can't be undone.
  **Bound:** on a `proxy` stream, bytes block-checked against a commitment count toward the
  downloader's bound of [`credit.md`](credit.md) §3.2, not toward `kib`; else payment stalls
  after one piece.
  Once the buyer has an **independent root** (§6.3) and its pieces verify under it, it signs a
  **late receipt**: `kib` raised by the verified bytes of pieces got from that proxy, `spent` = buyer's `spent` counter for
  that `day` at this holder, dated its day of verification. Holder accepts it as any receipt: `day` today,
  yesterday or tomorrow by its clock, `kib` growth within its uncovered-bytes counter for this
  issuer, which counts over all days and links ([`credit.md`](credit.md) §4.2). Buyer MAY spread
  it over several days within `keep`: each receipt ≤ 50 GiB, and the pair limit of 10 GiB counts per week
  ([`credit.md`](credit.md) §6.3). Proxy keeps that counter
  `keep` days (§8) after the buyer's last paid piece; a later verification mints nothing.
  Buyer SHOULD send the late receipt to the proxy on a late-receipt-only stream (§4) first so the
  proxy's cumulative `kib` counter stays synchronised before any further receipts that day; if the
  proxy is unreachable, the buyer MAY settle it via [`credit.md`](credit.md) §4.3 instead (and a
  proxy encountering an unexpected `kib` jump checks on-chain `settled()` before dropping a
  subsequent receipt). A rootless download never verified mints nothing; agreement of proxies never
  triggers a late receipt.
- Buyer keeps all commitments of a download (§8: across days and proxies).

### 6.3 At completion

Buyer computes the root from the pieces (= from the `cv`s). Then, as available:

| Check | Outcome |
|---|---|
| hoster checksum from the buyer's **own** resolver Check: MD5, SHA-1, SHA-2 or another hash ≥ 128 bits (**CRCs don't count**: garbage can be made to fit one; a CRC mismatch still drops the file) | match → file *checked* ([`hoster.md`](hoster.md) §4.1); computed root is an **independent root** |
| `ALIAS SAME` for the link id by a publisher not a proxy of this download, block hashes from a source at another site ([`ip-diversity.md`](ip-diversity.md) §1) than every proxy of it, **and** either ≥ 3 *(initial)* publisher sites (`KadAnswer.sites`, merged as [`alias.md`](alias.md) §3) or ≥ 1 piece the buyer fetched itself from the link, picked at random after the proxies committed theirs, fitting the root | same root → **independent root**; w/o sites or own piece: confidence only; other root → §7 cross-check, or fetch one piece from the link itself |
| `ProxyState.checksum` of two proxies at different sites agreeing, or `ProxyState.root` of another proxy at another site holding the whole file | agreement of proxies: confidence only. Not an independent root: no late receipt (§6.2), rootless rule stays |

**Independent root** = from the buyer's own resolver checksum or an independent `ALIAS SAME`
as above; never from a proxy of this download, its `root`, its seeding or hashes it serves.
Only an independent root lifts the rootless rule (below) and triggers a late receipt (§6.2).

Mismatch → **evidence**: signed commitments of the piece(s) that differ. Anyone fetching that
range from the link checks it. Counts only against a fetch on `day` or `day` + 1 (clock skew),
or a hoster checksum; against a later fetch inconclusive (hoster may have replaced the file,
§8). The buyer's `day` check (§6.2) bounds back-dating to one day, except for store pieces (the proxy's claim).
That limits evidence shown to **others**. For the buyer itself its own fetch ≤ 24 h *(initial)* after it got the piece
decides whatever `day` says: differs → proxy dropped, unless it sent `CHANGED`: its own Check on that stream (§4) would
have told a replaced file by size or checksum. `CHANGED` excuses nothing when the buyer's own Checks (§7.1 types, no CRC), at the start and after it,
tell one size and one checksum: the file wasn't replaced.
Consequence is local (proxy dropped, never asked again); the ledger knows no proxy, slashes
nothing.

**Single proxy, no independent root:** nothing to compare against. Buyer's risk = the
whole paid file. Client SHOULD cap the size of such a download (initial 8 GiB, user setting,
0 = no limit)
and prefer §7 with a second proxy for one sample.

**Publishing the link.** Buyer publishes `ALIAS SAME` for the link only after a whole-file hoster
checksum match (no CRC; from its own resolver, [`hoster.md`](hoster.md) §4 "Publisher") or, once the file **already has** an
independent root (above), its own fetch of ≥ 1 block from the link, picked at random after that and verified under
that root ([`hoster.md`](hoster.md) §4 "Publisher", the exception there). The block doesn't make a root independent. Never on agreement of proxies or on
others' `ALIAS` records alone. Proxy holds back every link it fetched for a buyer
([`hoster.md`](hoster.md) §4.1 "Holding links back", for that link only): no `ALIAS`, no link
at its `SOURCE` record, none handed out, unless that buyer's `ProxyAsk.share` was set; then it
publishes per [`hoster.md`](hoster.md) §4 (it fetched the whole file from the link).

**Rootless pieces stay with the buyer.** Until its pieces verify under an independent root
(above, §6.4), a buyer MUST
NOT put rootless pieces in a `have` sent to anyone but proxies of this link, nor serve them, nor
publish a source record for them ([`alias.md`](alias.md) §5 rule 5 and its exception).

### 6.4 Root learnt later

A root found mid-download (an `ALIAS` record appears, a proxy reports `root`): buyer checks whether
it qualifies as an **independent root** under §6.3 (never from a proxy of this download, its
`root`, its seeding, or hashes served only by a proxy's site; an `ALIAS SAME` needs ≥ 3 publisher
sites or an own fetched piece plus block hashes from another site than every proxy). Only when the
full §6.3 independent-root criteria hold AND verified block hashes match every held commitment's
`cv` does the buyer switch to §6.1 and mint `kib` (with a late receipt for earlier pieces). A
mismatch means the committing proxy lied or the record is false (§6.3 table decides). Any other
mid-download root (proxy-reported or < 3 sites without an own piece) is a hint only: no switch to
§6.1, no late receipt, rootless rule stays.

---

## 7. Several proxies

A file larger than one proxy's day, or faster: buyer splits it.

- **Same link, same size**, or mirrors (§7.1). Proxies reporting different `size` serve different files; not mixed.
- Buyer gives each proxy its own pieces (one queue entry per proxy, its own payment, its own
  commitments). Assignment local; for streaming the next pieces in play order go to the
  fastest proxy.
- **Only resumable proxies** are split across or sampled: a non-resumable one would fetch
  unpaid pieces from 0 to reach an offset (§5). A file at non-resumable proxies only: whole,
  from one proxy, in one day (§8); no cross-check.
- **Cross-check.** For each proxy, buyer also requests a random sample of that proxy's pieces
  from another one, at another site ([`ip-diversity.md`](ip-diversity.md) §1): at least 1, initial 1 per 64 pieces, chosen after the first proxy committed
  them. **Own fetch first:** a buyer with a premium account of its own at that hoster and traffic left SHOULD
  fetch samples itself (one piece at its offset); counts as another site, and decides. Sample requests look like any other piece request; a proxy cannot tell them apart:
  the `have` a buyer sends a proxy lists only pieces got from that proxy, never those from
  others (§8 included).
  Same `cv` → that proxy's other pieces gain confidence; different → one of the two lies: a
  third source decides (third proxy, hoster checksum at the end, own fetch of that piece);
  liar dropped, all its pieces fetched again elsewhere, its commitments kept as evidence.
- A proxy corrupting a share *f* of its pieces escapes *s* samples with probability ≈ (1 − f)ˢ.
  One wholly false proxy is caught by the first sample. Two colluding proxies can agree on
  false pieces (not against own fetches); §6.3 at the end still catches them if a checksum or root exists.
- Sample cost: ~1.6 % extra plus ≥ 1 piece per proxy, paid as any piece.
- **Streaming without root:** buyer MAY play pieces as they arrive (block-checked against
  their commitment, not against the hoster). A client SHOULD mark such playback as unverified.
- A proxy in `PAUSED` (§8) hands its remaining pieces to the others; nothing to settle between
  proxies.

### 7.1 Mirrors: several links of one file

Buyer side only; a proxy sees one link, nothing on the wire changes. Links A and B, same `size`, count as mirrors while one
of these holds:

| Shown by | Condition |
|---|---|
| root | both deliver blocks verifying under one root, block hashes from an ed3k source (§6.1; a claimed root too: each block is checked under the same one). First piece of an untried link not fitting → no mirror, nobody blamed; `rooted` (for a root §6.1 allows it for) only after one fits |
| checksum | buyer's **own** resolver Checks of both, ≤ 24 h *(initial)* apart (time in which a link's Checks told the value; a re-Check telling it again extends it): same type (MD5, SHA-1, SHA-2, or another hash ≥ 128 bits; no CRC), same value. A checksum in neither or only one: not shown |
| Kad | `ALIAS SAME` records of both link ids ([`hoster.md`](hoster.md) §4) name one root, each from ≥ 3 *(initial)* publisher sites (`KadAnswer.sites`); block hashes not needed |

Not enough: name and size alone, `ProxyState.checksum`, `ProxyState.root`. Own Checks with
differing checksums of one type → not mirrors, whatever else agrees. A differing record counts only against pairing by Kad
(one false record mustn't undo a checksum).

- **A record always carries a root**: an honest publisher has the whole file before it publishes
  ([`hoster.md`](hoster.md) §4). But storing nodes can't check it, so a modified client can publish any root without downloading; and
  block hashes may be missing though the record is true (no source online, file deleted after use).
- **Kad alone is the weakest**: three Sybil sites make it. Client SHOULD prefer the others, and tell the user the file rests on it.
- **Per link stay:** commitments (link id signed), `have` (pieces of that link from that proxy), `CHANGED`, evidence, Check
  rate. A proxy serving both links: one at a time (one queue entry, §2).
- **Sample first:** of a link not yet compared, 1 piece also got from another mirror, before any more of it is bought;
  then §7 samples may come from any mirror, other site as there. `cv`s are compared across links; root computed from all pieces.
- **`cv` differs across links:** proxy lied, or no mirrors. A third source *per link* decides (own fetch, other proxy of that
  link). Both stand → not mirrors: buyer goes on with one link (with the judged root or checksum, else the one with more
  pieces), drops the other's pieces, blames nobody. No third source → the same, no evidence.
- **`CHANGED` on A:** A's link leaves the mirrors; its pieces stay if B's Check still gives the checksum both had, or they
  verify under the root; else dropped.
- **Pieces stand** when every proxy whose bytes are used had ≥ 1 piece another source of the **same** link sent too (own fetch, or
  a proxy at another site).
- **At completion** §6.3 with any link's own checksum; paired by Kad: computed root = that root, else the records are
  false or bytes wrong: Kad pairs none of this file any more, no proxy is dropped on the records' word, the file goes to the other checks of §6.3.
  Whole file wrong by a checksum: each link's pieces stand → not mirrors, else §6.3.
- **A checksum's own record** ([`hoster.md`](hoster.md) §4.1) names no link id: its sites prove nothing for a proxy download; a hint, an own piece decides.
- **Late receipt:** one per proxy, over its verified pieces of all mirrors; `root` = the mirror
  link id most recently fetched by that proxy for the buyer (within its `keep` window).
- **Publishing** per link, by §6.3: a link's `ALIAS SAME` needs that link's own checksum match or own fetched block.
- Non-resumable links: whole, from one proxy (§7).

---

## 8. Several days

One proxy, one file, budget for part of it:

- **Proxy runs out** (§3): finishes the paid piece, sends `PAUSED` with `resume_at`, ends the
  turn ([`Protocol.md`](../Protocol.md) §12.5). Its last `due` covers no piece beyond the
  budget (§3), so the buyer prepaid nothing it won't get today. Any other unused payment
  carries as in [`credit.md`](credit.md) §3.2: same day only.
- **Proxy keeps** lightweight accounting metadata (signed `cv` commitments and uncovered-bytes
  counters for late receipts, §6.2) for `keep` days after the buyer's last paid piece (initial 7,
  local), surviving restarts. The cached blob itself is stored sparsely under `(link id, size)` in
  the cache (§10.1) and is pinned only while actively served (not kept pinned indefinitely across
  renewed single-piece buys); once idle, the blob stays in cache until LRU eviction (§10.1), so
  evicting a large idle blob never blocks late receipts or new buyers.
- **Buyer keeps** its pieces, commitments, link and the proxy's node ID; comes back at or after
  `resume_at` with a new queue entry: `FileRequest` with same `proxy.link`, its `have` bitmap
  (pieces from this proxy only, §7). Hold and bid anew: a hold lasts 6 h
  ([`credit.md`](credit.md) §5.2).
- **Proxy resumes** the hoster: resolver re-logs in, re-Checks (size, checksum), re-resolves
  the link (download addresses expire), then `Open(link, offset)` at the piece directly before
  the first asked one if it holds and committed it, re-fetched and its `cv` compared (counted in
  `sold`; only with `sell_today` ≥ 2 pieces, else the one piece goes into it each day), then on; else at the asked piece, the re-Check alone telling a change. Never a piece
  further back: reaching it would fetch unpaid pieces (§5).
  New pieces get new commitments; earlier ones stay valid: they name piece index and fetch
  `day`, not session.
- **Resume needs a hoster that resumes.** Resolver tells per hoster/link whether it honours a
  start offset → `resumable`. Not resumable: one unbroken turn (§2), whole remaining size
  reserved from `sell_today` at accept (§3), else `REFUSED{NOT_RESUMABLE}`; buyer may take such
  a file only whole from one proxy in one turn. A turn ending early (late payment, buyer gone)
  ends the turn: proxy may finish the fetch (reserved, §3) and keep the whole blob for the cache
  (§10.1); a partial blob of a non-resumable link can't be continued, proxy drops it, unfetched
  reserve released; next try starts from piece 0 with a new reserve.
- **File changed at the hoster.** Proxy re-fetching a piece it already committed (resume
  check above, after a store loss, or a re-open overlapping) and getting another `cv`, or a
  re-Check giving another size or checksum → hoster replaced the file: proxy drops the store of
  that link and sends `CHANGED` on every stream that got commitments of it or whose `have` holds
  pieces of it; buyer stops: its earlier pieces belong to another file. A stream holding nothing
  of it gets `REFUSED{SIZE}` (§4) when the size is another than it was told; else new `have`, `checksum` in a `FileStatus` (as ending `CHECKING`, §4)
  and goes on. `CHANGED` found by another `cv`, without a Check: new size unknown, so such an
  entry is checked again (counts in the Check rate, §4), nothing sent until that ends.
- **Another proxy next day** is §7: commitments from day one stay the buyer's evidence; the new
  proxy fetches only the missing pieces.
- Day boundary inside a turn: as [`credit.md`](credit.md) §3.2 "A new day inside a turn".

---

## 9. Finding proxies: record `PROXY`

```
target = H("ed3k v1 proxy", canonical host)[0..16)        canonical host: steps 1–6 of hoster.md §4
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
  uint64 max_size = 3;        // bytes; 0 = no limit; ≤ cache cap when that isn't 0 (§10.1)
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

**Storing node checks**, missing `source` → `Error{MALFORMED}` (`Protocol.md` §10.3 step 3),
any other failure → `REJECTED`:

- `source` and `proxy` both present; `proxy.body` parses as a `Record` with `proxy` set and no
  other `Record` field from 2 on; `host` 1 to 253 bytes;
- `H("ed3k v1 proxy", host)[0..16)` = request's target;
- signature valid under the connection's key; `expires` later than now and ≤ 24 h + 1 h
  *(initial)* ahead; `Signed` ≤ 1 KiB ([`Protocol.md`](../Protocol.md) §10.7).

**Limits.** One record per publisher (node ID) and target; later `expires` is newer
(§10.7 there). ≤ 4 *(initial)* from one publisher host address and ≤ 8 *(initial)* from one site
per target, and ≤ 64 *(initial)* per host and ≤ 256 *(initial)* per site over all targets
([`ip-diversity.md`](ip-diversity.md) §1, §2.4), site as in [`Protocol.md`](../Protocol.md) §10.8;
further → `REJECTED`. An address exempt from site limits ([`ip-diversity.md`](ip-diversity.md)
§1) is a site of its own. ≤ 64 *(initial)* records per target. **Full target:** a record of a
publisher not held, from a site holding fewer records than the site holding most, replaces
a record of the site holding most (breaking site ties by lowest `H("ed3k v1 page", secret ‖ site)`,
evicting that site's oldest-stored record, tie → lower node ID), answered `STORED`; else `FULL`,
held ones renewed. So eight sites can't lock out the rest by renewing. Storing node deletes a
record at `expires`, the address with it.

**Search.** `KadAnswer.sources` + `proxies`, one ad per source, paged as `sources`
(`H("ed3k v1 page", secret ‖ node ID)`, [`Protocol.md`](../Protocol.md) §10.3); 64 fit one
answer. Searcher checks `sources` as for `SOURCE`, drops an ad whose signature fails under its
key (`KadAnswer.keys` by `Signed.key`, [`Protocol.md`](../Protocol.md) §10.7), whose `expires` is
at or before now − 1 h, whose `host` length is outside 1–253 bytes or doesn't hash to the target,
or whose signer's node ID isn't its source's.

- Proxy publishes per hoster switched on, one ad per host name its resolver accepts for that
  hoster (each its own target); `expires` ≤ 24 h *(initial)*. Republishes before `expires`
  (a budget day may be longer), after each budget day starts, and on own `Peer` change as
  `SOURCE` records do, with the same wait ([`Protocol.md`](../Protocol.md) §10.4 **Own address
  changed**), bumping `expires` by at least 1 s on mid-day updates so storing nodes do not answer
  `OLDER`; drops it (lets it expire) when the hoster is switched off or the budget is spent.
- Buyer looks up the link's host, ranks by `floor`, `quota`, `resumable`, own history. No
  asking of connected peers: premium per host is told only by the ad. Record values are claims; the `FileStatus` counts. Ads of
  many node IDs may be one operator: §7 cross-check picks proxies of different sites.

---

## 10. Protecting the proxy

### 10.1 The store

The proxy never opens what it fetches. Pieces go to a **blob store**, not to the user's
download or shared folders:

- One file per (link id, size), named by link id and size in hex (`<id>-<size>`), no
  extension, in a folder of its own.
- **Encrypted at rest**: keystream = BLAKE3 XOF keyed by a random per-blob key kept in the
  proxy's state, never sent. Operating-system indexers, thumbnail and preview handlers, media
  scanners and virus scanners see noise: nothing parses a hostile file, nothing quarantines it
  mid-serve.
- Never unpacked ([`hoster.md`](hoster.md) §6), previewed, executed, listed as an ordinary
  shared file or published under its name. Served by decrypting on read.

**Cache.** The store is a cache: a finished download is **not** deleted.

- Size cap, user setting (initial 50 GiB); 0 = no cache: a blob is deleted once no download
  pins it. Whatever the cap: free disk below a floor (local, initial 10 GiB) → new links
  `REFUSED{BUSY}`, so pinned blobs can't fill the disk. A file above a cap other than 0 never fits:
  `REFUSED{TOO_LARGE}`, nothing evicted for it; that cap in `ProxyAd.max_size` (§9).
- **Eviction least recently used**, whole blobs: last use = fetched from the hoster, served to a
  buyer, or served to an ed3k downloader (below). Blobs are stored as sparse files so partial
  fetches do not allocate full file size on disk. Only blobs currently being served on an active
  turn are pinned against eviction (preventing a buyer buying 1 piece every few days from pinning a
  50 GiB blob indefinitely); lightweight accounting metadata (`cv`s and uncovered-bytes counters,
  §8) is kept separately for `keep` days. Active pinned blobs alone at the cap → new links refused
  (`REFUSED{BUSY}`) until a turn finishes.
- **Cache hit**: a link whose blob is whole and has a root → after Check (§2, §4) `READY`, served
  with no hoster traffic, not counted in `sold` (§3). Partial blob → its pieces in `have` (§5); only missing
  ones fetched.
- **Seeding.** A whole blob whose root the proxy computed from its own fetch MAY be shared as an
  ordinary ed3k source under that root: `SOURCE` record, normal upload queue and rules,
  bytes decrypted on read. User setting, **initial on** (a whole blob is then an ordinary shared
  file, same liability as any share; §10.3). The link stays held back unless a buyer set `ProxyAsk.share` (§6.3); the root is
  published. Partial or rootless blobs go only to proxy buyers of that link (§6.3 "Rootless pieces").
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
- **Local deny lists:** operator-configured local policy on hoster link, file name, or verified
  root (e.g. a local `Subject.FILE` blocklist; user-followed shared lists of
  [`filter-list.md`](filter-list.md) do not cover links/names and do not automatically refuse
  uploads): `REFUSED{FILTERED}`.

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
| Proxy | sends garbage, rootless | payment for pieces; no mint (`kib` waits for an independent root, §6.2, §6.3) | commitments + §7 sample + §6.3 at end; single proxy w/o checksum: whole file (cap §6.3) |
| Proxy | seeds its garbage under its own root, reports it, serves its hashes | late `kib` | not an independent root (§6.3, §6.4): no late receipt |
| Proxy | Sybil proxies agree on checksum or root | late `kib`, "checked" garbage | agreement of proxies never mints or lifts the rootless rule (§6.3) |
| Proxy | second node publishes `ALIAS SAME` with the garbage's root and seeds it | late `kib`, "verified" garbage | ≥ 3 publisher sites or an own fetched piece (§6.3); three Sybil sites pass where nobody fetches a piece |
| Proxy | pads garbage to the hoster's CRC | late `kib`, false `ALIAS` | CRCs prove nothing (§6.3) |
| Anyone | false `ALIAS` pairs two links | a paid mix of two files | sample first (§7.1); checked at completion; Kad alone needs ≥ 3 sites per link |
| Proxy | back-dates `day` so evidence stays inconclusive | escapes evidence | buyer's `day` check (§6.2); store pieces: the buyer's own fetch decides for itself (§6.3), others aren't warned |
| Buyer | lowers its bid inside an unbroken turn | none | price and hold by the bid at grant ([`credit.md`](credit.md) §5.2) |
| Buyer | displaces a reserve, or takes a slot, and leaves unpaid | delay | void bids per node ID and `payer` ([`credit.md`](credit.md) §5.2) |
| Proxy | many node IDs filling the ads of a host | all buyers, collusion on samples | per-address and per-site limits, site rotation when full (§9); samples from other sites (§7) |
| Proxy | sends other than committed | one piece | block check against commitment (§6.2) |
| Proxy | claims high `quota` in record | buyers come | `FileStatus` counts; buyer loses nothing |
| Proxy | `PAUSED` early | nothing | buyer goes to another proxy |
| Buyer | asks with a wrong `size` to displace a reserve | nothing | `SIZE` before any reserve (§4) |
| Buyer | claims pieces under a wrong `size`, to have the store dropped | nothing | `CHANGED` on its stream alone (§4) |
| Proxy | sells garbage, then sends `CHANGED` | pieces paid so far | buyer's own Checks tell the file is the same: dropped (§6.3) |
| Buyer | stops paying | one piece of hoster traffic; non-resumable: two, more only if the proxy finishes the fetch for its cache (§8) | paid + 1 ahead, non-resumable + 2 (§5); a non-resumable blob fetched whole stays in the cache (§8) |
| Buyer | many proxy requests, no bid | proxy load, Checks on the proxy's account | no Check before an eligible bid with `proof`, Checks per node ID and per `payer` rate-limited (§4); no turn without bid ≥ `floor` (§2); hold before fetch ([`credit.md`](credit.md) §5.2) |
| Buyer | reads a non-resumable file slowly | holds lane slot and reserve | < 4 MiB in 5 min ends the turn (§2) |
| Buyer | asks a piece, closes after one block | hoster traffic for one block's price | piece charged whole (§5) |
| Buyer | leaves its `due` unpaid | budget promised | others wait ≤ 30 s, no `PAUSED` (§3) |
| Anyone | names another's `payer` in a late-receipt stream | which links it bought | node ID must match (§4) |
| Buyer | queues a non-resumable link at a bid that never wins | blocks the proxy's reserve | lost with eligibility, or to a higher bid (§3) |
| Buyer | never sends the late receipt | pays no mint to the proxy | none; costs the proxy only `kib`, payment already taken (§6.2) |
| Buyer | switches a cheap turn to a proxy request | proxy fetch at another file's price | switch ends the turn (§2) |
| Buyer | fake samples / false evidence | nothing | evidence is signed by the proxy; only real `cv` mismatches count |

---

## 12. What others learn

- Proxy learns link, buyer's node and credit address, what it paid. Buyer hiding behind a path
  ([`hops.md`](hops.md)) stays hidden, paying with its anonymous credit address
  ([`credit.md`](credit.md) §9.1); proxy fetches openly.
- **The buyer's link** stays with the proxy by default (§6.3); with `ProxyAsk.share` set, the
  proxy publishes it once it holds the file: Kad and its downloaders learn link and root, tied
  to the proxy's node ID. Every proxy of a split or sample (§7) learns the link too: more
  holders of a private link; with mirrors (§7.1) each proxy learns only the link it is asked for.
- **Link carries no buyer identity.** Query and fragment stay in `canonical`
  ([`hoster.md`](hoster.md) §4), so a link may hold the buyer's session, referral or account
  token, tying the proxy's account to the buyer at the hoster. Buyer SHOULD NOT send a link
  carrying its own login or session data; client SHOULD warn when it sees one. Proxy rejects any
  link containing userinfo, a scheme other than `http`/`https`, or a non-default port (§4), and fetches the
  validated link as sent; `canonical` serves only the link id (it has no scheme or port, so it
  can't be fetched).
- Kad learns which nodes proxy which hosts, at what floor, at which address; with seeding
  (§10.1), which roots the proxy holds.
- Ledger sees an ordinary priority payment.
- Hoster sees the proxy's account, not the buyer, unless the link carries the buyer's token
  (above).

---

## 13. Open points

- **Evidence is local.** No shared reputation or stake for proxies; a stake slash on a fraud
  proof would need the ledger to verify a hoster's bytes (zkTLS), out of scope.
- **Two colluding proxies** pass the cross-check on false pieces; only a checksum or root at
  the end finds them.
- **Sample rate** 1/64 not modelled against a cheating share.
- **Mirrors by Kad alone** (§7.1): 3 sites not modelled; a mix found wrong only at completion is paid for.
- **MD5, SHA-1 collisions** (§6.3, §7.1): whoever uploaded the file to the hoster can make two files with one checksum.
- **Link held back** is the default (§6.3) but can't be enforced: a modified proxy may publish
  it anyway.
- **Price** of a proxy turn vs normal priority: market via [`credit.md`](credit.md) §5.2, floor
  per hoster (§2); not tested.
- **Late `kib`** (§6.2) is lost when verification comes after `keep`; whether 7 days suffice
  for slow multi-day downloads not tested.
- **Cache size** 50 GiB and LRU not modelled against a proxy's hit rate.
- **Barter** (two premium holders fetching for each other w/o credits): dropped; credits cover it.
