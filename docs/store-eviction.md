# Suggestion: evicting Kad records when a node is full

**Status:** suggestion (2026-11-29), applied to the spec in part: step 2 of §4 (records out of zone)
implemented 2026-12-18 in one client as local policy (§9), allowed in `Protocol.md` §10.7, §10.8 (2026-12-22); step 3 of §2 in `Protocol.md` §10.4
(2026-12-21); §5 and §9 allowed there as a MAY, §10.8, §5 without numbers (2026-12-22); the rest deferred, for later, if the
network doesn't grow fast enough to spread the load.
**Relates to:** [`Protocol.md`](../Protocol.md) §10.3, §10.4, §10.8, §11; [`extensions/ip-diversity.md`](../extensions/ip-diversity.md); [`extensions/keyword-load.md`](../extensions/keyword-load.md). § = `Protocol.md` unless named.

## 1. Problem

Full node answers `BUSY` to new records until old ones expire. `KEYWORD` lives 7 days, so a router
that fills within hours stays mostly full.

Observed at one router in a network of a few hundred users: tens of thousands of records within
its first hour, growing ~1 MB/min, against a local cap of 128 MiB.

- Linear extrapolation: full within hours. Not measured: the sample is minutes, growth flattens
  once renewals replace held records. Steady-state size is unknown.
- Other routers answered `BUSY` to the same source targets every round. Full stores are the
  likely cause, not confirmed: `BUSY` also means "over request rate" and doesn't say which.

More routers → fewer targets per router: growth relieves this by itself. Hence deferred.

## 2. Cheaper first

In this order, before any eviction:

1. Measure records by kind, target and site, over 24 h+. One heavy site → §5 alone may do.
2. Raise the cap, or scale it with free RAM. Local policy, no spec change.
3. Publisher waits longer after repeated `BUSY` (e.g. 10 min doubling to 4 h while ≥ 1 node stored; 10 min otherwise).
4. Bound records per host and site over all targets at routers (§5).

## 3. What not to do: evict when the new record is closer

"Closer" = target nearer the node's routing ID. Looks natural, opens an attack:

- **Targets are free to grind.** Any content gives a `SOURCE` target, any word a `KEYWORD`
  target. Matching k leading bits costs ~2^k hashes. Routing IDs are public.
- **Filling becomes erasing.** Today a flood blocks new records, held ones stay to expiry. With
  this rule the same flood deletes honest ones.
- **Limits don't stop it.** Most are per target. Bounds over all targets exist at a router only
  for some kinds (`HEAD`/`HIDDEN`, `GATE`, `NAME`, `MAIL`, `PROXY`, `SVC`); for all kinds only at an index node
  (§11). Keys are free.
- **Correlated loss.** Neighbours share most targets and rank them alike, so a record tends to
  go from the whole closest set at once. Redundancy doesn't help.
- **Churn.** Two publishers can evict each other in turn.

Distance alone must never decide.

## 4. Suggested rule

Only when the node has no room at all, in order:

1. **Admission.** Apply every existing limit (over one → `REJECTED`), then the bound of §5 (over it → `DECLINED`, §10.8).
   Nothing evicted in either case.
2. **Records out of zone.** Evict records whose target the node is no longer responsible for
   (§10.3), in every family it has a routing ID in. Not at an index node: responsible for all.
   Publishers' lookups reach closer nodes by then.
3. **Heaviest site.** Else evict from the site holding most bytes, only if the new record's site
   would still hold clearly less after it (e.g. half *(initial)*). A flooder then evicts itself,
   equals can't evict each other.
4. Else `BUSY`, as now.

Within a step, the order is random under a secret of the node, so neighbours don't drop the same
records.

Guards:

- Not within 1 h *(initial)* of being stored or renewed, so `STORED` keeps some meaning.
- Never `HEAD`, `HIDDEN`, `PART`, `NAME`, `MAIL`: long-lived or not simply re-stored.
- At most 1 % *(initial)* of the store per minute. Beyond → `BUSY`.
- Contacts learned in the last 24 h *(initial)* don't count for step 2: else an attacker adds
  routers next to a target to move it out of zone. Routing ID and diversity limits bound that,
  don't price it ([`key-puzzle.md`](../extensions/key-puzzle.md) would).

Limits of it:

- **Small network:** few routers, wide zones, so step 2 frees little exactly when this would be
  wanted. §5 and step 3 do the work.
- **Many sites:** an attacker with many /24 or /48 looks like many honest publishers. Step 3 only
  raises the price.
- **Carrier NAT:** many honest users share a site. Step 3 needs the "clearly less" margin, §5 a generous bound.
- **Relayed `Store` (`signer`):** counts at the sending node's site, as in §10.8.

## 5. Bound over all targets at routers

Index nodes MUST bound records per host and site over all targets (§11); numbers are local.
A router sees a fraction of all targets, so needs a lower one.

- Fixed bound suits no network size. Better: a share of the store, e.g. 1/16 per host, 1/8 per
  site *(initial)*, enforced only above half full *(initial)*.
- Useful without any eviction: one site can no longer fill a node.
- Cost: in a small network a large honest publisher reaches the share first.

## 6. Spec changes it would need

Wire unchanged: no new field, result code or capability.

| Where | Change |
|---|---|
| §10.3 `BUSY` | may follow a failed eviction; meaning unchanged |
| §10.8 storing node | when a node MAY evict, order and guards of §4 (out of zone: MAY since 2026-12-22) |
| §10.8 `STORED` | accepted, not a promise to hold until `expires` |
| §10.4 Deadline | reasoning "renewed before its 5 h end" holds only if not evicted |
| §10.8 | bound over all targets at routers (§5): MAY since 2026-12-22, here SHOULD or MUST |
| `keyword-load.md` "No early deletion" | conflicts for `KEYWORD`: make an exception for a full node, or leave `KEYWORD` out (then little is freed) |

Early removal isn't new: §10.8 rules 1–3 replace kept keyword records. New is removal of a record
for an unrelated target.

Publisher learns nothing of it. `SOURCE` returns at the next 4 h store, `KEYWORD` only at its
next republish, so up to ~7 days. Mixed networks work: old nodes keep answering `BUSY`.

## 7. Questions to settle

1. Is `KEYWORD` in? Which kind holds most bytes is unmeasured, likely `KEYWORD` by its 7 days.
2. Shorter `KEYWORD` lifetime instead? Less held, more publish traffic.
3. Should `BUSY` tell "no room" from "over rate"? Publisher could wait longer for the former.

## 8. When to pick it up

All of: routers stay full after §2; router count doesn't grow with files; records get
measurably fewer than 4 `STORED`. Re-measure first.

Tests then: one-site flood evicts only itself; ground targets evict no honest record; two equal
publishers don't evict each other; neighbours pick different victims; protected kinds and fresh
records stay; counters (bytes, host/site counts, expiry index) right after eviction.

## 9. Out-of-zone eviction as local policy

A routing ID moves with the address (§6.3). After a change most held targets lie outside the
zone; a node not responsible for a target ignores its searches (§10.3), so those records are
dead weight until expiry. Evicting them changes nothing a peer can see. `Protocol.md` §10.8 allows
it (2026-12-22).

One client does, when a `Store` arrives at a full node (never on a timer):

- Far = XOR distance to every own routing ID (one per family) above 16 × the zone radius
  *(initial)*. Radius = distance from the routing ID to its K-th closest contact. Relative to
  the zone, not a fixed bit count: in a small network (wide zones) nothing is far.
- **And not responsible** (§10.3) in any family with an own routing ID: ≥ K counted contacts closer
  to the target than the own routing ID there. Distance alone doesn't say so: with fewer than K
  contacts in the target's bucket the node still answers `responsible`, however far the target
  (simulated: up to ~4 % of far targets with buckets of 4, none with full ones).
- A family with an own routing ID but fewer than K counted contacts: zone unknown, nothing
  evicted. Contacts count after 1 h in the table *(initial)*, so new routers next to the own ID
  can't move targets out of zone at once (weaker than §4's 24 h, which would switch eviction off for
  a day after each start; the 16× margin carries the rest).
- Furthest targets first, at most 256 records per `Store` *(initial)*; 60 s pause after a scan
  that found fewer. Never `HEAD`, `HIDDEN`, `PART`, `NAME`, `MAIL`; never at an index node.
- No quota hold of §10.8 for evicted records: their publishers caused nothing.

Not covered: in-zone floods (§4 steps 1 and 3, §5) still end in `BUSY`.
