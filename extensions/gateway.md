# Extension: room gateway (`gateway`)

**Status:** draft 0.3 (2026-12-04: `GwHold.admit`, §3.1; 0.2 of 2026-11-26, from proposal 0.2 of 2026-11-20). Implemented (packmule). Optional in wire version 1.
**Extends:** [`room.md`](room.md) §2, §2.4, §4.1, §4.2, §4.5; [`Protocol.md`](../Protocol.md) §2, §5.1. § = this document unless a document is named.
**Capability:** bit 22, `GATEWAY`. Message types 64 `GwRequest`, 65 `GwEvent` (first two-byte tags). Fields in `RoomItem`, `RoomJoin`, `RoomState`.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Room gateway*.
**Required of every `ROUTER`:** nothing. Of a `ROOM` node that sets `gw` (§3.3): taking delegated items.

"Gateway" here = room gateway; not the HTTP/IPFS gateways of `chaintube.md` and `browser-bindings.md`.

A phone can't be a good room member: it sleeps, its NAT changes, it can't re-store `SUB` every 30 min.
A **gateway** is a public node that holds room membership for a **thin client** (the phone). The
phone keeps its keys:

- Member key stays on the phone. **Posts are signed, and sealed where the room seals, on the phone.**
- Gateway holds a **delegation** the phone signed: it may show presence and the closed-room proof
  for that member key, nothing else. It can't post as the phone.
- **Closed room:** gateway gets `k` (join proof, Kad target), not `g`; key drops stay wrapped to the
  member key. It passes on sealed posts it can't open.
- **Private room:** `k_data` follows from `k`, so the gateway reads posts. Client tells its user.
- **Public room:** nothing to hide.

---

## 1. Session

- Phone dials the gateway like any node (`Protocol.md` §8.3, §9.5), on `ed3k/1`. Gateway sets
  `GATEWAY` in `Hello` (bit 22); a node without it answers `GwRequest` with `Error{UNSUPPORTED}`.
- **One gateway exchange**: phone opens it with `GwRequest{hello}`; gateway answers
  `GwEvent{limits}` or `Error`. Exchange stays open, connection kept alive as for a file stream
  (`Protocol.md` §4.1). After that the phone sends requests, the gateway answers and pushes
  events, all on that exchange. Closing it ends the session, not the account.
- **Account = phone's node key** (the connection's key, T1).
  - First `hello` of a new account carries a key puzzle (§1.1).
  - `limits`: `rooms_max` (16 *(initial)*, = room.md `ROOMS_MAX`), `rate` (posts per minute, 20
    *(initial)*, = room.md §4.4 author rate).
- A gateway MAY drop accounts unused for 30 days *(initial)*: `GwEvent{bye}` if connected.

### 1.1 Account puzzle

`key-puzzle.md` §2 with own inputs; site and family left out (phones move):

```
out = Argon2id(password = account key(32) ‖ gateway node ID(16) ‖ epoch(4) ‖ nonce(8),
               salt = "ed3k v1 gw puzzle", t = 1, m = 65536 KiB, p = 1, tag length = 32, version = 0x13)
valid ⇔ first n bits of out are zero        n from `GwLimits.puzzle_bits`, 0 = none asked
```

Nonces count from 1; 0 = none. Epoch and acceptance window as `key-puzzle.md` §2.1. A new account whose `hello` lacks a valid
solution gets `GwEvent{limits}` with `puzzle_bits` and nothing held, and asks again.

## 2. Messages

