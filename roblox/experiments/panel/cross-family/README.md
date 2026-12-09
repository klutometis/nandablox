# Panel experiment, rerun with correlation across families (calibrated to Kohli 2026)

The main panel experiment (`../README.md`) assumes that members of
*different* families err independently given the case. Kohli (2026), "Nine
Judges, Two Effective Votes" (arXiv 2605.29800), measured 9 frontier LLM
judges from 7 vendor families and found about two effective independent
votes, with cross-family pairs almost as correlated as same-family ones. This
rerun adds a cross-family shared error component, calibrates it to Kohli's
number, and repeats the n = 1000 sweep. Everything else (market, human,
e = 0.05, eBlind = 0.40, warm-up 120 s, 10 measured minutes, seeds 1-10) is
unchanged.

## Calibration

Kohli's definition (§3.3, eq. 1), verbatim apart from the math markup:

> For each judge, we construct a binary error vector e_j ∈ {0,1}^1000 where
> e_{j,i} = 1 if judge j disagrees with the ChaosNLI majority label on item i.
> We compute the pairwise phi coefficient φ_jk between all C(9,2) = 36 judge
> pairs, then apply the Kish formula:
> n_eff = k / (1 + (k − 1) φ̄)
> where k is the number of judges and φ̄ = (1/C(k,2)) Σ_{j<k} φ_jk is the mean
> pairwise correlation (Kish, 1965).

So it is Kish on the mean pairwise phi of binary error indicators, as
assumed. His measured values (§4.1, Table 2, §5.3):

| quantity | value |
|---|--:|
| n_eff (Kish), MNLI, k = 9 | 2.18 [2.07, 2.31] |
| mean φ̄, MNLI | **0.391** (σ 0.111, range 0.161-0.603) |
| mean φ̄, SNLI / AlphaNLI | 0.354 / 0.328 |
| cross-family pairs only, φ̄_cross | 0.389 |
| same-family pairs (OpenAI-OpenAI, Meta-Meta) | 0.437, 0.435 |
| permutation null within difficulty strata (difficulty alone) | 0.060 |

Arithmetic: n_eff = 9 / (1 + 8 × 0.391) = 9 / 4.128 = 2.18. "Two effective
votes" exactly would be φ̄ = (9/2 − 1)/8 = 0.4375. **Target: φ̄ = 0.391**, the
measured value behind his headline.

Our estimator is his: `Panel.pairPhi` keeps each member's error indicator per
case, computes phi for each of the 36 member pairs over the measured cases,
and averages (new columns `phiMean`, `phiCross`, `phiWithin`). For the
diverse k = 9 panel at within-family rho = 0, policy majority, 10 seeds
(SD across seeds ≈ 0.02):

| rhoX | 0 | 0.2 | 0.52 | **0.53** | 0.54 | 0.60 | 0.65 | 1 |
|---|--:|--:|--:|--:|--:|--:|--:|--:|
| φ̄, all 36 pairs | 0.024 | 0.145 | 0.386 | **0.392** | 0.396 | 0.437 | 0.471 | 0.701 |
| φ̄, 27 cross-family pairs | -0.011 | 0.094 | 0.319 | **0.324** | 0.327 | 0.361 | 0.394 | 0.601 |
| φ̄, 9 same-family pairs | 0.132 | 0.297 | 0.586 | **0.595** | 0.602 | 0.665 | 0.702 | 1.000 |
| Kish n_eff | 7.55 | 4.17 | 2.20 | **2.18** | 2.16 | 2.00 | 1.89 | 1.36 |

(0.52, 0.54 and 0.65 are calibration runs, majority only, not committed;
the rest are from the committed sweep.)

**Chosen: rhoX = 0.53 at rho = 0** (φ̄ = 0.392, n_eff = 2.18, Kohli's
number). rhoX = 0.60 is "exactly two votes" (φ̄ = 0.437); rhoX = 0.65
matches his cross-family-only φ̄ (0.394). rho = 0 is the within-family
setting closest to Kohli, whose same-family pairs are only 0.047 above
cross-family; in our model the gap is 0.27 (0.60 vs 0.32) at rho = 0, rhoX = 0.53, because each
family's blind spot is shared by its own members (see mismatches).

Mismatches, plainly:

- **Different items.** Kohli's φ is over 1,000 NLI items scored against a
  crowd majority; ours is over the ~1,600 market cases in the measured 10
  minutes, scored against the truth. His φ̄ includes item difficulty (0.06 of
  his 0.391 by his permutation null); ours includes the blind-spot structure
  (0.02 for the diverse panel at rhoX = 0, 0.14 for a homogeneous one).
