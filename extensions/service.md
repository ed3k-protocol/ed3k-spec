# Extension: routed services (`service`)

**Status:** draft 0.3 (2026-12-04). Registered in `Protocol.md`; not implemented. Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §4.1, §5.1, §5.2, §9.3, §10.1, §10.3, §10.7, §11, §13.1, §13.2; [`credit.md`](credit.md) §3.1, §3.2, §4.1, §5.1, §5.2. § = this document unless a document is named.
**Uses:** [`proxy.md`](proxy.md) §9 (record rules), [`gateway.md`](gateway.md) §1.1 (puzzle), [`subscription.md`](subscription.md) §3, §9 (sale URL, voucher), [`hops.md`](hops.md) §3, §4.3, [`friend.md`](friend.md), [`ip-diversity.md`](ip-diversity.md) §1, §2.4.
**Capability:** bit 24, `SERVICE`. Message types 68 `SvcRequest`, 69 `SvcEvent` (two-byte tags). Record kind 18 `SVC`; one field each in `Record`, `Store`, `KadAnswer`; `ed3k:svc` links.
**Needs:** nothing for free services and prepaid balances; `CREDIT` on both sides for payment in credits.
**Required of every `ROUTER`:** storing, checking and returning record kind `SVC` with `Store.service` and `KadAnswer.services` (§5), whether or not it sets the bit.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Routed services*.

A node on a home computer offers an **API of a local process** to others: a chain node's
JSON-RPC, a captcha solver, a language model, anything reachable on the provider's machine over
HTTP or TCP. ed3k gives a home machine what it lacks: reachability (hole punching,
[`Protocol.md`](../Protocol.md) §9), discovery (Kad), payment (credits) and an authenticated,
encrypted transport (QUIC). The consumer's node exposes the remote API on loopback, so the
consuming app needs no change.

- **Two ways in**, provider picks per service:
  - **Tunnel** (§3): calls over the nodes' QUIC connection; no port opened, NAT punched.
  - **Open endpoint** (§3.4): operator forwards a TCP port to the node's **gate**; the node
    confirms it from outside, as an eD2K firewall check, before publishing it (§5.5). Any client
    of the API's own protocol then calls it directly, ed3k or not.
- **The backend is never exposed.** Both ways end in the provider's node, which forwards only
  configured services and allow-listed calls to a configured local endpoint (§7).
- **Discovery by service name** in Kad, ads bound to the publisher's address like `PROXY` (§5).
- **Prepaid only** (§4.2): in **credits** through the receipts of [`credit.md`](credit.md)
  (`spent` only, nothing to `kib`, §4.3), or from a **balance of units** bought from the provider
  outside ed3k, in any currency (§4.4). The wire carries no amount of any currency but credits.
- **Free services** limited per node and site (§4.5).
- **No trust in results.** Consumer verifies where the API allows, else ranks providers by own
  history and may ask two (§8).

Terms: **provider** = node offering a service; **consumer** = node using it; **backend** = the
local process behind the provider; **bridge** = consumer's loopback listener (§6); **gate** =
provider node's TCP listener for an open endpoint (§3.4); **svc** = service
name (§1); **unit** = what a service charges for (§4.1); **call** = one request/answer to the
backend; **paid stream** = a priority file turn ([`credit.md`](credit.md) §5) or a paid session
(§4.3) of one payer at one provider.

---

## 1. Service names

```
svc    = family "/" name [ "@" variant ]       each part 1 or more of a–z 0–9 . -; svc 3 to 64 B   (wire)
target = H("ed3k v1 service", svc ‖ shard(1))[0..16)
shard  = publisher's node ID[0] mod 8                                                         (wire)
```

Storing node and searcher both check the grammar; a name failing it is no name (§5.1).
`family` fixes framing and the checks a provider applies; `name` and `variant` are convention,
kept in a catalogue the client ships (open list, §11):

| Family | Call is | Backend | Examples |
|---|---|---|---|
| `http` | one HTTP request → response | HTTP(S) base URL | `http/captcha` (submit/poll solver API), `http/llm-chat`, `http/speech` |
| `jsonrpc` | one JSON-RPC 2.0 request or batch → response | HTTP base URL | `jsonrpc/eth@1` (chain ID after `@`), `jsonrpc/btc@main` |
| `pipe` | an ordered byte stream both ways | TCP `host:port` | `pipe/stratum`, `pipe/ws-<name>` |

`variant` splits incompatible instances (chain ID, model, API version): two providers with one
`svc` MUST answer the same calls the same way, as far as the API is deterministic.

---

## 2. Overview