```protobuf
message GwRequest {           // type 64, phone → gateway; exactly one of 2–8 set
  uint32       seq = 1;       // echoed in the answer's `re`; 0 = no answer wanted
  GwHello      hello = 2;
  GwHold       hold = 3;
  bytes        release = 4;   // 16 B room
  GwPost       post = 5;
  GwSince      since = 6;
  bytes        members = 7;   // 16 B room: answer carries held presences
  GwKeyAck     key_ack = 8;
}

message GwHello {
  fixed64 nonce = 1;          // puzzle solution, §1.1; 0 = none
  uint32  epoch = 2;
  string  agent = 3;          // at most 64 B
  string  push = 4;           // UnifiedPush endpoint URL (§5), at most 512 B; empty = none
}

message GwHold {              // also renews: a hold of a held room replaces delegation and nick
  bytes  key = 1;             // 32 B room key
  bytes  id = 2;              // 1–16 B
  bytes  k = 3;               // 32 B, private and closed room (room.md §1.2); never `s`
  GwDelegation delegation = 4;
  string nick = 5;            // at most 64 B, for delegated presence
  uint64 since = 6;           // phone's last post time of this room; history after it follows
  RoomItem admit = 7;         // closed or `moderated` room: member's admit (room.md §2.2), if it has one   §3.1
  bool   invites = 8;         // `invites` of the delegated presence (room.md §2.7)
}

message GwPost {
  bytes    room = 1;          // 16 B
  RoomItem item = 2;          // a post, signed by the member key on the phone
}

message GwSince { bytes room = 1; uint64 time = 2; }
message GwKeyAck { bytes room = 1; uint64 gen = 2; }   // closed room: phone holds g of `gen`

message GwEvent {             // type 65, gateway → phone
  uint32 re = 1;              // seq of the request answered; 0 = pushed
  GwLimits limits = 2;
  bytes  room = 3;            // 16 B, with items
  repeated RoomItem items = 4;   // anything a room neighbour would send: posts, presence, info, admits, bans, KeyDrops
  repeated bytes removed = 5; // 16 B post ids dropped (ban, room.md §2.3)
  Error  error = 6;           // a refused request
  string bye = 7;             // account dropped; reason, at most 128 B
}

message GwLimits {
  uint32 rooms_max = 1;
  uint32 rate = 2;
  uint32 puzzle_bits = 3;     // 0 = no puzzle asked
}
```

| Request | Answer (`GwEvent` with `re`) |
|---|---|
| `hello` | `limits` |
| `hold` | `room`, `items`: room info, admits, bans, presences, KeyDrops, history after `since` |
| `release` | empty; gateway leaves room unless another account holds it |
| `post` | empty, or `error` |
| `since` | `room`, `items`: held posts with `sent` ≥ `time` minus 1 h (room.md §4.3) |
| `members` | `room`, `items`: held presences |
| `key_ack` | empty |

Refusals: `Error{BUSY}` over `rooms_max` or `rate`; `DENIED` for a banned member key, a
delegation failing §3.1, or an account without puzzle; `MALFORMED` per `Protocol.md` §5.6.

## 3. Delegation

```protobuf
message GwDelegation {
  bytes  room = 1;            // 16 B (room.md §1.2)
  bytes  member = 2;          // 32 B member key
  bytes  gateway = 3;         // 32 B gateway's node key
  uint64 issued = 4;
  uint64 not_after = 5;       // ≤ issued + 7 d (initial)
  repeated Signature sigs = 6;  // by `member`, over "ed3k v1 room delegation" ‖ room(16) ‖ member(32) ‖ gateway(32) ‖ issued(8) ‖ not_after(8)
}
```

### 3.1 Valid

Signature valid under `member`; `not_after` in the future and ≤ `issued` + 7 d; `issued` not more
than 1 h ahead (clock tolerance, room.md §2); `room` = this room; member not banned (room.md §2.3),
and in a closed or `moderated` room admitted. A gateway new to such a room holds no admits yet:
phone passes the member's admit in `GwHold.admit`, checked as a room item (room.md §2); an
`admit` whose body is no `Admit` of `delegation.member` = `MALFORMED`. Without it, and without
room info held, gateway checks bans only and leaves the rest to its neighbours. A node holds the delegation of latest `issued` per
member key: phone moving to another gateway voids the old one by renewing at the new one.
A ban of the member ends every delegation of it. Phone renews at every connect.

### 3.2 What it lets the gateway do

- **Delegated presence.** `RoomItem` gains

  ```protobuf
  GwDelegation delegation = 4;  // in RoomItem: body is a presence signed by delegation.gateway
  ```

  With `delegation` set: body MUST be a `Presence`; `key` = `delegation.member`; `sigs` by
  `delegation.gateway` over the usual item input (room.md §2). A node checks §3.1 and the
  signature under `delegation.gateway`. Form (sizes, `room`, `not_after` ≤ `issued` + 7 d) or a signature
  failing = signature failure (room.md §4.4); over or ahead = time check; member banned or not admitted =
  dropped by a rule: no fault of neighbour, which may not have known. It counts as
  that member's presence (room.md §2.4 rules, rate per member key) until `not_after`. Any other
  body with `delegation`, of an unknown kind too, fails content check (a later kind needs its own mark like `gw`, §3.3). **Posts never carry a delegation.**
