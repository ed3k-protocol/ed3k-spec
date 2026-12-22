# Extension: other names of a file (`alias`)

**Status:** draft 0.1 (2026-10-12; 2026-12-22: site count, two reports above 1, §3). Implemented (packmule). Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §7.4, §10.3, §10.7. § = this document unless a document is named.
**Capability:** none. Record kind 13, `ALIAS`. One field each in `Record`, `Store`, `KadAnswer`.
**Required of every `ROUTER`:** storing and returning the record kind `ALIAS` (§3), for every scheme, known or not. The rest is optional.

A file's one ed3k identity: its BLAKE3 root (`Protocol.md` §7.1). Outside ed3k the same bytes
have other names (eD2K hash, torrent infohash, file-hoster link, magnet-link SHA-1). This is the
one way from such a name to the root.

- **`ALIAS` record**: *the thing with this name is the file, or the set, with this root.*
  Publisher-signed, stored in Kad under a hash of the name.
- Kind of name = **scheme**, a short string; storing nodes need no scheme knowledge to store
  its records. **A later-joined network or data source needs a scheme name and a document; no new
  record kind, no network upgrade.**
- §5: rules for every such document, so whatever is joined ends under the root.

Users: [`torrent.md`](torrent.md), [`hoster.md`](hoster.md) (hoster links), [`usenet.md`](usenet.md).

---

## 1. The record

```protobuf
// in enum Kind (Protocol.md §10.3):
ALIAS = 13;

// in Record (Protocol.md §10.7):
Alias alias = 11;

message Alias {
  string scheme = 1;          // the kind of name (§2)
  bytes  id = 2;              // the name, in the form the scheme fixes; 1 to 64 B
  Relation rel = 3;
  bytes  root = 4;            // 32 B BLAKE3 root
  uint64 size = 5;            // size of the file with that root
  string name = 6;            // its file name
  uint32 set_files = 7;       // SET and PACKED: as in FileInfo (file-set.md §3)
  uint64 set_size = 8;
  string entry = 9;           // PACKED: path of the file inside the archive, "/" between components; absent = the only file
  string password = 10;       // PACKED, and SET of `b3`: password of the archive, if it has one
  // fields 11, 12 belong to the optional Usenet posting extension (usenet-post.md §6.1)

  enum Relation {
    SAME = 0;                 // the bytes that `id` names are the file `root`
    SET = 1;                  // `id` names several files; `root` is the manifest that lists them
    PACKED = 2;               // `root` is the manifest of an archive; unpacked, it gives the file `id` names
  }
}

// in Store (Protocol.md §10.3):
repeated Signed aliases = 11; // ALIAS

// in KadAnswer:
repeated Signed aliases = 18; // answer to a search of kind ALIAS
```

```
target = H("ed3k v1 alias", len(scheme) as 1 byte ‖ scheme ‖ id)[0..16)
```

- Signed by publisher like a keyword record (`Protocol.md` §10.7). Lifetime at most 7 days *(initial)*, re-stored 2 h *(initial)* before its end (`Protocol.md` §10.3 7-day records).
- `scheme`: 1 to 16 bytes of `a`–`z`, `0`–`9`, `-`.
- `entry` ≤ 255 bytes, `password` ≤ 128 bytes.
- Target hashes the name, but `scheme`, `id` are record fields: storing node holds every stored
  name in clear, unless the scheme's `id` is itself a hash (`url`, [`hoster.md`](hoster.md) §4).

---

## 2. Schemes

| Scheme | `id` | Relation | Defined in |
|---|---|---|---|
| `ed2k` | 16 B eD2K hash ‖ file size as 8 B, big endian | `SAME` | `Protocol.md` §7.4, §14.4 |
| `md5` | 16 B MD5 of the file | `SAME` | §4.1 |
| `sha1` | 20 B SHA-1 of the file | `SAME` | §4.1 |
| `sha256` | 32 B SHA-256 of the file | `SAME` | §4.1 |
| `btih` | 20 B infohash, version 1 or hybrid torrent | `SET` | [`torrent.md`](torrent.md) §5 |
| `btmh` | 32 B infohash, version 2 or hybrid torrent | `SET` | [`torrent.md`](torrent.md) §5 |
| `url` | 32 B hash of a link in canonical form | `SAME`, `SET` | [`hoster.md`](hoster.md) §4 |
| `b3` | 32 B BLAKE3 root of a file: `PACKED` the output, `SET` an archive's first volume | `PACKED`, `SET` | [`hoster.md`](hoster.md) §6, §6.1 |
| `nzb` | 32 B hash of a Usenet post's message IDs | `SET` | [`usenet.md`](usenet.md) §1 |
| `nzb-file` | 32 B hash of the message IDs of one file of a post | `SAME` | [`usenet.md`](usenet.md) §1 |

