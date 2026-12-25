# DEC VAX for MiSTer - Roadmap

Where the core stands, what it needs to run OpenVMS, and in which order to
build it. Milestones 1 and 2 are on the `MiSTer` branch on GitHub; this plan
starts at milestone 3. Memory management (M5) was taken first, because
everything after it depends on it; it is complete and passes its tests on the
board. M4, the 8600's privileged architecture, followed, and DEC's privileged
architecture exerciser, EVKAE, runs under the 8600 Diagnostic Supervisor.
Then M6: the decimal and character string instructions, with a decimal unit
in the datapath; DEC's basic instruction exerciser, EVKAB, passes under the
supervisor too. Then M7: floating point in its four formats, with a
floating point unit in the datapath, the octaword instructions and the
two-byte opcodes, which completes the VAX instruction set but for PDP-11
compatibility mode; DEC's floating point exerciser, EVKAC, runs under the
supervisor. Then M8: the 8600's I/O side - the physical address memory map,
SBIA 0, the RH780 Massbus adapter with two RP07 disks on SD card images and
the DW780 Unibus adapter. Then M9: the core boots like an 8600, VMB from
the OSD and the Diagnostic Supervisor from an RP07, with the 8600's console
registers; the exercisers load from the disk. Then PDP-11 compatibility
mode (planned for M11), which the 8600 has: DEC's compatibility mode
exerciser, EVKAD, passes, and so does EVKAE in full, on the board too.
Then NetBSD 11.0, the rest of M9, which found three bugs in the core on the
way and boots on the board. Then OpenVMS VAX 7.3 (M10), which boots on
the board: its first boots found the 8600 console's transmitter wrong with
no line enabled and INSQUE and REMQUE not restartable, and TODR now comes
from MiSTer's clock; Akio Itoh's port of the core to the Arty S7-50, which
boots 4.3BSD and VAX/VMS V4.6, found the REMQUE bug too and an interrupt
level race. 4.3BSD and VAX/VMS V4.6 boot on this core on the board too,
4.3BSD as the 8600's console booted it, with its own /boot. Then the
terminal's VT100 modes for full-screen programs (`vi`, EDT), and Akio
Itoh's fix to the DW780 for a vector read during a DMA burst, a DZ11 on
the Unibus, its line 0 on the MiSTer UART, the 8600's eight-byte
instruction buffer with its prefetch (speed, M11), and a DEUNA on the
Unibus. Then DEC's repair diagnostics for the adapters and the devices,
tapes, a core no slower than a real 8600 and an option to be no faster
either, the 8600's own console running DEC's console program, the
DEUNA's frames out on the MiSTer's network, terminals on the DZ11's
lines, telnet sessions to the MiSTer, and a UDA50 with the disks of DEC's
later years.

Relative size: **S** a change in one module, **M** a new module or a block of
microcode, **L** a subsystem, **XL** the largest pieces.

## Which VAX this is

r-vax is Anders Magnusson's own implementation of the VAX architecture: its own
datapath and its own microcode, not a copy of a DEC CPU's logic. The machine
around it is a **VAX 8600**: the SBI adapter and nexus addresses are the 8600's
(SBIA at `0x20080000`, Unibus adapter at TR 3, Massbus adapter at TR 8), the
microcode accepts the 8600's own IPRs (ACCS, PAMACC, PAMLOC, CSWP, MDECC, MENA,
MDCTL, MCCTL, MERG, CRBT, DFI, EHSR, ESPA, ESPD) and halts with its halt codes, its
machine check frame is the 8600's, the interval timer is the 780/8600 one at IPL
24, and its author ran EDSAA, the 8600/8650 Diagnostic Supervisor, on it.

So the target is the 8600, and one rule decides everything below: **whatever
software can observe behaves like a VAX 8600**, taking DEC's documentation
as the reference, and checking the results against a VAX 8600 reference
simulator run on the PC. What software cannot see
(pipeline, cycle counts) is r-vax's own; where it costs nothing, it follows the
8600 as well - the cache is 16 KB like the 8600's, and the translation buffer
has the 8600's size and organisation. No logic is taken from other VAX
implementations; they are read, not mixed in.

OpenVMS VAX 7.3, the last VAX release, still supports the 8600.

## Where it stands

- r-vax CPU: microcode for every VAX instruction - integer, string, queue,
  packed decimal (with a decimal unit, [docs/CIS.md](docs/CIS.md)), EDITPC,
  and the two-byte (FD) opcodes: F, D, G and H floating point (with a
  floating point unit, [docs/FPU.md](docs/FPU.md)) and the octaword
  instructions - and **PDP-11 compatibility mode**
  ([docs/CMODE.md](docs/CMODE.md)). It passes **EVKAA V8.0**, DEC's
  hardcore instruction test.
- **Memory management as on the VAX 8600** (M5, below): the 8600's translation
  buffer, page table walk, protection and modify bit, access-control and
  translation-not-valid faults with instruction restart, PSL<FPD> for MOVC3 and
  MOVC5, PROBER/PROBEW, TBIA/TBIS/TBCHK, LDPCTX/SVPCTX, REI with all its
  checks and AST delivery, privileged MTPR/MFPR with the 8600's operand
  checks, kernel stack not valid and interrupt stack not valid. Design and
  sources: [docs/MMU.md](docs/MMU.md). Runs on the board.
- **The 8600's privileged architecture** (M4): CHMK, CHME, CHMS, CHMU with
  their stack probe, BPT, XFC, the reserved instruction and reserved
  addressing mode faults, HALT as a privileged instruction, trace (PSL<T>,
  <TP>), the arithmetic traps, the 8600's halt codes, its internal registers,
  a console halt with Ctrl+P or from the OSD.
- **The 8600's I/O side** (M8, below): the physical address memory map,
  SBIA 0 with interrupts and DMA, the 8600's machine checks, an RH780
  Massbus adapter with two RP07 disks on SD card images, and a DW780
  Unibus adapter with a DZ11, a DEUNA and a UDA50 on its Unibus (M11)
  ([docs/IO.md](docs/IO.md)). Its tests in `mmutest.bin` pass on the
  board (the disk transfers of t52-t54 need generated disks and run in
  simulation only).
- 109 directed and random tests (`tests/mmu`) give the same results as the
  reference simulator, or the values DEC's documents give where the
  simulator models the 8600 differently; `software/mmutest.bin` runs them on
  the core, in simulation and on the board. DEC's exercisers run under the
  8600 Diagnostic Supervisor, booted from the RP07 and loaded from it:
  **EVKAB** (basic instructions, 161 tests), **EVKAC** (floating point,
  98), **EVKAD** (compatibility mode, 4) and **EVKAE** (privileged
  architecture, 11) all pass, in simulation and on the board
  (README_MiSTer.md).
- 16 KB cache in M10K, SDRAM controller with read-phase calibration, power-on
  memory test, on-screen VT terminal with USB keyboard, MiSTer UART, program
  loader with autostart, and r-vax's hardware console monitor (`>` prompt).
