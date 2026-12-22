# Extension: chat (`chat`)

**Status:** draft 0.2 (2026-10-11; 2026-12-01: edits and retractions, §2; 2026-12-22: one live, one by mail, §2). Optional in wire version 1.
**Extends:** [`Protocol.md`](../Protocol.md) §13.1. § = that document.
**Capability:** bit 4, `CHAT`. Message types 16 and 18. Offline delivery by [`mail.md`](mail.md) §3.1.

`CHAT` = node accepts text messages from other nodes. A message goes to one node; rooms with many
members, and reaching one of them alone: [`room.md`](room.md) §2.7.

## 1. Messages

```protobuf
message Chat {
  string text = 1;            // at most 4,096 bytes in UTF-8
  fixed64 id = 2;             // random per message, the same again when it is repeated: a replay id, not a request id (§5.2)
  string subject = 3;         // optional, at most 64 B: thread the message belongs to, e.g. a market order id in lower-case hex (market.md §4.2)
  fixed64 edits = 4;          // `id` of my earlier message to you this one changes; 0 = none
  bool   retract = 5;         // with `edits`: that message is taken back
}

message ChatAck { }
```

## 2. Rules

- `Chat` is a request/answer exchange (§5.2), one message each; receiver answers `ChatAck` once
  it has taken the message.
- Sent only to a peer whose `Hello` set `CHAT`; a node without it answers `Error{UNSUPPORTED}`.
- Sender = node ID of the connection (T1); a message cannot be attributed to another node.
- `id` MUST be non-zero (`id = 0` → `Error{MALFORMED}`). `text` MUST be 1 to 4,096 bytes of UTF-8.
  Empty or longer → `Error{MALFORMED}`; sender splits longer text into several messages.
- Whom to accept messages from is local policy. Refused message → `Error{DENIED}`, or `ChatAck`
  if the node does not want to reveal that the sender is blocked.
- No captchas: the sender is an authenticated key the receiver can block, and the connection
  budget of §4.6 limits how fast a node can open connections to send.
- Delivery needs a connection to the receiver. Offline receiver: the message MAY go by mail
  ([`mail.md`](mail.md) §3.1), same `id`. Finding a known peer after its address changed:
  [`friend.md`](friend.md).
- `subject` above 64 bytes → `Error{MALFORMED}`. Client groups messages by (peer, `subject`);
  empty = the plain conversation.
- **Rate limit.** A receiver MAY limit messages taken from one sender, counted per node ID and
  per host address (IPv4 /32, IPv6 /64). Over the limit → `Error{BUSY}` with `retry_after` in
  seconds. Limit is local policy; 20 messages per minute is reasonable. A sender getting
  `BUSY` waits that long before sending again, with the same `id`.
- **Edit and retract.** A `Chat` with `edits` is sent, checked, acknowledged and remembered as any. It counts
  when receiver still holds the message `edits` names, from the same sender, with the same `subject` and no `edits`
  itself, and within the edit window: for live messages, taken at most 15 min (with `retract`: 1 h)
  *(initial)* before by the receiver's clock; when both target and edit arrived by mail
  ([`mail.md`](mail.md) §2), `0 ≤ edit.sent − target.sent ≤ 15 min` (with `retract`: `1 h`)
  *(initial)* using their validated `MailHead.sent` timestamps (preventing mail's 1 h store spread
  and 30 min fetch interval from breaking edits while `mail.md` §2 bounds `sent`); one of the two live, the other by mail:
  the receiver's clock, as for live messages. Else shown as
  any message: a text to be held is not hidden by a false `edits`. Taken before its target: shown,
  then counts once target is taken. Of several, the last taken counts, of those fetched by mail
  together the latest `MailHead.sent` (tie → lower `Chat.id`; a sender hiding its clock signs each
  `sent` later than its last, [`hops.md`](hops.md) §1 **Clock**, so its own edits don't tie); a retraction is final. `text` as in
  [`room.md`](room.md) §2.8: the whole new text in one message, or a fixed line such as "Message
  deleted". Hides, doesn't erase.
- Sender sends an edit only after target's `ChatAck`, or both by mail, and gives up resending an edit once it
  made a newer one of the same target: else an older one could be the last taken.
- `edits` = own `id`, and `retract` without `edits`, are ignored. Receiver MAY refuse edits by local policy: shows them as any message.
- Check order: `UNSUPPORTED`, `MALFORMED` (`id == 0`, size of `text`, `subject`), a repeated
  `(sender, id)`, rate limit (`BUSY`, run before silent-`ChatAck` policy so a blocked sender cannot
  probe > 20 msg/min to distinguish silent `ChatAck` from normal acceptance), then policy (`DENIED`
  or silent `ChatAck`).
- Every `Error{BUSY}` here carries a `retry_after` of at least 1 s, whole seconds
  rounded up.

**Delivery**

- Transport delivers reliably within a connection (T4): with QUIC a sent message either arrives
  or the connection fails. It cannot tell the sender whether the connection failed before or
  after arrival, nor whether the receiving node took it. `ChatAck` answers both, on any binding.
- `ChatAck` = receiving node has the message, not that a person has read it.
- A sender getting no answer because the connection was lost MAY resend with the same `id`, at
  most 3 *(initial)* times and only within 10 min of the first unanswered send: after that the
  receiver may have forgotten the `id`. A send answered `BUSY` does not count; it was not taken.
  Receiver answers `ChatAck` to a repeated (sender, `id`) and shows the message once. It
  remembers a sender's `id`s for at least 10 min *(initial)*, at most 1,024 *(initial)* of
  them, oldest forgotten first. Only `id`s of taken messages are remembered: one answered `BUSY`
  or `DENIED` is not, so the retry with the same `id` is shown when taken. A sender with 1,024
  remembered `id`s younger than 10 min → `Error{BUSY}` with `retry_after` = time until the
  oldest is 10 min old; message not taken.
- A receiver remembers `id`s of at most 256 *(initial)* non-friend senders (separately from
  [`market.md`](market.md) order senders, so stranger chat cannot starve market orders). Each
  remembered `id` expires 10 min after it was taken. Of the 256, at most 16 *(initial)* per host
  address and 32 *(initial)* per site ([`ip-diversity.md`](ip-diversity.md) §1); over either →
  `Error{BUSY}` with `retry_after`. An entry is safe from eviction for 10 min from its creation;
  later messages don't extend that. All 256 full: a new stranger evicts the oldest entry past its
  10 min; none past it → `Error{BUSY}` with `retry_after`. A friend ([`friend.md`](friend.md)
  §1) counts in none of these caps: its entry is beyond the 256, so strangers can't lock it out. A
  sender counts at the host address and site of the message that made its entry, until the entry is
  gone.

## 3. Open points

- Blocking a key does not stop a sender who makes a new one; the address budget of §4.6 limits
  that.
