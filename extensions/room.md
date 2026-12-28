# Extension: rooms (`room`)

**Status:** draft 0.3 (2026-11-18: media, other small files, owner-set history, §2.6, §4.6; 2026-11-29: listed and recommended rooms, §5.1, §5.2; private chat invites, §2.7; 2026-12-01: edits and retractions, §2.8; 2026-12-14: a moderator's retractions, §2.8; 2026-12-15: member key clock, §1.1; older generation's window, §3.2; 2026-12-28: room secret, `k_data` closed to a gateway, §1.2; ban keeping posts, §2.3). Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §10.3 and §13, [`chat.md`](chat.md), [`pubsub.md`](pubsub.md) §2 and §5, [`live.md`](live.md) §10. § = this document unless a document is named.
**Capability:** bit 19, `ROOM`. Message types 42, 43, 66 and 67. `ed3k:room` links. Room list file format (§5.1).
**Required of every `ROUTER`:** nothing. Rooms use record kind `SUB` of [`pubsub.md`](pubsub.md) §5, which every `ROUTER` already stores.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Rooms*.

Chat ([`chat.md`](chat.md)) carries a message from one node to one other over a connection
between them. A **room** carries posts among many members.

- Members form a mesh, like topic subscribers ([`pubsub.md`](pubsub.md) §2); each keeps a few
  neighbours and passes on what it verified.
- Every post is **signed by its author**; a post relayed via others is still the author's and
  nobody on the way can change it.
- Each member signs with its own **member key** for that room, never its node key; its posts
  aren't tied to what its node shares, nor to its other rooms.
- Members keep posts of the **last day**, or as long as owner sets (up to 30 days), and give
  them to a member joining or coming back. Only room members keep them: no Kad node and no
  stranger stores a post.
- A post MAY carry an **image or video**, or where owner allows **another small file** (§2.6),
  fetched from room neighbours only.
- A member taking **invites** can be invited by another member to a private room of their own (§2.7).
- Owner names **moderators**: they admit and ban members, and in a closed room hand out keys.
- A room is **public**, **private** or **closed**:

| Form | Link holds | Who joins | Posts are | Removing a member | Section |
|---|---|---|---|---|---|
| **Public** | room key, `id` | anyone with link | signed, inside transport only | a ban; member's posts dropped or kept | 1.3 |
| **Private** | and a secret | anyone with link | sealed with a key from secret | a ban, as in public; it keeps secret | 3.1 |
| **Closed** | and a secret | members a moderator admitted | sealed with a changing key | a ban and a new key; member reads no later post | 3.2 |

Mesh and member search: [`pubsub.md`](pubsub.md). Secret, its proof and hourly moving target:
private channels ([`live.md`](live.md) §10). Showing admission follows the passes of
[`subscription.md`](subscription.md) §5.2 and §6.3.

---

## 1. The room

### 1.1 Keys

| Key | Who holds it | Signs |
|---|---|---|
| **room key** | owner | room info (§2.1); also admits, bans, keys (§2.2, §2.3, §3.2) |
| **member key** | each member, one per room | its presence and posts (§2.4, §2.5) |
| **moderator** | member whose member key room info lists | admits, bans, keys |

- All three Ed25519; signature rules of [`Protocol.md`](../Protocol.md) §10.7.
- **Room key MUST NOT be a node key** ([`Protocol.md`](../Protocol.md) §6.1). It SHOULD be
  a key of its own, like a channel key ([`live.md`](live.md) §1.1): room then outlasts node
  and doesn't name it.
- **A member key MUST NOT be a node key, nor a room key.** Client makes a new one per room joined
  and SHOULD NOT use one key in two rooms, per [`subscription.md`](subscription.md) §5.1:
  neighbours of one room would learn the others.
- Owner posts like any member, with its own member key; it may list that key as moderator. In a
  closed or `moderated` room a key not in `mods` needs an admit (§2.2), which owner signs with
  room key: when making such a room, and when a room info turns room closed or
  `moderated`, together with that room info.
- **Member ID** = `H("ed3k v1 node id", member key)[0..16)`, computed like a node ID. Names a
  member in a wrap (§3.2), the permanent ban list (§2.1) and a filter list
  ([`filter-list.md`](filter-list.md) §1, subject `AUTHOR`).
- Member key as text is base32 per [`Protocol.md`](../Protocol.md) §13.2: 52 chars, lower case,
  no padding. A closed-room newcomer sends this to a moderator, by any means, to be admitted
  (§4.2).
- Client stores a private member key like a password: whoever has it posts as that member, and
  in a closed room reads what it reads.
