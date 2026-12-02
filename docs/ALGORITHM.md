# LiquidityRange EA — Trading Algorithm

Implementation reference. Matches the code in `Include/Blood/LiquidityRange/` and
`Experts/Blood/LiquidityRangeEA.mq5`. Defaults are shown in parentheses.

---

## 0. Terms

| Term | Meaning |
| --- | --- |
| **POI** | A candle with a wick, followed within `maxGap+1` bars by a candle closing beyond that wick's extreme. |
| **Range POI** | The POI that starts a range. Its extremes anchor the level system. |
| **Entry POI** | A new POI formed after a range has been grabbed; defines the entry price and the stop. |
| **Grab** | A candle trading beyond the range POI (below `poiLow` for a buy, above `poiHigh` for a sell). A wick is enough. Arms the range. |
| **Violation** | A candle **closing** beyond the far border (above `top` for a buy, below `bottom` for a sell). Kills an entry range. |
| **Armed** | The range has grabbed liquidity and is eligible for entries. |
| **Window** | `formBars` candles after the grab, during which entries are allowed. |
| **formBars** | `grab bar − POI bar`. |

---

## 1. The level system

Built once per range from its own borders. `H = top − bottom`.

| Level | Buy | Sell | Used for |
| --- | --- | --- | --- |
| −60% | `bottom − 0.6H` | `top + 0.6H` | HTF bias floor |
| −25% | `bottom − 0.25H` | `top + 0.25H` | entry-band floor |
| 0% | `bottom` | `top` | POI extreme |
| 25% | `bottom + 0.25H` | `top − 0.25H` | trail step / HTF ceiling |
| 50% | `bottom + 0.50H` | `top − 0.50H` | entry-band ceiling |
| 75% | `bottom + 0.75H` | `top − 0.75H` | break-even trigger, RR reference |
| 100% | `top` | `bottom` | far border, exit-rule arming |
| 125% | `top + 0.25H` | `bottom − 0.25H` | beyond the range |

`PriceAt(p)` is linear: `lvl0 + p × H / 100` for a buy, `lvl0 − p × H / 100` for a sell.

---

## 2. Stage A — identifying ranges

Performed for every symbol in `InpSymbols` and every timeframe in:
- the **entry** list (traded),
- the **HTF** list (bias only, never traded),
- the **chart** timeframe (display only, never traded).

**Passes**
- **Backfill** at init: last `InpBackfillBars` (2000) bars, scanned oldest → newest.
- **Live**: on every new bar, a window of
  `max(minConf + maxGap + 2, lastProcessedIndex + minConf + maxGap + 2)` bars down to index 2.

**Per candidate bar (index `i`)**

1. **Wick test** — `upperWick ≥ 0.05 × range` or `lowerWick ≥ 0.05 × range`
   (`InpMinWickRatio`), and `range ≥ InpMinRangePoints × point` (0 = off).
2. **Confirmation** — scan forward up to `maxGap+1` (6) bars; the first candle closing beyond
   the wick's extreme confirms. If a candle closes beyond the *opposite* extreme first, the
   candidate is discarded. POI high/low expand across the bars scanned.
3. **Validation** — the 9 candles after the confirmation (`InpMinConfirmationCandles`) must not
   trade through the POI (`low ≥ poiLow` for a buy, `high ≤ poiHigh` for a sell). This also means
   a range becomes valid only once its confirmation is at least 9 bars old.
4. **Borders** — `bottom = poiLow`, `top = poiHigh`, extended by the highest high (buy) or lowest
   low (sell) of up to `InpMaxConfirmationCandles` (13) bars between the POI and the confirmation.
5. **Levels** — §1.
6. **Key** — `symbol|tf|poiTime|B|S`; duplicates are ignored.

Both directions are tested independently, so one candle can start a buy range and a sell range.

---

## 3. Stage B — range lifecycle

States: **pending** → **armed** → **retired**.

Advanced bar by bar, only over bars not yet evaluated (`lastEval`).

| Transition | Condition |
| --- | --- |
| pending → armed | at least `minConf` bars after confirmation, and the bar trades beyond the POI (`low < poiLow` buy / `high > poiHigh` sell) |
| armed → retired | **violation**: close beyond the far border |
| any → retired | **window expiry**: `now ≥ windowEnd` |
| any → retired | `attempts ≥ InpMaxAttemptsPerRange` (3) |
| any → retired | **win** (see §7) |

**On arming**
```
formBars  = poiIndex − grabIndex
windowEnd = grabTime + formBars × PeriodSeconds(tf)
```

**Window pausing** — while a position from the range is open, the window does not age:
- the expiry test is skipped,
- when the position closes, `windowEnd += positionDuration`.

