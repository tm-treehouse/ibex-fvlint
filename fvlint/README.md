<!-- SPDX-License-Identifier: Apache-2.0 -->

# Formal lint with fvlint

This fork of [Ibex](https://github.com/lowRISC/ibex) shows what
[fvlint](https://github.com/tm-treehouse/fvlint) does on a real
SystemVerilog core. fvlint finds structures in the RTL (counters, `unique
case` statements, part-selects and shifts, arithmetic stored in fewer bits,
memories and FIFOs, request/grant interfaces, clock-domain crossings, state
machines) and proves a small, local property about each one, on its own
slice of the design. Every result is a proof or a counterexample trace.

It complements Ibex's own verification rather than replacing it: the
co-simulation testbench and the formal flow in `formal/` check that Ibex
implements RISC-V. fvlint knows nothing about the ISA. It checks the
structures the RTL is built from and points at the line where something can
go wrong.

Everything for it is in this directory, plus one workflow and a one-line
change to the RTL (below):

| File | What it is |
|---|---|
| `fvlint.toml` | the project file: `ibex_top`, its sources, one configuration per parameter set |
| `ibex_top.f` | the source list: Ibex's RTL and the lowRISC primitives it uses |
| `assume/env.sv` | the environment: the buses behave like OBI buses, configuration inputs keep their value |
| `waivers/<config>.txt` | reviewed findings, one line each, with the reason |
| `../.github/workflows/fvlint.yml` | CI: one job per configuration |

Ibex's own workflows are switched off in this fork; they need lowRISC's
runners and secrets.

## Running it

fvlint needs Python 3.11+ and the [OSS CAD
Suite](https://github.com/YosysHQ/oss-cad-suite-build) (Yosys, SymbiYosys,
the solvers and yosys-slang for SystemVerilog):

```sh
pip install "fvlint @ git+https://github.com/tm-treehouse/fvlint@v0.8.0"

fvlint --config fvlint/fvlint.toml               # every configuration
fvlint --config fvlint/fvlint.toml small -j 8    # just one
```

Results land in `fvlint_out/<config>/`: `results.json`, `junit.xml`, and a
VCD for every counterexample. The exit status is 1 if any configuration has a
`FAIL`, `ERROR` or `VACUOUS` result that no waiver covers.

## Configurations

Ibex is configured through parameters, and logic a parameter switches off
can't be checked. So `ibex_top` runs once per parameter set from
`ibex_configs.yaml`:

| Config | What it covers | Checks | Waived | Time (8 cores) |
|---|---|---|---|---|
| `small` | RV32IMC with the fast multiplier, no caches, no PMP | 113 | 6 | 14 min |
| `maxperf` | single-cycle multiplier, branch target ALU, writeback stage, Zcmp | 137 | 7 | 25 min |
| `opentitan` | OpenTitan's core: CHERIoT, bit manipulation, instruction cache with ECC, PMP with 16 regions, SecureIbex (lockstep) | 217 | 15 | 70 min |

`opentitan` is two cores (the main core and its lockstep shadow), each
with CHERIoT and an instruction cache: about 40,000 cells against 7,000
for `small`. CI runs `small` and `maxperf` on every push and pull request,
and all three every Monday and on demand (Actions, *Run workflow*).

## The environment

On its own, `ibex_top`'s inputs can do anything, including things no system
does. `assume/env.sv` holds the rules, each a module from fvlint's
assumption library:

* **The buses are OBI buses** (`fvl_assume_obi`): they grant only a
  pending request and answer (`rvalid`) only requests they granted. This
  holds for the instruction bus, the data bus and the CHERIoT load filter's
  revocation bitmap port (`trvk_revbm_*`). Without it, the instruction bus
  can hand the core an instruction it never fetched, and the core then
  misbehaves in ways a real system never sees.
* **The CHERIoT enables keep their value** (`fvl_assume_stable`), for the
  main core, the shadow core and the comparator. Ibex allows one switch from
  off to on at runtime, through a software sequence that keeps loads and
  stores out of the way (`doc/03_reference/cheriot.rst`). An enable that
  changes at any other time changes the meaning of the instruction in
  flight, and fvlint finds that a load request then drops before its grant.
  The environment covers CHERIoT configured at reset, not the switch.
* **The heap base keeps its value** (`trvk_heap_base_addr_i`): it is part of
  the address map, like `boot_addr_i`. The load filter computes the bitmap
  address from it combinationally, so a heap base that changes while a
  bitmap read waits for its grant changes the address; fvlint found that
  counterexample before this rule was added.

The project runs `ibex_top`, not `ibex_core`: `ibex_core` gets its register
values from outside, through ports, and fvlint would treat them as
arbitrary in every cycle (a store's address register "changing" while the
store waits for its grant).

## What it finds

Most checks are proven: every `unique case` really has at most one matching
item, every counter that isn't meant to wrap doesn't, every truncated sum
fits, and in `small` and `maxperf` the instruction bus keeps a request up,
with its address unchanged, until it is granted (`handshake:instr_req_o`).

The findings, and why each is waived:

* **Performance counters wrap** (`mcycle`, `minstret` and the event
  counters): software can write them, and RISC-V has them wrap. By design.
* **Load/store unit states that can't be reached** (`ls_fsm_cs` states 5 to
  7): the states for CHERIoT capability accesses, in configurations with
  CHERIoT off.
* **Counters that wrap where nothing reads them**: the divider's counter
  decrements every cycle and is reloaded for each division; the Zcmp
  `cm.pop` sequencer decrements its stack offset once more after the last
  register. fvlint found the cycle in which each wraps; the wrapped value is
  never used.
* **A shift meant to shift everything out** (`opentitan`):
  `cheriot_set_address` builds a mask with `{24{1'b1}} << exp5`, which is
  zero for `exp5 == 24`, a capability covering the whole address space. The
  source comment says so.
* **A flag set once** (`opentitan`): SecureIbex releases the shadow core's
  reset once, a few cycles after reset, and the flag that says so stays on
  until the next reset (`fsm_trap`).

In `opentitan` each of the main core's waivers covers the shadow core's copy
too.

And one that is worth knowing about: the data bus changes `data_wdata_o`
while a load waits for its grant. Write data means nothing on a load, so
this is harmless, but OBI asks for every request signal to stay put; an
interconnect that checks it strictly would complain. `fvlint.toml` names the
data bus's request without the write data for that reason.

`handshake:data_req_o` itself ends `UNKNOWN`: proving it needs the whole
load/store path of the core, which takes longer than the per-proof budget.
So do the instruction bus and the bitmap port in `opentitan`, where the
instruction cache and the load filter sit in front of them. The other 16
`UNKNOWN` results in `opentitan`, over both cores, are mostly the compressed
decoder's `cm.push`/`cm.pop` sequencer (its counters, and a truncation in
the expanded instruction), plus the divider's counter, the dummy-instruction
counter, the cache's invalidation index and one `case` statement in the ID
stage. `UNKNOWN` doesn't fail the run.

In `opentitan`, Yosys' FSM extraction stops on registers written piece by
piece (the capability CSRs, the cache's fill buffers); fvlint leaves them
out and checks the other state machines, with a warning.

## Changes to Ibex

`rtl/ibex_top.sv` declares `unused_scramble_inputs` and then assigns it,
where Ibex declares it with an initial value. yosys-slang can't read a
declaration whose initial value comes from nets; the signal only keeps lint
quiet about unused inputs, so the two forms mean the same.

The files in this directory and the workflow are Apache-2.0, like Ibex.
