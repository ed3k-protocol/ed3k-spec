# Extension: market (`market`)

**Status:** draft 0.11 (2026-12-08, audited eleven times; 2026-12-22: `FINALIZED` after `COMPLETE`, §4.3; ratings in any store set, §6). Not implemented. Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §13; [`file-set.md`](file-set.md) §5; [`pubsub.md`](pubsub.md) §1; [`mail.md`](mail.md) §3; [`friend.md`](friend.md) §2; [`name.md`](name.md). § = this document unless a document is named.
**Capability:** bit 21, `MARKET`. Message types 46 and 47. Three file formats. One `TopicType`. Mail payload type `market`.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Market*.
**Required of every `ROUTER`:** nothing. Uses record kinds every `ROUTER` already stores (`SOURCE`, `HEAD`, `KEYWORD`, `MEMBER`, `SUB`, `FRIEND`, `MAIL`, `NAME`, `CLAIM`, `ANON`, `GATE`).

A peer-to-peer market after OpenBazaar: stores, listings, orders under a Ricardian contract,
escrow with a moderator, ratings. ed3k carries **everything but the money**: payment, escrow
scripts and wallets are outside, per coin; ed3k carries signed documents and the signatures a
chain needs. Mapping from OpenBazaar: [`docs/openbazaar-comparison.md`](../docs/openbazaar-comparison.md).

| Piece | ed3k element |
|---|---|
| Store (profile, listings, ratings) | changing file set under a **store key** ([`file-set.md`](file-set.md) §5) |
| Store handle | `NAME` / `CLAIM` ([`name.md`](name.md)) |
| Following a store | pubsub `SET_HEAD` on the store set |
| Finding listings | `KEYWORD` records of listing files, `Query.ext = "ed3klst"` |
| Finding moderators | pubsub topic `DIRECTORY` per coin (§3.2) |
| Reaching a store's node | open friend link in the profile ([`friend.md`](friend.md) §2) |
| Order messages, online | `Market` / `MarketAck` (§4) |
| Order messages, offline | mail, type `market` ([`mail.md`](mail.md)) |
| Chat about an order | `Chat` with `subject` ([`chat.md`](chat.md) §1) |
| Payment, escrow | outside ed3k; opaque `chain` bytes (§5) |

---

## 1. Keys

- **Store key**: Ed25519, signs the store set, profile, listings, a vendor's contract sections;
  usually also the mailbox key, opening mail to the store. Not the node key: a store moves
  between nodes, a node runs several stores. Needed online where orders are handled: it signs
  sections, opens mail, signs a new set head within 7 days ([`file-set.md`](file-set.md) §5).
- **Buyer key**: key signing a buyer's sections: its store key if it has one, else its node key.
- A node acts for a key when the key is its node key, or the key's **current profile** lists the
  node key in `nodes` (§2.2). Current profile = `profile.ed3kprf` of the newest head of the
  key's store set ([`file-set.md`](file-set.md) §5); an older profile counts for nothing, so a
  node dropped from `nodes` stops acting with the next head. Proven by the handshake (T1) plus
  that profile.
- Rating key: one-off Ed25519 key per ordered item (§6), and per party for the moderator (§6.1).
- Chain keys (escrow): per coin, per order, in `chain` bytes; ed3k doesn't derive them. Base
  of the vendor's per coin in its profile, the moderator's in the profile the order quotes
  (`CoinChain`, §2.2, §4.3): a buyer paying `OFFLINE` or `MODERATED` has nothing else from
  them before paying. Per-order keys
  follow from that base and `Order.seed`, never the order id alone (§5).

## 2. Store

### 2.1 The store set

Changing file set ([`file-set.md`](file-set.md) §5.1), signed by the store key, `id` =
`store`. Layout:

| Path | Content |
|---|---|
| `profile.ed3kprf` | profile (§2.2), exactly one |
| `listings/<slug>.ed3klst` | one listing per file (§2.3) |
| `ratings/<order id hex>-<item index>.ed3krat` | item ratings received (§6); order id lower-case hex, index decimal, no leading zero |
| `ratings/<order id hex>-m<party>.ed3krat` | moderator ratings received (§6.1); `party` 1 or 2 |

Other paths allowed, ignored by this document (images, a second set for posts, …). Images
referenced by root from the documents, MAY be members of the set.

- Store node follows its own set (pubsub), republishes the head.
- A client SHOULD seed stores it follows or bought from, as any set it holds
  ([`file-set.md`](file-set.md) §3): a store stays readable while its owner is offline.

### 2.2 Common wrapper, profile

Every document file: 8-byte magic ‖ `MarketDoc`.

| File | Magic | Body | Max size |
|---|---|---|---|
| profile | `ed3kprf` 0x01 | `Profile` | 64 KiB |
| listing | `ed3klst` 0x01 | `Listing` | 256 KiB |
| rating | `ed3krat` 0x01 | `Rating` | 16 KiB |