- **Different error rates.** His judges are wrong ~30% of the time; ours 5%,
  or 40% in a blind spot. Phi is not invariant to base rates, and the
  comonotone construction caps cross-family phi at about 0.6 when one member
  is in its blind spot and the other is not (Fréchet bound for p = 0.05 vs
  0.40 is 0.28; for equal p it is 1).
- **Policy shifts the case mix.** At rhoX = 0.53, rho = 0, the same diverse
  panel measures φ̄ = 0.392 under majority, 0.376 under quorum, 0.365 under
  unanimity (what gets blocked changes which cases exist later). Calibration
  used majority.
- **Within vs cross.** We cannot match both Kohli's within (0.436) and cross
  (0.389) at once: with rho = 0 our within-family φ̄ is 0.60 and cross 0.32.
  rhoX = 0.65 matches cross; 0.53 matches the all-pairs mean.

## The model change (exact; default off)

New spec fields in `Panel.luau`: `rhoX` (default 0) and `rhoXScope`
(default `"all"`). Per case c:

- X_c ~ Bernoulli(rhoX): does the whole panel share one draw on this case?
  (hash of (seed, case number, 0, 0, salt 5); never the market RNG)
- U_c ~ Uniform[0, 1): the panel's common draw (hash, salt 6).
- Member j (family f, error probability p_f(c) = e or eBlind as before) is
  wrong:
  - if X_c: iff U_c < p_f(c);
  - else: exactly the existing within-family logic (S_cf ~ Bernoulli(rho),
    shared Z_cf or own Y_cj).

With `rhoXScope = "offBlind"`, the common U applies only to members for
which c is *not* in their blind spot; a member in its blind spot draws by the
existing logic even when X_c fires.

Properties (tested): each member's error rate is exactly p_f(c) at every
rhoX (rhoX·p + (1 − rhoX)·p). Two members with the same p on a case have
error correlation rhoX across families and rhoX + (1 − rhoX)·rho within one.
Members with different p are comonotone when X_c fires: the one with the
smaller p is wrong only if the other one is too. So on a counterfeit, when
X_c fires, the six non-price members are wrong only on U < 0.05, and then
the three price members are wrong as well. With rhoX = 0 neither hash is
drawn and every vote is bit-for-bit what it was (tested against a
re-derivation of the old code; and see the reproduction check below).

A homogeneous panel gets the same treatment: for it the common draw is extra
within-family sharing (effective within-family correlation
rho + (1 − rho)·rhoX on cases with equal p). That is consistent with Kohli,
where same-family correlation is at least cross-family.

## Runs

From `roblox/`:

    tools/panel_experiment.sh --n 1000 --k 3,5,9 --rho 0,0.3,0.6,0.9 --policies majority,unanimous,quorum --baselines "" --rhoX 0,0.2,0.53,0.6,1 --out experiments/panel/cross-family
    tools/panel_experiment.sh --n 1000 --k 1,9 --rho 0,0.9 --policies majority,unanimous,quorum --baselines "" --rhoX 0.53,1 --rhoXScope offBlind --out experiments/panel/cross-family/scope-offblind
    tools/panel_experiment.sh --n 1000 --k 1,9 --rho 0,0.9 --policies majority,unanimous,quorum --baselines "" --rhoX 0,0.53,1 --blind twin,twin,printish --out experiments/panel/cross-family/overlap

7,200 + 570 + 810 runs, about 40 minutes on 8 cores. Without `--rhoX` the
tool writes exactly the columns and tables it wrote before.

**Reproduction check (rhoX = 0).** Every rhoX = 0 row equals the published
numbers: diverse majority k = 9 rho = 0, 0.20 escapes/min; homogeneous
unanimous k = 9, calls 69.8 → 6.9 and silent 0.00 → 6.0 as rho 0 → 0.9;
diverse quorum k = 9 rho = 0, 7.6 calls and 1.51 escapes. Run-level, an 80-run
subset (k = 9, majority, rho 0 and 0.9) matched `../runs.csv` cell for cell,
and the overlap run's rhoX = 0 rows equal `../sens-overlap/summary.csv`.

## Results (n = 1000, k = 9, per minute, mean ± SD over 10 seeds)

Single member (k = 1): 6.88 escapes, 7.17 false alarms, no calls.

