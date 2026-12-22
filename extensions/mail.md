# Extension: offline messages (`mail`)

**Status:** draft 0.10 (2026-11-28, audited nine times). Implemented (packmule). Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §10.1, §10.3, §13.1, §13.2; [`friend.md`](friend.md) §1; [`chat.md`](chat.md). § = that document unless this one is named; "§n here" = this document.
**Capability:** none. Record kind 16 `MAIL`. One field in `Store`, two in `KadAnswer`; `mb` in `ed3k:friend` links.
**Required of every `ROUTER`:** storing and returning the record kind `MAIL` (§4 here). The rest is optional.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Offline messages*.

Chat ([`chat.md`](chat.md)), rooms and every request/answer message need both nodes online.
A message for an offline node is stored in Kad as **sealed records** until the recipient comes
online and fetches it.

- **Recipients share a place.** Records go to a **bucket**: the target of every recipient whose
  mailbox hash starts with the same `b` bits, changing daily. A storing node, or someone
  watching the target, sees that *someone* in the bucket got mail, not who. A recipient fetches
  the whole bucket and opens what it can.
- **Large messages are split.** One record holds ≤ 962 B of message; a message spans up to 64
  records (≈ 58 KiB). Larger payloads go into a sealed file whose root and key travel by mail
  (§3.3 here).
- **Records look alike.** Every record is exactly 1,024 bytes, sealed to a one-off X25519 key,
  stored one per `Store` at random times: a storing node can't tell part from part by content.

Idea: OpenBazaar's offline messages (pointer under a 14-bit prefix of the recipient's hash,
NaCl box, push nodes holding the data). Here the data itself is the record; no third party
holds a mailbox ([`docs/openbazaar-comparison.md`](../docs/openbazaar-comparison.md) §3).

---

## 1. Mailbox

Mailbox = an Ed25519 key whose private key the recipient holds (node key, or a key of its own
like a store key, [`market.md`](market.md) §1) and a bucket width `b`, 0 to 16.

```
box    = H("ed3k v1 mail box", key)[0..2)                                   16 bits, big-endian
bucket = box with all bits after the first b set to 0
target = H("ed3k v1 mail target", b(1) ‖ bucket(2) ‖ period(8))[0..16)     period = Unix time / 86400, rounded down, big-endian
```

- `b` = 0: one bucket for every recipient. `b` = 16: about one recipient per bucket, no hiding.
- Recipient announces `key` and `b` with its contact: `mb=<b>` in its `ed3k:friend` link (§6
  here), `MailBox` in a store profile ([`market.md`](market.md) §2.2). Unknown `b` → sender
  uses 8 *(initial)*. A node fetches `b` = 8 only while it honours a link of its own without
  `mb` (§6 here) or announced 8 within 16 days: `b` = 8 targets aren't read by every node.
- **Choosing `b`.** Recipient keeps its bucket around 64 to 1,024 *(initial)* records per day:
  above → announce `b` + 1, below → `b` − 1, at most one change per 7 days. Counts known from
  its own fetches (§5 here). Changing reaches profiles and `reply` (§2 here) only.
- **Old `b` in senders' hands.** A link's `mb` is that link's for good: recipient fetches the
  `b` of every link it handed out and still honours, whatever it announces now. Otherwise
  recipient fetches every `b` it announced within 16 days *(initial)*: a sender may still use
  it 7 days on, and its mail is fetched 9 days (§5 here). Same for a `MailBox` it signed into an
  order (`Order.mailbox`, [`market.md`](market.md) §4.3): fetched until 9 days after that
  order's chain ended in the fetcher's view (a Race may still turn the end, `market.md` §4.2).
  A sender takes `b` from, newest first: `reply` of the recipient's last mail if that mail is at
  most 7 days old and its `from` is the mailbox key mailed to, an order's `mailbox`, a profile
  ([`market.md`](market.md) §2.2) read within 24 h *(initial)*, a link; a profile older than
  that is read again before mailing.