```protobuf
message MarketDoc {
  bytes  body = 1;            // serialised Profile, Listing or Rating
  bytes  key = 2;             // 32 B signing key: store key (profile, listing), rating key (rating)
  repeated Signature sigs = 3;  // over "ed3k v1 market doc" ‖ magic(8) ‖ body
}

message Profile {
  string name = 1;            // at most 64 B
  string handle = 2;          // optional name of the store: a name (name.md §1.2) or an ed3k:name link (name.md §1.3)
  string about = 3;           // at most 16 KiB
  bytes  avatar = 4;          // optional 32 B root of an image
  bytes  header = 5;          // optional 32 B root of an image
  repeated bytes nodes = 6;   // 32 B node keys acting for this key (§1); at most 8
  string link = 7;            // ed3k:friend open link of a node in `nodes` (friend.md §2)
  MailBox mailbox = 8;        // where orders go while offline
  repeated string coins = 9;  // accepted coins, ticker strings (§5)
  Moderator moderator = 10;   // present = this store offers moderation
  string location = 11;       // free text, at most 128 B
  repeated string contact = 12;  // free-form contact lines, each at most 256 B, at most 8
  bool   nsfw = 13;
  uint64 updated = 14;        // Unix time in seconds
  repeated CoinChain chain = 15;  // vendor's escrow key base per coin (OFFLINE, MODERATED); one per coin
}

message CoinChain {
  string coin = 1;            // ticker (§5)
  bytes  chain = 2;           // coin-specific: public key or base the per-order escrow keys follow from (§5)
}

message MailBox {
  bytes  key = 1;             // 32 B mailbox key (mail.md §1); usually the store key
  uint32 b = 2;               // bucket width 0 to 16
}

message Moderator {
  string terms = 1;           // at most 16 KiB
  repeated string languages = 2;  // BCP 47 tags
  repeated Price fee_fixed = 3;  // per coin: `currency` a ticker in `coins`, `amount` in its smallest units, at most one each; none = 0 (§5.1)
  uint32 fee_permille = 4;    // of the escrowed amount (§5.1)
  repeated string coins = 5;  // coins it moderates
  repeated CoinChain chain = 6;  // moderator's escrow key base per coin; one per entry of `coins`
}
```