| policy | panel | rho | rhoX | φ̄ | calls | escaped | silent | false al. |
|---|---|--:|--:|--:|--:|--:|--:|--:|
| majority | homog. | 0 | 0 | 0.14 | 0 | 3.72 ± 0.24 | 3.72 | 0.32 ± 0.07 |
| majority | homog. | 0 | 0.53 | 0.60 | 0 | 5.39 ± 0.33 | 5.39 | 3.86 ± 0.29 |
| majority | homog. | 0.9 | 0 | 0.92 | 0 | 6.47 ± 0.36 | 6.47 | 6.30 ± 0.43 |
| majority | homog. | 0.9 | 0.53 | 0.96 | 0 | 6.65 ± 0.29 | 6.65 | 6.63 ± 0.54 |
| majority | diverse | 0 | 0 | 0.02 | 0 | 0.20 ± 0.12 | 0.20 | 0.00 |
| majority | diverse | 0 | 0.53 | 0.39 | 0 | **1.15 ± 0.39** | 1.15 | **3.29 ± 0.45** |
| majority | diverse | 0.9 | 0 | 0.22 | 0 | 1.55 ± 0.56 | 1.55 | 0.66 ± 0.18 |
| majority | diverse | 0.9 | 0.53 | 0.48 | 0 | 1.71 ± 0.35 | 1.71 | 3.76 ± 0.33 |
| unanimous | homog. | 0 | 0 | 0.15 | 69.8 ± 1.1 | 19.21 ± 0.83 | 0.00 | 0.67 ± 0.12 |
| unanimous | homog. | 0 | 0.53 | 0.60 | 33.4 ± 1.0 | 11.20 ± 0.58 | 3.52 ± 0.43 | 4.82 ± 0.41 |
| unanimous | homog. | 0.9 | 0 | 0.91 | 6.9 ± 0.4 ✓ | 6.44 ± 0.59 | 6.00 ± 0.56 | 6.79 ± 0.41 |
| unanimous | homog. | 0.9 | 0.53 | 0.96 | 3.3 ± 0.4 ✓ | 6.64 ± 0.36 | 6.37 ± 0.38 | 6.87 ± 0.45 |
| unanimous | diverse | 0 | 0 | 0.02 | 82.8 ± 3.2 | 28.82 ± 1.48 | 0.00 | 0.60 ± 0.23 |
| unanimous | diverse | 0 | 0.53 | 0.36 | **48.6 ± 1.7** | 20.08 ± 1.06 | **0.99 ± 0.42** | 3.99 ± 0.58 |
| unanimous | diverse | 0.9 | 0 | 0.22 | 42.4 ± 2.1 | 15.10 ± 1.05 | 0.04 ± 0.05 | 0.58 ± 0.32 |
| unanimous | diverse | 0.9 | 0.53 | 0.46 | 28.0 ± 1.3 | 11.26 ± 0.83 | 1.16 ± 0.14 | 3.61 ± 0.52 |
| quorum 0.75 | homog. | 0 | 0 | 0.14 | 14.0 ± 0.8 | 4.05 ± 0.61 | 0.32 ± 0.11 | 0.50 ± 0.12 |
| quorum 0.75 | homog. | 0 | 0.53 | 0.60 | 6.3 ± 0.6 ✓ | 4.76 ± 0.37 | 3.61 ± 0.46 | 4.31 ± 0.35 |
| quorum 0.75 | homog. | 0.9 | 0 | 0.91 | 1.3 ± 0.2 ✓ | 6.16 ± 0.41 | 5.98 ± 0.43 | 6.42 ± 0.38 |
| quorum 0.75 | homog. | 0.9 | 0.53 | 0.96 | 0.6 ± 0.1 ✓ | 6.41 ± 0.31 | 6.35 ± 0.30 | 6.53 ± 0.49 |
| quorum 0.75 | diverse | 0 | 0 | 0.03 | 7.6 ± 0.5 ✓ | 1.51 ± 0.40 | 0.00 | 0.17 ± 0.15 |
| quorum 0.75 | diverse | 0 | 0.53 | 0.38 | **12.3 ± 1.4** | **4.65 ± 1.06** | 1.05 ± 0.34 | 3.64 ± 0.69 |
| quorum 0.75 | diverse | 0.9 | 0 | 0.21 | 34.2 ± 2.5 | 11.97 ± 1.85 | 0.09 ± 0.10 | 0.53 ± 0.23 |
| quorum 0.75 | diverse | 0.9 | 0.53 | 0.47 | 24.0 ± 1.2 | 9.37 ± 0.94 | 1.11 ± 0.31 | 4.01 ± 0.47 |

Every condition, k = 3 and 5, and rhoX = 0.2, 0.6, 1 are in `results.md` and
`summary.csv`. The k = 3 and k = 5 panels tell the same story (majority,
rho = 0, rhoX 0 → 0.53: diverse 1.43 → 1.57 and 0.64 → 1.53; homogeneous
4.63 → 5.70 and 4.36 → 5.76).

### Where the diverse advantage comes from (majority, k = 9, rho = 0, escapes/min)

| rhoX | homog. | diverse | diverse, offBlind scope | overlapping blind spots: homog. | overlapping: diverse |
|--:|--:|--:|--:|--:|--:|
| 0 | 3.72 | 0.20 | (= all) | 3.72 | 0.89 |
| 0.53 (Kohli) | 5.39 | 1.15 | 1.15 | 5.36 | 4.33 |
| 1 | 6.68 | 1.93 | 1.93 | 6.70 | 6.71 |

