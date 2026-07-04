# Matching Engine — Project Plan

A low-latency **limit order matching engine** (exchange core) in C++23. It accepts
order flow (new / cancel / modify), maintains a **price–time priority** book per
instrument, matches crossing orders, generates fills and execution reports, and
publishes a public **market-data feed** in the exact binary format consumed by the
sibling [`market-data-feed`](../market-data-feed) project.

Together the two projects model **both sides of an exchange**:

```
   order flow          ┌────────────────────┐   market-data feed (ADD/CXL/MOD/TRD)
  ───────────────────▶ │   MATCHING ENGINE  │ ─────────────────────────────────────┐
  (new/cancel/modify)  │  (this project)    │                                       │
                       └─────────┬──────────┘                                       ▼
                                 │ execution reports                       ┌──────────────────┐
                                 ▼ (acks/fills/rejects)                    │   FEED HANDLER   │
                          order submitters                                 │ (market-data-feed)│
                                                                           └────────┬─────────┘
                                                                                    │ reconstructed book
                                                                                    ▼
                                                                       cross-check vs engine's book
```

---

## 1. Goals

- Build the **canonical HFT/quant interview data structure**: a price–time priority
  limit order book with matching. This is the single most-asked-about component at
  trading firms.
- Demonstrate skills the feed handler does **not** already show:
  - **Order-level** book (FIFO queues per price level) rather than aggregated price levels.
  - A real **matching algorithm** with multiple order types and partial fills.
  - **Multi-producer** lock-free ingress (MPSC), vs the SPSC ring in the feed handler.
  - **Determinism / reproducibility** — a hard requirement for real exchanges.
- Keep the same performance-engineering rigor as the feed handler: no-alloc hot path,
  RDTSC latency measurement (p50/p99/p999), `perf`/flamegraph profiling, ASan/TSan clean.
- Produce a working **closed-loop demo**: pipe this engine's market-data output into
  the existing feed handler and prove the reconstructed book matches.

## 2. Scope & phasing

**Phase 1 (this plan, M1–M8):** the matching core + a working tie-in over a **file /
pipe**. Order entry is via in-process API + file replay. This proves the matching logic
and the closed-loop cross-check without network complexity.

**Phase 2 (§12 — the real transport):** evolve the engine↔feed-handler link into
**UDP multicast + kernel bypass (AF_XDP)** — which is how real exchanges actually
publish market data. This is not a separate project; it is the *communication
substrate* shared by both repos (multicast publisher + recovery server here; kernel-
bypass RX + gap recovery in the feed handler). Deferred until the matching core is
solid — see §12 for the staged rollout and why it's phased.

**Non-goals (both phases):** persistence / crash recovery of the book, risk checks,
fees, auctions, a real clearing model, or a GUI. This is a library plus a couple of
driver executables.

## 3. Why it's resume-worthy

| Signal | How this project shows it |
|--------|---------------------------|
| Core trading knowledge | Price–time priority matching, order types, partial fills |
| Advanced data structures | Intrusive FIFO queues + O(1) best-price access + order-id index |
| Low-latency C++ | No-alloc hot path, object pools, cache-aware layout |
| Concurrency (new vs feed handler) | Lock-free **MPSC** ingress into a single matching thread |
| Determinism | Reproducible sequenced replay; identical output for identical input |
| Measurement rigor | order→ack and order→trade latency percentiles, throughput, `perf` |
| Systems thinking | End-to-end integration with a separate consumer (the feed handler) |

---

## 4. Core concepts

**Price–time priority (FIFO).** Resting orders rest at price levels. An incoming
aggressive order matches the best-priced opposite level first; within a level, the
**oldest** resting order fills first. This is why the level cannot be a single
aggregate quantity (as in the feed handler) — it needs an ordered queue of individual
orders.

**Matching.** An incoming order that crosses the spread (buy ≥ best ask, or sell ≤
best bid) is filled against resting orders, generating a **trade** per match, until it
is exhausted or no longer crosses. Any remainder either rests (limit) or is
cancelled (IOC / market with no liquidity).