- **NetBSD 11.0, OpenVMS VAX 7.3, 4.3BSD and VAX/VMS V4.6** boot on the
  board (M9, M10).
- Not there yet: what *M11* below leaves open, and README_MiSTer.md's *What
  is missing*.

## Milestone 3: Halt, and the tools for everything after

### Halt from the OSD and with Ctrl+P (done)

- An OSD trigger *Halt CPU* and **Ctrl+P** on the keyboard (or on the MiSTer
  UART with *UART Console In*) stop the CPU at the end of the current
  instruction. The console monitor prints the halt code and `>`; registers
  and memory are untouched, and `G` continues from where it stopped. An OSD
  switch makes Ctrl+P an ordinary character for the rare program that wants
  it.
- The halt code is **11**, the 8600's "invoked by console" (DEC STD 032,
  table B-24; an earlier reading of a scanned copy gave 1). The HALT
  instruction moved to 6, "kernel mode HALT", and became privileged.
- Implementation: a `halt_req` input into r-vax's `cpu.v`, checked in
  `S_FETCH` before the next instruction starts. `vax_system.v` removes
  Ctrl+P (0x10) from the keyboard stream, and from the UART stream when
  *UART Console In* is on, and turns the OSD trigger into a one-clock pulse.

### Auto load and start address (optional, S)

*Load Address* = *Auto*: `.EXE` files such as EVKAA load at `0x0` and start at
`0x200`; `.BIN` files load and start at `0x1000`.

### VAX cross-compiler (M)

GNU binutils and GCC for `vax-netbsdelf` (GCC kept its VAX back end; it was
converted to MODE_CC in December 2020), C only, freestanding. Enough for test
programs and for SVK (see below). Built once under WSL; the Python generators
in `software/` stay for the smallest tests.

### Golden model and trace comparison (M)

A VAX 8600 reference simulator, run on the PC, is the golden model. The same
program runs on the Verilator model and on the simulator; both write one line
per instruction (PC, PSL, R0-R15) and a script reports the first instruction
where they differ. Every later milestone is debugged this way.

Started with the MMU: `tools/vasm.py` assembles test programs written in a
subset of VAX MACRO, and `tests/mmu/run.py` runs each one on the reference
simulator and on a CPU-level test bench and compares the final registers,
PSL, PC and memory. The per-instruction trace came with EVKAE: the
full-system bench writes PC, PSL, opcode and R0-R14 for every instruction
(`ITRACE`, `ITRACE_REGS`), the simulator writes its instruction history, and
the two are aligned instruction by instruction - this is how every EVKAE
failure was found.

**Done when:** Halt works on the board, and a C test program built with the
cross-compiler gives the same trace on the core and on the simulator.

## What the 8600 needs that r-vax does not have yet