- **Clock.** Every time a member key signs (`Presence.issued`/`expires`, `RoomPost.sent`; a
  moderator's `Admit`, `Ban` `issued`/`until`, `KeyDrop.issued`) follows [`hops.md`](hops.md) §1
  **Clock**, with a shift per member key: exact skew would tie the key to its node and to its other
  rooms. Strictly later than its last: own post's `sent`; presence; admit and ban/lift per
  `(member, signer)`, so a lift never ties its ban. An edit or retraction never before its target's
  (§2.8); a moderator's retraction of another's post: §2.8. Times sent by the node itself
  (`RoomJoin.since`, `RoomProof.minute`) follow the node's key in use: the anonymous key's reading,
  exact under the node key. Owner hiding: every time the room key signs (`RoomInfo`, `Admit`, `Ban`,
  `KeyDrop`) follows it too, with the room key's own shift. Shown time: §6.

### 1.2 Names

A room has room key and an owner-chosen `id` of 1 to 16 bytes, so one key can have several
rooms.

```
public room:
room    = H("ed3k v1 room", key ‖ id)[0..16)

private and closed room:
k       = H("ed3k v1 room private 2", secret ‖ key ‖ id)                  32 bytes
room    = H("ed3k v1 room private name", k)[0..16)
target  = H("ed3k v1 room private target", k ‖ period(8))[0..16)          period = Unix time / 3600, rounded down, big-endian
k_data  = H("ed3k v1 room private data 2", secret ‖ key ‖ id)             32 bytes, private room only (§3.1)
```

- `room` names room in every message and room signature (§2). A private room's `room`
  differs from the public room's with same key and `id`: knowing only key and `id`, a node can
  neither join nor read a private room.
- `secret` = `0x02` ‖ 32 random bytes, 33 bytes in all.
- `k_data` comes from `secret`, not from `k`: a room gateway ([`gateway.md`](gateway.md)) holds `k` alone and can't
  read the posts.
- Kad target: public room `room`; private or closed room `target`, changing hourly (§5).

### 1.3 Links

```
ed3k:room?key=<room key, base32 lower case, no padding>&id=<id, base32>[&s=<secret, 33 bytes, base32>][&dn=<url-encoded name>]
```

- No `s` → public room; with `s` → private or closed, which one room info says (§2.1).
- `key`, `id`, `s`: base32 per [`Protocol.md`](../Protocol.md) §13.2, written lower case w/o
  padding, read either way.
- A link is invalid when `key` doesn't decode to 32 bytes, `id` to 1 to 16 bytes or `s` to 33 bytes of which the first is `0x02`, or
  when `key`, `id`, `s` or `dn` is missing where required or repeated. `key` and `id` required.
- **A link with `s` is a credential.** A client MUST NOT write secret to a log or show it in
  an error message, and SHOULD mark such a link private wherever shown. In a closed room the
  secret alone doesn't admit (§2.2).

---

## 2. Items

Everything a room holds is an **item**: a signed body of one of six kinds.

```protobuf
message RoomItem {
  bytes body = 1;             // a serialised RoomBody, verified over exactly these bytes
  bytes key = 2;              // 32 B signer
  repeated Signature sigs = 3;  // over "ed3k v1 room item" ‖ room(16) ‖ body
}

message RoomBody {            // exactly one field is set
  RoomInfo info = 1;          // §2.1, signed by the room key
  Admit    admit = 2;         // §2.2, signed by the room key or a moderator
  Ban      ban = 3;           // §2.3, likewise
  Presence presence = 4;      // §2.4, signed by a member key
  RoomPost post = 5;          // §2.5, likewise
  KeyDrop  key_drop = 6;      // §3.2, signed by the room key or a moderator
}
```

- `room` per §1.2, so an item is invalid in another room, and a private room's item invalid in
  the public room of same key and `id`.
- `RoomBody` with >1 known field set fails content check (§4.4). Unknown fields ignored. **No known
  field** = a kind of a later version: signature valid → dropped without fault, not passed on.
- **Size.** `RoomItem` ≤ 8 KiB *(initial)*; item of `info` or `key_drop` ≤ 72 KiB *(initial)*;
  measured like a `Signed` in [`Protocol.md`](../Protocol.md) §10.7 but with `key` counted: over
  `body`, `key` and `sigs`. Larger fails content check.
- **Time.** Every body has a time in Unix seconds (`issued` or `sent`). Time more than 1 h
  *(initial)* ahead of node's clock fails a time check (§4.4).
- **Who may sign.** `info`: room key. `admit`, `ban`, `key_drop`: room key or a moderator of the
  room info node holds (§2.1). `presence`, `post`: a member key, i.e. any key but room key. A
  `RoomItem` breaking this for `info`, `presence` or `post` fails signature check (every node
  checks it alike). An `admit`, `ban` or `key_drop` whose signer is no moderator is dropped
  without fault (§4.4), since the deciding room info may differ.
- **Fields.** Content check fails on: `Admit.member` or `Ban.member` ≠ 32 B (`Presence.member` is
  gateway-only and MUST be absent on direct presences, [`gateway.md`](gateway.md) §3.2),
  `key_id` ≠ 16 B, `e` ≠ 32 B, `reply_to` present and ≠ 16 B, `seq` or `KeyDrop.gen` of 0, `title`,
  `about` or `nick` over its limit. In a sealed post a bad `reply_to` is found only when it opens,
  and §3 applies.

### 2.1 Room info

```protobuf
message RoomInfo {
  uint64 seq = 1;             // 1 or higher; a higher seq replaces a lower one
  uint64 issued = 2;
  string title = 3;           // at most 128 B of UTF-8
  string about = 4;           // at most 1,024 B of UTF-8
  repeated bytes mods = 5;    // 32 B member keys of the moderators; at most 8 (initial)
  bool   closed = 6;          // only admitted members join, read and post (§2.2, §3.2)
  bool   moderated = 7;       // only admitted members post and are listed present; everyone may read
  bytes  banned = 8;          // n × 16 B member IDs banned for good, ascending, each once; at most 4,096 (initial)
  uint64 media_max = 9;       // largest media file of a post, bytes (§2.6); 0 = no media
  uint32 keep_hours = 10;     // history members keep (§4.3); 0 = 24
  uint32 keep_posts = 11;     // posts members keep (§4.3); 0 = 1,000
  bool   files = 12;          // other small files besides media allowed (§2.6); off = media only
  uint64 listed = 13;         // public room: may be listed until then (§5.1), Unix time in seconds; 0 = not listed
  optional uint32 edit_secs = 14;     // own posts may be edited this long (§2.8); absent = 900, 0 = not
  optional uint32 retract_secs = 15;  // ... retracted this long (§2.8); absent = 3,600, 0 = not
}
```

- Node holds one room info per room: highest `seq`; on equal `seq`, lower `body` as byte string.
- No room info → room is public or private per its link, no moderators, neither closed nor
  moderated, no admits, bans or keys. Owner SHOULD sign a room info with `seq` 1 on creating
  room; MUST in a room with a secret, unless it is a thin client ([`gateway.md`](gateway.md)).
- **With a secret and no room info** room may be a closed one whose room info is being kept from node, by
  a removed member that could then read. Node posts nothing until it holds a room info, or its user,
  told so, wants to. Not asked in a room it made, or joined by accepting an invite (§2.7; one only received changes nothing).
- `closed` valid only if link has `s`; node refuses a room info with `closed` in a public room
  as content failure.
- Content check fails on a `mods` key that is room key, not 32 bytes, or twice; and on an
  unsorted or repeated `banned`.
- **Media and history limits read, never fail.** `media_max` above 16 MiB *(initial)* reads as
  16 MiB. `keep_hours` 0 reads as 24, below 24 as 24, above 720 (30 days) *(initial)* as 720.
  `keep_posts` 0 reads as 1,000, below 1,000 as 1,000, above 10,000 *(initial)* as 10,000. A
  later version may raise a cap without a fault at older nodes. A node without room info, or
  one that predates these fields, reads 0, 24 and 1,000.
- Owner sets `media_max` to allow media; 6.5 MiB is a sensible default for emoji and memes.
  Owner sets `files` to allow other small files too; `media_max` bounds them as well. A node
  predating `files` reads it off.
- **`listed`** reads, never fails: 0 in a room with a secret; more than `issued` + 30 days *(initial)* reads
  as that. Owner sets it and, while room stays listed, signs a new room info before half of it passed.
- **Changes take effect at once.** A key dropped from `mods` signs nothing more that counts, and
  its admits, bans, lifts, `KeyDrop`s and retractions that counted only by its being a moderator (§2.8) stop counting (§2.2, §2.3, §3.2); one arriving later is
  dropped, as from any non-moderator (§4.4), but a retraction: a post as any, kept and passed on, it only
  doesn't count (§2.8). Owner dropping a moderator re-admits members it
  wants kept and re-bans those it wants out. Member ID added to `banned` is banned as by §2.3,
  with no end.
- Room info can turn a room closed or back. When it turns closed, a moderator starts a
  generation (§3.2). Node taking a room info that turns room closed closes every exchange of
  room opened without the steps of §4.2. Of each, the side that opened it rejoins by §4.2, while its
  own member key is admitted.

### 2.2 Admit

```protobuf
message Admit {
  bytes  member = 1;          // 32 B member key
  uint64 issued = 2;
  uint64 until = 3;           // Unix time in seconds; 0 = no end
}
```

Admit lets a member key into a closed room, or lets it post in a moderated one.

- **A member is admitted** while node holds a valid, not-over admit for its key (`until` 0 or in
  future) and the key isn't banned (§2.3). Node keeps the admit with latest `issued` per key and
  signer; on equal `issued`, lower `body` as bytes. The one that counts is the latest among
  those whose signer counts (§2.1): when a moderator is dropped, another's admit replaces it.
  Node forgets an admit 30 days *(initial)* after its `until`; an older admit without end can
  then be shown again: admit without end ends only with a ban.
- Moderator is admitted by room info listing it; needs no admit.
- In a public or private room not `moderated`, admits are kept and passed on and change nothing.
- Node holds active admits of ≤ 1,024 *(initial)* keys per room, not counting banned keys, keys
  whose admit is over, or admits whose signer doesn't count (§2.1). When over 1,024 active keys,
  nodes deterministically keep the 1,024 with latest `issued` (tie → lower `member` key as bytes)
  so neighbours converge rather than splitting on arrival order; expired/banned admits kept for
  the 30-day retention window are separately capped at 4,096 *(initial)* (oldest-expired dropped
  first). A moderator wanting more active members removes some first.
- Admit ends with `until` or a ban; no other revocation. A room wanting to recheck members uses
  ending admits and renews them.
- Member whose admit ends without a ban no longer posts but still holds the current
  generation's key; reads until the next generation (§3.2), which comes within 24 h *(initial)*
  while posts are made. Moderator wanting it out at once bans it.

### 2.3 Ban

```protobuf
message Ban {
  bytes  member = 1;          // 32 B member key
  uint64 issued = 2;
  uint64 until = 3;           // Unix time in seconds; at most issued + 30 days (initial); until ≤ issued lifts the ban
  bool   keep = 4;            // posts made before the ban stay
}
```

- **A member is banned** while node holds a valid ban for its key with `until` in the future from
  a signer that counts (§2.1), or while room info lists its member ID in `banned`. Node keeps the
  ban/lift with latest `issued` **per `(member, signer)`** (as `Admit` §2.2; tie → lower `body`
  as bytes), so removing a moderator cleanly reverts to other active signers' latest ban/lift.
  Among signers that count, the latest `issued` decides (tie → lower `body`), so a later ban with
  `until` ≤ its `issued` lifts an earlier one; a lift doesn't lift a `RoomInfo.banned` ban.
- Ban lasts ≤ 30 days *(initial)*. Moderator wanting longer re-signs; owner bans for good in
  room info. Node drops a ban whose `until` is more than 30 days after its `issued`, as content
  failure.
- **A moderator does not ban a moderator.** Ban of a key in `mods` counts only if signed by room
  key. A banned key is no moderator while the ban lasts, whatever `mods` says. Once the ban
  expires or is lifted, nodes do NOT keep local non-gossiped ban windows (which would diverge
  between old members and new joiners): an owner wanting a rogue moderator's past admits, bans or
  `KeyDrop`s permanently invalidated removes that moderator from `RoomInfo.mods` (§2.1), which
  every member sees and enforces identically.
- Node keeps a ban until its `until`, a lift until 30 days *(initial)* after its `issued`; an
  older ban arriving after that is over by then.
- **What a ban does.** Node drops every post of that key, including held ones and ones sent
  before the ban, and passes none on (§2.5). In a closed room it also closes exchange of a
  neighbour that showed that key (§4.2) and refuses it with `ROOM_BLOCKED` while the ban lasts;
  banning moderator starts a generation without it (§3.2).
- **With `keep`** the ban that decides (above) spares posts with `sent` ≤ its `issued` + 300 s ([`hops.md`](hops.md) §1
  **Clock** margin): held ones stay, are given out, served (§4.6) and judged (§2.5, §2.8) as if their author weren't banned.
  Node takes one it doesn't hold only in a first answer (§4.3) or from its own store: `sent` is the author's claim, so a
  pushed or catch-up post of that key is dropped, whatever its `sent`. All else as any ban. A later
  ban without `keep` drops them; `RoomInfo.banned` always does. A node predating `keep` drops them too.
- Node holds ≤ 4,096 *(initial)* bans and lifts per room, not counting those whose signer doesn't
  count (§2.1); beyond, drops those ending first, a lift ending 30 days after its `issued` for this.

### 2.4 Presence

```protobuf
message Presence {
  uint64 issued = 1;          // rounded and shifted clock (§1.1)
  uint64 expires = 2;         // at most issued + 15 min (initial)
  string nick = 3;            // at most 64 B of UTF-8
  bool   left = 4;            // the member has left
  uint64 gen = 5;             // closed room: the newest generation whose key I hold (§3.2); 0 = none
  bool   invites = 6;         // I take invites to a private chat (§2.7)
}
```

- Member signs a presence on join, every 5 min *(initial)* while in room, and one with
  `left` on leaving; each with later `issued` than the previous.
- **≥ 60 s *(initial)* between a member's presences**, as receivers pass on 1 per minute (§4.4).
  A change (nick, `gen`, `invites`) within that time waits, sent once at its end with the newest state.
  `left` waits for nothing.
- Node holds the presence with latest `issued` per member key. Doesn't give out one whose
  `expires` passed; remembers its `issued` until 1 h *(initial)* after that `expires`, so an
  older one can't be shown again (on-air notice rule, [`pubsub.md`](pubsub.md) §4.2); of ≤ 16,384
  *(initial)* keys, earliest `expires` forgotten first.
- Held presences = node's list of members in room. ≤ 4,096 *(initial)* per room, oldest
  dropped beyond.
- Presence past its `expires` leaves the list, as if `left`; app is told. After a sleep, node MAY
  wait one renewal before telling it.
- Presence of a banned key, and in a closed or `moderated` room of a non-admitted key, is
  dropped, not passed on. So a moderated room lists only those who may post.
- `gen` is 0 outside a closed room. Node ignores it there: room info that turned room
  may not have reached every node yet.
- `nick` is a claim; two members can pick the same (§6).
- `invites` off by default, set only when the user allows it. A node predating it reads it off.
- `Presence` field 7 (`member`) is used only by delegated presences ([`gateway.md`](gateway.md) §3.2) and MUST be empty on direct presences.

### 2.5 Post

```protobuf
message RoomPost {
  uint64   sent = 1;          // Unix time in seconds, member key's rounded and shifted clock (§1.1)
  RoomText text = 2;          // public room
  bytes    sealed = 3;        // private and closed room: nonce(12) ‖ ChaCha20(k_msg, nonce, serialised RoomText) (§3)
  uint64   gen = 4;           // closed room: the generation of k_post; 0 otherwise
  bytes    key_id = 5;        // closed room: 16 B, the key_id of that generation (§3.2)
}

message RoomText {
  string text = 1;            // 1 to 4,096 B of UTF-8
  bytes  reply_to = 2;        // 16 B id of the post this one answers; absent = none
  RoomMedia media = 3;        // a file shown or offered with the post (§2.6); absent = none
  bytes  invite = 4;          // 384 B, an invite to a private chat for one member (§2.7); absent = none
  bytes  edits = 5;           // 16 B id of the author's own post this one changes, or a moderator takes back (§2.8); absent = none
  bool   retract = 6;         // with `edits`: that post is taken back, not changed
}
```

```
post id = H("ed3k v1 room post", room ‖ member key ‖ body)[0..16)          RoomItem.key, RoomItem.body
```

- Public: `text`, no `sealed`, `gen` or `key_id`. Private: `sealed` only. Closed: `sealed`,
  `gen` and `key_id`.
- Private-room form in a closed room, or closed-room form in a private one: dropped without
  fault, not passed on (room info that turned room may not have reached every node).
  Content check fails on a post fitting neither form (`text` in a room with a secret, `sealed`
  in a public room, both `text` and `sealed` or neither, `gen` without `key_id`, `key_id`
  without `gen`, `gen` or `key_id` in a public room), `sealed` shorter than 12 bytes, `text`
  empty or above 4,096 bytes.
- **Longer text** = several posts, as in [`chat.md`](chat.md) §2.
- `sent` orders posts for display. Author's claim; node checks only that it's not more than 1 h
  ahead (§2) and not older than history (§4.3).
- Same post id as one held or remembered = duplicate; dropping is normal (posts arrive via
  several neighbours). Member key is in the id: the same body signed by another is another post,
  so a copy can't push out the original.
- **Who may post.** Node drops a post without fault, not passing it on, when: author banned
  (§2.3); room `moderated` or `closed` and author not admitted (§2.2); in a closed room, its
  generation is behind (§3.2); over its author's rate (§4.4). The relaying neighbour may not have
  known; the item still had a valid signature.
- Node that can't open `sealed` (lacks that generation's key) still keeps and passes on the
  post; one of current or higher `gen` only once it holds a `KeyDrop` of it (§3.2). Reads it once it has the key.
