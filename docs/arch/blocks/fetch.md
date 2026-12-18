# Fetch unit — instruction stream from an OBI port

The fetch unit is the first stage of the pipeline core: it reads instructions from memory, one after the other, and hands them to the decode stage in program order. It keeps a new request going out in every cycle, so that a memory that answers in the next cycle can deliver one instruction per cycle. A small buffer catches instructions that arrive while decode is held. When a branch is taken, the unit throws away everything it has fetched from the old path and continues at the target.

## Contents

1. [Purpose](#1-purpose)
2. [Concept](#2-concept)
3. [Interface](#3-interface)
4. [Architecture](#4-architecture)
5. [Behaviour and timing](#5-behaviour-and-timing)
6. [Configuration](#6-configuration)
7. [Performance](#7-performance)
8. [Limitations](#8-limitations)
9. [References](#9-references)

---

## 1. Purpose

The pipeline needs a new instruction in every cycle. Memory, however, answers one cycle after the request at the earliest, and sometimes much later. The fetch unit stands between the two. The rest of the core sees a simple stream: either there is an instruction to decode in this cycle or there is none. Requests, grants, responses and wrong-path instructions stay inside the unit.

The unit covers stage IF of the pipeline ([core-pipeline.md](../core-pipeline.md) §5.1) and is the only block connected to the instruction port.

## 2. Concept

**Overlapping requests.** If the unit sent each request only after the response to the previous one had arrived, in the cycle after it, it could deliver at most one instruction every two cycles. OBI allows the next address to go out while the previous answer is still on its way ([obi.md](../background/obi.md) §4, pipelined reads). A request that has been granted but not answered is *in flight*.

**Fetching ahead means guessing.** When the unit requests the word at PC + 4, the instruction at PC has not even arrived, let alone been decoded. It may be a jump. The unit always assumes that execution continues at the next address, which is the predict-not-taken scheme of [pipelining.md](../background/pipelining.md) §4.4. If the guess was wrong, the execute stage reports the right address. This report is called a *redirect*.

**Responses cannot be refused.** In this project's subset of OBI, the core has no way to tell memory to hold back a response ([obi.md](../background/obi.md) §3). When decode is held by a hazard, the instructions already requested keep arriving and need a place to go. The standard solution has two parts: a buffer, and a rule that a request is sent only if the buffer has room for its response. Such a rule is known from network and bus design as *credit-based flow control*: each free place is a credit, and a request spends one.

**Responses cannot be cancelled either.** After a redirect, the answers to requests in flight still arrive, in order, ahead of the first useful one. The unit has to remember which responses to throw away.

## 3. Interface

**Parameter**

| Parameter | Type | Default | Meaning |
|---|---|---|---|
| `BOOT_ADDR` | `logic [31:0]` | `sparecore_pkg::BOOT_ADDR` = `0x8000_0000` | Address of the first request after reset |

**Ports**

| Port | Direction or modport | Width | Description |
|---|---|---|---|
| `clk_i` | input | 1 | Clock |
| `rst_ni` | input | 1 | Reset, active low, asynchronous assertion |
| **Memory** | | | |
| `instr_obi` | `obi_if.manager` | | Instruction port; reads only |
| **To decode** | | | |
| `valid_o` | output | 1 | An instruction is presented in this cycle |
| `ready_i` | input | 1 | Decode takes the presented instruction at the end of this cycle |
| `pc_o` | output | 32 | Address of the presented instruction |
| `insn_o` | output | 32 | Instruction word; 0 if `err_o` is set |
| `err_o` | output | 1 | The fetch response carried `err`: there is no instruction at this address |
| **From the later stages** | | | |
| `redirect_i` | input | 1 | From EX. A branch is taken or a jump executes: drop everything fetched so far and continue at `redirect_pc_i` |
| `redirect_pc_i` | input | 32 | Address to continue at; a multiple of 4 |
| `halt_i` | input | 1 | From EX or, for a data error, from WB. An instruction halts the core: drop everything fetched so far and send no new requests from the next cycle on |

**Rules towards decode**

1. An instruction is transferred in a cycle in which `valid_o` and `ready_i` are high and `redirect_i` and `halt_i` are low.
2. While `valid_o` is high and `ready_i` low, the presented instruction stays the same, unless a redirect or a halt ends it.
3. Without redirects, the transferred addresses are `BOOT_ADDR`, `BOOT_ADDR` + 4, `BOOT_ADDR` + 8 and so on, with none missing, repeated or out of order. After a redirect, the next transferred address is `redirect_pc_i`, and the count continues from there.
4. In a cycle with `redirect_i` or `halt_i` high, the presented instruction is dropped, whatever `ready_i` is. It does not count as transferred.

**Rules towards memory**

1. `we` is 0, `be` is `1111`, `wdata` is 0 and `addr` is a multiple of 4.
2. A request stays stable until it is granted (OBI rule 1), also during a redirect or a halt.
3. At most two requests are in flight.

**Rules from the later stages**

1. One cycle of `redirect_i` or `halt_i` is enough. A halt lasts until reset.
2. If a second redirect arrives before the first target has been fetched, the later one counts.
3. If both arrive in the same cycle, or a redirect arrives after a halt, the halt wins.

These rules define the unit on its own, and its testbench drives all of these cases. In this core, two of them cannot occur. After a redirect, EX holds no instruction until the target has been fetched, so there is no second redirect before that. After a halt, EX executes nothing more, so there is no later redirect. Both in the same cycle are possible: a data error in WB, and a taken branch in EX.

## 4. Architecture

```mermaid
flowchart LR
    RED(["redirect_i<br/>redirect_pc_i"]) --> NPC
    HALT(["halt_i"]) --> REQ
    subgraph FU["Fetch unit"]
        NPC["Next address<br/>+4 or target"]
        REQ["Request<br/>if there is room"]
        TRK["Requests in flight<br/>address, keep or discard"]
        BUF["Buffer<br/>two entries"]
        SEL["Presented instruction<br/>buffer first, else response"]
        NPC --> REQ
        REQ -- "granted" --> TRK
        TRK -- "keep" --> BUF
        TRK -- "keep" --> SEL
        BUF --> SEL
    end
    REQ -- "req, addr" --> MEM(["instr_obi"])
    MEM -- "rdata, err" --> TRK
    SEL --> ID(["to decode"])
```

- **Next address.** Holds the address of the next request. It advances by 4 with each request, and a redirect replaces it.
- **Requests in flight.** OBI responses carry no address, but they come back in the order of the requests. The unit keeps the address of each request until its response arrives, together with a mark that says whether the response is still wanted.
- **Buffer.** Holds up to two instructions, with address and error flag, in order.
- **Presented instruction.** The oldest instruction: the first buffer entry, or, if the buffer is empty, the response arriving in this cycle.

Design choices:

- **The response goes straight to decode when the buffer is empty.** It is presented in the cycle in which it arrives. Storing it first would add a cycle between IF and ID, and every taken branch would cost 3 bubbles instead of 2. The price is a longer path: the instruction arrives from memory, is decoded and reads its registers, all in the ID cycle.
- **Two buffer entries.** They let the unit decide about a request without knowing whether decode takes an instruction in the same cycle. Section 4.1 explains why this needs two entries and what one entry would cost.
- **The request does not depend on what happens in the same cycle.** Whether a request goes out is decided from the state at the start of the cycle, not from `ready_i`, `redirect_i` or a response arriving now. This keeps the path from the execute stage through the fetch unit to the memory port short. It is the reason why a redirect takes effect on the port in the next cycle.

### 4.1 Why two entries

As long as decode takes every instruction in the cycle it arrives, the buffer stays empty and no storage is needed at all. Storage matters only when decode is held. The response is on the bus for one cycle, and memory cannot be told to keep it there.

Suppose decode refuses B for two cycles, as a data hazard in the `stall` profile can cause:

| Cycle | Request | Response | Decode | To be stored at the end of the cycle |
|---|---|---|---|---|
| 1 | B | A | Takes A | — |
| 2 | C | B | Refuses B | B |
| 3 | None | C | Refuses B | B and C |

The request for C goes out in cycle 2, the same cycle in which decode first refuses. The unit learns of the refusal too late to hold the request back, so two instructions need a place.

**One entry would be enough** if the unit did hold it back: it would send a request only if decode takes the presented instruction in the same cycle, so that the place is sure to be free. C would then not be requested in cycle 2, and only B would have to be stored. With the fastest memory this is just as fast. It has two drawbacks:

- **A long path through the core.** Whether decode takes an instruction depends on the instruction itself: it arrives from memory, is decoded, and is checked for hazards. Only then could the unit decide about its request, which goes back to memory in the same cycle. The path runs from the output of the memory through the core to its input. With two entries, the decision depends only on the unit's own registers.
- **Less overlap with slow memory.** Only one request could be in flight. If memory answers L cycles after the grant, that gives one instruction every L cycles, against two every L + 1 cycles with two entries (section 7).

The second entry is therefore not what makes fetching fast with the fastest memory. It buys a short path and some overlap with slow memory, for 65 bits of storage.

Textbook pipelines do not face this choice: they have a single register between IF and ID, and their instruction memory is assumed to hold its output, or to be read again, while the pipeline is held. OBI gives no such guarantee.

## 5. Behaviour and timing

### 5.1 Requests and the credit rule

The unit sends a request in a cycle if, at the start of that cycle,

requests in flight + buffered instructions < 2

and it has not been halted. A request counts as in flight from the cycle after its grant up to and including the cycle of its response. A response that will be discarded counts like any other. The first request is for `BOOT_ADDR`. The unit holds `req` high already during reset, because its registers are then in their reset state, in which a request may go out. Memory gives no grant while `rst_ni` is low, so the request is granted in the first cycle after reset at the earliest, and from that cycle on it counts as a request on the bus.

**Fastest memory, decode never held.** In each cycle one request is in flight, the one sent in the cycle before, and the buffer is empty. The sum is 1, so a request goes out in every cycle.

**Decode held.** The sequence below holds the instruction at address A in ID for one extra cycle, as a load-use hazard does. "In flight" and "buffered" are the values at the start of the cycle.

| Cycle | In flight | Buffered | Request | Response | Presented | Taken by decode |
|---|---|---|---|---|---|---|
| 0 | — | — | A | — | — | — |
| 1 | A | — | A+4 | A | A | No |
| 2 | A+4 | A | None: the sum is 2 | A+4 | A | Yes |
| 3 | — | A+4 | A+8 | — | A+4 | Yes |
| 4 | A+8 | — | A+12 | A+8 | A+8 | Yes |

In cycle 1 the request for A+4 goes out because the unit does not yet know that decode will refuse A. In cycle 2 both places are spoken for, and the port is idle for one cycle. In cycle 3 an instruction is waiting in the buffer, so the idle cycle on the port does not show: decode gets an instruction in every cycle from cycle 2 on. The hold has cost one cycle and not more.

### 5.2 Redirect

`redirect_i` is high in the cycle in which the branch leaves EX. Everything the unit has fetched or requested up to and including this cycle belongs to the old path:

| Old-path instruction | What happens to it |
|---|---|
| Presented or buffered | Dropped at the end of the cycle |
| In flight | Its response is discarded when it arrives |
| Requested and granted in this cycle | The same: its response is discarded |
| Requested and not yet granted | The request stays on the bus until it is granted (OBI rule 1); its response is then discarded |

The first request for the new path goes out in the next cycle at the earliest.

**Fastest memory.** The branch at address A is taken to T:

![Redirect with a response in flight, fastest memory](../figures/fetch-redirect.svg)

- **Cycle 0**: the request for the branch goes out.
- **Cycle 2**: the branch is in EX and raises `redirect_i`. The instruction at A+4 is presented and is dropped. The request for A+8 goes out in the same cycle.
- **Cycle 3**: the response for A+8 arrives and is discarded; `valid_o` stays low. The request for T goes out.
- **Cycle 4**: the instruction at T arrives and is presented.

Without the branch, decode would have received useful instructions in cycles 2 and 3. These are the 2 bubbles of a taken branch.

**Request waiting for its grant.** Here memory keeps the request for A+8 waiting for two cycles:

![Redirect while a request waits for its grant](../figures/fetch-redirect-held.svg)

- **Cycle 2**: the request for A+8 goes out and is not granted. In the same cycle the branch redirects the unit to T.
- **Cycles 3 and 4**: the address on the bus stays A+8, although the unit already knows that the instruction is useless. The grant comes in cycle 4.
- **Cycle 5**: the request for T goes out, and the response for A+8 is discarded.
- **Cycle 6**: the instruction at T is presented, two cycles later than in the first figure.

**Two responses in flight.** With slow memory, two old-path requests can be in flight when the redirect arrives. The credit rule then holds back the request for T until the first of the two responses has arrived. The request goes out in the cycle after it.

### 5.3 Halt

`halt_i` is high in the cycle in which an instruction that cannot be executed leaves EX, or in which a data error reaches WB ([core-pipeline.md](../core-pipeline.md) §5.3). The instruction presented in this cycle is dropped. From the next cycle on:

- `valid_o` is low, and the buffer contents are lost;
- no new request starts; a request still waiting for its grant stays until it is granted;
- responses that still arrive are ignored.

Only reset ends this state.

### 5.4 Fetch errors

A response with `err` is not an event for the fetch unit. It presents the instruction like any other, with `err_o` high and `insn_o` 0, and goes on fetching. Whether the error matters is decided later: if the instruction was fetched on the wrong path, for example behind a jump at the end of memory, it is dropped by the redirect and the error with it. Otherwise it travels down the pipeline and halts the core.

## 6. Configuration

The unit has one parameter, `BOOT_ADDR` (section 3), and no switchable features. It is the same in the `stall` and `fwd` profiles. The number of buffer entries is fixed at two.

## 7. Performance

With the fastest memory, the unit delivers one instruction per cycle from cycle 1 on. Two cases cost cycles:

- **A redirect**: 2 bubbles.
- **Slow memory.** At most two requests are outstanding, and a place is free again in the cycle after a response. If memory grants at once and answers L cycles after the grant, the unit can send two requests every L + 1 cycles:

| L, cycles from grant to response | Instructions per cycle, at most |
|---|---|
| 1 | 1 |
| 2 | 2 / 3 |
| 3 | 1 / 2 |
| 4 | 2 / 5 |

The cost is two buffer entries of 65 bits each (address, instruction, error flag) and the addresses of the requests in flight.

Performance counters for cycles lost to fetching arrive later in Phase 1. Until then, an unnecessary idle cycle of this unit shows up as a cycle count higher than the one expected in [core-pipeline.md](../core-pipeline.md) §5.6.

## 8. Limitations

- **Two outstanding requests.** A deeper queue would hide more of the latency of slow memory. Caches in Phase 4 address the same problem at its source.
- **No prediction.** The unit always continues at the next address. Phase 3 adds a branch predictor.
- **Discarded responses occupy credits.** They need no place in the buffer, so the unit could ignore them in the credit rule. It does not, which keeps the number of outstanding requests at two.
- **32-bit instructions only.** Compressed 16-bit instructions (Phase 2) need an alignment step between the response and decode.

## 9. References

- This project: [pipelining.md](../background/pipelining.md) (control hazards), [core-pipeline.md](../core-pipeline.md) (the pipeline around this unit), [obi.md](../background/obi.md) (the bus and its rules).
- OpenHW Group, *OBI — Open Bus Interface* specification, v1.x.
- D. Patterson and J. Hennessy, *Computer Organization and Design, RISC-V Edition*, chapter 4 (instruction fetch and control hazards).