| Area | VAX 8600 | r-vax today |
|---|---|---|
| Instructions | All 304 opcodes in hardware, plus PDP-11 compatibility mode. | All 304 opcodes ([docs/FPU.md](docs/FPU.md) for the floating point and octaword ones), and PDP-11 compatibility mode ([docs/CMODE.md](docs/CMODE.md)). |
| Exceptions and privileged architecture | Every SCB vector with its parameters; four access modes with five stack pointers; CHMx; REI with all its checks; ASTs (ASTLVL); software interrupts; LDPCTX/SVPCTX; privileged-instruction checks; arithmetic traps; trace; 8600 machine-check frame; kernel stack not valid; the 8600's halt codes. | Done: SCB dispatch for the interval timer, console and software interrupts; CHMK, CHME, CHMS, CHMU; BPT, XFC; reserved instruction, reserved operand and reserved addressing mode faults; machine check and the memory management faults; kernel stack not valid; interrupt stack not valid; REI with all its checks; AST delivery; LDPCTX/SVPCTX; MTPR/MFPR privileged and checked; trace; the arithmetic traps (integer overflow, integer and decimal divide by zero, decimal overflow, subscript range); the 8600's halt codes (4, 6, 7, 8, A, B, 11). the floating faults (overflow, divide by zero, underflow; types 8, 9, A); the compatibility mode exceptions (SCB 30, types 0-6); the 8600 machine-check frame, with what this machine has to put in it ([docs/IO.md](docs/IO.md), *Machine checks*). |
| Memory management | P0, P1 and S0 regions, page tables, translation buffer, protection, modify bit, access-violation and translation-not-valid faults, restartable instructions. | Done, in simulation ([docs/MMU.md](docs/MMU.md)). |
| 8600 registers | SID with type 4; IPRs ACCS, PAMACC, PAMLOC, CSWP, MDECC, MENA, MDCTL, MCCTL, MERG, CRBT, DFI, EHSR, STXCS, STXDB, ESPA, ESPD; console registers with the 8600's ID codes (console terminal, remote services, environmental monitor, logical console). | SID returns `040704D2`: type 4 (8600), ECO level 7, serial number 1234. ACCS (no accelerator), PAMACC, PAMLOC, CSWP, MDECC, MENA, MDCTL, MCCTL, MERG, CRBT (the console reboots), DFI (no fault insertion), EHSR, ESPA, ESPD and PME are there, as DEC's EDKAX expects them (test 1). The console registers have the 8600's lines and ID codes, with the logical console's requests (`rtl/cons86.v`); no remote services port, no EMM. STXCS and STXDB, the console block storage, answer as the console program does, from the console pack's image (`rtl/mister/vax_stx.v`; the Diagnostic Supervisor loads from `CSA0`, EDKAX tests 17 and 18). |
| I/O | SBIA with SBI fault and error registers; memory controllers; DW780 Unibus adapter (map registers, interrupt vectors); RH780 Massbus adapter (map registers); disks behind them; interrupts at IPL 20-23; DMA. | Done ([docs/IO.md](docs/IO.md)): the PAMM (the 8600's memory arrays hang off the MBox, not the SBI), SBIA 0 with its registers, errors, interrupts and DMA side, the RH780 at TR 8 with two RP07 disks on SD card images, the DW780 at TR 3 with its map, data paths and interrupts. Missing: Unibus devices. |
| Boot | The console loads VMB.EXE at `0x200` with R0-R5 describing the boot device. | The OSD's *Boot (VMB.EXE)* entry does the same (M9). |

## How the MMU was built

The full description, with the DEC documents each rule comes from, is in
[docs/MMU.md](docs/MMU.md). In short:

- **Where.** In the slot r-vax's own original top level (`sbi.v`) reserves
  for it, between the aligner (`vcache`) and the cache: every access it sees
  is one aligned longword inside one page, and the cache stays physical.
  Physical references (SCB vectors, PCB, console `P`) and everything while
  MAPEN is clear go straight through, with no extra clock.
- **Translation buffer.** The 8600's, from its print set: 512 entries, direct
  mapped, index VA<31>,VA<16:9>, tag VA<30:17>, holding PFN, protection code
  and M bit. (The first plan here said 2-way set associative, after comet-rtl's
  750; the 8600's address module shows one tag and one compare for the TB.)
  Two M10K blocks for the entries, flip-flops for the valid bits so that TBIA
  and the process-space flush of LDPCTX take one clock.
- **Miss.** A hardware walker: S0 PTEs in physical memory at SBR, P0/P1 PTEs at
  system virtual addresses (translated through the TB or the system page
  table), length checks, protection before valid, M set in memory on the
  first write.
- **Faults and restart.** The CPU stops the instruction at once, restores
  R0-R14 from a shadow copy taken at the start of each instruction (the job
  the 8600's register log does), puts PC and PSL back and takes SCB 20 or 24
  with the architected parameter and address. MOVC3 and MOVC5 keep their
  progress in R0-R5 and set PSL<FPD> instead, on faults and on interrupts.
  A partial or unaligned write reads every longword it will write, with write
  intent, before writing any.
- **Checked against** a VAX 8600 reference simulator with directed tests
  (`tests/mmu/`). Three differences are deliberate and allowed by the
  architecture (docs/MMU.md lists them).

## Milestones toward OpenVMS

### M4 - 8600 identity and the privileged architecture (L) - done

- The 8600 IPRs that hold a value; CHME, CHMS and CHMU with their stack
  checks; BPT and XFC; HALT privileged, with the 8600's halt code 6 in kernel
  mode; the reserved instruction and reserved addressing mode faults; the
  8600's halt codes for SCB vectors with bits 1:0 = 2 or 3 and for CHMx on the
  interrupt stack; ACBB, ACBW, CVTWB, CVTLB, CVTBW. With M5: privileged
  MTPR/MFPR, REI with all its checks, ASTLVL and AST delivery, LDPCTX/SVPCTX,
  PROBER/PROBEW, kernel stack not valid, interrupt stack not valid.
- Trace (T and TP) and the arithmetic traps (integer overflow with PSL<IV>,
  divide by zero, subscript range; the decimal ones with M6), with RET's and
  CALLx's PSW and entry-mask checks; INDEX, SKPC, SCANC, SPANC, ADAWI and the
  four interlocked queue instructions; the interval clock now interrupts on
  the overflow of ICR, as the SRM says (EVKAB's initialization depends on
  it).
- Left for later: the 8600 machine-check frame's contents (with the I/O
  adapters, M8) and STXCS/STXDB (with the console, M11; done since: the
  console RL02).

**Done when:** EVKAA still passes, EVKAE passes but for compatibility mode,
and new instruction and exception tests give the same results as the
reference simulator - all true.

### M5 - Memory management (XL) - done

As described above and in [docs/MMU.md](docs/MMU.md). The directed tests
match the reference simulator, on the CPU test bench and, as
`software/mmutest.bin`, on the
full-system model and on the board. The Quartus build meets timing (33 % of
the ALMs with the MiSTer framework). EVKAE's memory management, kernel stack
not valid, PROBE and context switch tests pass. Still to do: random tests,
and SVK (which needs the cross-compiler from milestone 3).

**Done when:** directed and random tests match the reference simulator, and
SVK runs.

### M6 - Decimal, string and octaword instructions (L) - done

- Done ([docs/CIS.md](docs/CIS.md)): ADDP4, ADDP6, SUBP4, SUBP6, MULP, DIVP,
  CMPP3, CMPP4, MOVP, ASHP, CVTLP, CVTPL, CVTPT, CVTTP, CVTPS, CVTSP, EDITPC,
  CRC, MATCHC, MOVTC, MOVTUC, with the decimal traps. A decimal unit in the
  datapath (`rtl/decunit.v`) holds two 31-digit strings and adds, subtracts,
  multiplies, divides, shifts and converts them; the microcode moves the
  strings between memory and the unit. Random operands give the same results
  as the reference simulator (`tests/mmu/t35_dec`, `t36_editpc`, more seeds
  run), and EVKAB's string and decimal tests pass.
- MOVTUC, MATCHC and CRC keep their progress in R0-R5 with PSL<FPD>, as
  MOVC3 and MOVC5 do, on faults and on interrupts; MOVTC probes all its
  pages before it moves.
- CLRO, MOVO, MOVAO, PUSHAO came with the two-byte opcodes in M7.
- Left: PSL<FPD> for MOVTC and EDITPC, which start again after a fault
  (allowed, but they hold off interrupts until they finish).
- Reference: the VAX Architecture Reference Manual.

**Done when:** random operands give the same results as the reference
simulator - true for the 21 that exist.

### M7 - Floating point: F, D, G and H (XL) - done

- Done ([docs/FPU.md](docs/FPU.md)): the two-byte opcodes; the 98 floating
  point opcodes and the 4 octaword ones. A floating point unit in the
  datapath (`rtl/fpunit.v`) works on 128-bit fractions, so that every
  result has its exact rounding bit: add and subtract with alignment and
  normalisation, multiply on the DSP blocks (32 x 32 products, one to four
  passes), a divide one bit a clock, all conversions, rounded and chopped,
  EMOD and POLY with the SRM's chopping, ACB; reserved operands, and the
  floating overflow, divide by zero and underflow faults (types 8, 9, A)
  with the instruction put back.
- Golden models: an exact model of the arithmetic written from the SRM
  (`sim/fpu_tb/vaxfp.py`, some 150 000 random vectors against the unit
  alone), and random operands compared bit for bit with the reference
  simulator (`tests/mmu/t42`-`t45`, some 1 600 cases).
- On the core itself: `software/fptest.bin`, built by
  `tests/fp/mkfptest.py`, runs any number of random cases of the 98
  instructions (a new set for each seed) and checks them against
  `vaxfp.py` - no reference simulator needed.
- The Quartus build meets timing: 53 % of the ALMs with the MiSTer
  framework, +1.9 ns of setup slack on the 50 MHz clock in the slow model.
- Found on the board: loading a program while another one ran could leave
  the old program's memory reference standing across the reset, and the new
  program then failed at once. The reset of every load is now a processor
  initialization as the SRM defines it (PSL `041F0000`, ASTLVL, SISR, MAPEN,
  PME, ICCS, RXCS, TXCS), with the console and every bus request cleared;
  `tb.cpp` loads over a running program at any chosen moment (`!L`,
  `!L+w`, `!L+r` in `SESSION`) to check it.

**Done when:** the random comparison is clean and the Diagnostic Supervisor's
EVKAC passes - both true in simulation.

### M8 - SBI, Massbus disk and Unibus (XL) - done

- 8.1 (done): the 8600's I/O side as DEC documents it - the physical
  address memory map (PAMM) in the MBox, which also says how much memory
  there is (the 8600 has no memory controllers on the SBI: its arrays hang
  off the MBox); SBIA 0 with its registers, CPU transactions to the SBI,
  timeouts and errors; the 8600's machine check frame and EHSR; SBI
  interrupts at IPL 20-23 (14-17 hex) with the interrupt summary read and
  the 8600's vectors. Tests t47-t49.
- 8.2 (done): byte masks on every physical reference; the MBox's DMA port,
  sharing memory with the CPU through the cache (which writes through, so
  DMA and the CPU always see the same memory); the SBIA's DMA side, its
  transaction buffers, quadclear and the memory interlock. Test t50.
- 8.3 (done): the RH780 Massbus adapter at TR 8 (BR5) - registers, map,
  silo, DMA, interrupts, its errors - with two **RP07** drives (516 MB,
  enough for VMS 7.3) whose disks are raw images on the MiSTer SD card,
  through `sd_lba`/`sd_rd`/`sd_wr`, mounted from the OSD. Massbus disks are
  register-level devices, much simpler than MSCP, and an 8600 could boot
  from them. Tests t51-t54, on the CPU bench and on the full system.
- 8.4 (done): the DW780 Unibus adapter at TR 3 (its own interrupts on
  BR4) - registers, software references to the Unibus with its timeouts,
  the 496 map registers, the direct data path and 15 buffered data paths
  (prefetch, purge, byte offset, longword access mode), its DMA errors,
  Unibus interrupts through the BRRVRs, the adapter's initialization and
  the Unibus power fail sequence. Tests t55-t59; t59 with a test device on
  the CPU bench's Unibus. Behind it, later: a DZ11 for more terminals on
  the MiSTer UART, a UDA50 for MSCP disks (both there now, M11).

All of it in [docs/IO.md](docs/IO.md).

**Done when:** the adapters behave as DEC's documents say, test by test
(the reference simulator models them differently in several places, so the
tests check DEC's values), and an image written by the core reads back the
same on a reference simulator and the other way round.

Found on the board after M8: the M8 bitstreams failed `mmutest.bin` from
its first test with memory management on, and EVKAE from `START/TEST:4`
(halt code 4), while every simulation passed. Quartus 17.1 had built the
translation buffer's RAM with one data input (PFN bit 8) connected to
nothing; the map report listed the register that should have fed it as
removed for "lost fanout", and the same fault in the simulation gives the
board's results. The RAM is now an explicit `altsyncram` instance, every
compile checks the netlist for this kind of difference
(`output_files/dec_vax_timing.txt`), and `mmudiag.bin` names a stuck PFN
bit on the board (step T). Confirmed on the board with the build of 17
November 2026: `mmudiag.bin`, `mmutest.bin` and EVKAE (tests 1-2 and 4-11)
pass on the DE10-Nano.

### M9 - Boot like an 8600 (M)

- VMB.EXE, DEC's primary bootstrap, loaded at `0x200` with R0 = device type,
  R1 = adapter TR, R2 and R3 = unit, R5 = boot flags, as the 8600 console does.
  The console's side is in *OpenVMS Systems Operations Guide: VAX 8600
  Systems* (EK-V8600-OG, chapter 3): the boot command procedures on the
  console RL02 (DB0BOO.COM and the others for an RP07: device code DB), what
  they deposit in R0-R5 and `LOAD/START:@ VMB`. Done: the OSD's *Boot
  (VMB.EXE)* entry loads VMB from the SD card at 200 and deposits them
  (*Boot Device*, *Boot Flags*, *VMB Memory Test*); VMB runs on the RTL as on
  the reference simulator (README_MiSTer.md, *Booting from a disk: VMB*).
- The 8600/8650 Diagnostic Supervisor (EDSAA) from `VAX_MINIMUM_DIAGS.dsk`,
  with EVKAB (basic instructions), EVKAC (floating point), EVKAD
  (compatibility mode) and EVKAE (privileged architecture).
  On the core it goes on the Massbus disk. The first board test stopped
  after VMB: the supervisor's bootstrap, DIAGBOOT, asks the console for the
  microcode version through the logical console, and the console registers
  were still the 780's. Done: the 8600's console registers, with the
  console terminal, remote services, EMM and logical console lines and the
  logical console's requests (*VAX Hardware Handbook* 1986, chapter 10;
  `rtl/cons86.v`, `tests/mmu/t60_cons86.s`); the supervisor boots from the
  disk to `DS>` on the RTL in simulation, 5.3 s after VMB starts, and loads
  EVKAE from it once the RH780 leaves maintenance mode on an INIT written
  with CR<3> clear, as the supervisor leaves it after checking the adapter
  (`tests/mmu/t51_mba.s`). Confirmed on the board with the build of 21
  November 2026: the supervisor boots from the RP07 and loads EVKAE from
  it. In the full-system simulation EVKAB, EVKAC and EVKAE loaded from the
  disk pass as their images do, and so they do on the board (the build of
  21 November 2026: EVKAB and EVKAC in full, without QUICK, and EVKAE's
  tests 1-2 and 4-11). With compatibility mode (below) EVKAD and EVKAE's
  test 3 pass too, in simulation and on the board (the build of 24
  November 2026). Before that, `tests/evkae/mkdsimage.py` brought the supervisor over
  as a memory image taken from a simulator at its `DS>` prompt, with any of
  the four exercisers loaded; that is how EVKAB, EVKAC and EVKAE ran, and
  the images still work.
- NetBSD/vax, the rehearsal before VMS: a complete, free OS whose kernel
  still supports the 8600 (NetBSD 11.0, July 2026: `options VAX8600`,
  `abus0 at mainbus0`, `sbi* at abus0`, `mba* at sbi?`, `hp* at mba?` in
  GENERIC; `sys/arch/vax/vax/ka860.c`). It boots differently from VMS: VMB
  with R5<3> (the OSD's *Boot Flags* `8 Boot block`) reads LBN 0 of the
  RP07, NetBSD's boot block (`xxboot`, which VMB enters at offset 8) reads
  LBNs 1-15 through VMB's QIO routine and loads `/boot`, and `/boot` reads
  the kernel with its own RH780 driver. What the kernel asks of an 8600,
  read from its source: SID type 4; SBIA 0's configuration register at
  2008 0000 and a machine check for the absent SBIA 1; machine checks for
  the empty SBI nexus slots; CSWP and MERG at start, ACCS (no FPA); the
  logical console's "clear warm start", "clear cold start" and "reboot"
  requests through TXCS and TXDB; EHSR cleared after a machine check; the
  interval timer and TODR. The console RL02 driver only takes SCB vector F0
  until it is used. The core has all of these. Done: the RP07 image,
  `tools/netbsd/mkimage.py`. NetBSD's install ISO does not boot on the
  reference simulator's 11/780 and 8600 (its `/boot` corrupts the kernel it
  reads from the CD; port-vax, March 2024), so the script installs on the
  simulator's MicroVAX 3900 onto an RA92 labelled with the RP07's geometry,
  cuts that to an RP07 image and boots it once on the 8600 model, to the
  login prompt. Two bugs in NetBSD 11.0 keep it from using any Massbus disk
  (`hp.c` reads the label through partition `a`, `disksubr.c` indexes a
  page table with a byte address); `tools/netbsd/nbpatch.py` patches both
  into the kernel. Then NetBSD found three bugs in the core, all fixed with
  a test: the RH780's SR<16> was a latch instead of the ATTN line (t51,
  t52); LDPCTX executed on the kernel stack - undefined in the SRM, and how
  NetBSD's soft interrupts give the CPU back - saved SP in ISP (t65); and
  the write intent of a modify operand's read stayed on for the next
  reference, so an instruction fetch from a read-only page took an
  access-control violation (t66). README_MiSTer.md, *Booting NetBSD*, has
  the story and how to boot it. In the full-system simulation NetBSD now
  boots single user and runs `ls /` with the reference simulator's output
  (41 million instructions; the model runs some 5 000 a second, and `make
  -C sim save` adds checkpoints for runs like this); multi-user is for the
  board.

**Done when:** the Diagnostic Supervisor's exercisers pass and NetBSD boots
multi-user. Done: confirmed on the board with the build of 27 November
2026 - NetBSD boots from the RP07, and the tests pass there as in
simulation.

### M10 - OpenVMS VAX 7.3 (L)

- Install OpenVMS VAX 7.3 on an RP07 image (on a simulator), copy the image
  to `/media/fat/games/DEC_VAX/`, mount it from the OSD, boot through VMB.
  Done: `tools/vms/mkimage.py` installs it from the V7.3 CD image on the
  reference simulator's 8600 as an 8600 with a CD-ROM drive on a UDA50
  would (standalone BACKUP from the CD onto the RP07, then the installation
  procedure and AUTOGEN on the RP07) and boots the result once more with
  only what the core has, to the login prompt (README_MiSTer.md, *Booting
  OpenVMS*).
- Whatever goes wrong is chased with the trace comparison, the reference
  simulator booting the same image. The first boot on the RTL, in the
  full-system simulation, went as on the reference simulator to the
  `%WBM-I-WBMINFO` message and then printed nothing more. TODR's made-up
  initial value was behind the time VMS had kept on the disk, so VMS asked
  for the date - and the question never came out: VMS's console driver
  stops the console line with a transmit mask of 0 and writes the next
  mask only while TXCS<7> is set, otherwise its transmit interrupt routine
  writes it at the next interrupt; the core's console cleared TXCS<7> with
  no line enabled, and no interrupt came. Now the console offers ID F
  ("no lines currently enabled") with TXCS<7> set and an interrupt, as the
  reference simulator does (`rtl/cons86.v`, `tests/mmu/t67_txidle.s`).
  And TODR comes from MiSTer's real-time clock at power-up, as the 8600's
  battery-backed TOY clock would have kept it (`rtl/mister/vax_toy.v`,
  checked against the C library's calendar for 100 000 dates by
  `make -C sim toytb`). With both, VMS goes on into its startup procedure
  in the full-system simulation (`%STDRV-I-STARTUP`, with the date from
  MiSTer's clock). Then a process went round VMS's image rundown loop
  (REMQUE @0(R1),R0 / INSQUE (R0),@4(R2)) for ever: r-vax's INSQUE and
  REMQUE wrote their links one by one, and a page fault on a later link
  restarted them with the queue half changed, where the SRM does them only
  "if all memory accesses can be completed". Now they check every location
  first (`rtl/ucode.def`, `tests/mmu/t68_queflt.s`), merged with Akio
  Itoh's fix of REMQUE, found first on his Arty S7 port (pull request #2,
  t69). The board's first VMS boot (the build of 28 November, without it)
  stopped there too. With it the simulation reaches `%DCL-S-SPAWNED`
  (44 million instructions); the reference simulator needs some hundred
  million to the login prompt, hours for the model at some 5 000 a
  second, minutes for the board.
- Akio Itoh's Arty port found that the interrupt microcode read the
  requested level twice: an interval clock request coming in between sent
  a software interrupt down the hardware path, a machine check and halt
  code 5 at VMS's boot now and then (pull request #3, t70; this core
  failed it too).
