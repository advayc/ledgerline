---
name: Ledgerline
description: A native Mac workpaper for reviewing Excel formulas and the effects of proposed edits.
colors:
  accent-ink: "rgb(2% 40% 33%)"
  accent-ink-dark: "rgb(38% 86% 73%)"
  command-ink: "rgb(3% 39% 32%)"
  fault-ink: "rgb(66% 13% 12%)"
  fault-ink-dark: "rgb(100% 54% 51%)"
  review: "rgb(64% 34% 1%)"
  review-dark: "#ff9230"
  muted: "rgb(32% 36% 38%)"
  muted-dark: "rgb(77% 79% 80%)"
  canvas: "#ffffff"
  canvas-dark: "#1e1e1e"
  primary-text: "#272727"
  primary-text-dark: "#dddddd"
  on-accent: "#ffffff"
  on-accent-dark: "#000000"
typography:
  headline:
    fontFamily: "system-ui"
    fontSize: "19pt"
    fontWeight: 600
  workbook:
    fontFamily: "system-ui"
    fontSize: "14pt"
    fontWeight: 600
  request:
    fontFamily: "system-ui"
    fontSize: "14pt"
    fontWeight: 400
  title:
    fontFamily: "system-ui"
    fontSize: "13pt"
    fontWeight: 600
  body:
    fontFamily: "system-ui"
    fontSize: "13pt"
    fontWeight: 400
  detail:
    fontFamily: "system-ui"
    fontSize: "12pt"
    fontWeight: 400
  label:
    fontFamily: "system-ui"
    fontSize: "11pt"
    fontWeight: 500
  address:
    fontFamily: "ui-monospace, monospace"
    fontSize: "11pt"
    fontWeight: 500
  formula:
    fontFamily: "ui-monospace, monospace"
    fontSize: "12pt"
    fontWeight: 400
  comparison:
    fontFamily: "ui-monospace, monospace"
    fontSize: "11pt"
    fontWeight: 400
  selected-formula:
    fontFamily: "ui-monospace, monospace"
    fontSize: "11pt"
    fontWeight: 600
rounded:
  comparison: "7pt"
  composer: "12pt"
  capsule: "50%"
spacing:
  title-gap: "3pt"
  cell-gap: "5pt"
  control-gap: "7pt"
  finding-gap: "9pt"
  header-gap: "10pt"
  section-gap: "12pt"
  toolbar-inset: "16pt"
  row-inset: "17pt"
  reading-inset: "18pt"
components:
  button-primary:
    backgroundColor: "{colors.accent-ink}"
    textColor: "{colors.on-accent}"
    typography: "{typography.title}"
    rounded: "{rounded.capsule}"
    padding: "7pt 14pt"
  button-primary-dark:
    backgroundColor: "{colors.accent-ink-dark}"
    textColor: "{colors.on-accent-dark}"
  button-send:
    backgroundColor: "{colors.command-ink}"
    textColor: "{colors.on-accent}"
    width: "28pt"
    height: "28pt"
    rounded: "{rounded.capsule}"
  section-picker:
    padding: "12pt 16pt"
  cell-link:
    typography: "{typography.address}"
    textColor: "{colors.accent-ink}"
  finding:
    typography: "{typography.title}"
    textColor: "{colors.primary-text}"
    padding: "13pt 17pt"
  comparison-strip:
    rounded: "{rounded.comparison}"
    typography: "{typography.comparison}"
    backgroundColor: "{colors.canvas}"
  comparison-cell:
    padding: "9pt 5pt"
  comparison-cell-fault:
    typography: "{typography.selected-formula}"
    textColor: "{colors.fault-ink}"
  edit-before:
    textColor: "{colors.muted}"
    typography: "{typography.formula}"
  edit-after:
    textColor: "{colors.accent-ink}"
    typography: "{typography.formula}"
  composer:
    backgroundColor: "{colors.canvas}"
    typography: "{typography.request}"
    rounded: "{rounded.composer}"
    padding: "9pt 8pt 9pt 12pt"
  banner:
    typography: "{typography.detail}"
    padding: "9pt 16pt"
---

# Ledgerline design system

## Overview

**Creative North Star — "Mac audit workpaper"**

A reviewer should be able to look from Excel to Ledgerline and pick up the same cell immediately. The panel keeps the workbook in view, pairs each issue with its sheet address and lines up adjacent formulas so a broken reference stands out.

The panel uses the familiar density of a Mac inspector. Opening a finding makes room for evidence within the list. A proposed edit gets a separate review with the original value, the replacement and any estimated effects.

**Key Characteristics**

- One resizable column with a persistent request field.
- Equal-width periods with the affected cell in the middle.
- Distinct treatments for formulas, numbers and plain-language explanations.
- A visible destination for each edit.

## Colors

