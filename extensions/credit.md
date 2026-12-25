# Extension: credits (`credit`)

**Status:** draft 0.3 (2026-11-29; 2026-12-01: settle waits, §6.2; 2026-12-15: anonymous credit key's clock, §9.1; 2026-12-25: none in the local network, §4.1). Implemented in part (packmule: all but `buyGasFor`, §6.9, and the license badge, §6.8). Optional in wire version 1. **Ledger contract ([`contracts/CreditLedger.sol`](../contracts/CreditLedger.sol)) compiles with solc 0.8.37 and passes unit, fuzz and invariant tests ([`tests/contracts`](../tests/contracts/README.md), 2026-10-18). Stake token of §6.7 ([`contracts/StakeToken.sol`](../contracts/StakeToken.sol)) and the ledger's burn pass their own unit, fuzz and invariant tests (2026-10-27). Neither audited; numbers not simulated against an attack model; chain of the public network deployed (§7.1). Licenses, conversion cap and gas grant (§6.6–§6.8) in the contract, unit- and fuzz-tested (`tests/contracts/test/License.t.sol`, 2026-11-29).**
**Extends:** [`Protocol.md`](../Protocol.md) §2, §5.1, §12.1 and §12.5. § = this document unless a document is named.
**Capability:** bit 16, `CREDIT`. Message types 35 to 37. One field in `FileRequest`, one in `FileStatus`.
**Needs:** JSON-RPC access to a credit-ledger node (§7). The ledger is its own chain, outside ed3k.
**Test vectors:** [`tests/vectors-v1.md`](../tests/vectors-v1.md), *Credit signatures*.

In ed3k credits are local policy (`Protocol.md` §12.1): an uploader remembers who uploaded to it,
and nobody else can use that. Here credits count at **every** uploader.

- Downloader signs a **receipt** for what it received; uploader hands receipts to a **ledger**,
  which turns them into credits: 1 credit per 1 MiB.
- Downloader can **spend** credits for an upload slot ahead of the queue, naming a price per
  MiB; highest bid gets the slot, pays just above the next bid.
- Ledger = contract on an EVM chain, run as an **Avalanche L1** by a set of operators. Holds
  balances, applies rules, so no client can skip them.
- Nothing here sells/buys credits. Transferable; lose 10 % a day when holder stops uploading,
  and 10 % on every transfer.
- Credits can be **burned for a stake token** (§6.7), which does not decay and trades on
  exchanges, so **credits have a price** (§10).
- An optional **license**, bought outside ed3k, eases the waits and caps for one address (§6.8).

Why a chain, why this one, who must run a node, what was rejected:
[`docs/credit-ledger.md`](../docs/credit-ledger.md).

**A node without this extension is still served,** from the normal queue. But up to two thirds
of an uploader's slots can go to bidders (§5.1) and a bid can end its turn early (§5.3), so it
waits longer at uploaders selling priority.

## 1. Overview

```
 Downloader D                          Uploader U                      Ledger (own chain)
 ────────────                          ──────────                      ──────────────────
 FileRequest{credit: payer, bid} ───▶
            ◀─── FileStatus{rank, credit: payee, challenge, floor, clearing}
 Receipt{counters as they stand,
         proof} ────────────────────▶  verify `proof`: `payer` is D's
 hold(payee, 20 × bid) ──────────────────────────────────────────────▶ locked for 6 h
                                       bid wins a priority slot:
                                       eth_call holdOf(payer, payee) ▶
            ◀─── FileStatus{rank = 0, credit: price, due}
 Receipt{kib, spent = due} ─────────▶  1 tranche paid ahead
            ◀═══ 4 MiB of blocks ═══
            ◀─── FileStatus{credit: due}
 Receipt{kib = 4 MiB, spent = due} ─▶
            ◀═══ 4 MiB of blocks ═══
            …                          before the hold runs out:
                                       settle(receipts) ─────────────▶ burn `spent` at D
                                                                        mint `kib` to U
```

Without a bid: same minus the hold, `spent` = 0; downloader signs what it received, uploader
earns credits, settling within 48 h.

| Term | Meaning |
|---|---|
| **credit address** | 20 bytes, address of a secp256k1 key as in Ethereum; one per node, apart from its node key (§2) |
| **issuer** | downloader signing a receipt |
| **holder** | uploader a receipt is signed for |
| **µ** | 10⁻⁶ credit, unit of every amount on wire and ledger |
| **tranche** | each 4 MiB of verified file data of a turn, counted from turn start (piece size, `Protocol.md` §7.2, not aligned to one); a turn's last tranche can be shorter |
| **day** | `floor(unix_time / 86400)` |
| **mature** | account whose receipts mint credits (§6.3) |

## 2. The credit key

Node key (`Protocol.md` §6.1) is Ed25519; the EVM verifies secp256k1 signatures for about 3,000 gas and has no
Ed25519 function → a participating node has a second key.

- **Credit key** = secp256k1 key. Address = last 20 bytes of Keccak-256 of the uncompressed
  public key without `0x04` prefix (64 bytes), as in Ethereum.
- Signs receipts (§3) and the node's ledger transactions (§7).
- **No signature ties it to the node ID.** Credit address is stated on a file stream; the
  connection is authenticated (`Protocol.md` §6.2), so it comes from that node; the first receipt
  with a `proof` (§5.2) proves the downloader holds the key. Naming an address not held gains
  nothing: as uploader it gives credits away, as downloader its receipts fail.
- Ledger never sees a node ID (§9).
- A credit address is used by **one node**. Two nodes under one address keep separate counters,
  so their receipts fail at an uploader both use (§4.2) and only one can bid there (§5.2).
- A node MAY change its credit address; new one starts without balance and immature (§6.3);
  credits movable by transfer, at its price (§6.5).
- Key file is as private as the node key. A client MUST NOT write the private key to a log.

## 3. Receipts

The only signed object of this extension; carries both what was delivered and what was spent.

```
Receipt(address issuer, address holder, uint32 day, uint64 kib, uint64 spent)
```

| Field | Meaning |
|---|---|
| `issuer` | downloader's credit address |
| `holder` | uploader's credit address |
| `day` | day of the issuer's clock = day the counters belong to; holder accepts today, yesterday, tomorrow by its own clock (§4.2) |
| `kib` | KiB of file data issuer received from holder **on that day**, verified, over all files; cumulative |
| `spent` | µ issuer spent at holder **on that day**; cumulative |

- Both counters only grow within a day, start at 0 on a new day.
- Signature: EIP-712 by issuer's credit key, ledger domain
  `{name: "ed3k credit", version: "1", chainId, verifyingContract}` (§7.1). 65 bytes on the
  wire, `r ‖ s ‖ v`, `s` in lower half, `v` 27 or 28.
- Holder keeps the **latest** receipt per issuer and day; an older one is worthless once a newer
  one is settled.
- Issuer keeps its two counters per holder and day and MUST NOT lose them within the day; if it
  does, holder returns the last receipt (§4.1).
- `kib` counts bytes of blocks that passed verification (`Protocol.md` §7.2), before
  compression. 1 KiB = 1024 bytes; a rest below 1 KiB carries to the next receipt. Bytes from
  a hoster proxy without root: `kib` only once a root verifies, in a late receipt
  ([`proxy.md`](proxy.md) §6.2).

**Value.** A receipt mints `floor(kib × 15625 / 16)` µ = 1 credit per MiB, computed by the ledger
on the cumulative value, so rounding does not add up.

### 3.1 When a downloader signs

A downloader with `CREDIT` signs for an uploader that named a `payee` (§4.1):

- once it learns `payee` and `challenge`, if it bids: receipt with counters as they stand plus
  `proof` (both counters 0 for a pair without a receipt that day). Mints/pays nothing; proves
  downloader holds the key of `payer` (§5.2),
- after every verified **tranche**,
- at turn end (`Protocol.md` §12.5), for the rest, and
- at its own midnight, if holding a slot or a paid service session there
  ([`service.md`](service.md) §4.3): a **closing receipt** for the old day with all
  verified so far, then a new-day receipt with `kib` = 0 and `spent` = 0. Later verification
  counts under the new day.

Sent on the file stream as message type 35 (§4.2), or on the session exchange of a paid service
([`service.md`](service.md) §4.3). Signing costs nothing.

An uploader MAY rank a non-signing downloader lower in its queue; local policy, like credits of
`Protocol.md` §12.1. It MUST still serve nodes without `CREDIT`.

### 3.2 When a receipt carries a payment

In a priority slot (§5) the downloader pays **one tranche ahead**. Uploader states its need as
`due` in `CreditOffer` (§4.1); downloader signs that as `spent` if within its own bound.

```
uploader:
due   = spent at the start of the turn
      + max(0,
            Σ ceil(price of each tranche delivered in this turn × its bytes / 2²⁰)
          + ceil(price now × ahead / 2²⁰)                      prices in µ per MiB, as in §5.2; ahead = min(4 MiB, file bytes after the paid mark)
          − carry)                                             paid by the previous priority turn at this uploader today and not used

downloader:
bound = spent at the start of the turn
      + ceil(max_price × bytes it verified in this turn / 2²⁰)
      + 4 × max_price                                       one tranche ahead
```

- Amounts are whole µ, rounded up per tranche. A partly delivered tranche (stream live) counts bytes delivered so far;
  on a hoster proxy stream pieces count whole, for `due` and bound ([`proxy.md`](proxy.md) §5).
  The tranche ahead is never charged beyond the file's end: the last one is its own size.
  `carry` ≤ one tranche, 0 without earlier turn. Because `carry` only reduces the current turn's
  new charges (clamped at 0), `due` is never below `spent` at the start of the turn (avoiding a
  deadlock when a later turn starts at a lower price than an earlier turn's unused `carry`). Sides
  need not compute the same number: `due` is the uploader's; the bound protects the downloader. On a
  hoster proxy stream without a root, bytes block-checked against the proxy's commitment
  ([`proxy.md`](proxy.md) §6.2) count as verified for the bound, not for `kib`.
- `due` goes in the slot-granting `FileStatus` and in another whenever it changes: on sending the
  last byte of the paid tranches (paid mark), with a new `price`, and after the first receipt of a
  new day. At the paid mark `due` covers delivered tranches whole and the next one ahead, so the
  last tranche's receipt can pay it at once; late-payment 30 s (§5.2) count from that
  `FileStatus`.
- First receipt of a priority turn pays the first tranche. Uploader serves `BlockRequest`s only
  up to the end of the paid tranche; a range beyond is held, counting among the 16 outstanding
  (`Protocol.md` §12.2), until its tranche is paid; not refused.
- Each further receipt adds the tranche just received to `kib` and carries the last `due` as
  `spent`.
- A downloader MUST NOT sign a `spent` that takes its unsettled payments at this uploader (§5.2)
  above the running hold it has there: beyond a hold a settlement can come up short and flag it
  `overdrawn` (§6.2). Uploader puts no such `due` (§5.2); one sent anyway is unsigned until the
  hold is raised. Reads failing: hold and unsettled as last read, plus `spent` signed since.
- A downloader MUST NOT sign a `spent` above `due`, nor above its bound. `due` above the bound →
  downloader signs `kib` with `spent` unchanged and waits for the next `due`. None within the bound → uploader
  takes the slot away as for a late payment (§5.2); downloader SHOULD NOT bid there again.
- Downloader stops paying when it stops receiving; loss ≤ one tranche.
- **Other paid streams at the same uploader** ([`service.md`](service.md) §4.3 **One `due`**):
  `due` and bound then span all of the payer's open paid streams there that day; the sums above
  are this turn's part, and a receipt on any of them pays all up to its `spent`.
- An unused payment (turn ended inside a tranche, or ended by a higher bid, §5.3) counts towards
  the next priority turn at the same uploader the same day.
- **A new day inside a turn.** Counters restart at 0 (§3), but paid stays paid: uploader carries
  the paid byte mark across the day boundary. From the new day's first receipt (§3.1), `due`
  and bound count in that day: "spent at the start of the turn" reads as 0, the `due` sum runs
  from the next unpaid tranche, the bound's bytes from the closing receipt. A `due` that crossed
  with that receipt still counts in the old day; the bound keeps what the downloader signs for it
  below one tranche, and that is `carry`.

## 4. Wire

### 4.1 Fields on the file stream

```protobuf
// in FileRequest (Protocol.md §12.1):
  CreditBid credit = 9;

// in FileStatus:
  CreditOffer credit = 11;

message CreditBid {
  bytes  payer = 1;           // 20 B, my credit address; in the first FileRequest of the stream
  optional uint64 max_price = 2; // µ per MiB I pay at most for a priority slot; absent = unchanged; 0 = bid withdrawn
}

message CreditOffer {
  bytes  payee = 1;           // 20 B, the uploader's credit address; sent once per stream
  optional uint64 floor = 2;  // µ per MiB, lowest bid taken; absent = no priority slots
  uint64 clearing = 3;        // µ per MiB a bid has to reach to get the next priority slot
  uint32 used = 4;            // priority slots in use
  uint32 slots = 5;           // priority slots at most (§5.1)
  optional uint64 price = 6;  // µ per MiB charged from the next tranche on; with rank = 0 only; absent = unchanged
  Receipt last = 7;           // the receipt of the newest `day` I hold from `payer`, if any
  optional uint64 due = 8;    // cumulative `spent` the uploader needs before it serves the next tranche, in µ; with rank = 0 only; absent = unchanged / not told (§3.2)
  bytes  challenge = 9;       // 16 B, random, new per queue entry
}
```

- Downloader sends `credit` only to a peer with `CREDIT`, only if willing to sign receipts; `payer` alone (no bid)
  says so. If sending `credit`, the stream's first `FileRequest` goes after reading the peer's
  `Hello`; peer answers nothing before that anyway (`Protocol.md` §5.5).
- **No credits in the local network:** such data doesn't use the uploader's line. Peer is local if
  its address on the connection is private (`Protocol.md` §8.2 (8)), or IPv6 in the /64 of an own
  address. Downloader MUST NOT send `credit` to it or sign for its data; uploader answers none,
  drops its receipts, and never counts bytes sent to it as delivered (§4.2). A `proxy` stream
  still carries `credit` and is paid by `spent`, `kib` never grows by it, no late receipt
  ([`proxy.md`](proxy.md) §6.2). Not in a named network (`Protocol.md` §4.3), nor over a path (no address).
- Uploader answers with `credit` only if the `FileRequest` carried one. `payee` alone, no
  `floor` = I take receipts, sell no priority.
- Uploader with a `floor` sends `challenge` with `payee`: random at queue-entry creation, same on
  every stream of the entry, new per entry. `challenge` counts for the rest of the stream once a
  `CreditOffer` of the stream carried it. `floor` set later on a stream → `challenge` goes with the first
  `CreditOffer` having `floor`. Until a `CreditOffer` of the stream carried `challenge`, `floor`
  makes no bid eligible; downloader treats uploader as selling no priority.
- **The bid is given blind,** in the queue entry's first `FileRequest`. Price charged is set by
  the next bid, not one's own (§5.2), so downloader names the most it would pay, need not see
  `clearing` first. `clearing` is info for the user.
- A bid stays with the queue entry (`Protocol.md` §12.5), over all its streams. `max_price`
  absent = unchanged; in the queue entry's first `FileRequest` that is no bid. `max_price` = 0
  withdraws it.
- Bid change = `FileRequest` with another `max_price`. A **raise** at most once per 10 min
  *(initial)*, counted from the last raise. A **lower** `max_price`, `0` included, any time, not
  counted. **Inside a turn** it doesn't lower that turn's price or hold checks (§5.2): they use the `max_price` at
  its grant, or a later raise the hold covers; the lower one counts from the entry's next turn. One below the stream's
  `floor`, or `0`, ends the turn as by the downloader. Who wants to stop paying signs no more or closes. Same value or none = no change, not counted. Over
  the limit: on an open stream ignored (an `Error` would end it). On a new stream's first
  `FileRequest` a raise counts as an early return of `Protocol.md` §12.5 and is answered per
  §12.5; a lower bid is no reason to return early (an entry away pays nothing).
- A `FileRequest` for another file inside a turn (`Protocol.md` §12.5) keeps the bid; a priority
  turn goes on at the same `price`, `due` keeps counting. Except a switch to or from a `proxy`
  stream: ends the turn ([`proxy.md`](proxy.md) §2).
- A `payer` other than the queue entry's **voids the bid** (§5.2): entry keeps its normal-queue
  place, no bid until a `max_price` and a receipt with `proof` for the new `payer` arrive; a running
  priority turn ends as by the downloader. Not one of the two void bids of §5.2, except before a turn's
  first payment (there).
- `due` is `optional` (explicit presence): while `rank = 0`, an absent `due` on a later `FileStatus`
  means unchanged, whereas a present `due = 0` explicitly states that 0 µ is due (e.g. when unused
  carry covers the next tranche).
- `last` = receipt of newest `day` held from `payer`, w/o `proof` (except on a hoster proxy
  late-receipt confirmation, where it carries the receipt held for the late receipt's `day`,
  [`proxy.md`](proxy.md) §4); lets a downloader that lost its counters go on. Downloader MUST verify
  the signature is its own, uses values only if `day` is its own day (or matches the late receipt's
  day), continues from the higher of own and these. Whoever names `payer` gets `last`, so a receipt
  alone proves nothing about the sender (§5.2).
- Uploader with a `floor` SHOULD NOT close a bidding entry's stream (`Protocol.md` §12.5,
  `recheck` above 0) before the §3.1 receipt arrived or 30 s *(initial)* passed. Only a receipt
  with verifying `proof` ends the wait early; 30 s count from the `CreditOffer` that carried
  `challenge` on this stream. Downloader knowing `payee` and `challenge` from an earlier stream
  of the same entry MAY send that receipt right after its `FileRequest`.

Both ledger parameters (chain ID, contract address) are fixed per network (§7.1), not sent.

### 4.2 `Receipt`

```protobuf
message Receipt {             // type 35, downloader → uploader, on the file stream
  uint32 day = 1;
  uint64 kib = 2;
  uint64 spent = 3;
  bytes  sig = 4;             // 65 B
  bytes  proof = 5;           // 65 B
}
```

`issuer`/`holder` = the stream's `payer`/`payee`. Uploader verifies the signature and that

- `day` is today, yesterday or tomorrow by its own clock,
- `kib` growth over the receipt held for that `day` (0 if none) ≤ bytes delivered to this issuer
  not yet covered by a receipt. Uploader keeps **one** such counter per issuer, over all days,
  lowered by what a receipt covers; so the accepted day a byte is booked under does not matter,
  and a closing receipt and a new day's first (§3.1) both pass,
- `kib` ≤ 52,428,800 (50 GiB, §6.2); above is refused, since the contract would skip it,
- `kib` not below the held receipt's for that `day`: counters only grow (§3),
- `spent` not below the held receipt's for that `day`.

A failing receipt is dropped. Receipts are not answered (except a late one on its own stream, [`proxy.md`](proxy.md) §4). **Whether `spent` covers `due` (§3.2)
does not make a receipt valid or not.** It decides only whether the uploader serves the next
tranche: a last receipt paying less than due still counts for its `kib` and what it pays.

**`proof`**: EIP-712 signature by issuer's credit key, domain and 65 bytes as for a receipt (§3),
over struct hash
`keccak256(abi.encode(keccak256("Bid(address payer,address payee,bytes16 challenge)"), payer, payee, challenge))`.
`payer`/`payee` the stream's, `challenge` from this queue entry's `CreditOffer`. As in EIP-712,
each address left-padded and `challenge` right-padded with zeros to 32 bytes. Contract has no
type hash for it: only the uploader checks `proof`. It makes an entry eligible (§5.2), needed
once per queue entry, in the receipt of §3.1; later receipts MAY omit it. A non-verifying
`proof` does not void the receipt: it counts as one without `proof`. `proof` is not part of the
signed receipt nor of what `settle` verifies (§6.2); omitted there and in `SignedReceipt`
(§4.3).

**A receipt dated tomorrow pays nothing yet.** Its `spent` counts as payment (towards `due` and
the next tranche) only once its `day` is not above uploader's today: the ledger cannot settle a
day not yet begun. Its `kib` counts at once, as above. Such a payment covering `due` is not late
(§5.2): uploader holds the next tranche, and the late-payment 30 s start at its own midnight.

### 4.3 `CreditRelay`

Sending a transaction needs a little native coin of the ledger chain (§7.3). A node with none,
or a hiding one (§9.1), asks a peer to send its receipts and holds.

```protobuf
message CreditRelay {         // type 36, request
  repeated SignedReceipt receipts = 1;   // at most 32 (initial)
  repeated SignedHold holds = 2;         // at most 8 (initial)
}

message SignedReceipt {
  bytes  issuer = 1;          // 20 B
  bytes  holder = 2;          // 20 B
  uint32 day = 3;
  uint64 kib = 4;
  uint64 spent = 5;
  bytes  sig = 6;
}

message SignedHold {          // the arguments of holdFor (§6.5)
  bytes  payer = 1;           // 20 B
  bytes  payee = 2;           // 20 B
  uint64 amount = 3;          // µ
  uint64 nonce = 4;           // above every nonce this payer used for this payee
  uint64 deadline = 5;        // unix time in seconds; the ledger refuses the hold after it
  bytes  sig = 6;             // 65 B, by the credit key of `payer`
}

message CreditRelayAnswer {   // type 37, answer
  bytes  tx = 1;              // 32 B, hash of the `settle` transaction that was sent; absent if none was. A `holdFor` is not named; the asker reads `holdOf`
}
```

- Request with more than 32 receipts or 8 holds *(initial)* → `Error{MALFORMED}`.
- Any node with `CREDIT` MAY relay; one that does not → `Error{BUSY}` w/o `retry_after`, asker
  tries another. A non-verifying receipt or hold → `Error{DENIED}` (`MALFORMED` is
  for an unparsable body, or an address or `sig` of wrong length, `Protocol.md` §5.6). Same for
  one the ledger would refuse: receipt with zero-address `issuer` or `holder`, `issuer` = its
  `holder`, `kib` above 52,428,800 (50 GiB), or `day` after relay's today or more than 7 days
  back; hold with zero-address `payer` or `payee` or passed `deadline`, and a hold that
  `eth_estimateGas` shows would revert. If any receipt or hold fails, the whole request →
  `Error{DENIED}` and relay sends none of it.
- Relay calls `settle` (§6.2) from its own account. Receipts say who is credited; relay cannot
  change that. Paid by the gas reward of §6.6.
- Relay sends the call when ≥ 1 receipt, by itself, would mint or take at least 1 credit for a
  pair and day not yet rewarded for that action (the reward threshold, §6.6). Computed with §7.3
  views: `settled()` of pair and day, `accountOf()` of issuer, `issuedKib()` and `pairKib()` of the
  receipt's week, and `heldTotal()` + `holdOf()` (once the redeployed ledger of §7.1 exposes
  `heldTotal()` and `settle()`'s `uint256 rewarded` return value, a relay SHOULD also check
  `eth_call` simulation of `settle()` and confirm `rewarded > 0`). An issuer not mature, or
  `overdrawn`, counts as minting nothing; what it pays is still taken (§6.2), though a payment of an
  already-overdrawn issuer dated past `overdrawnDay + 1`, or settled past `overdrawnDay + 2`, earns no
  reward in the redeployed ledger.
  Minted stays within what is left of both weekly limits (§6.3). Taken ≤ issuer's available balance
  for that holder (`earned` + `received` less other payees' holds). A receipt at most 1 day old
  whose `spent` growth exceeds that balance sets `overdrawn` before its mint (§6.2), so mints
  nothing either. When sending a rewarded batch, a relay SHOULD drop non-rewarding piggybacked
  receipts from the call so an attacker cannot bundle 31 zero-value receipts onto 1 rewarding one.
- **A payment earning no reward** (pair and day rewarded already, taken ≥ 1 credit by the rule above). Asked over the issuer's own
  connection, a node whose own credit address is the receipt's `issuer` (the payer) MUST send it, at its own cost
  (~90,000 gas): it owes the payment. Except a hiding one, or one without coin: `Error{BUSY}`. Only when the asker is the node it
  signed that receipt to (else anyone learns whose address `issuer` is; to others it is any relay), and when the last one it sent for that uploader is ≥ 1 h
  *(initial)* ago or the payment (all days summed) is ≥ half of the hold there; else `Error{BUSY}` with `retry_after`. Never
  a second one while a `settle` it sent for that uploader isn't in a block, or its views are older than that block: the
  same payment asked again would cost gas each time. Any
  other relay MAY, ≤ 4 *(initial)* per asker and day, ≤ 32 *(initial)* in all (node IDs cost nothing).
- **Nothing worth sending** (verifying receipts all below threshold, no hold the relay sends) →
  `Error{BUSY}` with `retry_after` above 0. Relay keeps nothing; asker returns with newer
  receipts. Until `retry_after` passes it sends those receipts to no relay: every relay computes
  the same. Not so for a payment earning no reward: asker tries the payer, then others.
- **A hold** = one `holdFor` call each (§6.5). Amount in µ, fits `uint64` like `spent`. No ledger
  reward for holds: a hold burns and mints nothing, so a reward would pay for filling blocks. Its
  `payee` has the reason to send it: earns the uploader's share (§6.2) of the enabled turn. A node SHOULD send a hold naming its own
  credit address as `payee`, and MAY refuse any other with `Error{BUSY}`.
- **Whom to ask** *(SHOULD)*: hold → its `payee` (above); receipts → connected peer with
  `CREDIT`, receipts' issuer first. A hiding node asks only peers of its sessions (§9.1), never
  its own main node; the main node asks no peer over a path. Receipts and holds in separate
  requests, since one failing item fails the request. Payments earning no reward in a request of their own too, one `issuer`
  each: a node sends of a mixed one only what it owes or takes, the rest stays out of its `settle`.
- Asker checks the outcome itself: `settle` by tx hash or `settled()`, hold by `holdOf()`, or,
  if it cannot read (§9.1), a hold by the slot offered and a `settle` by a second relay (§9.1).
- Part of each reward goes to the receipt's holder, so a node needs a relay for its first
  settlements only.

## 5. Priority slots

### 5.1 The lane

An uploader with a `floor` gives some upload slots to bidders.

- **At most two thirds** of its slots, rounded down; 1 if it has 2. At least one slot always
  serves the normal queue. An uploader SHOULD NOT exceed this. Hoster proxy turns
  ([`proxy.md`](proxy.md) §2) run inside this lane; paid service traffic
  ([`service.md`](service.md) §4.3) counts in it by bandwidth.
- A priority slot no bid asks for serves the normal queue; a later bid can end that turn (§5.3).
- A priority slot is a **turn** like any other (`Protocol.md` §12.5), except its minimum time
  does not apply: 16 MiB or 1 h. The hold of §5.2 covers it with the tranche paid ahead
  (§3.2): 16 + 4 MiB at the bid. Except a hoster proxy turn for a non-resumable link
  ([`proxy.md`](proxy.md) §2): no 1 h cap, runs until the file is sent.
- On a hoster proxy stream the 16 MiB count pieces whole ([`proxy.md`](proxy.md) §5), each once its asked ranges went (as its
  next `due`); before that what went, so the turn doesn't end on the 4th piece's first block.
- After 16 MiB the uploader MAY go on while no other bid waits and the downloader keeps paying.
- A bid does not move the entry in the normal queue, either way. A downloader whose bid never
  wins is served as if it had not bid.
- `floor` SHOULD be at least 2,000,000 µ per MiB (2 credits) *(initial)*, of a proxy turn
  ([`proxy.md`](proxy.md)) 3,000,000 (3 credits) *(initial)*.

### 5.2 Who gets the slot, and at what price

When a priority slot is free, uploader takes the waiting entry with highest `max_price` that is
at least `floor` and whose payer is **eligible**:

- a valid receipt (§4.2) for (`payer`, `payee`) arrived on this queue entry with a verifying
  `proof` (§4.2); need not add to `kib` or `spent` (§3.1). `payer` is unsigned and receipts can
  be replayed, so otherwise anybody could bid under another node's address. A receipt without
  valid `proof` counts for its `kib` and `spent` but makes no entry eligible,
- no other queue entry still queued or served sent a valid `proof` for this `payer` before: one
  node per credit address (§2). A node ID's queue entries and paid service sessions at this
  uploader count as one entry here ([`service.md`](service.md) §4.3),
- `holdOf(payer, payee)` (§6.5) returns `amount` with `amount` − **unsettled** ≥ 20 × `max_price` µ
  (a whole 16 MiB turn at the bid plus the tranche paid ahead, §3.2). Unsettled = growth of `spent` in this payer's receipts, all days and turns,
  not settled as of that read: so one hold doesn't back two turns. With paid service sessions of
  the payer open too, the hold covers the sum ([`service.md`](service.md) §4.3). And an `until` at least 2 h *(initial)* ahead: a turn, the read's age, and time to settle
  after the turn,
- account not `overdrawn` (§6.4),
- both read via the RPC of §7 no more than 10 min *(initial)* ago.

A **hold** makes the bid honest: downloader locks that amount for this uploader for 6 h
*(initial)*, and cannot meanwhile move it or lower the hold.

- Bidder places one hold per uploader bid at, each at least one turn plus a tranche at its bid (20 ×), renewed every 3 h *(initial; half the
  time of a hold)* while bidding. Sum of holds = what it can lose; ledger refuses holds beyond
  90 % of the balance, at every renewal; a client keeps them within its own limit of §5.4.
- A bidder SHOULD hold for what it expects to buy there within the 6 h (e.g. 256 MiB, or the rest
  of the file), as far as the limit of §5.4 goes: at 20 × the uploader settles about every 16 MiB, each
  settlement ~90,000 gas plus a new hold, while a pair-day's payments earn one reward (§6.6).
- A settled payment uses the hold up (§6.5); for a further turn the bidder raises it again, at
  the latest with its next renewal.
- A bidder that stops lets the hold run out, then releases it (`hold` with `amount` = 0).
  Uploader MAY release it earlier (`release`, §6.5).
- **The uploader MUST settle a receipt whose `spent` grew, and do so before the `until` it
  read** (§6.2). It MAY settle inside a turn. Serving for payments it cannot settle before
  `until` is at its own risk.
- **A long turn** (on after 16 MiB, §5.1, or an unbroken proxy turn, §5.3) can outlast the
  `until` read and the hold's amount. Uploader still settles before that `until`, so it
  settles inside the turn: at the latest when the next `due` would take the payer's unsettled
  `spent` above the hold's `amount`, or 2 h before `until`. **In every turn** it sends no `due`
  beyond that `amount`: payment beyond a hold can leave the payer short (§6.2). A settlement uses
  the hold up (§6.5); uploader sends the next `due` only
  once `holdOf` less unsettled reads ≥ 20 × `max_price` again with an `until` ≥ 2 h ahead; tranches paid before
  are served meanwhile. The bidder raises and renews its hold as it sees the settlement, or before it, so the turn needn't wait. Paid per tranche, so a hold of 20 ×
  suffices between settlements. `holdOf` not back at that within 5 min
  *(initial)* of the settlement's block → turn ends as for a late payment; entry keeps its bid.
- **An uploader that can't send `settle` itself** (hiding, §9.1, or no coin) settles via §4.3: later payments of
  a pair and day via the payer, else a relay. None sends it within 5 min *(initial)* of being due (hold used up as above,
  else the uploader's own schedule, ≥ 1 h *(initial)* after the first; growth < 1 credit isn't waited for) → no
  further `due`, turn ends as for a late payment, and no priority slot for that payer until the payment is
  settled. Its risk: one hold's amount.
- A hiding node (§9.1) sends no transaction of its own; it signs its hold and sends it via a
  relay, as a rule the uploader it bids at (§4.3).

Equal bids go by queue position. Slot offered as any slot (`rank` = 0 on the open stream, or
`SlotOffer`), with `price` set:

```
price = min( own max_price,  max( floor,  highest other waiting eligible bid + tick ) )
tick  = 10,000 µ per MiB (initial)
```

- **`max_price` of a running turn**, here, in the hold checks above and in §5.3 = the one at its grant, or a
  later raise; never a lower one (§4.1). Else a bidder could bid high to win, then lower it. A raise counts in the turn only once
  `holdOf` less unsettled reads ≥ 20 × it; else one could shut out higher bids with a price it holds nothing for. A raise
  not counted yet is gone with a lower bid.

- Second-price rule: winner pays just above the next bidder, not its own maximum; naming the
  true maximum is the best bid.
- **The price holds for a tranche.** Waiting bids change → uploader recomputes the price and sends it in a
  `FileStatus`; it applies from the next tranche paid for. Never above `max_price`. Binding price of
  a tranche = the one sent before that tranche's receipt arrived; a receipt at the previous price
  for the first tranche after a change is accepted (they cross on the stream).
- Downloader sends the turn's first receipt (§3.2) within 30 s *(initial)* of the `FileStatus`
  carrying `price`, sent on an open stream. Else uploader takes the slot away and the bid is
  **void**: entry stays in the normal queue, no priority slot until a valid receipt from it
  arrives; after two void bids none for 24 h *(initial)* (counted below).
- A failed `SlotOffer` (`Protocol.md` §12.5) is no void bid (no `price` was sent); the failure
  counts as that section says.
- **Leaving before the first payment is void too**: bid withdrawn or lowered below `floor`, another `payer`, stream
  closed (once the 30 s hold of `Protocol.md` §12.5 passed without a new one) or connection lost, between the `FileStatus` with `price` and the turn's first payment.
- Void bids counted **per node ID and per `payer`**, each for 24 h *(initial)*, also when paid turns come between; two under either withhold it
  for 24 h from the second. Only an entry with
  a verifying `proof` gets a slot, so nobody can cause them for another's `payer`.
  One entry's leaving counts once, also when it displaced a reserve ([`proxy.md`](proxy.md) §3).
- **No outstanding range** (`Protocol.md` §12.5): its 30 s don't run while the uploader owes a `due` (hold not raised
  yet above, or budget, [`proxy.md`](proxy.md) §3).
