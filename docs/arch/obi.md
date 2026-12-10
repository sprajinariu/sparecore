# OBI — Open Bus Interface

OBI (Open Bus Interface) is a lightweight on-chip memory interface, standardized by the OpenHW Group, that connects a processor core to its instruction and data memory. Every transfer is split into two independent phases — a request and a response — each with its own handshake, so the core can work with memory of any latency without knowing it in advance. In this project, OBI is the interface on both memory ports of the core.

## Contents

1. [Purpose](#1-purpose)
2. [Concept](#2-concept)
3. [Signals](#3-signals)
4. [Transfers](#4-transfers)
5. [Protocol rules](#5-protocol-rules)
6. [Comparison with AXI4](#6-comparison-with-axi4)
7. [Use in this project](#7-use-in-this-project)
8. [References](#8-references)

---

## 1. Purpose

A processor accesses memory almost every cycle: it fetches an instruction, and roughly one instruction in three also loads or stores data. How long memory takes to answer depends on what is behind the port:

| Behind the port | Typical time to answer |
|---|---|
| Small on-chip RAM | 1 cycle |
| Cache, hit | 1 cycle |
| Cache, miss to main memory | 10–100+ cycles |

If the core assumed a fixed latency, every change to the memory system would require a change to the core. OBI removes that coupling: the memory system can change freely and the core stays the same.

## 2. Concept

OBI splits every access into two phases.

1. **Request phase.** The core places an address on the bus — plus write data for a store — and asserts a request. Memory asserts grant when it accepts. The request phase completes in the cycle where both are high.
2. **Response phase.** Some cycles later, memory asserts valid and returns the read data, or an acknowledgement for a write.

The two phases are decoupled. Memory may accept a request now and answer whenever it is ready; the core waits for the answer instead of counting cycles.

The two-phase split exists for throughput. With a single handshake ("here is an address, return the data when ready"), the core could not issue the next address until the previous answer arrived, so every access would cost at least two cycles. With two phases, the core issues the next address while the previous answer is still in flight. Each access still takes two cycles, but one completes every cycle — the same principle as the core's own pipeline, applied to the bus.

## 3. Signals

OBI defines a mandatory core set and several optional signals. This project uses the core set plus the error flag. Direction is given from the point of view of the core (the *manager*); memory is the *subordinate*.

| Signal | Direction | Width | Phase | Description |
|---|---|---|---|---|
| `req` | core → memory | 1 | request | Core has a valid request on the bus. |
| `gnt` | memory → core | 1 | request | Memory accepts the request. Transfer of the request happens when `req` and `gnt` are both high. |
| `addr` | core → memory | 32 | request | Byte address. |
| `we` | core → memory | 1 | request | 1 = write (store), 0 = read (fetch or load). |
| `be` | core → memory | 4 | request | Byte enables: which of the 4 bytes are written. Supports byte and half-word stores. |
| `wdata` | core → memory | 32 | request | Write data. |
| `rvalid` | memory → core | 1 | response | A response is present this cycle. |
| `rdata` | memory → core | 32 | response | Read data. Ignored for writes. |
| `err` | memory → core | 1 | response | The access failed (e.g. no device at that address). |

Optional signals not used here include transaction IDs, a response-side ready (`rready`, which lets the core back-pressure responses), and memory-attribute and atomic-operation fields.

## 4. Transfers

**Read, fastest case.** Memory accepts immediately and answers on the next cycle.

![Fastest read](figures/obi-read-fast.svg)

**Read, busy memory.** Memory withholds grant until it can accept. The core keeps the request steady. The answer can then come any number of cycles later.

![Busy memory](figures/obi-read-wait.svg)

From the core's point of view these two cases are identical — a request was accepted and a response eventually arrived. This is what allows caches to be inserted later without changing the core.

**Pipelined reads.** The core issues a new address every cycle while earlier answers are in flight. Three requests go out on consecutive cycles; three responses return on the following cycles.

![Pipelined reads](figures/obi-read-pipelined.svg)

## 5. Protocol rules

1. Once asserted, a request and its address-phase signals stay stable until granted.
2. Every granted request receives exactly one response.
3. Responses return in the order the requests were granted.
4. A response with `err` set reports a failed access. The core converts it into an exception: an *instruction access fault* on the fetch port, a *load* or *store access fault* on the data port.

## 6. Comparison with AXI4

The memory system behind the caches uses AXI4, the industry-standard on-chip bus. The two protocols target different jobs.

| | OBI | AXI4 |
|---|---|---|
| Intended use | A core's fetch and load/store ports | Interconnecting many blocks across a chip |
| Structure | One request path, one response path | Five channels: read address, read data, write address, write data, write response |
| Bursts (several words per request) | No | Yes — suited to filling a cache line |
| Out-of-order responses | No | Yes, via transaction IDs |
| Implementation effort | Small | Substantial |

A core fetching one instruction at a time needs neither bursts nor reordering; a cache refilling a 32-byte line needs both. Each side therefore uses the protocol suited to it: **OBI between core and caches, AXI4 between caches and memory.** OpenHW's CV32E40P core follows the same arrangement.

## 7. Use in this project

The core has two OBI manager ports: one for instruction fetch, one for loads and stores. What is connected behind them changes between phases; the core does not.

```mermaid
flowchart LR
    subgraph core["Core (unchanged across phases)"]
        F["Fetch"]
        L["Load / store"]
    end
    F -- OBI --> M1
    L -- OBI --> M1
    M1["Phases 0–3: simple memory"]
    M2["Phase 4: caches → AXI4 → main memory"]
    M1 -. replaced by .-> M2
```

The core's performance counters record cycles lost waiting on each port. In phases 0–3 this number is close to zero; phase 4 measures how much each cache configuration reduces it relative to an uncached AXI4 memory.

## 8. References

- OpenHW Group, *OBI — Open Bus Interface* specification, v1.x.
- Arm, *AMBA AXI Protocol Specification*.
