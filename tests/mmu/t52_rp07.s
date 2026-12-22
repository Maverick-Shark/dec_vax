; t52_rp07 - an RP07 on the RH780 (unit 0 with an image, unit 1 without),
; its registers and positioning commands (EK-RP056-MM-01 2.3, 2.4.1.3,
; table 2-1; the RP07's register fields from DEC's TOPS-20 RP07 support):
;
;   - DS after processor initialization: MOL, DPR, DRY (no VV: the pack
;     has not been acknowledged); a drive clear sets VV (the RP07's media
;     are fixed: DEC's EVRHA expects it), pack acknowledge too;
;   - read-in preset: VV, DA and DC 0, OF<12:10> (FMT, ECI, HCI) cleared;
;   - a seek: PIP while it runs, CS1<GO>; ATA (and the adapter's SR<16>)
;     when it is over, CC the new cylinder; AS clears ATA;
;   - a register written while the drive positions: RMR, ERR, ATA at once,
;     the seek goes on; a command while ERR is set is ignored; drive clear;
;   - invalid addresses (cylinder 630, sector 50): IAE; an illegal function
;     (041): ILF; with the error there, ATA cleared by AS comes back when a
;     register is written (EK-RP056-MM-01 3.3.1), and the command is not
;     done;
;   - search: ATA when the sector comes under the heads (LA shows it);
;     recalibrate (cylinder 0), offset (OM) and return to centerline, a
;     seek in offset mode returns to centerline;
;   - a seek to the cylinder the heads are on ends at once;
;   - diagnostic mode (MR<15>): the maintenance cylinders 630-632 (DEC's
;     DFRPN 3.23), drive clear ends it (DFRPN test 12);
;   - microdiagnostic (035): GO while the routine runs, then ATA and its
;     error code in ER2<7:0>, no composite error; the communication
;     wrapback (routine 7E) returns its parameter (EVRHA test 25), a
;     routine run on a drive with no faults returns 0;
;   - a drive with no image: UNS; unload (03): an illegal function on the
;     RP07, whose disks are fixed (DEC's EVRHA decodes it so);
;   - an error cleared by writing ER1, after AS cleared ATA: no ATA (what
;     NetBSD's interrupt routine does); an error written into ER1: ATA.
;
; Drive register reads return SR<31:16> too: SR<16> (attention) is the
; Massbus ATTN line, there while a drive's ATA is set. Expected values:
; tests/mmu/gen/mk_t52.py.
;@ noref
;@ rtl=18000:00001180,18004:000011C0,18008:000011C0,1800C:00009C00,18010:00008000,18014:00000000
;@ rtl=18018:00000000,1801C:000011C0,18020:00003140,18024:00000805,18028:000191C0,1802C:00010064
;@ rtl=18030:00010001,18034:000011C0,18038:00000000,1803C:0001F140,18040:00010004,18044:00010000
;@ rtl=18048:00010258,1804C:0001D1C0,18050:0001D1C0,18054:00010258,18058:00000000,1805C:000011C0
;@ rtl=18060:0001D1C0,18064:00010400,18068:00010258,1806C:00010400,18070:00010001,18074:0001D1C0
;@ rtl=18078:000051C0,1807C:0001D1C0,18080:00010258,18084:00010640,18088:000191C0,1808C:00010000
;@ rtl=18090:000191C0,18094:000191C1,18098:000191C0,1809C:000191C0,180A0:0001000A,180A4:000191C0
;@ rtl=180A8:00010278,180AC:00010400,180B0:00000000,180B4:00010400,180B8:0000081D,180BC:00001140
;@ rtl=180C0:000191C0,180C4:0001005A,180C8:000100A5,180CC:00010000,180D0:00002400,180D4:00000180
;@ rtl=180D8:00014000,180DC:0001C180,180E0:00010002,180E4:00000000,180E8:00010001,180EC:0001D1C0
;@ rtl=180F0:000011C0,180F4:0001D1C0,180F8:00018000,180FC:000011C0,18100:00000000,18104:00000000
;@ board=skip
;@ disk0=pattern
;@ clocks=8000000
LOG	= ^x18000
SCBB	= ^x11
MBA	= ^x20010000
CR	= MBA+^x04
SR	= MBA+^x08
D0	= MBA+^x400		; unit 0: register n at + 4 * n
D1	= MBA+^x480
CS1	= ^x00
DS	= ^x04
ER1	= ^x08
MR	= ^x0C
AS	= ^x10
DA	= ^x14
LA	= ^x1C
OF	= ^x24
DC	= ^x28
CC	= ^x2C
ER2	= ^x30

	.org	^x1000
start:	movl	#^xE000, sp
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	movl	#D0, r10

; ---------------------------------------- after initialization
	movl	DS(r10), (r11)+		; 00001180: MOL DPR DRY
	movl	#^x09, CS1(r10)		; drive clear (011)
	movl	DS(r10), (r11)+		; 000011C0: VV
	movl	#^x13, CS1(r10)		; pack acknowledge (023)
	movl	DS(r10), (r11)+		; 000011C0: VV
	movl	#^x9C00, OF(r10)	; CMO FMT ECI HCI
	movl	OF(r10), (r11)+		; 00009C00
	movl	#^x0101, DA(r10)
	movl	#5, DC(r10)
	movl	#^x11, CS1(r10)		; read-in preset (021)
	movl	OF(r10), (r11)+		; 00008000
	movl	DA(r10), (r11)+		; 0
	movl	DC(r10), (r11)+		; 0
	movl	DS(r10), (r11)+		; 000011C0

; --------------------------------------------------------- a seek
	movl	#100, DC(r10)
	movl	#^x05, CS1(r10)		; seek (05)
	movl	DS(r10), (r11)+		; 00003140: PIP, not DRY
	movl	CS1(r10), (r11)+	; 00000805: DVA, seek, GO
	jsb	wrdy
	movl	DS(r10), (r11)+		; 000191C0: ATA, SR<16>
	movl	CC(r10), (r11)+		; 00010064
	movl	AS(r10), (r11)+		; 00010001
	jsb	clra
	movl	DS(r10), (r11)+		; 000011C0
	movl	@#SR, (r11)+		; 0

; ------------------------- a register written during a seek: RMR
	movl	#600, DC(r10)
	movl	#^x05, CS1(r10)
	movl	#^x0101, DA(r10)	; refused
	movl	DS(r10), (r11)+		; 0001F140: ATA ERR PIP
	movl	ER1(r10), (r11)+	; 00010004: RMR
	movl	DA(r10), (r11)+		; 00010000: not written
	jsb	wrdy			; the seek goes on
	movl	CC(r10), (r11)+		; 00010258
	movl	DS(r10), (r11)+		; 0001D1C0
	clrl	DC(r10)
	movl	#^x05, CS1(r10)		; ERR: ignored
	movl	DS(r10), (r11)+		; 0001D1C0: no PIP
	movl	CC(r10), (r11)+		; 00010258
	movl	#^x09, CS1(r10)		; drive clear (011)
	movl	ER1(r10), (r11)+	; 0: ATA and SR<16> cleared
	movl	#^x10000, @#SR
	movl	DS(r10), (r11)+		; 000011C0

; ------------------------------------------ invalid address, function
	movl	#630, DC(r10)
	movl	#^x05, CS1(r10)
	movl	DS(r10), (r11)+		; 0001D1C0: ATA ERR
	movl	ER1(r10), (r11)+	; 00010400: IAE
	movl	CC(r10), (r11)+		; 00010258: no motion
	movl	#^x09, CS1(r10)
	movl	#^x10000, @#SR
	movl	#600, DC(r10)
	movl	#50, DA(r10)		; sector 50
	movl	#^x05, CS1(r10)
	movl	ER1(r10), (r11)+	; 00010400
	movl	#^x09, CS1(r10)
	movl	#^x10000, @#SR
	movl	#^x21, CS1(r10)		; function 041
	movl	ER1(r10), (r11)+	; 00010001: ILF
	movl	DS(r10), (r11)+		; 0001D1C0
	jsb	clra			; ATA off, the error stays
	movl	DS(r10), (r11)+		; 000051C0
	movl	#^x11, CS1(r10)		; read-in preset: refused, ATA again
	movl	DS(r10), (r11)+		; 0001D1C0
	movl	DC(r10), (r11)+		; 00010258: not done
	movl	#^x09, CS1(r10)
	movl	#^x10000, @#SR

; ---------------------------------------------------------- search
	movl	#25, DA(r10)		; DC = CC: no seek
	movl	#^x19, CS1(r10)		; search (031)
	jsb	wrdy
	movl	LA(r10), (r11)+		; 00010640: sector 25 under the heads
	movl	DS(r10), (r11)+		; 000191C0
	jsb	clra
	clrl	DA(r10)

; ---------------------- recalibrate, offset, return to centerline
	movl	#^x07, CS1(r10)		; recalibrate (07)
	jsb	wrdy
	movl	CC(r10), (r11)+		; 00010000
	movl	DS(r10), (r11)+		; 000191C0
	jsb	clra
	movl	#^x0D, CS1(r10)		; offset (015)
	jsb	wrdy
	movl	DS(r10), (r11)+		; 000191C1: OM
	jsb	clra
	movl	#^x0F, CS1(r10)		; return to centerline (017)
	jsb	wrdy
	movl	DS(r10), (r11)+		; 000191C0
	jsb	clra
	movl	#^x0D, CS1(r10)
	jsb	wrdy
	jsb	clra
	movl	#10, DC(r10)
	movl	#^x05, CS1(r10)		; a seek in offset mode
	jsb	wrdy
	movl	DS(r10), (r11)+		; 000191C0: back on centerline
	movl	CC(r10), (r11)+		; 0001000A
	jsb	clra
	movl	#^x05, CS1(r10)		; where the heads are: at once
	jsb	wrdy
	movl	DS(r10), (r11)+		; 000191C0
	jsb	clra

; ------------------------------- diagnostic mode, microdiagnostics
	movl	#^x8000, MR(r10)	; diagnostic mode
	movl	#632, DC(r10)		; the last maintenance cylinder
	movl	#^x05, CS1(r10)
	jsb	wrdy
	movl	CC(r10), (r11)+		; 00010278
	jsb	clra
	movl	#633, DC(r10)		; past it: IAE
	movl	#^x05, CS1(r10)
	movl	ER1(r10), (r11)+	; 00010400
	movl	#^x09, CS1(r10)		; drive clear: diagnostic mode off
	movl	#^x10000, @#SR
	movl	MR(r10), (r11)+		; 00000000
	movl	#630, DC(r10)		; a maintenance cylinder: IAE now
	movl	#^x05, CS1(r10)
	movl	ER1(r10), (r11)+	; 00010400
	movl	#^x09, CS1(r10)
	movl	#^x10000, @#SR
	movl	#^xFE5A, MR(r10)	; the communication wrapback, 5A
	movl	#^x1D, CS1(r10)		; microdiagnostic (035)
	movl	CS1(r10), (r11)+	; 0000081D: GO
	movl	DS(r10), (r11)+		; 00001140: not ready
	jsb	wrdy
	movl	DS(r10), (r11)+		; 000191C0: ATA, no ERR
	movl	ER2(r10), (r11)+	; 0001005A
	jsb	clra
	movl	#^xFEA5, MR(r10)	; again, no drive clear between
	movl	#^x1D, CS1(r10)
	jsb	wrdy
	movl	ER2(r10), (r11)+	; 000100A5
	jsb	clra
	movl	#^xA400, MR(r10)	; routine 24 (PROM check): no fault
	movl	#^x1D, CS1(r10)
	jsb	wrdy
	movl	ER2(r10), (r11)+	; 00010000
	jsb	clra
	movl	#^x09, CS1(r10)		; drive clear: MR<15> cleared
	movl	MR(r10), (r11)+		; 00002400
	clrl	MR(r10)

; ----------------------------------------- unit 1: no image
	movl	#D1, r10
	movl	DS(r10), (r11)+		; 00000180
	movl	#^x05, CS1(r10)
	movl	ER1(r10), (r11)+	; 00014000: UNS
	movl	DS(r10), (r11)+		; 0001C180
	movl	AS(r10), (r11)+		; 00010002: unit 1's bit
	movl	#^x09, CS1(r10)
	movl	#^x10000, @#SR
	movl	AS(r10), (r11)+		; 0

; ---------------------------------------------------------- unload
	movl	#D0, r10
	movl	#^x03, CS1(r10)		; unload (03): illegal
	movl	ER1(r10), (r11)+	; 00010001: ILF
	movl	DS(r10), (r11)+		; 0001D1C0: still on line
	jsb	clra			; ATA off
	clrl	ER1(r10)		; and the error
	movl	DS(r10), (r11)+		; 000011C0: no ATA, no ERR
	movl	#^x8000, ER1(r10)	; an error written (DCK)
	movl	DS(r10), (r11)+		; 0001D1C0
	movl	ER1(r10), (r11)+	; 00018000
	movl	#1, @#CR		; INIT
	movl	DS(r10), (r11)+		; 000011C0
	movl	@#SR, (r11)+		; 0
	movl	r9, (r11)+
	halt

; wait for the drive at R10 to be ready (DRY), at most 10000 polls
wrdy:	movl	#10000, r1
wrdy1:	movl	DS(r10), r0
	bitl	#^x80, r0
	bneq	wrdy2
	sobgtr	r1, wrdy1
	movl	#^xDEAD, r9
	halt
wrdy2:	rsb

; clear the drive's attention (AS; SR<16> goes with it, the SR write
; does nothing)
clra:	movl	#1, AS(r10)
	movl	#^x10000, @#SR
	rsb

	.align	4
unexp:	movl	#^xBAD, r9
	halt