- A later payment 30 s late (from the `FileStatus` carrying its `due`) → uploader takes the slot
  away; entry stays in the normal queue with its bid. A tomorrow-dated receipt covering `due` is
  not late (§4.2).
- `clearing` in a `FileStatus` = price a new bid must reach now to be first among waiting bids:
  `floor` if no eligible bid waits, else highest waiting eligible bid + `tick`.

### 5.3 A bid ends a running turn

When an eligible bid waits and no slot is free, uploader picks one running turn:

| Bidders hold | Turn it picks |
|---|---|
| fewer slots than the lane has (§5.1) | a turn **from the normal queue**: of those with more than 60 s left, the one that received most of its 16 MiB |
| every slot of the lane | priority turn with lowest `max_price`, if the bid is above that `max_price` |

A bid never takes the lane above two thirds, so at least one normal turn always runs on. For the
picked turn uploader computes

```
remaining = bytes left of that turn / its rate over the last 10 s (initial)
```

| `remaining` | The uploader |
|---|---|
| more than 60 s *(initial)* | ends the turn after the block being sent, gives the slot to the bidder |
| 60 s or less | lets the turn run out; bidder gets the slot then |

- Bytes left = rest of the turn (rest of the 16 MiB, or for a normal-queue turn its rate × rest
  of its minimum time, `Protocol.md` §12.5, whichever is more; a priority turn has no minimum
  time, §5.1) or rest of what the downloader still needs from this
  uploader, whichever is less. A turn sending nothing counts as more than 60 s.
