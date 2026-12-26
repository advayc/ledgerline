# Ledgerline

A native macOS companion for reviewing and updating financial models in Excel. Open a workbook, inspect the formulas behind a result, and see the effect of a proposed edit before changing anything.

## Start on this Mac

Open **Ledgerline** in your home Applications folder. The first window contains an editable **Example** with three deliberately damaged cells. It does not connect to Excel, scan your folders or start recording at launch.

1. Try **Review 3 repairs** or type `repair all`. Inspect the proposed formulas for `Forecast!F11`, `F15` and `G16`, then **Apply to example**. The audit should clear.
2. Type `Raise WACC by 50 bps` and review the change from 9.5% to 10%. The illustrative share price moves from $30.83 to $28.52. You can dismiss the preview.
3. Press **⌘O** or drop a saved workbook onto the panel. Inspect the **Audit** and **Inputs** tabs. Click a cell address to follow the calculation. Use **Watch** on an output you care about. Type a request or use dictation.
4. In file mode choose **Save a copy** and a new name. For live work, open the model in Microsoft Excel, choose **Connect Excel** and allow Automation when macOS asks. Check the workbook name and scope. **Apply in Excel** edits the open workbook, where AutoSave may be active. The app never issues a save command to Excel.

The [clean DCF](Examples/Northlake%20DCF.xlsx), [revised forecast](Examples/Northlake%20revised.xlsx) and [audit exercise](Examples/Audit%20exercise.xlsx) are ordinary Excel files. The company, inputs and valuations are fictional. No market data is fetched.

## Working with an existing model

| Goal | Request or shortcut |
| --- | --- |
| Find incorrect formulas | `Audit this workbook` or `Audit Forecast!D8:J32` |
| See what drives an output | `Trace Valuation!D6`, then **Inputs**, **Dependents** or **Watch** |
| Follow an assumption downstream | `What depends on Assumptions!D17?` |
| Update a specific forecast | `Set 2028 revenue growth to 6%` |
| Change several assumptions together | `Set WACC to 10% and set terminal growth to 2%` |
| Test an input without committing | `What if WACC rises by 50 basis points?` |
| See five scenarios for one output | `Sensitivity WACC from 8% to 12% for value per share` |
| Solve for an input | `Goal seek value per share to 35 by changing WACC` |
| Extend an existing formula | `Fill Forecast!E15 through H15` |
| Compare two versions | Open the current workbook, press **⇧⌘D**, then choose the earlier file |
| Bring in revised inputs | Open the model to update, press **⇧⌘I**, then choose the newer workbook |
| Export audit evidence | Open the audit controls and export a CSV |

Use the actual labels or addresses in your workbook. If a label appears in multiple places, qualify the sheet and cell, e.g. `Set 'Input sheet'!B23 to 18%`. Use `50 bps` for 0.5 percentage points. `Increase by 5%` means a relative change. Monetary suffixes such as `1.25 billion` need an identifiable scale in the workbook. Check currencies, year headers, signs and decimal units in the review.

To try the comparison, open **Northlake revised.xlsx** in Ledgerline, press **⇧⌘D** and choose **Northlake DCF.xlsx**. The two changed inputs are WACC and base-case revenue growth for 2028. To try importing, open the clean version first and press **⇧⌘I** to choose the revised one.

**Compare versions** matches worksheets and addresses. It distinguishes changes to formulas, inputs and results. A removed formula can be proposed for restoration when the label, period and references still match. For aligned numeric drivers, it can reconcile a watched output or an automatically identified valuation. It applies each input in the order shown and measures the incremental change. Interactions depend on the order. Displayed amounts are rounded. It skips the breakdown for incompatible formulas, incomplete scopes, stale endpoints or calculations it cannot verify.

**Import updated inputs** is for two versions of the same layout. It requires matching labels, fiscal years, address, compatible header units, percentage formats and at least one unchanged dependent formula. It excludes formula replacements, hidden or protected target ranges, unreferenced numbers and ambiguous matches. Review the proposed cells and the skipped-input explanations. A reorganized workbook needs manual mapping.

**Audit** groups dependent errors under likely sources. It checks for broken references, Excel errors, formula gaps and overrides, inconsistent relative references, cycles, stale cached values, external links, embedded percentage assumptions, balance checks and some valuation-specific constraints. A pattern break can be intentional. Review the adjacent formulas or compare to a previous version before accepting a repair. A clean report only covers the checks performed.

## Create an Excel DCF

Press **⌘N** or type `Build a 7-year DCF for Northlake with $1.2 billion revenue, 6% growth, 20% EBIT margin and 9% WACC`. Review the populated form, replace its example inputs, and save the draft with **⌘S**.

- **Assumptions** uses editable blue cells for inputs, a case selector, year-specific growth and margin paths, and terminal-method controls. Amounts are USD millions, share counts are millions, and price is USD per share.
- **Forecast** projects three to ten full fiscal years. Unlevered free cash flow uses after-tax operating profit plus depreciation and amortization, less capital expenditure and the increase in operating working capital. Positive operating profit is taxed at the supplied rate. Check the tax convention and adjust for loss carryforwards yourself.
- **Valuation** discounts year-end cash flows at WACC and bridges enterprise value to equity and per-share value. Choose perpetuity growth or an exit EV/EBITDA multiple. The growth model uses normalized next-year cash flow and requires WACC greater than perpetual growth.
- **Sensitivity** contains two formula-driven 5 × 5 tables for WACC versus terminal growth or exit multiple. Try `compare cases`, `switch to downside` and `use exit multiple` in the panel.