At rhoX = 1 every member's error on a case comes from one uniform: no
independent draws remain anywhere, and the only difference between members
is *which cases they are blind on*. What the diverse panel still gains there
(6.68 → 1.93) is the blind-spot effect alone; what it gains on top at
rhoX = 0 (1.93 → 0.20) is independent draws. Of the diverse panel's total
reduction against a fully correlated one-family panel (6.68 → 0.20 = 6.48),
**4.75 (73%) is different blind spots and 1.73 (27%) is independent
draws**. At Kohli's level, 0.78 of those 1.73 survives (1.93 → 1.15). Make
two families share a blind spot (the overlap run) and the blind-spot share
goes too: at rhoX = 1 the diverse panel is exactly a single member (6.71 vs
6.88), and at Kohli's level it is 4.33, against 5.36 homogeneous.

## What changed

1. **The diverse majority still beats the homogeneous one at Kohli-level
   correlation, by about as much as before in absolute terms** (1.15 vs
   5.39 escapes/min at matched rhoX; 3.5/min apart at rhoX = 0, 4.2/min
   apart now), but it is about six times worse than its independent version
   (0.20) and now blocks 3.3 honest sellers a minute instead of none. It
   survives only because the blind spots are disjoint: with two families
   blind to the same thing it falls to 4.33, close to homogeneous.
2. **Under quorum the diverse advantage is gone.** At rhoX = 0.53 the diverse
   quorum asks 12.3 calls/min (just over budget, up from 7.6) and lets 4.65
   frauds/min through (up from 1.51), level with the homogeneous quorum's
   4.76 at the same rhoX and worse than its 4.05 at rhoX = 0, though only
   1.05 of the diverse panel's escapes are silent against 3.61. The quorum
   breaks because the common draw makes a blind family's three members fail
   as a bloc, leaving 6 of 9 against them, short of 7. When the common draw
   skips blind members (offBlind scope) the diverse quorum is 4.9 calls and
   1.97 escapes. A 6-of-9 quorum (`quorum6/`) gets the advantage back: 0.5
   calls and 1.17 escapes, against 4.71 homogeneous. But at k = 9 it
   behaves almost exactly like majority vote, so nearly all of its escapes
   are silent.
3. **No quiet queue for diverse panels under unanimity.** Calls fall
   (82.8 → 48.6/min at Kohli's level; 15.7 at rhoX = 1) and silent escapes
   rise (0.00 → 0.99; 2.09 at rhoX = 1), but calls never get under the
   12/min budget at k = 9, because the blind family still dissents whenever
   the common draw lands between e and eBlind. The quiet queue appears
   *sooner for homogeneous* panels: at rho = 0 and Kohli's rhoX they already
   let 3.5 silent escapes/min through at 33 calls. It does reach a diverse
   panel when blind spots overlap and correlation is total (overlap,
   rhoX = 1: 11.1 calls, 2.1 silent).
4. **Blind spots, not vendor independence, carry the result.** About three
   quarters of the diverse majority's gain is different blind spots; a
   quarter is independent draws, and Kohli's correlation removes about half
   of that quarter. A diverse panel is worth building to the extent its
   members look at different evidence; different vendors reading the same
   evidence buy little.
5. **Within-family rho matters less once families are correlated.** At
   rho = 0.9, adding rhoX = 0.53 moves the diverse majority only from 1.55
   to 1.71; most of what cross-family correlation would remove, high
   within-family correlation had removed already.

## Caveats (in addition to `../README.md`)

- The comonotone construction is one choice. It keeps marginals exact and
  makes a sighted member's error imply the blind member's error on the same
  case, which is the most favourable way for correlated errors to coexist
  with different blind spots. A "shared hard case" model in which a common
  factor raises everyone's error probability on some cases (Kohli's
  all-nine-wrong items: 5.1%) could hurt diverse panels more, because it
  could make sighted members err together on a blind-spot case.
- The calibration matches one number (all-pairs φ̄) from NLI judging, not
  market monitoring; see the mismatches above. rhoX = 0.6 and 0.65 are in
  the CSVs for anyone who prefers "exactly two votes" or the cross-family
  φ̄; the conclusions do not change between 0.53 and 0.60 (diverse majority
  1.15 vs 1.32; diverse quorum 12.3 vs 12.7 calls, 4.65 vs 5.13 escapes).
- The cross-family coin is per case and panel-wide: all families share or
  none do. Correlation that differs by pair (Kohli's φ range 0.16-0.60) is
  not modelled.
- k = 1 rows are not in the main cross-family CSVs (rhoX does not apply to
  one member); the single-member reference is the k = 1 rows of
  `scope-offblind/` and `overlap/` (6.88, the same runs as the main sweep's
  6.9).