- If every normal turn has ≤ 60 s left, the bidder gets the first of them that ends.
- **Exception: a hoster proxy turn for a non-resumable link** ([`proxy.md`](proxy.md) §2) is
  never picked; no bid ends it. It holds its lane slot until the file is sent, or until late
  payment (§5.2), no outstanding range (`Protocol.md` §12.5) or a too slow buyer
  ([`proxy.md`](proxy.md) §2) ends it. At most 1 such turn per
  uploader at a time *(initial)*.
- A bid above a running priority turn's price but not above its `max_price` ends nothing; it
  raises the price (§5.2).
- **A bidder whose turn was ended** keeps normal-queue entry and bid; paid-ahead counts for its
  next priority turn that day (§3.2); if none, it lost up to one tranche.
- **A normal-queue downloader whose turn was ended** keeps its entry; uploader SHOULD give it
  the next slot freed for the normal queue, before anyone else. Its turn bytes restart at 0.
- Uploader tells it via `FileStatus` with its `rank` and the new `clearing`.
- A downloader SHOULD write a block that arrived whole, and SHOULD ask another source for the
  rest of the tranche.

### 5.4 The downloader's side

- A client SHOULD bid per file, with a user-set limit, and SHOULD offer a limit for credits spent
  per day.
- It SHOULD NOT bid at an uploader whose `floor` is above its limit.
- Exposure: one tranche per uploader where it holds a priority slot. Locked: at least one turn plus a tranche
  (20 MiB) at its bid per uploader bid at, more if it holds for longer buying (§5.2), for 6 h from last renewal (§5.2); these holds sum within the limit below.
- A downloader whose settled payments find less than they ask is **overdrawn** (§6.4), also when
  the balance is there but held for others (§6.2). A client MUST keep, at every payment it signs
  and every hold it places, raises or renews, with its balance as last read:

```
Σ holds ÷ 0.9  +  Σ over payees max(0, unsettled − running hold there)  ≤  80 % of balance (initial)
```

  Holds: all not released, expired ones too. Unsettled: `spent` signed for today and yesterday, not
  settled as last read; a receipt settled more than 1 day after its `day` sets no flag (§6.2).
  Two days of decay (§6.5) leave 81 %. So holds sum to at most 72 % of the balance, and a hold
  gone before its payment is settled (payee released it, §6.5, or it ran out) doesn't break the
  limit: the freed room is not free, its unsettled payment moves to the second sum.

## 6. The ledger