```
 App ──HTTP──▶ Bridge (consumer node C)               Provider node P              Backend
              ──────────────────────                 ───────────────              ───────
              Kad lookup SVC, target(svc, shard) ──▶ (ad + address, §5)
              dial P (direct or punched, Protocol.md §9.5)
              session exchange:
              SvcRequest{open: svc, pay, credit: payer, max_price} ─▶
                   ◀── SvcEvent{state: session, limits, rank, credit: payee, price, challenge}
              Receipt{proof} (credit.md §3.1), hold ─▶
              call exchange (one per call, in parallel):
              SvcRequest{call: session, …, max_units} ─▶ waits for payment
                   ◀── SvcEvent{state: due}  (session exchange)
              Receipt{spent = due} ─────────────────▶ allow-list check ─▶ local call
                                                                        ◀── answer
                   ◀── SvcEvent{result: status, body, units}
 App ◀──HTTP── answer

Open endpoint (§3.4), port checked by ReachTest{tcp_port} (§5.5):
 Any app ──HTTPS, Bearer open key──▶ host:open4 = router forward ─▶ gate of P ─▶ guard ─▶ Backend
```

---

## 3. Wire

### 3.1 Exchanges

Neither exchange below is the request/answer pattern of [`Protocol.md`](../Protocol.md) §5.2;
each is a pattern of its own, as a file stream is. The 30 s of §4.1 there ("request arrived
whole") apply to the first frame. A frame body stays ≤ 1 MiB (§5.2 there).

- **Session exchange:** one per (consumer, provider, svc), opened by `SvcRequest{open}` and open
  both ways until either closes. Provider sends `SvcEvent{state}`; consumer sends `Receipt`
  (type 35) and `SvcRequest{credit}` (bid change). Consumer PINGs every 20 s *(initial)* while a
  session is open (§4.1 there). Closing it ends the session and every call of it.
- **Call exchange:** one per call, on the session's connection. Request = `SvcRequest{call}`,
  then `SvcRequest{data}` frames while `more` is true, then half-close. Answer = `SvcEvent{result}`,
  then `SvcEvent{data}` while `more` is true, then close. Parallel calls don't block each other.
- **Pipe** (`pipe` family): a call exchange whose `data` frames run both ways, in any order,
  until each side half-closes. Payment and limits stay on the session exchange.
- **Not a queue entry.** A session takes no upload slot and has no place in the queue of
  [`Protocol.md`](../Protocol.md) §12.5. Session and call exchanges count against the
  peer-opened exchanges of §4.1 there: `SvcState.calls` ≤ 32 *(initial)*.
- **Uncompressed.** `SvcRequest` and `SvcEvent` are always sent with `z` = 0: `SvcOpen` carries
  tokens, calls and answers can mix app secrets with text a third party chooses
  ([`Protocol.md`](../Protocol.md) §5.3).
- **Connection lost = session ended.** The provider is the QUIC server and does not migrate; its
  address change or NAT rebinding ends its sessions. Consumer opens a new one (§6).

### 3.2 Messages

```protobuf
message SvcRequest {          // type 68, consumer → provider; exactly one of 2–5 set; `more` only with 4 or 5
  SvcOpen  open = 2;          // first frame of a session exchange
  CreditBid credit = 3;       // later frames of a session exchange: bid change (credit.md §4.1)
  SvcCall  call = 4;          // first frame of a call exchange
  bytes    data = 5;          // call body continuation, or pipe bytes; at most 1 MiB
  bool     more = 6;          // further `data` frames follow
}

message SvcOpen {
  string svc = 1;             // §1
  bytes  token = 2;           // 16 B access grant of a private service (§5.4); empty = none
  CreditBid credit = 3;       // pay = CREDIT: credit.md §4.1; `max_price` in µ per unit
  uint32 calls = 4;           // parallel calls wanted
  uint32 pay = 5;             // 0 free, 1 CREDIT (§4.3), 2 BALANCE (§4.4); one the ad offers
  bytes  puzzle = 6;          // epoch(4) ‖ nonce(8), big-endian; free use when asked (§4.5)
  bytes  account = 7;         // pay = BALANCE: 32 B balance key (§4.4)
  bytes  account_sig = 8;     // 64 B, Ed25519 by `account` (§4.4)
  bytes  voucher = 9;         // 16 B, a voucher to add to the balance (§4.4); empty = none
}

message SvcCall {
  fixed64 session = 1;        // from SvcState
  uint32 deadline_ms = 2;     // consumer stops waiting after; provider MAY cancel the backend call
  string method = 3;          // http: GET, POST, …
  string path = 4;            // http: path and query below the service root, starts with "/"
  repeated SvcHeader headers = 5;  // provider forwards only allow-listed names (§7)
  bytes  body = 6;            // http, jsonrpc: start of the body; rest in `SvcRequest.data`
  uint32 max_units = 7;       // consumer's cap on this call's units; 0 = the ad's `max_units`
}

message SvcHeader { string name = 1; string value = 2; }

message SvcEvent {            // type 69, provider → consumer; exactly one of 2–4 set; `more` only with 3 or 4
  SvcState  state = 2;        // session exchange
  SvcResult result = 3;       // first answer frame of a call exchange
  bytes     data = 4;         // result body continuation, or pipe bytes
  bool      more = 5;
}

message SvcState {            // first one of a session complete; later ones: absent = unchanged
  fixed64 session = 1;        // random, set once per session
  optional uint32 rank = 2;   // 0 = served; ≥ 1 = queue position (§4.6)
  optional uint32 calls = 3;  // parallel calls granted
  optional uint64 max_body = 4;   // bytes per call, each way
  CreditOffer credit = 5;     // pay = CREDIT: credit.md §4.1 as §4.3 reads it
  optional uint64 free_left = 6;  // free units left today for this consumer (§4.5)
  optional uint32 paused = 7; // seconds until the service takes calls again; 0 = running
  optional uint64 balance = 8;    // pay = BALANCE: units left, after the calls in flight (§4.4)
  optional uint32 puzzle_bits = 9;  // free use: puzzle asked (§4.5); 0 = none
  bytes  open_key = 10;       // pay = BALANCE, ad with an open endpoint: 16 B key of this balance (§3.4); empty = none
}

message SvcResult {
  uint32 status = 1;          // http, jsonrpc: HTTP status of the backend; pipe: 0 = open
  repeated SvcHeader headers = 2;  // allow-listed answer headers
  bytes  body = 3;
  uint32 units = 4;           // charged for this call (§4.1); final in the last frame
  Refusal error = 5;          // backend not called, §3.3; NONE = called

  enum Refusal { NONE = 0; DENIED = 1; TOO_LARGE = 2; UNPAID = 3; BUSY = 4; DOWN = 5; QUOTA = 6; }
}
```

### 3.3 Refusals

`SvcResult.error`, backend never called: `DENIED` (not allow-listed, §7), `TOO_LARGE`, `UNPAID`
(not covered by the paid mark or the balance, §4.3, §4.4), `BUSY` (no call slot), `DOWN` (backend
unreachable, §5.3), `QUOTA` (free units or daily budget spent). A session refused at `open` gets
`Error{NOT_FOUND}` (no such `svc` here), `Error{DENIED}` or `Error{BUSY}` (with `retry_after`)
and the exchange closes. `Error{UNSUPPORTED}` keeps its meaning: no `SERVICE` here.

### 3.4 Open endpoint

A service MAY also be served on a TCP port of the provider's public address, for apps that speak
the API's protocol but no ed3k (a captcha client with an API key, a wallet with an RPC URL).

- **Gate, never backend.** The port is forwarded (operator, or the node by PCP / NAT-PMP / UPnP
  IGD; IPv6: firewall pinhole, [`Protocol.md`](../Protocol.md) §9.1) to the node's gate, never to
  the backend: only so the check of §5.5 ties the port to the node and the guard (§7) holds. A
  backend port forwarded by the operator is not this extension's and is never published.
- **Address.** Host = the provider's observed address in that family ([`Protocol.md`](../Protocol.md)
  §9.2), the one its ad's `source` carries (§5.1); port = `open4` / `open6` of the ad. No other host.
