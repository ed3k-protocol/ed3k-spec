# Extension: posting files to Usenet (`usenet-post`)

**Status:** draft 0.1 (2026-12-05). **DO NOT IMPLEMENT** (on hold, design only). Optional in wire version 1.
**Extends:** [`usenet.md`](usenet.md) §2, §3, §6, §7; [`alias.md`](alias.md) §1, §3; [`file-set.md`](file-set.md) §1, §6; [`hidden-set.md`](hidden-set.md) §4. § = this document unless a document is named.
**Capability:** none of its own; a node using it sets `SETS`. One field in the manifest, two in `Alias`. Message IDs derived from a root (§4).
**Required of every `ROUTER`:** storing and returning `Alias` records with the two fields of §6.1. The rest is optional.

[`usenet.md`](usenet.md) reads Usenet posts into ed3k. This is the other direction: a node
posts files it shares to its user's news server, so that **the files stay reachable while no ed3k
node holding them is online**, for anyone with a news account.

- Posted bytes = the shared files unchanged, or their sealed copies ([`hidden-set.md`](hidden-set.md) §4.2). Never an archive made for posting
  ([`alias.md`](alias.md) §5 rule 8): roots stay those of the shared files, sources merge.
- Result = an ordinary yEnc Usenet post. Its canonical post set and `ALIAS` records are those of
  [`usenet.md`](usenet.md) §3, §6: a node downloading it from an NZB with any Usenet program, then
  sharing it, publishes the same records.
- Manifest and article list are posted too, under **message IDs derived from their roots** (§4):
  a reader with the root finds them on Usenet without any ed3k source.
- A post is **checked after posting and then periodically** (§6); the result travels in the
  `ALIAS` records, so a node knows whether a post is worth asking before it asks.
- No ed3k message is sent because of posting. NNTP is spoken only with the user's news servers ([`alias.md`](alias.md) §5 rule 2).

---

## 1. What is posted

| Kind of post | Members posted | Article list, manifest | Records |
|---|---|---|---|
| **Open post** | files as shared, plain bytes, real names | public; manifest = canonical post set ([`usenet.md`](usenet.md) §3) | `ALIAS` `nzb`, `nzb-file`, `MEMBER`, as [`usenet.md`](usenet.md) §6 |
| **Sealed post** | sealed members of a hidden set, nameless | list: sealed member of the same set; manifest: sealed as [`hidden-set.md`](hidden-set.md) §4.1 (§3.2) | none: the set's own `HIDDEN` record leads to the list (§3.2) |

- A **post** = one Usenet post = one article list. A set too large or not flat enough for one post is
  split (§2.3); its manifest names every post (§3.1).
- **Who posts:** the user, by an explicit action on a file or set it shares ("Post to Usenet").
  A node MUST NOT post on a peer's request, and posts nothing it doesn't hold whole and
  verified.
- Zero-byte files are not posted: a file without parts has no file id ([`usenet.md`](usenet.md)
  §1). They stay in the author's set; the post leaves them out.

---

## 2. Making a post

### 2.1 Articles

| | Rule |
|---|---|
| Encoding | yEnc 1.3, multipart, line length 128 *(initial)* |
| Part size | 786,432 B decoded = 3 blocks *(initial)*; last part shorter. Parts start on block boundaries ([`Protocol.md`](../Protocol.md) §7.2): one failing block lies in one article; the range of [`usenet.md`](usenet.md) §2 is never a guess |
| `=ybegin` | `part=`, `total=`, `line=`, `size=`, `name=`; `name` = member name (open), first 16 characters of the root in base32 (sealed, as [`hidden-set.md`](hidden-set.md) §4.3) |
| `=ypart` | `begin=`, `end=` of the part, 1-based as yEnc |
| `=yend` | `size=`, `part=`, `pcrc32=`; `crc32=` of the whole file on the last part |
| Order | parts of one file in order; files in any order; up to 60 *(initial)* connections, local policy |

`size`, names, CRC-32 written this way pass every check of [`usenet.md`](usenet.md) §4; a
poster that can't write them so doesn't post.

### 2.2 Headers

| Header | Value |
|---|---|
| `Message-ID` | members: 20 random bytes, base32 lower case, `@`, 5 random bytes, base32: `<a@b>`, same shape as head articles. Manifest, article list: §4 |
| `Subject` | open post: `[i/k] "name" yEnc (p/n)` or random text, setting *obfuscated subjects*, default on. Sealed post: random text always |
| `From` | random `<x@y>` per post, never the user's name or address |
| `Newsgroups` | one group the user picks, from `alt.binaries.*`; default local |
| Others | none from the poster. No header, `User-Agent` included, names ed3k or the client |

- **Message IDs are the poster's:** a news server that replaces them makes the article list
  wrong. Poster checks each with `STAT` (§5.1); a server found to replace IDs isn't used for
  posting again.