Reader checks: magic, size, `key` 32 B and = the set's key (profile, listing), signature per
`Protocol.md` §10.7 rules. Failing → document ignored. `handle` MUST NOT trigger automatic DNS,
HTTPS (`ed3k.json`) or friend (`NameQuery`) lookups when displaying a profile (violating
[`name.md`](name.md) §4.3 & §5.3 and leaking the reader's IP even over [`hops.md`](hops.md)):
on display, a client checks `handle` ONLY against local petnames, pins, followed lists and cache,
and verifies it online only upon explicit user action (using the anonymous HTTP proxy if browsing
anonymously). It is shown as verified only when it resolves to a record whose `ed3k:set` link has
`key` = this store key and `id` = `store` (§2.1); else ignored.

### 2.3 Listing

```protobuf
message Listing {
  string slug = 1;            // 1 to 64 B of [a-z0-9-]; file name is <slug>.ed3klst
  ListingType type = 2;
  string title = 3;           // 1 to 140 B
  string description = 4;     // at most 64 KiB
  repeated string tags = 5;   // each at most 40 B, at most 16
  repeated string categories = 6;
  repeated Image images = 7;  // at most 32
  Price  price = 8;           // per item; for CRYPTO: per unit of `coin`
  repeated string coins = 9;  // accepted; empty = profile's
  repeated Option options = 10;
  repeated Sku skus = 11;
  repeated Shipping shipping = 12;  // PHYSICAL only
  repeated bytes moderators = 13;   // 32 B store keys of moderators the vendor accepts; own store key ignored
  string terms = 14;
  string refund_policy = 15;
  string condition = 16;
  bool   nsfw = 17;
  uint64 expires = 18;        // Unix time; 0 = none
  uint32 escrow_hours = 19;   // moderated order: vendor may claim after; 0 = coin default
  repeated bytes coupons = 20;  // 32 B H("ed3k v1 market coupon", store key(32) ‖ code); discounts in `coupon_off`
  repeated Price coupon_off = 21;  // one per coupon
  string coin = 22;           // CRYPTO: coin sold
  uint64 seq = 23;            // version of the listing (store key, slug); higher replaces. A new slug is a new listing
}

enum ListingType { LISTING_NONE = 0; PHYSICAL = 1; DIGITAL = 2; SERVICE = 3; CRYPTO = 4; }

message Price {
  string currency = 1;        // ISO 4217 or coin ticker
  uint64 amount = 2;          // in smallest unit
  uint32 divisibility = 3;    // decimal places of `amount`
}

message Image { bytes root = 1; uint64 size = 2; string name = 3; }  // 32 B root

message Option { string name = 1; repeated string values = 2; }

message Sku {
  repeated uint32 choice = 1; // index into each option's values, in option order
  sint64 surcharge = 2;       // added to price.amount, may be negative
  sint64 quantity = 3;        // −1 = unlimited
  string product_id = 4;
}

message Shipping {
  string name = 1;
  repeated string regions = 2;  // ISO 3166-1 alpha-2, or "ALL"
  repeated Service services = 3;
}

message Service { string name = 1; Price price = 2; Price extra_item = 3; string estimate = 4; }
```

- Listing is identified by (store key, `slug`); its **hash** = `H("ed3k v1 market listing",
  whole file)`, what an order quotes (§4.2).
- Member path keeps the slug; `KEYWORD` records carry `FileInfo.name` = `<title>.ed3klst`
  (title with `/` and control characters left out; ≤ 148 B), so keyword search finds titles
  (§3.1). Listing with an empty title → ignored.
- Coupon hash salted with the store key, so one table doesn't serve every store; a short code
  is still found by trying codes against the listing: codes worth hiding are long and random.
- New version: new file, same path, higher `seq`; store set gets a new manifest.

## 3. Finding

### 3.1 Listings

- Store node publishes `KEYWORD` records for each listing file (`Protocol.md` §10.1), name as
  in §2.3. Client searches with `Query.ext = "ed3klst"`.
- `MEMBER` record of a listing file (file-set.md §6) leads to the store set: from any listing
  to its store.
- Price, category, region filters: not in `FileInfo`. An index node or crawler reads listings
  and answers richer searches by own means; not in this document (§9).

### 3.2 Moderators

```protobuf
// in enum TopicType (pubsub.md §1):
DIRECTORY = 4;                // key = 32 zero bytes, id = UTF-8 directory name; no items, SUB records only
```

- Directory per coin, `market.moderators.<coin>` (`<coin>` as in `Moderator.coins`, e.g.
  `market.moderators.BTC`): every node acting for a moderator stores `SUB` under
  `H("ed3k v1 topic", 4 ‖ 0³² ‖ "market.moderators.<coin>")[0..16)` (pubsub.md §5), for each
  coin it moderates. Spreads the directory over targets; each still a target that unsigned
  `SUB` records can fill (pubsub.md §5 limits).
- Client searches `SUB` there, dials, asks `Market{who}`, gets the store keys the node acts
  for (`MarketAck.stores`, at most 16 *(initial)* keys; excess ignored or `Error{MALFORMED}` so a
  single answer cannot trigger thousands of Kad lookups), reads their profiles; keeps those with
  `moderator` whose `nodes` lists the answering node (§1).
- A moderator reached only through paths ([`hops.md`](hops.md)) stores an `ANON` record there
  instead, as any hidden subscriber ([`pubsub.md`](pubsub.md) §5); a client setting `ANON`
  searches those too and dials through the gates. Also found through `Listing.moderators` of
  stores accepting it. An `ANON` target holds at most 64 records (8 sites can fill it), so
  clients SHOULD also discover moderators via `Listing.moderators` of trusted stores and curated
  lists.
- The directory is for vendors: they choose who goes into `Listing.moderators`. A buyer picks
  only among those (§4.3), never from the directory.
- `DIRECTORY` topics have no items: `TopicJoin` for one → `Error{UNSUPPORTED}`. Other
  extensions MAY name further directories.

### 3.3 Reaching a store

Online: profile `link` → friend lookup (friend.md §4) → dial → `Market`. Node must act for
the store (§1); else the client drops it. Not reachable within 2 min *(initial)*, or no link:
mail to `mailbox`.

## 4. Messages

### 4.1 Frames

```protobuf
message Market {              // type 46, request
  fixed64 id = 1;             // replay id, as Chat.id (chat.md §2); same by mail and online
  bytes   from = 2;           // 32 B key the sender acts for (§1)
  bytes   to = 3;             // 32 B key addressed: store, buyer or moderator key
  bytes   order = 4;          // 32 B order id (§4.2); empty for `who`
  repeated Section sections = 5;  // new sections, in chain order
  bool    who = 6;            // ask which keys the node acts for; nothing else set
  bool    resend = 7;         // ask the receiver for the sections of `order` it has (§4.2)
  uint32  skip = 8;           // resend: further sections left out, to go on after an answer that filled a frame
  bytes   head = 9;           // 32 B chain hash of the last section of `order` the sender holds, `sections` included; empty = none
  repeated bytes ratings = 10;  // whole moderator rating files (§6.1), to the order's moderator only
}

message MarketAck {           // type 47, answer
  repeated bytes stores = 1;  // answer to `who`: 32 B keys this node acts for
  uint32  have = 2;           // sections of `order` the receiver now holds
  string  error = 3;          // section refused: reason, at most 256 B; nothing appended
  repeated Section sections = 4;  // answer to `resend` (§4.2): chain order, as many as fit the frame
  bytes   head = 5;           // 32 B chain hash of the last section of `order` held (§4.2); empty = none
}
```

- `Market` is one request/answer exchange (`Protocol.md` §5.2); answered by `MarketAck` once taken.
  Without `MARKET`: `Error{UNSUPPORTED}`.
- Receiver: `who` → `MarketAck.stores`, no `to` needed; a node MAY leave out keys it keeps
  apart (§7). Otherwise node not acting for `to` → `Error{DENIED}`. Sender acts for `from`:
  checked by the handshake + `from`'s current profile (§1). By mail ([`mail.md`](mail.md) §3, type `market`,
  payload = serialised `Market`): `MailHead.from` MUST equal `Market.from`, or be listed in its
  profile's `nodes`.
- About an order (`order` set; `order` MUST be 32 B when present and match the `order_id` of any
  `sections` carried, else `Error{MALFORMED}`): `from` MUST be its buyer or vendor, or its
  moderator once the chain held, or `sections` of this `Market` checked by the rules of §4.2, hold
  a `DISPUTE`; else `Error{DENIED}`, nothing answered or appended. A moderator's `resend` therefore
  carries the `DISPUTE` (and the sections the asked party may lack, from its `head` on) when the
  asked party may not hold it yet. If an order chain (e.g. a 640 KiB `ORDER` plus multiple
  `FULFILL`s and `DISPUTE`) exceeds `Protocol.md` §5.2's 1 MiB frame limit, the sender splits it
  across consecutive `Market` messages in chain order (and `resend` uses `skip` across multiple
  answers) so every frame stays ≤ 1 MiB. By mail the same for `Market.from`; a mail failing it is
  dropped unanswered. Order ids are public (rating paths, `Rating.order`, §6): without this check
  anyone could `resend` an `ORDER` with `ship_to`.
- Repeated (`from`, `id`) → `MarketAck`, handled once. Rate limits and replay caches: as chat
  ([`chat.md`](chat.md) §2), kept in a separate table from stranger chat so chat floods cannot
  starve market orders.