**Bias ranges** (HTF) differ in two ways:
- no time expiry — they live until the zone is lost;
- termination is a **close outside the bias band** (§4), either side, not just the far border.

**Pruning** — retired ranges are dropped from memory; their counters are persisted.
A range whose confirmation falls outside the loaded data window is dropped too, unless a position
from it is still open.

---

## 4. Stage C — HTF bias

An HTF range is detected and armed exactly as above and is never traded.

**Direction is open only if** the lowest HTF that has an armed range containing the price is in the
**same direction**:

```
buy : PriceAt(-60) ≤ price ≤ PriceAt(100)
sell: PriceAt(100) ≤ price ≤ PriceAt(-60)
```

Defaults: `InpHTFBiasFromPct = -60`, `InpHTFBiasToPct = 100`, both in trade direction.

### Selection — per direction, lowest timeframe first

For a requested direction, only armed HTF ranges **in that direction** are considered. The lowest
timeframe in `InpHTFTimeframes` that has one is chosen as the **governing range** — with `H1,H4`
armed, H1 governs. Its name is reported in the verbose log.

That range's band then decides:

```
buy : PriceAt(-60) ≤ price ≤ PriceAt(100)
sell: PriceAt(100) ≤ price ≤ PriceAt(-60)
```

If the governing range's band excludes the price, the direction is **closed** — a higher timeframe
with a qualifying zone does not take over. If no HTF has an armed range in that direction, the
direction is closed.

### Superseding — per timeframe

Within a timeframe and direction, when a newer range arms it **replaces** the older armed ones:
they are retired immediately. Each timeframe therefore keeps exactly one live bias zone per
direction, and timeframes do not interfere with each other. Entry ranges are never affected.

---

## 5. Stage D — entry

Evaluated on the close of each new bar of an entry timeframe, per symbol.

**D1. Candidate ranges** — armed, not retired, not won, `attempts < 3`, window open, and the
direction not already held by a position. Ordered newest grab first.

**D2. Entry POI** — a wick within the last `maxGap+2` bars whose confirmation is the bar that just
closed, and whose wick is later than the range's grab.

**D3. HTF bias** — §4, evaluated at the entry price.

**D4. Entry band** (price terms)
```
buy : level(-25) ≤ entry <  level(50)
sell: level(50)  <  entry ≤ level(-25)
```
The stop is not constrained by the band.

**D5. Stop** — just beyond the entry POI, in trigger-price terms:
```
buy : sl = entryPOI.low  − buffer
sell: sl = entryPOI.high + buffer + spread
```
`buffer = InpSLBufferPoints × point`. Then widened to the broker's
`SYMBOL_TRADE_STOPS_LEVEL`, measured from the entry price (floor, never narrows).

**D6. RR filter** — measured to the reference level, not to a take profit:
```
reward = |level(InpRRLevelPct) − entry|     (75% by default)
risk   = |entry − sl|
reward / risk ≥ InpMinRR                    (1.5)
```
Failing the filter consumes no attempt.

**D7. Sizing**
```
basis      = balance (or equity)
riskMoney  = basis × InpRiskPercent / 100          (2%)
lossPerLot = tickValue × (risk / tickSize)
lots       = floor(riskMoney / lossPerLot / step) × step, clamped to min/max
```
If `lossPerLot × lots > basis × InpMaxRealizedRiskPercent/100` (4%) → **skip the trade**.

**D8. Send** — market order with the server-side stop and **no take profit**.
`attempts++` on success.

---

## 6. Stage E — management

Runs on every tick for open positions carrying the EA's magic number.

Let `p` = where price sits on the range scale, in trade direction:
```
buy : p = (price − lvl0) / H × 100
sell: p = (lvl0 − price) / H × 100
```

### E1. Stepped trail

| `p` | Stop |
| --- | --- |
| `< 75` | unchanged |
| `= 75` | break-even — only if the trade has at least `InpBE_RR` (1:1) and BE is not yet done |
| `≥ 75` | `k = floor((p − 75) / InpTrailStepPct)`; stop → `level(k × InpTrailStepPct)` |

With defaults: 100% → 25%, 125% → 50%, 150% → 75%, and so on.

Rules:
- the stop is placed one spread on the safe side of the computed level (break-even included);
- the stop **never moves backwards**; a step below the current stop is ignored;
- a move closer than `max(10 points, SYMBOL_TRADE_STOPS_LEVEL)` is skipped until the next step.

### E2. Exit rule

When `p` first reaches 100%, the trade records `clearTime` and starts counting **opposite POIs**
— a POI in the direction opposite to the trade, confirmed on a bar closing after `clearTime`.