- **Protocol:** the family's own (§1) over TCP, with TLS per `tls` of the ad:

  | `tls` | Client checks | For |
  |---|---|---|
  | `NONE` (0) | nothing | free services of public data only; client sends no key |
  | `PINNED` (1) | SHA-256 of the certificate's SubjectPublicKeyInfo = `tls_pin` | ed3k clients, apps that pin |
  | `WEBPKI` (2) | certificate valid for `tls_host`, a DNS name the operator owns, resolving to the host | any app |

  The TLS key is a key of the gate, never the node key. The ad signs pin and name (§5.1).
- **Payment:** free (§4.5) or `BALANCE` (§4.4); never `CREDIT`, whose receipts need a node (a
  provider that can forward a TCP port can forward its ed3k UDP port too, and be reached by
  tunnel). Prepaid as §4.2: the gate takes `max_units` off the balance before forwarding.
- **Open key** = 16 random bytes the provider issues per balance, from its sale page or in
  `SvcState.open_key` to a `BALANCE` session (§4.4); sent as `Authorization: Bearer <base32>`
  (`http`, `jsonrpc`); revocable. `pipe` over an open endpoint: free only.
- **Refusals** in the family's terms: HTTP 401 (key), 402 (balance), 403 (`DENIED`), 413, 429
  (`BUSY`, `QUOTA`, with `Retry-After`), 503 (`DOWN`); `jsonrpc` as JSON-RPC errors in a 200.
- **Free limits** per source address and site ([`ip-diversity.md`](ip-diversity.md) §1), no
  puzzle; limits of §7 per source address. Gate closes connections idle 60 s *(initial)*.

---

## 4. Units and payment

A service charges per unit (§4.1), prepaid (§4.2), in credits (§4.3) or from a balance of units
bought outside ed3k (§4.4); or is free (§4.5). An ad names the methods it takes (`pay`, §5.1),
the consumer picks one per session (`SvcOpen.pay`).

| Method | Currency | Enforced by | For |
|---|---|---|---|
| `CREDIT` | ed3k credits, µ on wire ([`credit.md`](credit.md)) | ledger: hold, receipts, settlement | strangers, no setup, per call |
| `BALANCE` | any: the provider sells units for card, bank transfer, any coin, Lightning, gift; wire counts units only | provider's own books | real-money pricing; consumer trusts the provider for its balance |

