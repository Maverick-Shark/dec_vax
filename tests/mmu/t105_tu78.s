; t105_tu78 - the TM78 tape formatter and its TU78 transports on the second
; RH780 (rtl/mister/vax_tm78.v; TM78 User's Guide): what tests/tape, with its
; random commands, leaves out.
;
;   - the drive type, TM RDY;
;   - a tape chosen in the OSD while the program runs (transport 0, at clock
;     600000; there is none on 1): interrupt code 17, through SCB 164 at IPL
;     15;
;   - SENSE on both transports, given one after the other: two interrupts,
;     the second one when the first one's ATN has been cleared; and on a
;     transport that is not there;
;   - a register that does not exist: ILR, no NED; Massbus INIT clears it;
;   - HOLD: a command waits for it to go;
;   - a record of 65536 characters (byte count 0), written and read back;
;   - a transfer with a page that is not valid: the adapter stops it, 22
;     (retry), the tape before the record again;
;   - EXC while writing: the record is not on the tape;
;   - a data transfer command's code where non-data commands go (30, failure
;     code 01) and the other way round;
;   - the formatter's memory, held: the revisions of its ROMs, as VMS reads
;     them.
;@ noref
;@ tape0=blank:600@600000
;@ rtl=18000:0000C441,18004:00008000,18008:00000015,1800C:0000000F,18010:00000000
;@ rtl=18014:00000001,18018:0000E480,1801C:00002001,18020:00000101,18024:00004080,18028:00002002
;@ rtl=1802C:00000201,18030:00000000,18034:00000000,18038:00009000,1803C:00000000,18040:00008000
;@ rtl=18044:00008300,18048:00000000,1804C:00000006,18050:00002000,18054:00000101,18058:00000000
;@ rtl=1805C:00000000,18060:00002000,18064:00000101,18068:00000000,1806C:00000000
;@ rtl=18070:00003090,18074:00000112,18078:00000080,1807C:00001000,18080:0000E480
;@ rtl=18084:00003090,18088:00000112,1808C:0000040D,18090:0000E480
;@ rtl=18094:0000050D,18098:00000418,1809C:00000518
;@ rtl=180A0:00008303,180A4:65642383,180A8:00008300,180AC:00000100,180B0:0000C0DE
;@ board=skip
;@ clocks=40000000
LOG	= ^x18000
SCBB	= ^x11
IPL	= ^x12
MBB	= ^x20012000
CR	= MBB+^x04
SR	= MBB+^x08
VAR	= MBB+^x0C
BCR	= MBB+^x10
MAP	= MBB+^x800
D0	= MBB+^x400
CS	= ^x00
ER	= ^x04
CA	= ^x08
AS	= ^x10
BC	= ^x14
DT	= ^x18
DS	= ^x1C
SN	= ^x20
NER	= ^x2C
NCS	= ^x30
IA	= ^x40
ID	= ^x44
BAD	= ^x48			; register 22 (octal)

	.org	^x1000
start:	movl	#^xE000, sp
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	movab	h164+1, @#^x164
	mtpr	#0, #SCBB
	movl	#LOG, r11
	movl	#D0, r10
	movl	#1, @#CR
	clrl	r0			; map: 128 KB from 40000
	movl	#^x80000200, r1
mfill:	movl	r1, @#MAP[r0]
	incl	r1
	aoblss	#256, r0, mfill
	bicl3	#^xFFFF0000, DT(r10), (r11)+	; C441
rdy:	bicl3	#^xFFFF0000, ID(r10), r0
	bgeq	rdy2
rdy2:	bbc	#15, r0, rdy
	movl	r0, (r11)+		; 8000

; ------------------------------------- a tape put on, and its interrupt
	movl	#4, @#CR		; IE
	clrl	r9
	mtpr	#1, #IPL