- `ratings`: sender buyer or vendor, `to` the order's moderator, chain holding a `RESOLUTION`;
  each file a valid moderator rating (§6.1) of that order and the sender's party. Else
  `error`, none taken. Moderator adds them to `ratings/` of its store set.
- `head` set in every `Market` about an order: by mail no `MarketAck` comes back, so a party
  learns the other's `head` from the `Market`s it gets. A `Market` with no `sections`, no `resend`
  and no `ratings` only tells `head`.
- By mail a `resend` is answered by a mailed `Market` whose `sections` are those the
  `MarketAck` would carry, `head` set.
- `Market` and `MarketAck` sent uncompressed (`Protocol.md` §5.3): both carry secrets (`Delivery.file.key`,
  `ship_to`, `chain` signatures) next to text the other party chose.
- Frame ≤ 1 MiB (`Protocol.md` §5.2). Serialised `Section` ≤ 56 KiB *(initial)*, `ORDER`
  ≤ 640 KiB (`Order.listings` together ≤ 512 KiB, `moderator_profile` ≤ 64 KiB); larger → `error`, nothing appended. So
  every section fits a frame alone; a `Market` carries as many as fit. `resend` answer longer than a frame: asker asks again with `skip` raised. By mail ≤ 64
  parts (≈ 58 KiB, a section other than `ORDER` always fits one mail; several go in several
  mails), larger → `MailFile` ([`mail.md`](mail.md) §3.3). An `ORDER` quoting whole listings
  mostly is larger: buyer stays online until the vendor has fetched it, or orders online.

### 4.2 The contract

A **contract** = chain of signed sections; each party appends its own and sends them. Every
party keeps the whole chain; it is the Ricardian contract.

```protobuf
message Section {
  SectionKind kind = 1;
  bytes  body = 2;            // serialised message of `kind` (§4.3)
  bytes  key = 3;             // 32 B signer
  repeated Signature sigs = 4;  // over "ed3k v1 market section" ‖ prev(32) ‖ kind(1) ‖ time(8) ‖ body
  uint64 time = 5;            // Unix time in seconds, set by the signer
}

enum SectionKind {
  SECTION_NONE = 0;
  ORDER = 1;  CONFIRM = 2;  REJECT = 3;  CANCEL = 4;  PAYMENT = 5;
  FULFILL = 6;  COMPLETE = 7;  DISPUTE = 8;  DISPUTE_UPDATE = 9;  RESOLUTION = 10;
  ACCEPT = 11;  REFUND = 12;  FINALIZED = 13;  FAILURE = 14;
}
```

```
order id = H("ed3k v1 market order", key(32) ‖ body)       of the ORDER section; key = buyer key
prev     = 32 zero bytes for ORDER; order id for the section after ORDER;
           then H("ed3k v1 market chain", prev ‖ kind(1) ‖ key(32) ‖ time(8) ‖ body) of the section before
```

- One chain per order, at most 64 *(initial)* sections, at most 8 *(initial)* of them `FULFILL`:
  a vendor can't fill the chain so a `DISPUTE` no longer fits; the 64 bound `DISPUTE_UPDATE`. `prev` binds each section, signer
  included, to all before. **Buyer** = `key` of `ORDER`; **vendor** = `Order.vendor`;
  **moderator** = `Order.moderator`.
- `ORDER`'s `time` = `Order.issued`; when the vendor first takes it, ≤ its clock + 1 h *(initial)*,
  and ≥ its clock − 1 h online, or within 1 h *(initial)* of `MailHead.sent` by mail (mail.md §2
  bounds `sent`). A moderator checks only the order of `time`s. Every later `time` ≥ the `time` before it and ≤ receiver's clock + 1 h *(initial)*.
  A party whose key hides its clock ([`hops.md`](hops.md) §1 **Clock**) signs `time` = max(its reading, the `time` before it);
  `ORDER.issued` = max(its reading, `updated` of the profiles it quotes): rounding never puts it below another party's exact time.
- Receiver appends a section only when: signature valid (`Protocol.md` §10.7 rules), `key` is
  the party the kind allows (table §4.3), kind allowed after the state before it for the order's
  `method`, `time` as above, `prev` = chain hash of a held section (order id for the second).
  `prev` of the last held → appended; of an earlier one → a fork, decided by **Race** below.
  Else `MarketAck.error`, nothing appended. `prev` unknown → `resend`. A section already held
  (same chain hash) → ignored, no `error`: copies arriving again, by mail days later, are
  harmless. `ORDER` also passes the order checks (§4.3).
- **Equivocation.** A fork section whose `key` already signed a held section after its `prev`
  → refused (`error`), not raced: its signer built on the other branch and now signs against
  it. Receiver keeps both as proof for the moderator and a rating reader.
- **Resend answer**: the sections after the asker's `head` when the receiver holds that
  section on its chain; else, the asker on another fork or `head` empty, from `ORDER` on. Then
  `skip` more left out. Asker adds them by the rules above.
- **State** = kind of the last section. Kinds marked *end* close the chain; nothing follows, except
  in `MODERATED` mode (§4.3): a timely `DISPUTE` by the other party after `COMPLETE` or `REFUND`
  (`time` < escrow time over − 48 h *(initial)*), and vendor's `FINALIZED` after a `COMPLETE` whose
  release signatures don't work (`time` ≥ escrow time over).
