# Quorum 6 of 9 (cross-family rerun, follow-up)

In `../README.md` the 0.75 quorum (7 of 9) lost the diverse panel's
advantage at Kohli-level correlation (rhoX = 0.53): the shared draw makes a
blind family's three members fail together, the other six agree, and 6 of 9
falls one short of 7, so the case goes to the human. This follow-up lowers
the threshold to 6 of 9.

## The threshold, exactly

The quorum needs ceil(q·k) agreeing members (`Panel.quorumNeed`, computed as
`ceil(q·k − 1e-9)`). For q = 2/3 in floating point that gives 6, but
q = 0.6667 gives 7 (6.0003 rounds up). So there is a new integer option:
`quorumCount` in the panel spec, `--quorumCount` in the tool. It is unset by
default, and then nothing changes. When it is set it *is* the threshold:
allow (block) iff at least quorumCount members vote allow (block) and they
outnumber the other side; otherwise escalate. `Panel.spec` rejects
non-integers and values outside 1..k. Tests cover these cases (the panel
test "quorumCount is an exact integer threshold").

Verified in the simulator, not just in `aggregate`: over 10 minutes of a
diverse k = 9 market at rhoX = 0.53, `quorumCount = 6` decided cases with as
few as 6 members agreeing and escalated only when the larger side had at
most 5. `quorumCount = 7` and the default 0.75 decided at 7 or more and
escalated at 6. As a further check, the `--quorumCount 7` reference runs
(`ref-7of9/`, `ref-7of9-offblind/`) equal the 0.75 rows of `../summary.csv`
and `../scope-offblind/summary.csv` exactly, all 160 runs cell for cell.
**Effective threshold for this sweep: 6 of 9.**

## Runs

From `roblox/` (each line about a minute on 8 cores):

    C='--n 1000 --k 9 --rho 0,0.9 --policies quorum --baselines ""'
    tools/panel_experiment.sh $C --rhoX 0,0.53 --quorumCount 6 --out experiments/panel/cross-family/quorum6
    tools/panel_experiment.sh $C --rhoX 0,0.53 --quorumCount 7 --out experiments/panel/cross-family/quorum6/ref-7of9
    tools/panel_experiment.sh $C --rhoX 0.53 --rhoXScope offBlind --quorumCount 6 --out experiments/panel/cross-family/quorum6/offblind
    tools/panel_experiment.sh $C --rhoX 0.53 --rhoXScope offBlind --quorumCount 7 --out experiments/panel/cross-family/quorum6/ref-7of9-offblind

The market, error model, warm-up (120 s), measurement (10 minutes) and seeds
(1-10) are as in `../README.md`.

## Results (n = 1000, k = 9, per minute, mean ± SD over 10 seeds)

✓ = within the human's budget of 12 calls/min.

| need | panel | rho | rhoX | calls | escaped | silent | false al. |
|--:|---|--:|--:|--:|--:|--:|--:|
| 7 | homog. | 0 | 0 | 14.0 ± 0.8 | 4.05 ± 0.61 | 0.32 ± 0.11 | 0.50 ± 0.12 |
| 6 | homog. | 0 | 0 | 6.8 ± 0.4 ✓ | 2.57 ± 0.21 | 1.24 ± 0.23 | 0.49 ± 0.09 |
| 7 | homog. | 0 | 0.53 | 6.3 ± 0.6 ✓ | 4.76 ± 0.37 | 3.61 ± 0.46 | 4.31 ± 0.35 |
| 6 | homog. | 0 | 0.53 | 3.1 ± 0.4 ✓ | 4.71 ± 0.33 | 4.18 ± 0.29 | 4.06 ± 0.39 |
| 7 | homog. | 0.9 | 0 | 1.3 ± 0.2 ✓ | 6.16 ± 0.41 | 5.98 ± 0.43 | 6.42 ± 0.38 |
| 6 | homog. | 0.9 | 0 | 0.6 ± 0.2 ✓ | 6.28 ± 0.54 | 6.21 ± 0.53 | 6.33 ± 0.52 |
| 7 | homog. | 0.9 | 0.53 | 0.6 ± 0.1 ✓ | 6.41 ± 0.31 | 6.35 ± 0.30 | 6.53 ± 0.49 |
| 6 | homog. | 0.9 | 0.53 | 0.3 ± 0.1 ✓ | 6.43 ± 0.37 | 6.40 ± 0.37 | 6.68 ± 0.55 |
| 7 | diverse | 0 | 0 | 7.6 ± 0.5 ✓ | 1.51 ± 0.40 | 0.00 ± 0.00 | 0.17 ± 0.15 |
| 6 | diverse | 0 | 0 | 1.0 ± 0.2 ✓ | 0.14 ± 0.13 | 0.01 ± 0.03 | 0.01 ± 0.03 |
| 7 | diverse | 0 | 0.53 | 12.3 ± 1.4 | 4.65 ± 1.06 | 1.05 ± 0.34 | 3.64 ± 0.69 |
| 6 | diverse | 0 | 0.53 | **0.5 ± 0.2 ✓** | **1.17 ± 0.28** | 1.10 ± 0.28 | 3.30 ± 0.43 |
| 7 | diverse | 0.9 | 0 | 34.2 ± 2.5 | 11.97 ± 1.85 | 0.09 ± 0.10 | 0.53 ± 0.23 |
| 6 | diverse | 0.9 | 0 | 1.1 ± 0.3 ✓ | 1.47 ± 0.45 | 1.33 ± 0.36 | 0.73 ± 0.16 |
| 7 | diverse | 0.9 | 0.53 | 24.0 ± 1.2 | 9.37 ± 0.94 | 1.11 ± 0.31 | 4.01 ± 0.47 |
| 6 | diverse | 0.9 | 0.53 | 0.6 ± 0.1 ✓ | 1.63 ± 0.37 | 1.60 ± 0.36 | 3.75 ± 0.41 |

