# The VAX 8600's own console

A VAX 8600 is started, stopped and repaired by another computer inside its
cabinet: the console module (L0201), a DCT11 - the "T-11", a PDP-11 on a
chip - with 256 KB of memory, that runs a program of DEC's own under RT-11
from an RL02, the console pack. It loads the microcode of the CPU it is about
to start, sizes the memory, reads the front panel's switches, answers to
`>>>`, and stays between the CPU and the terminal while the machine runs.

With *Console: VAX 8600 (pack)* in the OSD the core has that module, and what
the operator talks to is DEC's console program, not an imitation of it:
RT-11FB and `ED0AA.SAV` (VAX 8600 Console V9.11), bit for bit as they are on
the CNSL/DIAG RL02. This note says how the module is built, what the program
expects of its hardware, and what each thing was found out from.
[README_MiSTer.md](../README_MiSTer.md), *The 8600's own console*, says how
to use it.

## Sources

| Document | Used for |
|---|---|
| *VAX 8600/8650 Console Software Specification*, EY-4818E-DX-0001 (1986) | What the console does: the PROM's operation and commands (chapter 3), the console's functions and its communication with the CPU (chapter 5), initialization (6), the commands (9) |
| *VAX 8600/8650 System Fault Isolation Manual*, EK-8600S-MM-004 | The console's registers in outline, the serial diagnostic bus, the EMM's registers |
| *VAX Hardware Handbook*, volume 1 (1986), chapter 10 | The CPU's side: RXCS, RXDB, TXCS, TXDB, STXCS, STXDB, the logical console |
| *RLV12 Disk Controller User's Guide*, EK-RLV12-UG | The console disk's controller |
| *DCT11-AA User's Guide*, EK-DCT11-UG | The processor |
| The console software itself, from the console pack | Everything else: the addresses, bits, packets and answers below are those the program uses. `CONSOL.MEM` and the signal files (`*.CDF`) on the pack name many of them |

DEC's software does not come with the core; `tools/mkconspack.py` builds the
pack from DEC's tapes.

## One processor for two programs

The module's own processor is `rtl/mister/t11.v`, a PDP-11 with the DCT11's
instruction set. Around the real one stood 256 KB of memory with a map, a
PROM, the CBUS RAM it shares with the CPU, three serial ports, a clock chip,
an adapter to a Q-bus with a disk controller, the serial diagnostic bus into
every module of the CPU, and, at the end of one of the serial ports, another
microprocessor that looks after the power supplies (the environmental
monitoring module, EMM). Built out of logic, all of that would not fit. So
only what has to be fast is logic (`vax_csl.v`): the memory, its map, what the
diagnostic bus shifts. The rest is played by a second program, the module's
firmware (`rtl/mister/cslfw.s`), on the same processor:

- `t11.v` has two sets of registers. *Context 0* is the T-11 that DEC's
  software sees. *Context 1* runs the firmware, from its own 16 KB.
- The I/O page, 174000-177777 (addresses here are octal, as the PDP-11 has
  them), is a memory of cells that both contexts reach. Each cell can be
  marked: *watched on write*, *watched on read*. When DEC's software touches a
  watched cell, context 1 runs before the software's next instruction, does
  what the hardware would have done, and leaves in the cells what the
  software is going to read.
- Other things wake the firmware too: a millisecond, a character typed, the
  CPU writing one of its console registers or halting, an instruction fetched
  from the PROM's addresses.
- `MFPI` and `MTPI`, which a DCT11 does not have, reach context 0's registers
  and memory from context 1.

DEC's software cannot tell: between two of its instructions everything has
happened. The processor runs 4 to 8 million instructions a second, some ten
times the DCT11, and the firmware takes about half of its time while the
console starts, nearly none when it waits at `>>>`.

```
          DEC's RT-11 and console program        the firmware (cslfw.s)
                    context 0          t11.v          context 1
                        |                                 |
     256 KB, map -------+---- cells 174000-177777 --------+---- events
                              (watched)                   |
     terminal, CPU console registers (cons86.v, vax_stx.v)+
     console pack (hps_io block device 2) ----------------+
     the CPU's console port (cpu.v): registers, memory ---+
```

`vax_csl.v` has the firmware's registers in its header. The CPU's console
port is the one the core's console monitor uses: general registers, processor
registers, physical and virtual memory of a halted CPU, go, one instruction,
halt. With this console it also takes bytes and words, and writes the PSL.