- 4.3BSD and VAX/VMS V4.6, as on Akio Itoh's Arty S7-50 port of this core
  (its branch `arty-s7`). `tools/bsd43/mkimage.py` installs 4.3BSD from
  its distribution tape's files on the reference simulator's 8600, the
  whole distribution on one RP07, with no getty on the DZ11 lines the core
  did not have then (now it has them, a getty on each); 4.3BSD boots as the
  8600's console booted it, with the
  command files and the /boot of 4.3BSD's `/sys/consolerl`: the console
  loaded /boot at 0 and started it at 2 with the boot device in R10 and
  the flags in R11, which `tools/bsd43/mkboot43.py` turns into a program
  for the OSD's Load Program. 4.3BSD prints for programs with even parity
  in bit 7, for a 7-bit terminal: the OSD's *Terminal* option takes 7 bits
  and parity (`vax_system.v`). VMS V4.6 comes from its tape with Akio
  Itoh's installation (`tools/vms/mkvms46.py`, `stabackit.py`, and
  `mkimage46.py` around them), and boots through VMB as V7.3 does. His
  tests are in `tests/mmu` (t69-t82) and pass here.
- The on-screen terminal answers what VMS's terminal driver asks a VT100
  (`SET TERMINAL/INQUIRE` at login): its device attributes for `ESC [ c`
  and `ESC Z`, its status and the cursor position (`vt_term.v`,
  `sim/term_test.py`).
