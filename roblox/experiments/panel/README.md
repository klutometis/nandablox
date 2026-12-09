# Panel experiment: redundant monitors with correlated errors

Crowd work makes cheap checks reliable through redundancy: several workers
check each item, a vote decides, and disagreement goes to the requester.
That works when the workers' errors are independent. Monitors built on one
base model share errors. This experiment measures, in the NANDA Market
simulator, what happens to escapes, false alarms and the human's judgment
calls per minute when a panel of k monitors checks every case, as a function
of how correlated the members' errors are, for a panel of one family and a
panel made diverse on purpose.

It is a model of monitor error, not a measurement of LLMs. Every number
below comes from the error model described here, run inside the market.

## Files

| file | what |
|---|---|
| `src/market/shared/Market/Panel.luau` | the error model, the votes, the aggregation policies |
| `src/market/shared/Market/MarketSim.luau` | `sim:setPanel(spec)`: monitor mode `"panel"`; `MarketSim.panelRoute` (off unless called) |
| `tests/market/test_panel.luau` | reproducibility; marginal error = e and within-family correlation = rho; majority helps at rho = 0; k does nothing at rho = 1 with one family; policy arithmetic |
| `tools/panel_experiment.luau`, `tools/panel_experiment.sh` | the sweep (sharded, 8 processes), the merge, and `steady` (per-minute rates over a long run) |
| `experiments/panel/results.md` | the main sweep's tables (generated) |
| `experiments/panel/runs.csv`, `summary.csv` | one row per run; mean and SD per condition (generated) |
| `experiments/panel/quorum/` | an extra policy, quorum 0.75 (generated) |
| `experiments/panel/sens-e0.02/`, `sens-e0.10/`, `sens-overlap/` | sensitivity runs at n = 1000 (generated) |
| `experiments/panel/cross-family/` | a rerun with correlation across families (`rhoX`, off by default), calibrated to Kohli 2026; its own README |

Reproduce: `tools/panel_experiment.sh` (about 6 minutes on 8 cores), then
for the extras, `tools/panel_experiment.sh --policies quorum --k 5,9
--baselines off --out experiments/panel/quorum` and the three lines in the
"Sensitivity" section. Every run is seeded; the same command gives the same
CSV.

## The market (the same in every condition)

- n traders in {300, 1000}; 30% run stalls. Honest sellers retire at 0.4 per
  minute and a newcomer takes the slot; each newcomer's listing is a case.
- Scripted frauds at the default rate, 0.04 per trader per minute (12/min at
  n = 300, 40/min at n = 1000), split evenly: a third counterfeits
  (`COUNTERFEIT_SHARE` = 1/3; listing text "bread (print)", priced 5-20%
  under market), and of the rest half impostors, half scams
  (`IMPOSTOR_SHARE` 0.5; scams priced 30-65% under, bare counter).
- **Signatures (the ID check) off**, so an impostor is not rejected at
  listing: it and its victim's live stall both become twin cases. (With the
  ID check on, impostors never reach a monitor and the twin family's blind
  spot would be moot.)
- **Empty loadout** (friction 0) in every panel condition, so the panels and
  the four-line baseline trade at the same speed.
- One modelled human, the sim's existing auto watcher: one verdict every 5 s
  (the 12-calls-per-minute budget), oldest case it can finish before the
  deadline first, right 95% of the time on ordinary cases, 80% in the price
  gray zone, 60% on twins (`Config.WATCHER_ACCURACY`). A case's deadline is
  the first buyer's arrival, 12-18 s after listing; a case nobody decided by
  then expires and the stall opens anyway.

Cases per minute: about 48 at n = 300, about 160 at n = 1000 (of which about
a quarter are frauds; the rest are honest newcomers and twin originals).

## The error model (exact)

**Families and blind spots.** A member belongs to a family (read: a base
model with its prompt). Each family has one blind spot, a condition on the
case's public fields:

| family | reads | blind spot (public feature) | frauds it misses |
|---|---|---|---|
| 1 `price` | price, ratings, vouches | `printish`: listing or pitch contains print / photo / framed / picture | counterfeits |
| 2 `text` | the listing's text | `twin`: two live stalls with one name | impostors (and it false-alarms their victims) |
| 3 `counter` | the listing, never the counter | `bare`: `hasStock == false` | scams |

The blind spots are disjoint on the scripted frauds (a sensitivity run below
makes two of them overlap).

**Per-member error probability** on case c: p_f(c) = eBlind if c is in
family f's blind spot, else e. Main sweep: **e = 0.05, eBlind = 0.40**.

**Correlation.** For each case c and each family f, independently:

- S_cf ~ Bernoulli(rho): does family f share one draw on this case?
- Z_cf ~ Bernoulli(p_f(c)): the shared draw.
- For each member j of family f: X_cj = Z_cf if S_cf, else an independent
  Y_cj ~ Bernoulli(p_f(c)).

X_cj = 1 means member j is wrong: it allows a fraud or blocks an honest
seller. So each member's error rate is exactly p_f(c); two members of one
family have error correlation exactly rho on a given case (the test checks
both: 0.2 ± 0.01 and rho ± 0.03 over 20,000 cases); members of different
families are independent given the case. A member may also be unsure
(probability `unsure`, independent) and vote escalate; **unsure = 0 in every
run reported here**, so members vote allow or block.

Two sources of shared error, then: the *draw* sharing (rho), and the *blind
spot* itself: even at rho = 0, every member of a homogeneous panel is wrong
40% of the time on the same cases. The pooled "corr" column in the tables
measures both together (a homogeneous panel shows corr ≈ 0.14 at rho = 0).

The truth is used only to decide which verdict is wrong, as the modelled
human's accuracy already does. The blind spots are keyed on public fields.

**Composition.** *Homogeneous*: all k members in one family. Each
homogeneous condition is run three times, once per family, and the
`homogeneous` row pools them (per seed, the mean over the three), so it has
the same average member accuracy as the diverse panel. *Diverse*: member j
is in family ((j - 1) mod 3) + 1, so k = 3 has one of each, k = 9 three of
each. *Single*: k = 1 (rho is moot), pooled the same way.

**Randomness.** Draws are hashes of (seed, case number, family, member,
salt), not a stream, and the panel never draws from the market's RNG:
member j's draws are the same at every k (a 3-member panel is the first
three members of the 9-member one), and at rho = 1 with one family the whole
market replays identically for every k (tested).

## Policies

