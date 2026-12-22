; tape.s - gives the TM78 (rtl/mister/vax_tm78.v, on the RH780 at TR 9) the
; commands of a table and logs what comes back. tests/tape/tapetest.py makes
; the table, works out what must be in the log and compares.
;
; Memory:
;	 1000	this program
;	10000	the table: 8 longwords a command, ended by a 0
;	30000	the log
;	80000	the buffer, 128 KB: the adapter's map registers 0 to 255
;
; Commands (the first longword):
;	0	the end
;	1	a non-data command: 2nd the command register's contents, 3rd the
;		transport. Logged: how many times REWINDING came first, NER, the
;		command register; then a SENSE: DS and SN
;	2	a data transfer: 2nd the function, 3rd CA, 4th BC, 5th the
;		adapter's byte count (negative), 6th VAR. Logged: SR, ER, BC, CA,
;		VAR, BCR
;	3	fill the buffer: 2nd offset, 3rd longwords, 4th the first
;		longword, each next one is 69069 times it plus 1
;	4	a longword all over: 2nd offset, 3rd longwords, 4th it
;	5	a checksum of the buffer: 2nd offset, 3rd longwords. Logged: it
;	6	TM CLR (2nd 0) or Massbus INIT (2nd 1), and wait for TM RDY.
;		Logged: ID
;	7	clear ATN; wait 2nd times 256 rounds of a loop. Logged: AS, NER
;	8	a non-data command that is not waited for (as 1). Nothing logged
;	9	wait for ATN. Logged: AS, NER
SCBB	= ^x11
IPL	= ^x12
MBB	= ^x20012000		; the RH780 at TR 9
CR	= MBB+^x04
SR	= MBB+^x08
VAR	= MBB+^x0C
BCR	= MBB+^x10
MAP	= MBB+^x800
D0	= MBB+^x400		; Massbus unit 0
R_CS	= ^x00
R_ER	= ^x04
R_CA	= ^x08
R_AS	= ^x10
R_BC	= ^x14
R_DS	= ^x1C
R_SN	= ^x20
R_NER	= ^x2C
R_NCS	= ^x30
R_ID	= ^x44
TABLE	= ^x10000
LOG	= ^x30000
BUF	= ^x80000

	.org	^x1000
start:	movl	#^xE000, sp
	clrl	r0
	movab	unexp+1, r1
L1:	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	L1
	mtpr	#0, #SCBB
	movl	#1, @#CR		; INIT
	clrl	r0
	movl	#^x80000400, r1		; map register n: page 400 + n
L2:	movl	r1, @#MAP[r0]
	incl	r1
	aoblss	#256, r0, L2
	movl	#TABLE, r10
	movl	#LOG, r11
	movl	#D0, r9
L3:	bitl	#^x8000, R_ID(r9)	; TM RDY
	beql	L3
loop:	movq	(r10), r0
	movq	8(r10), r2
	movq	16(r10), r4
	addl2	#32, r10
	casel	r0, #0, #9
L4:	.word	done-L4, ndt-L4, dtr-L4, fill-L4, same-L4, sum-L4
	.word	clr-L4, slow-L4, giv-L4, atn-L4
	halt

done:	movl	#^xC0DE, (r11)+
	halt
unexp:	movl	#^xBAD0BAD0, (r11)+	; an exception or interrupt
	halt

; ---------------------------------------------------- non-data commands
ndt:	clrl	r7
	movl	r1, R_NCS(r9)[r2]
L5:	jsb	wait
	cmpb	r0, #7			; rewinding: wait on
	bneq	L6
	incl	r7
	brb	L5
L6:	movl	r7, (r11)+
	movl	r0, (r11)+		; NER
	bicl3	#^xFFFF0000, R_NCS(r9)[r2], (r11)+
	movl	#^x0109, R_NCS(r9)[r2]	; SENSE
	jsb	wait
	bicl3	#^xFFFF0000, R_DS(r9), (r11)+
	bicl3	#^xFFFF0000, R_SN(r9), (r11)+
	brw	loop

giv:	movl	r1, R_NCS(r9)[r2]
	brw	loop

; wait for ATN; r0 the interrupt's NER; ATN cleared
wait:	movl	#4000000, r6
L7:	bicl3	#^xFFFF0000, R_AS(r9), r0
	bneq	L8
	sobgtr	r6, L7
	movl	#^xDEAD0001, (r11)+	; it does not come
	halt
L8:	bicl3	#^xFFFF0000, R_NER(r9), r0
	movl	#1, R_AS(r9)
	rsb

atn:	movl	#4000000, r6
L9:	bicl3	#^xFFFF0000, R_AS(r9), r0
	bneq	L10
	sobgtr	r6, L9
L10:	movl	r0, (r11)+
	bicl3	#^xFFFF0000, R_NER(r9), (r11)+
	movl	#1, R_AS(r9)
	brw	loop

; ------------------------------------------------------- data transfers
dtr:	movl	#-1, @#SR		; the last one's bits
	movl	r2, R_CA(r9)
	movl	r3, R_BC(r9)
	movl	r4, @#BCR
	movl	r5, @#VAR
	movl	r1, R_CS(r9)
	movl	#4000000, r6
L11:	tstl	@#SR
	bgeq	L12
	sobgtr	r6, L11
	movl	#^xDEAD0002, (r11)+	; it does not end
	halt
L12:	bicl3	#^x10000, @#SR, (r11)+	; ATN can come at any time
	bicl3	#^xFFFF0000, R_ER(r9), (r11)+
	bicl3	#^xFFFF0000, R_BC(r9), (r11)+
	bicl3	#^xFFFF0000, R_CA(r9), (r11)+
	movl	@#VAR, (r11)+
	movl	@#BCR, (r11)+
	brw	loop

; ----------------------------------------------------------- the buffer
fill:	movab	@#BUF[r1], r1
L13:	movl	r3, (r1)+
	mull2	#69069, r3
	incl	r3
	sobgtr	r2, L13
	brw	loop

same:	movab	@#BUF[r1], r1
L14:	movl	r3, (r1)+
	sobgtr	r2, L14
	brw	loop

sum:	movab	@#BUF[r1], r1
	clrl	r0
L15:	rotl	#1, r0, r0
	xorl2	(r1)+, r0
	sobgtr	r2, L15
	movl	r0, (r11)+
	brw	loop

; ------------------------------------------------------- initialization
clr:	tstl	r1
	bneq	L16
	movl	#^x4000, R_ID(r9)
	brb	L17
L16:	movl	#1, @#CR
L17:	movl	#4000000, r6
L18:	bicl3	#^xFFFF0000, R_ID(r9), r0
	bitl	#^x8000, r0
	bneq	L19
	sobgtr	r6, L18
L19:	movl	r0, (r11)+
	brw	loop

slow:	movl	#1, R_AS(r9)
	ashl	#8, r1, r1
	beql	L21
L20:	sobgtr	r1, L20
L21:	bicl3	#^xFFFF0000, R_AS(r9), (r11)+
	bicl3	#^xFFFF0000, R_NER(r9), (r11)+
	brw	loop