**Order types (M3):**
- **Limit** — rest at a price; match up to that price.
- **Market** — match at any price until filled or book empty.
- **IOC** (immediate-or-cancel) — match what it can now, cancel the rest.
- **FOK** (fill-or-kill) — fill entirely immediately or cancel entirely.
- (Stretch) **Post-only**, **self-trade prevention**.

---

## 5. Data structures & design decisions

| Concern | Choice | Rationale |
|--------|--------|-----------|
| Order storage | Pre-allocated **object pool** of `Order` nodes, intrusive free list | No malloc/free on hot path; stable addresses for intrusive lists |
| Price level | **Intrusive doubly-linked FIFO** of `Order*` + cached total qty | O(1) insert-at-tail, O(1) cancel-anywhere, O(1) front match |
| Levels within a side | Array indexed by price offset (dense) **or** sorted structure for sparse books | Dense array = O(1) level access; start dense, revisit if range too wide |
| Best bid/ask | Cached top-of-book pointers, updated on mutation | O(1) top-of-book; avoids scanning |
| Order-id lookup (cancel/modify) | Open-addressing **flat hash map** `order_id → Order*` | Reuse the pattern already proven in the feed handler |
| Ingress (multi-submitter) | Lock-free **MPSC** ring buffer → single matching thread | New concurrency skill; mirrors real single-writer matching threads |
| Egress (market data) | Serialize book deltas to the feed handler's binary format | The integration point |
| Prices | Fixed-point `int64` (ticks), no floating point | Exact; matches feed handler convention |

**Threading model** (from M6): one **matching thread per instrument shard** (or a
single thread initially). Submitters are producers on the MPSC ingress ring; the
matching thread is the only mutator of a book (single-writer invariant). Market-data
egress goes out on an SPSC/broadcast channel to the publisher. This mirrors how real
exchanges keep matching deterministic and lock-free.

---

## 6. Milestones

Modeled on the feed handler's M1–M8 progression. Each milestone ends with a build that
runs and an acceptance check.

### M1 — Skeleton, types, build system
- CMake (C++23, `-O3 -march=native -DNDEBUG` release; ASan and TSan configs mirroring
  the feed handler). `scripts/` for build-release / build-asan / build-tsan.
- Core types: `Side`, fixed-point `Price`, `Order`, `OrderType`, ids, `enum` message types.
- Object pool for `Order` nodes with an intrusive free list.
- **Accept:** builds in all three configs; a smoke test allocates/frees pool nodes.

### M2 — Single-instrument order book (price–time priority)
- Intrusive FIFO price levels; add / cancel / modify (no matching yet — orders assumed
  non-crossing).
- Cached best bid/ask; order-id → `Order*` flat hash map for O(1) cancel/modify.
- **Accept:** golden test builds a known book; best bid/ask and level quantities correct;
  cancel-from-middle preserves FIFO order of the rest.

### M3 — Matching
- Cross detection; match loop in price–time priority; **partial fills**; trade generation.
- Order types: Limit, Market, IOC, FOK.
- Invariant: after any aggressive order, the book is **never crossed** (best bid < best ask).
- **Accept:** golden test of a scripted order sequence produces expected trades and
  resting book; quantity is conserved (Σfilled + Σresting + Σcancelled == Σsubmitted).

### M4 — Execution reports (private feed)
- Per-order lifecycle events: `ACK`, `FILL` (partial/complete), `CANCEL`, `REJECT`.
- Deterministic ordering of reports relative to trades.
- **Accept:** replaying a sequence yields a byte-identical execution-report log twice.

### M5 — Market-data publication + **feed-handler tie-in** (file/pipe)  ⭐
- This is the **Phase 1** transport. The link later evolves to UDP multicast + kernel
  bypass — see §12; the record format below stays identical across all transports.
- Translate internal book deltas into the feed handler's binary records
  (`add_order_msg`/`cancel_order_msg`/`modify_order_msg`/`trade_msg`, each prefixed
  by a 1-byte type — see `docs/market-data-format.md`, mirrored from the sibling repo).