- **Spill.** A record judged not stored (`Protocol.md` §10.8 **Publisher**: closest set and
  further nodes, `BUSY` and `DECLINED` ignored) with at least one `FULL` (§4 here) → sender
  stores it under the target of
  `b` + 1 (same `box`, so the recipient's sub-bucket); same outcome there → `b` + 2. Never
  beyond 16: `b` = 15 spills to 16 only, `b` = 16 not at all. Recipient fetches the `b` + 1 and
  `b` + 2 targets when any node answering for the `b` target, in the lookup or a search, set
  `spill` (`Protocol.md` §10.8); the lookup is of kind `MAIL` (§5 here), so answers carry it.

## 2. The record

```
plain  = len(2) ‖ serialised MailPart ‖ zero bytes up to 964 B          len = size of the serialised message, big-endian
k_mail = H("ed3k v1 mail", X25519(e's private key, recipient's public key) ‖ e ‖ key)     key = recipient's 32-byte Ed25519 key
sealed = e(32) ‖ nonce(12) ‖ ChaCha20-Poly1305(k_mail, nonce, plain)     RFC 8439, 16-byte tag, empty associated data; 1,024 B
```

- `e`: X25519 key made for this one record; new `e` and `nonce` per record, parts included.
  Recipient's key converted per `Protocol.md` §6.4; MUST refuse an all-zero shared secret.
- Same construction as a friend request ([`friend.md`](friend.md) §3), other domain strings,
  larger size. Serialised `MailPart` ≤ 962 B.

```protobuf
message MailPart {
  bytes    msg = 1;           // 16 B random message id, same in every part
  uint32   index = 2;         // 0 .. count − 1
  uint32   count = 3;         // 1 to 64, same in every part
  bytes    data = 4;          // this part's slice of the payload, in index order
  MailHead head = 5;          // part 0 only
}

message MailHead {
  bytes    from = 1;          // 32 B Ed25519 key of the sender
  uint64   size = 2;          // payload bytes, all parts together
  bytes    hash = 3;          // 32 B H("ed3k v1 mail payload", payload)
  uint64   sent = 4;          // Unix time in seconds
  string   type = 5;          // payload type, at most 64 B (§3 here)
  optional uint32 reply = 6;  // `b` of the sender's mailbox under `from`; absent = sender takes no mail
  repeated Signature sigs = 7;  // by `from`, over the layout below
}
```

Signed layout:

```
"ed3k v1 mail signature" ‖ to(32) ‖ msg(16) ‖ count(1) ‖ size(8) ‖ hash(32) ‖ sent(8) ‖ reply(1) ‖ len(type)(1) ‖ type
```

`to` = recipient's mailbox key; `reply` = 0xFF when absent. `to` in the signature: recipient
can't reseal a signed message to a third key and pass it off as sent there. `sent` from a key
other than the node key follows [`hops.md`](hops.md) §1 **Clock**: its exact clock would tie the
key to the node.

**Recipient**, per record:

1. Drops `sealed` not 1,024 B, failing tag, `len` above 962, `MailPart` not parsing.
2. Drops part with `msg` not 16 B, `count` 0 or above 64, `index` ≥ `count`, `head` on
   `index` ≠ 0 or missing on 0.
3. **Verify part 0 immediately.** When part 0 (`index == 0`) arrives, immediately verify `head`:
   `from` is 32 B, `sigs` verifies under `from` per `Protocol.md` §10.7 **Signatures**, `type` ≤
   64 B, `reply` ≤ 16, `sent` is neither more than 9 days old nor more than 1 h *(initial)* ahead,
   and `from` passes local sender policy; drop part 0 immediately on any failure. Collects parts
   of verified part-0 messages by `msg` for up to 9 days *(initial)*, at most 4,096 *(initial)*
   incomplete messages and at most 32 MiB *(initial)* total buffered bytes (oldest dropped first);
   first part with a (`msg`, `index`) wins, later copies ignored; part whose `count` differs from
   the kept part 0 → dropped. Parts with `index > 0` arriving before part 0 are held in a separate
   short-TTL orphan buffer (24 h *(initial)*, at most 1,024 parts / 1 MiB, oldest dropped first)
   so unauthenticated `index > 0` floods can never evict verified in-progress messages.
4. All `count` parts present → payload = `data` in `index` order. Drops message when length ≠
   `size` or `H("ed3k v1 mail payload", payload)` ≠ `head.hash`.
5. Shows / hands on each (`from`, `msg`) once. Remembers delivered (`from`, `msg`) 10 days:
   longer than the `sent` window plus clock allowance, so a late copy is never shown twice.

Which senders it accepts: local policy, as for chat.

## 3. Payloads

`type` names the payload. Unknown type → message dropped after the checks of §2 here (still
acknowledged, §3.2 here). Type `chat`: `from` MUST be the sender's node key (chat.md §2: sender
= node ID), and the `Chat` keeps the size limits of chat.md §2; else message dropped.