- **Race**: two valid sections with the same `prev` (e.g. buyer `CANCEL` vs vendor `CONFIRM`, or
  `DISPUTE` vs `REFUND`/`FULFILL`), neither an equivocation:
  - if one is `DISPUTE` and the other is not `DISPUTE`, **`DISPUTE` always wins** regardless of
    chain hash (preventing a party from hash-grinding a competing section to erase an active
    dispute or resolution);
  - otherwise, the one whose chain hash (the `prev` it gives the next section) is lower wins, at
    every party.
  A party holding the losing branch drops it and everything after it. Parties
  learn by `resend` and end on the same chain. For non-`DISPUTE` races this is not fair: the party seeing the other's section
  first can try `time` or text until its own hash is lower. The Race decides the contract chain
  only, never the money: `OFFLINE` after `PAYMENT` (`CANCEL` vs `CONFIRM`) both keys can spend
  the 1-of-2 alone, the coin decides who does first. Money moves only on chain (§5): a party acts on
  a section once the other's `head` (`MarketAck` or `Market`) is that section's chain hash or
  one after it; `have`, a count, can't tell two forks of one length apart. Once the other
  signed a section after it, that branch is its own: forking it back is an equivocation.
- **Escrow time** of an order = the highest of its listings' `escrow_hours`, each
  0 replaced by the coin default first, at least 72 h *(initial)* for `MODERATED`, counted from the `time` of its `PAYMENT`: when the buyer funds the escrow, as the
  coin's timelock (§5) counts. **Escrow time over** = that `time` + escrow time. No deadline
  for the moderator (§9), but after it the vendor can claim alone on the coin, so `FINALIZED`
  may follow an open dispute. The 2-of-3 stays spendable after it too, so `ACCEPT` may still
  follow a `RESOLUTION`: both after escrow time over → Race decides the chain, the coin the money.
  `time` is the signer's, so a back-dated `DISPUTE` gains nothing. `DISPUTE` needs 48 h
  *(initial)* left, the moderator's answer time (§4.3): one opened later leaves the moderator
  no time before the vendor may claim alone.

### 4.3 Sections

Allowed after the state; D = `DIRECT`, O = `OFFLINE`, M = `MODERATED`, none named = all:

| Kind | Signer | After | Body |
|---|---|---|---|
| `ORDER` | buyer | — (first) | `Order` |
| `CONFIRM` | vendor | `ORDER` (D, M); `PAYMENT` (O) | `Confirm`; `mod_rating_key` 32 B, neither an item's `rating_key` nor `Order.mod_rating_key` (M), else empty |
| `PAYMENT` | buyer | `CONFIRM` (D, M); `ORDER` (O) | `Payment` |
| `REJECT` | vendor | `ORDER`; `PAYMENT` (O) | `MarketNote`; *end* |
| `CANCEL` | buyer | `ORDER`; `CONFIRM` (D, M); `PAYMENT` (O) | `MarketNote`; *end*. Receiver checks the state only; buyer MUST NOT sign it after `CONFIRM` once it paid on the coin: the end leaves no `REFUND` |
| `FAILURE` | vendor | `ORDER`; `PAYMENT` (O) | `MarketNote`: order couldn't be processed; *end* |
| `FULFILL` | vendor | `PAYMENT` (D, M); `CONFIRM` (O); `FULFILL` | `Fulfill`; at most 8 per chain (§4.2) |
| `COMPLETE` | buyer | `FULFILL` | `Complete`; *end* (D, O; in M, vendor may still open `DISPUTE` while `time` < escrow time over − 48 h *(initial)*, or sign `FINALIZED` from escrow time over on if the release signatures don't work) |
| `REFUND` | vendor | `PAYMENT` (D, M); `CONFIRM` (O); `FULFILL` | `Payment`; *end* (D, O; in M, buyer may still open `DISPUTE` while `time` < escrow time over − 48 h *(initial)*) |
| `FINALIZED` | vendor | `FULFILL`, `COMPLETE` (its release signatures don't work), `DISPUTE`, `DISPUTE_UPDATE`, `RESOLUTION` (M only), `time` ≥ escrow time over | `Payment`; *end* |
| `DISPUTE` | buyer or vendor | `PAYMENT`, `FULFILL` (either party), `REFUND` (buyer only), `COMPLETE` (vendor only) — all M only, `time` < escrow time over − 48 h *(initial)* | `MarketNote` |
| `DISPUTE_UPDATE` | moderator | `DISPUTE`, `DISPUTE_UPDATE` | `MarketNote`: moderator has both chains |
| `RESOLUTION` | moderator | `DISPUTE`, `DISPUTE_UPDATE` | `Resolution`; refused unless the §5.1 checks pass |
| `ACCEPT` | buyer or vendor | `RESOLUTION` | `Payment` (release signatures); *end*: one party's and the moderator's signatures release the 2-of-3 (§5); after the escrow time also `FINALIZED`, Race decides (§4.2) |

Moderator receives the chain from the party opening `DISPUTE` (that party sends every section
to the moderator, `to` = moderator key) and the other party's on `resend`; both chains from
`ORDER` on must agree up to the dispute, else it decides on the signed sections both share.

- Moderator never agrees ahead: it first learns of the order at `DISPUTE`. It SHOULD answer
  with `DISPUTE_UPDATE` or `RESOLUTION` within 48 h *(initial)* of getting the `DISPUTE`.
- A moderator that never answers leaves the vendor to claim alone after the escrow time.
  Buyer's client SHOULD therefore check before `PAYMENT` that the moderator is reachable: a
  `SUB` or `ANON` record in its coin's directory (§3.2), or an answer to `who` (§4.1).

```protobuf
message Order {
  bytes  vendor = 1;          // 32 B store key
  repeated bytes listings = 2;  // whole listing files ordered from, as published; together ≤ 512 KiB
  repeated Item items = 3;
  PayMethod method = 4;
  string coin = 5;
  bytes  moderator = 6;       // 32 B, MODERATED only; in `moderators` of every listing quoted
  bytes  chain = 7;           // coin-specific: buyer's escrow key, refund address (§5)
  string ship_to = 8;         // address text; the order travels sealed
  string contact = 9;
  MailBox mailbox = 10;       // buyer's, for offline answers
  string link = 11;           // optional open friend link of the buyer's node
  uint64 issued = 12;         // = ORDER section's time
  Price  total = 13;          // as the buyer computed it
  bytes  seed = 14;           // 32 B random, OFFLINE and MODERATED: per-order escrow keys follow from it (§5); else empty
  bytes  moderator_profile = 15;  // MODERATED: moderator's whole profile file as published; fee and escrow key base come from it
  bytes  mod_rating_key = 16;  // MODERATED: buyer's 32 B one-off key to rate the moderator (§6.1); else empty
}

message Item {
  bytes  listing = 1;         // 32 B listing hash (§2.3)
  uint64 quantity = 2;
  repeated uint32 choice = 3; // as Sku.choice
  string shipping = 4;        // Shipping.name ‖ "/" ‖ Service.name
  repeated string coupons = 5;  // codes, checked against Listing.coupons
  bytes  rating_key = 6;      // 32 B one-off Ed25519 key (§6)
  string memo = 7;
}

enum PayMethod { PAY_NONE = 0; DIRECT = 1; OFFLINE = 2; MODERATED = 3; }

message Confirm {
  bytes  chain = 1;           // coin-specific: vendor's escrow key, payment address/script, amount due
  reserved 2;
  Price  total = 3;           // vendor's figure; client shows any difference to the buyer
  bytes  mod_rating_key = 4;  // MODERATED: vendor's 32 B one-off key to rate the moderator (§6.1); else empty
}

message Payment { string coin = 1; repeated string txids = 2; uint64 amount = 3; bytes chain = 4; }  // amount: smallest units of `coin`; chain: signatures, scripts

message Fulfill {
  repeated Delivery delivery = 1;  // one per Item
  bytes  chain = 2;           // vendor's release signatures (OFFLINE, MODERATED), payout address
  string note = 3;
  repeated RatingKeySig rating_sigs = 4;  // first FULFILL only: one per Item, by vendor (§6)
}

message RatingKeySig { repeated Signature sigs = 1; }   // per Protocol.md §10.7

message Delivery {
  string carrier = 1;
  string tracking = 2;
  MailFile file = 3;          // DIGITAL: sealed file, mail.md §3.3; `type` = `blob`
  string text = 4;            // SERVICE / CRYPTO: what was done or sent
}

message Complete {
  repeated bytes ratings = 1; // whole rating files (§6), one per Item the buyer rates; section ≤ 56 KiB (§4.1)
  bytes  chain = 2;           // buyer's release signatures
}

message Resolution {
  uint64 to_buyer = 1;        // smallest units of `coin`
  uint64 to_vendor = 2;
  uint64 to_moderator = 3;
  bytes  chain = 4;           // moderator's signatures
  string text = 5;
  repeated RatingKeySig rating_sigs = 6;  // two, by the moderator: buyer's then vendor's mod_rating_key (§6.1)
}

message MarketNote { string text = 1; }   // at most 4 KiB
```

**Order checks.** Vendor, and moderator on a dispute, refuse an `ORDER` (`MarketAck.error`)
unless:

- each entry of `listings` is a valid listing file (§2.2) whose `key` = `vendor`, not expired
  at `issued`; at most 512 KiB together;
- 1 to 64 *(initial)* items; each `listing` is the hash (§2.3) of one of `listings`, every
  listing quoted by an item; `quantity` ≥ 1; `choice` one index per option, each within its
  values; `shipping` names a `Shipping`/`Service` of that listing (`PHYSICAL`), else empty;
- `rating_key` 32 B, distinct across items;
- `method` set; `coin` in `coins` of every listing; a listing with empty `coins`: vendor only,
  when it first takes the `ORDER`, checks its current profile's `coins`;
- `MODERATED`: `moderator` 32 B, in `moderators` of *every* listing quoted, neither `vendor`
  nor the buyer key (nor either party's on-chain escrow pubkey in `chain`: a 2-of-3 self-escrow
  steals); `moderator_profile` a valid profile file (§2.2) under `moderator`, with
  `moderator` set, `coin` in its `Moderator.coins` with a `CoinChain` and at most one `fee_fixed`, `updated` ≤ `issued`;
  `mod_rating_key` 32 B, not equal to any item's `rating_key`. Else all three empty.
  Vendor only, when it first takes the `ORDER`: MAY `REJECT` a quoted profile older than the
  moderator's current one (§1). A moderator on a dispute skips that: the vendor's `CONFIRM`
  and being listed were consent; the profile it signed binds its fee (§5.1).
- `seed` 32 B fresh random per order for `OFFLINE` and `MODERATED` (MUST NOT be reused across
  orders), else empty.
- Each party SHOULD check escrow timelocks directly on the coin (§5) rather than relying solely
  on self-reported section `time` fields (`PAYMENT.time`, `FULFILL.time`, `DISPUTE.time`), and
  reject a listing with `escrow_hours = 0` unless its coin specification defines an explicit
  default. At most 32 *(initial)* `DISPUTE_UPDATE` sections per order.

Buyer's client SHOULD warn before a `MODERATED` order when `moderator_profile`'s `nodes` share a
key with the vendor's current profile's `nodes`: one node acting for both = one party holding
two of three keys.

Vendor's further checks (stock, coupons, `total`, a quoted listing's `seq` below its current one
for (key, `slug`)) are its own; it answers with `REJECT`. `CONFIRM` binds it to the listings
quoted; a moderator judges by them.
A `Delivery.file` ([`mail.md`](mail.md) §3.3) is shared by the vendor until the buyer's mail
ack for it (mail.md §3.2) or the chain's end, at most 9 days *(initial)* after its `FULFILL`'s
`time`, whether the `FULFILL` went online or by mail: a `MarketAck` comes before the download
and doesn't end it.
`FULFILL` with `rating_sigs` not one per item (first `FULFILL`) or not empty (later ones), or an
entry not valid under `Order.vendor` (§6 layout, `Protocol.md` §10.7 rules), is refused.

## 5. Payment

Coin = its ticker: upper-case ASCII `A`–`Z`, `0`–`9`, 1–16 B, compared bytewise; other entries
ignored (in `coins`, `Moderator.coins`, directory names, `Order.coin`).

Out of ed3k. Per coin a document outside this one (*informative*: OpenBazaar's escrow) fixes
what the `chain` bytes hold, and how per-order keys follow from `CoinChain.chain` and
`Order.seed`. Keys used end up in `Payment.chain` (scripts), so a later profile change alters no
order. Not from the order id: it is public (§6), so anyone could derive a rated order's keys from
the profile, find them on chain and tie the rating to the payment. `seed` travels only in the
sealed `ORDER`.

| `PayMethod` | Money | ed3k carries |
|---|---|---|
| `DIRECT` | buyer pays vendor's address in `Confirm` | address, txid |
| `OFFLINE` | buyer pays a 1-of-2 address (buyer, vendor) while vendor offline; vendor's key from its profile's `chain` | both keys, signatures |
| `MODERATED` | 2-of-3 (buyer, vendor, moderator), vendor alone after the escrow time (§4.2, timelock); moderator's key from `Moderator.chain` of `Order.moderator_profile` | keys, signatures of release, resolution |

- **Where the money sits.** `OFFLINE` and `MODERATED`: in an output on the coin's own chain,
  locked by the escrow script (1-of-2; 2-of-3 with timelock). No node, moderator or ed3k
  record holds it; it moves only by the keys the script names.

- A node MUST NOT move money on a section alone: it checks the chain.
- Credits ([`credit.md`](credit.md)) are no price unit for goods: a transfer burns 10 %, an
  idle holder's balance decays, and their value comes only through the stake token they burn
  for (credit.md §6.7). ed3k keeps payment outside. Credits buy capacity a node delivers over
  the wire: upload slots, hoster fetches ([`proxy.md`](proxy.md)), service calls
  ([`service.md`](service.md)).

### 5.1 Moderator fee

- **Escrowed amount** = `Payment.amount` of the order's `PAYMENT` section.
- **Fee** = `amount` of the `fee_fixed` entry whose `currency` = `Order.coin` (none → 0) +
  ⌊escrowed amount × `fee_permille` / 1,000⌋, at most the escrowed amount; both from
  `Order.moderator_profile`, so a later profile change alters no order's fee. `fee_fixed`
  `amount` is in the coin's smallest units, as `Payment.amount`; `divisibility` only shown. A
  profile with two `fee_fixed` entries for one coin is no valid moderator profile for that coin
  (order checks, §4.3).
- Paid only on a dispute, out of the escrow, as `Resolution.to_moderator`: whose share it comes
  from is the moderator's call, per its `terms`. An order closed without dispute pays none.
- Receiver refuses a `RESOLUTION` (`error`) unless: `to_moderator` ≤ fee; `to_buyer` +
  `to_vendor` + `to_moderator` ≤ escrowed amount (rest = the coin's transaction fee, client
  shows it); `rating_sigs` two entries, valid per §6.1.

## 6. Ratings

- Buyer puts one `rating_key` per item in `ORDER`; vendor signs each in its first `FULFILL`
  (`rating_sigs`), after payment:

  ```
  "ed3k v1 market rating key" ‖ order id(32) ‖ index(4) ‖ listing hash(32) ‖ rating key(32)     index = Item index, big-endian
  ```

  Only buyers of a paid and fulfilled order hold a signed rating key.
- Rating file: `MarketDoc` with magic `ed3krat` 0x01, `key` = rating key, body `Rating`.
- Buyer sends ratings in `COMPLETE`, as many as fit its 56 KiB (§4.1); the rest only in its own
  store set. Vendor adds them to `ratings/` of its store set. Buyer MAY
  also keep them in its own store set, same path: vendor can drop bad ratings from its own set, not from
  others'.

```protobuf
message Rating {
  bytes  vendor = 1;          // 32 B store key
  bytes  order = 2;           // 32 B order id
  uint32 index = 3;           // Item index
  repeated Signature vendor_sigs = 4;  // the rating_sigs entry
  string slug = 5;
  uint32 overall = 6;         // 1..5
  uint32 quality = 7;  uint32 description = 8;  uint32 delivery = 9;  uint32 service = 10;   // 0 = none, else 1..5
  string review = 11;         // at most 4 KiB
  uint64 issued = 12;
  bytes  buyer = 13;          // optional 32 B buyer key, not anonymous
  repeated Signature buyer_sigs = 14;  // by `buyer` over "ed3k v1 market rating buyer" ‖ rating key(32)
  bytes  listing = 15;        // 32 B listing hash of the item; empty for a moderator rating
  uint32 party = 16;          // 0 = item rating; 1 = buyer rates the moderator, 2 = vendor (§6.1); other → ignored
}
```

Reader checks, `Protocol.md` §10.7 rules: `party` 0 (1 and 2: §6.1; other values → rating
ignored); a rating counts only for the store (§6.1: moderator) named in `vendor`,
whichever store set holds it, so a vendor gains nothing by copying another store's 5-star ratings
into its own `ratings/`; `overall` is in `1..5` and
`quality`/`description`/`delivery`/`service` are each in `0..5` (else rating dropped),
`vendor_sigs` valid under `vendor` for (`order`, `index`, `listing`, rating key), `buyer_sigs`
valid when `buyer` set; `slug` only shown, the listing is `listing`. Counts one rating per
(order, index): highest `issued` wins, a tie → the rating file lower in byte order. Note that
publishing a rating in a buyer's own store set links that rating to the buyer's store key even when
`buyer` is left empty.

### 6.1 Moderator ratings

A dispute's two parties rate its moderator: buyer with `Order.mod_rating_key`, vendor with
`Confirm.mod_rating_key`. Moderator signs both in `RESOLUTION` (`rating_sigs`, buyer's first):

```
"ed3k v1 market moderator rating key" ‖ order id(32) ‖ party(1) ‖ rating key(32)     party 1 = buyer, 2 = vendor
```

- Only a party to a resolved dispute holds a signed key: no rating without a `RESOLUTION`,
  whichever end the chain then took.
- Rating file as §6 with `party` set; `vendor` = moderator key, `vendor_sigs` = its
  `rating_sigs` entry; `index` 0, `slug` and `listing` empty; `quality`, `description`,
  `delivery` 0. Sent to the moderator in `Market.ratings` (§4.1); rater MAY keep it in its own
  store set, same path (§2.1).
- Reader checks as §6 with that layout; counts one rating per (order, `party`), same tie rule.
- A client SHOULD show moderator ratings apart from item ratings: they rate judging, not goods.

## 7. What it shows

| To whom | What |
|---|---|
| Anyone | store's profile, listings, ratings; who seeds it; the store key's nodes in `nodes`, hence which stores share a node; by moderator ratings (§6.1) that an order was disputed and who moderated it, linked by order id to the vendor's item ratings of that order |
| Anyone asking `who` | keys the node acts for, unless it leaves some out (§4.1) |
| Anyone with the profile's `link` | the node's address whenever online (friend.md §5); can store false records at its friend place (friend.md §2) |
| Vendor | buyer key, ship-to, contact |
| Moderator | the whole chain of a disputed order |
| Storing nodes | `HEAD`/`KEYWORD` of a store as of any set; mail volume in buckets ([`mail.md`](mail.md) §7) |
| Chain observers | payments; outside ed3k |

- A store that wants its address hidden: nodes in `nodes` reached through paths
  ([`hops.md`](hops.md)), mail only, no `link`.
- `link` in a public profile is an open link anyone holds: false records there cost a client a
  dial; it drops a node not acting for the store (§1). Node counts such a link against its open-link
  limit (friend.md §2) and takes it back when flooded.
- Stores meant to stay apart run on different nodes: `nodes` and `who` link those on one.

## 8. Alternatives considered

| Alternative | Pro | Con |
|---|---|---|
| **Mirror OpenBazaar's JSON/protobuf messages 1:1** | reuse its code | ties to its BIP 32 key layout and IPFS paths; 22 types instead of one chain |
| **Store key = node key** (OpenBazaar) | one key | store can't move; one store per node |
| **Listings as Kad records** | no file per listing | 1 KiB limit; no images; no versions |
| **Payment in credits** | no chain | credits burn on transfer and decay (§5) |
| **Moderator agrees at `CONFIRM`** (signs a section) | moderator known alive before payment | every moderated order waits on a third party online; most orders never see a dispute |
| **Fallback moderator / switching moderator** | a silent moderator doesn't hand the escrow to the vendor | 2-of-3 fixed at funding; switching needs both parties' signatures anyway = a new escrow |

## 9. Open points

- Price/category/region search: crawler or index node service, not specified.
- `chain` formats per coin: separate documents.
- Vendor blocking buyers, moderator add/remove notices (OpenBazaar 16, 17, 19): local policy.
- Self-ratings: a vendor can order from itself under other keys and fulfil; a rating proves an
  order went through the chain, not a sale. Readers weigh by local means (buyer keys, coin
  payments shown).
- Non-delivery can't be rated: rating keys are signed in `FULFILL` only, so a vendor paid
  and never fulfilling gets no rating, even when a `RESOLUTION` goes against it. The moderator
  already signs keys in `RESOLUTION` (`rating_sigs`, §6.1); signing the items' rating keys there
  too would close it.
- A store's ratings are bounded by its set's manifest (65,536 files or 4 MiB, file-set.md):
  some 35,000 ratings. Which to drop beyond: vendor's choice, as any rating it drops.
- License badge ([`credit.md`](credit.md) §6.8): no field in `Profile` yet; a store showing one
  links its credit address to its store key.
- Moderator absence: moderator agrees to nothing ahead, has no deadline beyond §4.3's SHOULD;
  one who never answers lets the vendor take the escrow after the escrow time, as in
  OpenBazaar. Buyer's check before paying (§4.3) only lowers the odds.
- Moderator stake: a moderator puts nothing at risk; cheating costs only listings and ratings
  (§6.1). Locking ED3K ([`credit.md`](credit.md) §6.7) as a bond is a possible lever, not specified.
- Moderator ratings and sock puppets: a vendor can order from itself to rate a moderator it
  runs; same limit as self-ratings above.
- All numbers are first values.