One contract holds every balance; immutable, no owner. The operator contract (§7.2) can set the
bootstrap period (§6.3), uploader's share (§6.2), stake token parameters and conversion cap (§6.7), gas reward and grant (§6.6), the gas sale (§6.9), the license signer and
licensed parameters, and revoke a license or clear a revoke (§6.8); nothing else. A successor takes over all balances (§6.10). This section says what the ledger
does; source: [`contracts/CreditLedger.sol`](../contracts/CreditLedger.sol). Where the two differ,
that is a fault to report, and this text is meant.

### 6.1 Accounts

```solidity
struct Account {
    uint128 earned;         // µ, from receipts
    uint128 received;       // µ, from transfers and from the uploader's share of payments (§6.2)
    uint32  lastActive;     // day of the newest settlement that counted as activity
    uint64  decayedUntil;   // decay is applied up to this time
    uint64  registeredAt;   // first appearance
    uint64  inflow;         // KiB received credit for, from mature issuers
    uint16  issuers;        // distinct mature issuers among them
    bool    overdrawn;
    bool    granted;        // gas grant paid (§6.6)
    uint64  graceEnd;       // end of grace, fixed when lastActive is set (§6.5)
    uint32  burnDay;        // day of the newest burn (§6.7)
    uint64  burnedToday;    // µ burned on burnDay (§6.7)
    uint64  licenseUntil;   // §6.8; 0 = none
    bool    revoked;        // §6.8; activation refused while set
    uint64  licensedAt;     // §6.8; first activation, 0 = never
}
```

- `balanceOf` is `earned + received` after decay (§6.5).
- An account is **registered** on first appearing, as issuer or holder, in a receipt passing
  every check of §6.2, whether or not it mints, or by `activateLicense` (§6.8).

### 6.2 Settlement

```solidity
function settle(Receipt[] calldata receipts, bytes[] calldata sigs) external returns (uint256 rewarded);
```

Anyone may call it. Per receipt the contract recovers the signer and skips the receipt unless

- signer is `issuer`, and `issuer` is not `holder`,
- `day` not in the future and not more than 7 days *(initial)* back,
- `kib` ≤ 52,428,800 (50 GiB in a day) *(initial)*.

`kib` and `spent` count each by itself: one at or below what is settled for (issuer, holder, day) adds
nothing, the other still does. Otherwise a payer could settle its own receipt of a large `kib` and no
`spent` and void every payment of that day.

A non-verifying signature recovers the zero address, so a zero `issuer` or `holder` is skipped
too: a zero-issuer receipt with a bad signature would otherwise pass the first rule.

Then, in order:

1. **Take.** Growth of `spent` taken from issuer, `received` first, after decay. Short balance →
   what is there is taken. Account set `overdrawn` only if the receipt is at
   most 1 day *(initial)* old, today − `day` ≤ 1 by the chain's clock; an older receipt takes
   what is there w/o the flag, rest no longer owed. A payment does not dip into the issuer's holds for
   other payees (§6.5): takes its own hold as far as balance less those holds covers it, beyond
   its hold only what is left above them ÷ 0.9; the missing rest is short like any other. Taken
   also comes out of the issuer's hold for this holder (§6.5). **`uploaderSharePct` (initial 50 %) of what is taken goes to the uploader**, into the holder's `received`; the rest
   is burned ([`docs/credit-ledger.md`](../docs/credit-ledger.md) §9). In the staged redeployment
   contract (§7.1), a payment of an issuer `overdrawn` before burns 100 % (`share = 0`) and earns no gas reward when its `day` is
   more than 1 day after the day the flag was set (`overdrawnDay`), or the chain's day is more than 2 after it: `day` is
   the issuer's own word, back-dating does not help. Else an overdrawn account evacuates its credits via self-payment.
2. **Mint.** If issuer is mature (§6.3) and not overdrawn, growth of `kib` is minted to holder's
   `earned`, up to what is left of the issuer's weekly limit and the pair limit (§6.3). Excess is
   lost.
3. **Activity.** If the receipt minted ≥ 1 credit and actually-minted KiB (`mintedKib`, excluding
   KiB lost to weekly/pair limits) of its (issuer, holder, `day`) is now ≥ 65,536 (64 MiB)
   *(initial)*, holder's decay is written up to now and `lastActive` becomes today by the chain's
   clock. Counted per pair and day, so settlements inside a turn (§5.2) add up; a pair-day below
   64 MiB is no activity, so a trickle of small pair-days keeps no hoard from decaying (bound: §8).
   Grace runs from the settlement day; `graceEnd` = start of that day + grace by the holder's
   license state now (§6.5), but never moved back: the later of that and the `graceEnd` set
   before. Set at the first such settlement of a day; a later one the same day changes neither.
4. **Gas reward:** receipt earns the reward of §6.6 if first of its pair and day to mint ≥ 1 credit
   (`rewardedMint`) or first of its pair and day to take ≥ 1 credit (`rewardedSpend`; split flags
   in the staged redeployment contract so a mint receipt cannot strip an uploader's payment-receipt
   gas reward; one combined receipt still pays at most one reward).
5. **Gas grant** (§6.6): if the receipt minted ≥ 1 credit, issuer and holder each get the grant
   once ever, source = issuer (in the staged redeployment contract, grant state rolls back if the
   native minter call fails so no address loses its one-time grant).

- Issuer **not mature** → step 1 only. Settled `kib` stays put, so the receipt can be settled
  again once the issuer matured, within the 7 days. A holder reads `isMature` (or `accountOf`)
  before settling a receipt taking nothing, and settles an immature issuer's only once it is
  mature and not `overdrawn` (`accountOf`); an overdrawn issuer
  never mints (§6.4). A holder that cannot read tries once per 48 h round.
- A holder MUST settle a receipt whose `spent` grew, and do so **before the `until` of the
  hold** it read for that turn (§5.2). After `until` the issuer can move the credits away.
- A holder MUST settle its other receipts **at least every 48 h** while it has new ones, at a
  random time, not right after a transfer (§9), drawn anew for each settlement, also after a restart. A holder
  whose address the ledger doesn't know yet MAY draw its first from 1 to 3 h *(initial)* (gas grant, §6.6). The 7 days are what the contract takes.
- **Faster paces** a holder MAY use for receipts w/o payment instead of the normal 24 to 48 h *(initial)*, random too, drawn
  anew for each settlement: **6 to 12 h** while its own coin covers 10 *(initial)* such settlements;
  **1 to 3 h** while its receipts waiting would bring ≥ 500 credits *(initial)*. With either, a
  receipt w/o payment dated today waits for the day's end, 24 h at most: a second `settle` of a pair
  and day earns no reward (§6.6). They hide less (§9). Not for receipts sent to a relay (§4.3).
- **Minimum age.** A receipt w/o payment is settled only once it is ≥ 30 min *(initial)* old (since
  it was received), by any pace and when the user asks to settle what is pending (to spend it). Such a settle to
  spend goes out after a random 2 to 10 min *(initial)*, at most once per hour *(initial)*.
- A holder settling a payment late cannot brand the issuer `overdrawn` (§6.4) for a balance
  decayed since signing: step 1 flags only while the receipt is at most 1 day old.

### 6.3 Maturity and limits

Signing is free, so who may mint is the whole question. A receipt mints only if its issuer is
**mature**:

| | Rule *(initial, not simulated)* |
|---|---|
| Age | registered ≥ 30 days |
| Contribution | credit minted to it for ≥ 1 GiB, from ≥ 3 distinct mature issuers |
| **Bootstrap** | every account, for `bootstrapPeriod` from deployment, *initial* 180 days; the other rows do not matter until it ends |
| Roots | operators' credit addresses (§7.2) mature from the start, one per operator |
| Licensed | while licensed (§6.8): age (from the later of registration and first activation) and contribution of the licensed parameters, *initial* 15 days, 512 MiB from 2 mature issuers; operators may set them down to the floors of §6.8 (7 days, 256 MiB from 2), not to 0 |

| Limit | Value *(initial, not simulated)* |
|---|---|
| Minted from one issuer, over all holders, per week (fixed bins of 7 days, `day / 7`; not a rolling window) | 100 GiB |
| Minted from one issuer to one holder, per week (same bins) | 10 GiB |
| `kib` of one receipt | 50 GiB |
| Age of a receipt at settlement | 7 days |

- **Bootstrap.** `setBootstrapPeriod` (operator contract, after a vote; 0 to 3650 days from deployment) ends,
  extends or restarts it. The limits above hold all the time. Contribution minted in it counts for
  maturity after it. `uploaderSharePct` is set the same way (`setUploaderShare`, 0 to 90: a payment to
  oneself is never cheaper than a transfer); it holds for payments settled from then on.
- After the bootstrap period a new node downloads, earns, spends from day one; only receipts it *signs* do not mint yet. Its
  uploaders are credited later, if it matures within the 7 days a receipt can be settled in
  (§6.2).
- Making one more key a mature issuer: attacker uploads 1 GiB to three mature issuers through it
  and waits 30 days. What the key can then mint is bounded per week.
- **Pair limit** keeps one issuer from pouring its week onto one holder: using its 100 GiB a key
  must sign for 10 holders, so a mature user signing for a friend gives it 10 GiB a week, no
  more. A real download >10 GiB from one uploader in a week mints 10 GiB; rest lost to the
  uploader.
- **A bound, not a proof.** A group of keys can mint to each other up to each mature key's
  weekly limit, when the group has at least 11 of them. The rules make that cost real upload
  first.
- **Not bounded by the limits:** how fast such a group grows; three mature keys can sign the
  contribution of any number of new keys (§13).

### 6.4 Overdrawn

Spent more than it had → flagged for good: no priority slot (§5.2), receipts mint nothing, no
transfer, no hold. Such a node starts a new credit address, immature and empty. Only a receipt
settled by the end of the day after its `day` *(initial)* sets the flag (§6.2).

Bounds what one address takes by signing payments to many uploaders at once: one tranche each.
A new address costs the 10 % transfer burn (§6.5), so the bound is per address, not per node.

### 6.5 Decay and transfers

**Decay.** No timer; balance computed on read, written back at the next change.

| | Value |
|---|---|
| Grace | 3 days after `lastActive`, no decay; licensed (§6.8): `licGrace`, *initial* 14 days. Fixed in `graceEnd` when `lastActive` is set (§6.2), by the license state then, and never moved back by a later activity (a free one after a license keeps the rest of the licensed grace): a license expiring, revoked or activated later, or a vote changing `licGrace`, does not change the decay of that idle period, so decay stays ≤ one step per 24 h (holds, §5.4). An account without activity so far has no grace: what it gets decays from the next midnight UTC, so the first step can come under 24 h |
| Then | × 0.9 per full 24 h, on current balance, rounded up (x − ⌊x/10⌋) |
| `earned` | stops at the first step that takes it below 10 credits |
| `received` | goes on; below 1 credit → 0, except while the account holds something (then stops below 10 µ) |
| Activity | a receipt whose settlement minted ≥ 1 credit to the holder and brought its (issuer, holder, `day`) to ≥ 64 MiB settled *(initial)*, on its settlement day (§6.2). Nothing else |

An account that stops uploading keeps about 31 % after two weeks, ends just below 10 credits.
`poke(address)` writes an account's decay back; anyone can call it.

**Transfers.** ERC-20 interface (`name` = `"ed3k credit"`, `symbol` = `"E3C"`, `decimals` = 6, `balanceOf`, `transfer`,
`transferFrom`, `approve`, `allowance`, `totalSupply`) plus `permit` of EIP-2612.

- **10 % of every transfer is burned** *(initial)*; recipient gets the rest.
- Takes from `received` first, then `earned`; always arrives in `received`. So splitting over
  many addresses cannot keep a balance under the floor of 10.
- A transfer to one's own address burns 10 % like any other.
- Receiving a transfer is **never** activity, never counts for maturity.
- Every address decays, contracts too; an exchange pool is an inactive account.
- `balanceOf` falls with time without an event. `totalSupply` = supply as last written, an upper
  bound.
- A transfer costs gas, earns no reward and no gas grant (§6.6).

**Holds.**

```solidity
function hold(address payee, uint256 amount) external;
function holdFor(address payer, address payee, uint256 amount, uint256 nonce, uint256 deadline, bytes calldata sig) external;
function release(address payer) external;
function sweep(address payer, address payee) external;
function holdOf(address payer, address payee) external view returns (uint256 amount, uint64 until);
```

- `hold` locks `amount` µ of caller's balance for `payee` up to `until` = 6 h *(initial)* after
  the call (`payee` MUST NOT equal `payer` or zero). One hold per payer and payee; a later call
  replaces it and resets `until`.
- **While a hold runs, its payer can only raise or extend it.** Lower `amount` refused before
  `until`. After `until` the payer may lower it (checked as a new hold, below); `amount` = 0
  releases it.
