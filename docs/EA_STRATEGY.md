# LiquidityRange EA — Strategy Contract

Status: **v1.0 implemented** · rules frozen · implementation map in §12
Companion document to `REFINEMENTS.md` (code-level backlog).

---

## 1. Scope

One EA (`Experts/Blood/LiquidityRangeEA.mq5`) that:

- reconstructs ranges from history at startup, and tracks them live afterwards;
- detects **entry POIs live only** — never from history;
- sizes, enters, and manages trades;
- keeps the indicator's drawing and alerting functionality, each independently toggleable.

The indicator (`Indicators/Blood/LiquidityRange.mq5`) stays as a standalone program for
discretionary use. Both are thin shells over `Include/Blood/LiquidityRange/`.

---

## 2. Definitions

| Term | Meaning |
| --- | --- |
| **Range POI** | the wick candle that starts a range; its extremes anchor the level system |
| **Entry POI** | a *new* wick+confirmation that forms after the range has grabbed liquidity; defines entry and SL |
| **Grab** | a candle trading beyond the range POI (below `poiLow` for a buy, above `poiHigh` for a sell). Arms the range. A **wick is enough**; a close beyond also qualifies. |
| **Violation** | a candle **closing** beyond the far border (above the top for a buy, below the bottom for a sell) on the range's own timeframe. Kills the range. |
| **Armed** | the range has grabbed liquidity and is eligible for entries |
| **Window** | `formBars` candles after the grab bar, during which entries are allowed |
| **formBars** | grab bar − range POI bar (the time the range took to grab) |

Wick vs close matters and is deliberately asymmetric:

- a **wick** beyond the POI arms the range (grab) — a close beyond also qualifies, since a close
  beyond implies the extreme was traded;
- a **close** beyond the far border kills it (violation).

---

## 3. Range lifecycle (buy; seller mirrored)

```
        created            armed                        dead
           |                 |                            |
POI -- confirm -- [pending] -- GRAB -- [armed: formBars window] -- end
                    |                                          |
                    +-- close > top --> dead, never armed       +-- close > top --> dead
```

Death conditions (whichever comes first):

1. a close beyond the far border (any time from the confirmation bar onward);
2. window expiry;
3. a winning trade (range retired);
4. 3 attempts used.

Note: a wick crossing the top border does **not** kill the range. Only a close does.
Note: during formation the rule is satisfied automatically — the top border *is* the highest
high between the POI and the confirmation candle.

### Open positions vs violation

A violation kills the **range**, never the **open position**.

- The position keeps its server-side SL/TP and runs to its target — this is what makes
  TP above 100% possible.
- Once that position closes, the range is retired: no further entries from it, even if the
  window is still open and TP was not reached.

---

## 4. Level system (properties of the range, computed once)

`H = top − bottom`

| Level | Buy | Sell | Use |
| --- | --- | --- | --- |
| −25% | `bottom − 0.25H` | `top + 0.25H` | entry-band floor |
| 0% | `bottom` | `top` | range POI extreme |
| 25% | `bottom + 0.25H` | `top − 0.25H` | protective stop after 100% |
| 50% | `bottom + 0.50H` | `top − 0.50H` | entry-band ceiling |
| 75% | `bottom + 0.75H` | `top − 0.75H` | break-even trigger |
| 100% | `top` | `bottom` | far border |
| 125% | `top + 0.25H` | `bottom − 0.25H` | beyond the range |

`0–100%` spans the whole range box. Stored on the range struct as
`neg25, lvl0, lvl25, lvl50, lvl75, lvl100, lvl125` plus `height` and `PriceAt(pct)`.

---

## 5. Entry pipeline (evaluated at bar close, in this order)

1. **Range is armed**, inside its window, not retired, attempts < 3.
2. **Entry POI confirmed** on the same symbol/TF, after the grab. Detection is the same as the
   range POI (wick + close beyond the wick extreme within `InpMaxGapCandles`), with no
   9–13-candle validation and no grab requirement. Entry right after the confirmation close.
3. **HTF bias holds** — there must be an armed range on one of the `InpHTFTimeframes`
   (default `H1,H4`) in the **same direction**, and the entry price must sit between that
   range's **−25% and 100%** levels. No armed HTF range in that direction → no trade in that
   direction. An empty HTF list disables the filter.
4. **Direction lock free** — no live position in that direction on that symbol.
5. **Entry band** — buy: `level(−25) ≤ entry < level(50)`; sell: `level(50) < entry ≤ level(−25)`.
   This is the whole rule. The SL is **not** constrained by the band and may sit below −25%.
6. **SL** — just beyond the entry POI, in trigger-price terms:

   | Direction | Stop price | Why |
   | --- | --- | --- |
   | Buy | `entryPOI.low − buffer` | stop triggers on Bid, which is the same series as the POI low; the entry at Ask already carries one spread |
   | Sell | `entryPOI.high + buffer + spread` | stop triggers on Ask; the spread aligns the trigger with the Bid POI high |

   Then widened to the broker's `SYMBOL_TRADE_STOPS_LEVEL` minimum, measured from the entry
   price. That is a **floor on the distance**, not an addition to the padding: if the stop is
   already far enough away, it changes nothing. Widen only, never narrow.