Blue-green marks actionable cells, proposed values and primary actions. Warm colors carry diagnostic meaning.

### Primary

- **Blue-green ink** becomes mint in dark appearance. Cell links, the focused field outline and the primary action share this color. Its button label switches from white to black.
- **Command green** keeps a white arrow in both appearances. The circular send control uses this fixed fill.

### Secondary

- **Vermilion** marks errors, blocked proposals and invalid model inputs. The active dictation stop control also uses this color.
- **Ochre** marks findings that need judgment and warnings that allow review. Dark appearance uses the system orange.

### Neutral

- **Slate** carries explanations, secondary figures, captions and placeholder text.
- **Canvas** follows AppKit text background. The header and composer surround follow window background. Use system separators, primary text and native link styling. The swatches for system colors represent the captured Mac appearances and may vary with system settings.

**The Severity Rule.** Pair every finding color with a distinct symbol and an accessible severity label.

## Typography

Use SwiftUI system text for interface copy and the system monospaced design for references and formulas. The type sizes and distances here are Mac points. Let the system set line metrics. Expanded explanations and answer text add two points between lines.

- **Headlines** identify the finding count or answer. The workbook menu and request field share a size, with a heavier weight on the workbook.
- **Titles and body** distinguish finding names and primary actions from running text. Details explain the issue. Compact labels identify the source.
- **Addresses and formulas** use medium-weight references and selectable, regular-weight formulas. In a comparison, the middle formula gains weight.

**The Figures Rule.** Use tabular digits for counts and monetary values. Keep full monospacing for cell references, formulas and the before-and-after edit lines.

## Layout

Start near the right edge of the screen at a content width of 452 pt and a height of up to 755 pt. Restore the saved frame on subsequent launches. The window resizes between 390 and 740 pt wide. Keep one column throughout this range.

Keep workbook controls and the segmented picker above the scrolling evidence. Place review actions below it and the composer at the bottom. The header and action bar use the toolbar inset. Findings and inputs use the row inset. Answer text and audit totals use the reading inset.

Compact mode is an explicit window command. It preserves width and targets a 152 pt frame height. Show the source and workbook above the single-line request when idle. A running task takes that space for progress and cancellation when available.

## Elevation & Depth

The panel floats above Excel by default. macOS supplies window and sheet depth. Inside the panel, use dividers and transparent fills without custom shadows. An expanded finding adds a 4.3% accent tint. Its central comparison cell adds a 7.5% severity tint. Status banners use a 9% tint.

**The Expansion Rule.** Expand a single finding in place and keep its neighbours in reading order. Rotate the disclosure chevron 90 degrees over 160 ms with ease-out, skipping animation under Reduce Motion.

## Shapes

Clip all three periods as one rounded strip with a 0.6 pt separator stroke. The composer has wider corners and a 1 pt outline that thickens to 1.5 pt on focus. The capsule token means a true SwiftUI capsule with semicircular ends. Use a circle for the equal-sided send button. List rows run flat to the dividers.

## Components

### Workbook controls and navigation

The workbook menu names the source. Show the example or draft label alongside the menu, live scope and selection on the next line, or file actions for a saved workbook. Use native bordered buttons for secondary actions, native links for text commands and borderless buttons with help and accessible names for icons. The segmented picker switches between Audit, Agent and Inputs and clears the text filter. Audit adds a filter and export menu.

### Findings and neighbouring periods

Give the finding title and model label up to two lines each. Keep the address trailing, truncate it in the middle and limit it to 145 pt in the row. Opening the finding reveals the explanation, three equal cell buttons, the proposed or existing formula when available, and trace and watch actions. Put each address above its value. Preserve the full comparison text in help.

### Change review and primary action

Show the address and reason before the two edit lines. Prefix the old value with a minus and the proposed value with a plus. Align estimated impacts to the right with a directional arrow between the figures. Keep Discard separate from the action that names the destination. The primary capsule uses 78% opacity when pressed and 42% when disabled. Blocked edits and read-only files disable the action.

### Request field and feedback

The plain text field grows to three lines in the full panel. Return submits and Shift-Return permits a line break. Focus and active speech both color the outline. The microphone becomes a stop control while listening. Show the current local mode below the field when idle. Keep dismissible warnings and confirmations below the workbook header.

### Model creation

The grouped sheet measures 400 by 610 pt. Right-align editable numbers in a 100 pt field with a separate 14 pt unit column. Show validation text above the actions and disable Build model while an error remains.

## Do's and Don'ts

### Do

- **Do** keep the source and the destination of an edit explicit.
- **Do** keep the original formula and neighbouring periods available during inspection.
- **Do** check light and dark appearances at the minimum window width.

### Don't

- **Don't** use color alone to distinguish errors from review items.
- **Don't** hide the request field inside scrolling results.
- **Don't** give an unreviewed repair a direct apply action.