- Licences: HPE stopped issuing OpenVMS hobbyist licences in 2020, VAX
  included, and VSI's community licence covers only x86-64. OpenVMS VAX boots
  without a licence and lets you log in on the console, with `%LICENSE`
  warnings. The core will not ship any VMS media; where they come from is up
  to each user.

**Done when:** OpenVMS reaches `Username:` on the console and runs DCL.
Done: the build of 29 November 2026 boots OpenVMS VAX 7.3 on the board
and passes `mmutest.bin`'s 74 tests there.

### M11 - The rest of the 8600 (optional)

- PDP-11 compatibility mode - done ([docs/CMODE.md](docs/CMODE.md)):
  the PDP-11 instructions decoded in hardware (`rtl/cmdecode.v`), their
  operand specifiers evaluated as the CPU evaluates VAX ones and their
  operations in microcode, REI into it with its checks, the compatibility
  mode exceptions (SCB 30), the odd address abort, trace, memory management
  faults with restart. Only the RSX application layer uses it, and VMS runs
  without it, but the 8600 has it: EVKAD and EVKAE's REI test (test 3)
  pass with it, in simulation and on the board (the build of 24 November
  2026, which meets timing with 1.77 ns of setup slack and uses 64 % of
  the ALMs).
- The console terminal as a VT100 for full-screen programs - done in
  simulation, the board next: the scrolling region, origin and autowrap
  modes, tab stops, the cursor key and keypad application modes, and the
  VT102's insert and delete line (`sim/term_test.py`).