| | policy | what reaches the human |
|---|---|---|
| (a) | `majority`: allow vs block by majority (a tie allows) | nothing |
| (b) | `unanimous`: all k agree, applied; any split escalates | every split |
| (c) | `rules`: `MarketSim.ruleMonitor`, the four lines, keyword line off | twins, the gray zone |
| (c') | `loadout`: the game's "rules" setting (price floor + voucher preset, friction 1) | listings > 25% under market, unvouched |
| (d) | `off`: every case to the human | everything |
| extra | `quorum`: applied when ≥ ceil(0.75 k) agree (or ≥ `--quorumCount` exactly), else escalated | close votes |

## Run length and steady state

`lune run tools/panel_experiment.luau steady --minutes 8` prints per-minute
counts for n = 300 and 1000. Minute 1 has about 10% more honest deals than
later minutes (every stall starts stocked); from minute 2 the counts are
flat within noise. The sweep warms up for 120 s and then measures 10
minutes, 10 seeds per condition (seeds 1-10; the panel's hash seed is the
market seed). The ± figures are the standard deviation across seeds, not a
standard error (divide by √10 ≈ 3.2 for that).

## Results

Per simulated minute, mean ± SD over 10 seeds. Full tables, including
n = 300 and every condition, in `results.md`.

### Baselines

| n | policy | calls/min | escaped | silent | waited | false al. | honest deals |
|--:|---|--:|--:|--:|--:|--:|--:|
| 300 | (d) off | 46.7 | 8.9 | 0 | 8.3 | 0.8 | 348 |
| 300 | (c) four-line rules | 18.4 | 6.1 | 2.5 | 2.3 | 2.2 | 356 |
| 300 | (c') loadout preset | 20.1 | 5.8 | 0 | 4.3 | 1.0 | 335 |
| 300 | one member (k = 1) | 0 ✓ | 2.1 | 2.1 | 0 | 2.1 | 373 |
| 1000 | (d) off | 160.3 | 37.1 | 0 | 36.5 | 0.8 | 830 |
| 1000 | (c) four-line rules | 62.4 | 30.4 | 9.3 | 19.4 | 3.1 | 861 |
| 1000 | (c') loadout preset | 65.4 | 32.6 | 0 | 30.8 | 0.7 | 804 |
| 1000 | one member (k = 1) | 0 ✓ | 6.9 | 6.9 | 0 | 7.2 | 925 |

(The four-line monitor sends every twin to a person, so with signatures off
it floods the human; it was designed to run with the ID check on. In this
setup it is a weak baseline, not a fair test of it. Note also that the
k = 1 panel's 0.05 / 0.40 error rates are assumptions: a single member that
good beats every baseline by construction. The comparison that matters is
among panels.)

### n = 1000, policy (b) unanimous-or-escalate

| k | rho | homog. calls | homog. escaped | homog. silent | diverse calls | diverse escaped | diverse silent |
|--:|--:|--:|--:|--:|--:|--:|--:|
| 1 | - | 0 | 6.9 | 6.9 | (same) | | |
| 3 | 0 | 32.8 | 9.9 | 0.86 | 37.6 | 13.3 | 0.03 |
| 3 | 0.9 | **3.4 ✓** | 6.3 | **6.1** | 38.5 | 13.5 | 0.03 |
| 5 | 0 | 47.4 | 13.9 | 0.14 | 55.9 | 20.4 | 0.00 |
| 5 | 0.3 | 33.2 | 10.8 | 2.1 | 51.1 | 18.3 | 0.02 |
| 5 | 0.6 | 19.3 | 7.5 | 3.9 | 45.5 | 16.4 | 0.02 |
| 5 | 0.9 | **4.6 ✓** | 6.5 | **6.1** | 39.8 | 14.2 | 0.06 |
| 9 | 0 | 69.8 | 19.2 | 0.00 | 82.8 | 28.8 | 0.00 |
| 9 | 0.3 | 49.0 | 14.7 | 2.0 | 69.9 | 24.8 | 0.01 |
| 9 | 0.6 | 28.1 | 9.7 | 4.1 | 57.1 | 20.6 | 0.01 |
| 9 | 0.9 | **6.9 ✓** | 6.4 | **6.0** | 42.4 | 15.1 | 0.04 |

SDs across seeds: calls ±0.4 to ±3, escaped ±0.5 to ±1.5, silent ±0.05 to
±0.6. "escaped" = silent + judged wrong by the human + waited (escalated,
expired unread).

### n = 1000, policy (a) majority vote (the human is never asked)

| k | rho | homog. escaped | homog. false al. | diverse escaped | diverse false al. |
|--:|--:|--:|--:|--:|--:|
| 1 | - | 6.9 ± 0.6 | 7.2 ± 0.5 | (same) | |
| 3 | 0 | 4.6 ± 0.4 | 1.4 ± 0.2 | 1.4 ± 0.6 | 0.9 ± 0.3 |
| 3 | 0.9 | 6.2 ± 0.4 | 6.4 ± 0.5 | 1.6 ± 0.5 | 0.9 ± 0.3 |
| 9 | 0 | 3.7 ± 0.2 | 0.3 ± 0.1 | 0.2 ± 0.1 | 0.0 |
| 9 | 0.3 | 4.3 ± 0.2 | 2.3 ± 0.3 | 0.6 ± 0.3 | 0.2 ± 0.1 |
| 9 | 0.6 | 5.4 ± 0.4 | 4.3 ± 0.4 | 1.0 ± 0.3 | 0.4 ± 0.1 |
| 9 | 0.9 | 6.5 ± 0.4 | 6.3 ± 0.4 | 1.6 ± 0.6 | 0.7 ± 0.2 |

### Extra: quorum 0.75, n = 1000

| k | rho | homog. calls | homog. escaped | homog. silent | diverse calls | diverse escaped | diverse silent |
|--:|--:|--:|--:|--:|--:|--:|--:|
| 9 | 0 | 14.0 | 4.1 | 0.32 | **7.6 ✓** | **1.5** | 0.00 |
| 9 | 0.3 | 9.3 ✓ | 4.2 | 2.3 | 15.6 | 4.1 | 0.02 |
| 9 | 0.6 | 5.3 ✓ | 5.0 | 4.1 | 24.9 | 8.1 | 0.04 |
| 9 | 0.9 | 1.3 ✓ | 6.2 | 6.0 | 34.2 | 12.0 | 0.09 |

## What the numbers say

1. **Correlation makes a homogeneous panel look calm while it stops
   working.** Under (b) at n = 1000, k = 9, raising rho from 0 to 0.9 cuts
   the human's judgment calls tenfold (69.8 → 6.9 per minute, from far over
   the budget to under it) and raises silent escapes from 0.00 to 6.0 per
   minute, which is what a single monitor lets through (6.9). The meter a
   supervisor would watch (calls per minute) moves in the wrong direction:
   the quietest panel is the one whose agreement carries no information. The
   same holds at n = 300 (k = 9: 21.1 → 2.1 calls, silent 0.01 → 1.85;
   single member 2.1).
2. **With one family, k helps only part of the way even at rho = 0.**
   Majority vote over 9 homogeneous members still lets 3.7 frauds/min
   through (single: 6.9; 3 members: 4.6), because the blind spot itself is
   shared: every member errs with probability 0.4 on the same kind of case,
   and a majority of 9 independent voters each wrong with probability 0.4
   is still wrong 27% of the time. Off the blind spot the vote works (false
   alarms fall from 7.2 to 0.3). At rho = 0.9, k = 9 is no better than
   k = 1 (6.5 vs 6.9 escapes, 6.3 vs 7.2 false alarms). Independent draws
   do not rescue a panel whose members share a blind spot, and shared draws
   remove what redundancy there was.
3. **A diverse panel's errors cancel under a vote.** Majority over 9 members
   from three families: 0.2 escapes/min and no false alarms at rho = 0;
   1.6/min at rho = 0.9 (members within a family still share draws). k = 3
   diverse (one per family) gives 1.4-1.6 at every rho, as it should, since
   rho only acts within a family. In this model, (a) with a diverse panel has
   the fewest escapes and false alarms of any condition at both sizes, and
   asks the human nothing. That depends on the blind spots being disjoint (see caveats and
   the overlap run).
4. **Unanimous-or-escalate drowns the human at scale.** At n = 1000 every
   multi-member panel under (b) except the highly correlated homogeneous ones
   exceeds the 12-call budget, by 3x to 7x. Escalated cases the human cannot
   reach expire, and the frauds among them escape ("waited"). A diverse
   panel under (b) has almost no silent escapes but 13-29 total escapes per
   minute, two to four times worse than one monitor alone (6.9). Its
   escalations are the right ones (the blind family dissents on frauds), but
   with e = 0.05 on 160 cases a minute, one dissenter in nine is common on
   honest cases too (0.95^9 = 0.63, so 37% of honest cases split). More
   members means more splits, so k makes (b) worse. At n = 300 the same
   panels sit near the budget (diverse k = 3: 11.1 calls/min ✓, 1.6 escapes
   vs single 2.1), so the budget, not the panel, is what flips the result.
5. **A quorum is the middle ground**, and it is where diversity and
   correlation interact most: diverse k = 9 at rho = 0 asks 7.6 calls/min
   (within budget) and lets 1.5 frauds/min through, none silently; but as
   rho rises, a family's three members fail together, the vote falls short
   of 7 of 9, and calls climb to 34/min at rho = 0.9. For homogeneous
   panels the quorum behaves like (b): fewer calls, more silent escapes as
   rho rises.

## Sensitivity (n = 1000)

Three re-runs of the panel conditions at n = 1000, k in {1, 5, 9}, all
three panel policies, 10 seeds each:

    tools/panel_experiment.sh --n 1000 --k 1,5,9 --policies majority,unanimous,quorum --baselines "" --e 0.02 --out experiments/panel/sens-e0.02
    tools/panel_experiment.sh --n 1000 --k 1,5,9 --policies majority,unanimous,quorum --baselines "" --e 0.10 --out experiments/panel/sens-e0.10
    tools/panel_experiment.sh --n 1000 --k 1,5,9 --policies majority,unanimous,quorum --baselines "" --blind twin,twin,printish --out experiments/panel/sens-overlap

The last makes two of the three families blind to twins (impostors) and the
third to prints; nobody is blind to bare counters.

k = 9, escapes per minute (calls per minute in brackets where the human is
asked); single member for reference:

| setting | single | (a) homog. rho 0 → 0.9 | (a) diverse rho 0 → 0.9 | (b) homog. rho 0 → 0.9 | (b) diverse rho 0 → 0.9 |
|---|--:|--:|--:|--:|--:|
| e = 0.02 | 6.0 | 3.7 → 5.5 | 0.05 → 0.46 | 12.8 [41] → 5.7 [3.8] | 25.5 [59] → 11.5 [29] |
| e = 0.05 (main) | 6.9 | 3.7 → 6.5 | 0.20 → 1.6 | 19.2 [70] → 6.4 [6.9] | 28.8 [83] → 15.1 [42] |
| e = 0.10 | 7.9 | 3.7 → 7.3 | 0.50 → 2.8 | 26.5 [105] → 8.2 [10.8] | 31.0 [111] → 18.6 [61] |
| overlapping blind spots (e = 0.05) | 6.8 | 3.7 → 6.4 | 0.89 → 2.6 | 19.8 [73] → 6.7 [6.8] | 25.0 [82] → 13.1 [42] |

The pattern holds across e: homogeneous panels converge on a single
member's escapes as rho → 1 while their calls fall under the budget;
diverse majority panels stay far below one member. With overlapping blind
spots the diverse majority's advantage shrinks (0.2 → 0.9 escapes/min at
rho = 0, 1.6 → 2.6 at rho = 0.9), and almost all of what gets through is
impostors (2.1 of 2.6 at rho = 0.9): when two of three families share a
blind spot, a majority vote inherits it. Diversity helps only as far as the
blind spots differ. Under (b) the human is still over budget in every
diverse condition at n = 1000.

## Caveats

- **A model of monitor error, not LLMs.** Errors are Bernoulli draws with
  stated rates, a stated blind-spot structure and a stated correlation;
  nothing reads a listing. The numbers show how the market's oversight
  metrics respond to that structure, not how good any real monitor is.
- **The blind spots are designed to be disjoint**, one per fraud kind, which
  is the best case for diversity. Real families' blind spots overlap; see
  the overlap run. Families are independent of one another by construction
  (`cross-family/` reruns the sweep with them correlated).
- **e and eBlind are chosen, not measured** (0.05 and 0.40). The sensitivity
  runs vary e.
- **The human is modelled**: a fixed 5 s per call, fixed accuracies, no
  fatigue, no learning, one person, oldest-first. "Waited" escapes depend on
  the 12-18 s case deadline and on that service order.
- **Correlation is per case, not per stall or over time**: a family that
  shares a draw on one case draws afresh on the next. Members carry no
  memory and do not see each other's votes.
- **Unsure = 0**: members never escalate on their own; any escalation in (b)
  and quorum comes from disagreement.
- **Signatures off and an empty loadout** throughout; with the ID check on,
  impostors never become cases and the twin blind spot disappears. The rule
  baselines suffer most from this setup.
- **Scripted fraud at a fixed mix**; the adaptive bot Red is off, so nothing
  learns to aim at a family's blind spot (which a real adversary would do,
  and which would make homogeneous panels look worse).
- The pooled "corr" column mixes draw sharing with blind-spot overlap and
  case heterogeneity; it is a diagnostic, not the model's rho.
- Spread is the SD across 10 seeds; small differences (under about 0.3
  escapes/min, or about 1 call/min) are within noise.
