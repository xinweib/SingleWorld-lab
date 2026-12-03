# SingleWorld Lab: stress test any MT5 Expert Advisor
<div align="center">

![Platform](https://img.shields.io/badge/Platform-MetaTrader%205-blue)
![Language](https://img.shields.io/badge/Language-MQL5%20(100%25%20Native)-brightgreen)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![MQL5 Market](https://img.shields.io/badge/MQL5%20Market-Free%20download-orange)](https://www.mql5.com/en/market/product/212740)
</div>

**SingleWorld Lab** is a MetaTrader 5 toolkit that puts an Expert Advisor through a synthetic market built to break it,
with **regime changes** and **black swan shocks**, and turns the Strategy Tester result into a one page decision report.

**Free on the MQL5 Market: [SingleWorld Lab Stress Test](https://www.mql5.com/en/market/product/212740)**

It works with **any EA, including paid MQL5 Market EAs you only have as `.ex5`**. No source code is needed, and nothing
is injected into the EA. The Lab builds the world, tells you exactly how to run the test, reads the tester report and
gives one of three plain verdicts:

| | Verdict | Meaning |
|---|---|---|
| 🟢 | **ROBUST** | The EA has an edge, and its risk is within the benchmarks at the tested lot size. |
| 🟠 | **RISK TOO HIGH** | The edge passes, but risk fails at the tested lot size. The first reason line states whether it passes once every trade is rescaled to a smaller size. |
| 🔴 | **NO EDGE** | The edge fails, or isn't proven. A different lot size doesn't change that. |

---

## Example reports

Each report is generated automatically from a Strategy Tester run and saved as an image for slides or email.
EA names are blanked out in these examples.

### ROBUST: edge and risk both pass
![ROBUST report](examples/reports/verdict-robust.png)

Profit factor 1.54 and a 71.4% win rate against a 61.9% breakeven. A typical losing trade costs 0.4% of the balance
and the maximum drawdown is 1.9%. The 12 trades caught in shocks finished net positive.

### RISK TOO HIGH: good edge, oversized positions
![RISK TOO HIGH report](examples/reports/verdict-risk-too-high.png)

The edge passes (profit factor 1.44, win rate 70.7% against a 62.6% breakeven), but a typical losing trade costs 3.0%
of the balance against a 2% benchmark. The first reason states what rescaling shows: risk passes at 2% per trade.

### NO EDGE: risk is fine, the edge is not
![NO EDGE report](examples/reports/verdict-no-edge.png)

Every risk figure passes and the win rate is 84.9%, but expectancy is only +0.03R per trade (min +0.10R) and shocks
erased 61% of the profit made in normal market time. A different lot size doesn't change either.

### NO EDGE: when risk and edge both fail
![NO EDGE report with risk also failing](examples/reports/verdict-no-edge-risk-also-fails.png)

All four risk checks fail (11.9% per losing trade, 59.3% drawdown), and so does the edge (profit factor 1.02). The edge
failure decides the verdict, so the report says NO EDGE, not RISK TOO HIGH, and lists the edge reasons first.

---

## The synthetic world

The Lab reshuffles your symbol's own price history into a new market, then injects the conditions that break
strategies. Regime windows and black swans are marked directly on the chart, so you can see exactly what the EA went
through.

**Regime changes.** The market switches between quiet ranges, high volatility expansions and strong up or down trends.

![Regime changes on the synthetic chart](examples/synthetic-world/regime-changes.png)

**Black swans.** Sudden extreme crashes and spikes (marked **SWAN**, with their size as a multiple of a normal bar),
followed by turbulent aftermaths and occasional secondary gaps.

![Regimes with black swan shocks](examples/synthetic-world/regimes-with-black-swans.png)

- **Built from real history.** Block bootstrap, bar shuffle, or volatility and drift randomisation keep the
  instrument's character without repeating the past.
- **Valid at every timeframe.** Each bar is expanded into continuous 1 minute bars, so EAs that read M1 data or need
  ticks every minute work normally.
- **Warm up history.** A year of real history sits in front of the world, so indicators are ready on day one.
- **Reproducible.** The same seed rebuilds exactly the same world, so several EAs can be compared fairly.

---

## Installation

**From the MQL5 Market (recommended):** get **[SingleWorld Lab Stress Test](https://www.mql5.com/en/market/product/212740)** for free. MetaTrader 5
installs it under **Navigator → Expert Advisors → Market** and keeps it updated.

**From source:**

1. In MetaTrader 5, open **File → Open Data Folder**.
2. Copy this repository's `MQL5` folder into it, merging with the existing folder. Keep the `Include\SingleWorld`
   folder: the EAs include their headers from there.
3. In MetaEditor, compile **`MQL5\Experts\SingleWorld\SingleWorld_Lab.mq5`**.

The Lab is a single EA with a three tab dashboard. It never places a trade and uses no DLLs.

---

## Quick start

Open a chart of the **real** symbol and timeframe you want to stress, for example XAUUSD M15, and attach
**SingleWorld_Lab**. Hover over any field or button for a one line explanation.

### 1. Build the world
Choose a name for the synthetic symbol (left blank, it becomes `<chart symbol>_SYN`, e.g. `XAUUSD_SYN`), adjust the
stress settings if needed, and press
**BUILD WORLD**. The result card confirms the dates, the seed, the regimes and shocks injected, and the price range.

![Build World tab](examples/dashboard/01-build-world.png)

### 2. Run the test
The tab lists the exact Strategy Tester settings for the world you just built. Run your EA with them. When it
finishes, go to the *Backtest* tab, right click, choose **Report → Open XML**, and save it as
**`ReportTester-<your account number>.xlsx`** (MT5's default name) in the folder shown.

![Run the Test tab](examples/dashboard/02-run-the-test.png)

### 3. Analyze
Press **ANALYZE** for the verdict, the risk and edge results, the reasons behind the verdict, regimes and shocks. Press
**OPEN REPORT** for the full one page report, which is also saved as `MQL5\Files\SingleWorld_Report.bmp`.

![Analyze tab](examples/dashboard/03-analyze.png)

---

## What the report shows

| Section | What it tells you |
|---|---|
| **Verdict banner** | One word or phrase: ROBUST (green), RISK TOO HIGH (amber) or NO EDGE (red). |
| **RISK** | Loss per trade, closed drawdown, floating drawdown, worst trade and open risk at the tested size. These depend on lot size. The most losses in a row is shown for information and has no limit. |
| **EDGE** | Trades, profit factor, win rate vs breakeven win rate, wins to cover 1 loss (how many average wins it takes to earn back one average loss), expectancy, shock damage. These don't depend on lot size. The last row estimates what is left of the edge at a higher spread (see *Extra costs*). |
| **Balance chart** | The balance over the test (closed trades), with each market regime shaded and the closed drawdown marked. |
| **Profit by regime** | How the EA did in quiet, trending and high volatility markets. |
| **Shocks** | How many trades were caught in a black swan, the share that closed in profit or loss, and the amounts. |
| **Reasons** | Headed by the verdict: *What stood out* (ROBUST), *Where the risk comes from* (RISK TOO HIGH) or *Where the edge falls short* (NO EDGE). The checks that decided the verdict come first, the furthest past its benchmark at the top, then any other failed checks, then context such as a losing regime. Each line gives its percentage. |
| **NOTICE** | The result comes from one synthetic world (seed shown); retest on more seeds for full coverage. |

Every judged figure sits next to its benchmark. Green means pass, red means fail. Figures that are only information are
black, or amber when extra costs would wipe out the edge.

---

## How the decision is made

One set of rules decides, and the banner, the dashboard and the text report all show the same result. The
benchmarks below are the Standard profiles, which you can change (see *Benchmark profiles*).

| Side | Check | Benchmark |
|---|---|---|
| **Risk** | loss per trade | max 2% of the balance when the trade opened |
| | closed drawdown (balance, closed trades only) | max 20% |
| | floating drawdown (equity, including open trades) | max 20% |
| | worst single trade | max 5% |
| | open risk (the loss if every open position hit its entry stop at once) | max 6% |
| **Edge** | trades | min 30 |
| | profit factor | min 1.20 |
| | win rate | above the breakeven win rate |
| | wins to cover 1 loss | average loss ÷ average win; at most what a profit factor of 1.20 allows at this win rate |
| | expectancy per trade | min +0.10R |
| | shock damage | at least 5 shocks caught, erasing at most 50% of the profit made in normal market time |

- **ROBUST**: edge passes, and risk passes at the tested size.
- **RISK TOO HIGH**: edge passes, but risk fails at the tested size. Every trade is then rescaled to the profile's
  loss-per-trade limit (2% on Standard) and to half of it, and the first reason line states the result: for example
  "Risk passes at 1% per trade (lot 0.02)." or "Risk fails even at 1% per trade". The rescale accounts for the
  broker's minimum lot size.
- **NO EDGE**: edge fails or isn't proven. This wins over a risk failure: when both fail, the verdict is NO EDGE.

### Closed and floating drawdown

An EA can hold large losses open and close them in profit. The balance never shows that, so the report also judges the
**floating drawdown**, taken from *Equity Drawdown Relative* in the MT5 tester report. It has the same limit as the
closed drawdown. MT5 reports only the maximum, so the balance chart can't show when it happened, and the figures at
smaller lot sizes are estimates. If the report doesn't contain it, the row says *not in report* and isn't judged.

### Open risk and stop losses

Open risk is the most the EA would have lost if every position open at one moment had hit its stop, in % of the balance
at that moment. The stops are the ones on the **entry orders** in the tester report. Stops trailed later aren't in the
report, so the real figure is often lower; a gap through the stops would make it higher.

If any trade was opened **without a stop loss**, its loss has no limit, so the check fails and the row shows how many
trades it was. This also applies to EAs that add their stop just after entry or manage it internally.

### Extra costs (spread and slippage)

The last EDGE row answers: is the edge still there if trading costs more than in the test? Every trade is charged an
extra cost and the expectancy is recalculated. By default the extra cost is one typical spread of the world (*Edge at 2x
spread*). Next to it, *gone at 33.6x spread* means the edge would only reach zero if the spread were 33.6 times the one
in the test, so a higher number is better.
For a fixed cost instead, set the Lab input `InpExtraCostPoints` (10 points is 1 pip on a 5 digit forex symbol). The
text report has the full table.

This is an estimate and **never changes the verdict**. It reprices the same trades; a wider spread could also trigger
stops earlier or block entries, which only a retest can show. The spread comes from your broker's bar history, which can
be lower than the spread you really pay.

### Benchmark profiles

The table above shows the **Standard** profiles. Risk appetite differs between traders, so both sides are adjustable.
Pick a profile in the **Risk** and **Edge** drop-downs on the Analyze tab. The report is re-judged instantly, with no
retest, because benchmarks are applied at analysis time.

| Risk profile | Loss per trade | Max drawdown (closed and floating) | Worst trade | Open risk |
|---|---|---|---|---|
| Conservative | 1% | 10% | 3% | 3% |
| **Standard** | 2% | 20% | 5% | 6% |
| Aggressive | 3% | 35% | 8% | 10% |
| Custom | EA inputs | | | |

| Edge profile | Min trades | Min profit factor | Min expectancy | Max shock damage | Min shock hits |
|---|---|---|---|---|---|
| Strict | 50 | 1.40 | +0.20R | 30% | 10 |
| **Standard** | 30 | 1.20 | +0.10R | 50% | 5 |
| Lenient | 20 | 1.05 | +0.02R | 80% | 3 |
| Custom | EA inputs | | | | |

The RISK TOO HIGH rescale uses the risk profile's loss-per-trade limit and to half of it. Every report names the
profiles it was judged against, and a **Custom** profile is flagged as *user-set*, so a shared report always shows
when the benchmarks were hand-picked.

---

## Dashboard reference

**Tab 1: Build World**

| Field | What it does |
|---|---|
| Custom symbol name | Name of the synthetic symbol you pick in the Strategy Tester. |
| Random seed | 0 builds a new random world; reuse a seed to rebuild exactly the same world (**LOAD LAST SEED** fills it in). |
| Lookback bars | How much real history is reshuffled into the world, i.e. how long the test runs. |
| Black swans (% of time) | Share of the test period hit by sudden extreme crashes or spikes (max about 34%). |
| Regime length (% of world) | How long each market regime lasts: 33% gives 3 regimes, 10% gives 10. |
| Warm up days | Real history placed before the world, so indicators are ready from the start. |
| Perturbation mode | How real history is reshuffled. |

**Open world chart** shows the synthetic market with its regime and black swan markers. **DELETE WORLD** removes the
synthetic symbol and all its files.

**Tab 2: Run the Test**: the exact Strategy Tester settings for the world you just built.

**Tab 3: Analyze**

| Button | What it does |
|---|---|
| ANALYZE | Reads `ReportTester-<your account number>.xlsx` and shows the verdict. |
| OPEN REPORT | Opens the one page report in its own window and saves it as an image. |
| USE IN BUILD | Copies a stronger stress setting into tab 1 when the EA dodged most shocks or a regime had too few trades. |
| DELETE RUN | Deletes this test run's files and keeps the world, so you can test the next EA on it. |

All other settings (shock size, regime strength, aftermath length, and so on) are inputs of the Lab EA.

---

## Repository layout

```
MQL5/
├─ Experts/SingleWorld/
│  └─ SingleWorld_Lab.mq5          the tool: dashboard EA (attach this)
└─ Include/SingleWorld/
   ├─ SingleWorldLabDialog.mqh     dashboard UI
   ├─ SingleWorldBuild.mqh         world building, custom symbol, warm-up
   ├─ SingleWorldGenerator.mqh     perturbation, regimes, black swans, M1 expansion
   ├─ SingleWorldXlsx.mqh          .xlsx tester-report reader (zip + DEFLATE, no DLLs)
   ├─ SingleWorldReport.mqh        deal parsing and position rebuilding
   ├─ SingleWorldEvaluator.mqh     stress windows, loss drivers, the decision rules
   ├─ SingleWorldPresent.mqh       the one-page report
   └─ SingleWorldCommon.mqh        shared types, event log, chart markers
examples/
├─ reports/                        example decision reports (one per verdict)
├─ synthetic-world/                regime and black swan charts
└─ dashboard/                      the three dashboard tabs
```

---

## Good to know

- **One world is one sample.** Re test on several seeds before relying on a result. Every report says so.
- **Test on the timeframe you built from.** Price movement inside each bar is synthetic.
- **Save the report with MT5 set to English** (*View → Languages*), so the deal columns are recognised.
- **Magic numbers and position IDs aren't in the tester report.** Positions are rebuilt from the deals, which is exact
  for totals, streaks and stacking.
- **Several MT5 terminals on one PC** share the `Common\Files` folder. Building worlds in two terminals at once
  overwrites each other's copy of `SingleWorld_Events.csv` there; use one terminal at a time.
- **If an EA trades on the real symbol but not the synthetic one,** set the Lab input `InpCloneRealData = true` and
  build again. This publishes *real* price data under the synthetic name. If the EA still won't trade, it refuses
  custom symbols, and no synthetic world can change that. If it does trade, give it more warm up days: some Market EAs
  need long indicator history before their first trade.

---

*Synthetic world: a stress test, not a forecast. Nothing in this repository is financial advice.*