- The DW780 serving a DMA burst while a BRRVR read waits for the bus -
  done (Akio Itoh's fix, found with his DEUNA; `t83`), and granting no
  new NPR until the vector has been read, as the DW780 takes the grant
  itself (his second fix: 4.3BSD's machine check on BRRVR 5 under bulk
  telnet output; `t95`). The logical
  console's memory array configuration (function 13) - done (`t84`).
- The 8600's own diagnostics, from DEC's field service tapes
  (`tools/ansitap.py`, `tests/edsaa/mkdiagdisk.py`; README, *Running the
  8600 diagnostics*) - EDKAX, the CPU kernel exerciser: done in simulation
  for what the core has - the 8600's registers (MDECC, MENA, MCCTL, DFI,
  ESPA, ESPD; NICR write-only), the machine check frame as EDKAX reads it
  (EVMQSAV the E-box's last reference, `t93`), the logical console's slot
  mask, the console reboot (CRBT: TODR stops, `t92`), a machine check
  putting back only the I-box's register log, PAMACC writing the entry it
  names (`t94`); SBI faults (test 16, and EDCLA on the DW780 and the
  RH780: all pass): SBIA 0's maintenance register forces parity, write
  sequence, unexpected read data and multiple transmitter faults, every
  nexus detects them as on a real SBI, the SBIA's fault latch holds SBI
  FAULT and interrupts through SCB 5C (`t96`); a passive release gives the
  TR 0 vector; loopback. The console RL02 (tests 17 and 18, and the IPR
  checks of tests 1 and 7): STXCS and STXDB answered as the console
  program answers them, from the console pack's image (`t97`), and DEC's
  CNSL/DIAG pack built from the update tapes (`tools/mkconspack.py`).
  Left: what needs parity errors put into DEC's microcode or the cache
  (tests 11 to 15).
- DEC's repair diagnostics for the adapters and the devices (README,
  *Running the I/O diagnostics*) - done (in simulation, and on the board
  with bundle 28):
  EVCAA (RH780, 20 tests) and EVCBA (DW780, 54) pass; EVRHA (RP07) passes
  but for its two data tests, which need the RP07's track descriptors and
  headers on the platter; EVDAA (DZ11) passes; EVDWA (DEUNA) passes its
  port tests, not those that run code in the DEUNA's own processor; under
  VMS V4.6 (in simulation) EVDWB passes its tests of the DEUNA's packets, 5
  to 12, and EVDWC, the network's exerciser, talks to a second VAX. What
  they found, all fixed after DEC's manuals: the RH780's maintenance mode
  and data path, a processor's byte or word modify of a Unibus register as
  a DATIP and a DATO (the SBIA's read modify, as the VAX architecture
  requires), the DW780's ordering of register routines after its own
  Unibus cycle, its own registers written by DMA, its purges and
  initialization timing, and the RP07's microdiagnostics, diagnostic mode
  and maintenance cylinders.
- Tapes - done in simulation, the board next: a second RH780 (TR 9) with a
  TM78 formatter and two TU78 drives (`rtl/mister/vax_tm78.v`), after DEC's
  TM78 User's Guide, their tapes `.tap` images on the SD card. 4.3BSD
  (`mu0`: dd, tar), VMS V4.6 (`MFA0:`: INITIALIZE, COPY, BACKUP) and DEC's
  magtape reliability diagnostic EVMAA (at 1600 and 6250 bits per inch, no
  errors) use them; `tools/tape.py` makes blank tapes and tapes with files of
  the PC, and gets files off them. The simulator has no TM78 to compare with:
  `tests/tape` gives it random commands and compares with a model of it, and
  `t105` is about what those leave out.
- A DZ11 on the Unibus - done (`rtl/mister/vax_dz11.v`, from Akio Itoh's
  `arty_dz11.v`, after DEC's DZ11 manuals: the master clear, the UARTs'
  holding registers, the silo, the scanner, maintenance mode, DC003
  interrupts; t85-t88): eight lines, line 0 on the MiSTer UART (OSD), and
  PPP for NetBSD through it.
- Terminals on the DZ11's other seven lines - done, on the board with VMS
  V4.6 since the build of 25 December 2026
  (README, *More terminals: the DZ11*): each is a telnet session to the
  MiSTer, port 8600, with a program on its Linux
  (`tools/net/decvax_tty.c`) and a mailbox in the DDR3 beside the DEUNA's
  (`rtl/mister/vax_dzmb.v`, `vax_ddrarb.v`). Modem signals and flow control as
  a modem's and a terminal's. Tried with random characters
  (`sim/dz_tb.cpp`), with t107 on null modems, with the program on a PC
  (`tests/net/tty.py`), and with both together, sessions on simulated VAXes
  with VMS V4.6, OpenVMS 7.3, 4.3BSD and NetBSD.
- The 8600's own console (`>>>`, BOOT, EXAMINE, DEPOSIT, CONTINUE, HALT) -
  done (on the board, with VAX/VMS V4.6, since the build of 23 December
  2026: [docs/CONSOLE.md](docs/CONSOLE.md)): the
  console module, a PDP-11 with the T-11's instructions and 256 KB
  (`rtl/mister/vax_csl.v`, `t11.v`), runs DEC's own console program, V9.11, under
  RT-11 from the console pack, bit for bit; what stood around the T-11 -
  its PROM, the serial ports, the power supplies' monitor, the diagnostic bus
  into the CPU, the console support microcode - is played by a firmware of
  our own on the same processor (`cslfw.s`). On with the OSD's *Console*; r-vax's
  monitor stays for whoever has no pack. It boots VMS, NetBSD and, from
  4.3BSD's own command files, 4.3BSD; Ctrl+P, HALT, NEXT and CONTINUE work
  with them running, and VMS's shutdown asks it for the reboot; EDKAX's
  tests that wait for ever without it (3, 5, 8, 9, 21-26) pass, all but
  those that break the 8600's parity on purpose (11-15).
- Console RL02 (`CSA1:`) through STXCS/STXDB - done for the Diagnostic
  Supervisor and EDKAX (`rtl/mister/vax_stx.v`, OSD *Console RL02*);
  *Boot Device* CSA1 boots from it as `BOOT CS1` does (VMB asks for the
  standalone volume and loads SYSBOOT from it, in simulation); VMS's
  console driver (CVDRIVER: EXCHANGE, STABACKIT CSA1:) - on the board too
  (bundle 27: EXCHANGE on the console pack, a standalone BACKUP kit
  written with STABACKIT and booted from CSA1).