## What the software sees

| Address | |
|---|---|
| 000000-163777 | Memory: 256 KB behind the map |
| 164000-173777 | The PROM. Power-up starts at 172000, a console reboot at 172004, an unexpected interrupt at 172010 |
| 174000-174043 | The CBUS RAM (below) |
| 174400-174403 | The serial diagnostic bus: 400<6> = DC power is good, 401 data, 402 the channel <7:3> and its control <2:0>, 403 the command |
| 175000-175007 | The time of year clock, an Am9513: counters 3 and 4 have it in 10 ms |
| 175400-175427 | Three 2661 PCIs: the console terminal, the remote port, the EMM. Even addresses are read (data, status, mode, command), odd ones written |
| 176000-176017 | The map: a 6-bit physical page for each 4 KB page |
| 176020-176023 | Jumpers: the machine's serial number and plant |
| 176040-176043 | MCSR0-MCSR3. MCSR0: <0> interrupts, <1> the millisecond clock's, <2> the CPU's, <3> the map is on. MCSR1: <1>, <2> the memory bus and the CSM are enabled, <3> CPU reset, <4> a request to the CPU. MCSR2: <6> CPU KEEP ALIVE, set by the CPU at every instruction. MCSR3, written: <7:5> = 1 dismisses the clock interrupt, 7 boots the console again; read: <6> AC power is good |
| 176400-176407 | The Q-bus adapter: 400 <0> request, <1> granted, <2> write, <3> read, <4> interrupt acknowledge; 404 data, 406 address. The RLV12 is at 174400 behind it |
| 176402, 176403 | <7:0> of 403: the hardware's ECO level |

Interrupts, vector and priority: 104 the millisecond (6), 114 STXCS (6), 120
TXCS (5), 124 RXCS (5), 130 the Q-bus (5), 134 the EMM's port (5), 64 the
terminal's (4), 60 the remote port's (4).

The CBUS RAM is what the two computers share:

| Address | |
|---|---|
| 174000 | TXDB, the byte the CPU wrote |
| 174001 | TXCS<19:16>, the lines the CPU enabled |
| 174002, 174003, 174004, 174005 | STXCS: function, block, answer |
| 174006-174012 | The CSM's answer, a longword and its status |
| 174013-174017 | TODR written by the CPU |
| 174020-174023 | RXCS<19:16>; RXDB: line, carriers, byte |
| 174024 | STXDB |
| 174026-174032 | A packet for the CSM: two words, and <7> it is there, <6> more follow |
| 174033 | TXCS<11:8>, the line ready for the next byte |
| 174034-174037 | The time the console has |
| 174040-174043 | <7>: TXCS, RXCS, STXCS, TODR ready. The console sets them, the CPU's access clears them and interrupts the T-11 |

## The PROM

The firmware does what chapter 3 of the specification says of the PROM: at
power-up its banner, the bell, three seconds in which any key goes to its
`ROM>` prompt, and the bootstrap: the pack's first block at 0, which must
begin with a NOP, started with R0 = the drive and R1 = the RLV12's address.
There is nothing to test, so the self-tests are not there. `ROM>` knows `B`
(boot), `E addr`, `D addr data` and `S addr`; `T`, `Q`, `R`, `V` and `X` are
not there. A console reboot says `?Console Reboot Initiated` and boots; a HALT
or an unexpected interrupt of the T-11 prints its registers and goes to `ROM>`.
With no pack in the drive the PROM says so and waits for one.

The number in the banner, V1.0, is this firmware's (the console program reads
it from the PROM's first byte: `CNS prom V1`): which numbers DEC's PROMs had
is not known here. A pack taken out and put back is what the RL02 makes of it,
a volume check, which is how the console program finds out.

## The EMM

The EMM is another computer: DEC's console asks it for the power supplies'
state, the temperatures and the air flow, and turns the regulators on through
it. It hangs on one serial line, in half duplex on one pair of wires, so the
console hears what it sends and compares it. A frame is 26 (SYN), 1 (2 when it
is urgent), to, from (`0` = 60 is the EMM, `8` = 70 the console), 1, the data,
a check sum of all the bytes before it (low byte first), 4 (EOT); of these the
bytes 0-2, 4 and 20 go as 20 and the byte with 100 added. The receiver of a
good frame says 6 (ACK) at once, then sends its answer the same way.

The data are a list of operations, the answer the list of their results:

| Operation | Answer | |
|---|---|---|
| 0 r | 0 r value(s) | Read register r |
| 1 r value(s) | 1 r | Write it |
| 2 r mask, 3 r mask | 2 r, 3 r | Set, clear bits |
| 4 low high | 4 low high byte | Read the EMM's memory (0007 is its PROM's revision) |
| 5 low high byte | 5 low high | Write it |
| 6 channel | 6 low high | A voltage, a current or a temperature: <7:0> the magnitude, <11:8> the channel, <15> negative |

Registers: 0 which regulators are on (<0> B, <1> C, <2> D, <3> E, <4> F, <5>
H), 1 and 2 the margins (<0> A, <1> B...; 2: high), 3 which are good (two
bytes), 4 air flow, BBU, AC LO and DC LO, 5 the switches, 6 all of them, 7 a
delay, 10-12 the limits the console gives it, 13 how each measurement stands
to them. The firmware keeps them, and says what a healthy machine says: the
regulators that were turned on are good and at their nominal voltage, five per
cent up or down with a margin set, the air is at 22 degrees C as it comes in
and at 30 as it goes out. Nothing is measured. (What the values look like is
from the console program, which prints them for `SHOW POWER`, and from EDKAX's
test 5, which checks them.)

## The serial diagnostic bus

Every module of an 8600's CPU has a channel on this bus, and through it the
console loads the control stores, sets the clocks, and reads signals by name.
A command is a byte written to 174403 (a *word* written to 174402 only puts
the two registers back, as the interrupt routines do): 1 shifts eight bits
in, 2 eight out, 4 a strobe to the channel (its meaning is in the channel's
control), 5 and 6 shift one bit. The signals the program reads by name and
that matter here:

- *Channel 34*, the front panel: the switches - <7> Halt, <6> Boot, <5>
  Restart/Halt, <4> Restart/Boot, <3:0> Local/Disable, Local,
  Remote/Disable, Remote, these low when set - and the lights.
- *Channel 7*, the clock module: its register 10 starts and stops the CPU's
  clock; 7300-7303 say that it stands. The module says it is a C, the
  revision the pack's clock files are for.
- *Channel 16*, the E-box control store, with the micro PC. What goes there is
  only summed: the sum says which *overlay* of the console support microcode
  was loaded (below).
- *Channel 17*, the micro PC, a few bits at a time.
- *Channels 12 and 24*, which memory arrays are in their slots and of what
  size: the 32 MB are eight arrays of 4 MB, in slots 1 to 8. (Two of 16 MB
  make V9.11 say `MEMORY CONFIGURATION UNSUPPORTED`.)

What is written to the other control stores is accepted and forgotten, and
other signals read as zeros. The core's microcode is its own: DEC's cannot run
on it, and the console's microdiagnostics (`DIAG` and `MHC`) have nothing to
test.

## The console support microcode

To read a register or a memory location of a halted CPU, the console loads a
piece of microcode into it, an overlay (`CSM001.BPN` to `CSM036.BPN` on the
pack), and exchanges packets with it through the CBUS RAM. The firmware takes
the packets instead. One packet is up to four longwords, sent one at a time:
174026-174031 with 174032 = 200, and 300 while more follow; whoever answers
clears <7>. An answer with data is the longword in 174006-174011 with the
status 105 in 174012, then a check sum with status 5; one without is a check
sum with 6. An error is its number alone: 1 not a valid virtual address, 2
access violation, 3 not a processor register, 4 no answer from the memory, 7
no 64 KB of good memory, 10 no restart parameter block, 11 where the CPU is
is not known.

What each overlay does (numbers in decimal, as in their names; *n* in hex):

| Overlay | |
|---|---|
| 1 *n*; 28 *n v* | Read; write: 0-4 KSP, ESP, SSP, USP, ISP, 6 P0BR, 7 P0LR, 8 PCBB, A P1BR, B P1LR, C SCBB, E SBR, F SLR |
| 2 | The CPU runs, from the PC in the scratch pad. No answer |
| 4 *n*; 7 *n v* | Read; write the E-box scratch pad: 0-E the general registers, 2E the PC, C0 the halt code, DF the SID (the console writes it), the rest the microcode's constants |
| 5, 6, 14; 8, 16 | Read; write registers of the I-box and the M-box that the core does not have: they read as zeros |
| 9 *a s*; 11 *a v s* | Read; write physical memory: *s* 0 a byte, 1 a word, 2 a longword |
| 12 *a s*; 19 *a s* | The physical address of a virtual one, to be read; to be written |
| 13 | Finds 64 KB of good memory |
| 15 *n*; 17 *n v* | Read; write: 1 the PSL |
| 20 *a* | An entry of the PAMM |
| 22 *a v* 5; 22 *a* 0 4 | Write; read back a location of an ABus adapter's register file: how the console finds out whether one is there |
| 23 | Finds the restart parameter block |
| 25-27, 33; 29-32, 34, 35 | Read; write processor registers |
| 36 | Clears the memory |