- `reply_to` naming no held post is shown as answer to a post node lacks.

### 2.6 Media

```protobuf
message RoomMedia {
  bytes  root = 1;            // 32 B, the file's root (Protocol.md §7) as transferred
  uint64 size = 2;            // bytes, 1 to the room's media_max
  string type = 3;            // media type (RFC 6838), at most 64 B: "image/png", "video/mp4", ...
  string name = 4;            // file name, at most 255 B of UTF-8, no path
  bytes  key = 5;             // private and closed room: 32 B file key; absent in a public room
  uint32 width = 6;           // pixels, a hint for layout; 0 = not told
  uint32 height = 7;
}
```

A post MAY carry one file: **media** to show with it (emoji, a meme, a short clip) or, in a room
whose info sets `files`, **another small file** (a text, a download list) offered with it.

- **Media** = `type` starting `image/` or `video/` (ASCII, any case, something after the `/`).
  Any other `type`, empty too, is a **file**. Below and in §4.6 "media" covers both unless
  said; files have the same limits, slots and budget.

- **`text` stays required** (1 to 4,096 B, §2.5). Author puts a caption or the file name there:
  a client not reading `media`, or not showing it, shows that text.
- **Media is checked when used, never as content.** A `media` with `root` ≠ 32 B, `size` 0 or
  above the room's `media_max`, `type` or `name` over its limit, `key` present in a public room,
  or absent or ≠ 32 B in a room with a secret, is ignored: the post is kept, passed on and shown
  as text. So is any `media` in a room whose `media_max` is 0, and a file in a room without
  `files`. Ignored media is neither fetched nor
  served (§4.6). No fault: the relaying neighbour may predate this section, and room info may
  have changed since.
- **In a room with a secret the file is sealed** with its own key, so a holder of the root alone
  reads nothing:

```
as transferred = ChaCha20(key, nonce = 12 zero bytes, file)          RFC 8439, counter from 0; key = 32 random bytes per file
```

  Same length as the file. Zero nonce safe: `key` is new per file. No tag: `root` fixes every byte
  as transferred, and the signed post fixes `root` and `key`. `key` travels inside `sealed`
  (§3), so only those reading the post open the file.
- In a public room the file is transferred as it is.
- **Media is no shared file.** A node MUST NOT publish source records ([`Protocol.md`](../Protocol.md)
  §10.3) or any other record for media, nor answer a `FileRequest` for it without `room` (§4.6),
  unless its user shares that file anyway. A source record would tie the author's member key to
  its node (§1.1); an answer without `room` would tell anyone knowing a root who holds it.
- `type` and `width`/`height` are the author's claims; client decides by the bytes (§6).

### 2.7 Private chat invite

A room shows member keys, not nodes, so one member can't reach another alone. Member A invites member
B: A makes a **new private room** (§3.1) and posts its link in the shared room, **sealed to B's member
key**. Only B opens it; both then talk in the new room. Nothing else is new: no message, record or item kind.

```protobuf
message RoomInvite {
  bytes key = 1;              // 32 B room key of the new room
  bytes id = 2;               // 1 to 16 B
  bytes secret = 3;           // 33 B (§1.2)
}
```

```
x        = B's member key converted to X25519 (Protocol.md §6.4)
kw       = H("ed3k v1 room invite", X25519(e's private key, x) ‖ e ‖ B's member key ‖ A's member key ‖ room(16))
plain    = len(2) ‖ serialised RoomInvite ‖ zero bytes up to 336 B          len = size of the serialised message, big-endian
invite   = e(32) ‖ ChaCha20-Poly1305(kw, nonce = 12 zero bytes, plain)      RFC 8439, empty associated data; 384 B
```

- `room` = shared room (§1.2). `e` MUST be new for every invite; zero nonce safe for that reason. Checks of
  [`Protocol.md`](../Protocol.md) §6.4 apply; tag failure, all-zero X25519 output, `len` beyond `plain`,
  or a `RoomInvite` not decoding or with a field of another size = no invite for this node.
- A's and the room's key in `kw`: an invite copied into another author's post, or another room, opens to nobody.
- Invite names no recipient: B tries its member key on every invite (one X25519). Others learn only
  that A invited someone.
- **Sent** only to a member whose newest held presence sets `invites`, is in force and isn't `left`. In a post
  A may make (§2.5): a closed room needs the generation's key, a moderated one an admit.
- `text` stays required (§2.5): a fixed line such as "Private chat invitation", for clients
  predating this. A client reading `invite` doesn't show a post whose `invite` is 384 B, its own neither; it keeps it and
  passes it on like any post. **Any other length is ignored**: shown as text, never a fault. `media`, `reply_to` of
  a post with an invite aren't used. A moderator's client SHOULD show invite posts as a count per author, so one flooding the
  history with posts nobody sees can be banned.
- **Taken** only when B's own `invites` is on, author isn't B, muted (§6) or banned, `sent` ≤ 24 h
  *(initial)* old, B didn't answer that post before, and the named room isn't one B is in or declined (last 256 *(initial)* remembered). Else
  dropped silently. Rooms made and joined so count in the 16 of §4.5. B keeps ≤ 1 open invite per author and 16 *(initial)* in all; a newer one of the same author replaces
  the older, further ones are dropped.
- **Never joined without the user.** Asked with A's nick, part of A's member ID, and the shared room.
  Decline → nothing sent, A isn't told. Accept → joined like any link (§5), with a new member key (§1.1).
- A owns the new room. `RoomInfo.title` ≤ 128 B as any; a room made by a thin client MAY have no room info.
- **Same key on both sides of the wall.** A member in the shared room under its anonymous key
  ([`hops.md`](hops.md) §1) MUST make, or join, the new room under it, never under its node key.
