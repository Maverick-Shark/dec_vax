# The I/O side of the MiSTer VAX 8600

This note describes how the core reaches everything that is not the CPU:
the MBox's physical address map, the SBI adapter (SBIA 0) and its registers,
what happens to a reference nothing can answer (the 8600's machine check),
how adapter interrupts reach the EBox, how the SBI's DMA reaches memory,
the RH780 Massbus adapter with its two RP07 disks, whose contents are disk
images on the SD card, a second one with a TM78 and two TU78 tape drives,
whose tapes are images too, and the DW780 Unibus adapter. It is milestone 8 of
[ROADMAP.md](../ROADMAP.md).

The rule is the project's: whatever software can observe behaves like a
**VAX 8600**, as DEC's documents define it. Where the reference simulator
models the 8600 differently (it gives the SBIA the 11/780's register
layout, lets writes to non-existent addresses complete and marks every
machine check "process abort"), the core follows DEC, and the tests say so.

Status: milestones 8.1 to 8.4 are done and checked in simulation (tests
t47 to t59, the whole regression, the board suite and EVKAE):

- 8.1: the PAMM, SBIA 0's registers, CPU transactions to the SBI with their
  timeouts and errors, the machine check frame, the interrupt logic;
- 8.2: byte masks on every physical reference, the MBox's DMA port and its
  arbitration with the CPU, the SBIA's DMA side (receiver, transaction
  buffers and their error registers, quadclear, the memory interlock);
- 8.3: the RH780 at TR 8 and two RP07 drives (units 0 and 1) on its
  Massbus, their disks served by the HPS from image files;
- 8.4: the DW780 at TR 3: its registers, software references to the
  Unibus, the map, the direct and buffered data paths, Unibus interrupts,
  the adapter's initialization and the Unibus power fail sequence. (Its
  devices, a DZ11, a DEUNA and a UDA50, came later);
- later: the RH780's maintenance mode (EVCAA), the console's block storage,
  and a second RH780 at TR 9 with a TM78 tape formatter and two TU78s.

## Sources