40 and 41 are initialization, and run by themselves.

The CPU's halts: the firmware puts the PC and the halt code where the
microcode would have left them, and the console program finds the CPU in its
console loop. While the CPU runs its KEEP ALIVE bit comes back every
millisecond. A request of the console with 2 in 174026 is a service the
microcode does between two instructions; any other one halts the CPU, and
with the request standing when it starts, after one instruction: `NEXT`.

## The CPU's console registers

With this console `cons86.v` and `vax_stx.v` keep the registers and nothing
else: who takes a byte, which line is offered next, what the logical console
answers, what a block of the console's RL02 is, is DEC's program's business,
through the CBUS RAM. The time of year is the core's TODR (`vax_toy.v`): the
console's clock chip is read from it, so both have MiSTer's time.

CRBT boots the console again, with the CPU running. TODR stands still
meanwhile, and goes on when the console program reads its clock.

## The console pack's bootstrap

A pack that `EXCHANGE` or this repository's older `mkconspack.py` wrote is an
RT-11 volume that does not boot: RT-11's `COPY/BOOT` writes the bootstrap, and
DEC's procedure ends with it. `mkconspack.py` does what that command does:
block 0 gets the primary driver out of `DL.SYS` (its bytes 1336-2335 of the
fourth block on), blocks 2-5 the secondary bootstrap out of `RT11FB.SYS`
(blocks 1-4), with the monitor's name in it.

## How it was checked

- `sim/t11_tb.cpp` runs random instructions on `t11.v` against a model of the
  DCT11, with interrupts and both contexts: 40 000 programs, 14.8 million
  instructions, no difference.
- `sim/csl_tb.cpp` is the module alone with a pack, a terminal and a model of
  the CPU's console port.
  `tests/console/run.py` has an operator's session for it, checked step by
  step.
- In the full system (`CONSOLE=halt`, `boot`, `rb` or `rh` with `DISK2`, in
  `sim/tb.cpp`) the console, with DEC's own pack, boots VAX/VMS V4.6 and
  OpenVMS 7.3 (`B/R5:80 DB0`: VMB's test of the memory takes too long there),
  NetBSD (`B/R5:88 DB0`), and 4.3BSD from the files 4.3BSD puts on it (`B
  HPS`); with each of them running, Ctrl+P, HALT, EXAMINE, NEXT and CONTINUE do
  what they did on an 8600. With the restart switch at Boot VMS comes up with
  nothing typed, and comes back by itself when its SHUTDOWN asks the console
  for the reboot (`CPU-REBOOT REQUESTED`).
- DEC's own test of the 8600's CPU and its console, EDKAX (README_MiSTer.md,
  *Running the 8600 diagnostics*): the tests that ask the console for
  something - command strings, a reboot, the logical console, the cold and
  warm start flags, the power supplies at each margin, the block storage, the
  CPU's halts - pass, all but those that have it break the parity of the CPU's
  memories (11-15), which the core's do not have.

## What is not there

- The remote services port: there is no modem.
- The microdiagnostics and the microhardcore tests, and what else needs DEC's
  microcode in the control stores. `SNAP1.DAT`, which the console writes when
  the CPU hangs, has zeros where the internal state would be.
- The PROM's self-tests, and its `T`, `Q`, `R`, `V` and `X` commands.
- The console's memory has no parity.

## Files

| File | |
|---|---|
| `rtl/mister/vax_csl.v` | The module: memory, map, cells, events, the firmware's registers |
| `rtl/mister/t11.v` | Its processor |
| `rtl/mister/cslfw.s` | The firmware |
| `rtl/mister/cslfw_lo.hex`, `cslfw_hi.hex`, `cslmarks.hex` | The firmware and the watched cells, made by `tools/mkcslfw.py` |
| `tools/pasm.py` | A small PDP-11 assembler |
| `tools/mkconspack.py` | The console pack, from DEC's tapes |
