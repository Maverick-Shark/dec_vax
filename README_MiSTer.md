# DEC VAX (r-vax) for MiSTer

Port of [r-vax](README.md), Anders Magnusson's VAX CPU in Verilog, to the
MiSTer FPGA platform (Terasic DE10-Nano).

**Status: the core runs real VAX software.** It boots into the r-vax hardware
console monitor, runs programs loaded from the OSD, and **passes EVKAA V8.0,
DEC's own Hardcore Instruction Test**, on a DE10-Nano and in simulation of
the full MiSTer core.
It has **memory management** as the VAX 8600 does it - translation buffer,
page tables, protection, restartable faults, PROBE, LDPCTX/SVPCTX - checked
in simulation and on the board ([docs/MMU.md](docs/MMU.md)), and the 8600's
**privileged architecture**:
CHMK/CHME/CHMS/CHMU, BPT, XFC, trace, the arithmetic traps, the reserved
instruction and reserved addressing mode faults, HALT as a privileged
instruction, the 8600's halt codes and internal registers, and a console
halt (Ctrl+P or the OSD). **Every VAX instruction** is there: the integer
ones, the **packed decimal and long character string instructions**, which
the 8600 has in hardware (a small decimal unit does their arithmetic,
[docs/CIS.md](docs/CIS.md)), and the **floating point instructions in all
four formats, F, D, G and H**, with the octaword instructions and the
two-byte opcodes (a floating point unit, exactly rounded,
[docs/FPU.md](docs/FPU.md)) - and so is **PDP-11 compatibility mode**,
which the 8600 has ([docs/CMODE.md](docs/CMODE.md)).
DEC's **VAX 8600 Diagnostic Supervisor** boots on the core from an RP07
disk image and runs its four exercisers from it: **EVKAB**, the basic
instruction exerciser, passes all of its 161 tests, **EVKAC**, the floating
point exerciser, all of its 98, **EVKAD**, the compatibility mode
exerciser, all of its 4, and **EVKAE**, the privileged architecture
exerciser, all of its 11 (see *Running the Diagnostic Supervisor and
EVKAE*, *Running EVKAB*, *Running EVKAC* and *Running EVKAD*). On the board,
the build of 24 November 2026 boots the supervisor from the disk and passes
all four in full (EVKAB and EVKAC without QUICK), and the build of 29
November all 74 tests of `mmutest.bin`.
The 8600's **I/O side** is there too: the physical address memory map,
SBIA 0 with its interrupts and DMA, the 8600's machine checks, an **RH780
Massbus adapter with two RP07 disks** whose contents are disk images on the
SD card, mounted from the OSD, another one with **two TU78 tape drives**,
their tapes images too, and a **DW780 Unibus adapter** with a **DZ11**, a
**DEUNA** and a **UDA50** on its Unibus ([docs/IO.md](docs/IO.md)): the VAX has
terminals, telnet sessions from anywhere on the MiSTer's network (*More
terminals: the DZ11*), is itself on that network (*Ethernet: the DEUNA*), and
has the disks of DEC's later years, the RA80 to the RA92 (*The UDA50 and its
RA disks*). DEC's repair
diagnostics for the adapters and the devices pass on them, but where they
need what a disk image, or the DEUNA's or the UDA50's own processors, do not
hold (*Running the I/O diagnostics*). The OSD boots a disk as the 8600's console does,
through DEC's VMB (*Booting from a disk:
VMB*): **NetBSD 11.0** (*Booting NetBSD*) and **OpenVMS VAX 7.3**, the last
VMS for the 8600 (*Booting OpenVMS*), boot from an RP07 on the board.
So do **4.3BSD**, booted with its own /boot as the 8600's console booted
it, and **VAX/VMS V4.6**, the systems Akio Itoh's Arty S7 port of the core
boots (*Booting 4.3BSD*, *Booting VAX/VMS V4.6*).
See *What is missing*, and [ROADMAP.md](ROADMAP.md) for the plan.

```
== r-vax / MiSTer   cache 16 KB   clock 50 MHz
== SDRAM module: 32 MB
== read phase 0123 = 0100  using 1
== memory test: PASS
00000000
>
```

## Contents

| Block | File | Notes |
|---|---|---|
| VAX CPU | `rtl/cpu.v` + `rtl/*.v` (r-vax) | Microcoded base instruction set |
| Microcode ROMs | `rtl/uc-*.hex`, `rtl/ucode.v` | 416 Kbit, forced into M10K block RAM |
| Memory management | `rtl/mmu.v` | 8600 translation buffer, page table walk, protection ([docs/MMU.md](docs/MMU.md)) |
| Decimal unit | `rtl/decunit.v` | Packed decimal arithmetic for the decimal string instructions ([docs/CIS.md](docs/CIS.md)) |
| Floating point unit | `rtl/fpunit.v` | F, D, G and H floating point, exactly rounded ([docs/FPU.md](docs/FPU.md)) |
| Compatibility mode | `rtl/cmdecode.v` | PDP-11 instruction decode; the operands in `cpu.v`, the operations in microcode ([docs/CMODE.md](docs/CMODE.md)) |
| Cache | `rtl/mister/vax_cache.v` | 16 KB, M10K block RAM |
| Memory | `rtl/mister/vax_sdram.v` | 32 MB on the MiSTer SDRAM module |
| MBox and SBIA | `rtl/mister/vax_io.v`, `vax_sbi.v` | Physical address memory map, SBIA 0, machine checks, DMA ([docs/IO.md](docs/IO.md)) |
| Massbus | `rtl/mister/vax_mba.v`, `vax_rp07.v` | RH780 at TR 8, two RP07 disks on SD card images |
| Tapes | `rtl/mister/vax_mba.v`, `vax_tm78.v` | A second RH780, at TR 9: a TM78 and two TU78 tape drives on SD card images |
| Unibus | `rtl/mister/vax_uba.v` | DW780 at TR 3: map, data paths, Unibus interrupts |
| Terminal lines | `rtl/mister/vax_dz11.v`, `vax_dzmb.v` | DZ11 on the Unibus (760100): eight lines, seven for terminals on the network (telnet, through a program on the MiSTer's Linux), line 0 on the MiSTer UART (OSD) |
| Ethernet | `rtl/mister/vax_deuna.v`, `vax_ethmb.v` | DEUNA on the Unibus (774510), on with the OSD; its frames go through the DDR3 to a program on the MiSTer's Linux, and out on its network |
| Later disks | `rtl/mister/vax_uda.v`, `t11.v`, `udafw.s` | UDA50 on the Unibus (772150), a T-11 with a program as the real one had its own processors, with two RA disks on SD card images |
| Console registers | `rtl/cons86.v` | The 8600's RXCS, RXDB, TXCS, TXDB: four lines, the logical console |
| Console RL02 | `rtl/mister/vax_stx.v` | STXCS and STXDB, the console block storage, from the console pack's image on the SD card |
| The 8600's own console | `rtl/mister/vax_csl.v`, `t11.v`, `cslfw.s` | The console module: a PDP-11 (the 8600's was a DCT11) with 256 KB that runs DEC's console program from the console pack, on with the OSD ([docs/CONSOLE.md](docs/CONSOLE.md)) |
| Time of year | `rtl/mister/vax_toy.v` | TODR from MiSTer's real-time clock at power-up |
| Bus | `rtl/mister/vax_core.v` | CPU, memory and I/O put together |
| Power-on test | `rtl/mister/vax_selftest.v`, `vax_msg.v` | Memory test and banner |
| Console terminal | `rtl/mister/vt_term.v`, `vtfw.s`, `vt_font.v`, `vt_font.hex` | A program too, on the UDA50's T-11. 80x30 VT100: scrolling region, origin, autowrap, tab stops, cursor key and keypad modes, the VT100's reports; VT102 insert/delete line |
| Keyboard | `rtl/mister/vax_kbd.v` | USB keyboard, US or ES layout |
| Serial | `rtl/mister/vax_uart.v` | Internal console line and the MiSTer UART |
| Integration | `rtl/mister/vax_system.v`, `dec_vax.sv` | Loader, autostart, `emu` top level |

## Which console is this?

Two different things are both called "the console" on a VAX, the line and
what answers at its other end while the CPU is halted. The core has both, and
two of the second: r-vax's monitor, and the 8600's own console.

**The console serial line.** On a real VAX the operator's terminal hangs off
the console subsystem and the CPU reaches it through four internal processor
registers: `RXCS` (20h), `RXDB` (21h), `TXCS` (22h) and `TXDB` (23h), with SCB
vectors F8h and FCh. r-vax implements the VAX-11/780's form of them in
`consrx.v` and `constx.v`, as a real 8N1 serial line inside the FPGA. Software
that runs on the core - including EVKAA - talks to this and nothing else.

The 8600's console puts four lines behind the same registers (*VAX Hardware
Handbook*, volume 1, 1986, chapter 10): the console terminal, the remote
services port, the environmental monitoring module (EMM) and the *logical
console*. `TXCS<19:16>` enables lines (written with `TXCS<15>` set),
`TXCS<11:8>` names the line that is ready for the next byte, and every byte in
`RXDB` comes with its line's number in `RXDB<11:8>`. `rtl/cons86.v` builds
that around r-vax's serial line, which is the console terminal; the remote
port has no modem and there is no EMM (both take bytes and drop them), and
the logical console answers what the CPU asks the console program: the
microcode version, the memory array configuration (the 32 MB as two
16 MB arrays, in slots 1 and 2), the COLD and WARM flags,
the snapshot files, a reboot (the CPU halts; boot it again from the OSD).
A write to the 8600's CRBT register reboots the console itself: it prints
`?Console Reboot Initiated`, serves no line for 2 s while TODR stands still
(the console program is what advances it), and when it is back it says so
through the logical console (40), as DEC's EDKAX checks (test 4); VMS does
it when TODR has not moved for a minute and a half.
Programs that never touch the mask, like VMB, see the console terminal
alone, as on the 8600. A mask of 0
leaves no line: `TXCS<11:8>` reads F, "no lines currently enabled", with the
ready bit set and an interrupt if it is enabled. VMS's console driver stops
the line that way when it has nothing more to print and writes a new mask
only while the ready bit is set (otherwise it leaves that to its interrupt
routine): with the ready bit clear the core kept VMS from printing anything
after its first messages (`tests/mmu/t67_txidle.s` checks the console's
side of it). DEC's
bootstrap for the Diagnostic Supervisor, DIAGBOOT, asks for the microcode
version before anything else, and waits for the answer for ever.

In this port the line runs at one bit per 17 clocks, about 2.9 Mbaud. It never
leaves the FPGA, so the usual 9600 or 115200 baud would only make the screen
crawl. The same characters are *also* re-serialised at a real 115200 baud onto
the MiSTer UART (`/dev/ttyS1` on the HPS side), through its own FIFOs, so you
can run `screen /dev/ttyS1 115200` on the MiSTer and get the same session over
the network. That FIFO holds 2 KB, so bursts much longer than a screenful at
full speed can still lose characters on the UART copy; the screen gets them
all.

In the other direction the keyboard, the UART and the autostart typist share a
256-byte FIFO that hands characters to the CPU **no faster than one every
200 us**. The r-vax receiver holds a single character, and at the line's own
speed the three bytes of a cursor or PF key would arrive 3.4 us apart - faster
than a VAX program can read them, so the second would overwrite the first.
200 us is still five times a real console's 9600 baud. The 8600's own console
(below), which looks at every character, takes longer for one; there the next
waits until it has taken the last.

**The console monitor.** This is r-vax's own small hardware state machine
(`console.v`), the equivalent of a VAX-11/750's console microcode or a
MicroVAX's ODT. It owns the serial line while the CPU is halted, prints the
halt code and a `>` prompt, and lets you examine and deposit memory and
registers, single-step and start the CPU. It is *not* a DEC console program,
so it does not understand `EXAMINE`, `DEPOSIT`, `BOOT` or `>>>`; its commands
are the single letters in the table below.