- **New scheme registered by a document** fixing `id` form, allowed relations, claim check (§5).
  Until listed here, an implementer needing one SHOULD use a name starting `x-`.
- Scheme names **content**, never where a node is. Names with changing bytes (edited web
  address, feed): handled by the scheme's document.

---

## 3. Publishing, storing, searching

**Publisher**

- A node publishes `ALIAS` only for a root it shares, and only when it has itself seen that name and root
  belong together: it holds the complete file under the root and computed the name from those bytes (an
  earlier hash of the file counts while its size and modification time are unchanged), or verified the same
  bytes under both (`Protocol.md` §14.4). Scheme documents say what this means for set, archive.
- **Deleted file.** A file it held verified and deleted after its own use (archive volumes after
  unpacking, repair files) keeps the condition above while the name still delivers the bytes: the
  name's own network asked ≥ once per 7 *(initial)* days
  (`url`: resolver checks the link, [`hoster.md`](hoster.md) §3; `nzb-file`: sampled articles
  still on a news server). Check finds them gone → records end (not stored again; held ones run
  out); check can't tell → kept.
  Deleted by the user → end at once. It MAY end them earlier by age (365 *(initial)* days from
  deletion, local setting). No `SOURCE` for it: the root may have no ed3k source, the
  name's network delivers it and the root verifies those bytes.
- It publishes ≤ 4 *(initial)* records per root and scheme.

**Storing node**

| Check | Rule |
|---|---|
| Signature, `expires` | as keyword record (`Protocol.md` §10.7) |
| Content | `alias` only. `root` 32 B, `id` 1 to 64 B, `scheme` per §1, `name` ≤ 255 B UTF-8, `entry` ≤ 255 B, `password` ≤ 128 B; else `REJECTED` |
| Target | request target = computed from `scheme` and `id` |
| Count | one record per publisher and claim tuple `(target, root, rel, entry, password)`. Per target ≤ 2 *(initial)* claim tuples per publisher key, 8 *(initial)* per publisher site ([`ip-diversity.md`](ip-diversity.md) §2.4); more → `REJECTED`, checked before target; a claim tuple counts as a file in `Protocol.md` §10.8 (including its `lifetime / 2` quota window). ≤ 64 *(initial)* distinct claim tuples per target; more → `FULL`. ≤ 3 *(initial)* records kept per claim tuple per target (below) |

- No scheme-dependent checks; stores records of unknown schemes. Cannot check the claim.
- **Records per claim tuple.** Keyed by `(target, root, rel, entry, password)` so an attacker
  cannot substitute a forged archive `password`, `entry` or `rel` while inheriting honest sites'
  `sites` count. ≤ 3 *(initial)* records per claim tuple per target, distinct publishers and sites,
  using `Protocol.md` §10.8's stable secret-hashed site ranking (`H("ed3k v1 keep", secret ‖ target
  ‖ tuple_hash ‖ site)`, `tuple_hash` = any hash of the claim tuple, local to the node) and short-`expires` eviction protection (a new site's record whose
  remaining lifetime is shorter than `min(victim's remaining lifetime, lifetime / 2)` never evicts
  an unexpired kept record). Kept record's site = site ([`ip-diversity.md`](ip-diversity.md) §1) of
  the address of the `Store` that last stored it, renewal included.
  - A record of an already-kept publisher replaces its old one, from any site; kept record takes this
    `Store`'s site.
  - Else a record from a site holding a place replaces that site's, subject to the short-`expires`
    rule above (two of one site, or rule not met: `Protocol.md` §10.8 rule 2).
  - Record from another site: added while fewer than 3 are kept, else replaces the worst-ranked
    kept record only if the new site ranks lower AND satisfies the short-`expires` rule; otherwise
    still counted toward `sites` and answered `STORED`.
  - `Store` with `signer` never replaces another publisher's record of another site; one not kept
    → `REJECTED` (`Protocol.md` §10.8). Else `STORED`.

  This is the storing node's limit; the 4 per root and scheme above limit one publisher over its names.