The valuation is a starting model for analysis. It does not model every industry, capital structure or tax regime. See [Damodaran’s notes on valuation](https://pages.stern.nyu.edu/~adamodar/New_Home_Page/lectures/val.html) for the underlying framework.

## How the agent works

**Auto** routes common requests directly to local workbook tools. Other questions go to the on-device language model through [Apple Foundation Models](https://developer.apple.com/documentation/foundationmodels). **Ask local AI** forces that route. **Commands only** disables model inference. The app has no hosted AI endpoint, API key, usage subscription, analytics or per-token charge. It requires macOS 26 or later. For free-form AI, use an eligible Apple Intelligence Mac with the local model ready. Excel is required only for the live connection and Excel's own recalculation.

The agent can inspect cells, search labels, trace dependencies and retrieve audit findings. It can propose numeric changes from a bounded list of eligible inputs and quantities in your request. It cannot send arbitrary code or generated formulas to Excel. Formula fixes use checked expressions already present in your model or the earlier file. Verify model language against the displayed cells. The system model can misunderstand or decline a request.

**⌥⌘L** shows or hides the panel globally, **⌥⌘M** starts on-device English dictation and **⌘J** toggles compact mode. **⌘K** focuses the request. **⇧⌘E** connects Excel. **⌘R** refreshes. **⌥⌘Z** and **⇧⌥⌘Z** undo and redo model changes. File-mode undo switches the displayed revision and retains every saved copy. Closing the panel leaves Ledgerline in the menu bar. **⌘Q** quits.

## Limits and privacy

- **Saved files** support unencrypted `.xlsx`. Signed and macro-enabled `.xlsm` files are inspection-only in file mode. Legacy `.xls` and `.xlsb` are unsupported. File limits are 128 MB compressed, 256 MB expanded, 96 MB per part and 500,000 stored cells. Choose a new output path. A stale source or existing destination stops the write.
- **Live Excel** uses fixed AppleScript handlers with typed Apple events. A workbook, sheet or rectangular selection is read on demand. The total used rectangles must fit within 150,000 cells. A smaller scope cannot see the rest of the model. Refresh after changing selection. The bridge checks workbook identity, source cells and range restrictions, verifies writes and attempts to roll back a failed batch. Excel can reject requests during cell editing or a modal dialog. Check the workbook after any failure. Use a disposable copy first.
- **Calculations** support a subset of Excel. The panel reports coverage. Iterative calculations, external sources, structured tables, large references, volatile or unsupported functions and ambiguous criteria can require Excel. Results may be cached in a saved file. Recalculate and check the revised workbook in Excel before using it for decisions. Formula traces use explicit A1 ranges and recognized names. Indirect dependencies may be missed. An edit is limited to 200 cells.
- **Privacy** protections cover workbook inspection, formula evaluation and agent inference. All three run locally. Microphone and Speech Recognition permissions are only requested for dictation. The app requires on-device speech recognition and has no audio upload fallback. Session prompts and undo snapshots live in memory. Saved workbooks and reports go to locations you choose. Selecting a synced folder or opening a linked workbook in Excel can involve those apps' network services.

## Build and verify

Use Swift 6.2 or later with the macOS 26 SDK and the Xcode command line tools. The first build fetches the pinned package dependency. All scripts run from this project.

```sh
scripts/build.sh --install
open "$HOME/Applications/Ledgerline.app"
scripts/check.sh
scripts/bench.sh
```

The release build produces `dist/Ledgerline.app` and `dist/ledger`. It is ad-hoc signed for local use. Rebuilding can require macOS to ask for Automation access again. The optional `scripts/test-excel.sh` opens only a generated workbook for a live read, jump, edit, stale-check and undo test. It uses a separate debug app identity and needs permission. Keep Excel out of editing mode during that test.

```sh
dist/ledger status
dist/ledger audit 'Examples/Audit exercise.xlsx' --csv /tmp/ledger-audit.csv
dist/ledger ask 'Examples/Audit exercise.xlsx' 'repair all' --direct --save-as /tmp/ledger-fixed.xlsx
dist/ledger ask 'Examples/Northlake DCF.xlsx' 'Raise WACC by 50 bps' --direct --save-as /tmp/ledger-revised.xlsx
dist/ledger compare 'Examples/Northlake DCF.xlsx' /tmp/ledger-revised.xlsx --watch 'Valuation!D6'
dist/ledger update 'Examples/Northlake DCF.xlsx' /tmp/ledger-revised.xlsx
dist/ledger ask 'Examples/Northlake DCF.xlsx' 'What drives implied value per share?' --ai
dist/ledger dcf /tmp/ledger-new.xlsx --name 'Example Holdings' --years 7 --revenue 1.2bn --growth 6% --wacc 9%
```

The CLI previews by default. `--save-as` explicitly authorizes writing a new file. See [the validation and timing notes](docs/Benchmarks.md) for coverage, measurements and reproducible checks.

## Research and software

[Skydive](https://openai.com/index/meet-skydive/) inspired the fast voice and keyboard workflow. I reviewed the [Pi for Excel](https://github.com/tmustier/pi-for-excel), [Excelente](https://github.com/adventuresincre/excelente-add-in) and [OpenDex](https://github.com/wassgha/opendex) projects for their approaches to workbook access and agent tools. Ledgerline's Mac UI, Excel bridge, calculation engine, edit checks and model writer were implemented independently in Swift. The sole Swift package dependency is [ZIPFoundation 0.9.21](https://github.com/weichsel/ZIPFoundation) for Excel packages. Its [MIT license](docs/ZIPFoundation-LICENSE.txt) is bundled with the app.