- Random IDs, not derived from the root, for members: nobody can place false articles under them
  before the post exists (§9).

### 2.3 Splitting into posts

One post holds files with unique names, flat (canonical post set: `Member.dir` 0,
[`usenet.md`](usenet.md) §3), article list ≤ 32 MiB *(initial)*, about 500 GiB. A set exceeding
either is cut:

- One post per set directory, in `dirs` order; a directory still too large → split by member order.
- A sealed post has no names to clash (§2.1); cut by size alone.
- Posts of one set share nothing; each its own article list, manifest, records.

### 2.4 Repair files

Repair files (PAR2) are members like any other ([`usenet.md`](usenet.md) §5).

- Setting *repair files* for open posts, in percent, default 5 *(initial)*; 0 for sealed posts.
- Made from the posted files as they are, then posted after them. They are files of the post:
  shared, rooted, in the canonical manifest. The author's set doesn't list them (§3.1).
- ed3k readers verify every block under roots and need none; they serve Usenet-only readers and a
  post that lost some articles (§6.3).

---

## 3. What names a post

### 3.1 Open post

After posting, the poster writes the article list ([`usenet.md`](usenet.md) §2) and the
canonical post set (§3 there) **exactly as a downloader would**: from the message IDs it used and
the `=ybegin` values it wrote. It shares both as files.

An author MAY name its posts in its own signed set, so its followers find them without a `MEMBER` lookup:

```protobuf
// in FileSet (file-set.md §1):
repeated Posted posted = 16;

message Posted {
  bytes  list = 1;            // 32 B root of an article list (usenet.md §2)
  uint32 list_size = 2;
  repeated uint32 members = 3;  // per list entry, in list order: 1 + index into `files`; 0 = not of this set (a repair file)
  uint64 time = 4;            // Unix time the post was made
}
```

- At most 64 *(initial)* `posted` per manifest. A set version adding `posted` = new version
  ([`file-set.md`](file-set.md) §5).
- Reader checks before use: list has root `list`, size `list_size`; `members` has one value per
  list entry; entry *i* with a non-zero value has that member's `size`. Name is not compared:
  a post may carry obfuscated names (§2.2). Any failure: `posted` ignored.
- A canonical post set has no `posted` ([`usenet.md`](usenet.md) §3 "everything else absent").

### 3.2 Sealed post