| `type` | Payload | Defined in |
|---|---|---|
| `chat` | serialised `Chat` ([`chat.md`](chat.md) §1); `id` is the chat's replay id | §3.1 here |
| `ack` | serialised `MailAck` | §3.2 here |
| `file` | serialised `MailFile` | §3.3 here |
| `market` | serialised `Market` ([`market.md`](market.md) §4) | [`market.md`](market.md) |
| `blob` | a file for the user, saved as `MailFile.name`, never parsed; as `MailFile.type` only, a message of type `blob` is dropped | §3.3 here |

Further types: names without `.` are registered in this table only; others are written
`<domain or extension>.<name>` by the extension using them.

### 3.1 Chat

A `Chat` that can't be sent (no connection to the friend, [`friend.md`](friend.md) §4) MAY go
by mail, also one sent online without `ChatAck` back (it may have arrived). Receiver shows it
as chat from the node `from` (§3 here). Same (sender, `id`) by chat and mail → shown once: a
node taking mail remembers (sender node key, `id`) of chats taken online, as of mailed ones,
10 days (`chat.md` §2 keeps them 10 min); at most 4,096 *(initial)* per sender, oldest
forgotten first, and only of senders it accepts chat from.

### 3.2 Acknowledgement

```protobuf
message MailAck {
  repeated bytes msgs = 1;    // 16 B ids of messages delivered (§2 here step 5); at most 64
}
```