**Why not any coin per call.** Paying per call needs a payment ahead and a hold the payee can
check before working: the credit ledger has both ([`credit.md`](credit.md) §3.2, §6.5). Per coin
it would put a channel or ledger client per coin into every node; ed3k keeps money outside, as
[`market.md`](market.md) §5 and [`subscription.md`](subscription.md) §9 do. So other currencies
buy units in bulk, off-wire (§4.4), and the per-call path stays credits.

### 4.1 Units

The ad names one `unit` per service:

| Unit | Counts | Typical |
|---|---|---|
| `CALL` | one call | JSON-RPC read, captcha solved |
| `KIB` | KiB of request + answer body | bulk RPC, pipes |
| `SECOND` | backend wall time of a call, or pipe open time | model inference, transcoding |
| `WORK` | backend-defined count, read from an answer header the provider names | tokens of a language model |

A call whose units aren't known in advance (`SECOND`, `WORK`, `KIB` of the answer) is capped by
`SvcCall.max_units` and the ad's `max_units`; the backend call is cut off at the cap. For `KIB`
the bridge counts bytes itself and doesn't pay above its count; `SECOND` and `WORK` it can't
check (§10).

### 4.2 Prepaid only

Every unit is paid before the backend works on it, with either method. **No pay on success, no
post-payment, no refund on the consumer's word**: whether an answer was good is often known only
to the consumer (captcha token refused by the target site, wrong chain data, poor model answer),
and a consumer paying after the fact could call every answer bad. Pay-on-success would need an
acknowledgement the provider can't check.

- Provider MAY return units only for failures it sees itself: backend error, or no result sent
  before `deadline_ms`. Returned units go back to the paid mark (§4.3) or the balance (§4.4).
- **Captcha services:** unit `CALL`, charged when the call starts; a token the site then refuses
  stays paid. Consumer's remedy: history (§8), another provider.
- Loss bound: provider ≤ nothing (a call starts only once paid); consumer ≤ the `max_units` of
  its calls in flight (`CREDIT`) or its balance (`BALANCE`).

### 4.3 Credits

Mechanics of a priority turn ([`credit.md`](credit.md) §3.2, §5.2), read for sessions:

**One account per payer, provider and day.** Receipt counters are per (issuer, holder, day) over
everything ([`credit.md`](credit.md) §3): file turns and sessions at one provider share them.
Service traffic adds nothing to `kib`; file blocks still add theirs. Provider keeps `charged`,
µ per payer and day over all its paid streams.

```
provider:  due   = charged + Σ ahead of the payer's open paid streams − carry
           ahead of a file turn = credit.md §3.2
           ahead of a session   = price × max_units of its calls asked and not started

consumer:  bound = spent before its first open paid stream there
                 + Σ over its open paid streams: a file turn's part of credit.md §3.2;
                   a session's max_price × (units charged + max_units of calls asked, not answered)
```

- **No payment ahead of need.** A session asks money only for calls the consumer sent; idle, it
  adds nothing to `due`. A call starts once `spent` covers it; it waits for that up to 30 s
  *(initial)*, then `UNPAID`. Two `UNPAID` in a row end the session (late payment). Unused
  units of a started call return to `carry` at its end, within the day.
- `max_units` of a call ≤ the ad's `ahead`; calls in flight × their `max_units` ≤ `ahead`.
- **Session fields of `CreditOffer`:** `floor` = `clearing` = `price` = the ad's `price`, fixed
  for the session; `used`/`slots` = calls in use / `calls_max`; information only (no ranking by
  bid in 0.2, §4.6). `challenge` new per session, in its first `SvcState`. The `proof` receipt of
  [`credit.md`](credit.md) §3.1 goes on the session exchange; a new session needs a new one.
  `max_price` below `price` = no paid use.