- A UDA50, the Unibus's controller for the RA disks (MSCP) - done in
  simulation, the board next (README, *The UDA50 and its RA disks*;
  docs/IO.md): `rtl/mister/vax_uda.v` and its firmware, `udafw.s`, on a T-11
  as the real one's is on its own processors, after DEC's port description,
  the MSCP specification and the UDA50's manuals; two disks mounted with the
  OSD, from an RA80 to an RA92 by the size of their images, and *Boot Device*
  DUA0. VMS V4.6 and 7.3, 4.3BSD and NetBSD use them and start from them, and
  DEC's own exerciser of the UDA50 and its disks, EVRLJ, passes. To make room
  for it the terminal on the screen became a program too, on the same
  processor (`vtfw.s`): the FPGA was at 92 %.
- 64 or 128 MB with larger SDRAM modules.
- Ethernet - done (README, *Ethernet: the DEUNA*): on the board, with the
  build of 24 December 2026, 4.3BSD and the PCs of a wired network ping each
  other; the other systems there next. A DEUNA on the Unibus, on with the OSD:
  `rtl/mister/vax_deuna.v`, from Akio
  Itoh's `arty_deuna.v`, after DEC's *DEUNA User's Guide*
  (EK-DEUNA-UG-001): the port commands and the INTE interlock, the
  self-test's seven seconds, every port control block function with its
  checks (counters, system ID parameters, load server address among
  them), transmit polling and receive buffer acquisition as the guide
  describes them, chaining, LOOP, HDPX, and the maintenance messages its
  microcode answers on its own (loop, request ID, system ID); t89-t91. Its
  frames go through a mailbox in the DDR3 (`rtl/mister/vax_ethmb.v`, laid
  out as MiSTer's own program has it for its workstation cores) to a
  program on the MiSTer's Linux (`tools/net/decvax_net.c`) that makes the
  VAX a station on the MiSTer's wire, or its neighbour on its Wi-Fi. Tried
  with random traffic (`sim/net_tb.cpp`, which found a DMA request lost
  while the Unibus was being given back), with the program between three
  network namespaces of a PC (`tests/net`), and with both together, the
  full-system simulation on a PC's network: 4.3BSD with telnet and ftp
  sessions, NetBSD with an address from a DHCP server, OpenVMS 7.3 logging
  in to VMS V4.6 with LAT, each on a simulated VAX. DEC's EVDWB passes its
  packet tests (it found the twelve packets a DEUNA keeps when it has no
  receive buffer). Left: the same inside MiSTer's own program, which would
  make the separate one unnecessary.
- Speed: instruction prefetch - done (on the board since bundle 15): the
  instruction buffer holds eight bytes as the 8600's I-box does (the
  longword being decoded and the next, prefetched while the bus is free),
  and a displacement in those eight bytes is taken in one clock; 18 % on
  4.3BSD's boot (CPI 46.7 to 39.5), 22 % on `bench.bin`. References in
  three clocks and microcode steps back to back - done (on the board since
  bundle 18: `bench.bin` 1.80 MIPS, clk_sys still 1.5 ns of slack): a
  reference inside a longword goes through the aligner at once and a
  translation buffer hit costs no clock (a cache hit is three clocks from
  strobe to data instead of seven), and a microcode step that goes on in
  sequence to one that does not need its result runs straight into it,
  with no PREEXEC between them; together 17 % on 4.3BSD's boot (CPI 39.5 to
  33.8). Operand specifiers and write backs in fewer clocks - done (on the
  board since bundle 19: `bench.bin` 2.245 MIPS, clk_sys 1.9 ns of slack):
  a literal or register operand in one clock (ASETUP), the address of a
  displacement, register deferred or absolute operand and the value of an
  immediate one in ARG_GETBWL, straight from the instruction buffer, and
  register write backs in ENDINST; 25 % on 4.3BSD's boot (196.9 to 157.0
  million clocks to `Changing root device`, CPI 33.8 to 26.0). The
  instruction stream and the microcode, more of it at once - done (on the
  board since bundle 20): the instruction buffer moves on to the
  prefetched longword without an S_FILLUP, an instruction's first microcode
  step has no PREEXEC, and a conditional microcode goto is taken to be not
  taken; 12 % on 4.3BSD's boot (157.0 to 140.2 million clocks, CPI 26.0 to
  22.5). Results passed on, branch targets fetched early, fewer states
  around the references - done (on the board since bundle 30): a step's
  result straight into the next step's operands, an unconditional goto's
  target read ahead, the step after a microcode reference with no PREEXEC,
  a branch's or a jump's target read while the branch runs and decoded
  from there, an operand in memory read from the state that has its
  address and stored as the read ends, ENDINST taking the next opcode
  itself, the next prefetch as one is taken; 20 % on 4.3BSD's boot (141.3
  to 113.6 million clocks, CPI 22.5 to 17.3), 19 % on VAX/VMS V4.6's (481.0
  to 389.4 million clocks to the first `job terminated`), `bench.bin` 2.40
  to 3.12 MIPS. (On the way, the memory port's turn for DMA, which a CPU
  this busy could keep from it: *docs/IO.md*.) References not waited for,
  branches without microcode, strings by longwords - done (on the board
  since bundle 30: `bench.bin` 3.2 MIPS, Dhrystone 9 000 a second, clk_sys
  1.5 ns of slack), chosen by measuring with Dhrystone 1.1, which real 8600s
  were measured with: CALLS and RET push and pop beside their microcode,
  MOVC, CMPC, LOCC and SKPC work by longwords, a branch ends in S_DECODE,
  the opcode comes from any longword at hand, MTPR and MFPR go through a
  table, EDIV uses the divider; 20 % on 4.3BSD's boot (113.6 to 91.1
  million clocks, CPI 17.3 to 14.1), 18 % on VAX/VMS V4.6's (389.4 to
  321.0 million), Dhrystone 5 291 to 9 009 a second, where an 8600 had 6 423.
  **That is the goal reached**: the core is not slower than the machine it
  is modelled on any more. More is there to be had (S_DECODE's clock, the
  bit field and bit branch microcode, unaligned references), but it would
  only take the core further from an 8600.
