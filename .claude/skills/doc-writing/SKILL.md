---
name: doc-writing
description: Use when writing or editing documentation in docs/arch/ (background docs and design docs) for the sparecore project. Encodes the doc kinds, numbered templates, style rules, figure rules and the readability review.
---

# Doc Writing

## Overview

The reader is an experienced digital designer who is new to processors. Documents teach concepts first and only then describe this project's design. Specs that bury the concept under implementation detail are the failure this skill exists to prevent. `docs/arch/background/obi.md` is the approved sample of tone and figures; read it before writing a doc.

## Where docs go

- `docs/arch/`: reference docs, of two kinds (below), placed by what they describe:
  - `docs/arch/core-*.md`: design docs of whole cores.
  - `docs/arch/blocks/`: design docs of blocks inside a core or around it (fetch unit, hazard unit, bridge, cache).
  - `docs/arch/background/`: background docs.
  - `docs/arch/figures/`: figures of all docs.
- `docs/arch/README.md` is the reading path: every doc in recommended learning order, each with a one-line description and the phase that introduced it. Add every new doc to it.
- `docs/plans/`: process artifacts (designs, plans, results). Not reference material.
- `docs/setup.md`: plain-words explanation of every setup step.

## The two kinds of arch docs

Each kind has a fixed numbered template. Use the section numbers and titles exactly, so docs of one kind can be compared side by side. If a section does not apply, keep the heading and say in one sentence why.

### Background docs

Standards and cross-cutting concepts that are not one design block (OBI, AXI4, RVFI, the trap model, hazards).

1. Purpose
2. Concept
3. Signals / Interface
4. Transfers / Behaviour
5. Rules
6. Comparison with alternatives
7. Use in this project
8. References

### Design docs

One per core, and one per block. A block is an RTL module with its own interface and its own unit testbench, such as the fetch unit, the hazard unit, a bridge or a cache. A pipeline stage that is only logic inside the core gets no doc of its own: it is described in the core's doc, together with the mechanisms that span several stages (forwarding, stalls, the precise halt). The parts that the cores share, in `hw/ip/rv_common` (ALU, decoder and so on) and `hw/ip/core_common` (execute step, retire report), are described in the core docs too. The same numbered sections for every design doc, which is also the contract for RTL and TB.

1. Purpose
2. Concept: the problem, the standard solution, the trade-offs; links to background docs
3. Interface: port table, grouped by bundle
4. Architecture: block diagram, data flow, choices made and why
5. Behaviour and timing: pipeline tables, waveforms
6. Configuration: switchable features
7. Performance: what it costs and buys, which counters show it
8. Limitations
9. References

## Style rules

- The first sentence states what the thing is ("OBI is ...").
- Formal numbered headers, and a Contents list after the intro paragraph.
- No summary callouts, no "key takeaway" boxes.
- Plain, direct sentences.
- Worked examples over abstract description.
- Define a term before using it.
- Link an instruction to its format group in `docs/arch/background/rv32i-isa.md` section 4.1 at its first mention in each numbered section, in prose only, in the form ``[`lw`](background/rv32i-isa.md#i-type-instructions)`` with the path relative to the doc. No such links in tables, headings, figures or code blocks, nor inside `rv32i-isa.md` itself.
- Links point to headings, never to hidden HTML anchors: the VS Code preview scrolls only to headings. Run `make docs-check` after editing a doc.
- Port and interface tables: yes. Internal signal names, register-by-register narration and RTL coding detail: no; those stay in RTL comments.
- A new concept gets its background doc first (read-before-build; see `CLAUDE.md`).

## Figures

- Mermaid in the markdown for block diagrams, data flow and state machines.
- Exception: a datapath, where the placement of blocks carries meaning (one column per step or pipeline stage, right-angled wires), is a hand-written SVG in `docs/arch/figures/`, because Mermaid places blocks automatically. It carries its own white background rectangle. A dot marks a wire that splits; crossing wires without a dot are not connected.
- WaveDrom for timing and handshakes. Commit the `.json` source and the rendered `.svg` side by side in `docs/arch/figures/`; render with `make docs`.
- Figures get an opaque white background (added by `make docs` via `tools/svg_bg.py`) so they read on light and dark themes.
- Pipeline diagrams (instruction by cycle) as markdown tables.
- No ASCII art, ever.

## Readability review (before handing a doc over)

1. Re-read the doc against the matching template: every section present, numbered and titled as above.
2. Check each style rule above.
3. A fresh reviewer, with no context beyond the doc itself, reads it as "an experienced digital designer new to CPUs". The reviewer flags anything confusing (undefined term, missing step, unexplained jump) and anything implementation-heavy (signal names, RTL detail, narration of code).
4. Fix the flags, then hand the doc to the author with a short reading note.

This skill is refined on the first pipeline-stage design doc; fold any new feedback from the author into it.
