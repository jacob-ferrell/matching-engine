# matching-engine

A low-latency **limit order matching engine** (exchange core) in C++23 — the
counterpart to the [`market-data-feed`](../market-data-feed) handler. Together they
model **both sides of an exchange**: this engine accepts order flow, matches on
**price–time priority**, generates fills/execution reports, and publishes a
market-data feed in the exact binary format the feed handler consumes — so the two
run as a closed loop.

**Status:** planning. See [PLAN.md](./PLAN.md) for goals, architecture, the
feed-handler integration, milestones (M1–M8), wire formats, and performance targets.

```
orders ─▶ matching engine ─▶ market-data feed ─▶ feed handler ─▶ reconstructed book
                                                                 (cross-checked vs engine)
```