6. **RR filter** — using the *final* SL, after widening:
   `(level(InpRRLevelPct) − entry)/(entry − SL) ≥ InpMinRR` (1.5). The reward is measured to the
   RR reference level (default 75%), **not** to a take profit. If it fails, **skip — no extension,
   no re-entry attempt consumed**.
7. **Sizing** — see §6.
8. **Send** — market order with server-side SL, **no take profit**; consume one attempt.

### HTF bias in detail

An HTF range is detected and armed exactly like an entry-timeframe range — same POI, confirmation,
grab and violation rules. It is never traded; it only grants direction.

- An LTF **buy** requires some armed HTF **buy** range with `PriceAt(−25) ≤ price ≤ PriceAt(100)`.
- An LTF **sell** requires some armed HTF **sell** range with `PriceAt(100) ≤ price ≤ PriceAt(−25)`
  (the bounds are ordered automatically, so the same test works for both directions).

If no such range exists, that direction is closed for LTF entries — from every entry timeframe,
not just one. The opposite direction is unaffected.

**Priority:** HTFs are consulted lowest first (`InpHTFTimeframes` is sorted ascending). The first
timeframe with an armed range **in the trade's direction** containing the price grants it, and
that timeframe is named in the verbose log. Zones in the opposite direction are ignored — they do
not block a higher timeframe from granting the trade. If no HTF has a matching zone, the direction
is closed.

**Superseding:** within a timeframe and direction, a newer armed range replaces the older ones.
Each timeframe keeps exactly one live bias zone per direction; timeframes do not interfere.
Entry ranges are never affected.

**Lifetime:** a bias-only HTF range is **not** subject to the `formBars` window. It stays valid
until a candle **closes outside its band** — on either side — at which point it is retired for good
and cannot revive if price wanders back in. The upper side is the same test as the far-border
violation; the lower side is what stops a deep excursion from reactivating a stale zone.

```
buy  : close < PriceAt(From) or close > PriceAt(To)  -> spent
sell : close > PriceAt(From) or close < PriceAt(To)  -> spent
```

The band is `InpHTFBiasFromPct`..`InpHTFBiasToPct` (default −60..100), measured in trade
direction with `PriceAt()`. A timeframe that appears in *both* the entry and HTF lists keeps the
entry expiry and logs a warning.

HTF pairs are tracked for the bias but are not tradeable, and their ranges are drawn in the pale
colours, like the indicator's HTF overlays.

---

## 6. Sizing and risk

- `basis` = balance by default, equity optional via input.
- `riskAmount = basis × InpRiskPercent/100` (default 2%).
- `valuePerLot = tickValue × (priceRisk / tickSize)`; `lots = riskAmount / valuePerLot`.
- Round **down** to the lot step; clamp to min/max lot.
- `realizedRisk = lots × valuePerLot` must be ≤ `InpMaxRealizedRiskPercent` (4%) of basis.
- If even the minimum lot exceeds 4%, **skip the trade**.

---

## 7. Management (per tick, open positions only)

There is **no fixed take profit**. A trade exits through the trailed stop, or through the
opposite-POI rule below.

Let `p` be where price sits on the range scale, in trade direction:
`p = (price − lvl0) / H × 100` for a buy, mirrored for a sell.

| Condition | Stop goes to |
| --- | --- |
| `p < InpBE_LevelPct` | unchanged |
| `p = InpBE_LevelPct` (75) | break-even, only if at least `InpBE_RR` (1:1) |
| `p = 75 + k × InpTrailStepPct` | `level(k × InpTrailStepPct)` |

With the defaults: at 100% the stop is at 25%, at 125% at 50%, at 150% at 75%, and so on.

- The stop is placed one spread on the safe side of the computed level (break-even included), so
  an exit covers the spread rather than sitting exactly on it.
- The stop never moves backwards. If a step lands below an existing stop — possible with a deep
  entry — the tighter stop is kept.
- The broker's minimum stop distance is respected; a move that would violate it is skipped until
  the next step.

### Exit rule

Once price has cleared the **100% level**, the trade starts counting **opposite POIs** — the same
wick + confirmation definition used for entries, in the direction opposite to the trade. When the
count reaches `InpExitPOICount` (default 2), the position is closed at market.

**Count reset:** a counted POI is invalidated when a later candle closes beyond it — above its
high for a sell POI in a buy trade, below its low for a buy POI in a sell trade. The count returns
to zero, so only consecutive, unbroken opposite POIs can close the trade.

The counter, the invalidation level and the clearing moment are persisted with the trade.

All SL live **server-side** on the order. The EA modifies them; it never enforces stops by
watching price. The opposite-POI exit is an EA action, so it needs the EA running — the trailed
stop protects the position in the meantime.

---

## 8. Arbitration

- **Timeframe priority:** ascending by period, regardless of input order (M2 before M3).
  Only timeframes in `InpTradeTimeframes` are analysed, entered and managed.