- Payee gives a hold up with `release(payer)`, any time.
- On placing, raising or renewing, the sum of the payer's holds (incl. expired ones not released
  or swept) MUST fit 90 % *(initial)* of its balance after decay, else the call fails. A hold
  lasts 6 h, so ≤ one decay step falls within it; every hold stays covered until its `until`.
  `amount` = 0 is unchecked, so a release never fails.
- The margin stays with the holds. A payment beyond the payee's own hold, and a transfer, take
  only what is left above the other holds ÷ 0.9; while the account holds something, `received`
  below 1 credit is not cut to 0.
- `holdFor` = `hold` for a payer sending no transaction; anyone may send it. EIP-712 signature
  by payer's credit key over
  `Hold(address payer,address payee,uint256 amount,uint256 nonce,uint256 deadline)`, domain and
  65 bytes as for a receipt (§3). `nonce` MUST be above every nonce the payer used for that payee
  before (`holdNonces(payer, payee)`), so holds for different uploaders land in any order; not
  necessarily the next number, no read needed. **Every** credit key takes
  max(its reading × 1000, last nonce + 1), last one kept across restarts, and `deadline` = the same reading
  + 10 min *(initial)*: reading and shift of [`hops.md`](hops.md) §1 **Clock**, made from the credit key. Both land on the
  public ledger; a rule of its own would mark an anonymous key (§9.1). Refused after
  `deadline` (unix seconds). 10 min: how long a
  relay can keep a hold back.
- `holdOf` returns both values as stored. Reader compares `until` with the time: a hold protects
  nothing once `until` passed.
- A transfer is refused if it would leave the account below the sum of its holds ÷ 0.9, rounded
  up. An expired hold still counts there, and for the cut of `received` below 1 credit, until
  the payer releases or replaces it, or anyone removes it with `sweep(payer, payee)`.
- Settlement (§6.2) is not refused: the receipts of `payee` are what the hold is for. What a
  settlement takes from `payer` for `payee` comes out of that hold, down to 0.
- A hold is why an uploader can serve a priority turn before settling (§5.2).

### 6.6 Gas reward

Gas has a fixed, very low price (§7.2), in a native coin otherwise useless. The contract mints
that coin for useful work, via the chain's native minter:

- per (issuer, holder, day) at most twice: for the first receipt that minted ≥ 1 credit, and for the
  first that took ≥ 1 credit, so a small mint settled first can't strip an uploader's payment of its
  reward. A receipt that is both earns one. Any other receipt of the pair and day earns
  nothing, in this call or a later one. (Live ledger, §7.1: one in total.) Amount `gasReward` *(initial 150,000: what one settlement costs, §11)*, set by the operators
  (§7.2) with `setGasReward`, at most 10¹⁸ wei, 0 = none;
- 60 % to the caller, 40 % to the receipt's holder; all to the holder if it is the caller.

**Gas grant.** Every new address gets native coin once, so it can send its own transactions:

- `gasGrant` *(initial 4,000,000: about 28 `settle` calls of one receipt each)* minted to an address
  the first time it is issuer or holder in a receipt that **mints** ≥ 1 credit (so its issuer is
  mature, §6.3). Once per address, ever (`granted` flag).
- Transfers and payments alone (a receipt that only takes) grant nothing: every sender or payer
  would be a source of its own, and the daily cap could be bought for a fraction of a credit
  per grant.
- At most `gasGrantDaily` *(initial 10,000)* grants per day over the chain; past it, none that
  day, the address gets it at its next qualifying event.