- Emit to a file (later a pipe). Map internal instrument ids → the feed handler's
  `ticker[8]`.
- **Closed-loop check:** run `market-data-feed` against this output; assert its
  reconstructed top-of-book equals this engine's internal top-of-book at end of stream
  (and optionally at checkpoints).
- **Accept:** a scripted session drives the engine → market data → feed handler, and
  the two books agree. This is the flagship demo.

### M6 — Multi-instrument + concurrency + performance
- Scale to N instruments; shard matching across threads (single writer per shard).
- Lock-free **MPSC** ingress ring (multiple submitters → matching thread).
- Guarantee no-alloc hot path (verify with ASan / `strace` no `brk`/`mmap`).
- RDTSC latency instrumentation (reuse the feed handler's `timestamp_utils` approach):
  measure **order→ack** and **order→trade**; report p50/p95/p99/p999 + throughput.
- **Accept:** sustained matching throughput reported; p99 order→ack under target
  (see §8); TSan clean under concurrent submitters.

### M7 — Correctness, determinism, testing
- Golden-file tests; property/invariant tests (never-crossed, quantity conservation,
  FIFO fairness); deterministic replay (same input → same trades + reports + market data).
- **Accept:** full test suite green; ASan + TSan clean; two replays byte-identical.

### M8 — Benchmarking, profiling, docs
- `perf stat` (IPC, branch-miss, cache-miss), flamegraph; results write-up with charts.
- An **order-flow driver** to synthesize realistic load (mix of aggressive/passive,
  cancels, multiple instruments) for stress + benchmarking.
- README with numbers + the closed-loop demo script (`scripts/demo.sh`).
- **Accept:** README reports latency percentiles, throughput, and the closed-loop demo;
  `perf` output committed to `results/`.

---

## 7. Wire formats

**Market-data output (egress) — reused verbatim from the feed handler** so the two
interoperate. Stream of `[uint8 type][fixed-size struct]` records; little-endian;
fixed-point prices. Structs (from `market-data-feed/src/messages.h`):
`add_order_msg` (48B), `cancel_order_msg` (32B), `modify_order_msg` (40B),
`trade_msg` (40B). Documented in `docs/market-data-format.md`.

> Note: the sibling repo's `docs/message-format.md` (a leaner `instrument_id` variant)
> differs from its actual `messages.h` (`ticker[8]` variant). **The code is the source
> of truth** for interop — match `messages.h`. Flag this discrepancy to reconcile later.

**Order-entry input (ingress) — this project's own format** (`docs/order-entry-format.md`):
`NEW` (order_id, instrument, side, order_type, price, qty, timestamp), `CANCEL`
(order_id), `MODIFY` (order_id, new_qty[, new_price]). Same fixed-point + little-endian
conventions so a file of orders can be replayed deterministically.

## 8. Performance targets (initial, refine after M6 baseline)

- **order→ack** p99 < ~500 ns (single instrument, hot path, pinned core).
- **order→trade** p99 < ~1 µs for a crossing order matching one resting level.
- Throughput: > 5 M orders/sec single-threaded on one instrument (order of magnitude
  goal; establish the real baseline in M6 before committing numbers).
- Zero allocations on the matching hot path (verified).

## 9. Testing strategy

- **Golden files:** scripted order sequences → expected trades, resting book, reports.
- **Invariants (property tests):** never-crossed book; quantity conservation; FIFO
  fairness at a level; cancel/modify only affect the target order.
- **Determinism:** identical input replayed twice ⇒ identical trades, reports, market data.
- **Integration:** the M5 closed-loop check against the real feed handler.
- **Sanitizers:** ASan + UBSan (correctness) and TSan (concurrency) build configs, kept green.

## 10. Build & tooling

- CMake ≥ 3.20, C++23, standard library only (+ `pthread`).
- Release: `-O3 -march=native -DNDEBUG`. ASan: `-O1 -g -fsanitize=address,undefined`.
  TSan: `-O1 -g -fsanitize=thread`.
- Layout: `src/` (library), `tools/` (order-flow driver, replay), `tests/`, `bench/`,
  `docs/`, `scripts/`, `results/`.
- Reuse `timestamp_utils` (RDTSC calibration) and the flat-hash-map / SPSC patterns
  from the feed handler rather than reinventing them.

## 11. Stretch goals

- TCP order-entry gateway; binary or simplified-FIX decode (adds order-entry network I/O).
- Self-trade prevention, post-only, iceberg/hidden orders.
- Pro-rata matching mode (vs price–time) as a config option — shows you understand
  alternative matching models.
- NUMA-aware sharding; huge pages.
- Google Benchmark microbenchmarks for the book operations.

> Note: real market-data transport (UDP multicast + kernel bypass) is **not** a stretch
> goal — it's the planned Phase 2 transport in §12.

---

## 12. Phase 2 — real market-data transport (UDP multicast + AF_XDP)

The engine↔feed-handler link is not a side feature; in real markets it *is* the market-
data feed, and it's the highest-value HFT skill on offer here. An exchange's matching
engine publishes market data over **UDP multicast** (one-to-many — every participant
consumes the identical feed); participants' feed handlers receive it, detect dropped
packets via sequence gaps, and recover via a retransmit/replay path. Kernel bypass
(**AF_XDP**, more approachable than full DPDK) lives on the receive hot path.

This upgrades **both** repos at once and makes the closed-loop cross-check run over a
real lossy wire — a far stronger demo than file replay. It also fills the network-I/O
gap the feed handler currently has, and generalizes to defense (deterministic real-time
networking) better than trading-domain knowledge.

**Split of responsibilities:**

| Side | Repo | Responsibilities |
|------|------|------------------|
| Publisher | matching-engine (this) | Emit market data via UDP multicast; run a **recovery/retransmit server** (TCP) that serves missed sequence ranges; optionally publish redundant **A/B lines** |
| Receiver | market-data-feed | Multicast RX on the hot path (**AF_XDP kernel bypass**); **sequence-gap detection**; **retransmit-request** client / A-B line arbitration; busy-polling |

**Staged rollout** (do these in order — the record format from M5 is unchanged throughout):

- **T0 — file / pipe** (= M5). Correct matching + closed-loop cross-check, no network.
- **T1 — Unix socket / local pipe.** Live streaming pipeline; trivial plumbing.
- **T2 — plain UDP multicast (kernel sockets).** Introduces real loss/reordering. Build
  **sequence-gap detection** + the **retransmit/recovery protocol** here, against
  ordinary sockets where it's easy to debug.
- **T3 — AF_XDP kernel bypass** on the feed handler's RX path. Swap the transport only
  *after* T2's recovery protocol works. Add busy-polling; measure the latency delta vs
  T2. Optionally kernel-bypass the send path too.

> **Sequencing rule:** get the recovery protocol right over normal sockets (T2) *before*
> introducing kernel bypass (T3). Debugging gap-recovery and AF_XDP simultaneously is
> misery.

**Practical caveat:** AF_XDP wants a **real NIC** — its benefit largely vanishes on
`localhost`/loopback. For single-machine development, run it across a **veth pair or
network namespaces** (or two hosts if available). Plan the test topology before
investing in T3 so the numbers are meaningful.

**Acceptance (Phase 2):** feed handler reconstructs a book identical to the engine's
over UDP multicast **with induced packet loss**, recovering via retransmit; report the
order→wire→reconstruct latency and the T2→T3 (bypass) improvement.

---

## Suggested first steps

1. M1 skeleton: CMake + core types + `Order` object pool (+ smoke test).
2. M2 single-instrument book with a golden test.
3. M3 matching + partial fills.
4. Then M5 early enough to lock in the feed-handler tie-in (the differentiating demo).
5. Complete Phase 1 (M6–M8), **then** begin Phase 2 transport (§12) at T1→T3 — only
   after the matching core and file/pipe tie-in are solid.