- **Delegated closed-room proof** (room.md §4.2 steps 2–3).

  ```protobuf
  GwDelegation delegation = 9;  // in RoomState: with member and member_proof
  ```

  With `delegation` set: `member` = `delegation.member`; `member_proof.sig` by the sender's node
  key, which MUST equal `delegation.gateway` (the connection's key, T1). Receiver checks §3.1,
  then proof as room.md §4.2. So a gateway joins new neighbours while the phone sleeps.

### 3.3 Who takes delegated items

A node predating this extension would read a delegated presence as a bad signature and refuse the
neighbour for 24 h (room.md §4.4). So:

```protobuf
bool gw = 8;                  // in RoomJoin and in RoomState: I take delegated items (gateway.md §3.3)
```

- A node sets `gw` in its `RoomJoin` and first `RoomState` when it implements §3.2.
- It passes delegated presences on only to neighbours that set `gw`; to others, nothing.
- A gateway joins a closed room with a delegated proof only at a peer whose first `RoomState`
  set `gw`; elsewhere it closes the exchange and looks further.
- Client marks a delegated presence "via gateway" (shown, not hidden).
- Invites (room.md §2.7) are opened on the phone. A gateway holding the new private room reads it
  like any private room; client tells its user.

## 4. Gateway duties

- **Verify before passing on.** A post from the phone passes every check of room.md §2.5 and §4.4
  at the gateway first; a failing one is answered `error`, never sent to neighbours (they would
  refuse the gateway for 24 h).
- **Membership:** joins, `SUB` re-store (room.md §5), neighbours (room.md §4.5) as any member.
  Several accounts holding one room share one membership; in a closed room the gateway shows one
  member key per neighbour exchange, any of its admitted ones.
- **Room limit.** room.md §4.5's 16 rooms don't bind a gateway: it is in at most `rooms_max` rooms
  per account, overall its own limit.
- **History** is room.md §4.3 history: `keep_hours`/`keep_posts` of room info, sealed stays sealed.
  A gateway MAY keep less than room info asks.
- **Closed room keys.** Gateway passes on `KeyDrop`s as any node lacking `g`. New generation: it
  pushes the drop to the phone; phone unwraps `g`, posts under it, sends `key_ack`; gateway then
  sets `gen` in delegated presences.
- Gateway forgets an account's member keys and delegations on `release` and when they end.

## 5. Push while the phone sleeps

Out of band and optional:
- Gateway MAY POST "room has new posts" (no content, no room id) to the `push` endpoint
  (UnifiedPush). APNs/FCM need operator credentials: each operator's matter, not this extension's.
- Without push the phone sends `since` on wake (iOS background fetch, Android WorkManager).
- 1:1 messages while asleep: `mail.md` (offline messages), no gateway needed.

## 6. Alternatives considered

- **Own ALPN `ed3k-gw/1`** (0.1): a second connection to the same node (`Protocol.md` §4.6
  host-ALPN rules), no `Hello` caps for discovery, a separate message namespace. Rejected.
- **gRPC (tonic) front:** tokio and hyper in a sans-I/O crate, a second TLS identity, no hole
  punching. Kept as a possible optional front in `packmule-node` for third-party clients.
- **Phone as a short-lived leaf member:** works today in the foreground (`NO_ROUTER`, `ROOM` +
  `PUBSUB` only), gets nothing while asleep beyond room history. Fallback when no gateway is
  reachable.
- **Gateway holds member keys:** simpler, but the operator could post as the user. Rejected.
- **Phone signs every closed-room proof** (0.1 `sign` event): gateway can't join a neighbour while
  the phone sleeps. Replaced by the delegated proof.
- **Pre-signed presences:** cover at most ~75 min (presence ≤ 15 min, `issued` ≤ 1 h ahead).

## 7. Open points

- Discovery: bit 22 in `Hello`; a mark in node lists (`bootstrap.md`) or a link form?
- Gateways cost bandwidth with no reward: tie to `credit.md` (paid hold per room-month)?