With the common draw kept off members in their blind spot (`rhoXScope =
offBlind`, rhoX = 0.53):

| need | panel | rho | calls | escaped | silent | false al. |
|--:|---|--:|--:|--:|--:|--:|
| 7 | homog. | 0 | 13.0 ± 0.8 | 4.41 ± 0.47 | 1.10 ± 0.12 | 3.80 ± 0.39 |
| 6 | homog. | 0 | 6.5 ± 0.3 ✓ | 3.39 ± 0.34 | 2.15 ± 0.21 | 3.70 ± 0.42 |
| 7 | diverse | 0 | 4.9 ± 0.7 ✓ | 1.97 ± 0.48 | 0.93 ± 0.30 | 3.37 ± 0.33 |
| 6 | diverse | 0 | 0.5 ± 0.2 ✓ | 1.17 ± 0.28 | 1.10 ± 0.28 | 3.30 ± 0.43 |
| 7 | diverse | 0.9 | 25.1 ± 1.4 | 9.80 ± 1.12 | 0.52 ± 0.18 | 3.76 ± 0.33 |
| 6 | diverse | 0.9 | 0.6 ± 0.1 ✓ | 1.63 ± 0.37 | 1.60 ± 0.36 | 3.75 ± 0.41 |

The diverse 6-of-9 rows are identical under both scopes, and that follows
from the model. A blind family is three members, so under 6 of 9 the six
sighted members decide alone whenever they agree. When the common draw fires
they get the same U against the same e, so they always agree, and the scope
only changes what the three blind members do.

## What it shows

1. **At rhoX = 0.53 the 6-of-9 diverse quorum beats the homogeneous one on
   escapes and stays well under the call budget:** 1.17 escapes/min against
   4.71 (homogeneous 6 of 9) or 4.76 (homogeneous 7 of 9), at 0.5 calls/min.
   The same holds at rho = 0.9 (1.63 vs 6.43). Its false alarms match the
   homogeneous panel's (3.30 vs 4.06).
2. **But 6 of 9 is nearly majority vote.** With no members voting unsure, it
   escalates only on 5-4 splits. Its rhoX = 0.53 numbers (1.17 escaped, 1.10
   silent, 3.30 false alarms) match the diverse majority's in `../` (1.15,
   1.15, 3.29). Almost every escape is silent, and the human sees almost
   nothing. Whatever the quorum was buying (sending close calls to a person),
   it buys very little here.
3. **What it costs at rhoX = 0, compared with 7 of 9.** For the diverse panel,
   nothing measurable: calls 7.6 → 1.0, escapes 1.51 → 0.14, silent
   0.00 → 0.01, false alarms 0.17 → 0.01. With independent families a 6-3
   split is almost always right, and sending it to the human (who is slow
   and errs) cost more than it saved. For the homogeneous panel it trades
   calls for silence: calls 14.0 → 6.8, escapes 4.05 → 2.57, but silent
   escapes rise 0.32 → 1.24, with false alarms unchanged (0.50 → 0.49).
4. **Within-family correlation no longer sinks the diverse quorum.** At
   rho = 0.9, rhoX = 0, 7 of 9 asked 34.2 calls/min and let 12.0 escapes/min
   through (the same bloc failure: a blind family's three correlated
   members). 6 of 9 asks 1.1 and lets 1.47 through.