- A and B become neighbours in the new room: each learns the other's node ID and address, or only the
  anonymous key of one that hides (§8). Client tells its user so before the invite, and at the question.
- Both hold the secret, so either can pass the link on. Client SHOULD show when a third member appears.
- Inviting again (lost, not answered) names the same room. Inviter's client SHOULD send ≤ 1 invite per
  member and 10 min *(initial)*. Posts count in the author rate (§4.4).
- Dropping `invites` ends new invites only; rooms made stay until left.

### 2.8 Edit and retract

An author MAY change the text of its own post, or take it back, with a further post naming it in `edits`
(the **target**). Post in every other way: signed, sealed, kept, passed on, rated, counted as any.

- **Counts** when reader holds the target, both have one author, neither carries an `invite` of 384 B, target
  has no valid-length `edits` itself, and `sent` is 0 to `edit_secs` (with `retract`: `retract_secs`) after
  the target's, by the room info held. No room info, or absent → 900 and 3,600, the suggested values. Owner
  MAY set others; at 0 none counts.
- **A moderator's retraction** counts for any member's post, at any time, also where `retract_secs` is 0: its author
  is in `mods` of the room info held, target's author is the same or not in `mods`, `sent` ≥ the target's. Moderator signs
  `sent` = max(its reading, target's `sent`) (§1.1) and doesn't count it as its last: a target dated ahead mustn't drag its
  later posts ahead. Rest as above; an
  edit of another's post never counts. Counts only while that holds: moderator dropped (§2.1) or banned without `keep` (§2.3) → target shown
  again. Owner does it with its member key, listed in `mods`; for a moderator's post it drops that moderator first.
- **Checked when used, never as content**: any other length of `edits`, and `retract` without `edits`, is
  ignored. **Target not held** (not arrived, or left history first): not shown, `media` neither fetched nor
  served (§4.6); judged again once target arrives. Target held but it doesn't count: shown as any post.
- One that counts isn't shown itself. Target shows `text` of the one with latest `sent` (equal: higher post
  id), marked edited; its `sent`, place, `reply_to` and `media` stay. `reply_to` and `media` of an edit aren't used.
- **A retraction that counts is final**: target shows as taken back, whatever edits come. Its `media` is
  neither shown, fetched nor served (§4.6).
- Client signs it with the target's member key, never another: that would link both. Key gone → no edit. A moderator signs with its own.
- A moderator's client SHOULD show posts not shown by this section as a count per author, with invites (§2.7).
- Once it counted, a reader MAY let it count for good, except one that counts only because its author is a moderator (another's post,
  or its own after `retract_secs`): owner shortening a window needn't bring text back.
- `text` stays required (§2.5), for clients predating this, which show a further post: an edit carries the
  whole new text, ≤ 4,096 B, one post; a retraction a fixed line such as "Message deleted".
- **Hides, doesn't erase.** Nodes keep and pass on both posts as they arrived, in a room with a secret also ones that can't
  read them; a modified client shows the first text. Client tells its user so before the first retraction.
- `sent` is the author's claim: an author writing it back changes a post as long as history takes it (§4.3).
  Arrival can't decide: posts arrive late honestly (§4.4). Client MAY mark an edit that arrived long after its `sent`.

---

## 3. Sealed posts

Transport encrypts every exchange (T2 of [`Protocol.md`](../Protocol.md) §3), and only members
are room neighbours. Sealing covers the rest: a removed node still holding secret, and posts
on disk.

```
k_msg  = H("ed3k v1 room post key", k_post ‖ member key(32) ‖ nonce(12))        member key = RoomItem.key
sealed = nonce(12) ‖ ChaCha20(k_msg, nonce, serialised RoomText)               RFC 8439 cipher, counter from 0
```

- `nonce` random per post; deriving `k_msg` from `(k_post, member key, nonce)` prevents
  multi-writer keystream reuse across members sharing `k_post`.
- No authentication tag: author's signature fixes every byte of `sealed`, and node checks it
  without the key, as a private-channel node verifies a block it can't read
  ([`live.md`](live.md) §10.2).
- `sealed` opening to bytes not parsing as `RoomText`, or to a `text` breaking §2.5, is the
  author's fault, not the neighbour's: node keeps it out of view and passes it on as is.

### 3.1 Private room

`k_post` = `k_data` (§1.2), for every post, as long as room isn't closed.

- Everyone with link reads every post, also ones from before it joined, while members hold
  them (§4.3).
- **A private room cannot take a member's reading away**, like a private channel
  ([`live.md`](live.md) §10.5). A ban drops the member's posts (or, with `keep`, its later ones), nothing else: member keeps the
  secret, rejoins under a new member key and reads. A room that must remove members is closed.

### 3.2 Closed room: generations

Closed-room posts are sealed with a key a moderator draws and gives each admitted member
separately. New key = new **generation**.

```protobuf
message KeyDrop {
  uint64 gen = 1;             // 1 or higher
  bytes  key_id = 2;          // 16 B
  uint64 issued = 3;
  bytes  e = 4;               // 32 B X25519 public value, new for every KeyDrop
  bytes  wraps = 5;           // n × 64 B: member ID(16) ‖ wrap(48); at most 1,032 (initial), ascending by member ID, each once
}
```

```
g        = 32 random bytes, drawn by the moderator for the generation
key_id   = H("ed3k v1 room key id", k ‖ g)[0..16)
k_post   = H("ed3k v1 room generation", k ‖ g)

x        = the member key converted to X25519 (Protocol.md §6.4)
kw       = H("ed3k v1 room wrap", X25519(e's private key, x) ‖ e ‖ member key ‖ gen(8))
wrap     = ChaCha20-Poly1305(kw, nonce = 12 zero bytes, g)                 RFC 8439, empty associated data; 48 B
```

- Checks of [`Protocol.md`](../Protocol.md) §6.4 apply to member keys as to node keys. Moderator
  wraps for no member key whose y is 1 or −1. Member getting an all-zero X25519 output, e.g. from
  an `e` of small order, treats its wrap as tag-failed (below).
- `k` enters `key_id` and `k_post`, so `g` alone opens nothing: a wrap leaked to someone without
  secret is useless.
- Wrap nonce is zero; safe since `kw` is new per `e` and member, and a moderator MUST draw `e`
  anew for every `KeyDrop`.
- Member finding its member ID in `wraps` opens its wrap with its member key and checks `key_id`
  follows from `g`. Failed tag, or `g` giving another `key_id` = moderator's fault: node ignores
  that `KeyDrop` for itself, passes it on, MAY tell its user.
- `wraps` covers the admitted members the moderator knows, moderators and itself included.
  `KeyDrop` with a member ID twice, or `wraps` not a multiple of 64 bytes, fails content check.
  1,032 = admits of 1,024 keys + 8 moderators.
- Node doesn't check whom a moderator wrapped for (it can open only its own wrap). Moderator
  decides who reads.

**Which generation is current**

- **Current generation** = highest `gen` of a valid `KeyDrop` node holds; on equal `gen` with
  different `key_id`, lower `key_id` as byte string. A `KeyDrop` of a key no longer in `mods`,
  or banned, doesn't count: node recomputes current generation without it. A room-key
  `KeyDrop` always counts. A moderator jumping `gen` far ahead, by mistake or on purpose, so
  holds room only until owner drops it. Two moderators can start a generation at once;
  every node then takes the same one, and the other's posts stay readable to holders of its key.
  A post under the other `key_id` of the current `gen` isn't behind: kept and passed on like any
  other, once node holds a `KeyDrop` of that `key_id` (below).
- Several `KeyDrop`s can carry one generation: one starting it, later ones adding wraps for
  members admitted since; each has its own `e`. Node holds every `KeyDrop` of a generation it
  holds a post of, and of the current one, ≤ 64 *(initial)* per room plus 4 per started 24 h of
  history window beyond the first (180 at 30 days), dropping oldest
  generations' first. A `KeyDrop` of a generation below current, with no held post, is dropped
  without fault, not passed on: a later wrap of an earlier generation reaches the members holding
  its posts. **Not during a first answer or catch-up** (§4.3): their `KeyDrop`s come before the posts.
  Node takes them, and drops those still without a held post, and their keys, only after `synced`.
- Generation **began** = earliest `issued` of its counting `KeyDrop`s node holds.
- **A member posts under current generation**, only when holding its key. A member knowing a
  current generation whose key it lacks posts nothing and waits for a wrap (below).
- **A post of an older generation** is dropped without fault when its `sent` is more than 2 min
  *(initial)* + 300 s ([`hops.md`](hops.md) §1 **Clock** margin: author's and moderator's shifts
  differ) after the `issued` of the earliest held `KeyDrop` of current generation.
  `sent` is the author's claim, so this only ends late posts of honest members; a removed member
  is stopped by its ban, or by the admit it no longer has (§2.5), whatever `sent` it writes.
- **A post ahead of node.** Post of current or higher `gen` whose `gen` and `key_id` no
  counting held `KeyDrop` carries: kept 60 s *(initial)* without passing on, ≤ 64 *(initial)* per
  room, oldest dropped first. Node rechecks it when a `KeyDrop` arrives (its `KeyDrop` may still
  be on the way). After 60 s dropped without fault.

**Starting a generation.** Moderator, or owner with room key, sends a `KeyDrop` with `gen` one
above current, a new `g`, and wraps for every admitted, non-banned member it knows:

| When | |
|---|---|
| It bans a member of a closed room | MUST, at once, without that member |
| It banned a key, and a counting `KeyDrop` of current generation's `key_id` has a wrap for that key (e.g. another moderator's generation won, or a wrap added by one not knowing the ban) | MUST, at once, while the ban lasts; another moderator that sees it SHOULD, after a random 10–60 s *(initial)* if still so. Over wraps of one signer ≤ 1 per 10 min *(initial)* each: a moderator wrapping on for a banned key could give it `g` anyway, only owner ends that |
| Owner removes a moderator, or turns room closed (§2.1) | MUST, at once |
| 24 h *(initial)* after current generation began, when a post of that `gen` was made | SHOULD |
| Room was made | owner MUST, with `gen` 1, before the first post |

A generation needs a moderator or owner online; with all moderators away, the room goes on
under its current generation.

**Wraps for members that lack the key.** A moderator holding the current generation's key that
learns a presence of an admitted member with `gen` below current, when no held `KeyDrop` of the
current generation has a wrap for that member, SHOULD send a `KeyDrop` of same `gen`, `key_id`
and `g` with a wrap for that member and every other known admitted member still lacking one. It waits
a random 0–30 s *(initial)* first and sends only what is still lacking, so several moderators don't
send the same. A moderator MAY do the same on admitting a member, so the key waits for it in room. This is how
a member admitted, or offline, when the generation began gets the key. A moderator whose current
generation already has 32 *(initial)* counting `KeyDrop`s, of any `key_id` of that `gen`, starts
a new generation instead. A moderator MAY likewise add wraps of earlier generations it still
holds, as `KeyDrop`s of those generations: gives a new member history (§4.3). Without them a
new member reads only what's posted after it joined.

**Keys are forgotten.** Node deletes a generation's key once it holds no post under it and a
later generation began ≥ 1 h *(initial)* ago; at latest `keep_hours` + 24 h after a later
generation began (48 h with the default history). Whoever later takes a member's key or disk
reads at most what's posted in its current generation and the history before: owner choosing a
longer history (§4.3) chooses that exposure too.

---

## 4. Between two members

Two members exchanging a room are **neighbours**. One opened the **room exchange**; after that
both sides are equal.

```protobuf
message RoomJoin {            // type 42
  bytes  room = 1;            // 16 B (§1.2)
  uint32 want_peers = 2;      // max number of peers wanted, 0 = none
  bytes  relays4 = 3;         // n × 22 B compact nodes: my relays, if I am a leaf
  bytes  relays6 = 4;         // n × 34 B
  bytes  proof = 5;           // private and closed room: 16 B (§4.1)
  uint64 since = 6;           // my clock when I last had a neighbour of this room; 0 = never (§4.3)
  uint64 info_seq = 7;        // seq of the room info I hold; 0 = none
}

message RoomState {           // type 43
  repeated RoomItem items = 1;
  repeated Peer peers = 2;    // other members of this room
  RoomRefusal refusal = 3;    // set: I do not take you as a neighbour
  bytes  proof = 4;           // private and closed room: 16 B, in the first answer to a valid proof
  bytes  member = 5;          // closed room: 32 B, my member key (§4.2)
  RoomProof member_proof = 6; // with `member`
  bool   synced = 7;          // the last RoomState of my first answer, or of my catch-up as joiner (§4.3)
}

message RoomProof {
  uint64 minute = 1;          // Unix time / 60, rounded down
  repeated Signature sigs = 2;  // Protocol.md §10.7; RoomProof ≤ 1 KiB
}

enum RoomRefusal {
  ROOM_OK = 0;
  ROOM_FULL = 1;              // no room for another neighbour
  ROOM_LEFT = 2;              // I am not in this room
  ROOM_BLOCKED = 3;           // I do not take you: refused for 24 h (§4.4), or banned (§2.3)
  ROOM_MEMBER = 4;            // closed room: you showed no valid admit
}
```

`Peer` and `Signature`: types of [`Protocol.md`](../Protocol.md) §5.4 and §10.7.

### 4.1 The room exchange

- Member opens an exchange, sends `RoomJoin`; peer answers `RoomState`. First answer holds: the
  room info if its `seq` ≥ `info_seq` (so one of same `seq` can win by §2.1 tie-break); every
  admit, ban, presence and `KeyDrop` node holds and gives out; its history (§4.3); peers if
  asked.
- Peer not taking joiner answers with `refusal` set and closes. With `ROOM_FULL` it SHOULD
  still fill `peers`. Peer not in room answers `ROOM_LEFT`.
- **Private and closed rooms: secret first.** Proofs as for a private channel
  ([`live.md`](live.md) §10.3), with other strings:

```
RoomJoin.proof   = H("ed3k v1 room join",   k ‖ joiner's node ID ‖ peer's node ID)[0..16)
RoomState.proof  = H("ed3k v1 room answer", k ‖ joiner's node ID ‖ peer's node ID)[0..16)
```

  `RoomJoin` without valid proof → `refusal = ROOM_LEFT`, nothing else. Every answer to a valid
  proof carries `proof`, whatever its `refusal`; joiner closes exchange if the first
  `RoomState` has no valid proof. Rules of [`live.md`](live.md) §10.3, with `RoomJoin`/`RoomState`
  for `LiveJoin`/`LiveState`.
- **After first answer both sides send `RoomState`** whenever they verified an item they keep
  (§4.4): to every neighbour that hasn't shown them that item, never back to its source. Nothing
  else is sent on exchange.
- Exchange stays open; connection kept alive as for a file stream
  ([`Protocol.md`](../Protocol.md) §4.1). Neighbour gone when exchange or connection closes.
  Either side leaves by closing exchange.
- Two nodes keep ≤ one room exchange per room, per [`pubsub.md`](pubsub.md) §2.1 rule for topic
  exchanges.
- `peers`: ≤ 32 *(initial)* per exchange, further ones ignored. They MUST be peers sender itself had as neighbours of this room within the last hour
  *(initial)*, and in a closed room peers whose admit it checked (§4.2).
- **Limits.** `RoomJoin` names ≤ 2 relays per family, at addresses acceptable in the network
  ([`Protocol.md`](../Protocol.md) §8.2 (7)). `RoomState` = one frame, ≤ 1 MiB
  ([`Protocol.md`](../Protocol.md) §5.2); a larger first answer is split over several (§4.3).
  A message above these limits is malformed; node closes exchange.
- **Order of checks** for `RoomJoin`: `Error{UNSUPPORTED}` without the capability;
  `Error{MALFORMED}` for `room` ≠ 16 bytes, `proof` neither empty nor 16 bytes, or relays over the
  limits above; `ROOM_LEFT` for a room it's not in or failing proof; then `ROOM_BLOCKED` for a
  node it refuses (§4.4); in a closed room the admit (§4.2); then `ROOM_FULL`; then `Error{BUSY}`
  (below), so unauthenticated or rejected joins never consume another peer's first-answer budget.
- **First answers are rated**, as they can be large: ≤ 3 *(initial)* per node ID and room, ≤ 64
  MiB *(initial)* per host address (IPv4 /32, IPv6 /64), ≤ 128 MiB *(initial)* per site (/24, /48,
  [`ip-diversity.md`](ip-diversity.md) §1), and ≤ 256 MiB *(initial)* globally over all rooms and
  peers, in any 10 min. Its whole size counts when it begins, so many opened at once don't all
  pass. One begun below all limits goes out whole (the longest history alone can exceed 64 MiB).
  Beyond any limit → `Error{BUSY}` with `retry_after`; joiner tries another peer, no fault.

### 4.2 Closed room: admitted members only

Closed-room node shows its member key only to a node that showed a valid admit first, like a
pass holder ([`subscription.md`](subscription.md) §6.3). Peer's first, joiner's second.

```
RoomProof.sigs = signatures by the member key (`Protocol.md` §10.7) over
                 "ed3k v1 room proof" ‖ room(16) ‖ sender's node ID(16) ‖ receiver's node ID(16) ‖ minute(8)
```
(Delegated closed-room proofs use the `gateway.md` §3.2 preimage binding `delegation.member`.)

1. Joiner sends `RoomJoin` with its secret proof.
2. Peer's first `RoomState` carries `proof`, its `member` and `member_proof`, and in `items` the
   room info and its own admit (none for a moderator); nothing else of room: no peers, no
   history, no `refusal` other than `ROOM_LEFT`, or `ROOM_BLOCKED` for a node it refuses (§4.1),
   which carries `proof` and nothing else.
3. Joiner checks room info (valid under room key, `closed` set), peer's admit or its place in
   `mods`, that the key isn't banned by what joiner holds, and proof; closes exchange if
   any fails. Else sends one `RoomState` with its own `member`, `member_proof` and, in `items`,
   its admit if it holds one — plus a newer `RoomInfo` if joiner holds a higher `seq` than the
   peer sent — and nothing else.
4. Peer checks the same, adopting a valid newer `RoomInfo` if sent, with the admit shown or one it
   holds for that key. Answers `ROOM_MEMBER`, or `ROOM_BLOCKED` for a banned key, and closes; or
   sends its first answer per §4.1.

- **A newcomer** need only send its member key to a moderator (§1.1). Moderator's admit reaches the
  room as an item; a peer holding it takes the newcomer at step 4, and its first answer gives
  the newcomer the admit.

- Both node IDs of proof are those of the authenticated connection
  ([`Protocol.md`](../Protocol.md) §6.2). Proof useless on another connection; admit useless
  without the private member key.
- `minute` = sender's clock (reading of [`hops.md`](hops.md) §1 **Clock** under an anonymous key); receiver refuses a proof more than 10 min *(initial)* off its own.
- Node passes on an admit shown at a join as an item, so room learns of members admitted
  since.
