; t99_mbamm - the RH780's maintenance mode (EK-RH780-TD-001 2.2.6, 3.6.2,
; 3.6.3, 3.6.6, 4.4, 4.5.2-4.5.4, tables 3-5 to 3-7, 4-3, 4-4), the way
; DEC's RH780 diagnostic EVCAA exercises it:
;
;   - INIT clears DR<16:8>, the drive, register and direction (CTOD) of the
;     last drive register access;
;   - maintenance mode: FAIL; a drive register write and a read: no drive
;     answers (no NED), the read returns the adapter's own control lines,
;     the data written; DR shows DS, RS and CTOD;
;   - DR<27> (SCLK) echoed as WCLK (DR<18>);
;   - a read command: RUN (DR<19>); OCC (DR<25>); CR<1> (abort): RUN
;     negated, EXC; EBL (DR<26>): DT ABORTED, DT COMP and Massbus exception
;     (the abort's own EXC), EXC gone;
;   - a write of 8 bytes, 4 SCLKs: the MDIB (DR<7:0>, <23> the byte) takes
;     each word sent; EBL: DT COMP;
;   - a read of 4 bytes: the data lines still hold the last word sent;
;   - a write of 64 bytes and no SCLK: the SBI byte counter 24 bytes ahead
;     (silo and data output buffer);
;   - DR<31> (data parity inverted) on the third word of a read: data
;     parity error, the transfer aborted, its silo emptied into memory;
;   - DR<30> (control parity inverted): a drive register read, control
;     parity error;
;   - DR<29> (map parity inverted) as a map register is written: a write
;     through it, map parity error;
;   - read reverse of 4 bytes from page offset 1FF;
;   - DR<24> (ATTN): SR<16>;
;   - a read command and no OCC or SCLK: missed transfer;
;   - a new data transfer command clears the last one's status, but for
;     NRCONF (a write from memory nothing answers: retried, NRCONF, then
;     the interface sequence timeout).
;
; Expected values: tests/mmu/gen/mk_t99.py.
;@ noref
;@ rtl=18000:00002600,18004:00000000,18008:00100000,1800C:00112500,18010:00005555,18014:00102500
;@ rtl=18018:00000000,1801C:08142500,18020:00190000,18024:02130000,18028:00003080,1802C:02110000
;@ rtl=18030:02190011,18034:02110077,18038:02910088,1803C:00002000,18040:00000008,18044:00002000
;@ rtl=18048:88778877,1804C:FFC0FFD8,18050:00003080,18054:82130077,18058:000030C0,1805C:02110077
;@ rtl=18060:88778877,18064:00008877,18068:00000000,1806C:00020000,18070:000030A0,18074:00002000
;@ rtl=18078:000001F3,1807C:AABBAABB,18080:00000000,18084:00010000,18088:00000000,1808C:00003100
;@ rtl=18090:80000000,18094:40003082,18098:C0000000,1809C:00000000,180A0:00000000
;@ clocks=4000000
LOG	= ^x18000
SCBB	= ^x11
MBA	= ^x20010000
CR	= MBA+^x04
SR	= MBA+^x08
VAR	= MBA+^x0C
BCR	= MBA+^x10
DR	= MBA+^x14
MAP	= MBA+^x800
D0	= MBA+^x400
D1	= MBA+^x480
IMDPG	= ^x80000000
IMCPG	= ^x40000000
IMAPP	= ^x20000000
SCLK	= ^x08000000
EBL	= ^x04000000
OCC	= ^x02000000
ATTN	= ^x01000000
MDSEL	= ^x00800000
RD	= ^x39			; read data
RDR	= ^x3F			; read reverse
WR	= ^x31			; write data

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
	movl	#^x20000, r0		; pages 100-103: zeros
clr1:	clrl	(r0)+
	cmpl	r0, #^x20800
	blss	clr1
	movl	#^x80000100, @#MAP	; map registers 0-3: pages 100-103
	movl	#^x80000101, @#MAP+4
	movl	#^x80000102, @#MAP+8
	movl	#^x80000103, @#MAP+12
	movl	#^x44332211, @#^x20000
	movl	#^x88776655, @#^x20004

; ------------------------------------------------- INIT and DR<16:8>
	movl	@#D1+^x18, r0		; drive 1 register 6
	movl	@#DR, (r11)+		; 00002600: DS 1, RS 6, CTOD 0
	movl	#1, @#CR		; INIT
	movl	@#DR, (r11)+		; 0

; -------------------------------- maintenance mode: register access
	movl	#8, @#CR
	movl	@#DR, (r11)+		; 00100000: FAIL
	movl	#^x5555, @#D1+^x14	; drive 1 register 5
	movl	@#DR, (r11)+		; 00112500: CTOD, DS 1, RS 5
	movl	@#D1+^x14, (r11)+	; 00005555: the adapter's own lines
	movl	@#DR, (r11)+		; 00102500: CTOD 0, a read
	movl	@#SR, (r11)+		; 0: no NED
	movl	#SCLK, @#DR
	movl	@#DR, (r11)+		; 08142500: WCLK echoes SCLK
	clrl	@#DR

; ---------------------------------- read command, OCC, abort, EBL
	clrl	@#VAR
	movl	#-8, @#BCR
	movl	#RD, @#D0
	movl	@#DR, (r11)+		; 00190000: RUN
	movl	#OCC, @#DR
	movl	#^xA, @#CR		; abort, maintenance mode kept
	movl	@#DR, (r11)+		; 02130000: RUN negated, EXC
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 00003080
	movl	@#DR, (r11)+		; 02110000: EXC gone
	movl	#8, @#CR
	movl	#^x3080, @#SR
	clrl	@#DR

; --------------------------------------- write 8 bytes, the MDIB
	clrl	@#VAR
	movl	#-8, @#BCR
	movl	#WR, @#D0
	movl	#OCC, @#DR
	jsb	pause
	movl	#OCC+SCLK, @#DR		; word 1
	movl	#OCC, @#DR
	movl	@#DR, (r11)+		; 02190011: its low byte
	movl	#OCC+SCLK, @#DR		; words 2-4
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	@#DR, (r11)+		; 02110077: RUN negated at the count
	movl	#OCC+MDSEL, @#DR
	movl	@#DR, (r11)+		; 02910088: the high byte
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 00002000
	movl	@#VAR, (r11)+		; 00000008
	movl	#^x2000, @#SR

; ------------------------------- read 4 bytes: the last word sent
	movl	#^x200, @#VAR		; page 101
	movl	#-4, @#BCR
	movl	#RD, @#D0
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 00002000
	movl	@#^x20200, (r11)+	; 88778877
	movl	#^x2000, @#SR

; ---------------------------- write 64 bytes, no SCLK: SBC 24 ahead
	clrl	@#VAR
	movl	#-64, @#BCR
	movl	#WR, @#D0
	movl	#OCC, @#DR
	jsb	pause
	movl	@#BCR, (r11)+		; FFC0FFD8
	movl	#^xA, @#CR		; abort
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 00003080
	movl	#8, @#CR
	movl	#^x3080, @#SR

; ----------------------- data parity: the third word of a read bad
	movl	#^x400, @#VAR		; page 102
	movl	#-16, @#BCR
	movl	#RD, @#D0
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+IMDPG, @#DR
	movl	#OCC+IMDPG+SCLK, @#DR
	movl	#OCC+IMDPG, @#DR
	jsb	pause
	movl	@#DR, (r11)+		; 82130077: EXC, RUN negated
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 000030C0: MDPE
	movl	@#DR, (r11)+		; 02110077: EXC gone
	movl	@#^x20400, (r11)+	; 88778877
	movl	@#^x20404, (r11)+	; 00008877: the third word too
	movl	@#^x20408, (r11)+	; 0
	movl	#^x30C0, @#SR
	clrl	@#DR

; ---------------------------------------- control parity, map parity
	movl	#IMCPG, @#DR
	movl	@#D0+^x14, r0
	movl	@#SR, (r11)+		; 00020000: MCPE
	clrl	@#DR
	movl	#^x20000, @#SR
	movl	#IMAPP, @#DR
	movl	#^x80000103, @#MAP+12	; map register 3, bad parity
	clrl	@#DR
	movl	#^x600, @#VAR
	movl	#-2, @#BCR
	movl	#WR, @#D0
	movl	#OCC, @#DR
	jsb	pause
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 000030A0: MAPPE
	movl	#^x30A0, @#SR
	movl	#^x80000103, @#MAP+12

; ---------------------------- reverse: two words from page offset 1FF
	movl	#^xBBAA, @#^x20600	; first a word to send
	movl	#^x600, @#VAR
	movl	#-2, @#BCR
	movl	#WR, @#D0
	movl	#OCC, @#DR
	jsb	pause
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	#^x2000, @#SR
	movl	#^x1FF, @#VAR
	movl	#-4, @#BCR
	movl	#RDR, @#D0
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+SCLK, @#DR
	movl	#OCC, @#DR
	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 00002000
	movl	@#VAR, (r11)+		; 000001F3
	movl	@#^x201FC, (r11)+	; AABBAABB
	movl	@#^x201F8, (r11)+	; 0
	movl	#^x2000, @#SR
	clrl	@#DR

; ------------------------------------------- ATTN, missed transfer
	movl	#ATTN, @#DR
	movl	@#SR, (r11)+		; 00010000
	clrl	@#DR
	movl	@#SR, (r11)+		; 0
	clrl	@#VAR
	movl	#-4, @#BCR
	movl	#RD, @#D0
	movl	#60000, r1		; until DT BUSY goes
mxf1:	tstl	@#SR
	bgeq	mxf2
	sobgtr	r1, mxf1
	movl	#^xDEAD, r9
mxf2:	movl	@#SR, (r11)+		; 00003100: MXF, DT ABORTED, DT COMP
	movl	#RD, @#D0		; DT GO: the last transfer's status goes
	movl	@#SR, (r11)+		; 80000000
	movl	#9, @#CR		; INIT, maintenance mode kept

; --------------- memory that does not answer: NRCONF, which DT GO keeps
	movl	#^x80100088, @#MAP+16	; map 4: SBI I/O space (2001 1000)
	movl	#^x800, @#VAR
	movl	#-8, @#BCR
	movl	#WR, @#D0
	movl	#OCC, @#DR
	movl	#60000, r1		; until the interface sequence timeout
ist1:	bitl	#2, @#SR
	bneq	ist2
	sobgtr	r1, ist1
	movl	#^xDEAD, r9
ist2:	movl	#OCC+EBL, @#DR
	movl	#OCC, @#DR
	movl	@#SR, (r11)+		; 40003082: NRCONF, ISTMO, aborted
	movl	#RD, @#D0		; DT GO
	movl	@#SR, (r11)+		; C0000000: NRCONF stays
	movl	#1, @#CR		; INIT, maintenance mode off
	movl	@#CR, (r11)+		; 0
	movl	r9, (r11)+		; nothing unexpected
	halt

; about 100 us
pause:	movl	#1000, r1
pause1:	sobgtr	r1, pause1
	rsb

	.align	4
unexp:	movl	#^xBAD, r9
	halt