- **Direction lock:** while a position is open on symbol+direction, that symbol+direction is
  skipped entirely — no analysis, no entries — from every timeframe. The opposite direction
  remains free.
- **Netting accounts:** detected via `ACCOUNT_MARGIN_MODE`. On netting, the lock covers the whole
  symbol (an opposite order would close the position).
- **Overlap filter:** confirmed ranges filtered per symbol/TF group, strongest wins, as the
  indicator already does.
- **Attempts:** max 3 per range. An SL hit increments failures; 3 failures retire the range.
  A break-even exit consumes an attempt but is not a failure — later attempts remain.
- **Symbols:** only `InpSymbols`. The EA's own chart symbol is not traded unless listed.

---

## 9. Historical vs live

| Step | When | Historical? |
| --- | --- | --- |
| POI → confirmation → range creation | once at init, then bar by bar | **backfilled** |
| Grab / arming / violation | same | **backfilled** |
| Entry POI detection | bars closing **after** EA start | **live only** |
| Entry, sizing, management | live only | **live only** |

Consequences:

- On attach, ranges whose window is still open are tradeable immediately.
- A range whose window closed while the EA was down is simply expired.
- No retroactive entries on historical POIs.
- Strategy Tester behaves identically: "live" is the tester's forward bar processing.

Backfill depth: one-time sweep, `InpBackfillBars` = 2000 (decided), the same depth the
indicator uses.

---

## 10. Persistence and restart

- Persist per range: key (symbol, TF, POI time, POI prices), armed time, window end,
  attempts, failures, retired flag.
- Reconcile open positions by magic number on init (`PositionSelectByTicket` / comment tag).
- Re-derive range state from the backfill, then overlay the persisted counters.
- Entry POIs are only accepted from the current EA start time onward.

---

## 11. Inputs

```
InpSymbols                  "Volatility 10 Index,..."   // traded instruments
InpTradeTimeframes          "M2,M3,M5"                  // analysed, entered, managed
InpHTFTimeframes            "H1,H4"                     // directional bias (empty = off)
InpBackfillBars             2000

InpMinWickRatio             0.05
InpMinRangePoints           0.0
InpMaxGapCandles            5
InpMinConfirmationCandles   9
InpMaxConfirmationCandles   13

InpRRLevelPct               75.0     // RR is measured to this level
InpMinRR                    1.5
InpSLBufferPoints           0.0

InpRiskPercent              2.0
InpMaxRealizedRiskPercent   4.0
InpRiskOnBalance            true     // false = equity
InpMagic                    20261116
InpMaxAttemptsPerRange      3

InpBE_RR                    1.0      // break-even: minimum RR
InpBE_LevelPct              75.0     // break-even: range level
InpTrailStepPct             25.0     // trail: stop advances one step per this many % of range
InpExitPOICount             2        // opposite POIs after 100% that close the trade

InpHTFBiasFromPct           -60.0    // bias band floor (trade direction)
InpHTFBiasToPct             100.0    // bias band ceiling (trade direction)

InpTradeEnabled             true     // master switch (UI toggle overrides)
InpDrawRanges               true     // UI toggle
InpSendAlerts               true     // UI toggle
```

---

## 12. Implementation map

| Rule | Location |
| --- | --- |
| Level system | `LRCommon.mqh` — `LRLevels`, `LR_BuildLevels`, `LR_PriceAt` |
| Range POI, confirmation, borders | `LRAnalyzer.mqh` |
| Grab / violation semantics | `LREngine.mqh` — `LR_EvalRange` |
| Entry POI live detection | `LREngine.mqh` — `LR_FindEntryPOI` |
| Entry band, RR, spread-aware SL | `LREngine.mqh` — `LR_TryEntry` |
| HTF bias (−25%..100% of an armed HTF range) | `LREngine.mqh` — `LR_HTFBias` |
| Sizing, risk cap, stop level | `LRTrade.mqh` |
| Break-even and stepped trail | `LREngine.mqh` — `LR_ManageTrades` |
| Opposite-POI exit after 100% | `LREngine.mqh` — `LR_CheckExitPOIs` |
| Attempts, failures, retirement | `LR_HandleClosed`, `LR_EvalRange` |
| Persistence | `LR_EA_META.csv`, `LR_EA_TRADES.csv` |
| Shell / inputs | `Experts/Blood/LiquidityRangeEA.mq5` |

Notes:

- The indicator has **not** been migrated to these modules yet: it still carries its own copies of
  the detector. Both must stay behaviourally identical until A1 is finished.
- Drawing covers the EA's own chart symbol only; other traded symbols are not drawn.
- Retired ranges are dropped from memory and from the chart; their metadata stays on disk.

---

## 13. Open items

1. Migrate the indicator onto `LRAnalyzer.mqh` so there is a single detector (A1, C3).
2. Strategy Tester validation: single-symbol and multi-symbol runs, worthiness of the 1.5 RR floor
   with the 90% target, and the effect of the HTF filter on trade count.
3. Prune the metadata file (it grows for the life of the account).

Resolved: the HTF bias gates entries only — an open trade keeps running to its TP/SL,
exactly as with the top-border violation rule.