- **While exchange lasts.** Node closes exchange of a neighbour whose key it learns is
  banned, whose admit is over, or that is no longer a moderator and has no admit. Answers a
  `RoomJoin` of that node ID with `ROOM_BLOCKED` while a ban lasts — **except** when the neighbour
  authenticated via `RoomState.delegation` ([`gateway.md`](gateway.md) §3.2): banning
  `delegation.member` MUST close that exchange and refuse that member key at step 4 without adding
  the shared gateway's node ID to step-1 `ROOM_BLOCKED`, so honest accounts sharing the gateway
  are not cut off.
- Node holding secret but no admit learns from a peer ≤ one member key and that member's
  admit; no post, presence, peer or key.
- Node holding no admitted member key, or whose own admit is over, isn't in room: answers
  `ROOM_LEFT`, stores no `SUB` record (§5).
- Joiner holding a room info with `closed` that gets a first answer without the steps above takes
  that answer's room info, if any. If room is still closed, sends peer its own room info
  alone and closes exchange.

### 4.3 History

- Node keeps a room's posts of the last `keep_hours` by `sent`, ≤ `keep_posts`, the newest
  (§2.1: 24 h and 1,000 unless owner sets more), kept as they arrived, `sealed` included. Drops
  posts with older `sent`; remembers ids of posts dropped, for age or by `keep_posts`, until 1 h *(initial)* past history
  window, ≤ 65,536 *(initial)* of them, lowest `sent` forgotten first (a flood with new member keys
  would else grow them for 30 days). A forgotten one can come back only while fewer than `keep_posts` are held. Holding `keep_posts` posts, one older than all of them is dropped without fault, not passed on
  (equal `sent`: lower post id is older); else it would circulate for ever. **History
  window** = `keep_hours` of the room info node holds.
- A node MAY keep less than room info asks, e.g. for disk; it SHOULD keep what is asked. A node
  that predates `keep_hours` keeps 24 h and drops older posts as a time check (§4.4), no fault.
- **The store for offline members** is this history: a member back within the window gets what
  it missed from any neighbour (`since` below), as long as one member stayed in room. A room
  wanting that always runs a member that stays online, e.g. owner's headless node.
- **First answer carries history:** every held post with `sent` ≥ `since` minus 1 h
  *(initial)*, oldest first, after the other items. The hour = clock tolerance of §2: an
  author's clock may be that far off the joiner's. A first answer not fitting one frame (with
  its other items or history) goes in several `RoomState`s, each ≤ 1 MiB; last sets `synced`.
  Once `synced` arrived, joiner sends peer the non-post items first answer didn't show,
  and posts of the same window (`sent` ≥ `since` minus 1 h, none when `since` = 0) it didn't show:
  its **catch-up**, in as many `RoomState`s as needed, last with `synced`; an empty `RoomState`
  with `synced` if nothing to send. The responder drops any catch-up post whose `sent` is below
  `since` minus 1 h (or any catch-up post when `since` = 0) and accepts at most `keep_posts`
  catch-up posts, so a joiner sending `since = 1` cannot dump old posts to flush room history.
  Thereafter both sides only push (§4.1).
- `since` = joiner's own clock, not a `sent`: last time it had a neighbour of room, or 0 when
  it holds no post of room, also after a restart that kept none. On rejoin or after a partition,
  the joiner keeps its `since` at the pre-rejoin time until it has completed `synced` with at
  least 2 neighbours (or its only reachable neighbour), rather than advancing `since` on the first
  neighbour alone, preventing silent history loss from a single lagging neighbour. A returning
  joiner thus gets what it missed plus the hour before, whatever authors' clocks, and sends back
  only that hour, not its whole history. Node with `since` 0 gets the whole history, sends no post.
- Node MAY keep its history across a restart, with the admits, bans and `KeyDrop`s it holds
  and its `since`; kept items pass §4.4 checks again when taken back, posts past the history window dropped.
- History posts pass §2.5 and §4.4 checks like any other, except the rate.
- Members hold history, only while in room; a room whose members all leave keeps
  nothing. Nobody else stores posts, unlike chat, which stores nothing at all
  ([`chat.md`](chat.md) §2).

### 4.4 Receiving an item

Node checks an item before anything else: size, signature, content first, then time, then rules
of §2 and §3. Content failure is a fault whatever those rules say of the item; the closed or
private room form (§2.5) is a rule. Then:

| Item | Node |
|---|---|
| valid, and new to it (newer room info, admit, ban, presence or `KeyDrop`, or unknown post id) | keeps it, passes it on (§4.1) |
| valid, not new | drops it. Normal: items arrive via several neighbours |
| valid, dropped by a rule of §2 or §3 (banned author, author not admitted, generation behind, post of the other form of a room with a secret, signer not a moderator, a limit per room or per neighbour) | drops it, doesn't pass it on. No fault of neighbour, which may not have known |
| fails its signature or content check | drops it, closes exchange, refuses that node as neighbour of any room for 24 h *(initial)* |
| fails a time check (`issued` or `sent` ahead, `expires` passed, post older than history window) | drops it. Clocks differ: no fault of neighbour |

- **Rate of an author.** Node passes on ≤ 20 *(initial)* posts per author key and minute, drops
  the rest without fault (value of [`chat.md`](chat.md) §2); ≤ 1 presence per member key and
  minute *(initial)*, plus one with `left`; ≤ 60 admits, bans and `KeyDrop`s per signer and minute *(initial)*. A
  neighbour is at fault only when, in any 10 s, it passes on more than 10× a limit's 10 s share,
  rounded up: > 40 posts of one author key, 10 presences of one member key, or 100 admits, bans
  and `KeyDrop`s of one signer. Resent items count again. Node then closes exchange.
- **Rate of a neighbour.** Member keys cost nothing, so author rate doesn't bound a node signing
  with many. Node takes ≤ 600 *(initial)* items per neighbour and minute, not counting first
  answer and joiner's catch-up (§4.3); drops the rest without fault. Fault rule above applies
  here too: > 1,000 items in 10 s.
- **First answer, catch-up, and outbound pacing.** No rate of this section applies to items of a
  first answer or joiner's catch-up (§4.3), up to as many of each kind as a node holds (§2.2 to
  §4.3): 1,024 admits of one moderator come in one answer. Further items are rated. A node MUST NOT
  live-push old history items received during first-answer/catch-up to already-synced neighbours
  (only new live items and RoomInfo/governance updates are pushed), and MUST pace all outbound
  live pushes per neighbour strictly below 600 items per minute (and ≤ 100 items per 10 s) so
  honest nodes never trip a neighbour's `> 1,000 items in 10 s` fault. Room info has no rate and
  is always passed on.
- **Waiting for room info.** Node holding no room info, or one with lower `seq` than a
  neighbour's `RoomJoin.info_seq` named, keeps an admit, ban or `KeyDrop` with non-moderator
  signer for 60 s *(initial)* without passing on, and rechecks it when room info arrives; ≤ 64
  *(initial)* such items per room, oldest dropped beyond. Otherwise a non-moderator-signed item
  is dropped at once, without fault. First answer brings room info before other items (§4.1).

### 4.5 Neighbours

- Node aims at 3 neighbours per room, keeps 2 to 4 *(initial)*; below 2 looks for more (§5). If
  it can't reach 2, it stays in room with what it has.
- Neighbours subject to bucket diversity limits: ≤ 1 per host, 2 per site, 4 per block
  ([`ip-diversity.md`](ip-diversity.md) §1 and §2).
- **A node is in at most 16 rooms** *(initial)*. Own limit: the 16 topics of
  [`pubsub.md`](pubsub.md) §2.3 don't count towards it.

### 4.6 Fetching media

A member gets the file of a post's `media` (§2.6) from **its neighbours of that room**, with the
file stream of [`Protocol.md`](../Protocol.md) §12, on the connection of the room exchange.

```protobuf
// FileRequest (Protocol.md §12.1), field 10:
  bytes room = 10;            // 16 B: media of this room (room.md §4.6); absent = a regular request
```

- Downloader sends `FileRequest` with `root` and `room` only to a peer it has a room exchange of
  that room with, on that exchange's connection. Never through Kad sources or a stranger: the
  author doesn't learn who reads, and room media stays inside room.
- **Uploader serves** a `FileRequest` with `room` when: requester is its neighbour of that room on
  this connection; it holds a post of that room whose `media` names `root`, valid by §2.6, itself shown by §2.8;
  `size` ≤ the room's `media_max`; it holds the whole file **as media of that room** (fetched for a post of it, or
  posted there by its user), of exactly that `size`. Otherwise `Error{NOT_FOUND}`, also
  for a node in no such room: says nothing of other files. A shared file, or media of another room, isn't
  served: a post can name any root, and an answer would tell who holds it. Which room a held file belongs to is kept over a restart; unknown →
  not served until fetched or posted again.
- **Media slot.** A served request gets `FileStatus` with `rank` = 0 at once: a slot beside the
  regular ones and the short slots of [`name.md`](name.md) §6.4, with its rules. Belongs to that
  file, ends with its stream without the hold of [`Protocol.md`](../Protocol.md) §12.5, counts
  in no queue entry or 30 min budget. ≤ 8 *(initial)* media slots at once globally and ≤ 2
  *(initial)* per neighbour; beyond either → `Error{BUSY}` with `retry_after`.