- At most `gasGrantPerSource` *(initial 4)* grants per day caused by one source = the issuer of
  the receipt (its own grant and its holders' together). Signing is free, so without it one
  mature key could take the day's grants for addresses of its own. Past it, as past the daily
  cap.
- Registration alone (a `kib` = 0 receipt) grants nothing: free (§13), would fund block filling.
- Operators set the three values (§7.2) with `setGasGrant`; any of them 0 turns it off.
  `amount` at most 10¹⁸ wei; above refused.

```solidity
function setGasReward(uint256 amount) external;   // the operator contract only
function gasReward() external view returns (uint256);
function setGasGrant(uint256 amount, uint32 daily, uint32 perSource) external;   // the operator contract only
function gasGrant() external view returns (uint256 amount, uint32 daily, uint32 perSource);
```

A receipt that changes less, a failed call, a transfer and a hold (`hold`, `holdFor`, `release`,
`sweep`) earn nothing and cost gas. Settling own receipts gains a little coin each; other
transactions use it up. The reward stays below twice the gas of the cheapest receipt sent alone that earns it (about 101,000), so made-up
receipts pay for themselves at 1 wei only: who adds 1 wei per gas goes before them. Mint and payment
of one pair and day as two receipts of one call cost less per reward (the second about 16,000, plus the
minter's 30,000), so that split gains coin: bounded, as each such pair and day needs ≥ 1 credit
minted and ≥ 1 taken, part of it burned.

### 6.7 Stake token

Credits can be burned for a second token, the **stake token** (`ED3K`,
[`contracts/StakeToken.sol`](../contracts/StakeToken.sol)), meant as stake for a possible later
staking contract not part of this spec. Traded freely.

```solidity
function burnForStake(uint256 value, address to) external returns (uint256 id);
function burnForStake(uint256 value, address to, uint256 minAmount, uint256 maxDelay) external returns (uint256 id);
function claimStake(uint256 id) external;
function setStakeParams(uint256 rate, uint256 delay) external;   // the operator contract only
function setConvCap(uint256 cap) external;                      // the operator contract only
function stakeClaims(uint256 id) external view returns (address to, uint64 readyAt, uint256 amount);
function stakeRate() external view returns (uint128);
function stakeDelay() external view returns (uint64);
function convCap() external view returns (uint64);                                // µ per address and day
function burnedToday(address account) external view returns (uint64);             // µ, this day
function stakeToken() external view returns (address);
```

- `burnForStake` burns `value` µ of caller's balance (after decay, `received` first), records a
  **claim** of `value × stakeRate / 10⁶` stake units for `to`, ready at now + `stakeDelay`
  (licensed caller, §6.8: now + `licStakeDelay` instead), returns its `id`. Ids start at 1;
  `nextClaimId` = id of the next burn. Burn to `to` = 0 refused. Disabled while `inBootstrap()`
  is true (`StakeOff`; staged, §7.1), preventing free bootstrap credits from minting permanent ED3K while leaving
  credit collection and gas grants unrestricted. The 4-argument overload also refuses the burn if
  the computed stake units are below `minAmount` or the applied delay exceeds `maxDelay`.
- **Rate and delay are fixed at the burn.** Later change of either does not touch a waiting claim.
- `claimStake` mints a claim to its `to` once `readyAt` passed. Anyone may call it; paid once.
- A burn never dips into holds: like a transfer it leaves the holds ÷ 0.9 (§6.5). An `overdrawn`
  account cannot burn. A burn coming to 0 stake units is refused.
- A burn is not activity, does not count for maturity, earns no gas reward (§6.6).
- Irreversible; nothing turns stake tokens back into credits. They buy gas coin (§6.9).
- A burn's `id` is in its log `StakeBurned(uint256 indexed id, address indexed from,
  address indexed to, uint256 credits, uint256 amount, uint64 readyAt)` in the receipt, from the
  ledger's address. `claimStake` logs `StakeClaimed(uint256 indexed id, address indexed
  to, uint256 amount)`. A paid claim reads in `stakeClaims` as `to` = 0.

| Parameter | Initial *(not simulated)* | Bound |
|---|---|---|
| `stakeRate` | 10¹⁸ stake units per credit: 1 ED3K for 1 credit | at most 10¹⁹ (10 ED3K for 1 credit); 0 turns burning off |
| `stakeDelay` | 30 days | 7 to 365 days |
| `convCap` | 10,000 credits per address and day | at most 2⁶⁴ − 1 µ; 0 = no burns, licensed too |
| `licStakeDelay`, `licConvCap` | 15 days; 20,000 credits | §6.8 |

**Conversion cap.** Burns of one address within one day (`day` of §1, chain clock; fixed bins,
not a rolling 24 h) sum to at most `convCap`, licensed `licConvCap`; a burn past it is refused.
Counted per caller, over all `to`. `convCap` = 0 refuses every burn; `licConvCap` is then
ignored.

- **Enforced per address, not per person.** The contract sees addresses. Splitting credits over
  *n* addresses to burn *n* × the cap costs the 10 % transfer burn (§6.5) and gas, once per
  split. So the cap is a price above the cap, not a wall. A wall per person needs an identity
  per person: a license (§6.8) is one, but optional.
- Global cap per day over all addresses would hold against splitting; not taken.

**Who sets them.** Operator contract (§7.2), after a vote of two thirds of all current
operators, calls `setStakeParams` (rate, delay), `setConvCap` and `setLicensedParams` (§6.8);
no other account can. Values at deployment are constructor arguments: `constructor(operators, gasReward, stakeRate, stakeDelay, convCap, LicensedParams, grantAmount, grantDaily, grantPerSource, bootstrapPeriod, uploaderSharePct, imports)` (`imports`: §6.10, staged contract only); the license signer starts at 0, set by vote. Each call is refused if its values together with the
others' would break a bound of §6.8 (e.g. `stakeDelay` below `licStakeDelay`, `convCap` above
`licConvCap`): a change in both goes in the order that keeps every bound.

**The token.** ED3K: plain ERC-20, `permit` of EIP-2612 and 18 decimals. No decay, transfers burn
nothing, no owner. Ledger creates it at deployment, sole minter; burns it only for a purchase of its owner (§6.9). EIP-712 domain
`{name: "ED3K", version: "1",
chainId, verifyingContract}` of the token, not the ledger.

**Where it trades.** Contracts come to the L1 by operator vote only (§7.2): no exchange there.
Home is the L1: operators deploy the Avalanche Interchain Token Transfer (ICTT) home contract,
locking ED3K on the L1, minting a remote ED3K on Avalanche's C-Chain, where exchanges trade it. Bridge contracts not part of this spec (§13).

Why burning not wrapping, why a delay, why operators set the values:
[`docs/credit-ledger.md`](../docs/credit-ledger.md) §10.

### 6.8 Licenses

A **license** is bought for one credit address on a web site, for a year or longer, paid
outside ed3k. It changes values for that address, not rules.

```solidity
function activateLicense(address account, uint64 until, uint64 serial, bytes calldata sig) external;
function licenseOf(address account) external view returns (uint64 until, bool revoked);
function revokeLicense(address account) external;            // the operator contract only
function clearRevoke(address account) external;              // the operator contract only
function setLicenseSigner(address signer) external;          // the operator contract only
function setLicensedParams(LicensedParams calldata p) external;   // the operator contract only
function licensedParams() external view returns (LicensedParams memory);

struct LicensedParams {
    uint64 matureAge;       // seconds
    uint64 matureKib;
    uint16 matureIssuers;
    uint64 stakeDelay;      // licStakeDelay, seconds
    uint64 convCap;         // licConvCap, µ per day
    uint64 grace;           // licGrace, seconds
    uint32 daily;           // licenseDaily, activations per day over the chain
}
```

- **Signed by the license signer**: one secp256k1 key, set by operator vote (§7.2), held by
  the selling site. EIP-712, ledger domain (§3), over
  `License(address account,uint64 until,uint64 serial)`. Anyone may send it, paying the gas;
  as a rule the selling site does, since a new address has no coin (no gas grant yet, §6.6;
  `CreditRelay` carries no license, §4.3).
- `serial` used once, over all accounts. `until` > now, else refused. A later license for the
  same account replaces `until` if later; one not later is refused. Signer changed → licenses
  signed by the old key not yet activated are refused; activated ones stay.
- Activation registers a new account (§6.1). The first activation sets `licensedAt` (kept for
  good, later ones and a revoke leave it); licensed maturity needs now ≥ max(`registeredAt`,
  `licensedAt`) + licensed age, so an address pre-aged by a free registration (§13) still waits
  the licensed age after activation.
- At most `licenseDaily` *(initial 1,000)* activations per day (`day` of §1, chain clock) over
  the chain; past it, refused that day. Bounds what a leaked signer key does per day (§13).
- **Licensed** = `until` > now. Expiry needs no call; values fall back at once, except grace,
  fixed per idle period (§6.5).
- `revokeLicense` sets `until` to 0 and `revoked` (chargeback, fraud), after a vote. While
  `revoked` is set every activation for the account is refused, whatever its serial; only a vote
  (`clearRevoke`) clears it. `clearRevoke` restores no `until`: a new license (new serial) is
  needed.
- `overdrawn` (§6.4) is not lifted by a license.

| Value | Free | Licensed *(initial, operators set)* | Where |
|---|---|---|---|
| Maturity age | 30 days | 15 days | §6.3 |
| Maturity contribution | 1 GiB from 3 mature issuers | 512 MiB from 2 | §6.3 |
| Stake delay | `stakeDelay` | `licStakeDelay`, 15 days | §6.7 |
| Conversion cap per day | `convCap` | `licConvCap`, 2 × | §6.7 |
| Decay grace | 3 days | `licGrace`, 14 days | §6.5 |
| Weekly mint limits | 100 GiB / 10 GiB | same | §6.3 |

- Bounds: licensed age, contribution, issuers at most the free value and at least the floors
  7 days, 256 MiB, 2 issuers; `licStakeDelay` 7 days to `stakeDelay`;
  `licConvCap` at least `convCap`; `licGrace` 3 to 30 days, whole days; `licenseDaily` any (0 = no
  activations). Kept in both directions: `setStakeParams`, `setConvCap` and `setLicensedParams` are refused
  when the result would break one (§6.7).
- **Weekly mint limits stay** for licensed issuers: two licensed addresses signing for each
  other mint no more a week than two mature free ones. A license buys time, not volume.
- Value read at use: maturity at settlement, delay at the burn (fixed for that claim, as the
  rate), grace when `lastActive` is set (fixed for that idle period, never moved back, §6.5).

**Badge.** A node MAY show peers its license: credit key signs EIP-712, ledger domain (§3),
`Badge(bytes16 node,uint64 until)`: `node` = its node ID (16 B, `Protocol.md` §6.1), `until`
(unix seconds) ≤ its license's `until`. The peer MUST check the signature, that `node` is the
node ID of the connection it came on and `until` > now, and reads `licenseOf`. Publicly
links node ID and credit address, which §2 keeps apart: opt-in, never sent by default; a badge
shown stays a proof of that link after `until`. Where it
travels (profile, room, market) is for those extensions.

**Outside this spec:** what the selling site gives besides (names in a zone it runs,
services of its own nodes). The protocol treats a licensed node like any other: no queue
place, bid or slot depends on a license.

### 6.9 Gas coin for ED3K

The free coin of §6.6 can be lowered or turned off by vote (`setGasReward`, `setGasGrant`, 0 = none). Coin can be bought too:
ED3K burned, coin minted. So: upload → credits → ED3K (§6.7) → gas coin.

```solidity
struct GasBuy { address owner; uint256 value; address to; uint256 minCoin; uint256 fee; uint256 deadline; }
function buyGas(uint256 value, address to, uint256 minCoin) external returns (uint256 coin);
function buyGasFor(GasBuy calldata b, bytes calldata sig) external returns (uint256 coin);
function setGasSale(uint256 rate, uint256 daily) external;   // the operator contract only
function gasRate() external view returns (uint128);          // wei per whole ED3K, 0 = no sale
function gasSaleDaily() external view returns (uint128);     // wei per day over the chain
function gasSaleLeft() external view returns (uint256);      // wei still sold today
```

- `value` (ED3K units) burned from the caller, `value × gasRate / 10¹⁸` wei minted to `to`; less than `minCoin` → refused (rate
  changed). 0 wei, or `to` = 0 → refused. No approval needed: only the owner's own call or signature burns.
- The tokens go only if the coin is minted: a failing minter reverts, unlike a reward (§6.6).
- **Off at deployment** (`gasRate` 0). `gasRate` and `gasSaleDaily` at most 10¹⁸; no constructor argument.
- `gasSaleDaily`: wei sold per day (`day` of §1, chain clock) over the chain; a purchase past it is refused whole. Bounds the
  blocks ED3K can buy, farmed ED3K too.
- `buyGasFor`: for an owner without coin; anyone sends it. EIP-712 by the owner, ledger domain (§3), 65 bytes as for a receipt, over
  `GasBuy(address owner,uint256 value,address to,uint256 minCoin,uint256 fee,uint256 nonce,uint256 deadline)`, `nonce` =
  `nonces(owner)`, shared with `permit`. Of the coin, `fee` wei go to the sender, the rest to `to`; `minCoin` is what `to`
  gets at least.
- One way; no coin buys ED3K. Not activity, earns no reward.
- `burnForStake` and its sender need coin, `claimStake` can be sent by anyone, the claim waits ≥ 7 days. So operators SHOULD keep
  the grant (§6.6) on when they turn the reward off, else a new node has no way to its first coin but a transfer or a relay (§4.3).

Gas *measured* 2026-11-30 on a local L1, minter included: `buyGas` 101,300, `buyGasFor` with a fee 147,500.

### 6.10 Successor ledger

The ledger cannot be changed; a new version is a new contract at a new address. In the staged
contract (§7.1) it can start with the whole state of the one before.

- Constructor argument `imports`: hash of the first import batch; 0 = starts empty. Fixes the content of all: each batch names
  the hash of the next, `keccak256(calldata without selector)`. Operators cannot add or change anything after deployment.
- `importState(next, accounts, counted, stakes, claims)`: sent by anyone, in order, each once. Until the last (`next` = 0)
  everything that touches an account reverts `NotReady`, `claimStake` too. Exception: `revokeLicense` and `clearRevoke` (§6.8) don't
  revert, but the account's batch overwrites them. Operators SHOULD NOT vote either between the snapshot and the last batch; one that
  happened, on the old ledger too, is voted again after it.
- Taken over: each account word by word (§6.1: balance, age, decay, grace, `overdrawn`, license, day of the last burn), issuers counted,
  ED3K balances, open burns with id and `readyAt`. Operator values are arguments or voted again; bootstrap ends when it would have.
- **Not taken over**: receipts not settled, holds, day and week counters (§6.3), allowances, nonces. License signatures
  not activated (§6.8) name the old contract: seller signs anew.
- Anyone can check it: snapshot made from the old ledger at a block, sums = its `totalSupply` and ED3K's, hash of the batches =
  the argument, state after the last batch = snapshot.
- Only one ledger is a native minter (§6.6): moved by a network upgrade on every validator, at a time set before.
- Times, known to clients before: `switchAt`, `settleUntil` ≥ `switchAt`, minter moves at `settleUntil`, snapshot after it.
  - From `switchAt`: a client signs, bids and reads at the new address only. It first settles what it holds for the old
    one, spread over some min, for ≤ 1 h *(initial)*; what is settled there after the snapshot is lost.
  - `settleUntil` − `switchAt` ≤ 4 days: receipts of the new domain wait until the contract is there, and settle for 7 days (§6.2).
  - No code at the address = ledger not reachable (§7.3): receipts are kept, nothing is sold.
  - A client that didn't change over: other EIP-712 domain, its receipts are refused (§3).

## 7. The chain and the RPC

### 7.1 Parameters of a network

| Parameter | Public network |
|---|---|
| Chain ID | 4662 |
| Ledger contract address | `0x7dB47ff66ED4827F340C422dE2C13429DA50dB10` (from block 2) |
| ED3K (§6.7) | `0xE511f5bA1371Fdac1F82AcaF8aC17dfA6E89704f` |
| Operator contract | `0xD539A3478235475d69109f6bdac1bc0901F5b514` ([`contracts/Operators.sol`](../contracts/Operators.sol)) |
| Avalanche blockchain ID | `2Z5DuiCiPPdcsJYcGs6LYYTbzr3zLbxkq2EqWikdviMUwmmzc6` |
| RPC endpoints | a list in client configuration; none built into the protocol |

A named network (`Protocol.md` §4.3) has its own ledger or none; a node of it MUST NOT use the
public network's ledger. A client of the public network MAY have both as default, with its choice of RPC
endpoints; it sets `CREDIT` only when it has them. Test vectors use a test domain: chain ID 31337 and contract address
`0x5fbdb2315678afecb367f032d93f642f64180aa3`.

*Deployment note (2026-12-09):* The live ledger at `0x7dB47ff66ED4827F340C422dE2C13429DA50dB10` runs
the initial deployment (`settle` returns nothing, `heldTotal` is private, `settled` returns 3
fields, 2-arg `burnForStake` only; burning works during bootstrap, activity counts settled instead
of minted `kib`, one gas reward per pair and day, no 100 % burn past `overdrawnDay`, self-holds
allowed, a failed grant mint isn't rolled back). Post-deployment audit fixes are staged in
[`contracts/CreditLedger.sol`](../contracts/CreditLedger.sol) for operators to redeploy
later with the state of the live one (§6.10), after any further fixes; clients interacting with the initial deployment keep using its ABI
until redeployment.

### 7.2 The chain

- An **Avalanche L1** running the EVM (Subnet-EVM), own validators.
- **Validators are operators**, admitted by vote: an operator contract ([`contracts/Operators.sol`](../contracts/Operators.sol)) owns the L1's validator
  manager; two thirds of all current operators add or remove one. No stake, no project key
  after genesis with power over rules; the license signer (§6.8) only signs licenses and is set
  and replaced by vote. An operator runs a validator and SHOULD run a public RPC endpoint.
- **Gas**: static price 1 wei, the lowest the chain accepts.
- **Only by a vote of the operator contract are contracts deployed** (Subnet-EVM checks the sender of the
  transaction: the vote enables an account in the deployer allow list, a later one removes it), so the chain carries only the ledger, its
  stake token (§6.7), the operator contract and the bridge's home contract.
- Operator contract sets the bootstrap period (§6.3), the uploader's share (§6.2), the gas reward (§6.6), the gas sale (§6.9), the stake token parameters and conversion cap (§6.7), the license
  signer and licensed parameters, revokes and clears revokes (§6.8), the gas grant (§6.6). Each
  after a vote of two thirds of all current operators.
- **Joining is by vote only.** No node becomes an operator without two thirds of all current
  operators. The vote invites an account with its **root**, the operator's one credit address
  (§7.3 `isMature`); it counts as operator once it accepts from that account, so a wrong
  address never counts for the two thirds. A vote can take an invitation back. Removal clears
  the operator's root.
- **Votes.** Only approvals by current operators count, each given in its current membership:
  removed and admitted again = approve again. Two thirds is taken when the proposal runs. A
  proposal not run within 14 days *(initial)* expires.
- **Minimum operators**: 1 *(initial)*, set by vote between 1 and the current number. A removal
  MUST NOT go below it.
- Ledger contract is the one account allowed to mint the native coin (§6.6).
- An accepted block is final. Clients read at tag `latest`.

What operators can and cannot do: [`docs/credit-ledger.md`](../docs/credit-ledger.md) §3.

### 7.3 What the ed3k node does over RPC

The ledger node is a separate program; the ed3k node is its client over the chain's Ethereum
JSON-RPC (`https://<host>/ext/bc/<blockchain ID>/rpc`).

| Use | Method |
|---|---|
| Is this the right chain | `eth_chainId` |
| Balance, `overdrawn`, maturity, what is settled, holds (views below); own coin | `eth_call`, `eth_getBalance` |
| Send `settle`, `hold`, `holdFor`, `release`, `sweep`, `transfer`, `poke`, `burnForStake`, `claimStake`, `buyGas`, `buyGasFor`, `activateLicense` | `eth_getTransactionCount`, `eth_estimateGas`, `eth_sendRawTransaction` |
| Outcome; a burn's `id`, from its `StakeBurned` log | `eth_getTransactionReceipt` |

Views this document relies on, as in the source:

```solidity
function balanceOf(address account) external view returns (uint256);              // µ, after decay
function accountOf(address account) external view returns (AccountView memory);
function isOverdrawn(address account) external view returns (bool);
function isMature(address account) external view returns (bool);
function settled(address issuer, address holder, uint32 day) external view returns (uint64 kib, uint64 spent, uint64 mintedKib, bool rewardedMint, bool rewardedSpend); // initial deployment: (kib, spent, rewarded)
function issuedKib(address issuer, uint32 week) external view returns (uint64);    // week = day / 7
function pairKib(address issuer, address holder, uint32 week) external view returns (uint64);
function holdOf(address payer, address payee) external view returns (uint256 amount, uint64 until);
function heldTotal(address payer) external view returns (uint256);                 // staged redeployment (§7.1)
function holdNonces(address payer, address payee) external view returns (uint256);  // highest nonce used in holdFor
function stakeClaims(uint256 id) external view returns (address to, uint64 readyAt, uint256 amount);  // §6.7
function stakeRate() external view returns (uint128);                                 // §6.7
function stakeDelay() external view returns (uint64);                                 // §6.7
function stakeToken() external view returns (address);                                // §6.7
function nextClaimId() external view returns (uint256);                               // §6.7, id of the next burn
function convCap() external view returns (uint64);                                    // §6.7
function bootstrapPeriod() external view returns (uint64);                            // §6.3, seconds from deployedAt
function deployedAt() external view returns (uint64);                                 // §6.3
function inBootstrap() external view returns (bool);                                  // §6.3
function uploaderSharePct() external view returns (uint8);                            // §6.2
function burnedToday(address account) external view returns (uint64);                 // §6.7
function licenseOf(address account) external view returns (uint64 until, bool revoked);  // §6.8
function licensedParams() external view returns (LicensedParams memory);             // §6.8
function gasReward() external view returns (uint256);                                   // §6.6
function gasGrant() external view returns (uint256 amount, uint32 daily, uint32 perSource);  // §6.6
function granted(address account) external view returns (bool);                      // §6.6
function gasRate() external view returns (uint128);                                  // §6.9
function gasSaleDaily() external view returns (uint128);                             // §6.9
function gasSaleLeft() external view returns (uint256);                              // §6.9
function licenseSigner() external view returns (address);                            // §6.8, 0 = none
function serialUsed(uint64 serial) external view returns (bool);                     // §6.8
function nonces(address owner) external view returns (uint256);                      // §6.9, shared by permit and buyGasFor

struct AccountView {        // the account of §6.1 with decay applied as of now
    uint256 earned;
    uint256 received;
    uint32  lastActive;
    uint64  registeredAt;
    uint64  inflow;
    uint16  issuers;
    bool    overdrawn;
    bool    mature;
}
```

`isMature` asks the operator contract (§7.2) for the roots. If it is missing or the call fails,
no root is mature by that rule; the call does not fail, `settle` goes on.

- Transactions signed by the credit key; the credit address's account holds the coin.
- **A local node** needs nothing more; follows the L1 without being a validator.
- **A remote node** is believed. A client using remote nodes SHOULD ask two of different
  operators for a read it acts on, acting only if they agree. An `eth_estimateGas`
  deciding a refusal (§4.3) is such a read. A relay unable to get two to agree does not refuse:
  answers `Error{BUSY}` with a `retry_after`. A transaction goes to one node.
- A lying node's power is bounded: make an uploader give one priority turn for nothing, or make
  a node pay gas for a `settle` minting nothing. Cannot move or mint credits; that takes
  signatures.
- A remote node sees the client's address and every credit address asked about. A client SHOULD
  send RPC via the user-configured proxy, if any.
- No RPC endpoint reachable → node keeps signing and collecting receipts, sells no priority, settles
  later.

## 8. What a modified client can do

| Cheat | Effect | Bound |
|---|---|---|
| Uploader takes first payment, does not serve | downloader loses one tranche | 4 MiB at the price; downloader does not bid there again |
| Uploader lies about `clearing` or queue | none on the price | as above |
| Uploader does not settle payments | downloader keeps credits it spent | uploader loses the mint of the same receipt: both one object |
| Downloader does not sign | uploader earns no credits | one tranche; local ranking (§3.1) |
| Downloader stops paying in a turn | none | payment is one tranche ahead |
| Uploader releases a hold, waits for the payer to hold the freed room elsewhere, settles | payer `overdrawn` | the payer's limit of §5.4 counts the unsettled payment |
| Payer settles its own receipt first (large `kib`, no `spent`) to void the payments of that day | none on the payments; it takes 60 % of that pair-day's mint reward, not the payment reward (§6.6) | counters independent (§6.2); the minted `kib` goes to the holder, within the limits |
| Downloader signs payments to many uploaders | each gives up to a tranche for nothing | `overdrawn`, for good (§6.4); fresh address costs a 10 % burn |
| Uploader sends data failing verification | none: only verified blocks count in `kib` | downloader bans it after 2 bad blocks within 24 h (`Protocol.md` §12.3) |
| Two keys of one person sign for each other | credits without upload | maturity, 10 GiB per pair and week, weekly limit (§6.3) |
| Mature user signs large receipts for friends | the same | 10 GiB per friend and week |
| Group of mature keys makes new keys mature | more minting keys, each up to the weekly limit | 30 days and 1 GiB of the group's limits per key; **not bounded in number** (§13) |
| Uploader overcharges to earn its share | downloader pays up to its maximum | never above `max_price`; gain = the share (half) of the difference |
| Service provider inflates metered units, or takes a call's payment and never runs it ([`service.md`](service.md) §10) | consumer pays for nothing | `max_units` of the calls in flight; gain = the share of it |
| Bidder's turn ended by a higher bid | loses what it paid ahead, if no other turn that day | one tranche |
| Farming credits to sell them | credits get a price (§10) | decay, 10 % on transfer, the limits |
| Node bids under another's `payer` | none | not eligible w/o a `proof` by that key over its own queue entry's `challenge` (§5.2); a replayed receipt makes nothing eligible; so it can't cause void bids of that `payer` |
| Uploader settles a payment late | issuer's balance has decayed | receipt older than 1 day sets no flag (§6.2); uploader gets what is there |
| Bidder moves credits away after the turn | none while the hold runs | hold cannot be lowered for 6 h; uploader settles before `until` (§5.2) |
| Relay drops a request | delay | asker asks another |
| Relay keeps a signed hold back, sends it later | credits locked 6 h the payer no longer wanted locked | the `deadline`, 10 min; a higher-nonce hold landing first |
| RPC node lies | §7.3 | one turn, or gas |
| Farming credits to burn for ED3K | farming pays in a token with a market price | limits of §6.3, decay up to the burn, delay of §6.7; **the limits now guard a token with a price** (§13) |
| Burn, then move credits away before the claim | none | credits gone at the burn |
| Operators change rate or delay | later burns get more/less, or wait longer | never a waiting claim; rate at most 10 ED3K for 1 credit, delay 7 to 365 days (§6.7) |
| Farmed ED3K buys coin to fill blocks | chain busy | `gasSaleDaily`; ED3K burned; off by vote (§6.9) |
| Sender of a `buyGasFor` changes receiver or fee | none | both signed; `nonce` once |
| License signer key leaks | licensed addresses for anyone: mature sooner, each minting up to the weekly limit | `licenseDaily` activations a day; licensed maturity floors 7 days after activation (pre-aging does not count), 256 MiB from 2 mature issuers (§6.8); vote replaces the signer, revokes one by one (§13) |
| Licensed addresses buy maturity for a group | faster colluding growth | license price per key; floors above; weekly limits stay (§6.8) |
| One key farms gas grants | coin for block filling, honest new addresses wait | only a mint grants, so a source is a mature issuer; `gasGrantPerSource` per issuer and day, `gasGrantDaily` (§6.6); transfers and payments grant nothing |
| Friend keeps a hoard from decaying with small receipts | a large balance never decays | only a minting receipt of a pair-day ≥ 64 MiB is activity (§6.2, §6.5). One pair-day can be settled on for 7 more days, +1 MiB each a new activity: 64 MiB + 1 MiB per day of the pair limit keep a hoard for up to 7 days plus a grace period |

## 9. What others learn

**The ledger is public and stays so.** Per pair of credit addresses: how much one downloaded from
the other, on which day, what was paid (for files, hoster fetches and service calls,
[`service.md`](service.md) §9). No file, no host address, no node ID.

**A credit address is not secret from peers**: a node tells it to every peer with `CREDIT` opening a file
stream to it. Whoever does that with many nodes maps node IDs and host addresses to credit
addresses, exposing each node's whole trade history on the ledger. The price of a public ledger.

- A client MAY have the extension **on by default**, without a switch for either side. It MUST tell the user
  the above in its credit settings, and MUST NOT pay without the user's choice (per file, or a setting).
- A hiding node MUST NOT send its node's credit address in a session through an anonymous path
  ([`hops.md`](hops.md)); §9.1 says what it may use there. A non-hiding node answers in such a
  session as on any connection.
- A new credit address breaks the link to the past, starts immature.
- Random settle time within 48 h hides single transfers from block order; only for receipts
  without a payment. The faster paces of §6.2 and a settle the user asks for hide less; the 30 min
  minimum age and today's receipts waiting for the day's end keep a `settle` from following a
  transfer at once.
- **A hold is public at once**: who bids at whom, how much, when, before a byte moves; and a
  receipt with a payment is settled within hours (§6.2).
- A remote RPC node learns more than the ledger shows (§7.3).
- **A burn is public** (§6.7): ties credit address to address `to`, via the bridge to a C-Chain
  address, where an exchange may know a name. To avoid that link, burn to a new address and move
  nothing back to the credit address.

### 9.1 Through an anonymous path

A hiding node acts under its anonymous key ([`hops.md`](hops.md) §1). It MAY use credits there,
with a credit address of its own:

- Under its anonymous key it sets `CREDIT` whenever its implementation has the extension, like
  every hidden node of it ([`hops.md`](hops.md) §3.3). Credit use shows on the file stream only:
  without an anonymous credit address it sends/answers no `credit` field.
- The **anonymous credit address** belongs to the anonymous key. It MUST NOT be used outside a
  path, and the node's other credit address MUST NOT be used inside one.
- Replaced when the anonymous key is, not more often (see the table).
- Its times follow [`hops.md`](hops.md) §1 **Clock**: receipt `day` and the midnight of §3.1 by its
  reading; `holdFor` `nonce` and `deadline` as any credit key's (§6.5).
- **No transfer between the two addresses,** either direction, via no third address the node
  controls; the ledger shows every transfer for good. A client MUST NOT make one on its own and
  MUST warn a user who does.
- **No direct RPC.** Transactions via `CreditRelay` (§4.3) to a session peer. Reads from a ledger
  node on the same machine, via a proxy the user set up for that, or not at all. A node that cannot read sells no priority and does not bid: a bid needs the balance of
  §5.4. It can still sign and earn. Checks a `settle` by a second relay: 48 h after the first relay's
  answer, same receipts, own request, to another. Only a relay answering with `tx` is checked;
  `Error{BUSY}` is no claim. `Error{BUSY}` with `retry_after` at the second relay = they are settled, or below
  threshold (§4.3). If the second sends them, the first did not: the node sends the first no receipts
  again; a hold still goes to its `payee` (§4.3).
- **It bids with a signed hold** (`holdFor`, §6.5), sent by `CreditRelay` to the uploader bid at,
  renewed the same way; the signature needs no read. Ledger pays nothing for a hold; uploader
  sends it for its share of the turn (§4.3).
- Reward gas coin and the gas grant (§6.6) sent to this address stay unused (the grant still
  takes a daily slot): the address sends no own transaction; the
  relay's part of the reward pays the relay. Gas coin MUST NOT be
  sent to it from the other address.
- **No burn** (§6.7): a burn is its own transaction; `CreditRelay` carries none. A stake token
  claimed for the anonymous address would be a public link like a transfer: no address the node
  controls names it as `to` of a burn, and the node calls no `claimStake` for it. ED3K reaching it anyway stays unused, like gas coin.
  A node claims the ids of its own burns, `to` known from their `StakeBurned` log; another id (one
  the user typed) only after reading `stakeClaims(id)`, and not when `to` is the anonymous address.

**A temporary address** is what a hidden node starts with; the rules keeping credits honest
limit it:

| | With a new address |
|---|---|
| Signing receipts | works, mints nothing: address immature. Uploaders earn nothing from it |
| Earning | works at once, if the downloaders are mature |
| Bidding | only with what was earned under this address; hold goes out signed, via a relay (§4.3) |
| Becoming mature | 30 days and 1 GiB to three mature issuers (§6.3), as for anyone |
| One address per session | nothing to spend; earnings stranded: moving them out is a transfer, a transfer is a public link |

So the unit that works is **one address per anonymous key**, kept as long as that key: a
pseudonym with a public history, not a temporary identity.

**What it gives away.** Ledger shows which credit addresses the pseudonym traded with, how much,
which day; non-hiding peers can be mapped to hosts (§9). So an observer learns which hosts a hidden node
exchanged data with, not who it is nor which files; adds to what long observation shows anyway
([`hops.md`](hops.md) §6). A node for which that is too much leaves
credits off under its anonymous key.

## 10. Risks that are not technical

- **Credits have a price.** A credit buys ED3K at the rate of §6.7, and ED3K trades on exchanges. So
  uploading earns something priced, and farming receipts pays. Decay and transfer burn make a
  credit poor to hold; they do not stop it being burned for a token that keeps its value.
- **The operators set the price of conversion** (§6.7): two thirds decide how much ED3K a credit
  buys. They also run chain and bridge.
- Whether credits and ED3K are crypto-assets under a country's law, what payment in them means for
  uploading users, and what setting the rate and running the bridge means for operators **was
  not checked by a lawyer**. An implementation MAY say so where the feature is switched
  on.
- The chain's native coin is transferable like any EVM chain's; no use but gas at 1 wei. While sold for ED3K (§6.9) it has a price.

## 11. Cost

| | Cost |
|---|---|
| Receipt on the wire | about 80 bytes per 4 MiB, 0.002 % |
| Signing, verifying | one secp256k1 operation per tranche and side |
| RPC reads of an uploader | two calls per bidder per 10 min |
| RPC reads of a node's own account | `balanceOf`, `accountOf`, coin, `settled()` of own payments not seen settled (≤ 32): per 10 min; per 1 min *(initial)* at most while the user looks at the balance |
| Transactions of an uploader | one `settle` per 48 h with that period's receipts; one more for receipts with a payment, before their hold runs out; a `holdFor` per signed hold it relays |
| Transactions of a bidder | one `hold` per uploader bid at, every 3 h while bidding; none if its holds are relayed |
| Ledger state | one entry per settled (issuer, holder, day), one per (issuer, week) and one per (issuer, holder, week) that minted, one per (payer, payee) that placed a hold and one per (payer, payee) that used `holdFor`, kept for good; one per burn until claimed; one per license `serial` activated and one grant counter per issuer that caused a grant, kept for good |

Gas **measured** 2026-11-29 (first 2026-10-18; receipts that mint count as activity, §6.2):
solc 0.8.37, optimizer on (200 runs), EVM cancun, one transaction
per call, receipt `gasUsed` (21,000 and calldata included, after refunds), with
[`tests/contracts/gas/measure.py`](../tests/contracts/gas/measure.py). Native minter was a stub,
so on a real chain a reward-paying call adds the minter's own cost: about 30,000 per
`mintNativeCoin`, two per reward unless caller is the holder. Where the precompile refuses
(ledger not allowed to mint), each such call burns its 60,000 gas cap. Gas grant off and
bootstrap over in the rows below; each grant adds about 27,900 plus one `mintNativeCoin`. Chain size after a year
**not measured**.

| Call | Gas |
|---|---|
| `settle`, first receipt of a pair and day, two new accounts | 273,000 |
| `settle`, first receipt of a pair and day, accounts and weeks known | 127,800 |
| `settle`, first of a pair and week / of a pair and issuer week | 144,900 / 162,000 |
| `settle`, later receipt of the same pair and day (no reward) | 100,000 |
| `settle`, each further later receipt in the same call: same pair and day / another holder | 31,900 / 55,100 |
| `settle`, each further first receipt of a pair and day in the same call, another holder (with its reward) | 80,700 |
| `settle`, later receipt that takes / that also uses a hold up | 84,100 / 90,600 |
| `hold`, first for a payee / for a further payee | 75,900 / 58,800 |
| `hold`, renewal; one that writes back a step of decay | 38,600–41,700; 54,600 |
| `holdFor`, first for (payer, payee) / later | 105,600 / 48,800 |
| `release` / `sweep` | 29,800 / 28,300 |
| `transfer` to an account / to a new address | 57,500 / 94,500 |
| `transfer`, decay written back on one side / both | 67,700 / 75,400 |
| `transferFrom`, finite / unlimited allowance | 63,500 / 60,300 |
| `poke` | 32,100–46,800 |
| `activateLicense` (paid by the selling site, §6.8) | not measured |
| `setConvCap`, `setLicensedParams`, `setGasGrant`, `setLicenseSigner`, `revokeLicense`, `clearRevoke`, through the operator contract | not measured |

Stake token (§6.7), measured the same way 2026-10-27 (Foundry 1.8.6):

| Call | Gas |
|---|---|
| `burnForStake` (with the conversion cap, 2026-11-28) | 105,300 |
| `claimStake`, first ED3K of the address / to a holder of ED3K | 73,800 / 39,600 |
| `setStakeParams`, through the operator contract (bound check, 2026-11-28) | 34,100 |
| ED3K `transfer` to a new address / to a holder | 51,200 / 34,100 |

No hold call earns a reward (§6.6). A bidder pays holds with coin earned settling receipts as
holder; a never-uploading node has none and has the uploader send its holds (§4.3), paying gas
from what it earns from the turn.

**What the reward covers.** Measured 2026-11-30 on a local L1 (Subnet-EVM, minter included, 1 wei), `gasReward` 150,000, holder
settling for itself:

| Receipt | Gas | Coin after it |
|---|---|---|
| minting, known accounts, first contact of the pair (batch of 19) | 139,800 | +10,200 |
| minting, pair seen before, another day (batch of 19) | 101,300 | +48,700 |
| the same, alone in its call | 146,300 | +3,700 |
| minting, issuer new on the chain (batch of 20; issuer gets its grant) | 241,300 | −91,300 |
| minting and paying, first of the day (batch of 10) | 125,300 | +24,700 |
| paying, later that day: batch of 10 / alone | 74,600 / 113,200 | all of it |
| `hold`, raised | 41,800 | all of it |

A heavy uploader thus lives on its receipts. Not covered: many payments of one pair and day, and holds. A node that only buys
runs out of coin (grant: about 95 raised holds) and goes by relay (§4.3); larger holds (§5.2) need fewer of both. A relay of one
known pair's receipt gets 90,000 for 101,300 to 146,300: relays lose a little (§13).

## 12. Alternatives considered

Choice of chain, key, gas and transfers: [`docs/credit-ledger.md`](../docs/credit-ledger.md). On
the wire:

| Alternative | Pro | Con |
|---|---|---|
| **One receipt for delivery and payment** (chosen) | one signature, one state per pair; uploader cannot take the mint and leave out the burn | a payment is only settled with a receipt |
| Two objects, receipt and payment voucher | each settleable alone | uploader gains nothing settling a payment, so a modified one never does |
| All of a payment to the uploader | selling priority earns credits | upload capacity sold, not shared; uploader gains from every false bid |
| All of a payment burned | uploader gains nothing from a false bid | no reason to settle a payment whose receipt mints nothing |
| **A share of a payment to the uploader** (chosen; 10 % until 2026-11-29, then 50 %, set by the operators) | a reason to settle and to sell | a gain from false bids ([`docs/credit-ledger.md`](../docs/credit-ledger.md) §9) |
| Bid after seeing `clearing` | user sees the price first | second round on a stream the uploader may have closed (`Protocol.md` §12.5); with a second-price rule changes nothing |
| A running turn is never ended | no half-sent tranche, no paid-ahead loss | best bidder waits up to 1 h for a slot it outbid |
| A bid ends priority turns only | a running normal-queue turn is safe | a bid waits up to 1 h while the lane has room |
| **A bid ends any turn with more than 60 s left** (chosen) | a bid acts within a minute | a downloader without credits can lose its turn after a long wait; an ended bidder can lose a paid-ahead tranche |
| Credit key signed by the node key | third parties can check the tie | nobody needs to: session is authenticated; and the tie would be a public proof |
| Relay over HTTPS to operators | no message type | a second service and its addresses; operators become a gate |

On the bounds against keys signing for each other (§6.3):

| Alternative | Pro | Con |
|---|---|---|
| **A limit per issuer and holder** (chosen, 10 GiB per 7 days) | a key cannot give its week to one friend; receipts must spread | a real download above the limit from one uploader mints only the limit; one more stored value per pair and week |
| Sponsoring cap: an issuer counts towards the maturity of at most 3 new accounts per 30 days | a colluding group at most doubles per month | the honest network cannot grow faster either; one more counter per account |
| Lower weekly limit, dearer maturity (25 GiB; 4 GiB from 5 issuers) | each colluding key worth less, costs more, no new mechanism | heavy downloaders mint less for their uploaders; newcomers mature slower |
| Weekly limit following what the issuer itself earned | a group uploading to nobody outside mints a fifth | uploader earns less from pure downloaders; most complex in the contract |

On the stake token (§6.7):

| Alternative | Pro | Con |
|---|---|---|
| **Rate and delay fixed at the burn** (chosen) | burner knows what it gets | operators cannot cut a waiting claim when they find farming |
| Rate read at the claim | operators can react during the delay | burner does not know what it gets |
| **Set by the operator contract** (chosen) | no new key; same vote that admits validators | two thirds of operators set the price of conversion |
| Fixed at deployment | nobody can change them | a wrong rate stays for good; contract not replaceable without a new ledger |
| An admin key | simplest | a project key after genesis over rules, which [`docs/credit-ledger.md`](../docs/credit-ledger.md) §3 avoids; the license signer (§6.8) only signs licenses |
| **Bridge to the C-Chain** (chosen) | existing exchanges and liquidity | a bridge to deploy and trust |
| An exchange on the L1, deployed by the operators | no bridge | liquidity apart from every other market; operators run it |

## 13. Open points

- **A group of colluding keys grows without a bound.** Three mature keys can sign the 1 GiB
  contribution for any number of new keys, each minting up to 100 GiB a week after 30 days. Pair
  limit slows (a new key needs 10 GiB a week from each of 10 others to use its week), does not
  stop it. A sponsoring cap (§12) would; not taken. Licenses (§6.8) make it cheaper: a licensed
  key matures 15 days after activation and 512 MiB from 2 mature issuers *(initial; floors 7 days,
  256 MiB from 2)*, then counts as mature issuer for the next keys; the price is a license per
  key.
- **Every number of §6.3** needs simulation against a Sybil model: age, contribution, weekly
  limit, pair limit. So does the gas reward of §6.6, which must not pay for filling blocks.
- **End of the bootstrap period** (§6.3): who is mature then, and whether free addresses farmed in it, not
  simulated. No further rule guards it.
- **`overdrawn` for good** is harsh for a client bug. A way back, at a price, not designed.
- **An expired hold still shields its amount** from payments to other holders until swept
  (§6.5). Anyone can sweep it, the holder awaiting payment first of all.
- **Coin of a node that only buys**: payments after the first of a pair and day and holds cost coin and earn none (§11). A refund of
  the gas used instead of a fixed reward would cover them and leave nothing to farm; not taken.
- **Free coin off**: the reward pays relays (§4.3); without it nobody has a reason to relay a settlement. The rate of §6.9 and when to
  turn the reward off: not simulated.
- **Relays lose coin**: 60 % of the reward is below what a receipt costs (§11).
- **A hold earns no reward,** so a coinless bidder depends on the uploader to send its holds,
  and an uploader pays gas for bids that never win.
- **Registration is free.** A receipt with `kib = 0`, valid signature, day in the window registers
  both addresses (§6.1) before minting or taking anything, so the 30 days of §6.3 can be pre-aged
  for any number of addresses for one `settle`; contribution and the three issuers are the only
  price. Licensed age runs from activation, so pre-aging does not help there (§6.8).
- **State growth.** Settled entries are never deleted. Whether entries older than 7 days can be
  dropped by a later call is open.
- **The validator manager** contract is named, not specified; the operator vote is
  [`contracts/Operators.sol`](../contracts/Operators.sol), rules in §7.2. More than a third of operators lost = no vote passes; no recovery defined. Ledger has tests
  ([`tests/contracts`](../tests/contracts/README.md)), no external audit.
- **Two thirds for bidders, and bid-endable turns,** leave a node without credits one slot in
  three at a selling uploader, and no certainty of finishing a turn. Whether the network stays
  usable for newcomers at that share was not modelled.
- **RPC endpoints** are found only via configuration. An operator-run index node
  (`Protocol.md` §11) could name one.
- **Checking a remote node** without trusting it, via validators' signatures, not looked at.
- **eD2K transfers** earn nothing: eD2K has no receipt.
- **Staking ED3K** not specified (§6.7): who may stake, for what (validator seats, §7.2), relation
  to the operator vote. May come later as its own contract.
- **The bridge** (ICTT home contract on the L1, remote token on the C-Chain) is named, not
  specified, nor who deploys it and pays its relayers.
- **Credits have a price now** (§10). Every §6.3 number guards a traded token, and the unbounded
  growth of colluding keys (above) is paid. Simulation more urgent.
- **The rate.** How operators set it, from what data, how often: not designed. 1:1 and 30 days
  are initial.
- **Permissionless operators.** An Avalanche L1 can let anyone stake for a validator seat
  (proof-of-stake validator manager), e.g. with ED3K. Then the operator vote over the values of
  §6.7 and §6.8 needs another form. Not taken.
- **A license is an identity.** Payment at the site ties a person to a credit address; the site
  learns it, the chain shows the license. A license holder SHOULD use a credit address apart from
  any hidden session (§9.1).
- **License signer is a hot key.** Leak = licenses for anyone until the vote replaces it;
  licenses then activated stay until revoked one by one. Bound: `licenseDaily` *(initial
  1,000)* new licensed addresses a day, each mature only after the licensed floors (7 days after
  activation, 256 MiB from 2 mature issuers), then minting up to the weekly limit (100 GiB) like any mature
  key, burnable for ED3K. Not bounded: the sum over the days until the vote.
- **Conversion cap per address** is a price for a splitter, not a bound (§6.7).
- **Gas grant** per new address (§6.6) is bounded per day and per mature issuer, not per
  person: a group of mature keys takes up to `gasGrantPerSource` each a day. An address paid
  only by transfers gets no grant; it needs a relay (§4.3) or a first mint.
- **Activity at 64 MiB per pair-day** *(initial)*: a holder uploading less than 64 MiB to each
  downloader per day decays though it uploads; whether that hurts small uploaders not modelled. A
  colluding mature key can still keep a hoard alive: 64 MiB + 1 MiB a day of its pair limit for up
  to 7 days plus a grace period (§8). Counting a pair-day only once: not taken.