- **Eligible** as [`credit.md`](credit.md) §5.2, where a node ID's queue entries and sessions at
  one provider count as **one** entry for "one node per credit address", and the hold has to cover
  the sum over the payer's open paid streams: `20 × max_price` per file turn, `hold_units ×
  max_price` per session (ad, §5.1). Consumer SHOULD hold for its daily budget at that provider
  at once: fewer holds.
- **Void bid:** a session asking a call and closing before its first payment, or whose first
  call goes `UNPAID`, counts as a void bid of [`credit.md`](credit.md) §5.2, together with file
  bids at that provider. A later late payment ends the session only.
- **Midnight:** closing receipt and new-day receipt as [`credit.md`](credit.md) §3.1 while in a
  paid session; "a new day inside a turn" of §3.2 there, with `charged` restarting at 0.
- **Settling:** as [`credit.md`](credit.md) §6.2. Provider settles once unsettled `spent` reaches
  75 % *(initial)* of the hold it read, and before `until` as for any payment.
- **The share.** Settlement passes `uploaderShare()` ([`credit.md`](credit.md) §6.2 step 1) of
  `spent` to the provider and burns the rest. Provider sets `price` = what it wants per unit ÷
  share, as read from the ledger; re-read at each republish (§5.3).
- **Decay.** A provider paid only for services mints nothing (`kib` stays 0), so it is never
  active by [`credit.md`](credit.md) §6.2 step 3: its `received` decays from the next midnight,
  and service payments bring no gas grant (§6.6 there). A provider uploading files too stays
  active through them.
- **The lane.** Paid service traffic is priority traffic: a provider SHOULD keep it plus its
  priority file turns within the two thirds of [`credit.md`](credit.md) §5.1, by bandwidth, so
  the normal queue keeps one third.
- **Hiding consumer** pays only with its anonymous credit address, hold via `CreditRelay`, ledger
  read as [`credit.md`](credit.md) §9.1 allows; else `BALANCE` or free. A client MUST NOT pay its
  own node's services from its anonymous credit address: the ledger would tie the two.

### 4.4 Prepaid balance, any currency

Ad with `pay` bit `BALANCE` and a `pay_url`. Provider sells units of the service's `unit`; price
and currency are display text (`offer`, e.g. `"1,000 solves = 2.00 EUR; card, BTC, LN"`), as an
offer's `price` in [`subscription.md`](subscription.md) §3.

- **Account = balance key**, an Ed25519 key the client makes per provider, as the holder key of
  [`subscription.md`](subscription.md) §5.1: never the node key, so a card or name given to the
  sale page ties to no node ID, address or Kad activity, and a hiding consumer keeps its balance
  when its anonymous key changes. One balance per provider, for one `svc` or all of the
  provider's (`offer` says).
- **Proof:** `SvcOpen.account` + `account_sig` over
  `"ed3k v1 svc account" ‖ provider node ID(16) ‖ consumer node ID(16) ‖ day(4)`; consumer node ID =
  the connection's, day = Unix time / 86,400 by the consumer's clock, provider accepts today ±1.
  So a signature seen elsewhere spends nothing.
- **Buying:** client opens `<pay_url>?svc=<svc>&acct=<balance key, base32>` (`&` instead of `?` if
  `pay_url` has a query; base32 as [`Protocol.md`](../Protocol.md) §13.2) in the browser. Page
  and money handling: up to the provider. Units show as `SvcState.balance` at the next
  `SvcOpen`; no poll URL. All URL rules of [`subscription.md`](subscription.md) §3 apply, the
  target check included.
- **Voucher:** 16 random bytes standing for units, sold or given as `v` of an `ed3k:svc` link
  (§5.4). Sent as `SvcOpen.voucher` with a balance key; provider MUST add it to that balance at
  first use and void it. Client treats it as [`subscription.md`](subscription.md) §9.3 treats a
  voucher: no logs, marked used, tells the user a voucher used twice is spent once. A hiding
  consumer SHOULD buy by voucher: nothing then ties the purchase to the session.
- **Charging:** at call start `max_units` come off the balance; unused ones return at call end.
  Balance below that → `UNPAID`.
- **Open endpoint:** the balance is also spent by its open key (§3.4), same books.
- **Risk:** consumer trusts the provider for the whole balance; buy small. Expiry, refunds of an
  unused balance: provider's terms, outside ed3k.

### 4.5 Free services

Ad with `pay` = 0 = free. Provider limits per consumer node ID **and** per site
([`ip-diversity.md`](ip-diversity.md) §1): `free_units` per day (ad), `calls` 1, rank after paid.
An address exempt from site limits is a site of its own, as [`proxy.md`](proxy.md) §9. Over an
anonymous path the host and site are the ones [`hops.md`](hops.md) §3.3 counts.

**Puzzle.** Provider MAY ask one (`SvcState.puzzle_bits`) of a node ID new to it, and of every
free session over a path. As [`gateway.md`](gateway.md) §1.1 with own inputs:

```
out = Argon2id(password = consumer node key(32) ‖ provider node ID(16) ‖ epoch(4) ‖ nonce(8),
               salt = "ed3k v1 svc puzzle", t = 1, m = 65536 KiB, p = 1, tag length = 32, version = 0x13)
valid ⇔ first n bits of out are zero        n = puzzle_bits
```

Epoch and window as [`key-puzzle.md`](key-puzzle.md) §2.1; nonces count from 1. Solution in
`SvcOpen.puzzle` of the next session. A free provider MAY also take receipts with `spent` = 0 to
see who signs ([`credit.md`](credit.md) §3.1).

### 4.6 Slots and queue

Provider has `calls_max` parallel backend calls over all sessions (ad). Sessions beyond it wait
with `rank` ≥ 1, FIFO in 0.2; paid before free. Priority by bid (highest `max_price` first,
paying the next bid) is open (§11). Service traffic shares the upload limit with files; the lane
rule of §4.3 bounds the paid part.

---

## 5. Kad: record `SVC`

### 5.1 The ad

```protobuf
// in Record (Protocol.md §10.7):
  ServiceAd service = 15;     // SVC

// in Store (Protocol.md §10.3):
  Signed service = 17;        // SVC: the ad, with `source` giving its address

// in KadAnswer:
  repeated Signed services = 27;  // SVC search: one ad per entry of `sources`, in order