- Members posted are the set's sealed members; article list = an ordinary article list, itself
  shared as a **sealed member of the same set**. The manifest is no member (it can't list itself):
  sealed as [`hidden-set.md`](hidden-set.md) §4.1, shared as such.
- The sealed manifest names it in `posted` (§3.1), `list` and `list_size` those of the sealed
  list. Reader opens the list after download ([`hidden-set.md`](hidden-set.md) §4.2).
- No canonical post set, no `ALIAS`, no `MEMBER` record: message IDs would lead from Kad to the
  articles, which reveals nothing of the content but lets anyone count or remove them.
- Reader path: `HIDDEN` record → sealed manifest (§4) → `posted` → sealed article list (§4) → articles.

---

## 4. Head articles

Manifest and article list are files a reader needs first; without an ed3k source they would be
the post's weak point. Each is posted itself, as **head articles**, under message IDs any holder of
its root computes:

```
seed(r, i) = H("ed3k v1 usenet head", r ‖ i as 1 byte)            i = 0 to 3, the try
id(r, i, p) = H("ed3k v1 usenet head part", seed(r, i) ‖ p as 4 bytes, big endian)    p = part, from 1
Message-ID = "<" ‖ base32(id[0..20)) ‖ "@" ‖ base32(id[20..25)) ‖ ">"
```

| | |
|---|---|
| `r` | root of the file posted: canonical post set, article list; for a sealed post the sealed manifest, the sealed list |
| Encoding | as §2.1; `name` = first 16 characters of `r` in base32; repair files none |
| Try `i` | poster starts with 0. Server answers that the ID exists (`441` with a duplicate reason, or `STAT` finds an article it didn't post) → next try. Four failed → no head articles; post still made |
| Reader | asks `STAT id(r, 0, 1)`, then tries 1 to 3; first part's `=ybegin total=` gives the count. Every part checked as [`usenet.md`](usenet.md) §4, the whole file verified under `r` before use |
| Size | manifest ≤ 4 MiB, list ≤ 32 MiB: ≤ 49 head articles per post (6 + 43) |

- **Found from a root alone:** a reader with an `ed3k:file` link to a post set, or a
  `MEMBER` record naming one, fetches manifest and list from its news server when no ed3k node
  has them, then the members ([`usenet.md`](usenet.md) §4.1).
- Root of a set's own signed manifest (not a canonical post set): its author MAY post it as head
  articles too, with the same derivation; a follower whose ed3k sources for it are gone tries this.
- **Occupied first:** someone knowing `r` before the poster could post junk under all four
  tries. The poster posts head articles before publishing anything with `r`; afterwards, a later
  version or repost (§6.3) gets a new `r`. Junk fails under `r`, nobody is misled.

---

## 5. Order of work

1. **Check for an existing post** (§6.2). A live post of the same members exists → poster adds
   its own sources, posts nothing; user told.
2. **Check the server:** `CAPABILITIES` lists `POST`, or `MODE READER` answers `200`. Else no
   posting on that server.
3. **Post members** (§2.1, §2.2); repair files after them.
4. **Write and share** article list and manifest (§3); post them as head articles (§4).
5. **Check what was posted** (§5.1).
6. **Publish** (§5.2).
7. **Keep checking** (§6).

An interrupted post resumes: poster keeps message IDs and parts done; `STAT` tells what arrived.
A part posted twice under one ID is refused as duplicate by the server, and that's fine.

### 5.1 Check after posting

| When | What | Passes when |
|---|---|---|
| After the last article, 10 *(initial)* min | `STAT` every message ID, members and head articles, on the posting server | every one `223` |
| Same | `BODY` of ≥ 1 article per member, chosen at random, plus first part of each head file; decoded and its blocks verified under the member's root | all verify |
| After 2 h *(initial)*, if the user has accounts on other news servers | `STAT` a sample of 64 *(initial)* IDs per post on each | each server: all found, or the server marked as not reached by this post (local) |

- `STAT` missing (`430`) after 10 min: articles re-posted under their own IDs once; still missing after another 10 min →
  re-posted under new random IDs; list and manifest written anew before §5.2.
- `BODY` not verifying: the server alters articles; post fails, user told.
- This check **is** the poster's own decode of [`usenet.md`](usenet.md) §6: a poster that passed
  it publishes the rows only a node that decoded the articles itself may publish.

### 5.2 Publishing

Open post, as [`usenet.md`](usenet.md) §6 with this node as the decoding node:

| What | Note |
|---|---|
| Members | already shared; `SOURCE`, `KEYWORD` unchanged |
| Article list, canonical manifest | shared, `SOURCE` only |
| `ALIAS` `nzb`, `nzb-file` | with `checked` and `missing` (§6.1) |
| `MEMBER` | each member → post set |
| Author's set | new version with `posted` (§3.1), where the poster is the author and wants it |
| NZB file | written locally for the user, groups and subjects as posted, with the post set's `ed3k:file` link in its head ([`usenet.md`](usenet.md) §6) |

Sealed post: nothing published but the new version of the hidden set with `posted`.

**Posting without publishing.** Setting, default off. On → poster publishes no `ALIAS` or
`MEMBER` record for its posts; it shares the files as before and hands out the NZB. Nodes
downloading from the NZB with ed3k then publish the records themselves
([`usenet.md`](usenet.md) §6): the post enters Kad without the poster's key on it.

---

## 6. Checking a post later

Articles go away: retention ends, a server removes some on a notice, servers of one backbone
lose them together. A reader wants to know before asking; a holder wants to know before reposting.

### 6.1 The fields

```protobuf
// in Alias (alias.md §1):
uint64 checked = 11;          // nzb, nzb-file: Unix time articles were last asked; 0 = never
uint32 missing = 12;          // at that time: articles not found, out of the post's or file's total
```

- Set by a node that asked its news server itself (§6.2). A node that never asked sends neither.
- Storing node: `checked` ≤ now plus 1 h, else `REJECTED`; no other check.
- Both are claims, like everything in the record. A reader takes the newest `checked` of the
  records it got, ignores ones older than 30 *(initial)* days, and asks its own server anyway.
  A wrong claim costs one `STAT`.

### 6.2 Who checks, how

| | Rule |
|---|---|
| Who | a node sharing the post set (or holding it per [`alias.md`](alias.md) §3 "Deleted file") with a news account and setting *check posts* on, default on where an account is set |
| How often | every 7 *(initial)* days per post, at a random time, before re-storing its `ALIAS` records; the `nzb-file` rule of [`alias.md`](alias.md) §3 is this check |
| What | `STAT` every message ID of the list, head articles included; pipelined, about 100 B per article |
| Result | `checked` = now, `missing` = count of `430`. Server error or timeout → no result, old values kept |
| Records | re-stored with the result. Post not repairable from its repair files and members not in ed3k → records end, as [`alias.md`](alias.md) §3 |

- Which server answered is never told: it says what accounts the user has.
- **Before posting** (§5 step 1): poster searches `MEMBER` for each member, takes post sets naming
  them, checks them (§3 of [`usenet.md`](usenet.md)) and asks `STAT` itself. A post holding
  every member with `missing` 0 = live; posting it again would only cost the user's quota.
- A reader starting from a root prefers news servers when `missing` is 0 and `checked` recent,
  ed3k sources otherwise; it asks both either way ([`usenet.md`](usenet.md) §4.1).

### 6.3 Reposting

A post with missing articles, members still held whole:

| Case | What the holder does |
|---|---|
| Missing articles repairable from the post's repair files | nothing; readers repair or take blocks from ed3k |
| Not repairable, setting *keep posted* on for this set (default off) | **fill-in post:** posts only the missing parts, under new random IDs; writes a new article list = old IDs where found, new ones where missing |
| Every article gone | posts again (§5) |

- Fill-in post = new list, new post id, new post set: published as §5.2. Old records run out.
  Followers of the author's set get a new version with `posted` changed.
- **Many holders, one repost:** a holder waits a random 0 to 72 h *(initial)*, then searches
  again (§6.2). A post set listing every member with `missing` 0 and `checked` after its own
  check → no repost.
- A repost is a post: explicit user setting per set, quota the user's.

---

## 7. News servers and the user

[`usenet.md`](usenet.md) §7 applies. Further:

- Posting uses the user's quota and upload; at most a daily budget per server, setting, default
  10 GiB *(initial)*.
- Server addresses, accounts, passwords: never in a record, never sent to a peer, never in a log.
- What a server learns: account, address, what was posted, when. A sealed post: nameless data.
- What Kad learns of an open post: message IDs, from the article list, as for any downloaded post
  ([`usenet.md`](usenet.md) §9); publisher of the records = poster's node key, unless §5.2
  posting without publishing.

---

## 8. Who is blamed

[`usenet.md`](usenet.md) §8 applies to readers. Further:

| Case | Blamed |
|---|---|
| A head article whose file doesn't verify under `r` | nobody: anyone could have posted it. Reader tries the next try `i` |
| `posted` in a signed manifest that fails §3.1 | the set's author: field ignored |
| `checked` recent with `missing` 0, but articles not found | nobody: servers differ. Reader keeps its own result |
| A post whose articles fail under the roots in its manifest | as [`usenet.md`](usenet.md) §8: publishers of the `ALIAS` records |

---

## 9. What it gives and what it costs

| | |
|---|---|
| Life of a file | while one ed3k node shares it, or while its articles are on a news server: either suffices for a reader with an account |
| Readers without an account | nothing changes; Usenet is a further source only |
| Upload | post size plus yEnc overhead, about 2 %, plus repair files; once per post, not per reader |
| Checking | `STAT` per article weekly: about 7 MB for a 50 GiB post (65,000 articles) |
| Kad | nothing beyond [`usenet.md`](usenet.md); two fields in `ALIAS` |
| Random member IDs | nobody places false articles first; reader needs the list, found from the root by head articles |
| Derived head IDs | found from a root alone; occupied first only by someone who knows the root before posting (§4) |
| Takedowns | an open post's message IDs are public, like those of any post with an NZB. A sealed post's are not |

---

## 10. Alternatives considered

| Alternative | Pro | Con |
|---|---|---|
| **Every message ID derived from the root** | no article list; two posters of one file post the same IDs, the second finds them taken | anyone knowing a root takes all its IDs first with junk; one file then posted nowhere. And whoever knows a root finds and removes its articles |
| **Packing into RAR volumes**, as Usenet custom | readers' Usenet programs expect it | archive = another file, other root ([`alias.md`](alias.md) §5 rule 8): Usenet copy's sources and ed3k sources don't merge |
| **Encrypting every post**, as some backup programs do | provider sees only noise | an open file loses its sources in the rest of the network; sealed post exists for when that is wanted |
| **Liveness as its own record kind** | readable without the `ALIAS` record | rule 3 of [`alias.md`](alias.md) §5: a name has one record kind; liveness belongs to the name |
| **Posting for others, paid in credits**, as [`proxy.md`](proxy.md) | a reader without account could pay a holder to keep posts alive | poster becomes responsible for content of others; left for a later version (§11) |
| **Groups in the article list** | servers needing a group selected work | not canonical: downloaders of one post from different NZBs would make different lists ([`usenet.md`](usenet.md) §10) |
| **Part size 750,000 B**, the Usenet custom | looks like any post | parts cross block boundaries; a failing block may span two articles, ranges guessed |

---

## 11. Open points

- Servers that need a group selected (open point of [`usenet.md`](usenet.md) §11): head
  articles could name the group in their `=ybegin` line; the reader would then know it from the
  root.
- Paid posting for others (§10), with [`credit.md`](credit.md) holds: who answers for content?
- Whether the part size of 3 blocks fits every news server's article limit.
- Head articles for the root of a changing set's head: today only for a manifest root.
- Test vectors for `seed`, `id` and the head Message-ID in [`tests/vectors-v1.md`](../tests/vectors-v1.md).
- All numbers are first values.