- **Sites per claim tuple.** Per claim tuple per target, remembers sites (as above: of each
  `Store`'s address) that stored a valid record for it, each until that record would have expired,
  even if displaced. `Store` with `signer` adds no site (unless later corroborated directly per
  `Protocol.md` §10.7); only stores answered `STORED` count. Site counts once; count saturates at
  255 *(initial)*. `sites` and the order below use this count.
- Search: ≤ 16 *(initial)* records in `aliases`, one per claim tuple, most publisher sites first;
  ties by `H("ed3k v1 page", secret ‖ root ‖ rel ‖ entry ‖ password)` as bytes, `secret` that of
  `Protocol.md` §10.3. Of a tuple's kept records the answer carries the one with the lowest
  `H("ed3k v1 page", secret ‖ root ‖ publisher key)`: no publisher picks which is shown, not
  even by frequent renewal. Site = group of [`ip-diversity.md`](ip-diversity.md) §1.
- `KadAnswer.sites` (`Protocol.md` §10.3): one entry per `aliases` entry, publisher sites counted for that
  claim tuple, 0 = not counted.
- Paged with `offset`, `more` as in `Protocol.md` §10.3, along this order; `offset` counts claim tuples.

**Searcher**

- Checks signature, `expires`, content as keyword record (`Protocol.md` §10.7) and Content row
  above, and that `scheme`, `id` give the searched target; else drops it.
- **Every record is a claim;** §4 says how each relation is checked.
- Merges answers by `(root, rel, entry, password)`; site count = lower median of the
  non-zero `sites` values reported for it, 0 when all are 0, above 1 only when ≥ 2 nodes report
  above 1; an index node's value as it is ([`keyword-load.md`](keyword-load.md) §4); ties → lower `root` then bytes first.
- Tries ≤ 3 *(initial)* roots per name, most publisher sites first.
- Publisher whose claim proved false: ignored from then on.

**What an attacker can do**

- **Fill a target** with 64 false roots, from ≥ 8 sites. Site ordering puts first the root named
  by honest nodes of several sites, displaced records included; each false record costs a
  signature under a node ID clients then ignore.
- **Make a client download a file it did not ask for.** §4 bounds cost per relation; nothing
  false is kept or passed on under the name.

---

## 4. Checking a claim

**The name the user started from is the judge.** A download started from an `ed3k:file` link is judged by its
root; an alias only adds sources. One started from a foreign name is judged by that name; the root is the claim.

| Relation | The claim is true when | Until then |
|---|---|---|
| `SAME`, name can check parts (`ed2k`) | same bytes pass under both hashes (`Protocol.md` §14.4) | false once a whole part passes under one hash and fails under the other |
| `SAME`, name is a hash of the whole file | complete file gives the name (§4.1) | file not shown complete |
| `SAME` and `SET`, name is a place (`url`) | `SAME`: bytes fetched there pass under the root. `SET`: manifest canonical, bytes from each member's link pass under that member's root | place = source like any other ([`hoster.md`](hoster.md) §4) |
| `SET` (`btih`, `btmh`) | manifest fits the torrent; data passes under torrent hashes ([`torrent.md`](torrent.md) §3, §4.2) | false once a piece fails under the torrent while its blocks pass under the roots |
| `SET` and `SAME` (`nzb`, `nzb-file`) | manifest fits the article list; articles agree with roots ([`usenet.md`](usenet.md) §3, §4.2) | false once an article passes its own checksum while its block fails under the root |
| `PACKED` | archive, unpacked, gives the file `id` names ([`hoster.md`](hoster.md) §6) | archive is a download of its own |
| `SET` (`b3`) | archive, unpacked, gives the manifest's members, no more ([`hoster.md`](hoster.md) §6.1) | each member a download of its own, verified under its root |

### 4.1 A hash of the whole file

`md5`, `sha1`, `sha256`: whole-file hash, can't check parts. From magnet links (`urn:sha1`),
HTTP headers (`Repr-Digest`, `Content-MD5`), download pages, file hosters.

- **Published** once the complete file matched, if told by such a source or if the client already has it for another reason. A client
  computes only the told type, once, for that check; it SHOULD NOT compute further hashes to publish them.
- A header counts only for the whole file as sent: no `Content-MD5` or `Content-Digest` of a range or a compressed body. An `ETag` isn't a hash.

- Client downloads under the claimed root; every block verified under it, so every sender known.
- When complete, the client computes the hash; if it equals the name, the claim is true. Else it tells the user another file was found, doesn't show it
  as the requested file, and ignores the publisher.
- False claim costs one download of a file that is what its root says. Client SHOULD compare
  `size` with the size it knows for the name before starting.
- MD5, SHA-1 broken for collisions: two files may share one such name; the root names one.

---

## 5. Rules for joining another network or data source

Every document joining a network or byte source to ed3k follows these; they keep one identity.

| # | Rule |
|---|---|
| 1 | **One identity on the wire.** Every ed3k message names a file by root. No request carries a foreign name (`Protocol.md` §7.4) |
| 2 | **No foreign protocol inside ed3k.** Client speaks the other network with its peers; ed3k carries at most a description of where bytes are |
| 3 | **A name is found through `ALIAS`.** A scheme, no new record kind |
| 4 | **A pairing is a claim** until the client checked it itself (§4). Blame for a false one stated per scheme |
| 5 | **Checked is not verified.** Bytes passing only a foreign check: not in a `have` bitmap, not sent to an ed3k node, until they pass under the root |
| 6 | **One store of bytes.** A client's data of a file = byte ranges; each network's bitmaps are views (`Protocol.md` §14.4) |
| 7 | **Several files are a set.** Multi-file thing = manifest ([`file-set.md`](file-set.md)); each file keeps own root, sources. Where every holder can compute the same manifest, the document fixes a canonical form ([`torrent.md`](torrent.md) §2) |
| 8 | **Another form of the bytes is another file.** Archive, encrypted or encoded copy: own root. What it turns into = an `ALIAS` relation (`PACKED`), never a second identity of the file |
| 9 | **A source of bytes is a field.** Fetch locations told in the file stream and beside the `SOURCE` record, as for HTTP sources ([`http-source.md`](http-source.md) §2). A new source kind gets its own field and a capability bit, so a node lacking it is never handed something it would fetch wrongly |
| 10 | **Nothing is run that a peer sent.** Code talking to another network or site ships with the client, never over ed3k |

**One exception, bounded: hoster proxy** ([`proxy.md`](proxy.md)). On a `proxy` stream of a
bidding queue entry only (`have` may go before the turn, pieces only in a paid priority turn):
`FileRequest.root` may be a link id and `ProxyAsk` carries the link (rule 1), and the proxy may
hold rootless pieces in that stream's `have` and send them, checked against its signed piece
commitments only (rule 5). Nowhere else: the buyer MUST NOT advertise such pieces in a `have`
to anyone but proxies of that link, serve them or publish a source record for them until they
verify under an independent root (proxy.md §6.3); the proxy shares the file under its root
only once it holds it whole.

How networks fit; last column: where specified, or not.

| Network or source | Name | Relation | Bytes come from | Specified |
|---|---|---|---|---|
| eD2K | `ed2k` | `SAME` | eD2K peers; part hashes check parts of 9,728,000 bytes | `Protocol.md` §14 |
| BitTorrent | `btih`, `btmh` | `SET` | BitTorrent peers; piece hashes | [`torrent.md`](torrent.md) |
| Web servers, cache servers | none needed: URL travels with the file | — | HTTP | [`http-source.md`](http-source.md) |
| File hosters | `url`; `b3` for archives | `SAME`, `SET`, `PACKED` | a resolver turning a link into a byte stream | [`hoster.md`](hoster.md) |
| Magnet links with `urn:sha1`, download pages with a checksum | `sha1`, `md5`, `sha256` | `SAME` | ed3k sources | §4.1 |
| Usenet | `nzb`, `nzb-file`; `b3` for archives | `SET`, `SAME`, `PACKED` | news servers; article checksum = foreign check (rule 5) | [`usenet.md`](usenet.md) |
| A catalogue on a chain (a video site) | none: chain names the set, set names the chain | — | ed3k sources; site's server or IPFS gateway as HTTP source. Content ID in the link = a place, not a name | [`chaintube.md`](chaintube.md) |
| A network with a tree hash of its own (a content ID over a block graph, a tiger tree) | a scheme for that ID | `SAME` for a file, `SET` for a directory | its peers or gateways; own hashes check parts, like eD2K's | no |

---

## 6. What it gives and what it costs

| | |
|---|---|
| A later network | a scheme name; today's storing nodes store its records |
| Kad | one record kind for all names; one ~150 B record per publisher, name, root |
| What a storing node can check | record sits under its own name's hash; nothing about the name |
| What a storing node learns | name in clear, and that a publisher has a file with it; for `url` only the link hash |
| Trust | none added. Record = signed claim, ranked by how many sites make it |

---

## 7. Alternatives considered

| Alternative | Pro | Con |
|---|---|---|
| **A record kind per network** (`TORRENT`, then one for links, …) | exact fields per kind; storing node can apply that network's checks | each new network = a kind every `ROUTER` must learn → joining = network upgrade. [`torrent.md`](torrent.md)'s first form |
| **A list of typed hashes in `FileInfo`**, in place of the one `ed2k` field | no lookup: names ride every file record | root → names, not name → root; grows every record; receiver can't check whole-file-hash names |
| **Requests by any hash type** | node could serve a file known only by a foreign name | second identity on the wire; data not verifiable under the root (`Protocol.md` §7.4) |
| **A scheme number** from a registry | 1 byte | two implementers adding a network at once collide; strings don't |
| **The name in clear** as the Kad target | storing node could check a name's form | storing nodes read every name; looking up a hoster link makes it public |

---

## 8. Open points

- `FileInfo.ed2k` (`Protocol.md` §7.4) and scheme `ed2k` say the same twice; when the field
  goes, the record remains.
- Search for one scheme's relation only? Today a target holds one scheme by construction.
- Reverse record, root → names. `MEMBER` does it for sets ([`file-set.md`](file-set.md) §6),
  `b3` `SET` for archives ([`hoster.md`](hoster.md) §6.1); nothing for plain names.
- All numbers are first values.