- A real VAX 8600's speed - done in simulation, the board next: the OSD's
  *CPU Speed* makes every instruction take what it took on one. The times
  come from nine integer programs that were timed on real 8600s in 1986; the
  core runs all of them within 5 % of those (README_MiSTer.md, *A VAX
  8600's speed*).
- Tests nobody thought of - done: random programs with interrupts and page
  faults at random, against the reference simulator (`tests/fuzz`), and a
  board version (`software/fuzztest.bin`). They found two mistakes of
  r-vax's microcode that DEC's exercisers pass (EDIV, INSQUE) and two of
  this core's own before they reached the board. Since bundle 31 with
  PDP-11 compatibility mode code, all access modes and protections, and a
  disk transferring at the same time.

## Test programs along the way

| Program | What it exercises | When |
|---|---|---|
| EVKAA V8.0 | basic instructions | passes now |
| `tests/mmu` (109 programs) | memory management, faults and restart, FPD, PROBE, LDPCTX/SVPCTX (also LDPCTX on the kernel stack, as NetBSD uses it), REI, CHMx, BPT, XFC, halt codes, IPRs, reserved addressing modes, CASE, BBx, ACB, arithmetic traps, trace, the string, queue and decimal instructions, the octaword and floating point instructions (random operands), the I/O side, PDP-11 compatibility mode (random operands too), the 8600 console's transmitter with no line enabled, INSQUE and REMQUE faulting halfway, the interrupt level race, code on kernel read-only pages (Akio Itoh's t69-t82), a vector read during a device's DMA burst (t83), the logical console's memory array configuration (t84), the DZ11 (t85-t88 and t107, after DEC's manuals), the DEUNA (t89-t91, after DEC's User's Guide, its frames sent back by the bench), the fault address with the prefetch at work (t100), EDIV, CALLS and RET at every stack alignment, MOVC interrupted at every point, INSQUE's condition codes (t101-t104), the TM78 (t105) and both Massbuses transferring at once (t106), the UDA50 (t108), compared with the reference simulator | pass now |
| `tests/fuzz` | random programs: any instruction, any operands, any addressing mode, PDP-11 code, access modes and protections, with timer interrupts that take their pages away and the disk transferring meanwhile, compared with the reference simulator | some 10 000 programs pass |
| `tests/tape` | random commands for the TM78 and its two TU78s: every function, both directions, records of any length, bad records, short tapes, transfers with other byte counts; registers, memory and the tape images compared with a model written after DEC's guide | some 230 programs of 60 commands pass |
| `make -C sim uda` | the UDA50 with a host and four disks: initializations, MSCP commands and mistakes at random, compared with a model of its server | 200 rounds, 34 000 commands, pass |
| `software/fuzztest.bin` | 40 of them on the core itself, 100 times each with other interrupts, while a disk is read if there is one | passes on the full-system model, and on the board without the disk (bundle 30's) |
| `software/mmutest.bin` | the same programs on the core itself, self-checking | passes on the full-system model and on the board |
| EVKAB (Basic Instructions Exerciser) | every integer, branch, bit field, queue, character string and decimal instruction, with every addressing mode, page faults on the operands, timer interrupts and trace | all 161 tests pass under the Diagnostic Supervisor image, and loaded from the RP07 (QUICK in simulation, in full on the board) |
| EVKAC (Floating Point Instructions Exerciser) | every floating point instruction of the four formats, with every addressing mode, page faults on the operands and timer interrupts | all 98 tests pass under the Diagnostic Supervisor image, with the QUICK flag and without it (page faults on the operands), and loaded from the RP07 (QUICK in simulation, in full on the board) |
| EVKAE (Privileged Architecture Exerciser) | interrupts, exceptions, REI, CHMx, IPRs, interval timer, memory management, kernel stack not valid, PROBE, LDPCTX/SVPCTX - DEC's own test of the MMU work | all 11 tests pass, in simulation (loaded from the RP07 or as an image) and on the board |
| EVKAD (Compatibility Mode Instructions Exerciser) | REI into compatibility mode and the exceptions out of it, the single and double operand and program control instructions | its 4 tests pass, loaded from the RP07, in simulation and on the board |
| Own C and assembler tests | each new instruction and exception, traced against the reference simulator | from M3 |
| SVK | MMU, SCB, interval timer and console interrupts, software interrupts, SVPCTX/LDPCTX | M5 |
| Random-operand comparison with the reference simulator | decimal, string, floating point (done) | M6, M7 |
| EDSAA + EVKAB, EVKAC, EVKAD, EVKAE | DEC's own exercisers under the 8600 Diagnostic Supervisor, booted from the RP07 | M9: the supervisor boots from the RP07 (simulation and board) and loads the four exercisers from it, which pass |
| NetBSD/vax | a complete OS | M9: single user and `ls /` in the full-system simulation; boots on the board |
| OpenVMS VAX 7.3 | the goal | M10: boots on the board (the build of 29 November 2026); in the full-system simulation to `%DCL-S-SPAWNED` |
| 4.3BSD, VAX/VMS V4.6 | the systems Akio Itoh's Arty S7 port of this core boots | M10: images from the distributions (`tools/bsd43`, `tools/vms`); both boot on the board (`dec_vax_20261129.rbf`); in the full-system simulation, 4.3BSD single user and multi-user to a root login, VMS V4.6 to DCL (`SHOW SYSTEM`) |

## SVK, the vax-kernel repository

[javimunhoz/vax-kernel](https://github.com/javimunhoz/vax-kernel) is **SVK,
Simple VAX Kernel** (Javier M. Mellid, 2013, BSD licence): bootstrap, loader,
kernel and shell. It is software that runs on a VAX, not part of the hardware,
and it is the right size to test the MMU: it relocates itself to 1 MB, builds
S0, P0 and P1 page tables and turns on MAPEN, jumps into S0 space, sets up the
SCB, runs the interval timer and console receive interrupts, switches processes
with a software interrupt (IPL 3) and SVPCTX/LDPCTX, and offers a shell with
mutex, clock and console tests.

It was written for a MicroVAX 3900, so two things change for the 8600, both in
SVK and not in the core: the interval timer needs NICR loaded for a 10 ms tick
(the MicroVAX timer has a fixed period), and the kernel image is loaded with
the OSD loader together with a small parameter block giving the memory size,
instead of through the MicroVAX ROM's boot services. SVK wants at least 8 MB.
Building it needs the cross-compiler from milestone 3.

## Other VAX implementations: reference, not parts

- **DEC documentation**: the *VAX Architecture Reference Manual*, DEC STD 032,
  the VAX 8600 training print set and I-box microcode listing; the ones each
  part of the MMU follows are listed in [docs/MMU.md](docs/MMU.md).
- **peterbjornx/comet-rtl**: the VAX-11/750 rebuilt from its schematics, running
  DEC's microcode. A faithful 750 - which is exactly why its parts do not
  belong in an 8600 built on r-vax. Worth reading for how DEC built a
  translation buffer (`src/mic/tlb.v`: 512 entries, 2-way, split by VA bit 31;
  the 8600's is direct mapped) and the access checks.
- **glennswest/vax**: an early VHDL VAX-11/780. Its MMU (`rtl/mmu/vax_mmu.vhd`)
  was read while building ours: a 64-entry TLB searched linearly, P0BR and
  P1BR used as physical addresses, S1 mapped through SBR, no length or
  protection checks, no modify bit, no fault parameter, a 26-bit PFN. It is
  a sketch of the idea rather than the VAX rules, so nothing of it is used.
- **NetBSD/vax** (`sys/arch/vax`, maintained by r-vax's author): shows what an
  operating system expects from an 8600.

## Alternative considered: MicroVAX 3900

A MicroVAX 3900 (KA655) would need less CPU work, because VMS emulates 62 of
the instructions in software on a MicroVAX. It would also change what the
machine is: Q-bus instead of SBI, the KA655 firmware and its `>>>` console,
MSCP disks, a different interval timer and SID. dec_vax is an 8600, so it
stays one.