| Document | Used for |
|---|---|
| *VAX 8600/8650 SBIA Technical Description*, EK-DB86X-TD-002 (1986), chapters 1-3 | The SBIA's registers bit by bit (3.14), CPU transactions to SBI nexus and to its own registers, timeouts and error confirmation (3.2-3.5), interrupt summary read and vector generation (3.6, figure 3-16), quadclear (3.7), DMA: the receiver, transaction buffer selection, DMA writes and reads, DONE and ERROR from the MBox (3.10-3.12), the DMA command/address and ID registers (3.14.5, 3.14.6); error detection and the SBI protocol checks (1.6, 2.2.5), the fault/status and maintenance registers and loopback (3.14.4, 3.14.10, 3.14.12, tables 3-19, 3-25, 3-27) |
| same, appendix A | ABus commands and length/status codes (ERRSUM<31:26>), the console's control of the adapters |
| *VAX 8600/8650 System Fault Isolation Manual*, EK-8600S-MM-004 | M-03 (non-existent memory, and DMA references the PAMM does not give to an array), M-04 (CP I/O buffer error): what the MBox and the error handling microcode do and what the frame shows; appendix K, every longword of the machine check frame and EHSR, MSTAT2 (ABus bad data); appendix A, the EHM flow (double errors) |
| *DEC STD 032*, EL-00032-00 (1990), appendix B | The 8600's physical address space (figure B-20), SCB (table B-23), machine check frame layout (table B-26), halt codes (table B-24), IPRs (table B-25) |
| *RH780 Technical Description*, EK-RH780-TD-001 (1979) | 2.8.6: the SBI interrupt protocol as a nexus sees it (requests are levels, cleared by software); chapter 2: the Massbus signals; chapter 3: the MBA's registers bit by bit, interrupt conditions, how transfers end, drive register addresses; chapter 4: address and function validation, MBA BUSY and the confirmations, the data paths (silo, byte masks, VAR, byte counters), the control path (DEM, TRA, NED), the end of a transfer; SBI faults: 2.8.5.5, 3.6.1 (CSR<31:26>), 4.2.9.1, 4.2.10 |
| *VAX Maintenance Handbook, VAX-11/780*, EK-VAXV2-HB-002 (1983) | MBA and UBA register summaries; the backpanel jumpers: TR 8 and BR5 for the first RH780, TR 3 and BR4 for the first DW780 |
| *DW780 Unibus Adapter Technical Description*, EK-DW780-TD-001 (1978) | Chapter 2: the Unibus and its cycles (2.3), the adapter's address space and references to the Unibus (2.5, table 2-7), the map and the data paths (2.6, table 2-9), interrupts (2.7), initialization and the power fail sequences (2.8), the registers bit by bit (2.9); chapter 3: the microsequencer's DMA routines (3.3), the function decoder and the in-progress flags (3.4.7, tables 3-11 to 3-13, figure 3-35), the timeouts (3.5); appendix A, longword access mode; SBI faults: 2.2.6.5, 2.9.1 (CNFGR<31:26>), 2.10.8, 3.4.11 |
| *VAX Hardware Handbook*, Volume 1 (1986) | The 8600's Unibus subsystem: the DW780 on SBIA 0 |
| *RP04/RP05/RP06 Device Control Logic Maintenance Manual*, EK-RP056-MM-01 (1975) | The Massbus drive registers bit by bit (2.4.1.3), the commands and what DRY, PIP and ATA do for each (2.3, table 2-1), the sector format and the header words (2.4.4, 3.6, 3.9), seeks, implied and mid-transfer seeks (3.4), error classes (3.12) |
| *RP07 Service Manual*, ER-ORP07-SV (1980), *RP07 User Guide*, ER-ORP07-UG (1980) and *RP07 Pathfinder*, ER-ORP07-TM (1981) | The RP07: 630 cylinders, 32 tracks, 50 sectors of 512 bytes, 3633 rpm, seek times (table 1-2); serial number, interleave and dual port options (2.5.2); its drive registers as the microdiagnostics test them |
| *TM78 Magnetic Tape Formatter User's Guide*, EK-0TM78-UG, *TU78 Pocket Service Guide*, EK-0TU78-PS, and *TU78 Magnetic Tape Transport User's Guide*, EK-0TU78-UG (1981) | The TM78's registers (figure 2-9), its commands and where each leaves the tape (table 2-1 and its notes), the interrupt codes and failure codes (tables 2-2, 2-5, 2-8, 2-9; the service guide's table 2-4 and its register figures A-2 to A-9), extended sense (appendix A; the service guide's appendix B); 125 and 440 inches a second, 1600 and 6250 bits per inch |
| DEC's magtape reliability diagnostic, EVMAA, and its TU78 driver, EVQTF | The bits of every register, by the names EVMAA prints them with; what a driver of DEC's expects of them |
| 4.3BSD's TU78 driver (`vaxmba/mt.c`, `mtreg.h`) | The failure codes' meanings one by one; the counts left after a tape mark |
| *DZ11 User's Guide*, EK-DZ110-UG-002 (1979), and *DZ11 Asynchronous Multiplexer Technical Manual*, EK-DZ110-TM-002 (1978) | The DZ11's registers bit by bit, what CLR and INIT clear, the master clear's 15 us, the silo (64 characters, the alarm at 16, RDONE for each character at its output, overrun), the line parameters and speeds, the transmitter scanner (TRDY, TLINE, a new line 1.9 us after at the soonest), maintenance mode, the interrupts (BR5, vectors 300 and 304), the byte and word rules for each register |
| *Storage System UNIBUS Port Description*, AA-L621A-TK, *Mass Storage Control Protocol* (AA-L619A-TK, 1982, and version 2.4.0, 1992), *Storage System Diagnostics and Utilities Protocol*, AA-L620A-TK; *UDA50 User Guide*, EK-UDA50-UG, *Service Manual*, EK-UDA50-SV, *Maintenance Guide*, AA-M185B-TC | The UDA50: its port, what it does with each command, and the numbers that are its own (*The UDA50*) |
| DEC's TOPS-20 RP07 support (`rp07.mac`) | What the RP07 changes in the Massbus registers: drive type 042, DA's sector field <6:0> and track field <13:8>, the look-ahead sector count <12:6>, no offset magnitude in OF; MR's diagnostic mode <15>, routine number <14:8> and parameter <7:0>; ER2's error code <7:0> |
| DEC's RP07 basic device diagnostic for the KL10, DFRPN (its help file, AH-T102C-DD) | Diagnostic mode cleared by INIT and drive clear (test 12); the three maintenance cylinders past the last, reached in diagnostic mode (3.23); the communication wrapback that every error code goes through (test 29) |

## Where it sits

```
cpu ── vcache ── mmu ── vax_io (MBox) ──┬── PAMM 00-07: vax_cache ── vax_sdram ── SDRAM
     (aligner)                          │       ^
                                        │       │ DMA (PAMM 00-07 only; CPU and DMA take turns)
                                        │       │
                                        ├── PAMM 18: vax_sbi (SBIA 0) ── SBI ──┬── TR 3 vax_uba (DW780) ── Unibus: vax_dz11 (DZ11),
                                        │                                      │      vax_deuna (DEUNA), vax_uda (UDA50, images)
                                        │                                      ├── TR 8 vax_mba (RH780)
                                        │                                      │    └── Massbus ── vax_rp07 units 0, 1
                                        │                                      │                   (images: hps_io)
                                        │                                      └── TR 9 vax_mba (RH780)
                                        │                                           └── Massbus ── vax_tm78 unit 0
                                        │                                                          (TU78 0, 1; images)
                                        └── anything else: non-existent memory (machine check)
```

`rtl/mister/vax_io.v` is the MBox's view of the physical address space;
`rtl/mister/vax_sbi.v` is SBIA 0. The CPU test bench (`sim/cpu_tb`) uses
the same two modules in front of its memory array, so the directed tests
see the same machine as the full system.

## Byte masks

Every physical reference carries a byte mask, from the aligner (`vcache`,
which turns an operand that crosses a longword into two references, each
with its own mask) through the MMU to the MBox: a write writes only the
bytes of its mask, in the cache line and in the SDRAM (its DQM lines), so
the MBox never has to read a longword to merge a byte into it. A write that
crosses a page is probed first, both halves, with reads, so that a
translation fault or a machine check on the second page leaves memory
untouched; one that stays in its page is written low half first. The CPU
gets its acknowledge after the last cycle.

On the ABus the mask becomes what the SBIA puts on the SBI: a write carries
its byte mask (SBI write masked), a read asks for the even word (mask
0011), the odd word (1100) or the longword (1111); ERRSUM<27:26> records
that length (01, 10, 11) of every CPU transaction.

## The physical address memory map

Every physical reference goes through the PAMM (Fault Isolation Manual,
M-03): a five-bit code for each megabyte of the 1 GB physical address
space, addressed by PA<29:20>.

| Code | Meaning |
|---|---|
| 00-07 | memory array in slot 0-7; the array gets PA<21:0> (4 MB arrays) |
| 18-1B | ABus adapter 0-3 (18 is SBIA 0) |
| 1F | non-existent memory |
| others | reserved; treated as non-existent |

Software reads and writes it with the IPRs PAMLOC (40 hex is PAMACC, 41
PAMLOC): MTPR PAMACC writes a code (<4:0>) into the entry of the megabyte
its own <29:20> names ("contains both the address of the location to be
loaded and the data to be stored", VAX Hardware Handbook, volume 1, figure
10-58), MTPR PAMLOC selects the megabyte to read (<29:20>), and MFPR PAMACC
reads `{PAMLOC<29:20>, code}`. DEC's EDKAX (test 7) writes PAMACC first and
only then sets PAMLOC to read the entry back; the core first wrote the
entry PAMLOC selected (`t94`). The console loads
it when it sizes the system; processor initialization does the same here:

| Physical addresses | Code |
|---|---|
| 0000 0000 - 01FF FFFF | 00-07: 32 MB as eight 4 MB arrays |
| 2000 0000 - 21FF FFFF | 18: SBIA 0 |
| everything else | 1F |

The PAMM is a real RAM (three copies of 1024 x 5 bits in M10K: one read
for every CPU reference, one for every DMA reference, one at PAMLOC for
MFPR), so software can remap memory or take a megabyte away, as the
8600's memory diagnostics do. Its lookup costs no time (see below). With
the console's map the array address is the physical address itself.

How the CPU port is wired matters for timing, since the reference from the
MMU to the cache and the cache's answer back are the core's critical path.
The MMU keeps a reference (strobe, address, write data, mask) on the port
until it is acknowledged, and takes its strobe away for at least a clock
before the next one. The MBox takes the reference into a latch, and reads
the PAMM in the same clock, so the latched reference has its code with it.
Everything behind the port - the decision between memory, SBIA 0 and
non-existent memory, the array address `{code<2:0>, PA<21:0>}`, the
adapter's address decoding, the cache's comparisons - starts at those
registers, not at the end of the CPU's and the MMU's logic; the IPR writes
(MTPR PAMLOC and PAMACC here, the memory management registers in the MMU)
are taken through a register too. The latch costs no time: the cache reads
its RAMs with the address that is on its way into the latch (`m_pre`), so
the tag and the data of the line are there when the reference arrives, and
a hit is answered in the second clock, as it was without the latch. A
reference to another megabyte than the one before costs nothing either.

The answers (the cache's and the SBIA's acknowledge, read data and error)
come from registers and outlast the latched strobe by a clock. The latched
strobe qualifies them: a new reference has not reached the latch in its
first clock, so an answer cannot be taken for the next reference's, even
when that one follows after a single clock; and in the clock after the
MMU's strobe has gone, while the latch still holds it, nothing above takes
an answer, since the aligner gates every answer with the CPU's strobe.
(The MMU's strobe used to qualify them as well. A translation buffer
hit now goes on in the clock its strobe comes, so that strobe starts at the
TB's RAM, and the answers, which go straight up through the MMU and the
aligner to the CPU's state machine, would have had that path in front of
them.)

## SBIA 0

The adapter answers the ABus longword addresses PA<29:2> its PAMM code sends
it. 802 0000 - 802 FFFF (2008 0000 - 200B FFFF) is its own range: its
registers at 2008 0000 - 2008 004C, its vector registers at 2008 0090 -
2008 00B8; any other address in that range is an address error. Every other
address is a CPU transaction on the SBI (nexus registers at 2000 0000 +
2000 * TR, Unibus 0 at 2010 0000, SBI memory space below 2000 0000).

### Registers (EK-DB86X-TD-002, 3.14)

| Address | Register | What the core implements |
|---|---|---|
| 2008 0000 | CNF | <29:20> memory separator (megabytes reachable by DMA, read/write; the console sets 32), <7:4> adapter type 0001, <3:0> revision 0 |
| 2008 0004 | CSR | <31> master interrupt enable, <30> SBI cycles out (CPU access to the SBI), <29> SBI cycles in (DMA); <27:24> CPU TR select reads 0 |
| 2008 0008 | ERRSUM | <31:26> command and length of the last CPU transaction (read 0001, write mask 1101; even word 01, odd word 10, longword 11), <23> CPU buffer error lock, <20> address error, <19> error on command/address, <16> multiple CPU error; writing 1 to <23> clears <23,22:19,16>. <14:0>, the DMA transaction buffers' errors (C <14:12>, B <10:8>, A <6:4>, I <3:0>; the low bit of each group is "MBox detected error", I<3> the interlock timeout), written 1 to clear |
| 2008 000C | DCR | <19:16> force DMA buffer C, B, A, I busy (the receiver skips those buffers, and answers busy when none is left); <4> disable the SBI timeout, <2> loopback (see *SBI faults*), <0> short timeout (8 SBI cycles, reads as 0); <3> force quad data and <1> force state parity error kept and read back, without effect; <8> clear silo address, <7>, <6> read as 0 |
| 2008 0010 - 002C | DMA I/A/B/C command/address and ID | the command/address (<31:28> function, <27:0> SBI longword address) and the master's ID of the last command each buffer took; frozen while that buffer has an error in ERRSUM |
| 2008 0030 | SILO | reads 0 (no SBI cycles are recorded) |
| 2008 0034 | SBIER | <12> CP timeout, <11:10> its status (00 no response, 01 busy, 10 no read data after the acknowledge), <08> CPU SBI error confirmation; writing 1 to <12> clears all three. The 11/780 bits (CRD, RDS, IB...) do not exist on the 8600 |
| 2008 0038 | TOADR | <27:0> SBI longword address of the last CPU transaction |
| 2008 003C | FS | <31> parity fault, <30> write sequence, <29> unexpected read data, <27> multiple transmitter, <26> the SBIA was transmitting, <23> P1 (data) and <22> P0 (tag, ID, mask) parity error: the faulty cycle's, kept while SBI FAULT is asserted, cleared when it goes; <19> fault latch (write 1 to clear), <18> fault interrupt enable, <17> the SBI FAULT line, <16> fault silo lock (with the latch). See *SBI faults* |
| 2008 0040 | SC | <31> lock, <30> lock interrupt enable, <29> lock unconditional, <28:16> mode, command, tag, count; <15:0> maintenance TR, write only. The unconditional lock counts SBI cycles and locks at count F; the conditional modes never match |
| 2008 0044 | MAINT | <31:23>, <11>, <8>, <4:0> kept and read back. <31>, <30>, <29>, <28>, <11> and <8> force faults (see *SBI faults*), <27:23> is the maintenance ID they use; <04> (force SBI interrupt request) and <01> (force ISR data) work, see Interrupts; <03:02> (forced TR) and <00> (use the maintenance ID) have no effect |
| 2008 0048 | UNJAM | a write starts the unjam sequence (nothing to unjam here); reads 0 |
| 2008 004C | QCLR | quadclear: the longword written (function 1011 and a quadword address) goes on the SBI with two longwords of zeros; reads 0 |
| 2008 0090 - 009C | vectors, IPL 14-17 | interrupt summary read |
| 2008 00A4, 00AC, 00B0, 00B8 | vectors, IPL 19, 1B, 1C, 1E | 50, 58, 5C (SBI fault) or 60 (adapter error), 64 |

ERRSUM<31:26> and TOADR follow every CPU transaction, the one that reads
them included, until ERRSUM<23> locks them: reading ERRSUM with no error
gives 1C00 0000 (a longword read) and reading TOADR gives 0802 000E (its
own address). The SBI cycle is 200 ns (ten clocks at 50 MHz).

### CPU transactions and their errors

A transaction ends with ABUS CPU BUF DONE or, when it cannot complete,
ABUS CPU BUF ERR, which the MBox turns into a machine check (CP I/O buffer
error). The errors:

| Error | Cause | Recorded |
|---|---|---|
| address error | a register that does not exist, a write to a vector register, an SBI reference (or a BR4-BR7 vector read, which is an SBI cycle) with CSR<30> clear | ERRSUM<23,20,19>; with <23> already set, <16> |
| SBI timeout | no acknowledge within 512 SBI cycles, 102.4 us (8 with DCR<0>; never with DCR<4>) | SBIER<12>, <11:10>; ERRSUM<23> |
| error confirmation | the nexus answered ERR | SBIER<08>; ERRSUM<23> |

ERRSUM<23> also locks ERRSUM<31:26>, SBIER<12:10,08> and TOADR, so they
describe the first error until software clears them. Reads and writes fail
alike: on the 8600 a write to a nexus that is not there is a machine check,
not an interrupt.

A read whose data comes back marked bad (below: a CPU reference to SBI
memory space that the MBox aborts) completes on the SBI but reaches the
MBox as ABus bad data: a machine check with MSTAT2<14>.

The CPU's read of a modify operand (read with write intent) is the ABus's
read modify (EK-DB86X-TD-002 table A-1): to nexus space the adapter sends
it as an interlock read masked, and the operand's write that follows, to
the same longword, as an interlock write masked (the write mask unlock;
table 3-3); to SBI memory space a read modify is a read masked. ERRSUM's
command field records them (0100, 1110). So a processor's byte or word
modify of a Unibus register - BISW2, BICB2, INCW, ADAWI on a device CSR -
is a DATIP followed by a DATO or DATOB on the Unibus, as the VAX
architecture requires (EY-3459E-DP chapter 7: "processors must ensure that
all instructions making byte- or word-sized modifying references ... use
the DATIP - DATO(B) functions" for Unibus addresses). Nexus that do not
implement the interlock take the interlocked functions as plain reads and
writes.

## DMA

### The receiver (EK-DB86X-TD-002 3.10-3.12)

SBIA 0's DMA side answers a command on the SBI when:

- CSR<29> (SBI cycles in) is set,
- the address is in SBI memory space (SBI address bit 27 clear),
- it is below the memory separator, CNF<29:20> megabytes;

otherwise nothing answers it (the master sees no response, and times out).
The command goes into a transaction buffer: I for the interlocked commands,
A, B and C in turn for the others, skipping those DCR<19:16> forces busy;
with none free the adapter answers busy. The buffer's command/address and
ID registers record the command, unless an error in ERRSUM has frozen them.

The adapter hands the MBox one longword at a time on the MBox's DMA port:
read masked and write masked are one longword, extended read and extended
write masked a quadword (the second longword with its own mask). Interlock
read masked takes the memory interlock, which interlock write masked
releases; another interlock read meanwhile is answered busy, and an
interlock read with no write within 512 SBI cycles sets ERRSUM<03>
(interlock timeout) and lets the interlock go.

### The MBox's DMA port

The MBox looks every DMA reference up in the PAMM (its third copy) and
sends it to memory only when the code is a memory array (Fault Isolation
Manual M-03, "DMA requests which result in a PAMM code of 1X"); any other
code aborts it. The adapter then sets the buffer's "MBox detected error" in
ERRSUM (I <00>, A <04>, B <08>, C <12>), which freezes that buffer's
registers and requests the adapter error interrupt (IPL 1C, SCB 60); read
data goes back to the master marked bad, a write is over as far as the
master is concerned.

DMA goes through the cache like the CPU's references, so both always see
the same memory (the cache writes through). The memory port changes hands
only between references; when the CPU and DMA both want it they take
turns, so neither waits for more than one reference of the other. The turn
passes in any clock with no strobe on the port: the cache holds its
acknowledge for the clock after the strobe goes, and the CPU can start its
next reference right after that one clock, so waiting for the acknowledge
to drop as well (as the port did) let a CPU that kept the port busy - its
own references and the instruction prefetch back to back - starve DMA:
an RP07 transfer ended in data late, and VMS put the system disk through
mount verification again and again. (The 8600's MBox serves an I/O port
beside three fixed-priority CPU ports, the I-buffer's prefetch the lowest
of those: *Digital Technical Journal* 1, 1985, "The VAX 8600 I Box". How
it orders the I/O port against them that article does not say; taking
turns keeps a disk's transfer from ever waiting more than a reference.)

### Quadclear and SBI memory space

A CPU write to QCLR (2008 004C) puts the longword written on the SBI as a
command/address (it must be 1011, extended write masked, and a quadword
address) followed by two longwords of zeros. The adapter's own receiver
takes it like any other DMA, so the quadword in memory is cleared; beyond
the memory separator, with CSR<29> clear or every buffer forced busy,
nobody takes it and the CPU's transaction times out (machine check).

A CPU reference to SBI memory space (a megabyte the PAMM gives to SBIA 0
below 2000 0000) goes the same way: the receiver takes it and hands it to
the MBox, which aborts it, since that megabyte is not memory. The buffer
records the MBox detected error and the adapter error interrupt follows; a
read comes back marked bad (a machine check, ABus bad data), a write
completes.

## The RH780 Massbus adapter (TR 8)

`rtl/mister/vax_mba.v` is the RH780 at TR 8, its interrupts on BR5 (the
first RH780's jumpers, EK-VAXV2-HB-002): IPL 15, SCB 100 + 40 + 4 * 8 = 160.
Its 8 KB of nexus space starts at 2001 0000.

### Address space and references (TD 4.2.6-4.2.8)

| Byte offset | SBI address <9:8> | What |
|---|---|---|
| 000-01C | 00 | the eight internal registers (<7:3> must be 0) |
| 400-7FC | 01 | drive registers: 400 + 80 * drive + 4 * register |
| 800-BFC | 10 | the 256 map registers |
| C00-FFC | 11 | nothing: no response |
| 1000-1FFC | (<10> set) | nothing: no response |

The adapter takes only longwords (mask 1111) with the read masked or write
masked function, interlocked or not; a word or byte reference gets an error
confirmation (on the 8600: SBIER<08>, a machine check), and an address it
does not decode no response (an SBI timeout, a machine check). While a drive
register access is on the Massbus (MBA BUSY, about 0.8 us) every other
command gets busy confirmations until it is over: writes are acknowledged at
once, reads when the drive's data is there.

### Registers (TD 3.6)

| Offset | Register | What the core implements |
|---|---|---|
| 00 | CSR | <23> adapter power down, <22> power up (write 1 to clear; never set: processor initialization is not a power-up), <7:0> adapter code 20; <31:26> the SBI fault bits (read only, see *SBI faults*) |
| 04 | CR | <3> maintenance mode (not while a transfer runs: program error; see *Maintenance mode*), <2> interrupt enable, <1> abort data transfer (writing it 1 starts the abort sequence; left set, it does not abort the next transfer), <0> INIT (reads 0: clears CSR status, CR<2:1>, SR, BCR, DR and the drive, register and CTOD latch of the last drive register access, aborts a transfer, Massbus INIT to every drive). Every bit is read/write (TD figure 3-2), so a write with INIT also writes <3>: the 8600 Diagnostic Supervisor checks the adapter with CR = C (maintenance mode, IE) and leaves maintenance mode with CR = 1 |
| 08 | SR | <31> DT busy, <30> no response confirmation, <19> program error, <18> non-existent drive, <17> Massbus control parity error, <16> attention, <13> DT complete, <12> DT aborted, <11> data late, <10>/<09> write check upper/lower byte, <08> missed transfer, <07> Massbus exception, <06> Massbus data parity error, <05> map parity error, <04> invalid map, <02> read data substitute, <01> interface sequence timeout; written 1 to clear (<31> read only), but for <16>: it is the Massbus ATTN line itself, the drives' ATA bits, and goes when they are cleared (table 3-6 gives it no other way to clear; NetBSD's interrupt routine, like 4.3BSD's, writes SR back before it clears AS, and a bit that stayed set would interrupt again with no transfer queued). A new data transfer command clears the last transfer's status, <13:1> (DT GO "initializes the internal logic", TD 4.5.2: EVCAA test 16 reads SR 8000 0000 after a command that follows an aborted transfer it did not clear, and C000 0000 after one that ended in an interface sequence timeout: <30> stays). The parity errors come only from maintenance mode's inversion bits; CRD, error confirmation and read data timeout never happen here |
| 0C | VAR | <16:9> map pointer, <8:0> byte offset |
| 10 | BCR | <31:16> Massbus byte counter (read only), <15:0> SBI byte counter; a write loads the 2's complement of the byte count into both |
| 14 | DR | <31:21> written in maintenance mode only: <31>, <30>, <29> invert the Massbus data, control and map parity, <28> blocks commands to the SBI, <27:24> simulate SCLK, EBL, OCC and ATTN, <23> MDIB select; <20:8> FAIL, RUN (the adapter's, shown even in maintenance mode), WCLK, EXC, CTOD, DS and RS of the last drive register access (cleared by INIT); <7:0> a byte of the Massbus data input buffer (<23> selects the upper one) |
| 18 | SMR | the map register VAR<16:9> selects |
| 1C | CAR | the command/address of the next DMA command (function 1000 extended read or 1011 extended write masked, the SBI address) |
| 800-BFC | MAP | <31> valid, <20:0> page frame number |

VAR, BCR and the map registers cannot be written while a transfer runs (the
write is ignored, program error). A drive register read returns the drive's
16 bits with SR<31:16> above them; a write writes the low 16 bits. A drive
that does not answer (TRA) within 1.5 us sets NED, and a read gets 0; the
attention summary register is answered by every drive at once and never sets
NED.

### Data transfers

Writing a data transfer function with GO to a drive's control register (CS1
<5:3> 101 write check, 110 write, 111 read; <2:1> 11 reverse; TD table 4-3)
sets DT BUSY and sends the command to the drive, unless a transfer is
already running (program error, the command is not sent). The data goes
through the silo between the Massbus (16-bit words, the low byte first in
memory) and the SBI, where the adapter is a master: extended read (a
quadword, mask 1111) for writes and write checks, extended write masked for
reads, the bytes a quadword gets in its two masks, so a transfer may start
and end on any byte. VAR<16:9> picks the map register of each page; a map
register not valid when its page is reached is INVMAP. VAR<2:0> follows the
bytes and VAR<16:3> advances after every memory reference: a transfer that
does not end on a quadword boundary leaves VAR eight bytes past its last
byte (TD 3.6.4, note). In reverse (tape) VAR counts down, and a quadword goes
to memory when its byte 0 is filled (TD 4.4.1).

The data path (TD 4.4): for a write or a write check, memory -> the data
input buffer (a quadword, fetched whenever it is empty) -> the silo (16
bytes) -> the data output buffer (8 bytes) -> the Massbus, a word at a
time. The SBI byte counter counts the bytes into the silo, so it runs 24
bytes ahead of the Massbus (EVCAA test 13 checks exactly that). For a read,
the Massbus -> the data input buffer (MDIB, a word) -> the silo -> the data
output buffer, the quadword for memory; an SCLK while the MDIB is still
full is an overrun (data late).

The SBI byte counter counts the bytes to or from memory, the Massbus byte
counter two for every word on the Massbus; when that one goes through 0 the
adapter negates RUN, the drive finishes its sector (a write completed with
zeros, a read's extra words dropped) and ends with EBL. The normal end (TD
4.5.4): RUN negated, EBL, the SBI byte counter at 0 and, for a read, the last
memory write done: DT COMP, DT BUSY cleared. A write check compares each
word the drive reads with memory: a difference in the low byte is WCK LWR,
in the high byte WCK UP.

An error that aborts (data late, write check, Massbus exception, data or
map parity, invalid map, read data substitute, interface sequence timeout)
or CR<1> negates RUN and sends EXC to the drive, which stops at once; the
adapter sees its own EXC on the Massbus too, so SR<7> (Massbus exception)
comes with every abort (EVCAA tests 9 and 11 expect it); the transfer ends
at the drive's EBL with DT ABORTED and DT COMP. A read aborted for a Massbus
exception or a data parity error first empties its silo into memory, the
bad word included (TD 4.4.1; EVCAA test 15). No OCC or SCLK from the drive
within 50 us
of DT BUSY (the drive was not there, or rejected the command) is a missed
transfer: MXF, DT ABORTED, DT COMP. An SBI memory reference nothing takes
(beyond the memory separator) is retried, NRCONF, until the interface
sequence timeout (512 SBI cycles); one the MBox aborts (a page that is not
memory) comes back as read data substitute.

### Interrupts (TD 3.4)

With CR<2> set the adapter requests BR5 for DT COMP, DT ABORTED, attention,
program error, NED, control parity error, missed transfer (or adapter power
up/down), but never
while a transfer runs: attention from another drive's seek waits for the end
of the transfer. The request is a level, until software clears the SR bits.

### Maintenance mode (TD tables 3-5 and 3-7, 4.5.2, table 4-4)

CR<3> asserts FAIL and blocks DEM and RUN, so the drives detach: a drive
register access completes on the adapter's 1.5 us timeout without NED, and
a read returns the adapter's own control lines, the data last written
(with DR<30> their parity is inverted: control parity error, SR<17>).
DR<27:24> are then the drives' SCLK, EBL, OCC and ATTN lines: writing
DR<27> or DR<26> from 0 to 1 is one SCLK or one EBL, DR<25> is OCC (a
transfer's missed transfer timer stops on it), DR<24> is ATTN (SR<16>),
and WCLK (DR<18>) echoes SCLK (TD 2.2.6). The data lines carry the last
word the adapter sent: on each SCLK of a write the MDIB (DR<7:0>) takes the
word sent, and a read or a write check receives that last word (with
DR<31> set its parity is wrong: a read's data parity error). A map register
written while DR<29> is set fails its parity check when a transfer comes to
it (map parity error, SR<5>). DR<28> keeps the data paths from sending any
command to memory, so a write runs dry (data late) and a read overruns.
DEC's RH780 diagnostic EVCAA exercises all of this; `tests/mmu/t99_mbamm.s`
checks the main points.

### Processor initialization

The adapter as INIT leaves it: IE clear, SR and BCR 0, no power-up interrupt
pending; VAR 0; the map registers keep what was written (0 after power-up).
The drives are initialized too (errors and ATA cleared, the heads at
cylinder 0, VV clear), but a mounted image stays mounted.

## The RP07 drives

`rtl/mister/vax_rp07.v`, units 0 and 1 on the Massbus (units 2-7 are not
there: NED). An RP07 is 630 cylinders of 32 tracks of 50 sectors of 512
bytes (16-bit format), 1 008 000 sectors, 516 096 000 bytes. Each drive's
disk is an image on the SD card, mounted in the OSD (*RP07 Unit 0*, *RP07
Unit 1*): the sectors in order, LBA = (cylinder * 32 + track) * 50 + sector,
512 bytes each, the low byte of each word first (the reference simulator's
RP07 images are the same). An image shorter than a full RP07 reads as zeros
beyond its end, and those sectors are not written; a read-only image is
write-locked (DS<WRL>, WLE on a write).

### Registers (EK-RP056-MM-01 2.4.1.3, with the RP07's fields)

| Reg (octal) | Register | Bits |
|---|---|---|
| 00 | CS1 | <11> DVA (a single port drive: always), <5:1> function, <0> GO (set while a command runs) |
| 01 | DS | <15> ATA, <14> ERR, <13> PIP, <12> MOL (an image is mounted), <11> WRL, <10> LST, <9> PGM 0, <8> DPR 1, <7> DRY, <6> VV, <2> ILV 0, <1> EW 0, <0> OM |
| 02 | ER1 | DCK UNS OPI DTE WLE IAE AOE HCRC HCE ECH WCF FER PAR RMR ILR ILF (<15>-<0>); UNS, WLE, IAE, AOE, FER, RMR, ILR, ILF can happen |
| 03 | MR | maintenance, read/write: <15> diagnostic mode (cleared by INIT and drive clear), <14:8> microdiagnostic routine, <7:0> its parameter |
| 04 | AS | attention summary: every drive answers with its ATA on the bit of its unit; writing 1 there clears it |
| 05 | DA | <13:8> track, <6:0> sector; the other bits are kept as written (EVRHA test 4 floats a 1 and a 0 through all sixteen) |
| 06 | DT | 020042: moving head, drive type 042 |
| 07 | LA | <12:6> the sector under the heads |
| 10 | SN | serial number, BCD: 1001 for unit 0, 1002 for unit 1 |
| 11 | OF | <15> command modifier, <14> move track descriptor, <12> FMT (16-bit format), <11> ECI, <10> HCI; the other bits are kept as written (EVRHA test 7) |
| 12 | DC | <9:0> desired cylinder: 0-629, and in diagnostic mode the maintenance cylinders 630-632 |
| 13 | CC | <9:0> current cylinder |
| 14 | ER2 | <15:8> drive errors, never set by the drive; <7:0> the error code of the last microdiagnostic routine, which is not a composite error |
| 15 | ER3 | drive errors: read/write, never set by the drive |
| 16, 17 | EC1, EC2 | ECC position and pattern: 0 |
| 20-37 | | no such register: ILR |

Read-only registers ignore writes without an error. While a command runs
only MR and AS can be written: anything else is RMR (and ignored). A drive
with ERR set ignores every command but drive clear (RH780 TD 3.3), so a data
transfer to it becomes a missed transfer in the adapter. Writing CS1 without
an error clears ATA. An error sets ATA at once, or at the end of a data
transfer, and writing a register while the error is there sets it again
(EK-RP056-MM-01 3.3.1: EVRHA test 27 clears AS and then writes CS1), unless
that write is the one that clears the error: NetBSD's interrupt routine
clears AS and then writes ER1 with 0, and has no transfer queued for an
attention that came from there (the manual says only that the register "is
about to be written"). Positioning commands set ATA when they are over; so
does the drive coming on or off line (an image mounted or removed).

### Commands

| Code (octal, with GO) | Command | What it does here |
|---|---|---|
| 01 | no-op | nothing |
| 05 | seek | to DC; PIP, ATA when there (at once if the heads are there); IAE for an address out of range |
| 07 | recalibrate | to cylinder 0, PIP, ATA |
| 11, 13 | drive clear, release | ER1-ER3, ATA, MR<15> cleared; VV set if the drive is on line (the RP07's media are fixed: DEC's EVRHA clears a drive whose VV is clear and wants it set) |
| 15, 17 | offset, return to centerline | OM set or cleared, 5 ms, PIP, ATA |
| 21 | read-in preset | VV; DA, DC 0; OF<12:10> cleared |
| 23 | pack acknowledge | VV (EVRHA's decode calls it a no-op on the RP07) |
| 31 | search | seek if needed, then ATA when the DA sector comes under the heads |
| 35 | microdiagnostic | the drive's microprocessor runs routine MR<14:8> with parameter MR<7:0>: GO for 1 ms, then the routine's error code in ER2<7:0> and ATA |
| 51, 53 | write check data, header and data | the drive reads, the adapter compares |
| 61, 63 | write data, header and data | (63 is "format track" in EVRHA's decode: the model moves four header words, as the RP04/05/06 do) |
| 71, 73 | read data, header and data | |

Anything else is ILF, as the RP07's function codes go (DEC's EVRHA decodes
CS1 with a table of them): unload (03) among them, the RP07's disks being
fixed. The RP07's track descriptor commands, write (65) and read (75), are
not modelled and are ILF here: the image holds data only, no track
descriptors and no headers, so EVRHA's data tests 28 and 30, which read
track descriptors and format a track of the maintenance cylinder with the
command modifier (OF<15>), report errors. Positioning or transferring with
no image is UNS.

The microdiagnostics are the RP07's own routines (Service Manual 3.5,
table 3-5-1-A: those marked available to the host), which DEC's EVRHA (test
33, not run by default) and DFRPN call through MR and command 35. The
modelled drive has no faults, so every routine reports error code 0, but for
the communication wrapback, routine 7E (hex), which hands its parameter back
as the error code: EVRHA test 25 and DFRPN test 29 send every code through
it, routine after routine with no drive clear between, which is why a code
in ER2<7:0> is not a composite error. Diagnostic mode (MR<15>) also opens
the three maintenance cylinders past the last one (DFRPN 3.23, EVRHA test
29); they are sectors 1 008 000 to 1 012 799 of the image, so an image of
the usual size reads them as zeros and does not keep what is written there.

A data transfer seeks first if DC is not CC (an implied seek: no PIP), waits
for its sector, then transfers sector after sector while the adapter keeps
RUN asserted, sampling RUN at each sector's end (EBL); the address advances
through the tracks and cylinders (a mid-transfer seek at the end of a
cylinder), and DA and DC are left at the sector after the last one. Past the
disk's last sector with RUN still asserted the transfer stops with AOE (EXC,
ATA at the end); LST says the last sector was done (until INIT). A header
command moves four header words before each sector's 256 data words: the
cylinder with the format bit <12>, the sector/track word and two key words
(0); written headers are not kept, the image holding only the data. With
OF<12> (FMT) and HCI clear, read data, write data and write check data stop
at once with FER, since no header written in 16-bit format verifies; the
header commands flag FER and go on. EXC from the adapter ends a transfer at
once, and a sector it was writing is not written.

### Timing

From the RP07's specifications (table 1-2): 3633 rpm, 330 us a sector, the
data at 2.16 MB/s within a sector (a word every 0.93 us), so 1.55 MB/s over
consecutive sectors; seeks 5 ms for one cylinder, 23 ms on average, 46 ms
full stroke (5 ms + 41 ms * (distance / 629)^0.75, in bands of 16
cylinders); offset and return to centerline 5 ms. The first sector of a
transfer, or of a search, waits for the platter to bring it. The drive is
ready as soon as an image is mounted (a real RP07 takes 82 s to spin up).
Each drive keeps two sectors of buffer: the next sector of a read is
fetched from the SD card while the current one goes out, and a written
sector goes back to the card while the next one comes in; when the card is
slower than the platter, a sector waits for its data. The simulation benches
divide the mechanical times (TSCALE 16), not the data rate.

## The tapes: a TM78 and two TU78s (TR 9)

The core has a second RH780, at TR 9 (registers at 2001 2000, IPL 15, SCB
164), the same module as the first. On its Massbus, unit 0, is a TM78
magnetic tape formatter with two TU78 transports, 0 and 1:
`rtl/mister/vax_tm78.v`. (An 8600's tape: DEC sold them with it, on a Massbus
of its own.) Their tapes are images on the SD card, mounted in the OSD
(*TU78 Unit 0*, *TU78 Unit 1*).

A TM78 is not like the other Massbus drives. It is a microprocessor (an 8085)
that shares a small memory with the host, the CAS, sixteen of whose words are
the Massbus registers. The host leaves a command there; the formatter does
it, with whatever retries it needs, and leaves an interrupt code that says
what came out and what to do next. There are no error bits and no drive
clear.

### Registers

| Reg (octal) | Register | Bits |
|---|---|---|
| 00 | CS | the data transfer command: <11> DVA, <5:1> function, <0> GO |
| 01 | ER | its status: <15:10> failure code, <8> DPR, <5:0> interrupt code |
| 02 | CA | <15> SER (suppress error repositioning), <14:12> format, <11:8> skip count, <7:2> record count, <1:0> the transport |
| 04 | AS | attention summary: the TM78's ATN on bit 0; writing 1 there clears it |
| 05 | BC | byte count of a record, 0 for 65536; after a long, short or unreadable record its real length |
| 06 | DT | 142101: not sector addressed, tape, on a single Massbus, TM78 |
| 07 | DS | a transport's status, from the last SENSE: RDY PRES ONL REW PE BOT EOT FPT AVAIL SHR MAINT DSE (<15>-<4>) |
| 10 | SN | its serial number, BCD, from the same SENSE: 2001 and 2002 |
| 13 | NER | a non-data command's status: <15:10> failure code, <9:8> the transport, <5:0> interrupt code |
| 14-17 | NCS | a non-data command for transport 0, 1, 2 or 3: <15:8> count (0 the same as 1), <5:1> function, <0> GO; afterwards the count is what was not done |
| 20 | IA | an address of the formatter's own memory |
| 21 | ID | <15> TM RDY, <14> TM CLR (write only), <12> ILR, <9> HLDA, <8> HOLD, <7:0> while it is held, the byte at IA: the revisions of its eight ROMs, 6 5 6 4 2 3 8 3, at the last byte but one of each 2 KB (03776, 07776...), and 0 anywhere else. VMS's driver, TFDRIVER, looks at them, and tells the operator `Microcode for device _MFA0: (TM78 controller) is not up to the current revision level` when they are lower than those |
| 03, 11, 12 | | maintenance registers: 0 |
| 22-37 | | no such register: ILR in ID |

A data transfer command ends as the adapter's transfer ends, with DT COMP;
any code but 01 (done) comes with the Massbus's EXC, so SR has MBEXC and DT
ABORTED too, and a record shorter than the byte count is one of those: what
it had is in memory. A non-data command ends with ATN, and NER belongs to it
until the host clears ATN: the next command's end waits for that. A Massbus
INIT or TM CLR gives up whatever is going on, and TM RDY comes back 10 ms
later (DEC does not say how long the TM78's initialization takes); a record
being written then is not on the tape.

### Commands and where they leave the tape

| Code (octal, with GO) | Command | |
|---|---|---|
| 03, 11 | no-op, sense | code 06; 01 with DS and SN, also for a transport that is not there (DS 0) or has no tape |
| 05 | unload | 01 at once; the transport is off line until the image is chosen again in the OSD or the machine is initialized |
| 07 | rewind | 01 if it is at its beginning; otherwise 07 (rewinding) at once and 01 when it is there |
| 13 | data security erase | the rest of the tape, to 10 feet after the end of tape marker, and rewind |
| 15, 17 | write tape mark, PE and GCR | count of them |
| 21, 23 | space record, forward and reverse | count records; a tape mark ends it (02), the tape behind it as it moves |
| 25, 27 | space file | to count tape marks, behind the last one |
| 31, 33 | space either | count records and tape marks |
| 35, 37 | erase gap | 3 inches, count times: here the end of what is recorded |
| 41, 43 | close file | two tape marks, the tape between them |
| 45 | space to logical end of tape | to two tape marks, the tape between them |
| 47 | space file, stop at the logical end of tape | as 25, but a tape mark right after another is 05 |
| 51, 57 | write check forward, reverse | the adapter compares |
| 61, 63 | write, PE and GCR | the density counts at the beginning of the tape only |
| 71, 77 | read forward, reverse | record after record while there is a record count (0: any number) and the adapter wants more |
| 73 | extended sense | 60 bytes: command, interrupt code and failure code of the last transfer that failed (1-3), the transport's status, port switch and serial number (49-54), the microprogram's notes (57-59); of the formatter's hardware registers only what is always there, like the power being good (30, 32, 33, 48): the rest is 0 |

Rewinds and security erases go on beside anything else; the rest is done in
turn, whatever the transport, since there is one data path. A transfer for a
transport whose last command is not over is TM fault A (30, failure code 02).
Nothing recorded from where the tape is: 15 (not capable, failure code 01) at
its beginning, 27 (bad tape) further on. Formats: 0, the VAX's (*normal*, the
first character of a word in its low byte), and 1, with the bytes the other
way round; the others are for machines with 36-bit words, and so is the skip
count, which is not used. The failures a model has no reason for never come:
errors to be retried (22 only when the adapter itself stops a transfer),
read opposite (23), faults of the TU78 or of the hardware.

DEC's repair diagnostic for the TM78, EVMAE, reads the formatter's memory and
microcode through IA and ID; there is no 8085 here for it to test.

### The image

The usual container of tapes, records one after the other: the length in 4
bytes, the lowest first; the data, and a byte more if the length is odd; the
length again. A length of 0 is a tape mark. FFFFFFFF ends what is recorded,
and so does the end of the file; FFFFFFFE is an erased gap, passed over;
80000000 plus the length a record that could not be read properly, which
gives its data with code 24 (unreadable). Whatever is written ends with
FFFFFFFF, and what a tape had behind it is lost, as on a real one.

MiSTer cannot make an image longer, so a tape to be written needs one with
room (`tools/tape.py new`). Where the tape is, in feet, follows from what has
passed under the heads: the end of tape marker (EOT, 04 instead of 01) comes
after 2360 feet, and on a shorter image that is being written also 256 KB
before its end; beyond that end a write fails with 26 (end of tape error),
a tape mark with 27. A write is on the SD card before its interrupt comes. An
image does not say which density it has: a tape just loaded counts as GCR. A
read-only file has no write ring (FPT, 10).

Mounting an image is putting a tape on: the transport comes on line at the
beginning of it (code 17, with ATN), whatever it was doing. After a power-up
or a processor initialization the tapes are on line at their beginning too.

### Timing

125 inches a second: a character every 1.28 us in GCR (781 KB/s), every 5 us
in PE (200 KB/s), gaps of 0.3 and 0.6 inches before each record or tape mark;
rewinding at 440 inches a second, 65 s for a full reel; an erase gap 24 ms.
Two sectors of buffer, as in the disks: when the SD card is slower than the
tape, the tape waits. TSCALE divides all of it but the data rate in the
simulation benches.

## The DW780 Unibus adapter (TR 3)

`rtl/mister/vax_uba.v` is the 8600's first DW780: TR 3, Unibus 0, its own
interrupts on BR4 (the first DW780's backpanel jumpers, EK-VAXV2-HB-002):
IPL 14, SCB 100 + 4 * 3 = 10C. Its registers are at 2000 6000, the
Unibus's 256 KB at 2010 0000 - 2013 FFFF. There are no Unibus devices in
the core yet; the CPU bench puts a test device on the Unibus
(`sim/cpu_tb/ubdev.v`) to exercise the adapter's device side.

### Address space (TD 2.5)

| SBI byte address | What |
|---|---|
| 2000 6000 - 2000 607C | the registers below |
| 2000 6800 - 2000 6FBC | the 496 map registers |
| 2000 6080 - 2000 67FC, 2000 6FC0 - 2000 7FFC | nothing: no response |
| 2010 0000 - 2013 FFFF | Unibus 0: UA<17:0> is the byte address's <17:0> (the SBI carries UA<17:2>, the mask UA<1:0>) |

The address and function decoder (TD 3.4.7.2) does not look at the mask:
a register read of any length returns the longword, a write writes it. A
write to FMER, FUBAR or a BRRVR gets an error confirmation, and so does an
extended function, which the adapter does not take (TD table 3-11).

### Registers (TD 2.9)

| Offset | Register | What the core implements |
|---|---|---|
| 000 | CNFGR | <18> Unibus INIT asserted, <17> Unibus power down, <16> Unibus initialization complete (write 1 to clear), <7:0> adapter code 28; <31:26> the SBI fault bits (read only, see *SBI faults*); adapter power down/up <23:22> are never set |
| 004 | CR | <30:26> map register disable (UA<17:13> below it is not the adapter's), <6> interrupt field switch (IFS), <5> BR interrupt enable (BRIE), <4> Unibus to SBI error interrupt enable, <3> SBI to Unibus error interrupt enable, <2> configuration interrupt enable, <1> Unibus power fail, <0> adapter init (reads 0) |
| 008 | SR | <10> RDTO, <9> RDS, <8> CRD, <7> CXTER, <6> CXTMO, <5> DPPE, <4> IVMR, <3> MRPF (the DMA error field), <2> lost error bit, <1> Unibus select timeout, <0> Unibus slave sync timeout (the SBI to Unibus field); write 1 to clear. <27:24>, BRRVR full, read 0: every BRRVR's read data gets its ACK |
| 00C | DCR | <31> spare, <30> disable interrupts (DINTR), <29> defeat map parity, <28> defeat data path parity, <27> microsequencer OK (read only), <23:0> CNFGR<23:0> (read only) |
| 010, 018 | FMER | <8:0> the map register of the failing DMA or purge (valid while the DMA field is locked) |
| 014, 01C | FUBAR | <15:0> UA<17:2> of the failing software transfer (valid while the SBI to Unibus field is locked) |
| 020-02C | BRSVR 0-3 | <15:0>, no effect |
| 030-03C | BRRVR 4-7 | <31> the adapter's own request on that level, <15:0> the vector of the device interrupting on it |
| 040-07C | DPR 0-15 | <31> buffer not empty (write 1: purge), <30> buffer transfer error (write 1 to clear), <29> data path function (1: DMA write), <23:16> buffer state, <15:0> buffered Unibus address (UA<17:2> of the last DMA write, plus the byte offset); DPR 0 reads 0 |
| 800-FBC | MR 0-495 | <31> valid, <30:27> read/write, <26> longword access enable (appendix A), <25> byte offset, <24:21> data path (0 direct, 1-15 buffered), <20:0> SBI page (<20> is SBI address <27>, I/O space) |

The first error in a field of SR locks it, with FMER or FUBAR, until
software clears it; a DMA error meanwhile sets the lost error bit.

### Software references to the Unibus (TD 2.5.2, table 2-7)

A read of a byte or a word is DATI of the word (masks 0001, 0010 and 0011
the even word, 0100, 1000 and 1100 the odd one); a byte write is DATOB, a
word write DATO; any other mask (a longword, a word across the longword's
middle) gets an error confirmation. An interlock read masked (the SBIA's
form of a processor's byte or word modify) is DATIP, and the interlock
write masked that follows DATO or DATOB, the Unibus held between them; the
interlock read sets RIFF, which the interlock write clears, or the read
interlock timeout, 512 SBI cycles (TD 3.4.7.2.1). A DATIP that fails
leaves RIFF set, so the write still goes out, as a DATO of its own: EVCBA
test 38 modifies a word through a buffered data path, which takes no
DATIP (TD 2.6.2), and finds UBSSYNTO, the read zero and the write in
memory. The adapter becomes Unibus master, its own highest NPR device, and runs the
cycle: address, control and data, the deskew, MSYN, the slave's SSYN with
the read data. Not master within 51.2 us is a Unibus select timeout, no
SSYN within 12.8 us a slave sync timeout (TD 2.9.3): FUBAR keeps the
address and a read returns zeros. A write is acknowledged on the SBI at
once and done on the Unibus afterwards. While the Unibus is held in INIT
(DC LO, during a power fail sequence) no Unibus function qualifies (TD
3.4.7.2.1, "USIK UB OK"): a reference to Unibus space gets an error
confirmation (USIK UB MASK ERR, figure 3-36), a machine check, and nothing
is tried on the Unibus, so no select timeout. DEC's DW780 diagnostic EVCBA
expects exactly this (test 10, "test UB mask error fn"; test 52, "access of
UB during power down seq": no machine check while only AC LO is asserted,
one once UB INIT is set).

The confirmations follow the in-progress flags (TD figure 3-35, table
3-13): a Unibus read is acknowledged unless a Unibus transfer (UIP) or a
read (RIP) is in progress or an interlock read waits for its write (RIFF),
a Unibus write unless UIP or RIFF; a register read unless the
microsequencer (AIP) or a read is busy; a write to a map register, BRSVR or
DPR unless AIP; writes to CNFGR, CR, SR and DCR always. Anything else gets
a busy confirmation, which the SBIA repeats. While the adapter's
initialization routine runs only CNFGR and DCR can be read and CNFGR, CR,
SR and DCR written.

A reference below the I/O page (760000) goes out on the Unibus like any
other and, when its map register is valid, comes back through the
adapter's own DMA side to memory (wraparound, TD 1.9.2): the CPU can reach
memory through the map, which is how t56 and t57 exercise the data paths.

A register read or write that needs the microsequencer (map registers,
BRSVRs, DPRs, CR, SR, FMER, FUBAR) and comes while the adapter's own
Unibus cycle for the SBI is under way waits for that cycle to get its
slave sync. On a real SBI its command comes several SBI cycles after the
one that started the Unibus cycle, which has reached the slave by then -
the adapter's own DMA side, for an address below the I/O page - and the
microsequencer serves that DMA first; here the SBIA is quicker than a real
SBI. EVCBA test 20 writes a byte through a buffered data path and reads
the DPR right after, without waiting, and wants the byte in the buffer
state. A register routine taken before the Unibus command came still goes
first: a map register written just before a reference through it is in
place for it (`t56`). A CNFGR or DCR read, which needs no microsequencer,
waits for that cycle the same way: EVCBA tests 34 and 35 write DCR through
the Unibus and a buffered data path mapped to the adapter's own registers,
then read it, and on the 8600 that read reaches the adapter after the
write.

### DMA (TD 2.6, 3.3)

A Unibus master's cycle below the I/O page, with UA<17:13> not below
CR<30:26>, is the adapter's: UA<17:9> selects the map register; one not
valid is IVMR, and no slave sync (the master times out). The direct data
path makes each DATI, DATIP, DATO and DATOB one SBI read masked, interlock
read masked, write masked or interlock write masked of its word or byte
(TD table 2-9). The buffered data paths 1-15 are a quadword buffer each:

- writes collect in the buffer; writing its last byte sends the quadword
  (extended write masked, the masks from the buffer state); a purge
  (DPR<31> written 1) sends what is left, by a write masked when only
  bytes 0-3 have data;
- reads: an empty buffer reads the quadword (extended read) or, from byte 4
  on, the longword (read masked); the next words come from the buffer,
  even after memory changes; reading its last word prefetches the next
  quadword; a purge empties it;
- with byte offset (MR<25>) the SBI address is the Unibus address plus one:
  the byte that spills over the quadword goes to the next one, and BUBA is
  one longword on; the direct data path and SBI I/O space ignore the bit;
- in longword access mode (MR<26>, appendix A) reads are longwords from
  memory and a write goes out when the longword's high word or byte 3 is
  written; no prefetch;
- mapped to SBI I/O space a buffer works by longwords (TD 2.6.2): a write
  goes out when the longword's high word or byte 3 is written, a purge
  writes the longword its bytes are in. The adapter's own registers take
  such a write as they take any commander's (TD 3.6.1): CNFGR, CR, SR and
  DCR are written (EVCBA tests 34 and 35 set DCR<30> so), a mask that is
  not a longword or a read only register gets an error confirmation (EVCBA
  test 39); another nexus's registers are not reached;
- a buffered data path takes no DATIP: no slave sync (TD 3.3.1).

Errors: read data marked bad (RDS); an invalid map register (IVMR); with
the parity defeat bits, a map register byte (MRPF) or a buffer's data byte
(DPPE) with an even number of ones; an SBI transfer nobody confirms (an
address beyond the memory separator), which the adapter repeats - through
the direct data path until the Unibus master gives up waiting for its slave
sync (nothing recorded), for a buffer until its master gives up or for
100 us, which is CXTMO; an error confirmation, CXTER, which ends the
transfer at once (TD 3.3.1.1). Each locks the DMA error field and FMER;
with USEFIE it is an adapter interrupt. A buffer write or a purge that
fails also sets the DPR's BTE, and that buffer takes nothing until software
clears it; a purge initializes the buffer (BNE clear) even when it fails,
before its write (IVMR, MRPF, DPPE) or in it (EVCBA tests 39, 40 and 41
wait for BNE, then want the error and BTE). A prefetch that fails leaves the buffer empty and records nothing.
The DMA goes through the SBIA's receiver like the RH780's: memory only,
but for the adapter's own registers.

### Interrupts (TD 2.7, 2.9.8)

The adapter's own requests are on BR4: status errors with CR<4> or <3>,
the configuration register's power and initialization bits with CR<2>, a
level until software clears them. With IFS and BRIE set (and DINTR clear)
the Unibus's BR4-BR7 go to the SBI as REQ4-REQ7: the interrupt summary
read finds TR 3, and the vector is 100 + 40 * (IPL - 14) + 4 * 3 (10C,
14C, 18C, 1CC). The service routine reads the level's BRRVR: the adapter
gives the bus grant, the device answers with its vector (INTR), and that
is the read data, negative when the adapter's own request is pending on
the same level. A BRRVR read with IFS set but BRIE clear does the same
(polling); with IFS clear, DINTR set, or no request on that BR (a passive
release) it reads 0, bit 31 apart. A device that is master for a DMA burst
when the BRRVR read comes keeps the bus: the microsequencer serves its
cycles as they come and fetches the vector when the burst is over (before
Akio Itoh's fix, found with the DEUNA of his Arty S7 port, it waited for
the bus without serving them: the device waited for slave sync, the read
for the bus, until the device gave up or the SBI timed out;
`tests/mmu/t83_brvdma.s`). Once the read has given way to a burst, no new
NPR is granted until the vector has been read: a device that gives the bus
back and asks again at once, as the DEUNA does every 16 cycles, would
otherwise get it each time and hold the read off past the SBI's 102.4 us
(4.3BSD panicked with a machine check on BRRVR 5 under bulk network
output; Akio Itoh's second fix, `tests/mmu/t95_brvdma2.s`). It is what
the DW780 does: in the interrupt dialogue the UBA asserts NPR itself, "so
that no other device can start a transfer before the UBA can issue BG",
and stops the next grant from going further (TD 2.11.1, 3.5.4.2). A single burst longer than 102.4 us
still ends the read in an SBI timeout, as it would on the SBI.

### Initialization (TD 2.8, 2.9.1, 2.9.2)

Adapter init (CR<0>) clears the map, data path, status, control, BRSVR
and DCR registers, runs the microsequencer's initialization routine
(DCR<27>, MIC OK, clear meanwhile) and a power fail sequence on the Unibus:
AC LO at once (CNFGR<17>, <16> cleared), DC LO and INIT 5 ms later
(<18>), during which no master can get the Unibus (and a reference from
the SBI gets an error confirmation, above); then the power up: DC
LO and INIT released after 10 ms, AC LO after 20 ms, which sets <16> and
clears <18:17>, about 25 ms from the start. CR<1> runs the same power
fail, the Unibus staying down while it is set. SBI UNJAM clears CR<5:2>
and starts the sequence too.

The routine's two loops clear the 496 map registers, and the 16 buffered
data paths along with the first 16 (TD 3.3.3): at about three SBI cycles
a map register that is 1536 cycles, 307 us. The TD rounds it up ("the UBA
initialization sequence takes only 500 us", 2.9.2), but EVCBA test 8 reads
DCR<27> set 470 us after the adapter init (its WAITUS(47)), so a 500 us
routine fails it.

Processor initialization leaves the adapter as an adapter init long
finished: CNFGR 0001 0028, every other register clear, no interrupt
pending.

### The Unibus inside the core

The Unibus is a set of signals between the adapter and its devices, not
the bus's wired-OR lines: `ub_*` is the bus as device registers see it,
driven by the master of the moment (the adapter, or a device doing DMA);
`dv_*` is the port of a device that is master after an NPR, granted while
the bus is free, held for as long as the device keeps its request; `ub_br`,
`ub_bg`, `ub_intr` and `ub_vec` are the interrupt lines; `ub_init` is INIT.
Each cycle is the four phase handshake: MSYN with address, control and
data, SSYN (with the read data) until MSYN goes away. The grant lines go
down a chain, the DZ11 first: a device after it sees a grant only in the
grant's first clock, and only if the DZ11 is not asking then; the DZ11
drops its request the clock after it takes the grant, and the adapter
drops the grant a clock later, a clock the DEUNA would otherwise take as a
grant of its own and lose its interrupt (found by Akio Itoh with a NIC on
the same chain). The UDA50 is the last one, as its User Guide wants it. For
DMA the DEUNA goes before the UDA50; who has been given the bus keeps it
until he lets go of his request. PB reaches only the
adapter's own master cycles (a wraparound read through a buffer with a
data path parity error), which return it to the SBI as read data
substitute. The microsequencer steps at 5 MHz, its timeouts counted in
those 200 ns ticks.

## The DZ11 (Unibus 760100)

`rtl/mister/vax_dz11.v` is a DZ11 asynchronous multiplexer, eight lines,
on the DW780's Unibus at 760100 with vectors 300 (receiver) and 304
(transmitter) on BR5 - the first DZ11 of 4.3BSD's, NetBSD's and VMS's
configurations. Line 0 is a real serial line (the MiSTer UART, OSD *UART*
= *DZ11 line 0*); lines 1-7 are the terminals of the MiSTer's Linux (*The
DZ11's terminals*, below). It starts from Akio Itoh's `arty_dz11.v` (his
Arty S7 port, BSD 2-Clause): its bus side, line 0's UART and the interrupt
requests; what follows DEC's manuals was added or changed here.

**Registers** (UG chapter 3): CSR (TRDY, TIE, SA, SAE, TLINE, RDONE, RIE,
MSE, CLR, MAINT), RBUF (read: DATA VALID, OVRN, FE, PE, the line, the
character) and LPR (write, words only: RCVR ON, speed, odd parity, parity
enable, stop code, length, line) at +2, TCR (DTR, line enable; words or
bytes) at +4, MSR (read: carrier, ring) and TDR (write: break, TBUF) at +6.
Every read of RBUF takes the character out of the silo, a byte read too,
as the manual warns. TBUF is taken only while TRDY is set.

**Master clear.** CLR fires a one-shot of 15 us that clears the silo,
the UARTs (the receivers off, the transmitters idle), the CSR, the line
enables and the break bits; CLR reads 1 until it is over, and writes in
the meantime are lost. DTR and MSR are left alone: only INIT clears DTR.
INIT clears everything.

**Transmitting.** Each line's UART has a holding register and a shift
register, so a line is ready (enabled, its holding register empty) again
as soon as its character goes to the shift register, and sends back to
back. The scanner, while MSE is set, takes the lines in turn from the one
after the last it found, shows the first ready one in TLINE with TRDY and
stops; writing TBUF (or disabling that line) lets it go on, and the next
TLINE comes 1.9 us later at the soonest (TM: "a new line number could
appear within a minimum of 1.9 us"). Frames have a start bit, 5 to 8 data
bits, the parity bit if enabled, one or two stop bits (two also for the
1.5 of 5-bit codes). Speeds are the DZ11's, 50 to 9600 baud; code 15,
"not used" on the DZ11, is 19200 here, which 4.3BSD's driver asks for
EXTA. A break holds line 0's output at space, except in maintenance mode.
Lines 1-7 have no serial line behind them, but a character takes the same
time: one engine looks at the fourteen UARTs' halves, a transmitter and a
receiver for each line, every sixteen clocks and counts their bits (0.2 %
of a bit at 19200 baud is the most it is off).

**Receiving.** A character a line's receiver (RCVR ON) assembles waits
in its UART until the receiver scanner (MSE set) moves it into the silo;
a second one before that overruns the first, which is lost, and comes in
with OVRN. Bits above the length read 0. A frame starts with a falling
edge after the line has marked, so a break gives one character 0 with a
framing error, not one each character time. The silo holds 64; RDONE
shows that a character is at its output, and a read of RBUF clears it
until the next one gets there (1 us), so each character makes its own
RDONE. SA is set by the 16th character into the silo since RBUF was last
read; a read clears it and its count.

**Maintenance mode** (MAINT) turns every line around: the transmitter's
serial output is its own receiver's input (it still goes out on the line
too).

**Modem signals.** DTR of each line, in TCR; carrier and ring of each line
in MSR. Lines 1-7 have the three (below).

**Interrupts** are DEC's interrupt chip's (DC003): a request for each
time a condition becomes true - the receiver's when RIE and (SAE ? SA :
RDONE), the transmitter's when TIE and TRDY -, given up with the grant or
when its enable is cleared; the receiver's vector first when both wait.
4.3BSD's `dzprobe` relies on it: it takes one transmitter interrupt and
returns with TRDY still set.

**Line 0 on the MiSTer** is wired as a local line: its carrier (MSR<8>)
is on while the MiSTer UART is the DZ11's, and DTR does not leave the
core. On the CPU bench its output is looped back to its input and its DTR
to its carrier, a null modem; lines 1 and 2, 3 and 4, 5 and 6 have null
modems between them there, and line 7 one to itself
(`sim/cpu_tb/dz_cables.v`).

### The DZ11's terminals

What an 8600 had on its DZ11s was terminals. Here a program on the
MiSTer's Linux, `tools/net/decvax_tty.c`, makes one of each telnet session
it gets, on port 8600 of the MiSTer the first free line of 1-7, on ports
8601 to 8607 that line. It reaches the lines as the DEUNA's program reaches
its frames (*The DEUNA's network*): through a mailbox in the DDR3 that the
FPGA and the HPS share, 64 KB at 1FF10000 of the HPS's addresses, after the
DEUNA's. `rtl/mister/vax_dzmb.v` is the core's side of it, and
`vax_ddrarb.v` gives the DDR3 to the two mailboxes in turns.

| Offset | Quadword | Written by | |
|---|---|---|---|
| 0000 | MAGIC | core | `VXTTY001`, written again at every look, every 200 us: the program clears it now and then, and when it does not come back the core is not there any more |
| 0008 | GEN | core | one more each time the core puts the mailbox up |
| 0010 | TXW | core | characters put into each line's transmit ring, a byte for each line, line 0's in <7:0> |
| 0018 | TXR | HPS | characters taken out of it |
| 0020 | RXW | HPS | characters put into each line's receive ring |
| 0028 | RXR | core | characters taken out of it |
| 0030 | LINE | core | how the VAX has the eight lines, a bit for each: <7:0> DTR, <15:8> break, <23:16> line enable, <31:24> RCVR ON; <63:32> their speeds, the LPR's code, four bits each |
| 0038 | MODEM | HPS | <7:0> carrier, <15:8> ring |
| 1000 | transmit rings | core | 200 bytes (hex) for each line: 256 characters of 16 bits, the character in <7:0> |
| 2000 | receive rings | HPS | the same; <8> is a break |

A character the DZ11 has sent, with the bits its line's length has, goes
into the DDR3 as its last stop bit ends; when the line's ring is full, since
there is no program or it is stuck, it is gone, as on a cable with nothing
at its other end. At every look the core takes one character from the DDR3
for each line that has none waiting, and the line's receiver takes that when
it is free and has it a frame's time later: what is typed at once comes in
at the line's speed. No matter how the VAX sets a line the terminal is set
the same, so there are no framing or parity errors but a break's, a
character 0 with FE, and PE too if the parity is odd. (With the OSD's
*Terminal* on 7 bits the eighth bit is left out on the way to the terminal,
as on the console: 4.3BSD's getty has the line at 8 bits and puts the parity
there itself.) A receiver that is off loses what comes, a VAX that does not
read the silo gets overruns: only an XOFF holds a terminal back. The core
obeys it, by the end of its last bit, as a terminal does: nothing more is
received until an XON, or until the line's carrier goes. The program could
not: when it sees the XOFF there may be 250 characters of a paste in the
ring, and VMS sends it when it has room for a few more only. The other way
round, the program sends the XOFF: when a session does not take what the VAX
writes and 8 KB wait in it.

**Modem signals.** A line's carrier is there while its session lasts. When
it begins depends on DTR. On a line on which the VAX does not raise it (VMS
without `/MODEM`) nobody looks at the carrier, and it comes at once. On one
on which it does (VMS with `/MODEM`, the BSDs from when they open the line)
the carrier answers DTR, as a modem does: it comes while DTR is on, and not
until five seconds after the last session, since a system has to see that
the carrier went and have done with it before it comes again. VMS looks at
it every second, waits two seconds more and then has DTR off for two (*More
terminals: the DZ11* in the README). DTR that goes off in a session has hung
up, and the session ends, after the last characters. Ring stays off: what
VMS and the BSDs do with a call they do on the carrier.

`make -C sim dz` builds a bench for the DZ11 and this mailbox
(`sim/dz_tb.cpp`): random characters both ways on the seven lines at
random speeds and formats, breaks, XOFFs, receivers off, a driver that does
not keep up, no program at the other end, resets, the modem signals, the DDR3
shared with another user, everything compared at the other end.
`tests/net/tty.py` tries the program on a PC (`tests/net/faketty.c` is the
VAX). In the full-system simulation nobody is at the terminals but with
`DDRSHM=file` and the program itself, `decvax_tty -m file`.

## The DEUNA (Unibus 774510)

`rtl/mister/vax_deuna.v` is a DEUNA, DEC's Unibus Ethernet port, at 774510
with vector 120 on BR5 - the first DEUNA's addresses (*DEUNA User's
Guide*, EK-DEUNA-UG-001, 2.3, 2.4; "UG" below), where 4.3BSD's GENERIC
kernel, VMS's XEDRIVER and NetBSD look for it. It is on the Unibus only
when the OSD's *DEUNA* is on (`en`); off, its addresses time out as with
no DEUNA in the machine. It began as Akio Itoh's `arty_deuna.v` (his Arty
S7 port, BSD 2-Clause): his Unibus side, DMA, movers, address filter and
CRC. His W5500 Ethernet chip's side is replaced by a frame port, and the
rest follows the UG's chapter 4.

**Registers** (UG 4.3, tables 4-6 to 4-10). PCSR0: <15:8> SERI (status
error), PCEI (port command error), RXI, TXI, DNI (port command done),
RCBI (a packet lost for want of a receive buffer), 0, USCI, written 1 to
clear; <7> INTR, their OR; <6> INTE; <5> RSET (reads 0); <3:0> the port
command, read back. A write that changes INTE changes nothing else: the
port command field keeps its value and no command runs (UG 4.3.1 and its
example 4-1); INTE set while INTR is set interrupts. PCSR1: <15> XPWR,
<14> ICAB and <13:8> the self-test code all 0 (no failure); <7> PCTO, a
port command that ended in a Unibus timeout (with PCEI); <6:4> 0, a
DEUNA; <3:0> the state: 0 reset (the self-test), 2 ready, 3 running.
PCSR2 and PCSR3 hold the port control block's address; a reset keeps
them (UG figure 4-30).

**Port commands** (UG table 4-6, 4.9.2). NO-OP and the reserved codes 6
and 7 do nothing, not even DNI; 9-14 set DNI and nothing else. GET PCBB;
GET CMD runs the port control block's function; SELF-TEST puts the DEUNA
in the reset state for the self-test's seven seconds (UG 3.3.1: seven to
ten; `T_SELFTEST`, 1 ms on the CPU bench), with everything it keeps back
to its power-up values, then ready with DNI; START: ready to running,
the ring pointers at the rings' bases, no buffer owned (ignored when
running); STOP: running to ready (nothing in another state); POLLING
DEMAND (PDMD): transmit polling, and receive polling if no buffer is
acquired. BOOT, which would load the DEUNA's microcode over the network,
is refused (PCEI). Power-up (`pwr`, the core's first reset) runs the
self-test; RSET and the Unibus's INIT reset the DEUNA at once (ready,
DNI), the UG not saying how long they take.

**The port control block's functions** (UG 4.4, octal codes), each with
the UG's checks, any other value a function error (PCEI): no-operation (0,
3); read the default physical address (2); read and write the physical
address (4, 5: not a multicast one); read and write the multicast list (6,
7: up to ten, a read of as many as asked for; a write with an address that
is not multicast is refused and the old list stays); read and write the
ring format (10, 11: a receive ring of one entry and the MBZ fields
refused; not while running); read, and read and clear, the counters (12,
13: up to 32 words, UG figure 4-16 - the first the words written, the
seconds since they were zeroed, packets and bytes received and sent,
multicast ones, receive and abort bitmaps, losses, aborts; latched at
their maximum); read and write the mode (14, 15); read, and read and
clear, the port status (16, 17: ERRS, MERR, CERR, TMOT, RRNG, TRNG; the
multicast list's length, ten, 32); read and write the system ID parameters
(22, 23: 28 to 100 words, the UG's defaults after a reset, table 4-27);
read and write the load server address (24, 25: AB-00-00-01-00-00 after a
reset). Refused: load and start microaddress (1) and dump and load
internal memory (20, 21), which load and run code in the DEUNA's own
processor - but for the dump of a single word, which gives zero. DEC's
EVDWB and EVDWC read one before they begin and stop without it: EVDWB
21040, where the DEUNA's processor has the switches of its board (zero is
no remote boot and no self-test loop, as the UG has them set in a VAX,
tables 2-6 and 2-7), EVDWC 51060, a word of the ROM - 21040 in decimal:
the number without its octal mark, it seems.

**Transmit** (UG 4.5, 4.9.4.2). After a polling demand, from the current
entry for as long as the DEUNA owns entries: an entry owned without STP
is given back with BUFL; a packet is gathered from STP to ENP, looking at
each next entry before giving the current one back (without status) -
when the next is not owned, or starts a packet, BUFL in the last entry
owned and nothing sent. Lengths as UG table 4-29: 14 to 1514 bytes with
TPAD (padded to 60), 60 to 1514 without, 64 to 1518 with DTCR (the
driver's CRC, taken off before the frame port); outside them BUFL. The
DEUNA's address goes in as the source; MTCH when the packet is for one of
its addresses. The status goes in the packet's last entry (RTRY when the
frame port could not send it; MORE, ONE, DEF, LCOL, LCAR never on this
wire); TXI when polling stops.

**Receive** (UG 4.6, 4.9.4.1, 4.9.5). The DEUNA acquires a receive buffer
ahead: when it starts, on a polling demand, after each packet. A packet
for it (its address, broadcast, the multicast list, every multicast one
with ENAL, everything with PROM) that finds no buffer waits for one in the
DEUNA's own memory, in its turn. There is room for twelve: the UG only
says that the DEUNA has 32 KB for packets, DEC's EVDWB (test 11) sends
itself twelve with no receive buffer on the ring and none may be lost, and
a thirteenth that must be. The one that finds no room is lost: RCBI, once
until the next polling demand, and the local buffer error counter. START
begins with none waiting. A packet is written with its CRC; when it does
not fit, the next buffer is acquired before the current one is given back
(STP in the first), or with DRDC it is truncated to one buffer (NCHN);
when the next buffer is not owned it is truncated with BUFL. The status -
the length placed, with the CRC - goes in the entry with ENP; RXI. With
LOOP a packet sent comes back inside the DEUNA without going out; with
HDPX clear the DEUNA receives what it sends to its own addresses, with CRC
set (UG table 4-22). A CRC the driver made (DTCR) is looked at: a looped
packet with a wrong one is received with CRC set, and one for the wire is
not handed to the frame port, since no station would take it.

**Errors.** A Unibus timeout on a ring entry: TMOT in the port status,
SERI, and datagram service suspended until STOP (UG 4.9.8); on a buffer:
UBTO in the entry. MBZ bits in an entry: TRNG or RRNG, SERI.

**The frame port.** The module's buffer (22 KB) holds the packet being
sent (at 0), the packet received (at 2048), the two copies of the
multicast list and the system ID parameters, and from 4096 on the packets
that wait. Its second port and two handshakes are what carries the frames:
`tx_req` with `tx_len` until `tx_ack` (`tx_fail`: RTRY); a frame written
at 2048, then `rx_req` with `rx_len` until `rx_ack`. A frame under 60
bytes is padded as the wire would have carried it. The engine does one
thing at a time, so the other side must take a frame (`tx_ack`) while one
of its own waits for `rx_ack`. In the core that is `vax_ethmb.v` (*The
DEUNA's network*, below). On the CPU bench a station
(`sim/cpu_tb/echo_station.v`) sends every frame back with its addresses
swapped and refuses those of type 99-99 (t89-t91).

**Maintenance messages** (UG 4.10). The DEUNA's microcode answers some of
the network's messages without the VAX knowing of them, ready or running,
unless the mode's DMNT or DTCR says no. A *loop message* (type 90-00, to
the DEUNA's physical address or to everybody) whose function, at the place
its skip count tells, is Forward goes on to the forward address it names,
with 8 more in the skip count. A *request ID* (type 60-02, code 5, to the
physical address) is answered with the *system ID* message: the system ID
parameters from their type on, with the request's receipt number. The same
message goes to the remote console multicast address, AB-00-00-02-00-00,
every nine minutes (UG: eight to ten), counted from the self-test. None of
this shows in the counters. The rest - a loop Reply, a system ID, the
remote boot messages (the DEUNA's switches are set to no remote boot) -
is received as any packet is. In internal loopback (LOOP) the DEUNA is not
on the network: nothing is taken from it.

**DMA.** One Unibus cycle per request (DATI, DATO, DATOB), 10 us without
slave sync a timeout; the DEUNA keeps the bus while requests follow
within 16 clocks, 16 cycles at most, then gives it back; a request that
comes while the bus is on its way back waits for it. On the CPU bench
the DEUNA and the bench's test device share the adapter's one DMA port
through an NPR arbiter.

**Not done.** Remote boot and down-line load, which load the DEUNA's
microcode or the VAX over the network (UG 4.10.3); the collision test
(ECT: it always passes); OFLO and FRAM (a frame port carries only whole,
good frames).

### The DEUNA's network

The FPGA has no network of its own; the Linux on the HPS has.
`rtl/mister/vax_ethmb.v` ties the DEUNA's frame port to a mailbox of 64 KB
in the DDR3 that both reach (MiSTer's `DDRAM_*` port here, `/dev/mem`
there), at 1FF00000 of the HPS's addresses, the last megabyte below the
half that belongs to the FPGA; MiSTer's Linux is told to stay out of it.
`tools/net/decvax_net.c` is the program at the other end. The layout is the
one MiSTer's own program uses for the networks of its workstation cores,
with this core's name in the first word:

| Offset | Quadword | Written by | |
|---|---|---|---|
| 0000 | MAGIC | core | `VXETH001` while the OSD's *DEUNA* is on, written last; 0 otherwise |
| 0008 | GEN | core | one more each time the core puts the mailbox up |
| 0010 | TXW | core | frames put into the transmit ring |
| 0018 | TXR | HPS | frames taken out of it |
| 0020 | RXW | HPS | frames put into the receive ring |
| 0028 | RXR | core | frames taken out of it |
| 0030 | MAC | core | <63> 1, <62> the DEUNA is promiscuous (PROM), <47:0> its physical address, the first byte in <47:40> |
| 0038 | PMAC | HPS | <63> valid, <62> the network is there, <47:0> the address for the DEUNA's ROM |
| 0040 | OPT | core | <1:0> the OSD's *DEUNA Network*: eth0, eth1, wlan0, tap0 |
| 1000 | transmit ring | core | 8 slots of 2 KB: the length in <10:0> of the first quadword, without the FCS, then the frame |
| 5000 | receive ring | HPS | 16 slots, the length with the FCS |

The counters are 32 bits and never go back. A frame is written before its
length, the length before the counter. The core looks at RXW every 20 us
while the DEUNA has no frame waiting, and about every 640 us at PMAC, and
writes MAC and OPT again as often: the program overwrites OPT now and then,
and when the core does not put it right it is not there any more (another
core has been loaded).

What the DEUNA sends while PMAC says that there is no network is gone at
once, as on a cable with no one at its other end; so is it when the
transmit ring stays full for 100 ms, and PMAC is then cleared: the program
has died. It writes PMAC again when it is back.

The DEUNA's ROM takes its address from PMAC (the DEUNA's reset gives it to
the physical address, UG 4.9.1); until there is one, it is
08-00-2B-00-4E-01.

On the network the program makes the VAX one more station: on `eth0` and
`eth1` a packet socket sends its frames as they are, with the DEUNA's own
address, and takes those for it and those for more than one station; since
nothing a station sends comes back to it, the MiSTer's own Linux gets what
is for it through a `tap`, `vax0`, and answers there. On `wlan0`, where an
access point takes only its stations' own addresses, the MiSTer routes for
the VAX, which is behind `vax0`, and answers ARP for it (proxy ARP).

`make -C sim net` builds a bench for the DEUNA and the mailbox together
(`sim/net_tb.cpp`): random frames both ways, with the rings full and empty,
the port's functions at any moment, maintenance messages, the network
coming and going, each frame compared at the other end.
`tests/net/run.py` tries the program on a PC's Linux. The full-system
simulation (`DEUNA=1`) has a host at 10.0.2.2 behind the mailbox that
answers ARP and ping (`sim/hpsddr.h`, `sim/ethpeer.h`), or the program
itself (`DDRSHM=file`).

## The UDA50 (Unibus 772150)

`rtl/mister/vax_uda.v` is a UDA50-A, DEC's Unibus controller for the disks
of its Digital Storage Architecture, with its first address, 772150, on BR5,
and the vector that the host gives it. VMS calls it PUA0: and its disks
DUA0: to DUA3:, 4.3BSD and NetBSD `uda0` and `ra0` to `ra3`. It is on the
Unibus when the OSD's *UDA50* is on (`en`), whether it has disks or not.

A UDA50 is not a set of registers that move data, as an RH780 and an RP07
are, but a computer: the host leaves it commands in memory, "read these
blocks into this buffer", and takes its answers from there. The two bit
slice processors of the real one run a *port*, which carries messages
between the host's memory and the controller, and a *server*, which does
what they ask of the disks. Here a processor runs a program too,
`rtl/mister/udafw.s`: the core's T-11 (`t11.v`, the processor of the 8600's
console), a second one, with 32 KB of memory, half of it buffers for the
disks' data. `vax_uda.v` is the hardware
around it: the two registers, the interrupt, a DMA engine and the block
transfers to the SD card. The T-11 has two sets of registers; with the
other one, whenever the UDA50 has nothing to do, it runs the terminal on the
screen (`vtfw.s`, `vt_term.v`), whose state machines took more of the FPGA
than all of this does.

Sources: *Storage System UNIBUS Port Description*, AA-L621A-TK (1982), the
port; *Mass Storage Control Protocol*, version 2.4.0 (1992), and its 1982
edition (AA-L619A-TK), the server; *Storage System Diagnostics and Utilities
Protocol*, AA-L620A-TK (1982); *UDA50 User Guide*, EK-UDA50-UG, *UDA50
Service Manual*, EK-UDA50-SV, and *UDA50 Maintenance Guide*, AA-M185B-TC:
its addresses, model and microcode numbers, the limit of 21 commands, the
bursts, its place on the bus (the last one), the codes it leaves in SA;
the drives' sizes and geometries, and their media identifiers, from their
own guides and as VMS, 4.3BSD (`disktab`) and NetBSD have them.

### The port

**Registers.** IP (772150): written, whatever is written, it starts the
initialization over, at any moment; read (as 0), it has the port look at the
command ring. SA (772152): what the port shows while it initializes, 0 when
it runs, <15> and a code after a fatal error; written by the host in the
initialization and to say that a purge is done. INIT on the Unibus, and the
adapter's own initialization, start it over too.

**The initialization**, in the four steps of the document: 0900 (step 1, the
UDA50's extended diagnostics), then the host's ring sizes, interrupt enable
and vector; each following step echoes the host's word before, with an
interrupt if it was asked for; the rings' address and whether the host wants
to be asked for purges (<0> of step 2's word); the purge/poll test; the DMA
test, which leaves the rings and the words before them zero, and fails with
122240 in SA if the memory is not there; step 4 shows model 6, a UDA50-A,
microcode 5 (4065), and the host's GO with the burst length and whether it
wants the last fatal error's message. The wrap mode of step 1 (<14>) gives
back in SA whatever is written to it.

**The rings.** The host owns a descriptor, or the port does (<31>); the port
gives a command's back when it has read it, and a response's when it has
written it, with the interrupt when the command ring stops being full or the
response ring being empty, if the descriptor's F says so. Commands are read
when IP is and after each one is done; up to 21 at a time, the one more than
the 20 for an immediate command, by credits in the end messages. Data go in
bursts of the length that step 4 gives, the bus given back after each: the
DEUNA and the UDA50 share the adapter's port.

**Purges.** A transfer through a buffered data path (<27:24> of the buffer's
descriptor say which) leaves its last bytes in the adapter; the UDA50 asks
the host to purge it, with the path's number at ringbase - 5 and an
interrupt, and waits for SA to be written, after each transfer and between a
transfer and its comparison, if the host said that it wants that. (VMS and
4.3BSD do; NetBSD does not use a buffered path. The reference simulator's
never asks.)

**Fatal errors** stop the port, <15> and the code in SA (octal): 1 and 2, a
packet's memory read or written; 6 and 7, a ring's; 11, nobody has polled
for as long as the host said it would (the host access timeout); 12, more
commands than credits; 16, a connection that there is not; 17, an interrupt
word; 25, the purge/poll test.

### The server

The connection 0 is MSCP's. Commands are done one after another in the
order they come, but the immediate ones at once, even in the middle of a
transfer: ABORT, GET COMMAND STATUS (the bytes still to go), GET UNIT
STATUS (of a unit, or of the next one that there is), SET CONTROLLER
CHARACTERISTICS (versions, the host's timeout; the UDA50's is 60 s).
AVAILABLE, ONLINE and SET UNIT CHARACTERISTICS; ACCESS, COMPARE HOST DATA,
ERASE, READ and WRITE, of any even number of bytes; REPLACE; and COMPARE
CONTROLLER DATA, FLUSH and DETERMINE ACCESS PATHS, which have nothing to do.
A READ or a WRITE compared, because the command or the unit's flags say so,
is read again from the disk and compared with the host's memory. Write
protection by the host's flag; a read only image is a drive with its Write
Protect switch in. The end messages have the status codes and byte counts of
the specification: an odd address or count, memory that is not there (with
its error log message, if they are wanted), blocks past the end, a compare
error with the byte where it is, and so on. A unit whose image comes or
changes is no longer on line, and an attention message says that it is
available.

**Bad blocks.** A UDA50 leaves their replacement to the host. There are none
here, but hosts look: after the volume's blocks a drive has its replacement
control table, in several copies, and VMS reads it when it mounts a disk and
writes in its first block. The table is not in the image: it is made up, with
nothing replaced; what the host writes in the first 32 bytes of its first
block stays while the image is mounted. A block can be written so that
reading it gives an error (a *forced error*, which BACKUP copies from one
disk to another): the last sixteen of these are remembered, while the image
is mounted.

**The other protocols.** DUP, connection 2: GET DUST STATUS answers that
programs for it are of the kind "U52" and that it takes none; what DEC's
diagnostics would run in the real one is code for its bit slice processors.
The maintenance messages, connection 255: reading and writing the
controller's memory, region 1, the sixteen kilobytes of the two buffers, which
DEC's EVRLJ tests so.

### The drives

A unit is a port of the UDA50 with an image. The image has the volume's
blocks, 512 bytes each, in order, and nothing else, as other simulators'
images of these disks do. Its size says which drive it is: the smallest one
where it fits (sixteen blocks more are allowed: some simulators add a block
of their own at the end); an image that is shorter than its drive is a
smaller volume.

| Drive | Blocks | Bytes | Sectors, tracks | Copies of the RCT, blocks each |
|---|---|---|---|---|
| RA80 | 237 212 | 121 452 544 | 31, 14 | 4, 806 |
| RA60 (its pack comes out) | 400 176 | 204 890 112 | 42, 4 | 4, 504 |
| RA70 | 547 041 | 280 084 992 | 33, 11 | 7, 198 |
| RA81 | 891 072 | 456 228 864 | 51, 14 | 4, 1428 |
| RA82 | 1 216 665 | 622 932 480 | 57, 15 | 4, 855 |
| RA90 | 2 376 153 | 1 216 590 336 | 69, 13 | 2, 897 |
| RA92 | 2 940 951 | 1 505 766 912 | 73, 13 | 2, 949 |

The module takes four images; the core's OSD mounts two, DUA0 and DUA1:
MiSTer's framework tells which image was mounted with one byte whose bit 7
says that it is read only, so its eighth block device cannot be told from
that, nor the ones after it at all, and there are five others.

With the OSD's *CPU Speed* at *VAX 8600* a drive's heads take their time too
(`mech`): 7 ms to the next cylinder of an RA81, 28 ms over a third of it,
50 ms over all of it, and half a rotation, 8.3 ms, before each transfer. At
*Full* a transfer takes what the SD card takes.

## The console block storage (STXCS, STXDB)

On a VAX 8600 the CPU reaches the console's RL02 through two internal
processor registers, STXCS (4C) and STXDB (4D), which the console program
on the T-11 serves: it takes each request, moves the block between the
RL02 and its own memory and hands the CPU one word at a time. VMS calls the
drive CSA1:, the Diagnostic Supervisor CSA0:, VMB boots from it as device
type 40. With the 8600's own console (the OSD's *Console*: *VAX 8600 (pack)*)
that is what happens here too: DEC's program serves the requests, on the
core's T-11 ([CONSOLE.md](CONSOLE.md)). With the console monitor there is no
T-11 at work, and `rtl/mister/vax_stx.v` answers as the console program does,
with the console pack's image (the OSD's "Console RL02 (CSA1)", block device
2) in place of the RL02. This section is about that.

Sources: *VAX Hardware Handbook*, Volume 1 (1986), "Console Block
Storage", figures 10-73 and 10-74 (the registers, their fields, the
status codes and functions); EK-8600S-MM-004 appendix K, CSLINT<25>
CONSOLE RL02 (the console interrupts the E-box for each word). How DEC's
own programs use the protocol, and what each answer must be: VMB's console
block storage driver, the Diagnostic Supervisor's CSA driver and EDKAX's
tests 17 and 18.

| Register | Bits |
|---|---|
| STXCS | <31:24> STAT, read only: 1 complete, 2 continue, 3 aborted, 4 device status in STXDB, 80 protocol error, 81 hardware error; <23:8> DISK ADDR, write only: the block (0-20479); <7> RDY, read only; <6> INT ENB, write only; <3:0> DISK FUNC, write only: 0 no operation, 2 reset and return device status, 3 abort, 4 read device status, 5 write block, 6 read block. The write-only fields read as 0 |
| STXDB | <15:0> the data word, both ways; <31:16> 0 |

A request is a write of STXCS while RDY is set: RDY clears, and sets again
with the answer in STAT (after about 0.6 us for a word; a block read or
written first waits for the HPS).

| Function | Answers |
|---|---|
| read block | the block's next word in STXDB with 2, for each of 256 requests; the 257th ends the transfer with 1 |
| write block | a request takes STXDB as the next word if the CPU wrote it since the request before, and answers 2 until the 256th word: then the block is written and the answer is 1. VMB and EDKAX request first and write the word after the answer (256 answers of 2, which EDKAX test 17 counts), the Supervisor writes the word first (255): both work |
| reset and return device status, read device status | the first request 4, the next 1 (EDKAX test 18 checks both, and resets the console until it reads 1); here the RL controller's CS with the 4 (controller and drive ready), the drive's GET STATUS word with the 1 (an RL02, heads out, brushes home, lock on, write locked if the image is read only). Reset ends a transfer; read device status during one is a protocol error |
| abort | ends the transfer, 3 |
| no operation | no answer: RDY stays set |
| 1, 7-F; a read during a write or the reverse | protocol error, 80; the transfer ends |
| a block beyond the pack, no pack, a write with the drive write locked (a read-only image, or the drive's WRITE PROT button, the OSD's *Console RL02 Write Protect*), a pack changed during the transfer | hardware error, 81 (EDKAX test 18 reads block FFFF and expects it; test 17 asks the operator to press WRITE PROT and writes until a write fails, then to release it) |

With INT ENB set, RDY setting interrupts at IPL 14 through SCB F0, after
the console terminal's transmit (FC) and receive (F8) interrupts; the
interrupt is cleared when it is taken or INT ENB is written 0, and shows
in the machine check frame's CSLINT<25>.

The pack is 20480 blocks of 512 bytes (512 cylinders, 2 heads, 40 sectors
of 256 bytes), in order, the low byte of each word first; its last track
holds the bad sector files (DEC STD 144), the manufacturer's in blocks
20460-20469 and the software one in 20470-20479, which EDKAX's test 17
reads to skip bad blocks. `tools/mkconspack.py` builds DEC's CNSL/DIAG pack (BC-FI18J-DE)
from the VAXPAX update tapes as DEC's own procedure (RL02.COM, EXCHANGE
under VMS) does: the RT-11 volume with 31 directory segments, the files
the lists CONLIST and MACLIST name, in their order, copied as blocks or as
RT-11 text by the procedure's rules, the bad sector files, and RT-11's
bootstrap, which only the console's T-11 reads. With `--blank` it makes an
empty pack (zeros and the bad sector files).

VMB boots from the console block storage device, type 40 (the OSD's *Boot
Device* CSA1, the console's `BOOT CS1`): it reads the label of the pack in
the drive (block 1, at 1D8, where both RT-11's home block and Files-11's
keep the volume name), asks for the first standalone system volume in its
place, and after `YES` loads `[SYS0.SYSEXE]SYSBOOT.EXE` from it through
STXCS and STXDB, a Files-11 volume such as the standalone BACKUP kit VMS's
STABACKIT builds on `CSA1:`. VMS's own driver for the drive (CVDRIVER)
uses the same answers as VMB, the Supervisor and EDKAX: a block word by
word on interrupts, and after each block two device status requests, the
CS, then the drive's status word, which must read heads out, brushes
home and lock on, with no error bits.

## Machine checks

Two kinds of reference end in a machine check (SCB 04), reads and writes,
instruction stream or data:

- a PAMM code that is not an array or adapter 0 (Fault Isolation Manual
  M-03): MBox fatal error, MSTAT2<03> non-existent memory, the code in
  MSTAT2<20:16>;
- a CP I/O buffer error from SBIA 0 (M-04): MSTAT2<02>;
- read data SBIA 0 returns marked bad: MSTAT2<14>, ABus bad data.

The error handling microcode rolls the instruction back: the frame's PC is
the instruction's, and registers an autoincrement or autodecrement changed
are restored - only those: it "rolls back the RLog and PCs" (Fault
Isolation Manual 1-5), the I-box's register log, which holds what the
explicit specifiers changed. What the E-box changed stays: the
microcode's own register writes and the implied operands' (`cpu.v`,
`ibox_dirty`). A BSBB whose push fails leaves SP decremented, as DEC's
EDKAX (test 2) expects: FFFFFFF8 with SP at FFFFFFFC; a `MOVL R0, -(R6)`
whose write fails has R6 put back (`t93`). (Translation faults put
everything back: the instruction must start again as it was.)

### The frame (DEC STD 032 table B-26, EK-8600S-MM-004 appendix K)

The microcode pushes a byte count (58) and 22 longwords, which the
processor keeps for it behind an internal register (`IPR_MCFRAME`, 7A, not
reachable with MFPR); then PC and PSL. The 8600's error handling
microcode builds the frame in the E-box scratch pad, 17 to 2D, where
software can read it again through ESPA and ESPD.

| Longword | Contents |
|---|---|
| EHM.STS | 4000 0800: EHM entered, micro-trap vector 8 (MBox fatal error); <31>, <28>, <27:19>, <18>, <17> copied from EHSR as the microcode found it. Process abort (<17>) is not set: it is for parity errors the instruction cannot be retried after |
| EVMQSAV | the virtual address of the E-box's last reference ("during EBox port requests"): the microcode's own and its implied operands' - a BSBB's, JSB's or PUSHL's push, an RSB's or REI's pop, an exception frame. A specifier's read or a result's write, the I-box's, and an instruction fetch leave it as it was (t93) |
| EBCS | 0020 C000: stack frame revision 1, MBox fatal error, MBox interrupt pending; <20> PME; <02> a write was in progress; <01> an I/O register read failed |
| EDPSR, IBESR, EBXWD1, EBXWD2 | 0: no E-box or I-box error |
| CSLINT | 081D 0000 plus the interrupt requests pending: <29> console halt, <27> MBox error, <26> interval timer, <24> console transmit done, <23> console receive; <20>, <19:16> the highest is internal, IPL 1D |
| IVASAV | the operand's virtual address (0 for a fetch) |
| VIBASAV | the last longword of the instruction stream fetched (the failing one for a fetch) |
| ESASAV, ISASAV, CPC | the instruction's PC |
| MSTAT1 | <31:30> destination: 10 E-box, 11 I-buffer (fetch); <29:26> cycle: E CP read, D CP write |
| MSTAT2 | 001F 0008 (non-existent, code 1F), 0018 0004 (CP I/O buffer error) or 0018 4000 (ABus bad data) |
| MDECC | MDECC as it reads: <18:17> ones, the check bit inversions <7:1> software wrote |
| MERG | MERG<12:9,5:0> as software wrote them, <8> MAPEN |
| CSHCTL | 3: both caches on |
| MEAR | the physical address of the longword (for an I/O error the manual calls it not valid; it is the address all the same) |
| MEDR | 0 |
| FBXERR, CSES | FFFF FFFF: no F-box to read the status of, and no control store the console has corrected (EDKAX expects them so) |

### EHSR and double errors

EHSR (IPR 4A) is an E-box scratch pad longword: MTPR writes all of it,
MFPR reads it back. Taking a machine check sets <23:16> to the micro-trap
vector, 8, and <05>, VMS entered; VMS's handler clears <05> before its REI.
A machine check while <05> is still set does not reach VMS: the processor
halts with code 5, "non-E-box double error", the instruction rolled back.
So does one while an exception or interrupt is being initiated.

A reference that gets no answer at all (nothing on the bus responds for
2^16 clocks; an SBI timeout takes about 5 000) halts with code 2, r-vax's
own: the 8600 would find the machine hung.

## Interrupts

SBIA 0 presents the EBox with the highest level it has a request at (ABUS
IPR RETURN), when CSR<31> is set:

| IPL | Request | Vector |
|---|---|---|
| 1E | SBI fail | 64 |
| 1C | SBI fault (FS<19> and <18>) or adapter error (an error of a DMA transaction buffer in ERRSUM<14:0>) | 5C, or 60 for the adapter error |
| 1B | SBI alert | 58 |
| 19 | silo comparator lock with SC<30> | 50 |
| 17-14 | SBI REQ7-REQ4 | 100 + 40 * (IPL - 14) + 4 * TR |

Nothing drives SBI fail or alert in this model (but MAINT, below), and SBI
faults only come from the maintenance register (*SBI faults*); DEC STD 032
gives the adapter error IPL 1D, the SBIA's description (its vector register
sits at 2008 00B0 with the fault's) 1C, which the core follows.

The REQ lines are levels: a nexus keeps its request until software clears
its cause (RH780 TD 2.8.6.1), and the interrupt is taken again after REI if
it has not. To take an interrupt the EBox microcode reads the level's
vector register with a physical reference, 2008 0080 + 4 * (IPL - 10). For
IPL 14-17 that is an interrupt summary read on the SBI: every nexus
requesting at that level answers with its TR bit, the adapter takes the
lowest TR and returns the vector. The vector is built from whatever
answered (TD 3.6.5.7, figure 3-16), so with no answer - a passive release -
its TR field is 0 and the interrupt goes through SCB 100, 140, 180 or 1C0
at the request's IPL; DEC's EDKAX (test 16) forces requests nobody answers
and expects them there. At IPL 14 the console's interrupts (internal) go
first. Software can read the vector registers too, with the same result.

For testing without devices, MAINT<04> lets the maintenance TR bits in
SC<7:4> drive REQ4-REQ7 and SC<3> SBI alert, and MAINT<01> makes the
adapter answer interrupt summary reads with its write data latch, the last
longword the CPU wrote to it.

## SBI faults

Every nexus checks every SBI cycle (SBIA TD 1.6, 2.2.5; DW780 TD 2.2.6.5,
2.10.8; RH780 TD 2.8.5.5). One that detects a fault asserts SBI FAULT for a
cycle; SBIA 0's fault latch (FS<19>) then keeps the line asserted until
software writes 1 to it. While FAULT is asserted every nexus keeps the
fault bits of the faulty cycle - FS<31:26,23:22> in the SBIA, CNFGR<31:26>
in the DW780, CSR<31:26> in the RH780 - and sets no new ones; they clear
when FAULT goes. The latch interrupts at IPL 1C, vector 5C, with FS<18>.

| Bit | DW780 CNFGR | RH780 CSR | SBIA FS |
|---|---|---|---|
| 31 | parity fault | parity error | parity fault (<23> P1, <22> P0) |
| 30 | write sequence | write data sequence | write sequence (its receiver's) |
| 29 | unexpected read data | unexpected read data | unexpected read data (ID 10000) |
| 28 | interlock sequence | 0 | (not modelled) |
| 27 | multiple transmitter | multiple transmitter | multiple transmitter |
| 26 | transmitter during the fault | transmitter during the fault | the SBIA was transmitting |

Nothing goes wrong on this SBI by itself: the faults come from SBIA 0's
maintenance register (TD table 3-27), as DEC's diagnostics force them
(EDKAX test 16, EDCLA):

| MAINT | What the SBIA sends | Who detects what | The CPU's transaction |
|---|---|---|---|
| <31>, <11> | bad P0 (tag, ID, mask) or P1 (data) parity on everything it transmits | every nexus, the SBIA too: parity fault (FS<22> or <23>, <26>) | taken by no one (nor by the SBIA's receiver): SBI timeout, no response |
| <30> | write data with tag 111 | the nexus written (the SBIA's receiver for SBI memory space): write sequence; nothing is written | timeout, no response |
| <29> | read data (tag 000) with the maintenance ID <27:23>, from the write that sets the bit and every SBI cycle while it stays set | the nexus with that ID (the SBIA for ID 10000, with no CPU read pending): unexpected read data | - |
| <28> | after a read's command/address, tag 111 with the maintenance ID | the nexus sending the read data, and the SBIA: multiple transmitter (and transmitter during the fault) | the read data never arrives: timeout, SBIER<11:10> = 10; a write's data is garbled the same way (write sequence in the nexus written) |
| <8> | - | - | a read times out as soon as its command/address is acknowledged (SBIER<11:10> = 10) |

An interrupt summary read sent with reversed parity is taken by no nexus,
and its answer has no TR bit (the TR 0 vector); if the SBIA answers it
itself (MAINT<01>), that answer has bad parity too and the read is sent
again until the SBI timeout. Forced faults leave the DMA read data the SBIA
returns to a master alone.

Loopback (DCR<2>, TD table 3-19): a CPU transaction to SBI memory space goes
out with SBI address bits <26:25> - physical address bits <28:27> -
inverted, and the SBIA's own receiver takes it as DMA to that other
address: a megabyte the PAMM gives to the SBIA reaches memory through the
adapter's DMA side.

The DW780's registers "can only be written as longwords" (DW780 TD 2.9): a
byte or word write gets an error confirmation, a machine check, as EDCLA
(test 2) expects; reads of any length work.

## Processor initialization

Power-up, the OSD reset and every program load leave the I/O side as the
console leaves it after booting: the PAMM as above, CNF 0200 0010, CSR
E000 0000 (interrupts, SBI cycles out and in enabled), every other SBIA
register 0 (the DMA buffers' registers included; buffer A takes the next
command), no memory interlock, EHSR and MERG 0.

## How it was checked

| Test | What |
|---|---|
| `tests/mmu/t47_sbia.s` | PAMM reads, a remap and its undoing; the SBIA registers after initialization and what each keeps; address errors (nonexistent register, multiple error, write to a vector register, SBI cycles out off), SBI timeouts (read, write, SBI memory space, short timeout), an error confirmation (a longword in Unibus space), the nexus that are there; non-existent memory (read, write, instruction fetch, an unaligned read whose second half is missing, autoincrement put back); EHSR in EHM.STS. 16 machine checks, 385 longwords, expected values from the DEC documents (`tests/mmu/gen/mk_t47.py`) |
| `tests/mmu/t48_sbiaint.s` | the vector registers; interrupts at IPL 14-17 with the lowest TR first and the highest level first, requests that stay until cleared, passive release (SCB 140, TR 0), SBI alert, silo comparator lock, master interrupt enable, the console before the SBIA at IPL 14 |
| `tests/mmu/t96_sbiflt.s` | SBI faults forced by MAINT, as EDKAX and EDCLA force them: P0 and P1 reversed (parity fault in the DW780, the RH780 and the SBIA, SBI timeout), write sequence (the DW780 writes nothing), unexpected read data (IDs 3, 8, 10000), multiple transmitter (read data timeout), forced read data timeout; FS, the nexus' bits and the interrupt at SCB 5C, all clearing with the fault latch; byte and word writes to the DW780's CNFGR (error confirmation); an interrupt summary read with reversed parity (TR 0 vector; timeout when the SBIA answers it itself); loopback through DCR<2>. 112 longwords |
| `tests/mmu/t49_mchk2.s` | a second machine check with EHSR<05> set: halt 5 at the failing instruction, registers put back |
| `tests/mmu/t51_mba.s` | the RH780's registers after initialization and what each keeps, the map registers and SMR, the drive register space of an RP07 with no image (DT, DS, CS1, SN, DA, DC, OF; ILR, ATA and SR<16>, drive clear), a drive that is not there (NED), references the adapter does not take (error confirmation for a word and a byte, no response for three addresses: machine checks), its interrupt at SCB 160 on IPL 15, INIT and UNJAM; maintenance mode left with INIT (CR = 1), as the Diagnostic Supervisor leaves it. 96 longwords |
| `tests/mmu/t52_rp07.s` | an RP07 with an image: DS, drive clear (VV), pack acknowledge, read-in preset; a seek (PIP, GO, ATA, CC, AS); RMR during a seek, a command ignored while ERR is set, drive clear; IAE, ILF, ATA back when a register is written with the error there; search and LA; recalibrate, offset, return to centerline, a seek in offset mode, a seek to where the heads are; diagnostic mode and the maintenance cylinders; microdiagnostics (GO, ATA, the error code in ER2, the communication wrapback); no image (UNS); unload, illegal; ER1 written 0 (the error goes, no ATA) and 8000 (an error, ATA). 66 longwords |
| `tests/mmu/t53_mbard.s` | reads: one sector (DT COMP, VAR, BCR, DA), three sectors across a head switch into pages mapped apart, seven bytes to an odd address (masked writes, VAR eight past, the Massbus counter past 0), read header and data, a mid-transfer seek, the disk's last sector (AOE, LST), a page not valid (INVMAP), FMT clear (FER), the interrupt at the end of a transfer |
| `tests/mmu/t54_mbawr.s` | writes read back and compared, write checks (equal, upper byte, lower byte), three bytes (the sector completed with zeros), five bytes from an odd address, write header and data, write check header and data, program errors during a transfer, missed transfers (no drive, an illegal function, a read only image), CR<1> (aborts with the Massbus exception of the adapter's own EXC) |
| `tests/mmu/t105_tu78.s` | the TM78: a tape put on while the program runs (code 17, its interrupt), SENSE on three transports, ILR, HOLD, a record of 65536 characters, reads and writes the adapter stops, commands out of place |
| `tests/mmu/t106_twombas.s` | the RP07 and the TU78 transferring at once, each on its RH780: 64 KB from the disk while 32 KB go to the tape, and while they come back; no data late, both interrupts, TR 8's first |
| `tests/tape/tapetest.py` | random programs of commands for the TM78, on a blank tape and on one with random records, some bad: what the registers of the TM78 and the RH780, the memory and the tape images have afterwards, against a model of them written after the User's Guide |
| `tests/mmu/t99_mbamm.s` | maintenance mode: INIT clearing DR<16:8>; a drive register write and read with no drive answering; SCLK echoed as WCLK; RUN, OCC, an abort and EBL; a write of 8 bytes with the MDIB taking each word back; a read receiving the last word sent; the SBI byte counter 24 bytes ahead; data parity inverted (the silo emptied into memory), control parity, map parity; read reverse; ATTN; a missed transfer; a new command clearing the last transfer's status but NRCONF (a write from memory nothing answers). 41 longwords |
| `tests/mmu/t50_dma.s` | read lengths and write masks in ERRSUM<27:26> (odd and even words, a byte, address errors, an SBI timeout); quadclear clearing memory, the buffers A, B, C in turn and their registers; quadclears nobody takes (beyond the memory separator, CSR<29> clear, every buffer forced busy: timeout with busy status); a DMA the MBox aborts (MBox detected error, the buffer's registers frozen, the adapter error interrupt at IPL 1C); CPU references to SBI memory space (a read marked bad, a write that completes). 96 longwords |
| `tests/mmu/t55_uba.s` | the DW780's registers after initialization and what each keeps (map registers all 32 bits, BRSVR, DCR, CR); references it does not take (a longword or an unaligned word in Unibus space, writes to FMER, FUBAR and BRRVR, an extended function: error confirmations; reserved offsets: no response) and the machine checks they make; the I/O page with nothing in it (slave sync timeouts for reads, writes and bytes, FUBAR, zeros read); SUEFIE and CNFIE, BRRVR<31>, the adapter's interrupt at SCB 10C on IPL 14. 117 longwords |
| `tests/mmu/t56_ubadma.s` | the data paths, through wraparound: the direct data path's words and bytes; an invalid map register (IVMR, FMER, LEB), map registers disabled by CR<30:26>; a buffered data path written (the quadword on its last byte, the buffer state, BUBA, the purge, byte by byte, the DPR read right after a byte with no fence, a map register written right before a byte through it), with byte offset, read (the quadword or longword, words from the buffer, the prefetch, a prefetch into an invalid map register), with byte offset, longword access mode; a processor's word modify (DATIP-DATO) through the direct data path and through a buffered data path (UBSSYNTO, the write still done); a buffered data path mapped to the adapter's own registers (DCR written, a word purged to CR: CXTER, BTE, BNE clear); a purge through a map register no longer valid (IVMR, BTE, BNE clear). 101 longwords |
| `tests/mmu/t57_ubaerr.s` | DMA errors: read data substitute (a megabyte the PAMM takes away), SBI transfers beyond the memory separator (the direct path's master gives up; a buffer's write: CXTMO, BTE), a buffer with BTE set, a purge through an invalid map register (IVMR, BTE, the buffer initialized), map and data path parity defeat (MRPF, DPPE, a read with PB: read data substitute, a machine check), USEFIE. 53 longwords |
| `tests/mmu/t58_ubainit.s` | adapter init: what it clears, CR read during the routine (a machine check), CR written meanwhile, MIC OK; the power fail sequence (UB PDN, UB INIT, a Unibus reference during INIT: error confirmation, a machine check, no select timeout; UBIC about 25 ms on), CR<1> holding the Unibus down, SBI UNJAM. 42 longwords |
| `tests/mmu/t59_ubdev.s` | the device side, with the bench's Unibus test device (`sim/cpu_tb/ubdev.v`): its registers by words and bytes; Unibus interrupts (IFS clear, IFS alone polled, DINTR, IFS and BRIE at SCB 14C, a passive release, BR4 with the adapter's request in one interrupt at SCB 10C, BR6 and BR7 at SCB 18C and 1CC); the device as DMA master (DATO, DATI, DATOB and DATIP-DATO through the direct data path; a buffered path written, purged, read with the prefetch; DATIP through a buffer, an invalid map register, the I/O page: no slave sync; a long burst that makes the adapter's read a select timeout; the interrupt at the end of the DMA); INIT clearing the device. 90 longwords |
| `tests/mmu/t83_brvdma.s` | a BRRVR read (BR5, polled) while the bench's device is master for a DATI burst of 32 words: the vector after the burst, the burst complete (no NXM, the sum of the words, WC 0), no error. Failed (NXM after 8 words) before the fix. 7 longwords |
| `tests/mmu/t85_dz_regs.s` | the DZ11's registers after a master clear, TCR by words, bytes and BISW2/BICW2 (DATIP-DATO); CLR reading 1 for its 15 us and clearing the CSR and the line enables but not DTR; 4.3BSD's probe (one transmitter interrupt, vector 304, none more while TRDY stays set; TIE off and on, a second); the scanner going round lines 0, 3, 5, each UART taking a second character, then none ready until the first is out. 25 longwords |
| `tests/mmu/t86_dz_maint.s` | maintenance mode: 7 bits with even parity, 8 bits, 5 bits with odd parity and two stop bits, a receiver off, a break with no effect; the silo alarm at the 16th character; a full silo, the next character waiting in its UART and overrun by another (OVRN). 13 longwords |
| `tests/mmu/t87_dz_intr.s` | the interrupts in maintenance mode: three characters, three receiver interrupts (RDONE for each); SAE: none for RDONE, one at the 16th; the transmitter's for each TRDY (four for three characters). 23 longwords |
| `tests/mmu/t88_dz_line0.s` | line 0 through the bench's null modem: the carrier following DTR, characters out and in at 9600 baud (8 bits, and 7 bits with parity), a break: one character 0 with a framing error. Simulation only. 7 longwords |
| `tests/mmu/t107_dz_lines.s` | lines 1-7 through the bench's null modems: carrier and ring from the other line's DTR and break; a character from every line at once, each pair with its own speed and format; breaks (FE, and PE with odd parity), a character sent during one; a receiver that is off; 200 characters one after another at 19200 baud. Simulation only. 20 longwords |
| `tests/mmu/t89_deuna.s` | the DEUNA as 4.3BSD's and VMS's drivers use it, polled: the port commands and functions they give it, a frame sent and the bench's station's answer received, the status words, the CRC. 47 longwords |
| `tests/mmu/t90_deuna_cmd.s` | its port commands and functions one by one, with what the UG says each refuses; the INTE interlock; the defaults; a Unibus timeout (PCTO); the self-test. The word of memory that can be read |
| `tests/mmu/t91_deuna_io.s` | its rings: packets that wait for a receive buffer, the thirteenth lost; packets in several entries both ways, DRDC, buffers not owned, lengths without TPAD, a packet the wire refuses, LOOP, HDPX, the counters |
| `tests/mmu/t108_uda50.s` | the UDA50 through the adapter, as VMS's driver uses it, with two generated disks: the initialization with its interrupts and the purge/poll test; the units; a read and a write by buffered data paths, with their purges, the write from an odd address with the byte offset; a comparison, equal and not; a write to a read only unit, the replacement control table, a buffer that runs into an invalid map register (IVMR), an odd count, an odd address, a block that there is not; the adapter's initialization. Simulation only. 57 longwords |
| `make -C sim uda` | the UDA50 by itself, with a host that initializes it in every way the port's document has and sends it commands at random, right and wrong, with others under way, and images that change; a model of the server says what each end message, the host's memory and the images must be |
| `make -C sim net` | the DEUNA and its mailbox, random traffic and functions (*The DEUNA's network*) |
| `make -C sim dz` | the DZ11's lines 1-7 and their mailbox, random characters (*The DZ11's terminals*) |
| `tests/net/run.py` | `decvax_net` on a PC's Linux, between network namespaces: `eth0` with and without a `tap`, `wlan0` |
| `tests/net/tty.py` | `decvax_tty` on a PC's Linux: telnet's options, the return key, breaks, the lines taken in turn, a line with modem control, XOFF both ways, sessions cut from either side |
| `tests/mmu/t93_evmqsav.s` | machine checks on non-existent memory by the E-box's references (a BSBB's, PUSHL's and JSB's push, an RSB's pop) and by the I-box's (a MOVL's `-(R6)` write, a TSTL's read): EVMQSAV (the failing address, or for the I-box's the last REI's pop), IVASAV, and what is put back (SP left decremented after a failing push, R6 restored). 20 longwords |
| `tests/mmu/t94_pamacc.s` | a PAMACC write goes to the entry its own <29:20> names, wherever PAMLOC points; PAMLOC selects the entry PAMACC reads; the remapped megabyte reaches its array, and goes back to non-existent. 4 longwords |
| `tests/mmu/t95_brvdma2.s` | a BRRVR read (BR5, polled) while the bench's device does a DATI of 512 words in bursts of 16, asking for the bus again after each (CSR<8>): the vector during the DMA (WC not yet 0), the DMA complete (no NXM, the sum of the words, WC 0, BA), no error. Failed (a machine check) before the fix. 8 longwords |
| `tests/mmu/t97_stx.s` | the console block storage with a generated pack on the bench (`;@ disk2=pattern`): STXCS at power-up; device status (4 with CS, then 1 with the drive's status); a block read (256 answers of 2 with the right words, then 1); a block written as VMB does (256 answers of 2) and as the Supervisor does (255), each read back; abort (3); device status during a write (80), reset (4, then 1); a block beyond the pack (81), function 1 (80); the interrupt through SCB F0 at IPL 14, none without INT ENB. 28 longwords; not on the board, which would write to the pack |
| `tests/mmu/t98_stxwl.s` | the pack write locked (`;@ disk2=pattern:ro`): the drive's status with WL, a write refused (81) at its first request in either order, reads as before. 9 longwords |
| DEC's EDKAX test 16 (SBIA interrupts) and EDCLA (eight tests on the DW780 and the RH780), in the full-system simulation, loaded from the RP07 diagnostics disk | pass, 0 errors (README, *Running the 8600 diagnostics*) |
| DEC's EVCAA (RH780), EVCBA (DW780), EVRHA (RP07), EVDAA (DZ11) and EVDWA (DEUNA), the same way | EVCAA and EVCBA pass; EVRHA but its data tests 28 and 30 (track descriptors and headers: not in the image); EVDAA; EVDWA's port tests, not those that run code in the DEUNA's processor (README, *Running the I/O diagnostics*) |
| DEC's EVDWB and EVDWC (the DEUNA under VMS V4.6), the same way | EVDWB's tests of the packets, 5 to 12, pass; EVDWC, the network's exerciser, talks to the DEUNA of a second simulated VAX through `decvax_net` |
| the rest of `tests/mmu`, `mmutest.bin` (52 tests on the full system), EVKAE | nothing else changed |

These are `noref` tests: the reference simulator gives different results by
design (780 register layout, writes that complete, no PAMM writes, no SBIA
DMA side; its RH780 and RP07 leave out the header words, timing, the silo's
byte alignment and several errors), so the log is checked against the values
DEC's documents give (`tests/mmu/gen/mk_t*.py`). t52 to t54 run with
generated disks on the CPU bench (`;@ disk0=pattern`, see `sim/hpsdisk.h`)
and are left out of the board suite, which cannot know what is mounted; t51
compares DS without MOL and VV for the same reason. t59 needs the bench's
Unibus test device and is left out of the board suite too, as are t83, t95,
t88 and t107 (the bench's null modems on the DZ11's lines), and t108, whose
disks are the bench's. The DZ11's
t85-t87 need nothing outside the core: they run on the board.
`tests/mmu/run.py` now dumps every longword a test checks, so a test cannot
pass without being compared.

## Where the core and the reference simulator differ, on purpose

| | Reference simulator | Core (DEC) |
|---|---|---|
| CNF | 0040 0010 (4 MB) | 0200 0010: the memory separator the console sets for 32 MB |
| CSR after initialization | 6000 0000 | E000 0000, as the console leaves it |
| SBIER, TOADR | 11/780 layout (CRD, RDS, IB bits; TOADR with mode and virtual bits) | 8600 layout |
| a write nothing answers | completes, interrupt at IPL 1D (SCB 60) | machine check |
| the PAMM | fixed | a RAM software can write |
| EHM.STS | 0002 0000, process abort | 4000 0800 |
| EBCS, MSTAT1, MSTAT2 | one value for every case | per case (read/write, fetch, NXM or I/O) |
| EHSR | <05> only | the whole longword |
| MERG | reads 0 | <12:9,5:0>, <8> MAPEN |
| DMA side | quadclear and DMA go straight to memory | the receiver's rules (CSR<29>, memory separator), transaction buffers and their registers, MBox abort of non-memory PAMM codes |
| RH780 | starting a transfer clears SR's status bits (as here); no missed transfer or data late; no maintenance mode | the transfer's status bits cleared by DT GO, software or INIT; MXF, DLT; byte-exact transfers through the silo; maintenance mode (EVCAA) |
| RP07 | header commands move data only; a command to a drive with ERR set is ILF; times counted in instructions; unload takes the drive off line; no microdiagnostics or maintenance cylinders | four header words per sector; the command ignored (RH780 TD 3.3); the RP07's times; unload illegal, microdiagnostics through MR and command 35, the maintenance cylinders in diagnostic mode (EVRHA) |
| DW780's own interrupts | BR5 (IPL 15, SCB 14C) | BR4 (IPL 14, SCB 10C): the first DW780's jumpers |
| DW780 registers | longwords only (others an error confirmation) | reads of any length (TD 3.4.7.2), writes of longwords only (TD 2.9) |
| SBI faults, MAINT, FS | kept and read back, no effect | forced faults detected by every nexus, the fault latch and its interrupt (*SBI faults*) |
| BRRVR | the adapter's request cleared by reading it; a vector only with IFS and BRIE | the adapter's request a level until its cause is cleared; IFS alone polls (TD 2.9.8) |
| CPU references below the I/O page | non-existent (no Unibus memory) | wraparound through the adapter's map (TD 1.9.2) |
| a processor's byte or word modify of a Unibus register | a read and a write (DATI, DATO) | DATIP and DATO: the SBIA's interlock read and write masked (VAX SRM; EVCBA test 38) |
| buffered data paths | DMA straight to memory, the DPR only follows the address | quadword buffers, prefetch, purge (TD 3.3), longword access mode |
| Unibus timing | a reference completes at once; a missing device is a slave sync timeout at once, never a select timeout | the adapter arbitrates for the bus: select timeout after 51.2 us, slave sync timeout after 12.8 us, busy confirmations while a transfer is in progress |
| a second Unibus timeout while SR<1:0> is locked | sets LEB | sets nothing: LEB belongs to the DMA error field (TD 2.9.3) |
| console block storage: the error codes | 80 and 81 decimal (50, 51) | 80 and 81 hexadecimal (Handbook; EDKAX test 18) |
| console block storage: device status | always 4, the CS and the drive's word in turn | 4, then 1 (EDKAX test 18) |
| console block storage: the word before a write request | not taken (only words written during a write) | taken (the Supervisor's order) |
| UDA50 | never asks for a purge; does not compare, whatever the command says; says that it replaces bad blocks itself | the port's purges (its document), the comparisons (MSCP), replacement left to the host |
| DZ11 | CLR at once (reads 0), no maintenance mode, a line found at once, the receive and transmit requests set again by LPR and TCR writes and RBUF reads while their condition holds | the 15 us master clear, maintenance mode, the scanner's 1.9 us, one request for each time a condition becomes true (DC003) |

## Not done yet

- Unibus devices: the DZ11's line 0 has no modem control. The DEUNA has no
  remote boot and no down-line load (see *The DEUNA*). The UDA50 has two of
  its four disks in the OSD, forgets forced errors when an image is taken
  out, and does not run the diagnostics that are programs for its bit slice
  processors (see *The UDA50*).
- The DW780's own power supply (AD PDN, AD PUP), Unibus parity but for the
  data path parity error it makes, CRD and RDTO (nothing on this SBI
  returns them), DMA to SBI I/O space but its own registers (no other
  nexus here takes it), BRRVR full (every read data gets its ACK).
- The RP07's track descriptors and sector headers as data on the platter
  (the image holds data only): the track descriptor commands (65, 75) are
  illegal here, and EVRHA's data tests 28 and 30 fail on them.
- RH780 parity errors with the drives attached (DR<31:29> only act in
  maintenance mode, where the adapter reads back its own lines).
- RP07 errors that need a real platter: data checks and ECC, header compare
  and CRC errors, drive timing, offset magnitudes; a drive's dual port.
- MERG<12> (inhibit DMA) is kept and read back but does not hold DMA off.
- The DMA buffers working in parallel: the receiver takes one command at a
  time, which only a diagnostic timing the SBI could tell.
- The SBI silo itself and the conditional silo comparisons; the SBIA's
  ABus-side parity errors and their forcing (DCR<1>, force quadword data
  DCR<3>), forced TR (MAINT<03:02>), the maintenance ID in CPU transactions
  (MAINT<00>), forced faults on DMA read data, the interlock sequence fault
  of the SBIA's receiver: diagnostics' business (EDKAX and EDCLA do not
  use them).
- SBIA 1 (I/O adapter 1, 2200 0000).

## Files

| File | What |
|---|---|
| `rtl/mister/vax_io.v` | PAMM (three copies), routing to memory, SBIA 0 or non-existent memory, MSTAT2/MEAR; the DMA port and the CPU/DMA arbitration; the SBI: its nexus, their confirmations, interrupt requests and DMA masters |
| `rtl/mister/vax_sbi.v` | SBIA 0: registers, CPU transactions, the receiver (DMA), interrupts |
| `rtl/mister/vax_mba.v` | the RH780: registers, map, the Massbus control path, the data path (silo, DMA), interrupts |
| `rtl/mister/vax_rp07.v` | an RP07: registers, commands, rotation and seeks, its two sector buffers and the SD card requests |
| `rtl/mister/vax_uba.v` | the DW780: registers, the map and data paths (two M10K RAMs), the microsequencer, the adapter as Unibus master, interrupts, initialization and the power fail sequence |
| `rtl/mister/vax_dz11.v` | the DZ11: registers, the eight UARTs (line 0 real), the silo, the scanners, maintenance mode, interrupts |
| `rtl/mister/vax_dzmb.v` | what is at the other end of its lines 1-7: a mailbox in the HPS's DDR3 |
| `rtl/mister/vax_ddrarb.v` | the DDR3 for the two mailboxes, this one and the DEUNA's |
| `tools/net/decvax_tty.c` | the program on MiSTer's Linux with the terminals: telnet sessions |
| `sim/dz_top.v`, `sim/dz_tb.cpp` | the bench of the DZ11 and its terminals' mailbox with random characters |
| `rtl/mister/vax_deuna.v` | the DEUNA: registers, port commands, the port control block's functions, counters, the rings by DMA (transmit polling, receive buffer acquisition, chaining, the packets that wait for a buffer), the address filter, LOOP and HDPX, padding and CRC, the maintenance messages, the frame port |
| `rtl/mister/vax_ethmb.v` | the DEUNA's network: the frame port tied to a mailbox in the HPS's DDR3 |
| `tools/net/decvax_net.c` | the program on MiSTer's Linux that carries the frames between the mailbox and the network |
| `sim/net_top.v`, `sim/net_tb.cpp` | the bench of the DEUNA and the mailbox with random traffic |
| `tests/net/` | the program tried between three network namespaces of a PC |
| `sim/hpsddr.h` | the full-system simulation's DDR3 port, and what stands there for the program |
| `sim/cpu_tb/echo_station.v` | the CPU bench's station on the DEUNA's frame port: every frame back, addresses swapped; type 99-99 refused |
| `sim/ethpeer.h` | the full-system simulation's network: a host at 10.0.2.2 that answers ARP and ping |
| `rtl/mister/vax_uda.v` | the UDA50's hardware: its two registers, the interrupt, DMA, the blocks of its images, the T-11 and its memory |
| `rtl/mister/udafw.s` | its program: the port, the rings, MSCP, the drives; assembled with the terminal's (`vtfw.s`) by `tools/mkudafw.py` into `udafw_lo.hex` and `udafw_hi.hex` |
| `sim/uda_tb.cpp` | its bench: a Unibus, a host, the HPS and a model of the server |
| `sim/cpu_tb/ubdev.v` | the CPU bench's Unibus test device: registers, an interrupt, DMA |
| `sim/hpsdisk.h` | the HPS's side of the block devices for the benches |
| `rtl/vcache.v`, `rtl/mmu.v`, `rtl/mister/vax_cache.v` | byte masks: the aligner makes them, the MMU passes them on, the cache writes only those bytes |
| `rtl/cpu.v` | machine check frame (`mc_frame`), EHSR, MERG, the double error halt, the SBIA interrupt level |
| `rtl/ucode.def` | `intrq_hw`, `intrq_io` (vector register read), `mcheck` (frame) |
| `tests/mmu/t47_sbia.s` to `t59_ubdev.s`, `gen/mk_t*.py`, `gen/explog.py`; `t83`, `t85`-`t88`, `t93`-`t95`, `t108` | the tests and their expected values |