message ServiceAd {
  string svc = 1;             // §1, without shard
  Unit   unit = 2;            // §4.1
  optional uint64 price = 3;  // CREDIT: µ per unit; absent = no credit payment
  uint32 ahead = 4;           // units in calls in flight at most (§4.3)
  uint32 max_units = 5;       // per call
  uint32 calls_max = 6;       // parallel backend calls
  uint64 free_units = 7;      // per consumer and day, free services
  uint64 max_body = 8;        // bytes per call each way
  uint32 load = 9;            // 0..100 at publish time; hint
  string info = 10;           // display only: model, chain height, version
  uint32 pay = 11;            // bit 0 CREDIT, bit 1 BALANCE; 0 = free (§4)
  string offer = 12;          // BALANCE: UTF-8, display only (§4.4)
  string pay_url = 13;        // BALANCE: https URL (§4.4)
  uint32 hold_units = 14;     // CREDIT: hold asked per session, in units (§4.3)
  uint32 open4 = 15;          // open endpoint: TCP port on the source's IPv4 host; 0 = none (§3.4)
  uint32 open6 = 16;          // same, IPv6 host
  Tls    tls = 17;            // open endpoint only
  bytes  tls_pin = 18;        // PINNED: 32 B, SHA-256 of the gate certificate's SPKI
  string tls_host = 19;       // WEBPKI: DNS name
  bool   no_tunnel = 20;      // open endpoint only: no calls over QUIC

  enum Unit { UNIT_NONE = 0; CALL = 1; KIB = 2; SECOND = 3; WORK = 4; }
  enum Tls  { TLS_NONE = 0; PINNED = 1; WEBPKI = 2; }
}
```

**One record = ad + address**, stored as `PROXY` ([`proxy.md`](proxy.md) §9): `source` and
`service` both required; `source` follows the `SOURCE` rules of [`Protocol.md`](../Protocol.md)
§10.3; the ad is signed under the connection's key, `signer` ignored; no record from a connection
without observed address (a hiding node publishes no ad, §5.4). `results` has one entry, for
`source`.

**Storing node checks**, any failure → `REJECTED`:

- `service.body` parses as a `Record` with `service` set and no other `Record` field from 2 on;
- `svc` meets §1; `H("ed3k v1 service", svc ‖ shard)[0..16)` = target, `shard` from the
  connection's node ID;
- `unit` 1 to 4; bit 0 of `pay` only with `price`, bit 1 only with `pay_url`; `pay_url` ≤ 256 B
  and as [`subscription.md`](subscription.md) §3 (https, a host, no user info); `info` and `offer`
  ≤ 384 B together;
- `open4`/`open6` ≤ 65,535 and only for a family `source` has; with neither, `tls`, `tls_pin`,
  `tls_host`, `no_tunnel` unset. `tls_pin` 32 B only with `PINNED`; `tls_host` ≤ 253 B, a DNS
  name, only with `WEBPKI`. bit 0 of `pay` not with `no_tunnel`;
- signature valid under the connection's key; `expires` later than now and ≤ 5 h + 1 h
  *(initial)* ahead; `Signed` ≤ 1 KiB ([`Protocol.md`](../Protocol.md) §10.7).

**Limits** of `PROXY`: one record per publisher and target, later `expires` newer; ≤ 4 per
publisher host address, ≤ 8 per site ([`ip-diversity.md`](ip-diversity.md) §2.4); 64 per target
with the site-fair full-target rule of [`proxy.md`](proxy.md) §9. Deleted at `expires`, address
with it.

**Search.** `KadAnswer.sources` + `services`, one ad per source, paged as `sources`. Searcher
checks `sources` as for `SOURCE` and drops an ad whose signature fails, whose `svc` fails §1 or
doesn't hash to the target with its source's shard, or whose signer's node ID isn't its source's.

### 5.2 Shards

Each name spreads over 8 targets by the publisher's node ID (§1), so a popular `svc` (e.g.
`jsonrpc/eth@1`) can have 8 × 64 ads and its lookups load 8 zones. Consumer asks shards in random
order until it holds 16 *(initial)* candidates. Shards don't stop sybils: node IDs are cheap, so
8 sites can still send records to every shard; what keeps room for others is the site-fair
full-target rule.

### 5.3 Publishing

- Per service switched on, one ad, `expires` ≤ 5 h *(initial)*; republished before `expires`, on
  a change of `price`, limits, `pay` or open endpoint (§5.5), and on own `Peer` change as `SOURCE`, with the same wait
  ([`Protocol.md`](../Protocol.md) §10.4 **Own address changed**). An index node keeps it no
  longer than its lifetime ([`Protocol.md`](../Protocol.md) §11).
- **Health first.** Provider checks the backend (configured health call, else a TCP connect)
  before publishing and every 60 s *(initial)*. Down, or daily budget (§7) spent → no republish,
  open sessions get `SvcState{paused}`, calls `DOWN`/`QUOTA`.
- **Reach.** A home node behind NAT is reached by hole punching via the relays of its `Peer`
  ([`Protocol.md`](../Protocol.md) §9.4, §9.5); relays forward signalling only, never calls. A
  pair that can't be punched (symmetric on both sides) gets no session, unless the consumer
  reaches the provider through a path ([`hops.md`](hops.md) §3), or the provider has an open
  endpoint (§3.4).

### 5.4 Private services and links

A service need not be published. Provider hands out `ed3k:svc` links with a grant `t`; consumer
presents it as `SvcOpen.token`. Token = provider's random 16 B per grant, checked locally,
revocable. For "my captcha solver for my friends", "my full node for my phone".

```
ed3k:svc?n=<svc>&id=<node ID, 32 hex>[&ep=<ip:port or [ip6]:port>][&ep=<endpoint of the other family>][&t=<16 B, base32>][&v=<16 B, base32>]
```

- `n` and `id` required, once each; `n` meets §1. `t` (grant) and `v` (voucher, §4.4) at most
  once each, 16 B decoded. `ep` as in `ed3k:node`, at most one per family. `o` at most one per
  `ep` family, 1–65,535; `p` (32 B decoded) or `h` (as `tls_host`), at most one, only with `o`.
  Otherwise invalid,
  with the general rules of [`Protocol.md`](../Protocol.md) §13.2.
- A link with `t` or `v` is a credential: no logs; a name record refuses it
  ([`name.md`](name.md)).
- **Open endpoint** of a private service: as §3.4, without ad; link adds
  `&o=<port>[&o=<port of the other family>]` (host = `ep`'s, `ep` required) and `&p=<tls_pin, base32>`
  or `&h=<tls_host>`; a token `t` is then also the open key.
- **Reaching the provider:** at `ep`; else, when the two are friends, via the provider's `FRIEND`
  record ([`friend.md`](friend.md) §4); else via an `SVC` ad for `n` from node `id`.
- **Hidden provider:** under its anonymous key a node offers private services only: `id` = its
  anonymous node ID, no `ep`, reached through its `GATE` record ([`hops.md`](hops.md) §3.1,
  §4.3).

### 5.5 Open endpoint check

Before an ad names `open4`/`open6`, the provider proves the port reaches its gate from outside, as
an eD2K client has its TCP port checked: a `ReachTest` ([`Protocol.md`](../Protocol.md) §9.3) with
`tcp_port` set, in that family.

```
preface = "ED3KSVC1"(8) ‖ nonce(8, big-endian)        B → gate, first 16 bytes of a new TCP connection
```

- **A** forwards only to a B it has a connection with whose `Hello` announced `SERVICE`; none →
  `ok = false`. `target_ep` as there: the asker's observed endpoint, its port replaced by `tcp_port`.
- **B** opens TCP to it, sends the preface, closes; connect and send within 5 s *(initial)*. B
  answers `ok = true` once it tried, whatever the outcome: it reports no port state (no scanner).
  The per-`target_ep`-address limit of §9.3 counts these with `PROBE`s.
- **Gate** reads up to 16 B or 2 s *(initial)* before forwarding client bytes; a matching
  preface with an asked nonce, in the window of §9.3 step 5, is evidence; the gate closes it. Any
  other bytes go to the backend as read. Backend bytes are forwarded at once (server-first
  protocols aren't held). With TLS the preface comes before the TLS handshake.
- **Passed** = evidence from two tests asked of peers in different sites
  ([`ip-diversity.md`](ip-diversity.md) §1) within 60 min *(initial)*. The 60-min host rule of §9.3
  step 5 doesn't apply: no NAT passes an unasked TCP connection to a port without a forward.
- **Again** every 60 min *(initial)* and at once on own address change; failed twice in a row →
  republish without that port (§5.3). Storing nodes can't check this; the host binding (§3.4) and
  `tls` limit what a false claim does (§10).

---

## 6. The consumer's bridge *(informative)*

- Per used `svc` a loopback listener speaking the family's own protocol: HTTP for `http` and
  `jsonrpc`, TCP for `pipe`. App is pointed at it (RPC URL, solver API base, model API base).
  Loopback only, random local bearer token in the URL or a header, so other local users can't
  spend the node's credits; the bridge strips it before forwarding.
- **Provider choice:** lowest `price`, then own history (§8), `load`, round-trip time; keeps 2
  sessions warm for a busy `svc`.
- **Open endpoint:** the bridge MAY call it over TCP instead of the tunnel (`no_tunnel`, or no
  punch), checking `tls` as §3.4; `NONE` only for free calls. Plain apps can be given the
  endpoint and open key directly.
- **Failover:** a call that failed before an answer started, or whose session ended, goes to the
  next provider if idempotent: `GET`/`HEAD`, JSON-RPC methods the catalogue marks read-only.
  Others fail to the app.
- **Budget:** per-`svc` daily credit cap, user setting; bridge answers 402 / a JSON-RPC error
  when spent.

---

## 7. The provider's guard

The backend sits on the provider's home machine and LAN: the guard is the core of this extension.
It applies to tunnel calls and to the gate (§3.4) alike.

- **Fixed backend.** Endpoint from local config only; host loopback by default, a LAN host only
  when the user names it. Never taken from a call. No redirects followed. `Host` rewritten.
- **Allow-lists** per service, default deny:
  - `http`: methods, path prefixes; request headers forwarded only if listed (never `Cookie`,
    `Authorization`, `X-Forwarded-*`). The provider MAY add its own `Authorization` for the
    backend: like a hoster login it never leaves the node.
  - `jsonrpc`: method names (globs). Catalogue templates deny administrative and wallet methods
    (`admin_*`, `personal_*`, `debug_*`, `miner_*`, `engine_*`; `*wallet*`, `dumpprivkey`,
    `send*` but `sendrawtransaction`, `stop`, …). Batch: every entry checked; ≤ 100 entries.
  - `pipe`: no allow-list possible; only for backends the user trusts with arbitrary input.
- **Limits:** body sizes, `deadline_ms` ≤ 10 min *(initial)*, `calls_max`, per-consumer rate,
  **daily budget** per service (calls, units, bytes, backend seconds) as [`proxy.md`](proxy.md)
  §3: ad dropped when spent.
- **Process:** node MAY start the backend on demand and stop it when idle (command line in local
  config). Not on wire.
- **Answers:** headers allow-listed; backend error text passed as is.
- **Terms:** many APIs forbid resale (captcha sites, commercial models), and credits have a price
  ([`credit.md`](credit.md) §10): selling calls for them is trade. Default off; client says so at
  the switch, as [`proxy.md`](proxy.md) §10.3.

---

## 8. Trust in results

A provider can answer anything; the consumer paid for the call. Per family:

- **Chains:** verify what can be verified (headers by a light client, `eth_getProof` against a
  verified state root, tx hash = hash of the signed tx sent). Reads that can't: ask 2 providers
  of different sites, compare (bridge setting).
  Open endpoint with `tls` = `NONE`: anyone on the path can change answers. Never send a secret; signed transactions only.
- **Captcha:** the target site judges the token; the bridge records failures it is told of (app
  hook, or the API family's report call).
- **Compute:** not verifiable; `info` claims the model. History only.
- **History:** per (provider node ID, `svc`): success, failures, refusals, latency, units vs.
  expectation. Below threshold → not chosen for 24 h. Local, not published in 0.2 (§11).

---

## 9. What others learn

- Provider learns the consumer's calls, address (unless via a path), and credit address
  (`CREDIT`) or balance key (`BALANCE`); its sale page learns what it asked at payment.
- Storing nodes learn which node offers which `svc` from which address (it's an ad).
- An open endpoint learns callers' addresses and, unlike the tunnel, serves anyone who has the ad
  or link: the home address is public, as the ad's `source` already is. `WEBPKI` names tie the
  service to a domain and its owner.
- Ledger sees payments per (payer, payee, day) as for any receipt ([`credit.md`](credit.md) §9);
  `spent` without matching `kib` hints at service or proxy use. `BALANCE` use leaves no trace on
  the ledger; the purchase leaves one wherever it was paid.

---

## 10. What a modified client can do

| Cheat | Effect | Bound |
|---|---|---|
| Provider answers garbage or stale data | consumer paid for nothing useful | the calls in flight; history (§8) |
| Provider inflates `units` (`SECOND`, `WORK`) | consumer pays more; provider gains its share of the excess | `max_units` × calls in flight; history |
| Provider takes payment, never runs the call | as above | the calls in flight; void after `deadline_ms` |
| Provider keeps a balance, refuses calls | consumer loses its balance | small purchases, history; ed3k can't enforce `BALANCE` |
| Consumer stops paying | none | calls start only once paid |
| Consumer floods free services | provider's free budget | per node ID and site, puzzle (§4.5) |
| Sybil providers fill a target | others' ads displaced | site-fair full-target rule (§5.2) |
| Consumer probes the provider's LAN | none | no endpoint from the call (§7) |
| Provider claims an open port it doesn't serve | consumer's connect fails | own host only (§3.4); history |
| Another host's service behind the same address (CGNAT) | consumer reaches a stranger | check needs the gate's preface (§5.5); `PINNED`/`WEBPKI` |
| False A or B in the check | wrong evidence, or a TCP connect to an address | two sites; limits of [`Protocol.md`](../Protocol.md) §9.3; B reports no outcome |

---

## 11. Open points

1. Bid-ranked priority (second price) for busy paid services, as [`credit.md`](credit.md) §5.2.
2. Public ratings of providers (rating format of [`market.md`](market.md)?), sybil-resistant
   weighting.
3. Catalogue of `svc` names: shipped list, a signed list file like
   [`filter-list.md`](filter-list.md), or a `NOTE` per family.
4. Lightning (or another channel coin) as a third per-call method, invoice per batch: needs a
   channel node on both sides; until then Lightning buys balances (§4.4).
5. Metering of a streamed answer (`more` frames) cut by a lost connection.
6. Data relay for symmetric NAT on both sides ([`Protocol.md`](../Protocol.md) §16 reserved):
   services need it more than files.
7. Activity for service-only providers ([`credit.md`](credit.md) §6.2 step 3) without opening a
   minting path for made-up traffic.
8. `CREDIT` on an open endpoint (receipt per key, signed by a consumer node).
