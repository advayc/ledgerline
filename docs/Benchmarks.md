# Verification and timing notes

Run date 26 December 2026 UTC on an Apple M3 Mac with 16 GB RAM, macOS 27.2.1 and Swift 6.3.3. The machine was shared with other active workloads. Latency can vary with CPU scheduling, thermal state, disk caches and Apple Intelligence availability.

## Local workbook engine

`scripts/bench.sh --public` builds the release CLI, performs one warm-up per workbook, then measures 21 iterations with a monotonic clock. The median uses the middle observation. The p95 is the nearest-rank 95th percentile. The default `scripts/bench.sh` uses just the bundled examples. The optional public mode fetches three [Damodaran models from NYU Stern](https://pages.stern.nyu.edu/~adamodar/New_Home_Page/spreadsh.htm) to the ignored `.work/nyu` directory and checks each against its pinned SHA-256 digest. Nothing is uploaded.

| Operation | Median (ms) | p95 (ms) |
| --- | ---: | ---: |
| Open and audit the clean DCF | 94.10 | 157.43 |
| Trace the price per share | 0.76 | 18.53 |
| Preview a WACC change | 2.65 | 16.68 |
| Run five WACC sensitivities | 1.19 | 11.16 |
| Compare three scenarios | 0.79 | 3.19 |
| Generate a five-year Excel DCF | 54.02 | 103.28 |
| Open, audit, repair, write and verify the exercise | 182.23 | 261.63 |
| Open and audit the simple FCFF workbook | 322.68 | 430.32 |
| Open and audit the expanded FCFF workbook | 414.74 | 629.20 |
| Open and audit the capital structure workbook | 323.37 | 418.34 |

[Complete recorded run](benchmark-run.txt)

Opening includes loading and parsing the Excel package, building the dependency graph and running the first audit. The repair test opens the exercise, prepares fixes, writes a new workbook, parses it back, verifies its contents and reruns the audit. A second audit is a cache hit on the same immutable snapshot. WACC and sensitivity requests start from a loaded model. An edit **preview** excludes applying or persisting the change. DCF creation measures workbook generation in memory.

These timings exclude launching the app, opening Excel, Apple events, user review, speech recognition and language-model inference. The original [Skydive announcement](https://openai.com/index/meet-skydive/) uses an earlier ChatGPT computer-use system as its comparison. That metric cannot establish Ledgerline’s relative speed. There is no matching baseline for a 10× claim or a measured total-cost comparison. The app does not make a paid AI request.

## Correctness checks

- `scripts/check.sh` runs Swift Testing, captures real native panel views, exercises example apply, undo and redo, compares a repaired model with its clean counterpart, imports revised inputs, runs goal seek and checks that an invalid WACC does not produce a file. The connected view used in the captures is simulated.
- Six independent DCF fixtures cover 3, 5 and 10 forecast years and both terminal methods. The tests compare the headline value and 300 sensitivity cells against separately calculated numerical results. A second spreadsheet engine also recalculated the exported example for seven runs covering three scenarios, both methods, WACC changes and a reset. Agreement was within $0.000001 per share on those runs.
- The exercise has one broken reference at `Forecast!F11`, a missing formula at `F15` and an input in place of a formula at `G16`. After restoration, all 218 formulas can be evaluated locally. An independent comparison found exactly three edits, all on the Forecast sheet.
- The [revised example](../Examples/Northlake%20revised.xlsx) changes only `Assumptions!D17` and `Assumptions!G32`. The ordered bridge links 127 changed results to a WACC move from 9.5% to 10% and a 2028 base growth change from 7% to 6%. It prices the equity at $28.27 per share after both changes.
- The pinned [FCFF model](https://pages.stern.nyu.edu/~adamodar/pc/fcffsimpleginzu.xlsx) and [capital structure model](https://pages.stern.nyu.edu/~adamodar/pc/capstru.xlsx) were used for separate one-input edits. A read-only check in openpyxl compared each populated cell’s input or formula, type and number format, along with worksheet order and archive parts. It found only `'Input sheet'!B23` changing from 17.5% to 18% across 17 sheets and `Inputs!B37` changing from 3.9% to 4% across 14 sheets. The edited files were separate copies.
- `scripts/check-public.sh` repeats those edits, imports each change from a newer file, compares both results, tests each archive and verifies the two original file hashes. Run `scripts/build.sh` and `scripts/bench.sh --public` first.
- The release AI test asked for a 50-basis-point hurdle-rate increase, an explanation of implied value per share and a review of the three damaged cells. A fourth request made the agent call its workbook search tool to locate the exit-multiple step. It found `Assumptions!D28` and returned 1. These four single runs took 6.14 s, 3.87 s, 6.50 s and 5.02 s respectively. These are individual observations. The model runs through Apple Foundation Models with greedy generation. Results can vary by OS and language model. Actual text and numbers need review.

### Where Excel remains authoritative

| Pinned public workbook | Formulas evaluated locally | Workbook errors already present |
| --- | ---: | ---: |
| [Simple FCFF](https://pages.stern.nyu.edu/~adamodar/pc/fcffsimpleginzu.xlsx) | 1,224 of 1,231 | 12 |
| [Expanded FCFF](https://pages.stern.nyu.edu/~adamodar/pc/fcffginzu.xlsx) | 829 of 894 | 12 |
| [Capital structure](https://pages.stern.nyu.edu/~adamodar/pc/capstru.xlsx) | 715 of 1,052 | 0 |

The public FCFF files already contain Excel errors on an industry reference sheet. A finding is a prompt to check the source. The audit can recognize dependency cycles without reproducing an iterative solver. Unsupported expressions and unverified balances need Excel recalculation. Examples of limits include some lookup modes, wildcard criteria, volatile or indirect references, external workbooks, sparse names, whole-column ranges and data tables. Structural traces are conservative and can include inactive IF branches.

The engine follows documented spreadsheet conventions for [dates](https://support.microsoft.com/en-us/excel/functions/date-function), [Excel date systems](https://support.microsoft.com/en-us/excel/date-systems-in-excel), [monthly rollovers](https://support.microsoft.com/en-us/excel/functions/eomonth-function), [conditional aggregation](https://support.microsoft.com/en-us/excel/functions/sumifs-function), [VLOOKUP](https://support.microsoft.com/en-us/excel/functions/vlookup-function), [XNPV](https://support.microsoft.com/en-us/excel/functions/xnpv-function) and [XIRR](https://support.microsoft.com/en-us/excel/functions/xirr-function). The supported subset rejects cases it cannot reliably evaluate.

### Live and voice verification

The Excel AppleScript compiled against Microsoft Excel 16.118.1. Tests exercise mixed Apple event responses, shapes, wrong-workbook protection and selection boundaries. The Mac was locked during the live test. Excel opened the generated file but Automation access was not confirmed. Live read, navigation, edit, recalculation, stale-write refusal and live undo remain unverified. The microphone and end-to-end speech recognizer were not tested. Spoken-number parsing was tested with text.

The optional `scripts/test-excel.sh` launches the debug app, asks for Automation access and uses a unique generated workbook. After a successful test it closes only that fixture without saving. It does not quit Excel. A production install may ask separately for its own access.

## A fair comparison

Use identical copies of the same file on the same Mac. Compare already-open model to already-open model and cold launch to cold launch. Submit the same typed request to each tool, use the same approval rules and stop the clock only when the same verified result is visible. Include model latency, retries, unexpected changes and failed outputs. Alternate tool order across at least 20 trials. Report success rates, medians and p95, with preview and committed-edit timings separate. Compare subscription allocation and metered usage over the same number of successful tasks.