wint:	tstl	r9
	beql	wint			; logs IPL 15, NER 0F (17), CR's IE off
	mtpr	#^x1F, #IPL
	clrl	(r11)+

; ------------------------------------------- SENSE on three transports
	movl	#^x109, NCS(r10)
	movl	#^x109, NCS+4(r10)
	jsb	atn
	movl	r0, (r11)+		; 0001: transport 0, done
	bicl3	#^xFFFF0000, DS(r10), (r11)+	; E480
	bicl3	#^xFFFF0000, SN(r10), (r11)+	; 2001
	movl	#1, AS(r10)
	jsb	atn
	movl	r0, (r11)+		; 0101: transport 1
	bicl3	#^xFFFF0000, DS(r10), (r11)+	; 4080: no tape
	bicl3	#^xFFFF0000, SN(r10), (r11)+	; 2002
	movl	#1, AS(r10)
	movl	#^x109, NCS+8(r10)
	jsb	atn
	movl	r0, (r11)+		; 0201
	bicl3	#^xFFFF0000, DS(r10), (r11)+	; 0
	bicl3	#^xFFFF0000, SN(r10), (r11)+	; 0
	movl	#1, AS(r10)

; -------------------------------------------------- no such register
	movl	#-1, @#SR
	movl	BAD(r10), r0
	bicl3	#^xFFFF0000, ID(r10), (r11)+	; 9000: ILR
	bicl3	#^xFFFBFFFF, @#SR, (r11)+	; NED: 0
	movl	#1, @#CR
rdy3:	bicl3	#^xFFFF0000, ID(r10), r0
	bbc	#15, r0, rdy3
	movl	r0, (r11)+		; 8000

; ---------------------------------------------------------------- HOLD
	movl	#^x100, ID(r10)
	bicl3	#^xFFFF0000, ID(r10), (r11)+	; 8300: HLDA, HOLD
	movl	#^x103, NCS(r10)	; a no-op
	movl	#2000, r1
hwait:	sobgtr	r1, hwait
	bicl3	#^xFFFF0000, AS(r10), (r11)+	; 0
	clrl	ID(r10)
	jsb	atn
	movl	r0, (r11)+		; 0006
	movl	#1, AS(r10)

; ------------------------------------------------- 65536 characters
	movl	#^x40000, r1
	movl	#^x12345678, r2
	movl	#^x4000, r3
pat:	movl	r2, (r1)+
	mull2	#69069, r2
	incl	r2
	sobgtr	r3, pat
	movl	#4, CA(r10)		; one record
	clrl	BC(r10)
	clrl	@#BCR
	clrl	@#VAR
	movl	#^x33, CS(r10)		; write, GCR (63)
	jsb	wdt
	movl	@#SR, (r11)+		; 2000
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0101
	bicl3	#^xFFFF0000, CA(r10), (r11)+	; 0
	movl	@#BCR, (r11)+		; 0
	movl	#^x107, NCS(r10)	; rewind
	jsb	atn			; 07, and then
	movl	#1, AS(r10)
	jsb	atn			; 01
	movl	#1, AS(r10)
	movl	#4, CA(r10)
	clrl	BC(r10)
	clrl	@#BCR
	movl	#^x10000, @#VAR
	movl	#^x39, CS(r10)		; read (71)
	jsb	wdt
	movl	@#SR, (r11)+		; 2000
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0101
	bicl3	#^xFFFF0000, BC(r10), (r11)+	; 0
	movl	#^x40000, r1
	movl	#^x50000, r2
	movl	#^x4000, r3
	clrl	r4
cmp:	cmpl	(r1)+, (r2)+
	beql	cmp2
	incl	r4
cmp2:	sobgtr	r3, cmp
	movl	r4, (r11)+		; 0 longwords differ

