# Extension: browsing a peer's shared files (`browse`)

**Status:** draft 0.1 (2026-10-11). Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §13.1. § = that document.
**Capability:** bit 3, `BROWSE`. Message types 14 and 15.

`BROWSE` lets others list a node's shared files by directory; replaces eD2K's four shared-files/
shared-directories opcodes.

## 1. Messages

```protobuf
message Browse {
  string dir = 1;             // empty = top level
  uint32 offset = 2;          // skip this many entries
  bytes  preview = 3;         // 32 B root of a listed file: its images instead of a listing (§2 Preview images)
}

message BrowseAnswer {
  repeated string   dirs = 1;
  repeated FileInfo files = 2;
  bool   more = 3;            // further entries exist; ask again with `offset`
  bool   previews = 4;        // this node answers `preview`; set in every answer
  repeated bytes images = 5;  // answer to `preview`: JPEG or PNG
}
```

`FileInfo` is the type of §5.4.

## 2. Rules

- `Browse` is a request/answer exchange (§5.2).
- Sent only to a peer whose `Hello` set `BROWSE`; a node without it answers `Error{UNSUPPORTED}`.
- `dir` names one directory; empty = top level. Its components MUST follow
  [`file-set.md`](file-set.md) §2.2 (no `.`, `..`, empty component or `//`) and §2.1 (at most
  32 components); a `dir` that does not → `Error{MALFORMED}`; one the node does not show →
  `Error{NOT_FOUND}`. Answer: directories directly below it in `dirs`, as one-component names
  ([`file-set.md`](file-set.md) §2.2 component rules apply), files directly in it in `files`.
  Requester lists a subdirectory via `dir` ‖ `/` ‖ name (name alone at top level).
- Directory names are what the answering node chooses to show, not necessarily its FS paths.
- Whom to answer is local policy: everyone, friends only, or nobody. Nobody = capability off:
  node clears `BROWSE` and answers `Error{UNSUPPORTED}` (§2), also on a connection whose
  `Hello` still showed `BROWSE`. Friends only: the asker's node ID is on the answering node's own
  friend list, whether or not the asker lists it too; refused request → `Error{DENIED}`; node MAY set
  `BROWSE` only in the `Hello` of a connection to a friend. A change reaches a connected peer
  as §2 says.
- Check order: `UNSUPPORTED` (no capability, or nobody answered), then `MALFORMED` (`dir`, `preview`),
  then `DENIED` (friends only), then `BUSY`, then `UNSUPPORTED` (`preview` to a node without previews),
  then `NOT_FOUND`.
- **Rate.** Per peer ≤ 1 `Browse` per second, bursts of 10 *(initial)*; beyond → `Error{BUSY}` with
  `retry_after`, whole seconds rounded up. Requester waits that long.
- Answer is one frame, compressed as usual (§5.3); 1 MiB frame limit (§5.2) applies.

**Paging**

- Entry order: directories first, then files, each group sorted by the bytes of the name in UTF-8.
- An answer holds as many entries as the answering node chooses, at most 1,000 *(initial)*,
  starting at entry `offset`; `more` set when entries remain. Requester validates every `dirs`
  entry (one valid component per `file-set.md` §2.2) and every `files` entry (`FileInfo` field
  lengths and UTF-8 per `Protocol.md` §10.7). An answer with >1,000 entries, an invalid entry, or
  `more = true` with 0 entries (`dirs` and `files` both empty) ends the listing: node dropped for
  it.
- Requester asks again with `offset` + entries received (`dirs` plus `files`) until an answer
  lacks `more`.
- Per directory, a requester asks at most 100 *(initial)* pages and takes at most 10,000
  *(initial)* entries, 100,000 *(initial)* over all directories of a node; a node still answering `more` after that is dropped for this listing.
- Each page is its own exchange; no state kept between pages. If the directory changes in
  between, entries can be missed or seen twice; requester merges directories by name, files by
  `(root, name)` so identical-content files under different names stay distinct.

**Preview images** (OPTIONAL)

- `preview` set: answer carries `images` of that file, no entries. `dir` MUST be empty, `offset` 0,
  `preview` 32 B, else `Error{MALFORMED}`.
- Asked only of a node whose listing set `previews`. An older node ignores `preview` and lists its top
  level: answer without `previews` = not supported.
- Only files of the list shown, else `Error{NOT_FOUND}`: a file left out of it (§3) gives no image either.
- Answer: at most 8 images, 512 KiB together *(initial)*; more → answer dropped. No image = nothing to show.
- Counts as a `Browse` for the rate. Besides, at most one `preview` per peer at a time; answering node makes
  images on demand, SHOULD bound work per asker and in all, and time per file; over it → `Error{BUSY}`
  with `retry_after`. Requester waits 60 s *(initial)*.
- Images are unverified bytes of a stranger: check dimensions before decoding. They prove nothing about the
  file's content.

## 3. Privacy

A browse list shows all a node shares to whoever asks, tied to its node ID. An implementation SHOULD leave the capability off by default, or limit it to friends.

- Files shared under the anonymous key ([`hops.md`](hops.md) §1) SHOULD be left out unless the user
  chooses otherwise: listing them ties them to the node ID. Listing is not offering: the file stays
  offered under the anonymous key alone ([`hops.md`](hops.md) §1), a `FileRequest` for it to the node
  key gets `Error{NOT_FOUND}`.
- Asking shows the asker's node ID and address too: while hiding, a node SHOULD ask friends only.

## 4. Open points

- Whether an answer should say that a listing is partial by the node's choice.