```
count = 0
when an opposite POI is confirmed:  count++, remember its invalidation level
                                   (its high for a buy trade, its low for a sell trade)
when a candle CLOSES beyond that level:  count = 0, level cleared
when count ≥ InpExitPOICount (2):  close at market
```

The counter, the invalidation level and `clearTime` are persisted with the trade.

### E3. Safety

Stops and break-even live server-side on the order. The EA modifies them; it never closes on
price by watching. Only the opposite-POI exit is an EA action, so it requires the EA to be
running — the trailed stop protects the position otherwise. An open trade is never closed because
the HTF bias disappeared or because the range was violated; it keeps running to its stop or the
exit rule.

---

## 7. Stage F — outcomes, retries, bookkeeping

On position close (detected by the position disappearing):

| Outcome | Effect |
| --- | --- |
| **Win** (`profit > 0`) | range `won`, retired |
| **Break-even** (`beDone` and exit within `spread + 3 points` of entry) | attempt consumed, **not** a failure, later attempts remain |
| **Loss** | `failures++`; retire at `failures ≥ 3` |

On a non-win, the range's window is extended by the trade's duration, so the same number of bars
remains for a retry.

**Retry** — after a failure the range stays armed and eligible; a new entry POI re-runs the whole
pipeline (D2–D8) within the remaining window, up to 3 attempts in total.

**Persistence** — range counters (`LR_EA_META.csv`) and open-trade records
(`LR_EA_TRADES.csv`). Positions are reconciled by magic number at startup; a position with no
range is adopted with stop management disabled.

**Tester** — persistence and the 1-second timer are disabled; ranges are rebuilt from the
backfill only, so runs are reproducible.

---

## 8. Global rules

- **Timeframe priority** — entry timeframes are evaluated ascending by duration, so the lowest
  timeframe wins when several produce an entry on the same bar.
- **Direction lock** — while a position is open on symbol+direction, that direction is skipped
  entirely (no analysis, no entries) from every timeframe. The opposite direction stays free.
- **Netting accounts** — detected at runtime; the lock then covers the whole symbol.
- **Symbols** — only `InpSymbols` are traded. The chart's own symbol/timeframe is tracked for
  display and is not traded unless listed.
- **Entry timing** — entries are only evaluated on bar closes, never intrabar, and never during
  the startup backfill.

---

## 9. Worked example (buy)

Range: bottom 1000, top 1100, H = 100.

Levels: −60 → 940, −25 → 975, 0 → 1000, 25 → 1025, 50 → 1050, 75 → 1075, 100 → 1100, 125 → 1125.

1. Grab at bar 22 of the formation: low 988 → armed, `formBars` = 22, window 22 bars.
2. Three bars later: wick low 990, next candle closes above 993 → entry POI.
3. HTF: an armed H1 buy range exists with price inside 940…1100 → bias ok.
4. Entry 993.5: inside 975…1050 → ok.
5. Stop 990, risk 3.5. Level 75% = 1075, reward 81.5 → RR ≈ 23 → ok.
6. Size for 2% of the balance, cap 4%.
7. Price reaches 1075 → stop to break-even (993.5 + spread).
8. Price reaches 1100 → stop to 1025 + spread.
9. Price reaches 1125 → stop to 1050 + spread.
10. After 1100, a sell POI forms → count 1 (invalidated by a close above its high).
11. A second sell POI without an invalidating close → position closed at market.

---

## 10. Tunables

| Input | Default | Purpose |
| --- | --- | --- |
| `InpTradeTimeframes` | `M2,M3,M5` | entry, management timeframe list |
| `InpHTFTimeframes` | `H1,H4` | bias timeframes |
| `InpBackfillBars` | 2000 | history rebuilt at startup |
| `InpMinWickRatio` | 0.05 | wick threshold |
| `InpMinConfirmationCandles` | 9 | POI validation bars |
| `InpMaxGapCandles` | 5 | wick → confirmation distance |
| `InpMaxConfirmationCandles` | 13 | border extension |
| `InpRRLevelPct` | 75 | RR reference level |
| `InpMinRR` | 1.5 | minimum reward/risk |
| `InpSLBufferPoints` | 0 | extra stop buffer |
| `InpRiskPercent` | 2 | target risk |
| `InpMaxRealizedRiskPercent` | 4 | hard risk cap |
| `InpMaxAttemptsPerRange` | 3 | retries per range |
| `InpBE_RR` | 1.0 | break-even RR condition |
| `InpBE_LevelPct` | 75 | break-even trigger level |
| `InpTrailStepPct` | 25 | trail step |
| `InpExitPOICount` | 2 | opposite POIs to close |
| `InpHTFBiasFromPct` | −60 | bias band floor |
| `InpHTFBiasToPct` | 100 | bias band ceiling |