Recipient answers every accepted, delivered message (passing step 5 and local sender policy;
blocked or policy-refused senders MUST NOT be acknowledged, preventing presence oracles and
8-node Kad store amplification) whose head has `reply`: by mail to `from` with that
`b`, collecting ids for up to 1 h *(initial)*; or not at all when it reaches the sender online
first and the app protocol acknowledges there (`ChatAck`, `MarketAck`). An ack is never acked. Sender takes a
`MailAck` only from the key it mailed to (its `MailHead.from` = that message's `to`); other ids ignored.
A message pointing at a sealed file (type `file`, or a `Market` with `Delivery.file`) is acked
only once the file is downloaded or given up: the ack ends the sharing (§3.3 here).

### 3.3 Large payloads

Payload above 64 parts' room → sender seals it as hidden-set sealed data
([`hidden-set.md`](hidden-set.md) §2: `nonce(12) ‖ ChaCha20(key, nonce, …)`) under a fresh
32-byte key, shares the sealed file, mails its root. No tag needed: root is in a signed message.

```protobuf
message MailFile {
  bytes  root = 1;            // 32 B root of the sealed file
  uint64 size = 2;            // size of the sealed file, nonce included; 12 to 2^38 + 12 (hidden-set.md §4.2)
  bytes  key = 3;             // 32 B key it is sealed with
  string type = 4;            // payload type of the opened file, as MailHead.type, or `blob`; not `file` or `ack`: message dropped
  string name = 5;            // optional, at most 255 B
}
```

Sender shares the sealed file as a sealed member ([`hidden-set.md`](hidden-set.md) §4.3):
`SOURCE` records for its root only (`Protocol.md` §10.3), no `KEYWORD` or `MEMBER`, not in
`Browse`, named on the wire by its root; until acked or 9 days after `sent` (in a `Market`:
[`market.md`](market.md) §4.3); `from` may be a key no one can dial. Recipient downloads the root as any file, opens it, handles it as a payload of `type` (rejecting
`size < 12`, and enforcing each parsed payload type's size cap — e.g. `chat`/`market` — before
downloading). Downloading directly from `SOURCE` exposes the recipient's IP address and node ID to
the sender; a recipient hiding its address (such as a [`market.md`](market.md) hidden store or
buyer) MUST fetch `MailFile` over a [`hops.md`](hops.md) path under its anonymous key. Needs the
sender online while the recipient downloads. A `blob` is offered to the user to save, name
sanitised as a download's. Recipient MUST NOT share the sealed file nor the opened copy: its
`SOURCE` record beside the sender's at the root's target would link the two nodes.

## 4. Storing node

```protobuf
// in enum Kind (Protocol.md §10.3):
MAIL = 16;

// in Store (Protocol.md §10.3):
repeated bytes mail = 15;     // MAIL: each exactly 1,024 B; any other length: REJECTED

// in KadAnswer (Protocol.md §10.3):
repeated bytes mail = 24;     // answer to a search of kind MAIL
fixed64 mail_epoch = 25;      // MAIL search: random, fixed while this node holds the target; 0 = none held
```

Every `ROUTER` stores, checks and returns `MAIL` (`Protocol.md` §10.3). Unsigned, like
`FRIEND`; `signer` ignored.

- **Check:** size only. `sealed` ≠ 1,024 B → `REJECTED`. Can't read it.
- **Identity:** record = its bytes. Same bytes again under a target → `STORED`, checked before
  any limit; nothing changes, counts for no host, site or limit again. No replacing: records
  only come and expire. A record counts for the host and site that first stored it.
- **Limits**, in this order: address limits first ([`ip-diversity.md`](ip-diversity.md)
  §2.4), per host 256 and per site 512 under one target, then per host and site over all
  targets (a target is any 16 bytes, a node can't tell a real bucket), `REJECTED` beyond; then
  4,096 *(initial)* records per target, `FULL` after (`spill` set, `Protocol.md` §10.8). A
  `Store` of 256 records (`Protocol.md` §10.3) = 256 KiB.
- **Lifetime:** a storing node can't read `period` from the target. Each `MAIL` record lives for
  8 days *(initial)* after **its own arrival time** at this node (never shortened by an earlier
  record stored under the same target, preventing 1-KiB pre-seeding wipes).
- **Order and `mail_epoch`:** records are kept in arrival order. `mail_epoch` is a random non-zero
  64-bit value chosen when a target starts holding records and MUST be rotated to a new random
  non-zero value whenever any held record is removed or omitted from the sequence — including
  individual head-record expiry pruning, policy declining (`Protocol.md` §10.3), or a restart that
  did not persist `(mail_epoch, arrival_order, expiry)` together — so recipients holding an
  `offset > 0` reset to `offset = 0` and never silently skip new mail. A storing node SHOULD batch
  pruning of expired head records (e.g. hourly) so `mail_epoch` does not rotate on every single
  second.
- **Search:** of a `Query` only `offset` read. Answer: up to 256 *(initial)* records from
  `offset` on in arrival order, `more` when further ones remain; `mail_epoch` always set.
  Deviates from the paging order of `Protocol.md` §10.3, as this document may.
- **Pages:** a node answers every page of a `MAIL` target asked for (16 for a full one),
  within its request rate (`Protocol.md` §10.3): a recipient reads the whole bucket, a node
  stopping early hides mail.
- Kad only: a client stores and fetches `MAIL` at the closest set, never at an index node
  (`Protocol.md` §11); an index node acting as a Kad node keeps `MAIL` no longer than its lifetime.

**What it learns:** a sender's connection (node ID, address), a bucket's daily volume, a
reader's address. Not who the mail is for. Whether two records belong together only from
timing and the storing connection (§7 here).

## 5. Sending and fetching

**Sender**

1. Splits payload into parts (data ≤ 962 B less `MailPart` and, part 0, `MailHead` overhead),
   seals each (§2 here). Per target and round: one lookup of kind `MAIL`, contacts only, R = 8,
   M = 9 (`Protocol.md` §10.4); then each record in its own `Store` to every node of that
   closest set, at a random time within 1 h *(initial)*; further nodes per `Protocol.md` §10.4
   **Declined stores**; outcome per record over those answers. Spill per record (§1 here). A record no node took because of host or site limits (`REJECTED`, §4
   here) is never stored again from the same address: sender tells the user it failed, or
   stores it from another address it has. A record judged neither stored nor refused
   (`Protocol.md` §10.8 **Publisher**: none answered, only `BUSY`, or fewer than 4 declining) is
   stored again after 10 min *(initial)* as there, at most 3 times, then waits for step 2; the
   3-try cap is this document's. Declined by ≥ 4 nodes: waits for step 2. Nodes that answered
   `DECLINED` are not asked in these retries.
2. Re-stores the *same* records under the *same* target every 12 h *(initial)*, each in its own
   `Store` at a random time, so nodes newly responsible get them, until acked (§3.2 here) or 8
   days after the first store. Never reseals: a reseal is a new record the recipient would open
   twice.
3. SHOULD store from a connection whose key is not its mailbox key nor its usual node key: a
   leaf key used for mail only, new per store round *(recommended)*. Storing node then sees an
   address, no lasting identity. Sender's identity is inside, for the recipient only. Re-stored
   bytes are the same, so a node seeing both rounds links their keys (§7 here). A sender hiding
   its address MAY store through a path ([`hops.md`](hops.md) §4.1): one `HopLookup` per
   record, the `Store` in its request (store R = 8), outcome over its answers as in step 1, no
   further nodes. Counts at the last hop's address: `REJECTED` → another path, never the same
   last hop.

**Recipient**

1. Fetches at start and every 30 min *(initial)* while online: every bucket target of the last
   9 days (a record stored on its target's last day lives 8 days more), for each mailbox (key,
   `b`) of §1 here: every key it takes mail under (node key, store keys, an order's `mailbox`
   until 9 days after its chain ended), each with every `b` of §1 (announced within 16 days, of a
   link it honours, `b` = 8 where §1 says); spill targets where flagged. Per target: a lookup with `kind` = `MAIL`, no `search`
   (contacts only, with `spill`, `Protocol.md` §10.3), run with a store's R = 8 and M = 9
   (`Protocol.md` §10.4), then searches of kind `MAIL` at every node of that closest set: a store
   succeeds on one `STORED` (`Protocol.md` §10.8), so a record may sit at one of the 8 only.
   A responsible node of the set answering `mail_epoch` = 0 while another holds records (it may
   decline `MAIL`) → also searches the 4 *(initial)* next responsible nodes, as a sender's
   further nodes (`Protocol.md` §10.4 **Declined stores**).
2. Per (node, target) remembers `mail_epoch` and records read. Same epoch → asks with `offset`
   = records read; other epoch → from 0. Pages on while `more`. Merges records of all nodes by
   their bytes.
3. Opens each new record (§2 here); one X25519 per record. 4,096 records ≈ 4 MiB, well under a
   second of key agreement.
4. Fetching a whole bucket is the hiding: MUST NOT fetch only part of a target for being
   uninteresting, and SHOULD fetch at its fixed interval whether or not it expects mail.

## 6. Links

`ed3k:friend` ([`friend.md`](friend.md) §1) gains:

```
mb=<b, decimal 0 to 16>
```

Holder of the link may mail the node under its `key`. Link invalid when `mb` repeated, not
decimal, or above 16. Absent = node announced no mailbox; a sender MAY still try `b` = 8, read while the node
honours that link and takes mail (§1 here).

## 7. What it shows

| To whom | What |
|---|---|
| Storing node of a bucket target | sender's connection; that someone among the bucket's recipients got that many records today; readers' addresses |
| Someone knowing a recipient's key | its bucket, so when its bucket gets mail; with small `b` that says little |
| A recipient | sender's key (signed), sending time, payload |
| Someone taking the recipient's private key later | all mail still stored. No forward secrecy, as for a friend request |
| Anyone the recipient shows a message to | proof of what `from` sent to `to`: signed, not deniable, as a friend request |

- Reader's address at the storing node is the weak point: daily target → different nodes per
  day. A path ([`hops.md`](hops.md)) can't carry the fetch of §5 here (`HopLookup` searches
  R = 4, answers name no node, so no per-node `mail_epoch`): hiding the reader's address is an
  open point (§9 here).
- Traffic analysis: a sender storing 40 parts within the hour and a recipient fetching soon
  after in a bucket of three recipients is a hint; so is one connection storing many records.
  Wider bucket, one record per `Store` at random times, fixed fetch interval help.
- Re-stores carry the same bytes: a storing node seeing both rounds links the two leaf keys,
  and so the sender's rounds; not the sender's identity.

## 8. Alternatives considered

| Alternative | Pro | Con |
|---|---|---|
| **Target per recipient** (`H(key ‖ day)`) | recipient fetches its own mail only | storing node and watchers see exactly who gets mail and how much |
| **Pointer record + data at mailbox hosts** (OpenBazaar) | small record, any payload size | someone must run always-on hosts; recipient trusts them for delivery; second protocol |
| **Signed records** | storing node rejects junk | signature reveals sender to every storing node |
| **Hint per record** so recipient opens only its own | less decryption | any hint the recipient can test needs the same X25519; one fixed per recipient links its records |
| **Records of varying size** | small messages cheap | size tells parts and senders apart |
| **Delivery through friends' nodes** (Briar mailbox) | no Kad load | needs a friend online; strangers (a buyer) have none |

## 9. Open points

- Spam filling a bucket to `FULL`: costs 8 sites per target per day; spill helps two levels (`b` + 1, `b` + 2), so 24 sites.
  A per-sender proof of work, or a deposit, would cost honest senders too.
- Mail from senders without `reply`: one-way only.
- Fetching through a path: needs a `MAIL` mode in `HopLookup` (R = 8, node and `mail_epoch` per
  answer, one node per page).
- All numbers are first values.