- **Media budget.** Uploader takes a served file's `size` from a bucket of bytes holding at most
  64 MiB *(initial)* globally (at most 16 MiB *(initial)* drawn by any one neighbour within 10 min,
  so one neighbour cannot starve all rooms), refilled at 180 KiB/s *(initial)*, over all rooms. A
  request whose `size` the bucket doesn't hold → `Error{BUSY}`, `retry_after` = time until it does. So any hour
  carries ≤ 64 MiB + 633 MiB: ≤ 200 KiB/s on average, with bursts. At the 16 MiB cap that is
  43 full-size files an hour. Per neighbour ≤ 30 *(initial)* media requests a minute, `BUSY`
  beyond. Media slots count towards the upload rate the node allows, like any slot.
- `want_sources` ignored, `sources` empty: a member's sources are its neighbours.
- Blocks, hashes, bad blocks: [`Protocol.md`](../Protocol.md) §12.2 to §12.4 unchanged. A bad
  block from a neighbour counts as any; a neighbour stays a neighbour.
- **Downloader** asks its neighbours in turn; `NOT_FOUND` or `BUSY` → next. None has it: asks
  again when a neighbour joins, else every 60 s *(initial)*, for ≤ 10 min *(initial)*, then
  stops until its user asks.
- **Holder.** Node SHOULD keep media it fetched or posted while it holds a post naming it, and
  serve it; MAY drop it earlier to bound its disk, then answers `NOT_FOUND`. In a room with a
  secret it keeps the file as transferred (sealed), opening it to show. Media thus spreads
  hop by hop from author through members that showed it.
- A neighbour predating this section ignores field 10 and answers as for any file: mostly
  `NOT_FOUND`, else a queue place, which downloader leaves (closes the stream) and goes on.

---

## 5. Finding members

Member publishes a `SUB` record ([`pubsub.md`](pubsub.md) §5) under the room's Kad target:
`room` for public, `target` of the current hour for private or closed (§1.2).

- It is the record of [`pubsub.md`](pubsub.md) §5 in every way: source record bound to the
  connection, unsigned, lifetime 60 min *(initial)*, re-stored every 30 min while in room
  and out of turn on own `Peer` change, with that section's per-target limits.
- **A private or closed room stores under target of the hour.** Member stores under the new
  target at once when the hour changes (under an anonymous key: the hour of its reading,
  [`hops.md`](hops.md) §1 **Clock**). In an hour's first 10 min *(initial)* a member finding
  nobody also looks under the previous hour's target, in the last 10 min under the next hour's,
  as [`live.md`](live.md) §10.4 does.
- **Joining** as in [`pubsub.md`](pubsub.md) §5: member looks up `SUB` records under target,
  sends `RoomJoin` to peers from the answer and from `RoomState.peers` until it has its
  neighbours, publishes its own record. Failed dials count under
  [`ip-diversity.md`](ip-diversity.md) §2.5 limits, a room counting as a file.
- **A member under its anonymous key** ([`hops.md`](hops.md) §1) stores an `ANON` record under
  target instead of `SUB`, as [`pubsub.md`](pubsub.md) §5 says; its member key MUST NOT be
  used under its node key as well. A `Peer` naming it carries its node ID alone
  ([`hops.md`](hops.md) §3.3). Under that key a node in no room answers `ROOM_LEFT`, not
  `Error{UNSUPPORTED}`, as a hidden node does for topics and streams.
- A LAN peer ([`lan-discovery.md`](lan-discovery.md) §3) MAY be a neighbour; its address isn't
  passed on in `peers`.

### 5.1 Listed rooms

Owner of a **public** room MAY list it, so users find it by the words of its title. Nothing is listed
unless the room key says so (`RoomInfo.listed`, §2.1).

```
"ed3kroom" ‖ 0x01 ‖ RoomList        magic: 65 64 33 6B 72 6F 6F 6D 01
```

```protobuf
message RoomList {            // file above, and type 67 (§5.2)
  repeated RoomEntry rooms = 1;  // at most 32 (initial)
}

message RoomEntry {
  bytes    id = 1;            // 1 to 16 B (§1.2)
  RoomItem info = 2;          // room info, signed by the room key: `info.key` = room key
}
```

- **Entry valid** when `info` is a room info passing the checks of §2 under
  `room = H("ed3k v1 room", info.key ‖ id)[0..16)` with `info.key` as room key and without secret
  (so never `closed`), and `listed` is in the future. Reader drops an invalid entry, keeps the rest;
  of two entries for one room, the winner by §2.1. A room info the reader holds
  of that room counts too: unlisted there, or a later one, beats the entry. `info.key` and `id` are the link (§1.3).
- File ≤ 256 KiB *(initial)*, magic included, as is an answer of §5.2; larger is refused. Writer
  leaves out entries that don't fit.
- **Owner** shares a file with its room's entry alone, named `<title>.ed3kroom` (`/`, `\`, control characters as `_`); keywords are whole
  words, so it MAY add beginnings of title words (≥ 4 characters, at most 16) after the title.
  **Room list files only**: no other file or record gets word beginnings, its keywords stay those of
  [`Protocol.md`](../Protocol.md) §10.1. Publishes and
  renews it under its keywords like any file ([`Protocol.md`](../Protocol.md) §10), searchers find it
  with `Query.ext` = `ed3kroom`. `ed3kroom` is the name's extension, no keyword: no target common to
  all rooms. New room info → new file, old one no longer shared. Keyword records of an unshared
  file still find it until they end, up to 7 days ([`Protocol.md`](../Protocol.md) §10.3); a
  searcher fetching it from no source finds nothing, and `listed` bounds an entry anyway. An owner under its anonymous key
  ([`hops.md`](hops.md) §1) SHOULD NOT list; under its node key, listing ties that node to the room.
- Uploader SHOULD give a request for a room list file a short slot ([`name.md`](name.md) §6.4).
- **Searcher** fetches found files ≤ 256 KiB, shows valid entries only, title from the room info, never
  the file name. Joining is a user's act. Members (`SUB` records, presences) are a hint: cheap to fake.

### 5.2 Rooms a friend recommends

```protobuf
message RoomListQuery { }     // type 66; answer: RoomList, type 67
```

Request and answer ([`Protocol.md`](../Protocol.md) §5.2) between friends ([`friend.md`](friend.md) §1).

- Node answers with the entries of rooms **its user marked as recommended**, valid by §5.1, or
  with an empty `RoomList`. Being in a room recommends nothing. Never a room with a secret, nor one joined under its
  anonymous key.
- **No hearsay**: entries of other friends' answers are not passed on.
- Only friends are answered; `Error{DENIED}` to any other node, and to all under an anonymous key ([`hops.md`](hops.md) §3.3). Node without `ROOM` answers
  `Error{UNSUPPORTED}`. Check order: `UNSUPPORTED`, `MALFORMED`, `DENIED`, then ≤ 1 answer per peer
  and 10 s *(initial)*: `Error{BUSY}` with `retry_after`.
- Asker finds the friend by its `FRIEND` record ([`friend.md`](friend.md) §4), then asks on the
  connection. Nothing is stored in Kad for a recommendation: no target names it. Client asks
  when its user wants to see friends' rooms, not more often than every 5 min *(initial)*, and MAY
  keep entries until `listed`.

---

## 6. Showing a room *(informative)*

- Client shows posts as plain text; follows no link and fetches nothing a post names until the
  user asks: a post naming a file only its author shares would tell author who reads the
  room. Media of §2.6 is the exception: it comes from neighbours (§4.6), who already see
  the member's posts, so fetching it tells nobody new.
- **Showing media.** Client MAY fetch and show media at once. It SHOULD decide the format by the
  bytes, not `type`; show only formats it decodes safely (PNG, JPEG, GIF, WebP; video only if
  the user allows); never run scripts (no SVG); cap pixels and frames before decoding; play video
  muted. It SHOULD let the user turn showing off, then show `text` and fetch on a click, and MAY
  limit fetches per room and hour, then show further media as a click to fetch.
- **Files** (§2.6): client MUST NOT fetch one without a click, nor open or run one by itself.
  It MAY show a text as plain text; it hands a download list only to its user's own
  add-download step, starting nothing; anything else it offers to save at most. Media whose
  bytes are no format it shows is handled as a file.
- Client shows a member by nick plus part of its member ID, so same-nick members are told apart;
  marks moderators' posts.
- Posts shown in `sent` order; a post whose `sent` is far from arrival time MAY be marked. `sent` is
  rounded and shifted (§1.1), so a client MAY show posts taken live at, and in order of, arrival by
  its own clock, and its own posts at the time written. Mark only beyond ~5 min.
- A client MAY hide posts of a member ID that a followed filter list names as `AUTHOR`
  ([`filter-list.md`](filter-list.md)). A list doesn't stop it passing those posts on, nor
  taking that member as neighbour ([`filter-list.md`](filter-list.md) §3).
- User muting, for themselves alone, is local; a ban is what a moderator does for room.
- One member writing another alone: an invite to a private room (§2.7), offered by the client only for
  members that set `invites`. Chat ([`chat.md`](chat.md)) needs a node ID, which a room doesn't show; a member
  wanting lasting contact gives a friend link ([`friend.md`](friend.md)), in the private room.

---

## 7. What an attacker can do