**The 8600's own console** is that program: with *Console: VAX 8600 (pack)* in
the OSD, the core has the 8600's console module too, a PDP-11 with 256 KB of
memory that runs DEC's RT-11 and console program from the console pack, and
everything this section says the core answers in its place - the logical
console, the console reboot, the block storage - is DEC's program's work
(*The 8600's own console*).

What the terminal on the screen adds is only the display and the keyboard: an
80x30 VT100-subset terminal (`vt_term.v`, and its program, `vtfw.s`) decodes
the serial line and draws it,
and `vax_kbd.v` turns USB keystrokes back into characters. The CPU cannot tell
the difference between that and a real VT100 on a 25-pin plug: the terminal
also answers what a VT100 answers - its device attributes for `ESC [ c` and
`ESC Z` (`ESC [ ? 1 ; 0 c`, a VT100 without options: VMS's login asks for
them to learn the terminal type, and without an answer its screen editors
refuse the terminal), its status for `ESC [ 5 n` and the cursor position for
`ESC [ 6 n`. When the MiSTer UART is a console too (OSD), the terminal at its
other end answers instead, and the screen keeps quiet.

The screen editors and full-screen programs of the systems the core runs -
`vi` on 4.3BSD and NetBSD, EDT and EVE on VMS - drive a VT100 with what a
VT100 has, and the terminal has that too: the scrolling region (DECSTBM,
`ESC [ t;b r`), which they scroll and insert and delete lines with, origin
mode (DECOM), autowrap on or off (DECAWM), settable tab stops (HTS, TBC),
and the cursor key and keypad application modes (DECCKM, DECKPAM), in which
the keyboard sends what a VT100's cursor keys and keypad send there:
`ESC O A`..`ESC O D` for the cursor keys, and for the keypad the VT100's
own keypad, which EDT's keypad editing is made of - the digits, `.` and
Enter as `ESC O p`..`ESC O y`, `ESC O n`, `ESC O M`; the PC keypad's right
column, `-` and `+`, as the VT100's `-` and `,`; its top row, NumLock, `/`
and `*`, as PF1, PF2 and PF3, which F1-F3 also are (and F4 is PF4). From
the VT102 it also inserts and deletes lines (`ESC [ n L`, `ESC [ n M`).
Movements inside and outside the region are DEC's: `ESC [ A` and `ESC [ B`
stop at a margin only when the cursor starts inside the region. Not there:
inserting and deleting characters (VT102), double width and height lines,
132 columns, smooth scrolling, the reverse screen. `sim/term_test.py`
checks all of it against pyte's VT100, corrected where pyte is not DEC's
VT100 (the comments there say where).

**The time of year.** The 8600's time-of-year clock, TODR, lives in its
console subsystem and runs on a battery, so an operating system finds the
time it left there when the machine is switched on again. The core has no
battery; MiSTer sends the time of day when the core is loaded (from the
network or an RTC board), and `vax_toy.v` puts it into TODR once, the way
VMS keeps it: hundredths of a second since 1 January 00:00, plus
10000000 (hex). NetBSD reads TODR the same way, and the reference
simulator's 8600 sets it so too. Without a time from MiSTer TODR starts at
0, as after a failed battery, and VMS asks for the date when it boots. An
OSD reset leaves TODR alone. VMS also keeps, on its system disk, the TODR
of the last time it set the clock, and when TODR is more than a day behind
that it asks too (`PLEASE ENTER DATE AND TIME (DD-MMM-YYYY  HH:MM)`): with
a time from MiSTer that happens only in a new year, as TODR counts from
1 January here, where a real 8600's ran on through the year's end. While
the console reboots (CRBT, above) TODR stands still, and then has the time
again, as the 8600's console program takes it from its TOY clock.

## How the bus and the I/O adapters are built

The CPU has a single 32-bit synchronous master port with a strobe/acknowledge
handshake (the `STB`/`ACK` pair of a Wishbone-style bus, without the rest of
Wishbone). Behind the MMU, the core is laid out as the VAX 8600 is: the MBox
sends every physical reference where the physical address memory map says,
memory or the SBI adapter, and the SBI's DMA comes back the same way.

```
cpu ── vcache ── mmu ── vax_io (MBox) ──┬── memory: vax_cache ── vax_sdram ── 32 MB SDRAM
     (aligner)                          │       ^ DMA
                                        ├── SBIA 0 ── SBI ──┬── TR 8: RH780 ── Massbus ── RP07 0, 1
                                        │                   │                  (images on the SD card)
                                        │                   ├── TR 9: RH780 ── Massbus ── TM78 ── TU78 0, 1
                                        │                   │                  (images on the SD card)
                                        │                   └── TR 3: DW780 ── Unibus ──┬── DZ11
                                        │                                               ├── DEUNA
                                        │                                               └── UDA50 ── RA disks
                                        │                                                  (images on the SD card)
                                        └── nothing: non-existent memory (machine check)
```

* **`vcache.v`** despite its name is not a cache. It is the alignment unit: the
  VAX allows a longword operand to start on any byte, so this block turns one
  unaligned CPU access into one or two aligned longword bus cycles, each with
  the byte mask of the bytes it carries (a write writes only those, without
  reading the longword first).

* **`mmu.v`** translates virtual to physical addresses when `MAPEN` is set,
  with the VAX 8600's translation buffer (512 entries), and refuses accesses
  the page tables do not allow; the CPU then takes the fault and restarts the
  instruction. With mapping off it is a wire. See [docs/MMU.md](docs/MMU.md).

* **`vax_io.v`** is the 8600's MBox: the physical address memory map (PAMM),
  a code for each megabyte, decides whether a reference goes to the memory
  arrays, to SBIA 0 or nowhere, and a reference that goes nowhere, or that the
  SBIA cannot complete, is the 8600's machine check, with its frame. The SBI's
  DMA goes through the PAMM and the cache like the CPU's references.

* **`vax_sbi.v`** is SBIA 0: its registers, CPU transactions to the nexus
  with their timeouts and errors, the interrupt summary reads that give the
  SBI's interrupt vectors, and its DMA side.

* **`vax_mba.v`** is the RH780 Massbus adapter at TR 8, interrupting on BR5
  (SCB 160); **`vax_rp07.v`** an RP07 drive, units 0 and 1. See *Disks*
  below. A second RH780 at TR 9 (SCB 164) has **`vax_tm78.v`**, a TM78 tape
  formatter with two TU78 transports. See *Tapes*.

* **`vax_cache.v`** is the real cache, added by this port (see below).

* **`vax_uba.v`** is the DW780 Unibus adapter at TR 3, its own interrupts
  on BR4 (SCB 10C): its registers, the CPU's references to the Unibus, the
  map registers and the direct and buffered data paths for the DMA of
  Unibus devices, the Unibus's interrupts through its vector registers.

* **`vax_dz11.v`** is a DZ11 on that Unibus, at 760100 with vectors 300
  and 304 on BR5: eight terminal lines, line 0 a real one on the MiSTer
  UART (see *More terminals: the DZ11*). The CPU test bench adds a
  Unibus test device of its own.

* **`vax_dzmb.v`** is what is at the other end of the DZ11's lines 1 to 7:
  a mailbox in the DDR3 that the FPGA shares with the MiSTer's Linux, where
  a program, `tools/net/decvax_tty.c`, makes a terminal of each telnet
  session. `vax_ddrarb.v` gives the DDR3 to it and to the DEUNA's in turns.

* **`vax_deuna.v`** is a DEUNA, DEC's Unibus Ethernet port, at 774510 with
  vector 120 on BR5, when the OSD's *DEUNA* is on: its rings and buffers
  in VAX memory through the DW780's map, by DMA. **`vax_ethmb.v`** takes
  its frames to a mailbox in the HPS's DDR3 and back, and a program on the
  MiSTer's Linux to the network (see *Ethernet: the DEUNA*).

* **`vax_uda.v`** is a UDA50, DEC's Unibus controller for the RA disks, at
  772150 on BR5. The real one is a computer that takes its orders from
  packets in the host's memory; here it is one too, a T-11 with a program,
  `udafw.s`. When the disks leave it nothing to do, the same T-11 runs the
  terminal on the screen (`vtfw.s`).

All of it is described, with the DEC documents it follows, in
[docs/IO.md](docs/IO.md).

## Memory: the cache and the microcode in block RAM

Both now live in Cyclone V M10K block RAM, as you asked.

**Microcode.** The three ROMs in `ucode.v` are 512x64, 512x64 and 4096x88
bits, 416 Kbit in total (in r-vax the instruction table had 256 rows, the
argument store 256 and the step store 1024 words; memory management, the
decimal and string instructions, and then the two-byte opcodes and the
floating point instructions needed more). `tools/patch_rvax.py` marks them
`ramstyle = "M10K"`, because left to itself Quartus may decide to build a
ROM that size out of logic, which costs thousands of ALMs and ruins the
timing. The CPU register file and the IPR file are deliberately kept *out*
of block RAM (`ramstyle = "logic"`): they have several read ports and belong
in LUT RAM.

**Cache.** `vax_cache.v` is new. It sits between the aligner and the SDRAM:

* 16 KB, direct mapped, 16-byte lines (four longwords), physically indexed and
  tagged. It sits after the MMU and only ever sees physical addresses, so
  there is no aliasing to worry about.
* Write through, no write allocate, with a one-entry posted write buffer, so a
  write costs the CPU about two clocks instead of fourteen. A write that hits
  also updates the cached line, and a line fill is held back while the write
  buffer is draining, so a read can never pass an older write to the same
  address.
* Valid bits are cleared by walking the tag RAM after reset, which also covers
  the case where the HPS loader has written to memory behind the cache's back.
* Cost: 16 M10K for data, 2 for tags.

Measured on the core, in a full simulation of the MiSTer system:

| | Instructions | Time | CPI | MIPS at 50 MHz |
|---|---|---|---|---|
| `bench.bin` loop, cache on | 40 003 | 30 275 us | 37.8 | 1.32 |
| `bench.bin` loop, every access forced to miss | 40 003 | 62 797 us | 78.4 | 0.64 |
| EVKAA V8.0 full run | 7 882 724 | 6.19 s | 39.3 | 1.27 |

(`bench.bin` measures itself with the VAX interval clock and prints these
numbers on the console; the simulation runs it with 10 000 passes, the copy in
`software/` does 1 000 000, about 3 seconds.) The cache is worth **2.1x** on
that loop, and its hit rate on EVKAA is 99.4 %. What was left
was the CPU itself: r-vax is a multicycle design that walks a long state machine
for every operand specifier, some 40 clocks per instruction. The rest of this
section is what has been done about that since; *How fast it is next to an
8600*, at its end, compares the result with the real machine.

The cache size is the `CACHEIDX` macro in `files.qip` (10 = 1024 lines = 16 KB).
The device has 553 M10K blocks and the whole core uses about 70, so there is
room to go much larger if it ever pays off.

**The instruction buffer.** r-vax took the instruction stream a byte a
clock out of one longword, and fetched the next longword only when the
stream got to it: an aligned read through the aligner, the MMU and the
cache, some six clocks each time, a fifth of all the clocks of 4.3BSD's
boot. The 8600's I-box keeps eight bytes of the stream ahead, prefetched
while the rest of the CPU works (*VAX Hardware Handbook*, Volume 2, 1986,
chapter 3: "an 8-byte buffer that stores a copy of the bytes fetched from
memory"). `cpu.v` does that now: while its state machine does not use the
bus, it reads the longword after the instruction buffer's, so the buffer
and the prefetched longword are the eight bytes, and the stream takes the
next longword from there in a clock. A displacement (byte, word or
longword: the modes A-F, and PC-relative operands) that is all in those
eight bytes is taken in one clock instead of a byte a clock. A prefetch
the MMU refuses or the MBox cannot complete is dropped: the stream's own
fetch takes the fault or the machine check if it ever gets there. What is
prefetched is dropped when microcode writes the PC (branches, REI,
exceptions, interrupts), when the CPU writes into that longword, and at a
halt; an MTPR waits until no prefetch is on the bus, since the MMU's
registers and translation buffer must not change under one, and drops it
too.

| | Clocks | CPI |
|---|---|---|
| `bench.bin` loop (20 000 passes), one-longword buffer | 2 968 430 | 36.2 |
| the same, with the prefetch | 2 624 189 | 32.0 |
| the same, with the prefetch and displacements at once | 2 439 843 | 29.7 |
| 4.3BSD's boot to `Changing root device`, one-longword buffer | 265.9 million | 46.7 |
| the same, with both | 229.0 million | 39.5 |
| VAX/VMS V4.6's boot to the first `job terminated`, one-longword buffer | 760.2 million | |
| the same, with both | 683.9 million | |

(Part of VMS's boot is idle time - its NULL process waiting for the disk
and the clock - which a faster CPU does not shorten.
`STATEPROF=1` on the full-system simulation prints the clocks spent in
each state of the CPU's state machine: the instruction fetch went from 20 %
of 4.3BSD's boot clocks to 12 %, the displacements from 8.5 % to 3.9 %.)

**References in three clocks.** On its way to the cache a reference went
through the aligner (`vcache.v`), which took the CPU's strobe into a
register and the acknowledge into another, and, with mapping on, through
the MMU, which looked a translation buffer hit up in two more clocks: a read
that hit the cache took seven clocks from the CPU's strobe to its data. A
reference inside one longword - nearly every one - now goes straight
through the aligner, in the clock the CPU raises its strobe, and its answer
straight back. The MMU reads its translation buffer in every clock at the
address on the bus, which while the bus is idle is the one the CPU has set
up for its next reference, so a hit goes on in that same clock too
(*docs/MMU.md*), and the MBox's latch qualifies the answers with its own
strobe alone (*docs/IO.md*). A read that hits the cache is three clocks
from strobe to data now, mapping on or off (four when the translation
buffer has to be read for its page first). A reference that crosses a
longword still takes the aligner's state machine, a cycle for each
longword.

**Microcode steps back to back.** A microcode step was two clocks: PREEXEC
selected its ALU operands, EXEC ran the ALU, stored the result and chose the
next step. The step RAM's word now goes through two stages (`ucode.v`):
PREEXEC also reads the step after the one it selects, and while a step
executes, the next one's operands are selected in the same clock and it
executes in the very next - when that is safe: the step goes on in
sequence (no goto, no memory, register or IPR reference, not the
instruction's last), the next one reads nothing this one writes, and
neither is a MUL or a DIV, which take several clocks. All of that is known
from the two words, before the ALU has a result, so the ALU's paths are not
longer for it. (The divider in `alu.v` now runs for a DIV step only; it was
started at every step, which worked only because the ALU's strobe dropped
between steps.)

**Operand specifiers and write backs in fewer clocks.** The operand
specifiers had become 40 % of the clocks of 4.3BSD's boot, 15.5 million of
them in 80 million clocks: a literal or register operand took three states
(ASETUP, ARG_READ, ARGEND), a branch's displacement seven or eight, an
immediate operand eighteen, since it was read through memory as `(PC)+`.
Now ASETUP does a literal or register operand all at once - its value
straight into its argument slot, or the register as a write operand's
location - and reads the next operand's directive in the same clock.
ARG_GETBWL computes the address of a displacement operand (not deferred,
PC-relative ones too), a register deferred or an absolute one in the clock
it takes the displacement out of the instruction buffer: an address or
write operand is done there, a read goes straight on to ARG_READ. An
immediate operand of up to a longword comes out of the instruction buffer
as a displacement does. And ENDINST writes a register operand back in its
own clock, and ends the instruction in it too when nothing else is left,
where it went through S_WREG and a second ENDINST. (The instruction buffer
takes an absolute address or an immediate as it takes a displacement, so
the VIBASAV of a machine check frame can be a longword further on than it
was; `tests/mmu/t47_sbia.s` expects that.)

**The instruction stream and the microcode, more of it at once.** Three
things still went through a state they did not need:

* When the last byte of the instruction buffer's longword was taken, the
  next one was not in the buffer, and the state that wanted it went through
  S_FILLUP, which took the prefetched longword, and tried again. Now the
  buffer moves on to the prefetched longword in the clock its last byte is
  taken (S_FETCH, ASETUP, ARG_GETBWL), as it did for a displacement; and if
  PC has run into the prefetched longword before it was back, ARG_GETBWL
  takes a displacement, an immediate or an absolute address out of it,
  making it the buffer in the same clock.
* An instruction's first microcode step came through PREEXEC after the
  operands, although S_DECODE had read its word: its operands are now
  selected in the clock the last operand is done (ARGEND, or the one-clock
  ASETUP), unless it reads what that operand puts away then.
* A step with a conditional goto went to PREEXEC whether the goto was
  taken or not, and three times in four it was not. It is taken to be not
  taken now: the next step's operands are selected anyway, and only if the
  goto is taken does PREEXEC select those of the step it goes to. (That is
  the one place where the ALU's result decides the next state.)

| | Clocks | CPI |
|---|---|---|
| `bench.bin` loop (20 000 passes), with the instruction buffer (above) | 2 439 843 | 29.7 |
| the same, references in three clocks | 2 297 461 | 28.0 |
| the same, and microcode steps back to back | 2 274 455 | 27.7 |
| the same, and the operand specifiers and write backs | 1 839 026 | 22.2 |
| the same, and the instruction stream and the microcode | 1 712 538 | 20.8 |
| 4.3BSD's boot to `Changing root device`, with the instruction buffer | 229.0 million | 39.5 |
| the same, references in three clocks | 206.6 million | 35.6 |
| the same, and microcode steps back to back | 196.9 million | 33.8 |
| the same, and the operand specifiers and write backs | 157.0 million | 26.0 |
| the same, and the instruction stream and the microcode | 140.2 million | 22.5 |
| VAX/VMS V4.6's boot to the first `job terminated`, with the instruction buffer | 683.9 million | |
| the same, references in three clocks and steps back to back | 580.0 million | |
| the same, and the operand specifiers and write backs | 516.0 million | |
| the same, and the instruction stream and the microcode | 481.0 million | |

(The 4.3BSD figures, here and in the table above, are the clocks the CPU
ran until the message appeared; they used to include the simulation's
tail after it. `bench.bin`'s cell is not longword aligned, so its two MOVLs
still take two cycles each through the aligner's state machine, and its
instructions have one or two microcode steps. On 4.3BSD's boot, 1.27 MIPS
at 50 MHz became 1.48 with the references in three clocks and the steps
back to back: the clocks spent waiting for references (S_FILLUP,
S_READMEM, S_READMEM2, S_WRITEMEM, S_WRITEMEM2) went from 60.0 to 37.2
million, the PREEXECs from 31.7 to 21.4 million. With the operand
specifiers and write backs, 1.92: the specifiers' own states (ASETUP,
ARG_GETBWL, ARG_ADDTO, ARG_INDIR, ARG_READ, ARGEND) went from 68.7 to 38.1
million clocks and the write backs' (ENDINST, S_WREG) from 22.2 to 11.6
million. With the instruction stream and the microcode, 2.22: S_FILLUP
went from 18.8 to 14.2 million clocks and PREEXEC from 24.9 to 13.0
million.)

**Results passed on, branch targets fetched early, fewer states around the
references.** What was left after that, on 4.3BSD's boot:

* A microcode step that read the argument slot the step before it wrote
  went through PREEXEC: 6.5 million times, 3.5 million of them after a
  conditional goto that was not taken. It now takes the ALU's result
  itself, in the clock the result goes into the slot (arg[], argd[]); what
  still waits is what the slot does not just take - argd[1] under move2,
  the argument pointers, PSL, the flags word, an IPR, the register
  selected. An unconditional goto went through PREEXEC as well (1.7
  million): its target's word is now read when the goto's own operands are
  selected, and the target runs back to back with it. The step after a
  microcode register write or memory reference (S_WREG, S_WRITEMEM2,
  S_READMEM2) has its operands selected while it waits and runs as the
  reference ends (2.0 million), unless it reads an IPR or the longword just
  read; and an instruction's first step that reads the operand being stored
  takes its value as ASETUP or ARGEND stores it (1.1 million).
* A branch that was taken went to S_FILLUP for its target, some four
  clocks from the cache: 3.2 million times, 9 % of the boot. ARG_GETBWL
  works the target out as it decodes the displacement, so its longword is
  now read then, while the branch's microcode runs - the 8600's I-box
  starts on a branch's target too - and S_FETCH takes the opcode out of it
  in the same clock if the branch went there; the prefetch then reads the
  longword after it at once. For the Bxx, BRB, BRW, BSBB, BSBW, SOB, AOB,
  ACB, BLB and BB instructions, JMP and JSB. A target that is not mapped or
  not there is dropped, as a prefetch is; so is one the branch did not go
  to, at the next instruction.
* A read operand in memory went through ARG_GETBWL or ARG_INDIR,
  ARG_READ, S_READMEM, S_READMEM2, ARG_READ and ARGEND. The state that has
  the address now starts the read, and the read ends straight into ARGEND
  (an operand of up to a longword, not indexed, not the FPU's); -(Rn) and
  (Rn)+ update their register from ARG_GETBWL itself, not ARG_ADDTO, and
  S_WREG ends the operand; an address or write operand is done when its
  address is, without ARG_READ. And no prefetch starts in the clock
  before the state machine's own reference any more: the operand reads
  waited for one about a clock each.
* An instruction that ended in ENDINST went to S_FETCH for the next
  opcode. ENDINST now takes it itself when the instruction ends there - no
  write back left but a register's, no fault, trap, interrupt, console
  halt, single step, trace fault or PC written, the opcode in the buffer -
  with the shadow copy of the registers and the saved PSL as they are when
  the next instruction starts.
* The instruction stream: the next prefetch starts in the clock the
  prefetched longword is taken, not in the clock after, and a displacement,
  an immediate or an absolute address that runs into the longword being
  prefetched waits the clock or two for it, where it was taken a byte a
  clock and the rest filled. (The instruction buffer can be two longwords
  ahead of an instruction at a machine check now; `tests/mmu/t47_sbia.s`
  logs VIBASAV with <3:2> cleared.)
* The memory port found wanting on the way (`vax_io.v`): it gave DMA its
  turn only in a clock with neither a strobe nor the cache's acknowledge,
  which the cache holds for the clock after the strobe; with the CPU's
  references and its prefetch coming that one clock apart, DMA never got
  the port, an RP07 transfer ended in data late, and VAX/VMS V4.6 put its
  system disk through mount verification over and over. The turn now
  passes in any clock with no strobe (*docs/IO.md*).

| | Clocks | CPI |
|---|---|---|
| `bench.bin` loop (20 000 passes), as above | 1 712 538 | 20.8 |
| the same, with all of this | 1 328 593 | 16.2 |
| 4.3BSD's boot to `Changing root device`, as above | 141.3 million | 22.5 |
| the same, with all of this | 113.6 million | 17.3 |
| VAX/VMS V4.6's boot to the first `job terminated`, as above | 481.0 million | |
| the same, with all of this | 389.4 million | |

(`bench.bin` prints 3.12 MIPS now, 2.40 before; 4.3BSD's boot runs at 2.88
MIPS. Its state profile: PREEXEC went from 13.0 to 2.0 million clocks,
S_FILLUP from 14.2 to 1.6 million, ARG_READ from 2.3 to 0.1 million.
What the CPU does next is mostly its own work - the microcode steps, 33 %
of the clocks, the operand specifiers' states and the references, which
take three clocks or more in the MBox - and two clocks an instruction for
S_DECODE and S_FETCH or ENDINST.)

**References not waited for, branches without microcode, strings by
longwords.** What came next was chosen by a program real 8600s have been
measured with (*How fast it is next to an 8600*, below). The Dhrystone
benchmark spent 40 % of its clocks in CALLS and RET and 27 % in the
character string instructions:

* A microcode step that stored something (CALLS pushing a register, MOVC3 a
  byte) or loaded a register (RET) took the reference's clocks as well. The
  8600's E-box goes on with its microcode while the M-box writes; now a step
  can hand its reference over (`nw` in `ucode.def`, `xm_st` in `cpu.v`) and
  the next ones run while it is made. A step that needs the bus, its address
  or the longword read waits for it, and so does the instruction's last one,
  so a fault or a machine check on any of them still puts the instruction
  back. Steps can also name a register (R0-R11, AP, FP, SP, PC) to read or
  to write beside the next step, where every register went through a step to
  select it and an S_WREG to write it; push or pop, the address a longword
  below or above the last one; and the register mask of CALLS, CALLG, RET,
  PUSHR and POPR is a register that gives its highest or lowest one and drops
  it, one a step, where the microcode tested the mask bit after bit.
* MOVC3 and MOVC5 moved and filled a byte at a time, reading and writing
  memory for each; CMPC3, CMPC5, LOCC and SKPC compared one. They work by
  longwords now, from the destination's first longword boundary, with the
  bytes at the ends one by one, and a move reads the next longword while it
  writes one. (Overlapping strings come out as the SRM says: a move whose
  destination begins inside its source goes from the top downwards.)
* BRB, BRW and the conditional branches have no microcode any more. The
  8600's I-box works a branch's target out by itself; here the condition
  codes are in PSW when S_DECODE has the opcode, so with the displacement in
  the instruction buffer the branch ends there, a clock if it is not taken -
  the next opcode is decoded in the same clock - and if it is, the target's
  fetch after it. An interrupt, a console halt, trace, single step and
  PSL\<FPD\> are looked at first, as at the end of any instruction.
* The next opcode is taken from any longword at hand - the prefetched one, a
  branch's target, the one the cache is just giving - without an S_FETCH
  after it.
* MTPR and MFPR went through a chain of comparisons for the register's
  number, and each MTPR waited for the prefetch and dropped it. 4.3BSD
  changes IPL with MTPR all the time (18 % of the clocks of a C compilation).
  They go through a table now, and only the registers that change what a
  reference does - the MMU's, the PAMM's - wait for the prefetch.
* EDIV divided bit by bit in microcode, some 870 clocks; it uses DIVL's
  divider, some 70. (And it was wrong for some negative dividends: *Random
  programs against the reference simulator*.)
* And it all has to fit in 20 ns. The longest path of the CPU, an internal
  register's value on its way into the ALU, ends in a register of its own now
  (a clock more for each one the microcode reads); the prefetched longword's
  address is not compared with the buffer's any more, in front of nearly
  everything the CPU decodes (it is always the next one, or dropped; the
  bench checks that in every clock); and an interrupt is seen without
  waiting for the encoder that says which. `tools/ysta.py` (*Building*)
  gives the CPU's longest path as 18.0 ns, where it gives 19.6 for
  bundle 28, which met its timing with 3.2 ns to spare.

| | Clocks | CPI |
|---|---|---|
| `bench.bin` loop (20 000 passes), as above | 1 328 593 | 16.2 |
| the same, with all of this | 1 277 866 | 15.5 |
| 4.3BSD's boot to `Changing root device`, as above | 113.6 million | 17.3 |
| the same, with all of this | 91.1 million | 14.1 |
| VAX/VMS V4.6's boot to the first `job terminated`, as above | 389.4 million | |
| the same, with all of this | 321.0 million | |
| 4.3BSD compiling Dhrystone (`cc -O`, waiting for the disk included), as above | 162.4 million | |
| the same, with all of this | 130.2 million | |
| Dhrystone 1.1, 3000 passes, as above | 28.4 million | |
| the same, with all of this | 16.7 million | |

**How fast it is next to an 8600.** The Dhrystone benchmark, version 1.1,
was measured on nearly every machine of its time, compiled with 4.3BSD's or
Ultrix's `cc` (Rick Richardson's list, 1986, posted with the program). The
same source, compiled with 4.3BSD's `cc -O` on 4.3BSD itself and run alone on
the core, against that list:

| | Dhrystones a second |
|---|---|
| VAX-11/780, 4.3BSD | 1 441 |
| VAX 8600, 4.3BSD | 6 423 |
| this core, before the changes above | 5 291 |
| this core now | 9 009 |

(With register variables; without them the list has 1 417 and 6 329.) An 8600
takes about 7 of its 80 ns cycles for an instruction of this program, the
core about 20 of its 20 ns clocks. So on this program the core has gone past
the machine it is modelled on, by 40 %; how far depends on the program -
what the 8600 does better is what its four boxes do at the same time (simple
instructions in registers, one after the other), and floating point with its
optional accelerator. A program that times itself by counting instructions
finds something nearer an 8650 (9 433 Dhrystones, by a posting of the time) -
or an 8600, if the OSD says so:

**A VAX 8600's speed.** With the OSD's *CPU Speed* at *VAX 8600* every
instruction waits, before it is decoded, for the time it took longer on the
real machine (the state `S_GOV` in `rtl/cpu.v`; the times are next to each
instruction in `rtl/ucode.def`, `time=`). A clock divided down would not do:
the core is only a little faster than an 8600 at simple instructions and
much faster at others, so a program full of multiplications would still run
at twice the 8600's speed, and one without them at less than it.

DEC never published how long each instruction takes. But in 1986 John Mashey
of MIPS timed [eight small integer programs](https://groups.google.com/g/net.arch/c/PnW-PqJeRaA),
the Stanford suite, on an 8600 like this one, without the floating point
accelerator, and Dhrystone was timed on another. The same programs, compiled
with 4.3BSD's `cc -O` and run on the core with every instruction counted,
give nine equations for four unknowns: what the 8600 took longer for a simple
instruction (2 of the core's 20 ns clocks), a branch (8: the 8600 waited for
the condition codes at the end of its pipeline), CALLS or RET (36), and a
multiplication (100: microcode, without the accelerator). With those all
nine take what they took on the 8600 to within 5 %:

| Program | A VAX 8600, 1986 | The core, *Full* | The core, *VAX 8600* |
|---|---|---|---|
| Perm | 0.63 | 0.449 | 0.624 |
| Towers | 0.63 | 0.455 | 0.614 |
| Queens | 0.27 | 0.199 | 0.265 |
| Intmm | 0.73 | 0.282 | 0.729 |
| Puzzle | 2.96 | 2.389 | 2.825 |
| Quick | 0.31 | 0.237 | 0.313 |
| Bubble | 0.44 | 0.372 | 0.448 |
| Tree | 0.69 | 0.475 | 0.688 |
| Dhrystone 1.1 | 0.467 (6 423 a second) | 0.333 (9 009) | 0.485 (6 185) |
| Mm (floating point) | 1.37 | 0.531 | 1.165 |
| FFT (floating point) | 1.42 | 1.056 | 1.646 |

(Seconds; Dhrystone's are for 3 000 passes.) The last two are floating point
programs of the same suite. They do not agree with each other - one says the
8600's floating point microcode was slower than the other can bear - and the
core's figures are in between. For the instructions that none of the programs
uses, the privileged ones for instance, the core adds what it does on
average to the others: some 40 %. DEC gave the average itself in the
*Digital Technical Journal*'s issue on the 8600 (August 1985): the design
went from the 11/780's ten cycles an instruction to six, of 80 ns.

Operating systems measure the processor when they boot, to know how long
their delay loops are; that is why the option is only taken when the CPU is
reset. The disks, the clock and the terminal always run at their own speed.

## Memory: the SDRAM module

The controller drives one 32 MB window and **works on every MiSTer SDRAM
module - 32, 64 or 128 MB** - without a rebuild.

All of those modules present at least 13 row bits, 4 banks and 9 column bits on
the chip selected by `SDRAM_nCS = 0`, which is exactly the 32 MB the core uses.
A 64 MB module has a larger chip with a 10th column bit; a 128 MB module is two
such chips whose chip selects are wired in opposite polarity, so `nCS` picks
between them. Using more than 32 MB would mean driving that extra column bit,
or toggling `nCS` per access; the core deliberately stays inside chip 0's
first 32 MB.

The banner line `== SDRAM module:` is what the MiSTer main program reports
through `hps_io` (`sdram_sz`), which arrives some time after the core starts;
the memory test waits up to one second for it. It is informational only - the
controller drives the same 32 MB on every module and never uses the value. If
the main program has no size to report, the banner says `not reported by the
HPS`. That is not an error, and it does not mean the module is missing: the
memory test is what tells you whether the module works.

Addressing, with the word address `WA[23:0]`:

    column = WA[8:0]      bank = WA[10:9]      row = WA[23:11]

One row holds 1 KB, so a 16-byte cache line never crosses a row boundary. The
mode register is the one r-vax used on its own board: CAS latency 2, burst of
2, sequential, bursts on writes too. A cache line fill is four READs of two
words, issued every other clock in the same open row (the last one with
auto-precharge), so eight words stream back without a gap. A write is one
WRITE of two words with byte masks and auto-precharge. ACTIVE to READ/WRITE is
2 clocks (40 ns), refresh is every 333 clocks.

**Byte masks on A11/A12.** On some modules - the 128 MB ones among them - the
chips' `DQML`/`DQMH` inputs are not wired to the FPGA's `SDRAM_DQML`/`DQMH`
pins but to the address lines A11 and A12, which the chips ignore in READ and
WRITE commands; MiSTer's own memory test drives them that way. So the
controller puts each write's byte masks on both: on `DQML`/`DQMH`, and on A11
(low byte) and A12 (high byte) in the WRITE cycle and in the cycle of its
second word; in every other cycle that moves data A12:A11 are 00, since a read
is never masked. Until this was done, a byte or word write on such a module
wrote the whole 16 bits: the memory test, which writes longwords, passed, but
every program the OSD loaded (byte by byte) came out corrupted. `make -C sim
dqma` builds the full-system model with the masks taken from A11/A12; `mmutest.bin`
and EVKAA pass on it, and fail with the old controller at the first load.

**Read data capture.** `SDRAM_CLK` is `clk_sys` inverted (a DDR output
register), so the chip's clock edges are our *falling* edges. With CAS latency
2 a read word is valid from about 6 ns after one chip edge until about 3 ns
after the next; seen from inside the FPGA, with the time the forwarded clock
needs to reach the chip, that window is centred on a `clk_sys` **falling** edge
and the rising edges either side of it fall on its borders. The controller
therefore captures `SDRAM_DQ` on the falling edge, in one register that nothing
else reads, and uses it on the next rising edge.

This is how the first version of this port did it, and that version ran
`hello.bin` and EVKAA on the board. The second version moved the capture to the
rising edge - outside the window - and failed the memory test on the board
while passing in simulation, because the simulation model was too optimistic
about when the data is valid. Both are fixed: the controller is back on the
falling edge (and the board now passes), and `sim/sdram_model.v` shows the data
only around the falling edge, so a rising-edge capture fails in simulation
exactly as it did on the board (checked both ways: the first version passes on
the new model, the rising-edge version fails it with the same `FAIL` the board
printed).

On top of that the power-on test calibrates which falling edge to use - see
*The power-on memory test* below.

The compile of this version confirms it with real numbers. TimeQuest, slow
85 C model, `SDRAM_DQ` into the `dq_n` registers (packed into the I/O cells):
**setup slack +5.8 ns, hold slack +8.4 ns**. From the same report, the data
window at the register runs from about 6 ns before the falling edge to 8.4 ns
after it; the rising edge 10 ns later, where the second version sampled, is
outside it. (That version's compile showed -7.177 ns on these paths, but that
number was TimeQuest checking the rising edge *before* the window - its .sdc
did not tell TimeQuest which edge the design really used. Either way, there
was no rising edge that works at 50 MHz.)

**Which controller is this, and why not MiSTer's `sdram.sv`?** All versions
use `rtl/mister/vax_sdram.v`, written for this port. Version 1 did one longword
per access, the way r-vax's own `rtl/sdram.v` does; the current one fetches a
whole cache line per access. r-vax's original controller samples on the third
rising edge after the READ, which only works on its Spartan-3E board because it
adds an input delay of nine IBUF steps to push the data into that edge's
window. Sorgelig's generic MiSTer `sdram.sv` also samples on the third rising
edge after the READ (CAS latency 2, `data_ready_delay`), the same point as
the second version of this port - it is written for a clock of about 100 MHz,
where that edge does sit in the window. At 50 MHz it does not, as that version
showed on
the board. Using `sdram.sv` would mean running it at about 100 MHz in a second
clock domain, with one 16-bit access per request (eight accesses of about
90 ns for each 16-byte cache line, against one burst of about 280 ns here), and
it would still address 32 MB through chip 0 only. With this board's own numbers
from the timing report, its sampling edge at 100 MHz has about 1 ns of setup
margin in the slow corner, against 5.8 ns for the falling edge at 50 MHz.

**The 2 MB SRAM on your dual module is not used.** Nothing in the core needs it:
32 MB of SDRAM is far more memory than the machine can address, and the cache is
faster than the SRAM would be. If a later milestone makes it worth using - the
most likely candidate is a disk track buffer - I will ask you first.

## Clocking

One clock domain: **`clk_sys` = 50 MHz**, from the core PLL, driving the CPU, the
cache, the SDRAM controller, the terminal and both UARTs. `CLK_VIDEO` is the
same 50 MHz with `CE_PIXEL` every second clock, giving a 25 MHz pixel clock and
a 640x480 at 59.5 Hz frame.

50 MHz is what r-vax's own timing constants assume (`intclk.v` divides it to a
microsecond tick, and the original board ran at 50 MHz too). The divider had
an off-by-one: it counted 51 clocks per microsecond, so the interval clock and
the time-of-year clock ran 2 % slow. `tools/patch_rvax.py` corrects it to 50
(and the 10 ms TODR divider to exactly 10 000 microseconds).

The logic still has room to spare with the floating point unit. The
compile of milestone 7 (Quartus 17.1, 5CSEBA6U23I7) reports +1.911 ns of
setup slack on `clk_sys` at 50 MHz in the slow 1100 mV 100 C model and
+5.897 ns in the fast one - about 55 MHz would still close - and the
summaries show positive slack for every clock (TNS 0). An earlier
milestone's compile had +2.4 ns.

TimeQuest still shows its folder in red: that is only the *Unconstrained
Paths* report (4 input and 50 output ports). They are the framework's own
pins - buttons, LEDs, VGA, audio, SD card - which `sys/sys_top.sdc` cuts
with `set_false_path` and gives no I/O delays, so TimeQuest lists them as
unconstrained in every MiSTer core. The core's own pins, the SDRAM, are
constrained (the `SDRAM_CLK` row of the summaries: +4.124 ns setup in the
slow model).

## Building

1. Quartus Prime Lite **17.0.2** or **17.1**. Device 5CSEBA6U23I7.
2. Open `dec_vax.qpf`, *Start Compilation* (or
   `quartus_sh --flow compile dec_vax`).
3. Copy `output_files/dec_vax.rbf` to the SD card as
   `/media/fat/_Computer/DEC_VAX_yyyymmdd.rbf`.

Do not edit anything under `sys/` - it is the unmodified MiSTer framework.

Resource estimate from an independent synthesis (Yosys `synth_intel_alm`,
Cyclone V, with the register files in logic as their `ramstyle` asks), with
the floating point unit: about 25 900 LUTs, 11 800 registers, 70 M10K and 20
multipliers (some 15 of the 112 DSP blocks). Of these the floating point
unit is about 9 700 LUTs, 3 100 registers and 16 multipliers, the decimal
unit about 5 000 LUTs and 750 registers, and the memory management about
2 750 LUTs, 1 550 registers and 8 M10K (before the memory management the
same synthesis gave 8 300 LUTs, 6 500 registers and 39 M10K, and with it
11 100 LUTs, 8 100 registers and 47 M10K). The Quartus compiles have
followed it: 33 % of the ALMs with the MiSTer framework after the memory
management, 41 % before the floating point unit, and with it (milestone 7)
**22 374 of 41 910 ALMs (53 %)**, 24 128 registers, 917 309 block memory
bits (16 %) and 48 of the 112 DSP blocks (43 %; the framework's video
scaler and audio filters use DSP blocks too). Since then the I/O side, the
speed, the 8600's console, the network and the terminals have come: the build
of 25 December 2026 takes **38 513 ALMs (92 %)**, 459 of the 553 RAM blocks
(83 %) and 53 DSP blocks (47 %), and has 2.1 ns of setup slack on `clk_sys`.
The UDA50 came after it, and the terminal's state machines, which took 3 226
of those ALMs, became a program on the UDA50's processor to make room for it:
the two together should take some 2 000 ALMs less than the terminal did, and 32
RAM blocks more.

### What `dec_vax.sdc` constrains

`sys/sys_top.sdc` already creates the board clocks, separates the clock groups
and cuts the framework's quasi-static paths, so the core file only adds its own:

* `SDRAM_CLK` as a generated clock, inverted from `clk_sys`, with the real
  device numbers for the SDRAM pins (`tSU` 1.5 ns, `tH` 0.8 ns, `tAC` 6.0 ns,
  `tOH` 2.5 ns). With the falling-edge capture, TimeQuest's default
  relationships are exactly the real ones, so no multicycle is needed, and the
  `SDRAM_DQ` setup and hold slacks in the timing report are meaningful. If the
  PLL clock pin is not found the SDRAM constraints are skipped with a
  **warning** in the compile messages.
* Nothing else. Earlier versions relaxed the terminal's video pipeline and cut
  the paths from the OSD settings; those paths are short and do not need it,
  and some of those exceptions were wrong (a `-to` multicycle also relaxes the
  `ce_pix` clock enable, which must settle in one clock). Everything inside the
  core is now timed at the full 50 MHz.

`tools/sta_report.tcl` runs after the timing analysis and writes
`output_files/dec_vax_timing.txt`, the one file that says how a compile went.
It starts with a summary - the worst setup and hold slack inside `clk_sys` at
**every** operating condition Quartus has a model for, and `timing MET` or
`timing NOT MET`, then two checks of the netlist against the Verilog (see
*A core that passes in simulation and fails on the board*): that every data
input of the translation buffer's RAM comes from its bit of the write data,
and that the registers of the core the synthesis removed for having no
fan-out are only the expected ones. Then the fitter's summary (how full the
FPGA is), one line for every block RAM as it was built (size, mode, what a
read gives while the location is written), any RAM the synthesis did not
infer, and the core's registers the synthesis removed as stuck at a value.
Then come the worst paths of the whole design, the worst paths inside
`clk_sys` (the three worst node by node) and the SDRAM read and command
paths at every operating condition.

The MiSTer template analyses only one slow corner
(`TIMEQUEST_MULTICORNER_ANALYSIS OFF`), which keeps compiles short and is
enough for a core with room to spare. This one fills most of the FPGA, so
`dec_vax.qsf` turns the multi-corner analysis and the fitter's multi-corner
optimization on: the fitter then works for the cold corner too, where this
silicon can be the slower one, and for the fast corners, where hold margins
shrink. It costs a few minutes of compile time.

**After every compile, read the first lines of `dec_vax_timing.txt`**, or at
least check that TimeQuest does not print `Critical Warning: Timing
requirements not met`. (Up to milestone 7 the worst paths of the whole design
were in the MiSTer framework's HDMI scaler, about +0.5 ns, not in this core.)
A good compile starts like this (the slack figures vary):

```
clk_sys: timing MET at every operating condition.

Netlist, translation buffer RAM: each bit of tb_wd drives one data input.
Netlist, registers removed for lost fan-out: only the expected ones.
```

Without Quartus, `python3 tools/ysta.py` says in two minutes how long the
CPU's paths are, with yosys and its cell delays for the Cyclone V and a guess
for the wires. Its nanoseconds are not Quartus', but they compare: a change
that makes the longest path longer than that of a build that met its timing
(`python3 tools/ysta.py COMMIT` measures that one) will be hard on Quartus
too.

## Using it

At power-up the core waits until the MiSTer has finished starting it - the main
program holds the core in reset (OSD status bit 0) while it loads the saved
settings, and the memory test starts 50 ms after that reset is released. It
then prints the banner and leaves the CPU halted in the console monitor.
(The previous build started the test as soon as the module size arrived, a few
microseconds *before* that reset, and the reset wiped the start of the banner:
`r cache 16 KB ...` instead of `== r-vax / MiSTer   cache 16 KB ...`.)

### OSD

| Option | Meaning |
|---|---|
| Load Program | Loads a `.BIN`/`.EXE` image into RAM at *Load Address*. The CPU is held in reset while loading, and that reset initializes it (see below), whatever was running |
| RP07 Unit 0, RP07 Unit 1 | Mount a disk image (`.dsk`, `.img`) on the RP07 at Massbus unit 0 or 1 (see *Disks*) |
| Console RL02 (CSA1) | Mount the console pack's image on the console's RL02, which the CPU reaches through STXCS and STXDB: VMS's `CSA1:`, the Diagnostic Supervisor's `CSA0:` (see *The console RL02*) |
| Console RL02 Write Protect | The RL02's WRITE PROT button: *On*, the console refuses writes to the pack (EDKAX's test 17 asks for it) |
| TU78 Unit 0, TU78 Unit 1 | Put a tape on a TU78: a tape image, `.tap` (see *Tapes*) |
| UDA50 Disk 0 (DUA0), UDA50 Disk 1 (DUA1) | Mount a disk image as a disk of the UDA50; its size says which one, from an RA80 to an RA92 (see *The UDA50 and its RA disks*) |
| UDA50 | *On* (default): the UDA50 is on the Unibus, with disks or without. *Off*: no UDA50. Change it before the system boots |
| Boot (VMB.EXE) | With the monitor (the 8600's own console has its BOOT command). Boots a disk as the 8600 console does: loads DEC's primary bootstrap, `VMB.EXE`, at 200h and starts it with the boot device in R0-R5 (see *Booting from a disk: VMB*) |
| Boot Device | What *Boot* starts from: DBA0 (RP07 unit 0, default), DBA1, CSA1, the console RL02, as the 8600 console's `BOOT CS1` (*The console RL02*), or DUA0, the UDA50's disk 0 |
| Boot Flags | R5 for VMB: `0` VMS (default), `10` the Diagnostic Supervisor, `1` conversational (VMS's `SYSBOOT>`), `8` the disk's boot block |
| VMB Memory Test | *On* (default): VMB tests the memory first, as on an 8600. *Off* sets R5<7> and skips it |
| Load Address | `0x00001000` (default), `0x00000000`, `0x00000200`, `0x00010000` |
| Start Address | *Load address*, or `0x00000200` - DEC stand-alone diagnostics load at 0 and start at 200h |
| Autostart | After a load, types `FR<start address><CR>G` into the monitor (*Boot* always starts, whatever this says) |
| Console | *Monitor* (default): r-vax's console monitor, `>`. *VAX 8600 (pack)*: the 8600's own console, DEC's console program from the pack mounted on *Console RL02 (CSA1)*, `>>>` (*The 8600's own console*). Taken at a *Reset* |
| Restart Switch | The 8600's front panel: what its console does when it starts, and after a power failure or a halt. *Halt* (default) stops at `>>>`; *Boot* boots; *Restart/Boot* and *Restart/Halt* restart the system in memory, and boot or stop if there is none |
| Terminal Switch | The other switch of the front panel. *Local* (default); *Local/Disable*: the terminal belongs to the system, Ctrl+P is a character like any other, and the console acts as with *Restart/Boot* |
| CPU Speed | *Full* (default): as fast as the core goes, from 1.2 to 2.6 times a real VAX 8600. *VAX 8600*: each instruction takes the time it took on one (see *A VAX 8600's speed*), and the RA disks' heads and platters theirs. Taken when the CPU is reset: the *Reset* entries, a *Load Program* or a *Boot* after changing it |
| Text Color | Green / Amber / White phosphor |
| Keyboard | US or ES (Spanish) layout |
| Terminal | *8 bits* (default), or *7 bits*: the terminal takes the eighth bit of each character it gets for parity and shows the character without it, as a VT100 set to 7 bits does. 4.3BSD needs it (*Booting 4.3BSD*). The MiSTer UART gets the same, and the terminals on the DZ11's lines are set the same way |
| UART | *Console copy* (default): the console's output goes to the MiSTer UART (`/dev/ttyS1`) too, at 115200 baud. *DZ11 line 0*: the UART is the DZ11's line 0 instead, a terminal line (*More terminals: the DZ11*) |
| UART Console In | With *Console copy*: also accept keystrokes from `/dev/ttyS1` |
| DEUNA | *Off* (default): no DEUNA on the Unibus. *On*: DEC's Ethernet port at 774510, on the network with the program of *Ethernet: the DEUNA*; without it, on a cable with no one at the other end. Change it before the system boots |
| DEUNA Network | Which of the MiSTer's networks: *eth0* (default), *eth1*, *wlan0* or *tap0* (*Ethernet: the DEUNA*). It can be changed at any time |
| Power-on Memory Test | On by default |
| SDRAM Read Phase | *Calibrated* (default) uses what the memory test found; *Force 0..3* overrides it, for diagnosis only |
| Run Memory Test | Runs it again now. **This clears the first 64 KB of RAM** |
| Fault Finding | *Off* (default). *Cache off*: every read is fetched from the SDRAM, the cache's block RAMs are never used. *TB off*: the MMU's translation buffer never hits, every reference walks the page tables. *Both off*. Taken when the CPU is reset (the *Reset* entries, or a *Load Program*). The machine is several times slower and must behave the same: a program that fails with the option off and works with it on points at that block (see *When `mmutest.bin` stops early*) |
| Ctrl+P | *Halts the CPU* (default): Ctrl+P on the keyboard, or on the MiSTer UART when *UART Console In* is on, stops the running program as a VAX 8600 console does. *Is a character*: it goes to the program like any other key |
| Halt CPU (Ctrl+P) | Stops the running program now, like Ctrl+P |
| Aspect Ratio | Original (4:3), Full Screen, or the two custom ratios of the MiSTer's settings |
| Disk LED | What LED_DISK shows: *Disk activity* (default), an RP07 seeking or transferring, or a disk's image being read or written on the SD card; *CPU running*, on while the CPU runs and off in the monitor - with the 8600's own console, its front panel's VAX STATE light, which flashes while the CPU runs |
| Reset | Resets the CPU and clears the screen. RAM keeps its contents |

### Disks

The core has an RH780 Massbus adapter at TR 8 (2001 0000) with two RP07
drives, units 0 and 1 (VMS calls them DBA0 and DBA1). An RP07 holds 630
cylinders of 32 tracks of 50 sectors of 512 bytes: 1 008 000 sectors,
516 096 000 bytes. Each drive's disk is an image file on the SD card, mounted
with *RP07 Unit 0* / *RP07 Unit 1* in the OSD:

* The image is the sectors in order, sector
  (cylinder * 32 + track) * 50 + sector, the low byte of each 16-bit word
  first. RP07 images made by the reference simulator are the same thing and
  can be used as they are.
* A new, empty disk is a file of zeros of the right size, for instance
  `dd if=/dev/zero of=rp07.dsk bs=512 count=1008000`. A smaller file works
  too: the sectors beyond its end read as zeros and are not written.
* An image on a read-only file is write-locked (DS<WRL>), as the drive's
  WRITE PROTECT switch would make it.
* Mounting an image is the drive coming on line (attention, the pack not yet
  acknowledged); mounting another one, or none, takes it off line first. A
  drive with no image is there (registers, DPR) but off line.
* Software waits for the RP07 as for a real one: 3633 rpm, 330 us a sector,
  5 to 46 ms a seek. If the SD card is slower than the platter, a sector
  waits for its data.

### The UDA50 and its RA disks

From 1982 on, DEC's big disks were no longer drives on a Massbus but parts of
its Digital Storage Architecture, and what an 8600 had for them was a
**UDA50**, a controller on the Unibus. The core has one, at 772150, with two
disks, whose images are mounted with *UDA50 Disk 0 (DUA0)* and *UDA50 Disk 1
(DUA1)*:

* VMS calls them `DUA0:` and `DUA1:` (an RA60, whose pack comes out,
  `DJA0:`), 4.3BSD and NetBSD `ra0` and `ra1`.
* An image has the disk's 512-byte blocks in order and nothing else, as other
  simulators' images of these disks do, so theirs can be used as they are.
* Its size says which disk it is: the smallest one that holds it.

  | Disk | Bytes | Blocks |
  |---|---|---|
  | RA80 | 121 452 544 | 237 212 |
  | RA60 | 204 890 112 | 400 176 |
  | RA70 | 280 084 992 | 547 041 |
  | RA81 | 456 228 864 | 891 072 |
  | RA82 | 622 932 480 | 1 216 665 |
  | RA90 | 1 216 590 336 | 2 376 153 |
  | RA92 | 1 505 766 912 | 2 940 951 |

* A new, empty disk is a file of zeros of the right size. An RA81 on the
  MiSTer, `truncate -s 456228864 ra81.dsk`; on Windows, `fsutil file
  createnew ra81.dsk 456228864` on the PC's own disk, and then copy it to the
  SD card. A shorter image is a disk with fewer blocks.
* An image on a read-only file is a drive with its Write Protect switch in.
* An image can be put in, changed and taken out while the system runs. The
  UDA50 tells it that the disk is there.
* The disks go as fast as the SD card does. With *CPU Speed* at *VAX 8600*
  their seeks and their rotation take what they took (an RA81's: 28 ms and
  8.3 ms on average).

**VMS** looks for the UDA50's disks by itself, but takes its time: a minute
after the system has started they are there. A new disk, then:

```
$ SHOW DEVICE DU
$ INITIALIZE DUA0: MYDISK
$ MOUNT DUA0: MYDISK
```

VMS can start from one. This makes a system disk of a new RA81, from the RP07
that it is running from (use `DRA0:` in V4.6 and `SYS$SYSDEVICE:` in 7.3):

```
$ INITIALIZE DUA0: RASYS
$ MOUNT/FOREIGN DUA0:
$ BACKUP/IMAGE/IGNORE=INTERLOCK DRA0: DUA0:
$ DISMOUNT DUA0:
```

BACKUP says of a few files that they are open, or marked not to be copied:
that is well. Then *Boot Device* DUA0 and *Boot (VMB.EXE)* start it as they
do an RP07 (the monitor's registers: R0 = 11, the type of these disks; R1 =
3, the DW780's TR; R2 = 0103F468, the UDA50's address on the Unibus; R3 = the
unit), and so does the 8600's own console with `BOOT DU0`.

**4.3BSD** has the UDA50 and its disks in its GENERIC kernel (an RA80, RA60 or
RA81: it knows no others). In single user, `cd /dev; sh MAKEDEV ra0`, then
`newfs ra0a ra81` and `mount /dev/ra0a /mnt`. The whole system goes from its
RP07 to a new RA81 like this:

```
# mount /dev/hp0h /usr
# newfs ra0a ra81; newfs ra0g ra81
# mount /dev/ra0a /mnt; cd /mnt; dump 0f - /dev/hp0a | restore rf -
# mkdir /u; mount /dev/ra0g /u; cd /u; dump 0f - /dev/hp0h | restore rf -
# cd /; rm /mnt/restoresymtable /u/restoresymtable
# echo /dev/ra0a:/:rw:1:1 > /mnt/etc/fstab
# echo /dev/ra0g:/usr:rw:1:2 >> /mnt/etc/fstab
# umount /dev/ra0g; umount /dev/ra0a; rmdir /u
```

To start from it, `/boot` has to be told so, as `boot43.bin` tells it that it
comes from an RP07 (*Booting 4.3BSD*): `python3 tools/bsd43/mkboot43.py
boot43.bin boot43ra.bin --disk ra`. From the 8600's own console, with 4.3BSD's
files on its pack, it is `B RAM`, or `B RAS` for single user.

**NetBSD** finds them too. A new one: `disklabel -r -w ra1 ra81`, `newfs -I
/dev/rra1a` (NetBSD's label for an RA81 does not say what its partitions are
for, and `-I` has newfs do without), `mount /dev/ra1a /mnt`; and `fsck_ffs`, not
`fsck`, checks it. The image of *Booting NetBSD* was made on such a disk, and as
*UDA50 Disk 0* it boots, with *Boot Device* DUA0 and *Boot Flags* `8 Boot
block`. Its `fstab` is an RP07's, though. Once, press a key when `/boot` counts
down, and

```
> boot netbsd -s
# mount -u -o rw /dev/ra0a /
# sed s/hp0/ra0/ /etc/fstab > /tmp/f; cp /tmp/f /etc/fstab
# reboot
```

### Tapes

A second RH780, at TR 9 (2001 2000), has a TM78 tape formatter with two TU78
drives: nine-track tape at 125 inches a second, 1600 or 6250 bits per inch,
the big tape drive of the 8600's time. VMS calls them MFA0 and MFA1,
4.3BSD `mu0` and `mu1`. Each tape is an image file on the SD
card, mounted with *TU78 Unit 0* / *TU78 Unit 1* in the OSD:

* The images are the usual `.tap` files, each record between two copies of
  its length, that DEC's software distributions are archived in and that the
  simulators use.
* Mounting an image puts the tape on the drive, on line and at its
  beginning. When software unloads it (VMS's DISMOUNT does, unless it is told
  `/NOUNLOAD`; `mt offline`), the drive is off line until the image is chosen
  again: somebody has to put the tape back.
* A tape to be read can be of any length. One to be written needs room: MiSTer
  cannot make a file longer, so a blank tape is an image as long as the reel
  - 169 MB for the 2400 feet - or as much of it as is needed. Whatever is
  written ends the tape there, as on a real one: what it had further on is
  lost.
* A read-only file has no write ring.
* It takes the time it took: 781 KB a second at 6250 bits per inch, 200 at
  1600, and 65 seconds to rewind a full reel.

`tools/tape.py` makes blank tapes, tapes with files of the PC on them, and
gets files off a tape:

```
python3 tools/tape.py new blank.tap -s 40            # a blank tape, 40 MB (169 without -s)
python3 tools/tape.py make files.tap src.tar         # a tar archive, in tar's 10240-byte records
python3 tools/tape.py list files.tap                 # the files on a tape
python3 tools/tape.py get back.tap 1 back.tar        # the first one, as a file
```

**4.3BSD** finds them when it boots (`mt0 at mba1 drive 0`, `mu0 at mt0 slave
0`, `mu1 at mt0 slave 1`). The tape device files of the image made by
`tools/bsd43` are the installation's, for a TU77; these make the TU78's:

```
# cd /dev; rm -f *mt*; sh MAKEDEV mt0; cd /
```

`/dev/rmt8`, the one `tar` and `dump` use if nobody says otherwise, is unit 0
at 6250 bits per inch, rewound when it is closed; `/dev/rmt12` is not
rewound; `rmt0` and `rmt4` are the same at 1600. So files go from the PC to
4.3BSD and back like this:

```
PC:   python3 tools/tape.py make src.tap src.tar       TU78 Unit 0 = src.tap
VAX:  tar xvf /dev/rmt8

PC:   python3 tools/tape.py new etc.tap -s 20          TU78 Unit 0 = etc.tap
VAX:  tar cvf /dev/rmt8 /etc
PC:   python3 tools/tape.py get etc.tap 1 etc.tar
```

<a id="tapes-vms"></a>**Under VMS** (V4.6 here) SYSGEN's AUTOCONFIGURE loads
the TU78's driver, TFDRIVER, and there are MFA0: and MFA1: like any other
tape drives:

```
$ INITIALIZE/DENSITY=6250 MFA0: MYTAPE
$ MOUNT MFA0: MYTAPE
$ COPY SYS$MANAGER:*.COM MFA0:
$ DIRECTORY MFA0:
$ DISMOUNT MFA0:

$ MOUNT/FOREIGN MFA0:
$ BACKUP SYS$SYSROOT:[SYSMGR...] MFA0:SYSMGR.BCK/SAVE
$ BACKUP/LIST/REWIND MFA0:SYSMGR.BCK/SAVE
$ DISMOUNT/NOUNLOAD MFA0:
```

Without `/DENSITY` VMS writes at 1600. INITIALIZE looks at the tape's label
first, and on a blank tape finds none: that is the one error `SHOW DEVICE`
counts then. `tools/ansitap.py` gets files off a tape with VMS's labels.

DEC's own exerciser for magnetic tapes, EVMAA, passes on them (*Running the
I/O diagnostics*).

### The console RL02

A VAX 8600's console has an RL02 of its own, the console pack: an RT-11
volume with the console program, the console command procedures
(`DEFBOO.COM` and the others), `VMB.EXE`, the microcode files, and on the
diagnostic pack the Diagnostic Supervisor's programs. The CPU reads and
writes it through two registers, STXCS and STXDB, which the console
program serves a word at a time; VMS calls the drive `CSA1:`, the
Diagnostic Supervisor `CSA0:`, VMB boots from it as device type 40. With the
console monitor the core answers STXCS and STXDB itself, as the console
program does, from the image mounted with *Console RL02 (CSA1)*
(`docs/IO.md`, *The console block storage*); with the 8600's own console,
the console program does. The image is the RL02's
20480 blocks of 512 bytes in order (10 MB); its last track holds the bad
sector files. An image on a read-only file is write-locked, and so is any
image while *Console RL02 Write Protect* is *On*, the drive's WRITE PROT
button.

DEC's diagnostic console pack (CNSL/DIAG RL02, BC-FI18J-DE V9.0) can be
built from the two parts of the VAXPAX field service update tape of 1988
(*Running the 8600 diagnostics*) as DEC's own procedure builds it under
VMS with EXCHANGE, the same files in the same order:

```
python3 tools/mkconspack.py conspack.dsk TAPE1 TAPE2            # with the diagnostics
python3 tools/mkconspack.py --nodiag conspack.dsk TAPE1 TAPE2   # the console pack alone
```

The pack boots, as DEC's procedure leaves it: it has RT-11's bootstrap, which
the 8600's own console starts from (below). A pack that an older version of
the tool made does not have it, and gets it with
`python3 tools/mkconspack.py --boot conspack.dsk`. In either form,
`--default DB0` makes the console's default boot, `BOOT` alone and the *Boot*
switch, start from DB0 (the pack's own `DEFBOO.COM` boots a disk on the CI);
`--scope` tells the console that its terminal is a screen, so that the delete
key takes characters off it (DEC's packs take it for a printing terminal, and
print what is deleted between backslashes); and `--bsd43` adds 4.3BSD's boot
files (*Booting 4.3BSD*).

It is DEC software, and stays out of the repository like the tapes. The
Diagnostic Supervisor loads from it (`SET LOAD CSA0:`, *Running the 8600
diagnostics*), and EDKAX tests it (tests 17 and 18). VMS reaches it as
`CSA1:` once SYSGEN has connected the console (DEC's driver, CVDRIVER):

```
$ RUN SYS$SYSTEM:SYSGEN
SYSGEN> CONNECT CONSOLE
SYSGEN> EXIT
$ MOUNT/FOREIGN CSA1:
$ EXCHANGE DIRECTORY CSA1:
```

**Booting from the console RL02.** *Boot Device* CSA1 starts VMB as the
8600 console's `BOOT CS1` does, with the console block storage device,
type 40, in R0. That boots a standalone system from a pack put in the
console drive in place of the console pack, such as the standalone BACKUP
kit VMS builds there, and VMB says so first:

```
Please remove the volume "RT11A" from the console device.

Insert the first standalone system volume and enter "YES" when ready:
```

Mount the kit's image with *Console RL02 (CSA1)*, type `YES`, and VMB goes
on from it (`Resuming load operation on volume ...`). To make the kit,
under VMS, on an empty pack: `tools/mkconspack.py --blank kit.dsk` makes
one (all zeros but the bad sector files), mount it on the console RL02,
then `$ @SYS$UPDATE:STABACKIT CSA1:` (STABACKIT connects the console
itself, and knows the 8600's RL02). The VMB from the SD card is still the
one that boots, as the console would load it from its own pack.

### The 8600's own console

The core has the 8600's console module too, the PDP-11 that starts, stops
and watches the VAX, and it runs what it ran: DEC's console program, *VAX
8600 Console V9.11*, under RT-11, from the console pack. What it needs is
the pack; what it is made of is in [docs/CONSOLE.md](docs/CONSOLE.md).

1. Make the pack, or make the one you have bootable, as said above:
   `python3 tools/mkconspack.py --boot --default DB0 --scope conspack.dsk`.
2. In the OSD mount it on *Console RL02 (CSA1)*, set *Console* to *VAX 8600
   (pack)*, and choose *Reset*. The program and VMB come from the pack:
   nothing else is loaded from the SD card. The console writes to its pack
   too (RT-11's swap file, `SNAP1.DAT`), so the image cannot be read-only, and
   the drive's *Write Protect* must be off.
3. Some fifteen seconds later the console is there:

```
PROM V1.0

                ******************************************
                **    VAX 8600/8650 CNSL/DIAG RL02      **
                **          BC-FI18J-DE V9.0            **
...
   Copyright (c) Digital Equipment Corporation 1984, 1988.  All Rights Reserved.

VAX 8600 Console V9.11 21-MAR-88

Initializing
Initializing power system
Initializing CPU

  Total memory available is 32. Megabytes

         Array Slot 1 contains 4 Megabytes
...
         IOA0 is an SBIA (Rev level = 0)
         IOA1 not present

>>>
```

`HELP` explains all its commands (`HELP MACRO BOOT`, `HELP GENERAL REBOOT`...).
The ones for every day:

| | |
|---|---|
| `BOOT DB0`, `B DU0`, `B CS1` | Boot RP07 unit 0, the UDA50's disk 0, or the console's RL02: what the command file `DB0BOO.COM`, `DU0BOO.COM`, `CS1BOO.COM` of the pack does. (DEC's `DU0BOO.COM` is for a DW780 at TR 5, and says that a site with another one has to change it: `mkconspack.py` does, and `--boot` again does it to a pack made before.) `BOOT` alone boots the default. `/R5:n` gives VMB its flags: `B DB0` tests the memory and boots VMS, `B/R5:80 DB0` leaves the test out, `B/R5:1 DB0` boots VMS conversationally, `B/R5:8 DB0` starts the disk's boot block, which is NetBSD, `B/R5:10 DB0` the Diagnostic Supervisor |
| Ctrl+P | From a running system to `>>>`; the VAX goes on running |
| `CONTINUE` | Back to the system; if the VAX was halted it goes on from where it was |
| `HALT`, `START addr`, `NEXT n` | Halt the VAX, start it at an address, run its instructions one by one (then the space bar runs one more) |
| `EXAMINE`, `DEPOSIT` | With the VAX halted: memory (`E 200`, `E/V 80000000`; `/B`, `/W`, `/N:7` for the seven next ones too), the general registers (`E R0`, `E SP`, `E PC`), `E PSL`, processor registers (`E SBR`, `E/I 12`) |
| `INITIALIZE`, `UNJAM` | The CPU, the SBI |
| `@file` | Runs a command file of the pack |
| `SHOW VERSION`, `SHOW PANEL`, `SHOW POWER`, `SHOW FLAGS` | |
| `REBOOT` | The console starts again from its pack, and the VAX goes on running |

The front panel's two switches are in the OSD (*Restart Switch*, *Terminal
Switch*). The console looks at the first when it starts, when the VAX halts
by itself and when it stops answering: with *Boot* the machine comes up by
itself; with *Restart/Boot* a VMS that halted restarts itself (it writes its
memory to the dump file) and boots. The OSD's *Halt CPU* types Ctrl+P.
*Load Program* works with this console too: it types `S addr` instead of the
monitor's letters.

What the VAX asks its console for is answered by DEC's program as well: the
logical console and its command strings, the time of year, the console
reboot, the console's block storage (`CSA1:` in VMS), the environmental
monitoring module. If another pack is in the drive when the console needs its
own, it says `?WRONG CONSOLE PACK` and waits for it to be put back.

Without a pack in the drive the console's PROM says `?No console pack in the
drive` and waits for one; any key takes it to its prompt, `ROM>`, where `B`
boots. If the pack was not made bootable it says that too.

What is not there: the remote services port (there is no modem), and what
goes into DEC's own microcode, which the core does not run: the console's
microdiagnostics (`DIAGNOSE`, `MHC`), its microcode debugger (`DEBUG`, but
its power supply margins) and the internal state in the file it writes when
the CPU hangs (`SNAP1.DAT`).

### Booting from a disk: VMB

A VAX 8600 boots a disk with DEC's primary bootstrap, VMB.EXE: the console
loads it into memory and starts it with the boot device in the registers.
The 8600's console reads VMB from its own RL02; here it comes from the SD
card. *Boot (VMB.EXE)* in the OSD loads the file at 200h and types into the
monitor what the 8600 console's boot command procedures deposit for a
Massbus disk (*VAX 8600 Systems Operations Guide*, EK-V8600-OG, chapter 3):
R0 = 0, the device type; R1 = 8, the RH780's TR (SBIA 0 in <7:4>); R2 and
R3 = the drive's unit (*Boot Device*); R4 = 0; R5 = the boot flags (*Boot
Flags*, plus R5<7> when *VMB Memory Test* is off); SP = 200; then the PC
and `G` (with *Boot Device* CSA1, R0 = 40 and R1-R4 = 0, as `CS1BOO.COM`
deposits them, or with DUA0 what `DU0BOO.COM` does, *The UDA50 and its RA
disks*):

```
>0R00000000 00000000
>1R00000000 00000008
>2R00000000 00000000
>3R00000000 00000000
>4R00000000 00000000
>5R00000000 00000090
>ER00000000 00000200
>FR00000000 00000200
>G
```

VMB.EXE is DEC software and does not come with the core. It is on VMS
distribution and console media, and the reference simulator comes with a
copy (`vmb.exe`); put it anywhere on the SD card and select it with *Boot*.
A disk with nothing VMB can boot gives `%BOOT-F-Unable to locate BOOT file`
and halt code 6.

The boot flags: `0` boots VMS (`[SYS0.SYSEXE]SYSBOOT.EXE`), `10` the
Diagnostic Supervisor (`[SYSMAINT]DIAGBOOT.EXE`), `1` VMS conversationally
(the `SYSBOOT>` prompt), `8` the disk's boot block, logical block 0, which
is how other systems' bootstraps are started. With *VMB Memory Test* on,
VMB first tests all 32 MB, as on an 8600, which takes a while at the core's
speed; off skips it.

**The Diagnostic Supervisor from a disk.** `VAX_MINIMUM_DIAGS.dsk` is a
Files-11 volume with the 8600 Diagnostic Supervisor and its exercisers.
Mount it as it is on *RP07 Unit 0* (a file smaller than an RP07 is fine),
set *Boot Flags* `10 Diagnostics` (*Boot Device* `DBA0`) and select
`vmb.exe` with *Boot*. VMB loads the supervisor's bootstrap, DIAGBOOT,
which asks the console for the microcode version through the logical
console (*Which console is this?*) and loads the supervisor; then the
supervisor can load its programs from the same disk. The `DS>` prompt comes
some 5 seconds after the `G`. Most of that is the supervisor asking the
terminal what it is (`ESC Z`, `ESC [ c`, Ctrl+E) and giving it 1.05 s to
answer each; the on-screen terminal answers the first two as a VT100 does
(the reference simulator's console answers none), and the three sequences
draw nothing. Then, as on the reference simulator, with the day and time
from TODR (*The time of year*) and the supervisor's own year:

```
DIAGNOSTIC SUPERVISOR.  ZZ-EDSAA-10.10-312  27-NOV-1987 10:00:05
DS> ATTACH KA86 ABUS KA0 yes yes 0 0
DS> ATTACH RH780 ABUS RH0 8 5
DS> ATTACH RP07 RH0 DRA0
DS> SET LOAD DRA0:[SYSMAINT]
DS> SELECT KA0
DS> LOAD EVKAE
DS> START/TEST:1:2
```

(The supervisor calls the RP07 `DRA0`, VMS calls it `DBA0`.) That replaces
the memory images of *Running the Diagnostic Supervisor and EVKAE*: the
exercisers are loaded from the disk, as on an 8600.

The first board test of this stopped after the `G`, with nothing more on the
screen: DIAGBOOT sets TXCS to the logical console alone and waits for
`TXCS<11:8>` to say that line is ready, and the core's console registers
were still the 780's, which have no lines; VMB prints nothing when all goes
well. With the 8600's registers (`rtl/cons86.v`) the simulation boots the
supervisor from the disk to `DS>` on the RTL: VMB reads the same blocks of
the disk as on the reference simulator, DIAGBOOT gets its answer, and
`DS>` comes 264 million clocks (5.3 s) after VMB starts. The next command
that reads the disk, `LOAD EVKAE`, then said `%RMS-F-RER, file read error`:
when the supervisor starts it checks the RH780 in maintenance mode (CR = C,
interrupt enable too) and leaves that mode by writing CR = 1, INIT; the
core's RH780 kept maintenance mode through the INIT, and with the Massbus
detached every drive register read came back from the adapter, not from
the RP07 (`docs/IO.md`, the RH780's CR). Now INIT writes CR's other bits
too, and the session above, from the OSD's *Boot* to EVKAE's tests 1 and
2 loaded from the disk, runs in the full-system simulation as on the
reference simulator, and on the board (the build of 21 November 2026).

### Booting NetBSD

NetBSD/vax 11.0 (July 2026) still supports the 8600: its GENERIC kernel
has `options VAX8600`, the ABus, the SBI, the DW780, the RH780 and its
disks. It boots from an RP07 the way an 8600 boots anything that is not
VMS: VMB with *Boot Flags* `8 Boot block` reads logical block 0, NetBSD's
boot block, which reads the rest of itself through VMB's I/O routine and
loads `/boot`; `/boot` reads the kernel with its own RH780 driver.

**The disk image.** NetBSD's install ISO (`NetBSD-11.0-vax.iso`, from
NetBSD's site) does not boot on the 11/780 and 8600 models of the
reference simulator - its `/boot` corrupts the kernel it reads from the
CD there (port-vax, March 2024) - so the installation is done on its
MicroVAX 3900 model and the result moved to an RP07:

```
python3 tools/netbsd/mkimage.py NetBSD-11.0-vax.iso netbsd-rp07.dsk
```

does it all in about five minutes: it installs base, etc, kern-GENERIC,
man, misc and text on an RA92 whose label has the RP07's geometry (an
MSCP disk is addressed by block number, so its first 1 008 000 blocks are
an RP07 image as they are: `a` = root, 460 MB, FFS; `b` = swap, 32 MB),
with NetBSD's boot block, an `fstab` for `hp0` and an `rc.conf` without
the network daemons; cuts the image to the RP07's size; puts two fixes
into the kernel (`tools/netbsd/nbpatch.py`, below); and boots it once on
the reference simulator's 8600 from an RP07, to the login prompt and a
clean `shutdown -h`. It needs the reference simulator's MicroVAX 3900 and
VAX 8600 models and Python's `pexpect`. The image is NetBSD (BSD licence),
so it can be passed around; `.gitignore` keeps disk images out of the
repository.

**Two bugs in NetBSD.** As released, NetBSD 11.0 cannot use a Massbus
disk on any VAX: both bugs are in its source and were found running its
kernel on the reference simulator's 8600, and `nbpatch.py` fixes each with
an instruction sequence of the same length in the kernel:

* `hp.c`, `hpattach()` reads a disk's label through partition `a` of the
  label it has just made up, in which only partition `c` has a size, so
  the read is out of bounds: every RP07 attaches with "I/O error" and no
  label, and the root file system cannot be mounted. The fix reads it
  through partition `c`.
* `disksubr.c`, `disk_reallymapin()` takes the PTE of a buffer in user
  space (raw I/O, such as `fsck` on `/dev/rhp0a` at every boot) from the
  process's page table indexed with the buffer's byte address instead of
  its page number: the kernel faults ("SEGV in kernel"). The fix indexes
  with the page number.

**What NetBSD found in the core.** The first boot on the RTL went as on
the reference simulator up to the RP07s: `hp0` attached, but reading the
label of `hp1`, a drive with no image (off line), the kernel panicked in
the RH780's interrupt routine. The read gets UNS from the drive, ATA at
once, and the adapter a missed transfer; NetBSD's interrupt routine writes
SR back to clear it and then clears the drive's attention in AS. The
core's RH780 kept SR<16>, attention, as a latch that only a write of 1
cleared, so it stayed set after AS was cleared and interrupted again with
no transfer queued, which NetBSD does not expect. The RH780's technical
description (table 3-6) gives SR<16> no way to clear but the ATTN line
going down; now SR<16> is the ATTN line, the drives' ATA bits
(`rtl/mister/vax_mba.v`, `docs/IO.md`; t51 and t52 expect it). (The same
interrupt came back later, from the other side: DEC's EVRHA wants ATA set
again when a register is written with the error still there, and the RP07
did that also for the write of ER1 with which NetBSD's routine clears the
error. That write leaves no error, and sets nothing now.)

Then the kernel stopped after "WARNING: system needs entropy": the
CPU went round the 24-round loop of `keccakf1600`, the hash of the entropy
pool, for ever, because every clock interrupt overwrote the pointer that
ends it, a local variable. NetBSD runs a soft interrupt as a process of its
own: the interrupt switches to it with SVPCTX, LDPCTX and REI, and when it
is done the soft interrupt gives the CPU back with LDPCTX and REI on its own
kernel stack. The VAX Architecture Reference Manual leaves LDPCTX on the
kernel stack undefined; its operation text saves SP in ISP first, and the
core did that, so ISP pointed into the soft interrupt's stack and the next
interrupt, which runs on the interrupt stack, wrote over the next soft
interrupt's variables. The reference simulator saves SP in ISP only when
LDPCTX runs on the interrupt stack, and so does the core now
(`rtl/ucode.def`, `docs/MMU.md`, `tests/mmu/t65_ldpks.s`).

Then the kernel mounted the root file system and started `init`, which
took an access-control violation for every relocation its dynamic linker
applied to the C library: each ADDL2 R2,(R1) that relocates a word left
the CPU's write intent flag set, and the next instruction fetch, from the
linker's read-only text, went out with it. The flag is now set for the
read of a modify operand alone (`rtl/cpu.v`, `docs/MMU.md`,
`tests/mmu/t66_acvmod.s`).

**On the core.** Copy the image to the SD card (`games/DEC_VAX`), and in
the OSD: *RP07 Unit 0* = the image, *Boot Device* `DBA0`, *Boot Flags*
`8 Boot block`, *VMB Memory Test* `Off` (or `On`, a little slower), then
*Boot (VMB.EXE)*. After VMB, NetBSD's boot program counts 5 seconds down
(a key gives its `>` prompt: `boot netbsd -s` boots single user), loads the
kernel (some 4 MB, at the RP07's own speed), and the kernel finds the
machine:

```
>> NetBSD/vax boot [1.12 (Thu Jul 30 15:23:12 UTC 2026)] <<
>> Press any key to abort autoboot  5
...
NetBSD 11.0 (GENERIC) #0: Thu Jul 30 15:23:12 UTC 2026
VAX 8600
total memory = 32764 KB
mainbus0 (root)
cpu0 at mainbus0: KA860, S/N 1234, Rev. G, manufactured in Unknown.
cpu0: no FPA
abus0 at mainbus0
sbi1 at abus0: SBIA Rev. 0, base address 0x20000000
uba1 at sbi1 tr3: DW780
mba0 at sbi1 tr8
hp0 at mba0 drive 0: rp07, size = 1008000 sectors
...
root on hp0a dumps on hp0b
...
NetBSD/vax (vax8600) (constty)

login:
```

`root` logs in without a password. `shutdown -h now` ends with "halting
(in tight loop); hit ^P": Ctrl+P is the 8600's console halt (halt code
11). The first boot of the image on the reference simulator wrote
NetBSD's random seed, so the core's first boot does not wait for one.

Two kinds of warnings in the boot messages are NetBSD's, and the
reference simulator's 8600 gets them too:

* `hp1: drive error: er1 4000 er2 0`, `hp1: massbuss error: 1100`,
  `hp1: Attention! ...` (twice), `no disk label`, and later `RAIDframe:
  can't get disk size for dev hp1 (22)` and `6 errors while detecting
  hardware`: RP07 unit 1 with no image is a drive with no pack in it, and
  NetBSD tries to read its label all the same. The drive answers UNS
  (ER1<14>, unsafe) and the RH780 a missed transfer and DT aborted
  (SR<12>, <8>), as the RH780's technical description has it; the
  reference simulator's adapter reports no error of its own, so there the
  lines read `er1 4000`, then `er1 4001`. A disk image on *RP07 Unit 1*
  (even an empty one) makes them go.
* `WARNING: preposterous TOD clock time`, `using filesystem time`, `CHECK
  AND RESET THE DATE!`: NetBSD 11.0 reads TODR (in VMS's form, from
  MiSTer's clock) and still takes it for nonsense, on the reference
  simulator too, and starts with the time of its last shutdown; `date`
  sets it (as root: `date 202611281930` is 28 November 2026, 19:30).

The core does some 1.1 million VAX instructions a second, so a boot to
the login prompt takes minutes: the kernel's own AES self-tests alone take
five seconds. In the full-system simulation (some 5 000 instructions a
second) `boot netbsd -s` reaches the shell and `ls /` after 41 million
instructions, 1.8 thousand million clocks (36 seconds of the real core),
with the same output as the reference simulator; multi-user is left to the
board, where it boots (the build of 27 November 2026). The simulation was
run with checkpoints (`make -C sim save`, *Simulation* below): from one
taken at the single-user prompt, what follows takes half an hour instead of
four.

### Booting OpenVMS

OpenVMS VAX V7.3 (2001) is the last version of VMS for the 8600 and 8650
(its software product description, SPD 25.01.69; the 11/750 to 11/785
stopped at V6.2). VMB with *Boot Flags* `0` reads `[SYS0.SYSEXE]SYSBOOT.EXE`
from the RP07, SYSBOOT loads the executive, and VMS runs its startup
procedure on the console terminal.

**The disk image.** VMS is not part of this project: you need the OpenVMS
VAX V7.3 distribution CD, as an ISO image (`OpenVMS-VAX-7.3.iso`), and the
reference simulator's VAX 8600 with Python's `pexpect`. Then

```
python3 tools/vms/mkimage.py OpenVMS-VAX-7.3.iso openvms-7.3-rp07.dsk
```

installs it in about ten minutes as an 8600 with a CD-ROM drive on a
UDA50 would: the CD boots into standalone BACKUP, which restores the
`VMS073.B` save set onto the RP07 (VMS calls the drive `DBA0`, the CD
`DUA0`); the RP07 boots into the installation procedure, which takes the
library, optional and help message files from the CD (no DECwindows,
DECnet or Management Station), sets the passwords of `SYSTEM`, `SYSTEST`
and `FIELD` (`--password`, `VAXMISTER` by default), the node name and
number (`VAX860`, 1025) and the time zone (`--tz`, its number in the
installation's menu; 3, CET, by default); AUTOGEN runs and reboots, and
`SYSTEM` logs in and shuts it down so that the image is left clean. Then
the image boots once more on the reference simulator with only what the
core has - the RH780 with two RP07s, the DW780 with nothing on its Unibus -
to the login prompt. VMS's hobbyist licences are no more: VMS boots and
lets you log in on the console without one, with `%LICENSE` warnings. The
image holds VMS: it is for whoever owns the CD, not for passing around, and
`.gitignore` keeps disk images out of the repository.

**On the core.** Copy the image to the SD card (`games/DEC_VAX`), and in
the OSD: *RP07 Unit 0* = the image, *Boot Device* `DBA0`, *Boot Flags* `0`,
*VMB Memory Test* `Off` (or `On`, slower), then *Boot (VMB.EXE)*. With a
time of day from MiSTer (*The time of year*, above) VMS takes the date from
TODR; otherwise it asks for it (`DD-MMM-YYYY HH:MM`, then Return). This is
how the image boots on the board (the build of 29 November 2026) and on
the reference simulator:

```
%SYSBOOT-I-SYSBOOT Mapping the SYSDUMP.DMP on the System Disk
%SYSBOOT-I-SYSBOOT SYSDUMP.DMP on System Disk successfully mapped
%SYSBOOT-I-SYSBOOT Mapping PAGEFILE.SYS on the System Disk
%SYSBOOT-I-SYSBOOT SAVEDUMP parameter not set to protect the PAGEFILE.SYS
   OpenVMS (TM) VAX Version V7.3     Major version id = 1 Minor version id = 0
%WBM-I-WBMINFO Write Bitmap has successfully completed initialization.

$!  Copyright 2001 Compaq Computer Corporation.

%STDRV-I-STARTUP, OpenVMS startup begun at 27-NOV-2026 11:48:13.32
%DCL-S-SPAWNED, process SYSTEM_1 spawned
%%%%%%%%%%%  OPCOM  27-NOV-2026 11:48:17.24  %%%%%%%%%%%
Operator _VAX860$OPA0: has been enabled, username SYSTEM
...
%LICENSE-F-EMTLDB, license database contains no license records
...
The OpenVMS VAX system is now executing the site-specific startup commands.

%SET-I-INTSET, login interactive limit = 64, current interactive value = 0
  SYSTEM       job terminated at 27-NOV-2026 11:48:19.54
...

 Welcome to OpenVMS (TM) VAX Operating System, Version V7.3

Username:
```

The login prompt comes when you press Return: `SYSTEM`, password
`VAXMISTER`. `@SYS$SYSTEM:SHUTDOWN` stops VMS cleanly (take the defaults);
it ends with `SYSTEM SHUTDOWN COMPLETE` and the CPU halted.

**What VMS found in the core.** With the core as it was, VMS printed its
banner and the `%WBM` message and then nothing more. Two things were in
its way. TODR started at a made-up value, behind the time VMS had kept on
the disk at its installation, so VMS asked for the date and time - and
that question never came out: VMS's console driver stops the console line
with a transmit mask of 0 when it has printed what it had, and the core's
console then cleared `TXCS<7>`; the next output found it clear, left the
new mask for the transmit interrupt routine, and no interrupt came (*Which
console is this?*; `rtl/cons86.v`, `tests/mmu/t67_txidle.s`). TODR now
comes from MiSTer's clock (`rtl/mister/vax_toy.v`). With both, the
simulation of the core goes on into VMS's startup procedure, with the date
from the clock.

There, after some 19 million instructions, a process stopped in VMS's
image rundown, going round a loop that moves the entries of one queue in
P1 space to another (`REMQUE @0(R1),R0` / `INSQUE (R0),@4(R2)`) for
ever: the first queue's header pointed at an entry that was already in
the second. INSQUE and REMQUE, r-vax's own microcode, wrote the links one
after the other, and when a later link's page was not valid (P1 pages come
and go with paging) the instruction was restarted after the page fault
with part of the queue changed - and a restart evaluates its operands
again, through the queue: REMQUE removed the next entry instead. The
architecture does them only "if all memory accesses can be completed";
now both check every location they write before they write anything, as
the reference simulator does (`rtl/ucode.def`, `docs/MMU.md`,
`tests/mmu/t68_queflt.s`). Akio Itoh had found the same REMQUE bug on his
port of the core to the Digilent Arty S7-50, where OpenVMS 7.3's STARTUP
hung the same way, and fixed it first (pull request #2,
`tests/mmu/t69_remque_tnv.s`); the two fixes are merged. On the board the
build of 28 November, without either, stopped after `%STDRV-I-STARTUP`
just so. In simulation, with the fix, VMS goes on to
`%DCL-S-SPAWNED, process SYSTEM_1 spawned` (2 360 million clocks, 44
million instructions), and on the board the build of 29 November, with
both fixes, boots VMS to the login prompt. (At some 5 000 instructions a
second the simulation needs hours for the hundred million instructions the
reference simulator counts to the login prompt; the board, minutes.)

Akio Itoh's port found one more: VMS 4.6 and 7.3 halted at boot now and
then with halt code 5, a machine check while initiating an interrupt. The
interrupt microcode read the requested level twice, once for the level and
once to tell a hardware request from a software one; when the interval
clock's request came in between, a software interrupt at IPL 4 went down
the hardware path and read an SBIA register that does not exist. It reads
the level once now (pull request #3; `tests/mmu/t70_intlvl_race.s` takes
a software interrupt 4096 times, with the clock coming at a different
moment each time, and failed on this core at pass 1857 before).

### Booting 4.3BSD

4.3BSD (Berkeley, June 1986) runs on the 8600: its GENERIC kernel reads
the system ID, takes the 8600's way through its autoconfiguration
(`SBIA0 at IO adaptor 0`), and the distribution brings what the 8600's
console needs to boot it, in `/sys/consolerl`: the files that went on the
console's own RL02 - `boot`, which is 4.3BSD's `/boot`, and the command
files `defboo.hp` (to be copied to `defboo.com`, the default boot
command file), `hpsboo.com` and `anyboo.com`. They boot without VMB:

```
INIT                    ! SRM processor init
UNJAM                   ! UNJAM SBIA's and enable master sbia interrupts
INIT/PAMM               ! INIT physical address memory map
DEPOSIT CSWP 8          ! Turn off the cache - System will enable cache
DEPOSIT R10 0           ! 'hp' drive type - mba0 - drive 0
DEPOSIT R11 0           ! Software boot flags (multi user mode)
LOAD/START:0 BOOT.      ! Load 'boot.' at memory location 0
START 2                 ! Start 'boot.' at the address 2
```

**The disk image.** 4.3BSD is not part of this project. You need the nine
files of its distribution tape as The Unix Heritage Society keeps them
(`https://www.tuhs.org/Archive/Distributions/UCB/4BSD/4.3BSD/`: `stand`,
`miniroot`, `rootdump`, `srcsys.tar`, `usr.tar`, `vfont.tar`, `src.tar`,
`new.tar` and `ingres.tar`, gzipped, 34 MB) and the reference simulator's
VAX 8600 with Python's `pexpect`. With the files in `software/43bsd/`:

```
python3 tools/bsd43/mkimage.py software/43bsd software/43bsd/43bsd-rp07.dsk --boot software/43bsd
```

installs it in a minute and a half as 4.3BSD's installation manual does.
The files go on a tape image in their order, with the original tape's
record sizes. `/boot`, loaded at 0 and started at 2 with R10 and R11 set,
boots the miniroot from RP07 unit 1, whose `xtr` makes the root file
system on unit 0 and restores the root dump from the tape; then, single
user on the new root, `/usr` on hp0h (usr.tar, with srcsys.tar in
`/usr/sys`, vfont.tar in `/usr/lib/vfont` and ingres.tar in `/usr/ingres`)
and `/usr/src` on hp0g (src.tar, with new.tar in `/usr/src/new`): the whole
distribution, some 100 MB of the RP07's 516. Two things are for the core:
`/etc/fstab` for the RP07's three file systems, and the DZ11's device files
(`MAKEDEV dz0`; `/etc/ttys` has a getty on each of its lines, `tty00` to
`tty07`, as it comes: *More terminals: the DZ11*). Then
the image boots once more on the reference simulator with only what the
core has (one DZ11 on the DW780), multi-user to `login:`, and root halts
it. The way through the installation is Akio Itoh's
(`make43.sh` in his Arty S7 port). 4.3BSD comes under the University of
California's licence and, for its AT&T parts, Caldera's licence for
ancient UNIX; `.gitignore` keeps `software/43bsd/` out of the repository.

**On the core** - on the board, `dec_vax_20261129.rbf` boots it to
`login:` this way. `--boot` also writes three boot programs, one for each
command file: `boot43.bin` (`defboo.hp`, multi-user), `boot43_single.bin`
(`hpsboo.com`, single user) and `boot43_ask.bin` (`anyboo.com`: `/boot`
asks for the file, `hp(0,0)vmunix`, and the kernel for the root device,
`hp0`, then single user). Each is 4.3BSD's `/boot` with a few
instructions in front (`tools/bsd43/mkboot43.py`): the OSD loads it at
10000 and starts it there, and it does what the command file did after the
console's INIT - CSWP = 8, `/boot` moved to 0, R10 and R11, a jump to 2.
Copy the image and the programs to the SD card, and in the OSD:

1. *RP07 Unit 0* = `43bsd-rp07.dsk`, *Terminal* = `7 bits` (below);
2. *Load Address* = `0x00010000`, *Start Address* = *Load address*,
   *Autostart* = Yes;
3. *Load Program* -> `boot43.bin`.

```
Boot
: hp(0,0)vmunix
279844+80872+100324 start 0x12f8
4.3 BSD UNIX #1: Fri Jun  6 19:55:29 PDT 1986
    karels@monet.Berkeley.EDU:/usr/src/sys/GENERIC
real mem  = 33554432
SYSPTSIZE limits number of buffers to 93
avail mem = 31727616
using 93 buffers containing 761856 bytes of memory
SBIA0 at IO adaptor 0 address 0x20080000
uba0 at tr3
ec0: mem 0-7fff
mba0 at tr8
hp0 at mba0 drive 0
hp1 at mba0 drive 1
Changing root device to hp0a
Automatic reboot in progress...
...
4.3 BSD UNIX (myname.my.domain) (console)

login:
```

The core's full-system simulation goes this way to the root device (246
million clocks, 4.9 s at 50 MHz) and, with `boot43_single.bin`, to the
single-user shell (`erase ^?, kill ^U, intr ^C` and `#` at 522 million
clocks: 4.3BSD's init sleeps five seconds first), where `df`, `mount
/dev/hp0h /usr`, `ls -l /usr` and `date` work as on the reference
simulator; then Ctrl+D takes it through `/etc/rc` and its daemons to the
getty's `login:` (1 511 million clocks) and `root` logs in. (`/etc/rc`
checks the file systems only at an automatic boot, so that part, `fsck
-p`, is the reference simulator's above.) `ec0`, a 3Com Ethernet's memory
probe, shows on both.

`root` logs in without a password. `/etc/halt` or `shutdown -h now` syncs
the disks and ends with `halting (in tight loop); hit ^P HALT`: Ctrl+P
halts the CPU, as on the 8600's console. `sync` before switching off or
loading something else.

**From the 8600's own console** 4.3BSD boots as it did on a real 8600, with
its own files on the console's RL02. 4.3BSD puts them there itself, over a
copy of DEC's pack (`make update` in `/sys/consolerl`); `mkconspack.py` does the
same on the PC, to a pack that is there already (*The console RL02*) or to a
new one:

```
python3 tools/mkconspack.py --boot --bsd43 software/43bsd/srcsys.tar.gz conspack43.dsk
```

With it on *Console RL02 (CSA1)* and *Console* = *VAX 8600 (pack)* (*The
8600's own console*), `BOOT`, or the *Boot* switch, brings 4.3BSD up
multi-user, `B HPS` single user, and with `B ANY` `/boot` asks what to boot.
Nothing is loaded from the SD card: no `boot43.bin`, no load address. *Terminal*
stays at `7 bits`. `B DB0` still starts VMB, for a disk with VMS.

**7 bits.** 4.3BSD's console driver sends what programs print with even
parity in bit 7 (`cnstart` in `/sys/vax/cons.c` adds the parity bit of
`partab` to every character), for the terminals of its day, set to 7 bits
and parity. The kernel's own messages go out without it, so on 8 bits
the boot messages look right and then half of the characters of `/etc/rc`'s
messages and of `login:` come out as Latin-1 ones (`g` and `n` of `login:`
as a c with a cedilla and an i with a circumflex). *Terminal*
`7 bits` takes bit 7 for the parity bit and leaves it out, as a VT100 set
to 7 bits does (`vax_system.v`); VMS and NetBSD work either way, but for
characters beyond ASCII.

**The date.** TODR holds no year: 4.3BSD takes the year from the root file
system's time and puts TODR's day in it, and the distribution's file
systems are of 1986, so 4.3BSD runs on MiSTer's day and time in 1986. It
also takes TODR for GMT, where MiSTer's is local time, and shows PST
(GENERIC's `timezone 8 dst`). `date yymmddhhmm` sets it; 4.3BSD's `date`
reads the year as 19yy.

### Booting VAX/VMS V4.6

VAX/VMS V4.6 (June 1987) boots as V7.3 does, through VMB from the RP07.
V4 has no licence management.

**The disk image.** You need the V4.6 distribution tape, BB-BT05D-BE, as a
tape image (`BB-BT05D-BE_VMS_4.6_87.tap`, or `.tap.gz`), the reference
simulator's VAX 8600 and the Files-11 utility `ods2` (in the reference
simulator's companion repository `simtools`, `extracters/ods2`). With the
tape in `software/vms/`:

```
python3 tools/vms/mkimage46.py software/vms/BB-BT05D-BE_VMS_4.6_87.tap.gz software/vms/vms46-rp07.dsk
```

makes the image in about five minutes, with Akio Itoh's installation for
his Arty S7 port (`tools/vms/mkvms46.py`, `tools/vms/stabackit.py`). The
8600's standalone BACKUP came on the console's RL02, not on the tape, so
`stabackit.py` builds one as STABACKIT.COM would, from the tape's own
REQUIRED and LIBRARY save sets onto a new Files-11 RP07; the reference
8600 boots it conversationally with STABACKIT's SYSGEN parameters and
restores REQUIRED onto the RP07, which then boots into VMS's installation
(the date, the tape drive, no to the cluster questions, LIBRARY and
OPTIONAL from the tape, the passwords of `SYSTEM`, `SYSTEST` and `FIELD`:
`--password`, `VAXMISTER` by default, AUTOGEN). Then `SYSTEM` logs in and
sets the SYSGEN parameters DUMPBUG to 0, so that a shutdown does not end
by writing a crash dump of the 32 MB, and TIMEPROMPTWAIT to 0, so that
with no time in TODR VMS takes the time it saved last instead of asking;
it is shut down, booted once more with only what the core has, and shut
down again.

**On the core** - as on the board, `dec_vax_20261129.rbf`. As for
V7.3: *RP07 Unit 0* = the image, *Boot Device*
`DBA0`, *Boot Flags* `0`, *VMB Memory Test* `Off`, then *Boot (VMB.EXE)*.
The date comes from TODR. After `SYSTEM job terminated`, Return, then
`Username:` `SYSTEM`, `Password:` `VAXMISTER`; `@SYS$SYSTEM:SHUTDOWN`
stops it. In the core's full-system simulation:

```
   VAX/VMS Version  KG  15-Jun-1987 10:00

%%%%%%%%%%%  OPCOM  29-NOV-2026 09:04:28.73  %%%%%%%%%%%
Logfile has been initialized by operator _OPA0:
Logfile is SYS$SYSROOT:[SYSMGR]OPERATOR.LOG;2

%SET-I-INTSET, login interactive limit = 64, current interactive value = 0
  SYSTEM       job terminated at 29-NOV-2026 09:04:30.51

Username: SYSTEM
Password:
        Welcome to VAX/VMS version  KG
    Last interactive login on Sunday, 29-NOV-2026 09:03
$ SHOW SYSTEM
VAX/VMS  KG   on node  29-NOV-2026 09:04:33.66   Uptime    0 00:00:16
  Pid    Process Name    State  Pri      I/O       CPU       Page flts Ph.Mem
00000100 NULL            COM      0        0   0 00:00:04.09         0      0
00000101 SWAPPER         HIB     16        0   0 00:00:00.08         0      0
00000104 ERRFMT          HIB      8       14   0 00:00:00.14        70     98
00000105 OPCOM           LEF      6       15   0 00:00:00.21       154    187
00000106 JOB_CONTROL     HIB      8       13   0 00:00:00.16        83    213
00000107 SYSTEM          CUR      4       40   0 00:00:00.64       341    381
$
```

The banner comes 96 million clocks after the OSD's *Boot*, `job
terminated` after 770 million (15.4 s at 50 MHz), and `Username:` 8
million after the Return. (The date there is the one VMS saved at the
image's last shutdown: the simulation's clock was two days behind it, and
with TIMEPROMPTWAIT 0 VMS keeps the saved time.) A Return typed while VMS
is still writing the `job terminated` line is lost - by VMS: the reference
simulator loses it too when its console is made as slow - so wait for the
line to end. Akio Itoh's README (`arty/README.md` in his branch) has a
quick reference of DCL for V4.6, and how he installed VAX C and VAX
FORTRAN.

### More terminals: the DZ11

An 8600's terminals other than the console hung on DZ11s on its Unibus.
The core has one, at 760100 with vectors 300 and 304 on BR5, where
4.3BSD's GENERIC kernel, NetBSD and VMS look for the first DZ11
(`dz0 at uba0 csr 160100 vec 300, ipl 15` in 4.3BSD's boot messages, `dz1
at uba1 csr 160100` in NetBSD's): eight lines, each at the speed and format
the system gives it. How it works, after DEC's manuals, is in
[docs/IO.md](docs/IO.md).

| | VMS | 4.3BSD | NetBSD |
|---|---|---|---|
| line 0, the MiSTer UART | TTA0 | `tty00` | `tty08` |
| lines 1 to 7, telnet | TTA1 to TTA7 | `tty01` to `tty07` | `tty09` to `tty15` |

**Lines 1 to 7: telnet.** Seven terminals, wherever there is a PC on the
MiSTer's network: PuTTY, or any other telnet program, is a terminal on one of
the lines. The VAX needs no network for it, no TCP/IP and no DEUNA: it
has terminals on cables. (With 4.3BSD's or NetBSD's TCP/IP one can also log in
through the network, as in *Ethernet: the DEUNA*; that is another thing.)
A small program on the MiSTer's Linux, `decvax_tty`
(`tools/net/decvax_tty.c`), has the other end of the lines, through a corner
of the DDR3 memory that both see. It comes with the network's program and is
installed with it:

1. Copy the `Scripts` folder of `dec_vax_net.zip` onto the SD card, over
   the one that is there.
2. Run `dec_vax_net_on` from the MiSTer's *Scripts* menu, once. It starts
   both programs, now and every time the MiSTer starts; `dec_vax_net_off`
   undoes that. (A program that runs cannot be written over: for a newer
   version run `dec_vax_net_off` first, copy, and `dec_vax_net_on`.)
3. When the system is up on the VAX: PuTTY, *Connection type* Telnet (*Other*,
   in newer ones), the MiSTer's address, port 8600.

Port 8600 is the first line that is free and that the VAX listens to; ports
8601 to 8607 are lines 1 to 7.

```
VAX 8600, line 1 of the DZ11: TTA1 in VMS, tty01 in 4.3BSD, tty09 in NetBSD
```

says the program, and from there on it is the VAX: press Return, and it
answers. It is a terminal on a cable, for better and worse. Characters come
and go at the line's speed, 9600 baud (19200 at the most, a DZ11 has no
more), typed or pasted, and a paste needs the VAX to send an XOFF when it
cannot take more: that is a setting of the line, below. PuTTY's *Special
Command*, *Break* is the break key. In PuTTY nothing is to be set; its
window, 80 by 24, is a VT100's.

There is nothing to switch on in the OSD: the lines are always there, and it is
the system on the VAX that opens them. Until one has, a session to port 8600
says so and waits, like a terminal that was switched on before the computer:

```
The VAX 8600 is there, but no system has opened its terminals yet.
```

VMS opens them when it boots, and PuTTY gets its line then; 4.3BSD and NetBSD
only with a getty on them (below). With all seven lines in use the session is
told so, and ends ten seconds later.

Whoever reaches those ports has what somebody had who walked into the
computer room: a terminal with a login prompt. Give the accounts passwords,
and leave the ports inside the house: telnet sends all of it as it is.
What happens on the lines is in `/tmp/decvax_tty.log`:

```
12:01:07 waiting for the VAX
12:03:40 the VAX is there
12:03:40 telnet to port 8600: the first free line; 8601 to 8607: that line
12:06:02 line 1: 192.168.1.20
12:31:45 line 1: 192.168.1.20: gone
```

Its options, for who starts it by hand
(`/media/fat/Scripts/.config/dec_vax/decvax_tty`): `-p 2300` takes that port
and the seven after it, `-a 127.0.0.1` lets only the MiSTer itself in (or
whoever comes through an ssh tunnel), `-v` says each option of telnet, `-b`
goes to the background, `-k` stops the one that is running.

- **VAX/VMS V4.6.** A Return brings `Username:`. `LOGOUT` ends the VMS
  session, not the telnet one: another Return, another `Username:`. The other
  way round, closing PuTTY does not log out: VMS does not see that the
  terminal went, and who comes next to that line finds the session as it was,
  as with a terminal that somebody switched off. `SHOW USERS` says who is on
  which line. Inside, `SET TERMINAL/INQUIRE` makes VMS ask the terminal what
  it is (EDT and MAIL then use the whole screen), and `SET TERMINAL/HOSTSYNC`
  makes it send XOFFs: before pasting more than a line or two. For a line
  that logs out who hangs up, tell VMS that it is one with modem control (in
  `SYS$MANAGER:SYSTARTUP.COM` for every boot):

  ```
  $ SET TERMINAL TTA1:/PERMANENT/MODEM/HANGUP
  ```

  Then closing PuTTY logs out, `LOGOUT` closes PuTTY's session, and the
  line rests five seconds between two of them, as VMS needs.
- **OpenVMS VAX 7.3.** The same, with a licence. Without one it lets nobody in
  but on `OPA0:`, the console: `No license is active for this software
  product` after the password.
- **4.3BSD.** The OSD's *Terminal* on *7 bits*, as for its console. An image
  `tools/bsd43` makes now has a getty on every line. One made before has
  none, and no device files for the DZ11 if it is older than that; as root:

  ```
  cd /dev; sh MAKEDEV dz0
  cp /etc/ttys.orig /etc/ttys
  kill -1 1
  ```

  A Return brings `login:`. `logout` closes PuTTY's session: getty has the
  line hung up. Closing PuTTY does not log out: the GENERIC kernel has the
  DZ11's lines for hard-wired ones, and the shell stays for who comes next.
  `/etc/ttys` calls the lines `secure`, so that root can log in on them,
  and the distribution's root has no password: `passwd root`. `setenv TERM
  vt100` for `vi`, `stty tandem` before pasting more than a line or two.
- **NetBSD** calls the DZ11 `dz1`, and has neither device files nor gettys
  for its lines; as root (the first line takes half a minute):

  ```
  cd /dev; sh MAKEDEV dz1; dev_mkdb; cd /
  for i in 09 10 11 12 13 14 15; do
    echo "tty$i \"/usr/libexec/getty std.9600\" vt100 on secure"
  done >> /etc/ttys
  kill -HUP 1
  ```

  `login:` comes by itself: getty waits for the carrier. `exit` closes
  PuTTY's session, and closing PuTTY logs out. Here too the lines are
  `secure`, and root has no password in the image `tools/netbsd` makes:
  `passwd`. `stty ixoff` before pasting more than a line or two.

**Line 0: the MiSTer UART**, with the OSD's *UART* on *DZ11 line 0*. The
line runs at the speed and format the system gives it - 9600 baud, 7 bits
with even parity for 4.3BSD's getty, 8 bits without parity for VMS's - so the
other end has to be set the same. It is wired as a local line: its carrier is
on, its DTR does not leave the core.

The other end is the MiSTer's Linux: from a shell on the MiSTer (ssh),
`screen /dev/ttyS1 9600` (with the MiSTer's own *UART connection* set to
*None*). The core's configuration string offers the MiSTer's UART
settings the DZ11's speeds (9600 first, and 115200 for the console's
copy); *PPP* there runs the MiSTer's `pppd` on the line at that speed, for
a system on the core with its own `pppd` on `/dev/tty08` (NetBSD; not tried
yet). To log in on it is the same as on the others: `tty00` in 4.3BSD's
`/etc/ttys`, `tty08` in NetBSD's, TTA0 on VMS. 4.3BSD's getty sends 7 bits
with even parity, as on its console: `screen /dev/ttyS1 9600,istrip` takes
the parity bit off.

### Ethernet: the DEUNA

The 8600's Ethernet port was a DEUNA (later a DELUA) on a DW780's Unibus.
The core has one, at 774510 with vector 120 on BR5 - the first DEUNA's
addresses, where 4.3BSD's GENERIC kernel (`de0`), VMS (`XEA0`) and
NetBSD (`de0`) look for it - when the OSD's *DEUNA* is *On*, and its frames
go out on the MiSTer's network: the VAX is one more machine there, with an
Ethernet address of its own. It began as Akio Itoh's DEUNA from his Arty S7
port of this core (`arty_deuna.v`), and follows DEC's *DEUNA User's Guide*
(EK-DEUNA-UG-001, chapter 4):

- **Its registers and port commands**: the interrupt bits written 1 to
  clear; the interlock between INTE and the port command field (a write
  that changes INTE runs no command); NO-OP and the reserved codes;
  START, STOP and the polling demand as the guide's state tables have
  them; a Unibus timeout during a port command (PCEI with PCSR1's PCTO).
  The self-test takes seven seconds, at power-up and on the SELF-TEST
  command, in the reset state; RSET and the Unibus's INIT are done at
  once.
- **The port control block's functions**, with the guide's checks: the
  default and the current physical address, the multicast list (ten
  addresses; a list with a physical address in it is refused and the old
  one stays), the ring format, the mode, the port status, the 32 words
  of counters (packets, bytes, multicast ones, losses, errors, aborts),
  the system ID parameters with the guide's defaults, the load server
  address.
- **Datagram service**: the transmit and receive rings in VAX memory by
  DMA through the DW780's map registers. Transmit polling as the guide
  describes it: packets gathered from STP to ENP over several entries,
  BUFL for entries out of place and for lengths outside the limits of
  TPAD and DTCR, the DEUNA's address put in as the source, MTCH. Receive:
  the DEUNA acquires a buffer ahead; a packet that finds none waits in the
  DEUNA's own memory, twelve of them at most, and is lost when there is no
  room (RCBI); chaining, or with DRDC one buffer and NCHN; BUFL when the
  next buffer is not owned; the CRC appended and counted in the length.
  Internal loopback (LOOP), and what it sends to itself received back
  with HDPX clear.
- **What its microcode answers on its own**, whatever the VAX is doing:
  the maintenance protocol's loop messages, request ID with the system ID,
  and the system ID by itself every nine minutes to AB-00-00-02-00-00 -
  DECnet's `NCP LOOP CIRCUIT` and *configurator* on another machine find
  the VAX with them.

Not there: remote boot and down-line load, its BOOT command, and the
functions that load and run code in the DEUNA's own processor.

**The network: a program on the MiSTer's Linux.** The FPGA has no network
of its own; the MiSTer's Linux has. The DEUNA leaves its frames in a corner
of the DDR3 memory that both see (`rtl/mister/vax_ethmb.v`; MiSTer's own
workstation cores do the same), and a small program, `decvax_net`
(`tools/net/decvax_net.c`), carries them between there and the network. To
install it:

1. Copy the `Scripts` folder of `dec_vax_net.zip` onto the SD card, over
   the one that is there (`make -C tools/net zip` makes the file, on a Linux
   with an ARM compiler).
2. Run `dec_vax_net_on` from the MiSTer's *Scripts* menu, once. It starts
   the program, and the terminals' (*More terminals: the DZ11*), now and
   every time the MiSTer starts (two lines in
   `/media/fat/linux/user-startup.sh`). `dec_vax_net_off` undoes that.
3. In the core's OSD, *DEUNA* to *On*, before the system boots.

The program waits until the core is there with its DEUNA on, and again
when it is gone, so it can stay there. The OSD's *DEUNA Network* says where
the frames go:

| DEUNA Network | |
|---|---|
| eth0 (default), eth1 | The wire. The VAX is a station on it like any other, for every protocol: TCP/IP, DECnet, LAT. The VAX and the MiSTer itself see each other too if the MiSTer's Linux is one of August 2026 or later (`/dev/net/tun` is there); with an older one they see everybody but each other |
| wlan0 | Wi-Fi, where an access point takes no frames from a second address: the MiSTer routes for the VAX and answers for it (proxy ARP). TCP/IP only, no DECnet and no LAT; the VAX's IP address is one of the Wi-Fi network's all the same. It needs that newer Linux |
| tap0 | A `tap` interface with nothing behind it, for an arrangement of one's own (a bridge, a tunnel) |

The DEUNA's ROM gets DEC's 08-00-2B and the last three bytes of the
MiSTer's own Ethernet address. (All MiSTers have the same one unless their
`linux/u-boot.txt` gives them another, `ethaddr=...`: two on one network
need that anyway.) What the program does is in `/tmp/decvax_net.log`:

```
12:01:07 waiting for the VAX's DEUNA
12:03:40 the DEUNA is there
12:03:40 eth0: open
12:03:40 the DEUNA is 08-00-2B-05-06-07
12:05:12 the VAX is 192.168.1.50
```

When the network chosen is not the one with the cable (a USB adapter is
often `eth1`), it says that too: `eth0: it has no cable; the one that has
is eth1`.

Its options, for who starts it by hand
(`/media/fat/Scripts/.config/dec_vax/decvax_net`): `-v` says every frame,
`-i eth1` and so on takes that network whatever the OSD says, `-a
08-00-2B-01-02-03` gives the ROM that address, `-b` goes to the
background, `-k` stops the one that is running.

**On each system.** The IP address is one of your network's that nothing
else has: here 192.168.1.50, with the router at 192.168.1.1.

- **4.3BSD** says `de0 at uba0 csr 174510 vec 120, ipl 15` and `de0:
  hardware address 08:00:2b:...` at boot. As root:

  ```
  /etc/ifconfig de0 192.168.1.50 netmask 255.255.255.0 up
  /etc/route add default 192.168.1.1 1
  /etc/ping 192.168.1.1
  cd /dev; sh MAKEDEV pty0
  ```

  The first two go in `/etc/rc.local` to have them at every boot; the last
  one is done once, `telnetd` needs the pseudo terminals. Then `telnet` and
  `ftp` work, from the VAX and to it, with addresses in numbers or with
  names from `/etc/hosts`. From outside one logs in as `operator`: root
  only gets in on the terminals `/etc/ttys` calls `secure`, like the
  console. The distribution's accounts have no password (`root`, `toor`,
  `operator`, `uucp`): give them one before the machine is on a network
  that others use. The VAX's `ftpd` takes only an account with a password
  and a home directory, which `operator` does not have either:

  ```
  passwd operator
  mkdir /usr/guest/operator; chown operator /usr/guest/operator
  ```

- **NetBSD** says `de0 at uba1 csr 174510 vec 120 ipl 15: deuna, hardware
  address 08:00:2b:...`. By hand:

  ```
  ifconfig de0 inet 192.168.1.50 netmask 255.255.255.0 up
  route add default 192.168.1.1
  echo nameserver 192.168.1.1 > /etc/resolv.conf
  ```

  or, on a wire, `dhcpcd de0`, which asks the router for all of it. For
  every boot: `inet 192.168.1.50 netmask 255.255.255.0` in
  `/etc/ifconfig.de0` and the router's address in `/etc/mygate`, or
  `dhcpcd=YES` in `/etc/rc.conf`. An address is not used until NetBSD has
  asked three times whether it is anybody else's, some six seconds.
- **VAX/VMS V4.6** has no TCP/IP, but it has LAT, the protocol of DEC's
  terminal servers:

  ```
  $ DEFINE/SYSTEM/EXECUTIVE SYS$NODE "VAXA"
  $ @SYS$MANAGER:LTLOAD VAXA
  ```

  offers the VAX as service VAXA on the network, announced every minute,
  and any LAT client there can log in. The driver runs the DEUNA's
  self-test first: it takes nine seconds. DECnet-VAX is on the disk
  (`@SYS$MANAGER:NETCONFIG`), but V4.6 starts a circuit only with
  DECnet's licence kit installed (`%SYSTEM-F-NOLICENSE`).
- **OpenVMS VAX 7.3**: `@SYS$STARTUP:LAT$STARTUP` starts LAT, and
  `MCR LATCP SHOW NODE` shows the service it offers, VAX860. To use the
  others' services, `MCR LATCP SET NODE/CONNECTIONS=BOTH`; `MCR LATCP SHOW
  SERVICE` lists the ones it has heard, and `SET HOST/LAT VAXA` logs in to
  that one (tried in simulation, one VAX of this core with 7.3 and another
  with V4.6). The image `tools/vms` makes has neither DECnet nor TCP/IP
  Services installed.

### Loading and running a program

*Where* a file goes in memory is decided by the OSD option **Load Address**,
when you load it. The console's `FR` only sets the PC - where the CPU starts -
so it cannot move a program; `G` at an address where nothing was loaded runs
whatever is there (zeros are `HALT`, so you just get `00000006` back).

| Program | Load Address | Start Address | Then |
|---|---|---|---|
| `hello.bin`, `bench.bin`, `mmutest.bin` | `0x00001000` | Load address | *Load Program* |
| `evkaa.exe` | `0x00000000` | `0x00000200` | *Load Program*, Enter at `Hit any key` |
| `evkae_ds.bin` | `0x00000000` | `0x00000200` | *Load Program*, then `START` at `DS>` |
| `edsaa_ds.bin` | `0x00000000` | `0x00000200` | *Load Program*; `DS>` some 5 s later |

With *Autostart* = Yes the core types `FR<start>`, Enter and `G` for you right
after the load. With *Autostart* = No, do it by hand at the `>` prompt: `FR`,
then the start address and Enter, then `G`. The options are saved, so after
running EVKAA set them back before loading a `.bin`.

A program can be loaded at any moment, also while another one is running or
waiting at its prompt. The reset that holds the CPU during the load is a
*processor initialization* as the SRM defines it (chapter *System
Bootstrapping and Console*): PSL `041F0000` (kernel mode, interrupt stack,
IPL 1F), ASTLVL 4, SISR, MAPEN and PME 0, ICCS<IE> and <RUN> clear (the
interval clock stops), RXCS 0 and TXCS<IE> clear, and nothing left of the
instruction or the memory reference that was in progress. The OSD *Reset* does
the same. (In the first M7 build a load made while a program was running
could leave that program's last memory reference standing across the reset.
It completed once the console started the new program: a write could land in
the program just loaded, and its acknowledge was taken for the first
instruction fetch. The new program then stopped almost at once - EVKAB in
`Test 1` with `00000004`, EVKAC right after `Testing: _KA0`, mmutest in
`t01_xlate` with `00000006` - while the same program loaded after a power-up
ran correctly. The PSL, the interval clock, the console interrupt enables and
the IPRs above were also left as the previous program had them.)

`bench.bin` prints its first line at once and the results about 3 seconds
later, then halts (`00000006` is the `HALT` at its end, executed in kernel
mode):

```
BENCH: 1000000 x (ADDL2, MOVL store, MOVL load, SOBGTR)
elapsed: 3027275 us
speed: 1.321 MIPS = 37.8 clocks per instruction
data check: OK
00000006
>
```

**To stop a running program**, press Ctrl+P (or use *Halt CPU* in the OSD).
The CPU stops at the end of the current instruction, the monitor prints
`00000011` - the 8600's halt code for "invoked by console" - and `>`.
Registers and memory are untouched: `FR` shows where it stopped, and `G`
continues from there.

LED_USER blinks on console activity. LED_DISK follows the *Disk LED*
option: disk activity (each burst lit for at least 50 ms, so a single
sector shows), or on while the CPU is running and off while it sits in the
monitor.

### The power-on memory test

It writes `address XOR A5A5A5A5h` to every longword of the first 64 KB and to
one longword on each of the nine top address bits, then reads it all back. The
pattern is unique per address, so a swapped address line, a stuck data bit or a
read captured on the wrong clock edge all show up, and the report says which:

The read-back is done four times, once per *read phase* - which falling edge
after the READ the first word is taken from (phase 1 is the CAS latency 2
value). The result is printed as a map, one digit per phase, and the first
phase that read everything back correctly is the one the core uses:

```
== read phase 0123 = 0100  using 1
== memory test: PASS
```

On a healthy board the map is always `0100`: the neighbouring phases read the
word before or after the right one, so they *must* fail. If every phase fails:

```
== read phase 0123 = 0000  using 1
== memory test: FAIL lw=00001234 got=A5A5B7D1 exp=A5A5B791
```

`lw` is the longword address (multiply by 4 for the byte address), and the
detail is taken at phase 1. A map of `0000` is not a timing problem: look at
the difference between `got` and `exp` - one bit (here `0040h`) is a data line,
a wrong half or a wrong address is an address line or the module not seated.
This is the first thing to look at if the core misbehaves on your board.

**The test leaves memory zeroed.** Afterwards everything it wrote is set back
to zero, and the first 64 KB are cleared even when the test is switched off. A
simulator starts with zeroed memory and DEC's stand-alone diagnostics count on
it: EVKAA reads the longword at `FE00h`, just past its own image, and if bit 31
is set it believes the Diagnostic Supervisor started it (see *Running the DEC
diagnostics*). The test pattern there, `A5A59A25h`, has that bit set.

## Troubleshooting from the console

Commands are `<hex number><letter>`, **uppercase only**. `G` and `S` act
immediately; `P`, `V`, `R` and `I` open a cell, print its contents, and then
wait - press Enter to leave it alone, or type a new hex value and Enter to
store it.

| Command | Action |
|---|---|
| `nP` or `n/` | Open the physical memory longword at `n` |
| `nV` | Open a virtual memory longword: with `MAPEN` set, translated through the current page tables in kernel mode (a page that does not translate reads as 0 and ignores a deposit); with `MAPEN` clear, the same as `P` |
| `nR` | Open general register `n`. `ER` = SP (14), `FR` = PC (15) |
| `nI` | Open internal processor register `n` |
| `G` | Continue at the current PC |
| `S` | Execute one instruction and return to the monitor |

### Halt codes

The number printed before each `>` is `{resopflt, haltpos}` - bit 8 is the
reserved operand flag, the low byte is why the CPU stopped. Where the VAX
8600 has a code for the same event (DEC STD 032, table B-24) it is that code;
2, 3, 5 and 0F are r-vax's own:

| Code | Meaning |
|---|---|
| `00000000` | Power-up / reset |
| `00000002` | Machine check: a bus access got no answer within 128 clocks |
| `00000003` | Single step finished (after `S`) |
| `00000004` | Interrupt stack not valid: a fault while pushing an exception frame onto the interrupt stack |
| `00000005` | Fault while already handling a fault |
| `00000006` | `HALT` instruction in kernel mode (outside kernel mode `HALT` is a privileged instruction: reserved instruction fault) |
| `00000007` | An exception or interrupt through an SCB vector whose bits 1:0 are 3 |
| `00000008` | The same with bits 1:0 = 2 (service in writable control store, which the 8600 has not got) |
| `0000000A` | CHMx executed on the interrupt stack |
| `0000000B` | CHMx through an SCB vector whose bits 1:0 are not 0 |
| `0000000F` | CPU reached an undefined state (a bug) |
| `00000011` | Halted from the console: Ctrl+P or the OSD *Halt CPU*, or the program asked the logical console to reboot the CPU (an operating system that wants to start again): boot it again from the OSD |
| `000001xx` | The same, plus a reserved operand fault |

An opcode the CPU does not implement is not a halt any more: as on a VAX, it
takes the reserved instruction fault through SCB vector 10. A program that
has set up neither the stack pointer nor the SCB then usually stops with
`00000002` (the exception frame went to memory that does not exist), and
`FR` shows the PC of that instruction.

### Registers above 15: the CPU's internals

`R` accepts numbers above F, and r-vax exposes its state there. These are
invaluable when something stops unexpectedly:

| Command | Shows |
|---|---|
| `1FR` | PSL |
| `1ER` | PC of the instruction that was executing |
| `1DR` | The halt code again (`{resopflt, haltpos}`) |
| `1CR` | The instruction longword being decoded |
| `1BR` | `{instruction buffer tag, 0, valid}` |
| `18R`, `19R` | Operand pointers |
| `10R`-`13R` | Decoded operand values |

### A session that checks the machine end to end

Every line below is real output, captured from a full simulation of this core.

**1. Does memory work?** Write a value and read it back:

```
>2000P
2000P00000000 DEADBEEF
>2000P
2000PDEADBEEF
```

The monitor echoes your command, prints what was there, and then takes your new
value. Reading it back must give it to you again. (`00000000` is what the
power-on memory test left behind.) If this fails, so does everything else - the
memory test report at the top of the screen will usually say why.

**2. Can you set up the CPU?** Stack pointer and program counter:

```
>ER800
ER00000000 800
>FR1000
FR00000000 1000
```

**3. Does it execute?** Single-step three instructions, then look at the PC:

```
>S
S00000003
>S
S00000003
>S
S00000003
>FR
FR00001074
```

Halt code 3 after each `S` means the step completed normally. The PC moved from
1000h to 1074h because the third instruction of `hello.bin` is a `CALLS`. If a
step gives you `00000002` instead, the instruction (or the exception it took,
for an opcode the CPU does not implement) touched an address that nothing
answers - `1ER` tells you where and `1CR` what the instruction was.

**4. Let it run:**

```
>G
```

### If the screen stays blank or shows only the prompt

* No banner at all, just `00000000` and `>`: the self test is disabled in the
  OSD, or an older `.rbf` is still on the card.
* `== memory test: FAIL`: the SDRAM path is wrong. Send me the whole line
  and the `read phase` line above it. While it fails, the CPU cannot run
  anything from memory, so loaded programs halt at once.
* `== SDRAM module: not reported by the HPS`: the main program did not send a
  size. Informational only; it does not affect anything.
* A map other than `0100` with `PASS` (for example `0010  using 2`): the
  board works, but its read timing is a whole clock off the datasheet. Tell me
  - it would mean something unusual about the module.
* Banner and prompt but nothing echoes when you type: keyboard. The core only
  accepts a USB keyboard through `ps2_key`; try the UART console instead
  (`screen /dev/ttyS1 115200` on the MiSTer).
* Everything works but a loaded program halts straight away with `00000006`
  (it ran into zeros) or `00000002`: the load address and start address do
  not match, or the program's first instruction is one r-vax does not
  implement.

## Running the DEC diagnostics

`EVKAA` is DEC's VAX Hardcore Instruction Test (`evkaa.exe`, 60 928 bytes).
`VAX_MINIMUM_DIAGS.dsk` is a disk image with the Diagnostic Supervisor and
EVKAB (basic instructions), EVKAC (floating point), EVKAD (compatibility
mode) and EVKAE (privileged architecture, memory management among it). The
core boots the supervisor from it on an RP07 (*Booting from a disk: VMB*);
it can also be brought over as a memory image - see *Running the Diagnostic
Supervisor and EVKAE* below. The 8600's own diagnostics, EDKAX and EDCLA,
come on DEC's field service tapes (*Running the 8600 diagnostics*). These
are DEC programs; they are not part of this repository and not mine to
relicense.

`tools/vaxdisk.py` lists or extracts the files of such an image - a Files-11
ODS-2 disk like `VAX_MINIMUM_DIAGS.dsk`, or an RT-11 floppy such as the
console and diagnostic floppies (also as written by VMS EXCHANGE):

```
python3 tools/vaxdisk.py list software/VAX_MINIMUM_DIAGS.dsk
python3 tools/vaxdisk.py extract software/VAX_MINIMUM_DIAGS.dsk   # -> software/VAX_MINIMUM_DIAGS/
```

Each file goes under its directory with the date the volume records, and a
`CONTENTS.txt` lists them with their sizes and record formats; text files
with variable length records come out as plain lines. `.gitignore` keeps the
images and what is extracted from them out of the repository.

To run EVKAA on the core:

1. Copy `evkaa.exe` to `/media/fat/games/DEC_VAX/`.
2. OSD: *Load Address* = `0x00000000`, *Start Address* = `0x00000200`,
   *Autostart* = Yes.
3. *Load Program* -> `evkaa.exe`.
4. The banner appears and it asks `Hit any key to continue`. Press Enter.
5. Almost at once it prints:

```
EVKAA V8.0 pass # 1(X) done!
```

`done!` is the pass indication. EVKAA then keeps running further passes
quietly. Anything else, or a
return to the `>` prompt with a halt code, is a failure worth sending me
together with `1ER` and `1CR`.

**Ctrl+C** makes EVKAA print `Input breakpoint:` (it looks for the key between
passes, so it can take a moment). That prompt is EVKAA's own breakpoint
editor, not the console monitor:

* **Enter** on its own resumes the test.
* A hex address (capital letters) and Enter plants a breakpoint there - EVKAA
  writes a `BPT` instruction into its own code - and asks again. `X` and an
  address removes that breakpoint, `X` alone removes them all. When the
  program reaches a breakpoint, EVKAA's own handler prints, for instance,
  `Breakpoint at 827E` and halts the CPU: the monitor shows `00000006` and
  `>`, and `G` continues - on a real VAX that is the console's `CONTINUE`.

**Ctrl+P** stops EVKAA (or anything else) and returns to the console monitor
with `00000011`; `G` continues where it stopped. Memory is kept, so EVKAA can
also be restarted without loading it: type `FR` (the monitor shows the PC),
then `200` and Enter, then `G`. *Load Program* also works straight away.

**If EVKAA prints `DS>` instead of its banner**, it found bit 31 set in the
longword at `FE00h` and believes the VAX Diagnostic Supervisor loaded it. In
that mode it runs passes for ever, printing a pass count each time, and after
Ctrl+C it prints `DS>` and waits for commands from a supervisor that does not
exist - it reads every key you type (the simulation shows each one arriving)
but answers none of them, so the keyboard *looks* dead. The previous build left the
memory test's pattern at `FE00h` and always started EVKAA that way; the test
now leaves zeros. If it ever happens again (another program left data there),
run the memory test from the OSD, or deposit `FE00P` = `0`, and reload.

## Running the Diagnostic Supervisor and EVKAE

EVKAE, the VAX Privileged Architecture Exerciser, runs under the VAX 8600
Diagnostic Supervisor (ZZ-EDSAA), which a real 8600 boots from a disk, and
so does the core now (*Booting from a disk: VMB*). At `DS>`, tell the
supervisor once what it runs on and where its programs are:

```
DS> ATTACH KA86 ABUS KA0 yes yes 0 0
DS> ATTACH RH780 ABUS RH0 8 5
DS> ATTACH RP07 RH0 DRA0
DS> SET LOAD DRA0:[SYSMAINT]
DS> SELECT KA0
```

(That is all the VAX exercisers need. The 8600's own diagnostics, EDKAX
and EDCLA, need SBIA 0 attached and the adapters behind it: *Running the
8600 diagnostics*.)

Then `LOAD EVKAE` (or `LOAD EVKAB`, `LOAD EVKAC`, `LOAD EVKAD`) brings an
exerciser from the disk, replacing the one loaded before, and `START` runs
it, as below. A program loaded on the core is byte for byte what the
reference simulator loads from the same disk, and in the full-system
simulation, booted and loaded from the disk, EVKAE's 11 tests, EVKAB's
161, EVKAC's 98 (these two with `SET FLAGS QUICK`) and EVKAD's 4 all end in
`0 errors detected`, as from the images below. On the board (the build of
24 November 2026) all four pass in full, EVKAB and EVKAC without QUICK.

**From a memory image.** Before the core could boot from a disk,
`tests/evkae/mkdsimage.py` did the booting in a VAX 8600 simulator on the
PC, and its memory images still work, without the boot: it boots the
supervisor from `VAX_MINIMUM_DIAGS.dsk`, attaches the CPU, loads EVKAE and
stops at the `DS>` prompt. Then it saves that machine as a memory image -
physical memory up to the end of what the supervisor uses (C3200h),
followed by a little code that puts back the internal registers the
supervisor had set (SCBB, PCBB, the five stack pointers, the interval
timer, the console) and returns to it with `REI`. At its prompt the
supervisor runs with memory management off and polls the console, so
nothing else of that machine is needed.

```
python3 tests/evkae/mkdsimage.py      # -> software/evkae_ds.bin (800 400 bytes)
```

It needs the simulator and DEC's `vmb.exe` (the header of the script says
where it looks for them) and `software/VAX_MINIMUM_DIAGS.dsk`. With `-p EVKAB` (or `EVKAC`, `EVKAD`) it
loads another exerciser of that disk instead, into `software/evkab_ds.bin`
(and so on): EVKAB, EVKAC and EVKAD run (*Running EVKAB*, *Running EVKAC*,
*Running EVKAD* below). The image is DEC software in another form, so
`.gitignore` keeps it out of the repository, like the disk.

On the core, with an image:

1. OSD: *Load Address* = `0x00000000`, *Start Address* = `0x00000200`,
   *Autostart* = Yes (the settings for EVKAA).
2. *Load Program* -> `evkae_ds.bin`. A banner says what is loaded, then
   `DS>`: the image's supervisor has its CPU attached and EVKAE loaded
   already (no disk needed).
3. Type a command of the supervisor:

| Command | Runs |
|---|---|
| `START` | The whole program |
| `START/TEST:7` | Test 7 and the ones after it |
| `START/TEST:4:8` | Tests 4 to 8 |
| `START/SECTION:MEM_MGT` | One section: `DEFAULT`, `MEM_MGT`, `EXCEPTIONS`, `REGISTERS`, `CHANGE_MODE`, `TIMERS` or `CONTEXT` |
| `SET FLAGS TRACE` | From then on, each test prints its name as it starts |

```
DS> START/TEST:4:8

.. Program: ZZ-EVKAE, VAX Privileged Architecture Exerciser , revision 6.5, 11 t
ests,
   at 12:14:38.11.
Testing: _KA0

.. End of run, 0 errors detected, pass count is 1,
   time is  1-JAN-1987 00:00:04.66
DS>
```

(captured from the full-system simulation). A test takes one to six seconds.
The supervisor's clock starts from the time it had when the image was made
and then follows the core's time-of-day register, which test 6 sets back to
1-JAN-1987. A failure prints a report with the test, subtest and the values
involved; an unexpected exception prints `??`, the SCB vector, PC and PSL and
returns to `DS>`.

What the tests give in the full-system simulation:

| Test | | Core |
|---|---|---|
| 1 | Interrupt Test | pass |
| 2 | Exception Test | pass |
| 3 | REI Instruction Test | pass (it returns to PDP-11 compatibility mode, [docs/CMODE.md](docs/CMODE.md)) |
| 4 | Change Mode Instructions Test | pass |
| 5 | Processor Register Instructions | pass |
| 6 | Interval Timer | pass |
| 7 | Memory Management | pass |
| 8 | Kernel Stack Not Valid | pass |
| 9 | CHMx to Write Protected Stacks | pass |
| 10 | PROBE Instruction Test | pass |
| 11 | Process Context Switching Instructions | pass |

`START` runs them all. (Before compatibility mode, test 3 took a reserved
operand fault on its `REI` into it, and the runs were `START/TEST:1:2` and
`START/TEST:4`.) To run the same in the simulation: `make -C sim fast`,
then `tests/evkae/run_sim.sh 1:11`.

**The supervisor as the 8600's console starts it.** The console starts the
supervisor from its RL02 with the command file `EDSAA.COM`: `INIT`,
`DEP CSWP 8`, `CLEAR MEMORY`, `LOAD/START:0FE00 EDSAA` (the image header
block at FE00, the image from 10000 on), `DEP CSWP B`, `UNJAM`,
`START 10000`. `tests/edsaa/mkedsaa.py` turns an `EDSAA.EXE` into
`software/edsaa_ds.bin`, which does the same on the core: memory from 0 to
the end of the supervisor loaded at FE00, with `tests/edsaa/edsaastart.s`
at 200 doing the rest of `EDSAA.COM` (CSWP, `CLEAR MEMORY` above the image
over the megabytes the PAMM maps to memory arrays, a write to SBIA 0's
UNJAM register, the general registers 0) and jumping to 10000. Nothing has
run elsewhere: the supervisor starts on the core from its first
instruction.

```
python3 tests/edsaa/mkedsaa.py path/to/EDSAA.EXE   # -> software/edsaa_ds.bin
```

Load it as the images above (*Load Address* `0x00000000`, *Start Address*
`0x00000200`). `DS>` comes some 5 seconds after the `G`: 3.5 s of
`CLEAR MEMORY`, then the supervisor's start and the second it gives the
terminal to answer `ESC Z`. With ZZ-EDSAA-10.11-385 (March 1988, newer than
the 10.10 of `VAX_MINIMUM_DIAGS.dsk`) the full-system simulation prints
what the reference simulator prints: the banner, `SHOW DEVICE`,
`SHOW MEMORY`, and, with `VAX_MINIMUM_DIAGS.dsk` on *RP07 Unit 0* and the
`ATTACH`, `SET LOAD DRA0:[SYSMAINT]` and `SELECT` commands above,
`DIRECTORY`, `LOAD EVKAE` and `START/TEST:1:2` with 0 errors. Without
`SET LOAD` the supervisor loads from `CSA0`, the console's RL02, through
STXCS and STXDB: with a console pack mounted (*The console RL02*) it reads
its programs from there; with none, the console answers each request with
a hardware error, which the supervisor reports as
`%SYSTEM-F-CTRLERR, fatal controller error` (so does the reference
simulator with no pack in that RL02). Like the other images,
`edsaa_ds.bin` is DEC software in another form and stays out of the
repository.

## Running EVKAB

EVKAB, the VAX Basic Instructions Exerciser (ZZ-EVKAB, revision 5.2), is
the supervisor's test of the instructions themselves: 161 tests, one per
instruction, for the integer, logical, branch, bit field, queue, character
string and packed decimal instructions. Each one is tried with every
addressing mode for its operands, with operands that end on the last byte
of a page, and - for the long ones - with the interval timer interrupting
them and with trace (PSL\<T\>) on. From the disk it is `LOAD EVKAB` at the
supervisor's prompt (*Running the Diagnostic Supervisor and EVKAE*); its
image is made like EVKAE's:

```
python3 tests/evkae/mkdsimage.py -p EVKAB     # -> software/evkab_ds.bin (800 400 bytes)
```

and loaded with the same OSD settings (*Load Address* `0x00000000`, *Start
Address* `0x00000200`, *Autostart* Yes). At `DS>`, `SET FLAGS TRACE` first
makes it name each test as it starts; then `START` runs all of them:

```
DS> SET FLAGS TRACE
DS> START

.. Program:  ZZ-EVKAB, VAX Basic Instructions Exerciser , revision 5.2, 161 test
s,
   at 17:07:55.99.
Testing: _KA0

Test 1: BRB Instruction Test
Test 2: BRW Instruction Test
   ...
Test 161: EDITPC Packed Decimal String Instruction Test

.. End of run, 0 errors detected, pass count is 1,
   time is 12-JUL-1987 09:41:45.74
DS>
```

`START/TEST:134:144` runs the character string tests only, and so on. Each
`START` first spends about a second setting the supervisor's page tables
up; the whole run takes about two minutes on the core. In the full-system
simulation all 161 tests pass:

| Tests | Instructions |
|---|---|
| 1-4 | BRB, BRW, BBC, BBS |
| 5-27 | MOVB, MOVW, MOVL, MOVQ, CLRx, MNEGx, MCOMx, MOVZxx, CVT between the integer types |
| 28-33 | CMPx, TSTx |
| 34-54 | ADDx, ADAWI, INCx, ADWC, SUBx, DECx, SBWC |
| 55-70 | MULx, EMUL, DIVx, EDIV, ASHL, ASHQ |
| 71-92 | BITx, BISx, BICx, XORx, ROTL |
| 93-99 | FFC, FFS, INSV, EXTV, EXTZV, CMPV, CMPZV |
| 100-127 | the conditional branches, BLBx, BBxx, BBxxI, ACBx, AOBxxx, SOBxxx, INDEX |
| 128-133 | INSQUE, INSQHI, INSQTI, REMQUE, REMQHI, REMQTI |
| 134-144 | MOVC3, MOVC5, MOVTC, MOVTUC, CMPC3, CMPC5, SPANC, SCANC, SKPC, LOCC, MATCHC |
| 145-161 | MOVP, CMPP3, CMPP4, ADDP4, ADDP6, SUBP4, SUBP6, MULP, DIVP, CVTLP, CVTPL, CVTPT, CVTTP, CVTPS, CVTSP, ASHP, EDITPC |

What it found on the way, all fixed and now covered by `tests/mmu` as well:
the interval clock did not interrupt exactly when ICR overflows, which
EVKAB's start-up checks; the supervisor's timer handler uses DIVP, so
nothing ran before the decimal instructions were there; BBC on a base
address with bits 31:30 set was taken for a register; FFC and FFS of a
field of size 0, and the operand checks of the bit field instructions (a
size above 32 is a reserved operand, and so is a position above 31 in a
register; a field that would run from R14 into PC is a reserved addressing
mode); a traced MOVC3 that the timer interrupted part way was traced before
it had finished (t38); and, in r-vax's own microcode, CMPC5 compared the
fill character with the wrong string, and CMPC3 and CMPC5 took N from an
unsigned comparison (t40).

## Running EVKAC

EVKAC, the VAX Floating Point Instructions Exerciser (ZZ-EVKAC, revision
7.2), tests every floating point instruction of the four formats, one test
per instruction: 98 tests, from MOVF (1) to ACBH (98). Like EVKAB it tries
each with every addressing mode for its operands and, unless the QUICK
flag is set, again with the operands placed across page boundaries so that
they page fault, and with the interval timer interrupting. From the disk
it is `LOAD EVKAC` at the supervisor's prompt; its image:

```
python3 tests/evkae/mkdsimage.py -p EVKAC     # -> software/evkac_ds.bin (800 400 bytes)
```

Same OSD settings as for the other images (*Load Address* `0x00000000`,
*Start Address* `0x00000200`, *Autostart* Yes). At `DS>`:

```
DS> SET FLAGS TRACE,QUICK
DS> START

.. Program:  VAX Floating Point Instructions Exerciser, ZZ-EVKAC , revision 7.2,
 98 tests,
   at 13:15:53.06.
Testing: _KA0

Test 1: MOVF Single Precision Floating Point Instruction Test
Test 2: MNEGF Single Precision Floating Point Instruction Test
   ...
Test 98: ACBH Extended Range Quad Precision Floating Point Instruction Test
.. End of run, 0 errors detected, pass count is 1,
   time is 12-JUL-1987 09:41:41.94
DS>
```

(captured from the full-system simulation). With QUICK the whole run is
some 20 million instructions, about 20 seconds on the core; without it each
case runs again for every way its operands can page fault, some 130 million
instructions, a little over two minutes. `START/TEST:71:98` runs the
H_floating tests only, and so on;
`HELP EVKAC SECTION` in the supervisor lists the sections (F_FLOATING,
D_FLOATING, G_FLOATING, H_FLOATING, POLYX, EMODX...).

| Tests | Instructions |
|---|---|
| 1-22 | F_floating: MOVF, MNEGF, TSTF, CVTBF, CVTWF, CVTLF, CVTFB, CVTFW, CVTFL, CVTRFL, CMPF, ADDF2/3, SUBF2/3, MULF2/3, DIVF2/3, EMODF, POLYF, ACBF |
| 23-46 | D_floating: MNEGD, MOVD, TSTD, CVTBD, CVTWD, CVTLD, CVTDB, CVTDW, CVTDL, CVTFD, CVTDF, CVTRDL, CMPD, ADDD2/3, SUBD2/3, MULD2/3, DIVD2/3, EMODD, POLYD, ACBD |
| 47-70 | G_floating: the same, with CVTFG and CVTGF |
| 71-98 | H_floating: the same, with CVTFH, CVTDH, CVTGH, CVTHF, CVTHD, CVTHG |

In the full-system simulation all 98 pass, with QUICK and in the slow mode
with the page faults. To run it there:
`IMAGE=software/evkac_ds.bin TRACE=1 QUICK=1 BUDGET=2000000000 tests/evkae/run_sim.sh 1:98`
(about an hour of simulation); without `QUICK=1`, and with
`BUDGET=8000000000`, the slow mode (some hours).

## Running EVKAD

EVKAD, the VAX Compatibility Mode Instructions Exerciser (revision 3.1),
tests PDP-11 compatibility mode ([docs/CMODE.md](docs/CMODE.md)) in four
tests: entering it with REI and leaving it by its exceptions, the single
operand instructions, the double operand ones, and the program control
ones (branches, JMP, JSR, RTS, RTI, RTT, SOB). From the disk it is `LOAD
EVKAD` at the supervisor's prompt (*Running the Diagnostic Supervisor and
EVKAE*); `python3 tests/evkae/mkdsimage.py -p EVKAD` makes an image of it,
as for the others. At `DS>`:

```
DS> SET FLAGS TRACE
DS> LOAD EVKAD
DS> START

.. Program: VAX Compatibility Mode Instructions Exerciser, EVKAD, revision 3.1,
4 tests,
   at 09:41:31.50.
Testing: _KA0

Test 1: Compatibility Mode ENTRY and EXIT Test
Test 2: Compatibility Mode SINGLE OPERAND Instructions
Test 3: Compatibility Mode DOUBLE OPERAND Instructions
Test 4: Compatibility Mode PROGRAM CONTROL Instructions
.. End of run, 0 errors detected, pass count is 1,
   time is 12-JUL-1987 09:41:44.16
DS> LOAD EVKAE
DS> START/TEST:3:3

.. Program: ZZ-EVKAE, VAX Privileged Architecture Exerciser , revision 6.5, 11 t
ests,
   at 09:41:45.11.
Testing: _KA0

Test 3: REI Instruction Test
.. End of run, 0 errors detected, pass count is 1,
   time is 12-JUL-1987 09:41:45.92
DS>
```

(captured from the full-system simulation, booted and loaded from the
RP07). EVKAD's run is 635 million clocks, 12.7 seconds on the core - the
supervisor's clock agrees - most of it test 2. EVKAE's test 3, the REI
test, returns to compatibility mode too and passes with it. The board
gives the same (the build of 24 November 2026), with EVKAE's `START`
running all eleven tests.

## Running the 8600 diagnostics

DEC's field service update tapes for the VAX family (VAXPAX, update 32 of
1988, in two parts: BB-FI20J-YE and BB-T988K-YE) carry, besides the
Diagnostic Supervisor and the VAX exercisers, the VAX 8600's own
diagnostics: EDKAX, the VAX 8600/8650 CPU Kernel Exerciser (the 8600's
internal registers, machine checks, the PAMM, the cache sweep, the logical
console, the console reboot, the error halts), and EDCLA, the SBI fault
coverage of the SBI adapters. Two scripts make a disk for the core from
images of the tapes (`.tap`, each record between two copies of its
length):

```
python3 tools/ansitap.py TAPE                   # the files on a tape
python3 tools/ansitap.py TAPE -x DIR NAME...    # some of them into DIR
python3 tests/edsaa/mkdiagdisk.py TAPE1 TAPE2   # -> software/diag86.dsk
```

`ansitap.py` reads the ANSI labels (VOL1, HDR1, HDR2, EOF1) and the
records of each file, fixed or variable length, without a VAX.
`mkdiagdisk.py` puts DIAGBOOT, the supervisor (EDSAA), EVKAB to EVKAE,
EDKAX, EDCLA, the RH780, DW780, RP07, DZ11, DEUNA and memory exercisers,
with their help files, into `[SYSMAINT]` of a 10 MB Files-11 volume; it
needs the `ods2` program, which writes Files-11 volumes (`ODS2=path`; the
script says where it looks by default). The tapes and the disk are DEC
software: they stay out of the repository.

On the core: *RP07 Unit 0* = `diag86.dsk`, *Boot Device* `DBA0`, *Boot
Flags* `10 Diagnostics`, *Boot* `vmb.exe` (*Booting from a disk: VMB*).
At `DS>`, attach the CPU, SBIA 0 and the adapters behind it, select the
CPU and SBIA 0, and load EDKAX:

```
DS> ATTACH KA86 HUB KA0 YES YES 0 0
DS> ATTACH SBIA HUB SI0
DS> ATTACH RH780 SI0 RH0 8 5
DS> ATTACH RP07 RH0 DRA0
DS> ATTACH DW780 SI0 DW0 3 4
DS> SET LOAD DRA0:[SYSMAINT]
DS> SELECT KA0
DS> SELECT SI0
DS> LOAD EDKAX
DS> START/TEST:4:4
```

Attach SBIA 0, and the adapters behind it, however the supervisor was
started. Booted through VMB, as here, it knows SBIA 0 already, the
adapter it was booted through (`SHOW DEVICE` lists `_SI0` before any
`ATTACH`); started from `edsaa_ds.bin`, as the 8600's console starts it
with `EDSAA.COM`, it knows only the console, `_CSA0`. The
attaches of *Running the Diagnostic Supervisor and EVKAE* (`ATTACH RH780
ABUS RH0 8 5`) hang the adapters from the hub, not from an SBIA: enough to
load programs from DRA0, not for these diagnostics. With them, and the
supervisor from `edsaa_ds.bin`, `SELECT SI0` answers `No such device SI0:`,
EDKAX's test 16 ends with `0 errors detected` having tested nothing (it
loops over the SBIAs selected; its `Testing:` line says `_KA0` alone where
it must say `_KA0 _SI0`), and EDCLA stops at once:

```
 *** DEVICES ARE NOT CORRECTLY ATTACHED ***   NEXUS ADAPTER MUST BE ATTACHED TO SI0 OR SI1
.. Aborted program at pass 0, Initialization section, PC 00001B63.
```

`SHOW DEVICE` tells what hangs from what; after the commands above:

```
DS> SHOW DEVICE
_CSA0   console HUB     00000000
_KA0    KA86    HUB     00000000  G-floating instructions=Yes H-floating instructions=Yes WCS last address=00000000(X) Accelerator type=0.
_SI0    SBIA    HUB     60080000
_RH0    RH780   _SI0    60010000  TR=8. BR=5.
_DRA0   RP07    _RH0    60010400
_DW0    DW780   _SI0    60006000  TR=3. BR=4.
```

A supervisor attached the other way has to be started again.

With the console pack mounted (*The console RL02*), `SET LOAD CSA0:` in
place of `SET LOAD DRA0:[SYSMAINT]` loads EDKAX and the other programs
from the pack, as on an 8600: `LOAD EDKAX` reads the pack's RT-11
directory and the program through STXCS and STXDB. Test 17 needs its
own section and writes over the pack, so run it on a copy (with the 8600's
own console a scratch pack, `mkconspack.py --blank`, put in the drive when
the test asks whether it is scratch):

```
DS> START/SECTION:RL02/TEST:17:17
Is the RL02 scratch? ([no] aborts the test) [(No), Yes] YES
ARE YOU SURE? ([no] aborts the test) [(No), Yes] YES
Enable the write protect button on the console RL02 drive.
Disable the write protect button on the console RL02 drive.
Head 0 Sectors are being Written
...
```

Run EDKAX one test at a time (`START/TEST:n:n`), not with `START`: some
of its tests need parts of the 8600 the core does not have, and with
r-vax's monitor as the console many wait for ever for a console program to
answer them. With the 8600's own console (*The 8600's own console*) they
get their answer. What each test gives in the full-system simulation,
booted and loaded from the disk, with each of the two consoles (the OSD's
*Console*):

| Test | | *Monitor* | *VAX 8600 (pack)* |
|---|---|---|---|
| 1 | Internal processor registers | pass: every register reads, writes or faults as on the 8600 (STXCS and STXDB too, since the console RL02) | pass |
| 2 | Machine check exception | pass | pass |
| 3 | Console command string | waits for ever: the console's command strings (the logical console's function 20) need the 8600's console program | pass |
| 4 | Console reboot | pass: `?Console Reboot Initiated`, TODR still, then `40` from the logical console, 2 s later | pass: the console boots from its pack again, with the CPU running |
| 5 | Power supply margin | waits for ever: there is no EMM | pass: the voltages, temperatures and states of the EMM, with the supplies at low, normal and high margin |
| 6 | Logical console communications | pass | pass: the memory as eight arrays of 4 MB |
| 7 | PAMM | pass, with `SET FLAGS QUICK` (no dual address checks) | pass, whole |
| 8, 9 | COLD and WARM flags | wait for ever (command strings) | pass |
| 10 | Cache sweep | pass | pass |
| 11-14 | E-box, I-box, M-box and F-box parity errors | wait for ever (command strings: the console inserts the faults) | errors, as there is no parity to break: `Machine Check Exception did not occur` (12, 13); in test 11 the console finds no control store to write (`?MCP-E-CSMLOP`) and stays at `>>>`; test 14 has nothing to do without an F-box |
| 15 | Abort flags | errors, then the CPU halts: it forces parity errors through MDCTL and MDECC, which the core cannot have (no parity) | the same, and the console saves what it can read of the CPU (`SNAP1.DAT`) |
| 16 | SBIA interrupts | pass: the SBI's parity reversed through SBIA 0's maintenance register (an SBI timeout, then the SBI fault interrupt), the silo comparator's interrupt, and SBI requests forced through the maintenance register that no nexus answers | pass |
| 17 | Console RL02 exerciser | pass, only in the `RL02` section and only with a copy of the pack (it writes over it): it asks for the drive's WRITE PROT button (the OSD's *Console RL02 Write Protect*: *On* when it says `Enable`, *Off* when it says `Disable`), then writes and reads back sectors and tracks on both heads | pass, the same: a scratch pack goes into the drive (OSD) when it asks for it, and the console's own back when it ends |
| 18 | RL02 to and from the console | pass: device status and reset (4, then 1), a block beyond the pack (81), aborts (3) and a status request in the middle of a transfer (80), block reads | pass |
| 19 | Power fail | only in the `POWER_FAIL` section (battery backup) | the same |
| 20 | Non-kernel halt attempts | pass | pass |
| 21 | HALT in kernel mode | waits for ever (command strings: the console starts the CPU again) | pass |
| 22 | Double error | the same | pass |
| 23 | CHMx on the interrupt stack | the same | pass |
| 24, 25 | Vectors with bits 1:0 set, for CHMx and for the rest | the same | pass |
| 26 | Interrupt stack not valid | the same | pass |

In tests 3, 8, 9 and 21-26 the VAX sends the console a command line, to be
run when it halts, and halts: with a HALT, a double error, a CHMK on the
interrupt stack... The console runs the line, which starts the VAX again, and
the test looks at the halt code and the PC the console took down:

```
Test 26: Inaccessible/Bad Interrupt Stack causes Halt Test [Pass 1]

        CPU stopped, CONSOLE_COMMAND_STRING RECEIVED FROM CPU (CSM code 04)
        PC 0000EEA2
```

What it took: the 8600's MDECC, MENA, MCCTL, DFI, ESPA and ESPD registers
and NICR as write-only (test 1, `docs/MMU.md`); the machine check frame as
EDKAX reads it, through ESPA and ESPD too, with EVMQSAV the E-box's last
reference and MDECC, FBXERR and CSES as an 8600 without an F-box has them,
and the machine check putting back only what the I-box's register log
holds, so that a BSBB whose push fails leaves SP decremented (test 2,
`docs/IO.md`); the logical console's memory array configuration with the
slot mask (test 6); PAMACC writing the PAMM entry its own bits 29:20 name,
not the one PAMLOC selects (test 7); and the console reboot (test 4): a
write to CRBT makes the console print `?Console Reboot Initiated`, serve
no line for 2 seconds while TODR stands still, and say `40` through the
logical console when it is back (*Which console is this?*). EDKAX checks
that TODR stops; it is what the 8600's console does, its program being
what moves TODR on. For the 8600's own console, besides the console, one
thing: a CHMx on the interrupt stack halts with PC at the CHMx, not past
it (test 23).

Test 16 and EDCLA needed SBI faults (`docs/IO.md`, *SBI faults*): SBIA
0's maintenance register reverses the parity of what the adapter sends,
garbles write data, sends read data nobody asked for or collides with a
nexus' read data, and every nexus - the DW780, the RH780, the SBIA itself -
detects what it would on a real SBI, sets its fault bit and asserts SBI
FAULT; the SBIA's fault latch holds the line and interrupts through SCB
5C, and the bits all clear when software clears the latch. Also: an
interrupt summary read nobody answers gives the TR 0 vector (100, 140, 180
or 1C0, built from whatever answered), not 0, and the DW780's registers
take only longword writes. EDCLA wants every SBI adapter attached and
selected, as its help says (the supervisor gives it only the adapters,
here the DW780 and the RH780):

```
DS> SELECT ALL
DS> LOAD EDCLA
DS> START
```

All eight tests pass on both (the configuration register's write and read
accesses, and P0, P1, write sequence, unexpected read data and multiple
transmitter faults forced through SBIA 0, each with its interrupt and the
nexus' fault bit, gone when the fault is cleared).

What is left of EDKAX, tests 11-15, breaks the 8600's parity on purpose -
in the control stores, the cache, the translation buffer, the registers -
and wants to be told where: parity bits the core does not keep, as the
FPGA's memories do not need them.

## Running the I/O diagnostics

The same tapes carry DEC's repair diagnostics for the adapters and the
devices behind them, and `mkdiagdisk.py` puts them on `diag86.dsk`:
EVCAA (the RH780), EVCBA (the DW780), EVRHA (the RP07's front end), EVRLF
and EVRLJ (the UDA50 and its disks), EVDAA (the DZ11), EVDWA (the DEUNA) and
EVMAA (magnetic tapes), with their help files. Boot the
supervisor and attach the adapters as for EDKAX (*Running the 8600
diagnostics*), turn memory management off (EVCAA's and EVCBA's help files
ask for it: they are level 3 programs, run stand-alone with memory
management off), then select the adapter or the drive and load its
program:

```
DS> SET MM OFF
DS> SELECT RH0          DS> SELECT DW0          DS> SELECT DRA1
DS> LOAD EVCAA          DS> LOAD EVCBA          DS> LOAD EVRHA
DS> START               DS> START               DS> START
```

EVRHA can test either RP07 (`ATTACH RP07 RH0 DRA1` for unit 1, with an
image on *RP07 Unit 1*: a copy, so that the supervisor's own disk is left
alone); it writes only on the maintenance cylinder, past the end of the
image, which the core does not keep. The DZ11 and the DEUNA (the OSD's
*DEUNA* on) are attached after their program is loaded, the supervisor
learning from it what to ask; the DZ11's questions come one by one:

```
DS> LOAD EVDAA
DS> ATTACH DZ11
Device Link? DW0
Device Name? TTA
CSR? 760100
VECTOR? 300
BR? 5
MODULE TYPE? EIA
DS> SELECT TTA
DS> START

DS> LOAD EVDWA
DS> ATTACH UNA11 DW0 XEA0 774510 120 5
DS> SELECT XEA0
DS> START/TEST:1:9
DS> START/TEST:14:14
```

EVRLJ exercises the UDA50 and its disks, as many of them as are attached and
selected, at once (`ATTACH RA80`, `RA60`, `RA70`, `RA81` or `RA82`, what the
image is):

```
DS> LOAD EVRLJ
DS> ATTACH UDA50 DW0 DUA 772150 154 5 2
DS> ATTACH RA81 DUA DUA0
DS> SELECT DUA,DUA0
DS> START/SECTION=VERIFY          tests 1 and 2: the UDA50, then a few blocks
DS> START                         test 4 too: an hour of transfers at random
```

It asks what to test with: `Return` to everything only reads. To have it write
on the disk, whose contents are lost, answer YES to *Do you wish to change the
device specific test parameters*, *Do you wish to write to the customer data
area* and *Are you sure*; the hour is one of the global parameters.
`START/SECTION=FULL` has test 3 as well, which writes and reads every block.
EVRLF is loaded and attached in the same way.

EVMAA is DEC's reliability test for tapes, and needs one that can be
written, a blank tape on *TU78 Unit 0* (`tools/tape.py new`): what was on it
is lost. The TM78 is on the second RH780, at TR 9:

```
DS> ATTACH RH780 SI0 RH1 9 5
DS> ATTACH TM78 RH1 MFA 0
DS> ATTACH TU78 MFA MFA0
DS> SELECT MFA0
DS> LOAD EVMAA
DS> START/SEC:QUALIFICATION       tests 1 and 2: every command, a few records
DS> START/SEC:MEDIA               test 3: the whole tape, at both densities
```

(with `ATTACH TU78 MFA MFA1` and `SELECT MFA0,MFA1`, and a tape on both,
`START/SEC:MULTI` is test 4, the two at the same time). Test 3 goes on to the
end of tape marker writing, reading in both directions and comparing, so a
tape of 5 MB takes some three minutes and a full reel most of an hour.

Two more programs for the DEUNA run *under VMS*, through its driver:
EVDWB, which tests what the port does with packets (their CRC, the kinds of
address, padding, no receive buffers, a stress test), and EVDWC, the
network's exerciser, which talks to other stations with the maintenance
protocol. With VAX/VMS V4.6 on *RP07 Unit 0*, `diag86.dsk` on *RP07 Unit 1*
and the OSD's *DEUNA* on, logged in as SYSTEM, first two quotas they need
(their help files say so):

```
$ SET DEFAULT SYS$SYSTEM
$ RUN AUTHORIZE
UAF> MODIFY SYSTEM/BYTLM=30000
UAF> EXIT
$ LOGOUT                                 and in again
$ MCR SYSGEN
SYSGEN> SET MAXBUF 1600                  (until VMS boots again)
SYSGEN> WRITE ACTIVE
SYSGEN> EXIT
$ MOUNT/OVERRIDE=IDENTIFICATION DRA1:
$ RUN DRA1:[SYSMAINT]EDSAA
DS> ATTACH SBIA HUB SI0
DS> ATTACH DW780 SI0 DW0 3 4
DS> SET LOAD DRA1:[SYSMAINT]
DS> LOAD EVDWB
DS> ATTACH UNA11 DW0 XEA0 774510 120 5
DS> SELECT XEA0
DS> START/TEST:5:12
```

LAT and DECnet must not be running. (An older `diag86.dsk` has neither
program, and VMS cannot run the supervisor from it: `mkdiagdisk.py` left
the record size of the images at 0.) EVDWC is loaded and attached the same
way, and has its own commands after `START`; the station it talks to must
answer the maintenance protocol, as another DEUNA does on its own and a PC
does not:

```
NIE> NODE/08-00-2B-0B-0B-0B             the other VAX's address
NIE> IDENTIFY/08-00-2B-0B-0B-0B         what it says it is
NIE> RUN DIRECT/PASS=3                  packets there and back
NIE> SUMMARY
NIE> EXIT
```

`SET FLAGS TRACE` before `START` names each test as it begins. What they
give in the full-system simulation, booted and loaded from the disk:

| Program | Tests | Core |
|---|---|---|
| EVCAA, RH780 | 1-17, 19, 20 | pass, 0 errors; it says it could not test the interrupt of a drive that is not there (maintenance mode outlives INIT, as the RH780 TD says) and that there is no MBE on the Massbus |
| | 18 | manual intervention (the RH780 under test powered down and up): section MANUAL, which `START` does not run |
| EVCBA, DW780 | 1-11, 13-54 | pass, 0 errors |
| | 12 | for the board: each of the 496 map registers written, then an adapter init that must clear it, 40 ms each - 20 s of VAX time |
| EVRHA, RP07 | 1-27, 29, 31, 32 | pass, 0 errors |
| | 28, 30 | errors: they read the track descriptors and format a track of the maintenance cylinder (commands 75, 63 and 65 with OF<15>, the command modifier), and the image holds data only - no track descriptors, no headers |
| | 33-35 | sections MICRO, ERROR LOG and MANUAL, which `START` does not run: not tried here (the microdiagnostics would each report no fault, the error log nothing) |
| EVRLJ, UDA50 | 1, 2 | pass, 0 errors: the bus address, the wrap mode, the interrupts and the UDA50's memory, then reads, writes and comparisons |
| | 3, 4 | pass, 0 errors: every block of a small disk written with DEC's patterns, read back and accessed; then a minute of reads, writes and comparisons at random |
| EVRLF, UDA50 | 1 | subtests 1-5 pass: the addresses, the wrap mode, the interrupts, the initialization with the smallest and the largest rings |
| | 1 (subtest 6), 2, 3 | error 406: they send the UDA50 programs for its own processors, and this one refuses them (status 3) |
| EVDAA, DZ11 | 1-9, 11-19 | pass, 0 errors |
| | 10 | baud rate timing: minutes of VAX time, for the board |
| EVDWA, DEUNA | 1-9, 14 | pass |
| | 10-13, 15-19 | errors: they load and run their own code in the DEUNA's processor (the ROM dumped and its CRC checked, the writable control store, the micromonitor and its partitions 3-7 testing the link memory, the DMA engine and the address RAM); the core's DEUNA is the port its User's Guide describes, which refuses the internal memory functions (a function error), and the tests wait for a done bit that does not come - 12 s each time |
| EVDWB, DEUNA, under VMS V4.6 | 5-12 | pass, 0 errors: every packet length sent and received, right and wrong CRCs, promiscuous, all multicast and the station's own addresses, padding, twelve packets kept with no receive buffer and the thirteenth lost, the stress test |
| | 1-4 | the DEUNA's ROM, writable control store and link memory, which are not here: each stops the program with a fatal error, so it is started at test 5 |
| EVDWC, the network's exerciser, under VMS V4.6 | | with a second VAX of this core on the network: `IDENTIFY` gets its addresses, protocol version and functions, `RUN DIRECT` its packets back with no errors |
| EVMAA, TM78 and TU78 | 1-3 | pass, 0 errors, at 1600 and 6250 bits per inch: write, read, read reverse, write check forward and reverse |
| | 4 | pass, 0 errors: both transports at the same time |
| | 5, 6 | the conversation (the operator types the functions) and the TU80's test |

What it took, all after DEC's manuals, with the diagnostics telling where
the core had them wrong (`docs/IO.md` has the details):

- The RH780 (EVCAA): maintenance mode as the TD describes it (DR's
  simulated Massbus signals: OCC, SCLK, EBL, EXC, ATTN, RUN, the data
  lines), the data path's silo depths and reverse transfers, an abort that
  flushes, MBEXC on the adapter's own aborts, a 1 ms missed transfer
  timeout (the 8600's maintenance mode transfers take 300 us between
  steps), MCPE's interrupt, INIT clearing the drive control latches but not
  maintenance mode, and DT GO clearing the last transfer's status but not
  NRCONF.
- The DW780 (EVCBA): a Unibus reference while the Unibus is in INIT gets an
  error confirmation; the initialization routine's 307 us; register
  routines (and CNFGR and DCR reads) after the adapter's own Unibus cycle
  when its slave is the adapter's own DMA side; a processor's byte or word
  modify of a Unibus register is a DATIP and a DATO, as the VAX
  architecture requires - the SBIA sends the CPU's read modify as an
  interlock read masked and the write that follows as an interlock write
  masked, and a DATIP that fails leaves the adapter's read interlock for the
  write; a buffered data path mapped to the adapter's own registers writes
  them (DCR), or gets an error confirmation (CXTER); a purge that fails
  still empties the buffer.
- The RP07 (EVRHA): DA and OF keep every bit written; a drive clear makes
  the volume valid; the microdiagnostics through MR and command 35, with
  the communication wrapback that hands any error code back through ER2;
  diagnostic mode reaching the three maintenance cylinders; writing a
  register while an error is there sets ATA again; unload is an illegal
  function on the RP07, as EVRHA's table of its commands has it.
- The UDA50 (EVRLJ): where a maintenance message has the offset, and as much
  memory in the controller as DEC's has for its test.
- The DEUNA (EVDWB): a packet with no receive buffer waits in the DEUNA,
  twelve of them, instead of being lost; the CRC the driver makes is looked
  at in loopback; the word of the board's switches can be read.
- The tapes (EVMAA) took nothing, but the RH780 did, before it: a read that
  the drive ends early with EXC, what every record shorter than the byte
  count is, lost its last bytes.

On the board, run the programs with plain `START` (EVDWA by the tests
above): EVCBA's test 12 and EVDAA's test 10 take seconds there.

## Testing the memory management and the privileged architecture on the core

`software/mmutest.bin` runs the programs of `tests/mmu` on the core itself
and checks each one against the results a VAX 8600 reference simulator gave
for the same program, or, where the simulator models the 8600 differently
(the I/O side), the values DEC's documents give; both are stored inside the
file. Besides memory management they
cover CHMx, BPT, XFC, CASE, the bit branches, ACB, the 8600's internal
registers, the reserved addressing mode fault, interrupts after byte and
word instructions, the arithmetic traps, trace, the string, queue and
packed decimal instructions (the decimal ones and EDITPC on a few hundred
random operands), the octaword instructions and the floating point ones
(some 1 600 random cases of the four formats, and their faults), and the
I/O side: the PAMM, SBIA 0, machine checks, the RH780 and the DW780, and
the 8600's console registers with the logical console (`t60`), and PDP-11
compatibility mode (`t61`-`t64`: entering and leaving it, its exceptions,
600 instructions with random operands, program control and trace, and
memory management faults in it), two things NetBSD found: LDPCTX on
the kernel stack the way its soft interrupts use it (`t65`), and
access-control violations on modify operands with the code on a read-only
page (`t66`), and what VMS found: the console's transmitter with no line
enabled (`t67`), INSQUE and REMQUE faulting halfway (`t68`, and Akio Itoh's
`t69`, `t82`), and an interrupt request coming while the CPU starts a
software interrupt (`t70`). Akio Itoh wrote `t69`-`t82` for his Arty S7
port of the core, which boots 4.3BSD and VAX/VMS V4.6: code on a kernel
read-only page as 4.3BSD maps its text (`t71`-`t79`, what the modify
operands' write intent broke), and the 8600 console's logical console
(`t80`, `t81`); the logical console's memory array configuration (`t84`);
the DZ11 (`t85`-`t87`: its registers and master clear, its scanner, its
maintenance loop, silo and interrupts, nothing needed outside the core);
the console reboot, CRBT (`t92`: two seconds on the core, with the
console's `?Console Reboot Initiated` between the test's dots and its
`PASS`), what the machine check frame's EVMQSAV holds and which registers
a machine check puts back (`t93`), PAMACC writing the PAMM entry it
names (`t94`), and SBI faults forced through SBIA 0's maintenance register
as DEC's EDKAX and EDCLA force them, with the SBIA's, the DW780's and the
RH780's fault bits, the fault interrupt and loopback (`t96`), the
RH780's maintenance mode (`t99`), the fault address of a reference while
the instruction prefetch meets a bad page of its own (`t100`), and what the
random programs found (`t101`-`t104`: EDIV with every combination of 22
hard values, CALLS, CALLG and RET at every stack alignment, MOVC3 and MOVC5
interrupted at every point, INSQUE's condition codes).
(The programs that end in a processor halt other than t16's, `t22`-`t24`
and `t49`, those that need generated disks, `t52`-`t54`, `t59`, `t83` and
`t95`, which need the test bench's Unibus device - `t83` is a vector read
while a device is master for a DMA burst, which hung the DW780 until Akio
Itoh's DEUNA found it, `t95` one while the device does burst after burst,
which held the read off past the SBI timeout until his second fix -, and
`t88` and `t107`, the DZ11's lines through the bench's null modems, are only
run in simulation.)

1. OSD: *Load Address* = `0x00001000`, *Start Address* = *Load address*,
   *Autostart* = Yes (the settings for `hello.bin`).
2. *Load Program* -> `mmutest.bin`. About ten seconds later the screen
   shows:

```
Test suite: the tests/mmu programs (memory management and privileged
architecture), checked against their expected results

t00_harness....... PASS
t01_xlate......... PASS
   ...
t60_cons86........ PASS
t61_cmode......... PASS
   ...
t64_cmmm.......... PASS
t65_ldpks......... PASS
t66_acvmod........ PASS
t67_txidle........ PASS
t68_queflt........ PASS
   ...
t82_remque_p1..... PASS
t84_lc_arrays..... PASS
t85_dz_regs....... PASS
t86_dz_maint...... PASS
t87_dz_intr....... PASS
t92_crbt..........
?Console Reboot Initiated
PASS
t93_evmqsav....... PASS
t94_pamacc........ PASS
t96_sbiflt........ PASS
t99_mbamm......... PASS
t100_pfva......... PASS
t101_ediv......... PASS
t102_calls........ PASS
t103_movcres...... PASS
t104_insqcc....... PASS

Passed: 88   Failed: 00
All tests passed.

Last, t16_isnv: the CPU must halt here with code 00000004.
t16_isnv.......... 00000004
>
```

The last two lines are the point of `t16_isnv`: a fault while an exception
frame is pushed onto the interrupt stack halts the processor, and the 8600's
halt code for that is 4. A failing test prints `FAIL` and up to six lines
such as `R05   is 00001234, expected 00001200`, or `[00018004] is ...` for a
longword of memory; those lines are what to send me.

Before each test the program puts the machine back in the state the
expected results start from - memory 0-47FFF cleared, mapping off, timer stopped, R0-R13 zero, PSL
`041F0000` - copies the test to 1000 and runs it; the test ends by saving
its registers and PSL and returning. The runner itself sits at 300000, out of
the tests' way. After changing a test, `python3 tests/mmu/mkboard.py` rebuilds
the file (it runs the reference simulator to produce the expected values).

### When `mmutest.bin` stops early: `software/mmudiag.bin`

`mmudiag.bin` (`tests/diag/mmudiag.s`) takes the same steps one at a time and
prints a line for each, so the line where the output stops, or the first
`ERROR`, says what went wrong. Load it with the same OSD settings as
`mmutest.bin`. Step 0 checks the memory itself with mapping off: longwords,
bytes, words at odd addresses and longwords across longword boundaries,
each read back from the cache and again from the SDRAM (after the cache lines
have been replaced), which covers the byte masks of partial writes, the
cache's byte lanes and the SDRAM's DQM lines; steps 1-10 build the page
tables and go through translation, the TB, faults, CHMK and interrupts; step
11 repeats step 0 through system space with mapping on. An exception a step
does not expect prints its SCB vector and the top of the stack and stops; a
machine check (SCB 04) prints its whole frame, where the 16th longword is
MSTAT2 and the 20th MEAR, the physical address of the reference that failed.

Step `T`, between 2 and 3, tests the page frame number bits of the
translation buffer's RAM, in a way that still works when one of them is
stuck - a fault under which nothing else that runs with mapping on gets far,
this program included. A page of code is run with mapping on at its own
address; the same code, with another number in it, sits in each of the 16
pages that one wrong PFN bit can lead to, so the number it comes back with
names the bit. It is done in pages `5555` and `AAAA`, so each bit is tried
as a 0 and as a 1:

```
T  TB RAM, the PFN bits of an entry:  code at 00AAAA00 ok  code at 01555400 ok  ok
```

With a fault it says which bit and how, for instance `code at 00AAAA00 PFN
bit 00000008 STUCK AT 1`, and stops there. (PFN bits 16-20 stuck at 1 take
the fetch, and then the machine check frame, beyond the 32 MB: the processor
halts in this step with code `00000005`.) The other bits of an entry - tag,
protection, modify - are not this step's; some of them show in steps 3 and
6. `python3 tests/diag/tbfault.py` runs the diagnostic in simulation with
each of the 40 bits of the RAM stuck at 1 and at 0 in turn.

On a working core it ends with:

```
11 memory through S0, mapping on:  ok
End of the diagnostic, steps with errors: 00000000
Memory management works.
00000006
>
```

### A core that passes in simulation and fails on the board

The simulation runs the Verilog; the board runs what Quartus made of it.
The milestone 8 builds were such a case: everything passed in simulation,
and on the board `mmutest.bin` failed its first test with memory management
on (`t01_xlate` halted with code 6, PC `80001135`), and EVKAE
(`START/TEST:4`, tests 4 to 11) halted with code 4. The timing was met with
3 ns to spare. The cause was in the
synthesis report: one line in `output_files/dec_vax.map.rpt`, *Registers
Removed During Synthesis*, `mmu:mmu|tb_wd[13] ; Lost fanout`. That register
is bit 13 of the word written into the translation buffer's RAM, PFN bit 8;
Quartus 17.1 had left that data input of the RAM with no source, so every
entry read back with PFN bit 8 set. The first reference to a page (a page
table walk) went to the right place and every later one, a TB hit, 128 KB
higher. The same fault injected in the simulation (`make -C sim cputbf`,
`+TBFAULT=113`) gives exactly the board's results: `t01_xlate` halts with
code 6 at the same PC, and EVKAE halts with code 4 in tests 7 to 11, the
ones with memory management on. Why Quartus did it is not
known (the same Verilog had worked on the board since milestone 5); the RAM
is now an explicit `altsyncram` instance instead of an inferred memory, its
write registers are marked `preserve`, and every compile checks the netlist
for it. The first build with it (17 November 2026) passes `mmudiag.bin`,
`mmutest.bin` and EVKAE on the board.

Three things tell such a failure apart, in this order:

1. `output_files/dec_vax_timing.txt`, which every compile writes
   (`tools/sta_report.tcl`). Its first lines give the worst setup and hold
   slack inside the core's clock at every operating condition Quartus has a
   model for, and say `timing MET` or `timing NOT MET`; then whether every
   data input of the translation buffer's RAM comes from the register the
   Verilog says, and whether the synthesis removed any register of the core
   for having no fan-out that is not on the list of the expected ones (a
   bit nothing reads, such as SBR<31:30>). Then come the fitter's summary
   (how full the FPGA is), every block RAM as it was built (size, mode,
   what a read gives while the same location is written) and any RAM the
   synthesis could not infer and built out of registers. A core whose
   timing is not met, or whose netlist check finds a difference, cannot be
   trusted on the board, whatever the simulation says; one that is nearly
   full is hard to fit and may not meet its timing the next time.
2. `mmudiag.bin` (above): where it stops.
3. The OSD's *Fault Finding* option, with `mmutest.bin` or `mmudiag.bin`
   loaded again after changing it (the load resets the CPU, which is when
   the option is taken). With *Cache off* the cache's block RAMs are never
   used: every read is a line fetched from the SDRAM. With *TB off* the
   translation buffer's RAM is never used: every reference walks the page
   tables. Both must give the same results as *Off*, only slower, with one
   exception, TBCHK, which finds nothing in a translation buffer that is
   off: `t01_xlate` then reports `R05 is 041F0008, expected 041F000A`, and
   step 6 of `mmudiag.bin` says `00000008 00000008  ERROR` (and so the
   summary 1 step with errors). If the failure goes away with one of them,
   the fault is in that block or in the paths around it.

The simulation can also start from a different power-up state than the
zeros a simulator gives every register: `make -C sim cputbx sysx` builds
the two benches so that registers without an initial value start with
random contents (run them with `+verilator+rand+reset+2 +verilator+seed+n`
after the other arguments; `RTLARGS` passes them through
`tests/mmu/run.py` and `tests/fuzz/fuzz.py`). All tests must pass from any
seed: nothing may depend on a register that processor initialization leaves
undefined.

## Testing the floating point instructions with your own random cases

`software/fptest.bin` tests the 98 floating point instructions on the core:
200 random cases each (seed 1), 19 600 in all, each checked against the
result, condition codes and exception that `sim/fpu_tb/vaxfp.py` - the exact
model of the SRM's arithmetic that the floating point unit was written
against - predicts. It needs no reference simulator to build, so any number
of new sets can be made, on any computer with Python 3, from the project
root:

```
python3 tests/fp/mkfptest.py                     # software/fptest.bin: seed 1, 200 cases each
python3 tests/fp/mkfptest.py --seed 7 --cases 1000 -o software/fp7.bin
python3 tests/fp/mkfptest.py --only MULH3,DIVH3 --cases 5000 -o software/fph.bin
```

A file takes about 50 bytes a case: 1 MB for the default, 4.7 MB with
1000 cases each.

1. OSD: *Load Address* = `0x00001000`, *Start Address* = *Load address*,
   *Autostart* = Yes (as for `mmutest.bin`).
2. *Load Program* -> `fptest.bin`. Once it is loaded the cases take under a
   second (some 29 000 a second), and the screen shows:

```
VAX floating point test - seed 1, 98 instructions, 200 cases each
(tests/fp/mkfptest.py, expected values from sim/fpu_tb/vaxfp.py)

MOVF   ok  MNEGF  ok  TSTF   ok  CMPF   ok  ADDF2  ok  ADDF3  ok  SUBF2  ok
SUBF3  ok  MULF2  ok  MULF3  ok  DIVF2  ok  DIVF3  ok  CVTBF  ok  CVTWF  ok
   ...
CVTRHL ok  CVTHF  ok  CVTHD  ok  CVTHG  ok  EMODH  ok  POLYH  ok  ACBH   ok

Cases: 19600   Failed: 0
All tests passed.
End of the floating point test.
00000006
>
```

(captured from the full-system simulation; 00000006 is the halt code of the
HALT that ends the program.)

For each case the program sets PSL\<FU\>, PSL\<IV\> and the condition codes
at random, puts random bytes in the destination, runs the instruction once
with its sources in memory, and checks three things: the exception (none, a
reserved operand fault, or the arithmetic exception's type: integer overflow
trap, floating overflow, divide by zero or underflow fault), the condition
codes (except after a fault, where the SRM leaves them UNPREDICTABLE) and the
destination (which a fault must leave as it was; POLY's is R0-R5, ACB's the
index and whether it branched, EMOD's the integer and the fraction). The
operands go for the hard parts: values near 1 and across the whole exponent
range (overflow, underflow), sparse and all-ones fractions (rounding ties
and carries), zeros, "dirty" zeros (sign 0, exponent 0, fraction not 0),
reserved operands, the largest and smallest numbers, pairs that cancel when
subtracted, halves for CVTR, ties for the narrowing conversions, integers at
the edges of their ranges, EMOD products with large integer parts, POLY
tables of every degree and some invalid ones.

A failing instruction shows `ERR` in the table. Below it come the failed
cases by instruction and the first four failures in detail, for example
(made by altering one expected value):

```
ADDF3   case 1   PSW 68
  sources  36111EB6 3D70F501
  found    exception none   cc 8  destination 3D70F501
  expected exception none   cc 8  destination 3D70F500
```

The values are longwords in memory order; PSW is the low byte of the PSL
before the instruction (FU, IV and N Z V C). Those lines and the seed are what
to send me. On the PC, `--show` prints the same case with its values
decoded (give it the same `--seed`, `--cases` and `--only` the file was built
with), and `tools/vaxfloat.py -d` decodes one value:

```
$ python3 tests/fp/mkfptest.py --seed 1 --show ADDF3:1
ADDF3 case 1 (seed 1), record at 00009910
  PSL before: FU 1, IV 1, condition codes 8 (N Z V C = 1 0 0 0)
  add1     36111EB6                            4.82309022E-21
  add2     3D70F501                            -4.09577878E+31
  sum      8A7E1255                            1.68454135E-28   (before)
  expected: no exception
            condition codes 8 (N Z V C = 1 0 0 0)
  sum      3D70F501                            -4.09577878E+31
$ python3 tools/vaxfloat.py -d F 3D70F501
-4.09577878E+31
```

How it works: `tests/fp/mkfptest.py` makes the cases and works out what each
should give with `vaxfp.py` (the instruction rules - which operands are
checked for reserved operands, which condition codes each instruction sets
or keeps, what POLY leaves in R0-R5 - are written in it from the SRM), then
assembles `tests/fp/fpharness.s` (the driver, the exception handlers and the
console output) with a few lines per instruction and puts the cases after
the program. On the full-system simulation seeds 1 to 9, seed 100 with
1000 cases each, and seed 200 with 5000 cases each of the POLYs, the EMODs,
DIVH3, CVTHF, CVTRHL and ACBH all pass (some 330 000 cases); the reference
simulator gives the expected values for seeds 1 to 31 and that seed 200 set
(some 670 000 cases).

## Random programs against the reference simulator

A test knows what its author thought of. `tests/fuzz/fuzz.py` writes VAX
programs nobody would: some hundreds of instructions with random operands in
every addressing mode - arithmetic, bit fields, character strings, branches,
loops, subroutines, CALLS and CALLG of procedures with random entry masks and
unaligned stacks, PUSHR and POPR, CASE, queues, floating point of the four
formats, packed decimal, code that changes itself before an REI, in user
mode CHMx, in kernel mode a few processor registers, software interrupts and
SVPCTX with LDPCTX - that write condition codes and registers into a log as
they go. There are pieces of PDP-11 code too, entered with an REI into
compatibility mode and left by one of its exceptions: loops, subroutines,
RTI and RTT, instructions changed just before they are executed, a word at an
odd address now and then. And PROBER, PROBEW and references that the current
mode - the program also goes to executive, supervisor and user mode for a
while - may not be allowed to make, to 32 pages with every protection code,
valid and not valid: the fault's parameter and the registers it put back are
logged. Around each program
(`fuzz.inc`) the interval timer interrupts every 40 to 500 us, at random, and
takes some of the program's pages away - its data, its stack (in P1), its
code: invalid, or with any protection -, and the fault handler gives them
back. So nearly
every reference of every instruction faults now and then and is made again,
and the string instructions are stopped in the middle. None of that may
show: the program must leave the same registers, memory, stacks and log as on
the reference simulator. A third of them run with PSL\<T\> set, a trace
fault after every instruction.

Half of them run while the disk works. The reference simulator knows nothing
of it; on the core an RP07 is read all the time (or written, on some), a
transfer of any length to anywhere in a buffer started by the interrupt at the
end of the one before. What comes must be what the disk has, and two
longwords right before and right after the transfer's memory, mostly in the
same lines of the cache, are incremented by the timer's handler meanwhile:
none of the increments may be lost.

On the PC (and `software/fuzztest.bin` on the board, below):

```
make -C sim cputb
python3 tests/fuzz/fuzz.py 1 1000          # the programs of seeds 1 to 1000
python3 tests/fuzz/fuzz.py -d 2 1 1000     # all of them with the disk read and written
python3 tests/fuzz/fuzz.py -k string,call -t 40 -w bad 1 200
                                           # strings and calls only, an interrupt every
                                           # 40 us, the sources of what fails kept in bad/
python3 tests/fuzz/fuzz.py -x 51           # one program: the instructions before the first
                                           # difference, or who wrote the wrong longword
```

What the first few hundred programs found, in instructions that every other
test - DEC's EVKAA and EVKAB among them - had passed, on the board too:

* **EDIV** with a negative dividend whose low longword was between 1 and
  7FFFFFFF: the high longword was negated without the borrow, so -8589934556
  divided by 112 gave -115043766 and not -76695844 (r-vax's microcode).
  And a quotient of -2\*\*31, which fits, set V. `t101_ediv`.
* **INSQUE**'s N came out wrong when the instruction before it had
  overflowed: it took the saved overflow flag of whatever ran before
  (r-vax's microcode). `t104_insqcc`.
* And, before they ever got to the board, two mistakes in the new
  microcode of *References not waited for* above: RET took the argument
  count from the stack before putting its alignment back (`t102_calls`;
  VAX/VMS did not boot), and a MOVC3 going downwards, interrupted after its
  very last byte, went on for ever when it was resumed (`t103_movcres`).

With those fixed, some 10 000 programs - about 2 400 million clocks, three
quarters of a minute of the board - run without a difference. PDP-11 code,
protections and the disk came later and found nothing new.

`software/fuzztest.bin` is 40 such programs for the core itself. Each is run
100 times, the first with the interrupts it was written with, then with
others every time; what it leaves (the log, the data, the stacks, each
reduced to a longword) must always be what the reference simulator left. It
tests on the FPGA what the simulation cannot: that all of this still holds
with the real clock, the real SDRAM and the logic Quartus made. If an image
is mounted on *RP07 Unit 0*, any image, its first 16 sectors are read all the
while, as above; it is never written.

1. OSD: *Load Address* = `0x00001000`, *Start Address* = *Load address*,
   *Autostart* = Yes (as for `mmutest.bin`).
2. *Load Program* -> `fuzztest.bin`. A dot for each pass over the 40
   programs, two or three a second; with a disk about one, since each
   program waits for its last transfer:

```
Random VAX programs (tests/fuzz): 40, each run 100 times with other timer
interrupts and page faults, checked against what a VAX 8600 reference
simulator left. A dot is a pass over all of them.
The disk on DRA0 (RP07 Unit 0) is read meanwhile, never written.

..................................................
..................................................

Runs: 4000   Failed: 0
Disk transfers: 5123
All tests passed.
End of the random programs.
00000006
>
```

A run that ends otherwise prints a line such as `program 23, pass 7: data
stacks` (what differs: the log, the data, the stacks, or what came from the
disk) and goes on. That line is what to send me; `python3 tests/fuzz/fuzz.py
-n 80 23 1` runs the same program in simulation. `python3 tests/fuzz/mkfuzztest.py -s 1000 -c 100 -p 500
-o software/fuzz2.bin` makes another file, with other programs and more
passes.

## What is missing

The plan for all of this, in order, is in [ROADMAP.md](ROADMAP.md).

- **The rest of the privileged architecture**: the contents of the 8600's
  machine check frame.
  Everything else is in, described in [docs/MMU.md](docs/MMU.md) and
  [docs/CIS.md](docs/CIS.md).
- **PSL\<FPD\> for MOVTC, EDITPC and the decimal instructions.** MOVC3,
  MOVC5, MOVTUC, MATCHC and CRC keep their progress in R0-R5 and take
  interrupts in the middle; the others start again after a fault, which
  the architecture allows, and hold off interrupts until they finish: some
  tens of microseconds for EDITPC and the decimal ones, but tens of
  milliseconds for a MOVTC of 65535 bytes.
- **What the 8600's console did with the 8600's own logic.** The console
  module runs DEC's console program (*The 8600's own console*), but its
  microdiagnostics, its microcode debugger and most of the CPU's internal
  state are about DEC's microcode and gate arrays, which are not here. There
  is no remote services port (no modem). With r-vax's monitor as the console
  there is no environmental monitoring module and there are no console
  command strings either (the logical console's request 20, which
  diagnostics such as EDKAX use).
- **Unibus devices.** A DZ11, a DEUNA and a UDA50 are on the DW780's Unibus.
  The DZ11's line 0 has no modem control. The DEUNA does not boot the VAX over
  the network, nor load its own microcode from it. The UDA50 has two of its
  four disks (MiSTer's framework cannot tell more images apart), and does not
  run the diagnostics that are programs for its own processors.
- **Terminal.** No insert/delete character (VT102), double width and height
  lines, 132 columns, smooth scrolling or reverse screen; no answerback
  message for Ctrl+E.
- **The 8600's own speed, to the clock.** The core at full speed is faster
  than an 8600 (*How fast it is next to an 8600*), and what takes how long
  is not the 8600's: its four boxes overlap the simple instructions, the
  core does one after the other, and gains on the long ones. The OSD's
  *CPU Speed* gives each instruction the time it took on one, near enough
  for whole programs (*A VAX 8600's speed*), not cycle by cycle.

## Simulation (Verilator 5)

```
make -C sim                      # full system: CPU + cache + SDRAM model + terminal
make -C sim unit                 # terminal and keyboard only
make -C sim nocache              # same, with the cache forced to always miss
make -C sim cputb                # CPU, aligner, MMU, I/O side and plain memory, for tests/mmu
                                 # (with generated RP07 disks and a Unibus test device)
make -C sim fast                 # full system, optimised harder, for long runs
make -C sim save                 # the same with checkpoints (Verilator --savable)
make -C sim dutb && sim/obj_du/Vdecunit 20000   # the decimal unit against a C model
make -C sim toytb && sim/obj_toy/Vvax_toy 100000 # TODR from MiSTer's clock (vax_toy.v)
make -C sim fputb && python3 sim/fpu_tb/vaxfp.py v.txt 20000 && sim/obj_fpu/Vfpunit v.txt
                                 # the floating point unit against an exact model
make -C sim dqma                 # full system, SDRAM byte masks on A11/A12 (128 MB modules)
make -C sim t11 && sim/obj_t11/Vt11 1 40000      # the 8600's console's processor against a model of the DCT11
make -C sim csl && python3 tests/console/run.py conspack.dsk   # that console by itself, with a pack
make -C sim net && sim/obj_net/Vnet_top 1 2000   # the DEUNA and its mailbox under random traffic (seed, rounds)
sudo python3 tests/net/run.py    # the program that takes its frames to the network, on this PC's Linux
make -C sim dz && sim/obj_dz/Vdz_top 1 100       # the DZ11's lines and the terminals' mailbox, random characters
python3 tests/net/tty.py         # the program with those terminals, on this PC's Linux
make -C sim uda && sim/obj_uda/Vvax_uda 1 100    # the UDA50 with a host and four disks, random commands and errors
make -C sim lint                 # the whole design through Icarus Verilog as well
python3 tests/mmu/run.py         # the tests/mmu programs, compared with the reference simulator
python3 tests/fuzz/fuzz.py 1 1000 # random programs, compared with the reference simulator
python3 tests/tape/tapetest.py 1 100 # random tape commands, compared with a model of the TM78
CPU8600=1 python3 tests/mmu/run.py # the same at a VAX 8600's speed (the OSD's CPU Speed);
                                 # CPU8600=1 also before sim/obj/Vtb_top and fuzz.py
python3 tests/mmu/run_sys.py tests/mmu/t53_mbard.s tests/mmu/t54_mbawr.s
                                 # disk tests on the full system (cache, SDRAM controller)
DISK0=rp07.dsk DISK1=pattern:ro sim/obj/Vtb_top prog.bin 0 ""   # with disk images
TAPE0=blank.tap TAPETRACE=1 sim/obj/Vtb_top prog.bin 0 ""       # with a tape; its commands printed
NOTEST=1 UNTIL="00000004" BUDGET=600000000 TTOLOG=mmu.txt \
    sim/obj/Vtb_top software/mmutest.bin 0 ""         # the same tests on the full system
NOTEST=1 UNTIL="End of the floating point test" BUDGET=400000000 TTOLOG=fp.txt \
    sim/obj_fast/Vtb_top software/fptest.bin 0 ""    # the floating point test (some minutes)
tests/evkae/run_sim.sh 1:2 4:11  # EVKAE under the Diagnostic Supervisor (sim/obj_fast)
cp software/VAX_MINIMUM_DIAGS.dsk ds.dsk
BOOT=1 BOOTR5=90 NOTEST=1 DISK0=ds.dsk UNTIL="DS> " BUDGET=900000000 TTOLOG=ds.txt \
SESSION="ATTACH KA86 ABUS KA0 yes yes 0 0~|@DS> |ATTACH RH780 ABUS RH0 8 5~|@DS> |\
ATTACH RP07 RH0 DRA0~|@DS> |SET LOAD DRA0:[SYSMAINT]~|@DS> |SELECT KA0~|@DS> |\
LOAD EVKAE~|@DS> |START/TEST:1:2~|@End of run|@DS> " \
    sim/obj_fast/Vtb_top software/vmb.exe 1 ""      # the OSD's Boot: VMB, DIAGBOOT, the
                                 # supervisor from the RP07, EVKAE loaded from it (25 min)
                                 # (LOAD EVKAD~|@DS> |START~|@End of run: EVKAD, 75 min)
cp openvms-7.3-rp07.dsk vms.dsk
BOOT=1 BOOTR5=80 NOTEST=1 DISK0=vms.dsk UNTIL="SYSBOOT" BUDGET=9000000000 TTOLOG=vms.txt \
SESSION="@WBMINFO|!Cck_wbm|@job terminated|!Cck_startup|~|@Username:|SYSTEM~|\
@Password:|VAXMISTER~|@\$ " sim/obj_save/Vtb_top software/vmb.exe 1 ""
                                 # OpenVMS: %WBM after 280 million clocks (half an hour),
                                 # then hours of its startup procedure; checkpoints on the way
TERM7=1 NOTEST=1 DISK0=43bsd.dsk UNTIL="Changing root device" BUDGET=3000000000 \
SESSION="@# |df~|@# " sim/obj_fast/Vtb_top software/43bsd/boot43_single.bin 3 ""
                                 # 4.3BSD single user (TERM7: the OSD's Terminal 7 bits)
TERM7=1 NOTEST=1 UARTDZ=1 UARTBAUD=9600 UARTPAR=E DISK0=43bsd.dsk \
UNTIL="Changing root device" BUDGET=1500000000 UARTLOG=dz.txt \
SESSION="@# |cd /dev; sh MAKEDEV dz0~|@# |echo hello > /dev/tty00~|%hello|@# |\
cat < /dev/tty00~|!W80000000|#typed on the DZ11~^D|@typed on the DZ11|#^D|@# " \
    sim/obj_fast/Vtb_top software/43bsd/boot43_single.bin 3 ""
                                 # the DZ11's line 0 on the MiSTer UART (UARTDZ, the OSD's
                                 # UART = DZ11 line 0): out and in at 9600, 7 bits, even
                                 # parity (UARTPAR); cat's open waits for dzscan to see the
                                 # carrier, up to a second: hence the !W before typing
DEUNA=1 ETHLOG=1 TERM7=1 NOTEST=1 DISK0=43bsd.dsk UNTIL="Changing root device" \
BUDGET=3000000000 SESSION="@# |/etc/ifconfig de0 10.0.2.15 netmask 255.255.255.0 up~|@# |\
/etc/ping 10.0.2.2 56 3~|@# " sim/obj_fast/Vtb_top software/43bsd/boot43_single.bin 3 ""
                                 # the DEUNA (DEUNA: the OSD's DEUNA On): 4.3BSD's de0
                                 # pings the simulation's host 10.0.2.2, 3 of 3 (ETHLOG:
                                 # every frame)
BOOT=1 BOOTR5=80 NOTEST=1 DISK0=vms46.dsk UNTIL="VAX/VMS Version" BUDGET=3000000000 \
SESSION="@job terminated|!W100000000|~|@Username:|SYSTEM~|@Password:|VAXMISTER~|@\$ " \
    sim/obj_fast/Vtb_top software/vmb.exe 1 ""   # VAX/VMS V4.6: Return 2 s after STARTUP
IMAGE=software/evkab_ds.bin TRACE=1 tests/evkae/run_sim.sh 134:144   # EVKAB's string tests
IMAGE=software/evkac_ds.bin TRACE=1 QUICK=1 BUDGET=2000000000 \
    tests/evkae/run_sim.sh 1:98  # EVKAC, floating point (QUICK: about an hour)

sim/obj/Vtb_top software/hello.bin 0 "1000P~"        # load, autostart, then type
NOAUTO=1 SESSION="2000P~|2000PDEADBEEF~|2000P~" sim/obj/Vtb_top software/hello.bin 0 ""
NOTEST=1 START200=1 UNTIL="Hit any key" UNTIL2="done!" \
    sim/obj/Vtb_top software/evkaa.exe 1 "~"          # run the DEC diagnostic
FAULT=0x1234 BANNER=1 sim/obj/Vtb_top software/hello.bin 0 ""   # check the FAIL report
START200=1 BUDGET=70000000 UNTIL="Hit any key" SESSION="@done!|^C|@breakpoint|5~" \
    sim/obj/Vtb_top software/evkaa.exe 1 "~"          # EVKAA, then Ctrl+C at the end
RXTRACE=1 ...                                         # log every character the CPU receives

cd sim && python3 term_test.py 40     # terminal against pyte's VT100 (pip install pyte),
                                      # its reports (device attributes, cursor), and the
                                      # keyboard in the cursor key and keypad modes
```

Startup is modelled on what MiSTer Main really does: the module size arrives,
then the core is held in reset for 40 ms (`HPSRST=n` to change it, `NOHPSRST`
to skip it) before the power-on test may start; the time of day comes with
it (`RTC="YYYY-MM-DD HH:MM:SS"`, by default 2026-11-27 10:00:00 so that runs
repeat; `RTC=none` sends none and TODR starts at 0). `MEMFILL=0x...` or
`MEMFILL=rand` fills the SDRAM model before power-up, like a real module's
leftover contents. In key strings `~` is Enter, `^C` is Ctrl+C and `{` is the
cursor-up key; in `SESSION`, `@text` waits for text to appear (after the
text typed last began, and after the text the last `@` found), `!R` is an OSD
reset, `!Wn` waits n clocks, `!Lfile` loads another program over whatever is
running, as *Load Program* does (`!L+wfile` / `!L+rfile` first wait until the
CPU has a write / read cycle in flight, so that the load lands on one), and
`!Bn` / `!Sn` set *Load Address* and *Start Address* (n is the OSD option's
index: `!B0` is 1000, `!B1` 0; `!S1` is 200) for the loads after them,
`!Dfile@addr:n` writes n longwords of memory from addr (hex) into a file,
and, with `sim/obj_save/Vtb_top`, `!Cfile` writes a checkpoint: the whole
model, the bench's counters and console log, and copies of the mounted
image files (`file.d0`, `file.d1`). `RESTORE=file` starts from it instead
of powering up, with the images `DISK0` and `DISK1` name (the copies, if
the run wrote to its images after the checkpoint), and goes on with
`SESSION`; the program and key arguments are then not used. An operating
system's boot that takes an hour to simulate is then run once, and what
comes after it as often as needed.
`CONSOLE=halt` (or `boot`, `rb`, `rh`: its restart switch) with a bootable
console pack in `DISK2` runs the 8600's own console, whose timers go ten times
as fast there; `UNTIL=IOA1` waits for its last line before the prompt, some
350 million clocks, and `!K1` / `!K0` in `SESSION` turn its terminal switch to
Local/Disable and back. `!Mnfile` puts another image in a drive, as the OSD
does with the machine running: n is 0 or 1 for the RP07s, 2 for the console's
RL02, 3 or 4 for the tapes, 5 to 8 for the UDA50's disks, and without a file
the drive is empty.
`PRELOAD=file@hexaddr` puts a file into memory after the memory test, as if an
earlier program had left it there. `TTOLOG=file` writes everything the CPU
sent to the console line into a file. `MEMDUMP=addr:count,...` prints memory
longwords at the end. `DISK0` and `DISK1` mount images on the two RP07s, as
the OSD does: an image file (`:ro` for read only) or `pattern`, a generated
disk whose sectors are filled with a known pattern (`sim/hpsdisk.h`; the CPU
bench `sim/obj_cpu/Vtb_cpu` takes the same variables, and the tests ask for
them with `;@ disk0=`); `SDLAT` is the HPS's latency per block in clocks,
`SDTRACE=1` prints every block request. The benches divide the disks'
mechanical times by 16 (`TSCALE`), not their data rate. A load over a running program, which
must start the new one cleanly (`Memory management works.`):

```
NOTEST=1 UNTIL="VAX floating point test" TTOLOG=ld.txt \
SESSION="!W3000000|!L+wsoftware/mmudiag.bin|@End of the diagnostic" \
sim/obj_fast/Vtb_top software/fptest.bin 0 ""
```

For finding where the core and a reference simulator part ways:

| Variable | Prints |
|---|---|
| `ITRACE=file` | PC, PSL and opcode of every instruction (from clock `ITRACE_FROM` on), one line each, to compare with another machine's instruction trace |
| `ITRACE_REGS=1` | R0-R14 on each `ITRACE` line as well |
| `EXCTRACE=1` | Every entry into the fault microcode and every halt |
| `INTTRACE=1` | Every interrupt or exception the CPU starts, and the SCB vector it ends up with |
| `PROFILE=1` | At the end, the clocks spent per opcode |
| `STATEPROF=1` | At the end, the clocks spent in each state of the CPU's state machine, how many times it was entered and the clocks each time |
| `DEUNA=1` | The DEUNA on (the OSD's *DEUNA*); behind its mailbox (`sim/hpsddr.h`) a host at 10.0.2.2 (`sim/ethpeer.h`) that answers ARP and ICMP echo requests. `ETHLOG=1` prints every frame, `ETHLOG=2` its bytes too, `DETRACE=1` the DEUNA's register references, port commands, interrupt bits and interrupts, `DETRACE=2` its DMA too |
| `DUA0=image` to `DUA3` | The UDA50's disks, as `DISK0`; `NOUDA=1` takes the UDA50 away, `UDAMECH=1` has the disks take their time. `UDATRACE=1` prints its registers' references and its interrupts, `UDATRACE=a,b`, with the two addresses that `tools/mkudafw.py -s accept` and `-s sent` give, every packet too, `SDTRACE=1` the blocks |
| `DZTRACE=1` | The DZ11's register references, but for the ones every character makes (CSR, RBUF, TBUF); `DZTRACE=2` those too |
| `DDRSHM=file` | The two mailboxes in a file, for the real programs on the same PC: with `decvax_net -m file` the simulated VAX is on its network (`NETLATE=never`: nobody at the other end; `DENET=n`: the OSD's *DEUNA Network*), with `decvax_tty -m file -a 127.0.0.1` it has terminals at `telnet localhost 8600` (`-r 100000`: a hundred of the PC's seconds are one or two of the simulation's) |

`tb.cpp` plays the part of `hps_io`: it downloads through the ioctl port, sends
PS/2 events, serves the disk images block by block, decodes both the internal
console line and the MiSTer UART, counts cache hits and instructions, and
writes one video frame as `frame.ppm`.
`sim/sdram_model.v` models the inverted SDRAM clock, CAS latency 2, bursts of
2 on reads and writes, and **when read data is really valid**: the word is
presented only around the `clk` falling edge, and a register sampling on the
rising edge gets garbage, as it would on the board. It complains about an
unopened row, a refresh with a bank open, bus contention or a missed refresh
interval. `make -C sim skew` builds two more models whose read data comes one
SDRAM clock early or late; the calibration must pick phase 0 and phase 2 on
them.

## Regenerating generated files

- Microcode ROMs: in `rtl/`, `rm -f uc-*.hex && awk -f mkucode.awk` (the
  source is `rtl/ucode.def`).
- Generated tests: `python3 tests/mmu/gen/mk_t35.py > tests/mmu/t35_dec.s`
  and the like (each script's header says which); `python3
  tests/mmu/gen/mk_fp.py` writes the floating point ones, t42-t45 (it runs
  the reference simulator to size their logs).
- `software/fptest.bin`: `python3 tests/fp/mkfptest.py` (see *Testing the
  floating point instructions with your own random cases*).
- `software/fuzztest.bin`: `python3 tests/fuzz/mkfuzztest.py` (see *Random
  programs against the reference simulator*).
- Font ROM: `python3 tools/mkfont.py spleen-8x16.bdf rtl/mister/vt_font.hex`.
- The firmware of the 8600's console module: `python3 tools/mkcslfw.py`
  assembles `rtl/mister/cslfw.s` (with `tools/pasm.py`) into `cslfw_lo.hex`,
  `cslfw_hi.hex` and `cslmarks.hex`.
- The UDA50's firmware, with the terminal's: `python3 tools/mkudafw.py`
  assembles `rtl/mister/udafw.s` and `vtfw.s` into `udafw_lo.hex` and
  `udafw_hi.hex` (`-l file` writes a listing).
- Self-test text: `python3 tools/mkmsg.py rtl/mister/vax_msg.v`.
- r-vax source fixes: `python3 tools/patch_rvax.py` (idempotent) - four
  incomplete sensitivity lists, the `rtl/` path and `ramstyle` of the microcode
  ROMs, `ramstyle = "logic"` on the register files, a `halted` output port, the
  interval clock's divide-by-51, and
  two stray `$fdisplay` calls.

## Credits and licenses

- r-vax VAX CPU: (c) 2021 Anders Magnusson, BSD 2-Clause (`LICENSE`).
- Akio Itoh (itoh5588) ported the core to the Digilent Arty S7-50 (his
  branch `arty-s7` boots 4.3BSD and VAX/VMS V4.6) and sent back the fixes
  of REMQUE and of the interrupt level, with `tests/mmu/t69`, `t70`, and
  the tests `t71`-`t82` taken from his branch; the DW780's fix for a
  vector read during a DMA burst is his, the DZ11,
  `rtl/mister/vax_dz11.v`, starts from his `arty_dz11.v`, and the DEUNA,
  `rtl/mister/vax_deuna.v`, is his `arty_deuna.v` with a frame port in
  place of his W5500 (the mailbox behind it is laid out as in
  Main_MiSTer's workstation cores, for their networks); his VAX/VMS V4.6
  installation, `tools/vms/mkvms46.py` and `tools/vms/stabackit.py`, is
  here as he wrote it, and `tools/bsd43/mkimage.py` follows his way through
  the 4.3BSD installation; BSD 2-Clause.
- 4.3BSD is the University of California's (the Computer Systems Research
  Group, Berkeley), with AT&T's parts under Caldera's licence for ancient
  UNIX; The Unix Heritage Society keeps its distribution. None of it is in
  this repository: `tools/bsd43` makes a disk from your copy, and
  `.gitignore` keeps `software/43bsd/` out.
- MiSTer framework (`sys/`) and `dec_vax.sv`: from Template_MiSTer, GPL v2 or later.
- Terminal font: Spleen 8x16 (c) Frederic Cambus, BSD 2-Clause
  (`rtl/mister/LICENSE.spleen`).
- MiSTer glue and the memory management (`rtl/mister/`, `rtl/mmu.v`, the
  port's changes to r-vax, `tools/`, `sim/`, `software/`, `tests/`, `docs/MMU.md`):
  BSD 2-Clause.
- The DEC manuals the design follows (listed in [docs/MMU.md](docs/MMU.md))
  are DEC's documents, not covered by this license; `.gitignore` keeps the
  PDFs in `docs/` out of the repository.
- `software/evkaa.exe` and the disk images in `software/` (`*.dsk`), if you
  copy them here, are DEC diagnostics, and the `software/*_ds.bin` images
  that `tests/evkae/mkdsimage.py` makes from a disk contain them, as do the
  folders `tools/vaxdisk.py` extracts the disks into; they are not covered
  by this repository's license, and `.gitignore` keeps them out of it.