; ------------------------------------- the adapter stops a read (INVMAP)
	movl	#^x107, NCS(r10)
	jsb	atn
	movl	#1, AS(r10)
	jsb	atn
	movl	#1, AS(r10)
	clrl	@#MAP+^x20		; page 8
	movl	#4, CA(r10)
	clrl	BC(r10)
	clrl	@#BCR
	clrl	@#VAR
	movl	#^x39, CS(r10)
	jsb	wdt
	movl	@#SR, (r11)+		; 3090: aborted, INVMAP, MBEXC
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0112: retry
	bicl3	#^xFFFFFF7F, @#SR, (r11)+	; 80: MBEXC
	bicl3	#^x1FF, @#VAR, (r11)+	; 1000: the page
	movl	#-1, @#SR
	movl	#^x109, NCS(r10)
	jsb	atn
	movl	#1, AS(r10)
	bicl3	#^xFFFF0000, DS(r10), (r11)+	; E480: at the beginning

; ------------------------------------- and a write: nothing is recorded
	movl	#4, CA(r10)
	clrl	BC(r10)
	clrl	@#BCR
	clrl	@#VAR
	movl	#^x33, CS(r10)
	jsb	wdt
	movl	@#SR, (r11)+		; 3090
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0112
	movl	#^x111, NCS(r10)	; space forward one record: blank tape
	jsb	atn
	movl	#1, AS(r10)
	movl	r0, (r11)+		; 040D: not capable, 01
	movl	#^x109, NCS(r10)
	jsb	atn
	movl	#1, AS(r10)
	bicl3	#^xFFFF0000, DS(r10), (r11)+	; E480

	movl	#4, CA(r10)		; a read of the blank tape
	movl	#100, BC(r10)
	movl	#-100, @#BCR
	clrl	@#VAR
	movl	#^x39, CS(r10)
	jsb	wdt
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 050D

; ---------------------------------------------- commands out of place
	movl	#^x139, NCS(r10)	; a read as a non-data command
	jsb	atn
	movl	#1, AS(r10)
	movl	r0, (r11)+		; 0418: TM fault A, 01
	movl	#^x07, CS(r10)		; a rewind as a data transfer
	movl	#200, r1
w3:	sobgtr	r1, w3
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0518

; -------------------------------------------------- the ROMs' revisions
	movl	#^x100, ID(r10)		; HOLD
	movl	#^x7FE, r1
	clrl	r2
	movl	#8, r3
revs:	movl	r1, IA(r10)
	bicl3	#^xFFFF0000, ID(r10), r0
	ashl	#4, r2, r2
	bicl3	#^xFFFFFFF0, r0, r4
	bisl2	r4, r2
	addl2	#^x800, r1
	sobgtr	r3, revs
	movl	r0, (r11)+		; 8303
	movl	r2, (r11)+		; 65642383
	movl	#^x100, IA(r10)
	bicl3	#^xFFFF0000, ID(r10), (r11)+	; 8300
	bicl3	#^xFFFF0000, IA(r10), (r11)+	; 0100
	clrl	ID(r10)
	movl	#^xC0DE, (r11)+
	halt

; wait for ATN: NER in R0
atn:	movl	#3000000, r1
atn1:	bicl3	#^xFFFF0000, AS(r10), r0
	bneq	atn2
	sobgtr	r1, atn1
	movl	#^xDEAD0001, (r11)+
	halt
atn2:	bicl3	#^xFFFF0000, NER(r10), r0
	rsb

; wait for the end of a data transfer
wdt:	movl	#4000000, r1
wdt1:	tstl	@#SR
	bgeq	wdt2
	sobgtr	r1, wdt1
	movl	#^xDEAD0002, (r11)+
	halt
wdt2:	rsb

	.align	4
h164:	mfpr	#IPL, (r11)+		; 15
	bicl3	#^xFFFF0000, NER+D0, (r11)+	; 000F
	movl	#1, @#D0+AS
	clrl	@#CR
	incl	r9
	rei
	.align	4
unexp:	movl	#^xBAD0BAD0, (r11)+
	halt