| Attack | What limits it |
|---|---|
| **Post as someone else** | Impossible without that member key; every hop verifies |
| **Change a post on the way** | Signature covers `sealed` and `text`; every hop verifies |
| **Show an old post again** | Post id known, or older than history |
| **Flood a public or private room** with new member keys | Keys cost nothing. Author rate bounds each key, neighbour rate each node (§4.4), moderators ban; a flooded room turns `moderated`, dropping posts and presences of non-admitted keys |
| **A banned member of a private room reads on** | Possible: it holds secret. That's what a closed room is for (§3.1) |
| **A removed member of a closed room reads on** | Not what's posted from the next generation; reads what it held before. A member still relaying posts to it leaks them; no key stops that |
| **A removed member posts under its old key** | Dropped: banned or no longer admitted (§2.5). Holding the key doesn't help |
| **A member that passes nothing on** | Neighbours have others; mesh keeps 2 to 4 per node. Diversity limits raise the cost of surrounding a member |
| **Send bad items** | One per attacker node; that node is then refused as neighbour of every room for 24 h (§4.4) |
| **Fill the room's Kad target** with records of non-member nodes | Wasted dials, limited as for false sources ([`ip-diversity.md`](ip-diversity.md) §2.5) |
| **A moderator turns against room** | Can admit, ban other members, take back their posts and hand keys to whom it wants, until owner drops it from `mods`; its admits, bans, `KeyDrop`s and retractions then stop counting (§2.1, §2.8, §3.2). Can't ban owner's other moderators. Owner key can change everything |
| **Owner key is taken** | Nothing helps; no successor key (§11) |
| **Flood media** | Author rate (§4.4) × `media_max`; each uploader's media budget (§4.6) bounds what it sends; clients limit fetches per room and hour (§6) |
| **A file that attacks the decoder** | Client decodes by bytes, few formats, capped size (§6); showing can be off |
| **A file that runs or downloads something** | Files only with owner's `files`; fetched on a click, never opened or run by itself; a download list goes only to the user's add-download step (§6) |
| **Find who holds a media file** | `FileRequest` without `room`, or from a non-neighbour: `NOT_FOUND` (§4.6). No source records |
| **Unlawful media** | Members that show media hold it on disk; a moderator bans, `media_max` 0 turns media off, `files` off other files; client MAY not fetch without a click |
| **List a room that isn't one's own, or with a false title** | Entry needs the room key's signature (§5.1) |
| **Flood the listing** with many rooms | Keys cost nothing: signatures don't stop it. Keyword limits per publisher key and site ([`Protocol.md`](../Protocol.md) §10.8); friends' recommendations (§5.2); filter lists on the publisher |
| **Invite spam** (§2.7) | `invites` off by default; one open invite per author, 16 in all; mute; author rate; moderators ban. New member keys cost nothing: a flooded user turns `invites` off |
| **Flood the history with hidden invite posts** | Moderators see a count per author (§2.7); author rate; moderators ban |
| **Change an old post** by a back-dated edit (§2.8) | Ends with history; shown as edited; only the author's own posts; both posts held as signed |
| **Change or take back another's post** | Same author required, or a moderator to take it back (§2.8) |
| **Copy or replay an invite** | Author and room are in `kw`; post id known, `sent` ≤ 24 h, a declined room isn't asked about again |
| **Invite to learn a node's address** | Accepting shows it, as any room does its neighbours; user is told; anonymous key for those who hide |
| **Two moderators start a generation at once** | Every node takes the same one; if it wraps a key one of them banned, that one starts another (§3.2) |
| **Re-sign another's post** to push it out | Post id covers the member key (§2.5): two posts |
| **Show a newcomer a closed room as a private one** | Posts nothing without a room info (§2.1) |
| **Join again and again** for the history | First answers rated (§4.1) |

---

## 8. What it shows

| To whom | What |
|---|---|
| A neighbour | node ID, address, member key of this room (closed room: after both showed an admit) |
| Every member | member keys, nicks, posts of room; closed room: who admitted whom |
| A storing node of the room's target | addresses of members publishing there. Public room: anyone with link computes target; private or closed: target changes hourly, can't be tied to a room |
| A holder of a closed room's secret without an admit | one member key and its admit (§4.2) |
| Anyone with a filter list | that a member ID of a room is author it names, as for any key |
| Someone who later takes a member key or a member's disk | posts of its current generation and the history window before (§3.2, §4.3); private room: every post members still hold; media it cached |
| A neighbour | which media of the room the member fetches (§4.6) |
| Anyone, of a listed room | room info; that the publishing node lists the room (§5.1) |
| A friend | rooms the user marked as recommended (§5.2), so likely rooms it is in |
| Every member, of an invite (§2.7) | that its author invited someone, and when; not whom, nor what. Which members take invites |
| The other member of an accepted invite | node ID and address, or the anonymous key; that both member keys are one person's |

- Member key keeps rooms apart, and apart from node: neighbours see node ID, but a post
  reaches the rest of room without it.
- A member not wanting neighbours to see its address joins under its anonymous key (§5).

---

## 9. Cost

| | Size |
|---|---|
| Post | ~200 B for a short line, ≤ 8 KiB; to each neighbour once |
| Presence | ~150 B per member per 5 min, to each neighbour once |
| `KeyDrop` | 64 B per member: 64 KiB for 1,024 members, per generation, so once a day |
| History at a join | ≤ 1,000 posts by default: ~200 KB for short ones, at most a few MiB; ≤ 10,000 when owner sets it |
| Media | ≤ `media_max` per post, ≤ 16 MiB; at an uploader ≤ 200 KiB/s on average per hour (§4.6) |
| Connections | ~3 per room, held open; ~48 for 16 rooms |
| `SUB` record | one store per 30 min, on ~8 nodes |
| Invite | a post of ~550 B, once; one X25519 per invite at members taking invites |

A room of 1,000 members, all present, sends each member ~0.5 KB/s of presences per neighbour.
Protocol doesn't limit room size, except admits of 1,024 keys in a closed room (§2.2).

---

## 10. Alternatives considered

| Alternative | Pro | Con |
|---|---|---|
| **A topic of [`pubsub.md`](pubsub.md)** with a type for rooms | no own messages | topic holds one item, the newest; room holds many, plus history |
| **Chat to every member**, each post sent by its author to all | nothing new on the wire | author connects to every member; needs their node IDs |
| **One node hosts room** and passes posts on | order and history in one place | a server, which ed3k leaves to index nodes (`Protocol.md` §11); reads every post |
| **Posts in Kad**, as signed records | offline members read later | record lifetime and size; every post a store on 8 nodes; a store anyone can fill |
| **Media from any source**, published as a shared file | spreads faster | ties member key to node; author sees every reader; anyone with the root fetches closed-room media |
| **Media inside the post** | no transfer | 8 KiB item cap; every post to every neighbour whether shown or not |
| **Node key as author** | friend recognised in a room | every post tied to node and all it shares; rooms tied to each other |
| **Mesh as the only gate**, no sealing | no keys to hand out | removed member still holding secret reads on whenever it slips in; on-disk history stays readable |
| **Messaging Layer Security** (RFC 9420) | forward secrecy and post-compromise recovery, any group size | ratchet tree whose changes every member must apply in same order, needing one ordering service |
| **A sender key per member**, as in Signal groups | removed member reads nothing new; no moderator for keys | every member hands its key to every other over two-party channels at every change: n² messages |
| **Sealing each post to every member** | no shared key | post grows with room |
| **A key per epoch in a hash chain**, as for paid scopes ([`subscription.md`](subscription.md) §4) | no moderator online per epoch | chain can't leave out a member: holder of a key holds every earlier one of its season |
| **Private messages inside the room**, each sealed to one member | no second room; node stays unknown to the other | every member carries, keeps and counts strangers' talk; shows who talks, when, how much; no media |
| **A chat request naming the node** | chat as it is | ties member key to node for good; only while both are online |
| **Invite naming its recipient** | others needn't try their key | room sees who talks to whom |
| **A body of its own for invites** | no `text` line at old clients | older nodes drop an unknown `RoomBody` kind and don't pass it on (§2): it reaches only members linked through newer nodes |
| **A body of its own for edits** | no further post at old clients | as for invites |
| **Nodes dropping a retracted post** | frees history | a sealed retraction is unreadable to nodes lacking the key; post id forgotten → post comes back by a neighbour |
| **Listing all rooms under one target** | a full list in one lookup | hot spot, flood target ([`live.md`](live.md) §11) |
| **A Kad record per friend holding its rooms** | found while the friend is offline | record size; a store per friend and 4 h; the friend is reached for chat anyway |
| **Rate limits by proof of work** on new member keys | flooding costs something | honest low-power members pay too; moderation cheaper |

---

## 11. Open points

- Every number *(initial)*; none measured.
- **Succession.** No successor for a lost or stolen room key, as for channels
  ([`live.md`](live.md) §12).
- **All listed rooms without a word**: index nodes ([`live.md`](live.md) §11 option 3).
- **Paid rooms**, a fourth scope kind in [`subscription.md`](subscription.md) §2.
- Closed room larger than 1,024 members.
- A generation needs a moderator online (§3.2). Whether any member may start one when moderators
  are away long.
- Recovery after a member key is taken: thief reads until the next generation without that
  member, and a moderator can't tell.
- Whether a member sharing a member key across its own devices should be allowed, as a pass
  allows `devices` ([`subscription.md`](subscription.md) §5.3).
- **A room with every member away** keeps nothing (§4.3). A store outside room (Kad records
  of sealed posts) was left out on purpose (§10).
- Private chat as a closed room, for forward secrecy: the inviter doesn't know the other's new member key yet.
- Media from members that don't show it: a neighbour lacking a file could fetch it for the
  asker. Left out: it would cache files its user chose not to.
