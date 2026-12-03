; t87_dz_intr - the DZ11's interrupts (EK-DZ110-UG-002, EK-DZ110-TM-002),
; through the DW780 (IFS and BRIE: IPL 15, SCB 14C, the vector from BRRVR 5),
; in maintenance mode:
;
;   - the receiver, RIE without SAE: an interrupt "each time a character
;     appears at the silo output" - three characters in the silo, three
;     interrupts, each handler reading one (RDONE clears with the read and
;     sets again when the next character reaches the output);
;   - the receiver with SAE: no interrupt for RDONE, one when the 16th
;     character sets SA; reading RBUF clears SA (and its count);
;   - the transmitter, TIE: an interrupt each time TRDY sets - the handler
;     gives line 1 the characters 3, 2, 1, then disables it: four
;     interrupts (the second right away: the UART's holding register is
;     free as soon as the first character goes to the shift register).
;
; Waits are counted in character times of line 2 (its receiver off), at
; 9600 baud. The reference simulator's DZ11 has no maintenance mode
; (noref).
;@ noref
;@ rtl=18000:000000C0,18004:00008131,18008:000000C0,1800C:00008333,18010:000000C0
;@ rtl=18014:00008434,18018:00000003,1801C:00000000,18020:00000000,18024:000000C0
;@ rtl=18028:00008040,1802C:00000001,18030:0000000F,18034:00000000,18038:000000C4
;@ rtl=1803C:000000C4,18040:000000C4,18044:000000C4,18048:00000004,1804C:00008103
;@ rtl=18050:00008102,18054:00008101,18058:00000000
;@ clocks=40000000
LOG	= ^x18000
SCBB	= ^x11
IPL	= ^x12
UBA	= ^x20006000
UACR	= UBA+^x04
BRRVR	= UBA+^x30
DZ	= ^x2013E040		; Unibus 760100
CSR	= DZ
RBUF	= DZ+2
LPR	= DZ+2
TCR	= DZ+4
TDR	= DZ+6

	.org	^x1000
start:	movl	#^xE000, sp
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	movab	h14c+1, @#^x14C		; TR 3, BR5: IPL 15
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	clrl	r7
	movw	#^x10, @#CSR
	jsb	clrwait
	clrw	@#TCR

; ------------------------------------------- the receiver, RIE
	movw	#^x1E19, @#LPR		; lines 1, 3, 4: RCVR ON, 9600, 8 bits
	movw	#^x1E1B, @#LPR
	movw	#^x1E1C, @#LPR
	movw	#^x0E1A, @#LPR		; line 2: the clock
	movl	#^x1A, r6		; one character on each of 1, 3, 4
	movw	r6, @#TCR		; (enabled before MSE: the scanner
	movw	#^x0068, @#CSR		; starts at line 0, so 1, 3, 4 in turn)
	movl	#3, r3
r1:	jsb	trdyw
	jsb	tline
	addb3	#^x30, r0, @#TDR	; "1", "3", "4"
	bbcc	r0, r6, r2
r2:	movw	r6, @#TCR
	sobgtr	r3, r1
	jsb	wait			; all three in the silo
	movl	#^x60, @#UACR		; IFS, BRIE
	clrl	r5
	mtpr	#^x14, #IPL		; C0, 8131; C0, 8333; C0, 8434
	jsb	wait
	mtpr	#^x1F, #IPL
	movl	r5, (r11)+		; 3
	movzwl	@#RBUF, (r11)+		; 0: all three taken

; ------------------------------------------- the receiver, RIE and SAE
	movw	#^x10, @#CSR
	jsb	clrwait
	movw	#^x1E19, @#LPR		; lines 1, 3-7: RCVR ON, 9600, 8 bits
	movw	#^x0E1A, @#LPR		; line 2: the clock
	movw	#^x1E1B, @#LPR
	movw	#^x1E1C, @#LPR
	movw	#^x1E1D, @#LPR
	movw	#^x1E1E, @#LPR
	movw	#^x1E1F, @#LPR
	movw	#^x1068, @#CSR		; SAE, RIE, MSE, MAINT
	clrl	r5
	clrl	r8			; the characters: 40 + r8
	mtpr	#^x14, #IPL
	movl	#15, r3
	jsb	send
	jsb	wait
	movl	r5, (r11)+		; 0: no interrupt for 15
	movl	#1, r3
	jsb	send			; the 16th: C0, and the handler reads
					; the first, 40 (on whichever line the
					; scanner took first: 0000xx40)
	jsb	wait
	mtpr	#^x1F, #IPL
	bicl2	#^x700, -4(r11)		; the line left out: 00008040
	movl	r5, (r11)+		; 1
	clrl	r3			; the 15 left, polled
	movl	#15, r2
q1:	jsb	rbufw
	tstw	r0
	bgeq	q2
	incl	r3
q2:	sobgtr	r2, q1
	movl	r3, (r11)+		; 0000000F
	movzwl	@#RBUF, (r11)+		; 0: the silo empty

; ------------------------------------------- the transmitter, TIE
	movw	#^x10, @#CSR
	jsb	clrwait
	movw	#^x1E19, @#LPR		; line 1: RCVR ON, 9600, 8 bits
	movw	#^x4028, @#CSR		; TIE, MSE, MAINT
	clrl	r5
	movl	#3, r7			; the handler sends 3, 2, 1
	mtpr	#^x14, #IPL
	movw	#^x02, @#TCR		; line 1: C4, C4, C4, C4
	movl	#20000, r1
x1:	tstw	@#TCR			; until the handler disables it
	beql	x2
	sobgtr	r1, x1
	movl	#^xC5, r9
x2:	mtpr	#^x1F, #IPL
	movl	r5, (r11)+		; 4
	jsb	rbufw
	movl	r0, (r11)+		; 00008103
	jsb	rbufw
	movl	r0, (r11)+		; 00008102
	jsb	rbufw
	movl	r0, (r11)+		; 00008101
	clrl	@#UACR
	movw	#^x10, @#CSR
	jsb	clrwait
	clrw	@#TCR
	movl	r9, (r11)+		; 0
	halt

; r3 characters on lines 1, 3-7
send:	movw	#^xFA, @#TCR
s1:	jsb	trdyw
	addb3	#^x40, r8, @#TDR
	incl	r8
	sobgtr	r3, s1
	clrw	@#TCR
	rsb

; three character times at least, on line 2 (its receiver off): what was
; sent is in the silo by then
wait:	movw	#^x04, @#TCR
	movl	#5, r10
w1:	jsb	trdyw
	clrb	@#TDR
	sobgtr	r10, w1
	clrw	@#TCR
	rsb

tline:	movzwl	@#CSR, r0
	extzv	#8, #3, r0, r0
	rsb

rbufw:	movl	#20000, r1
rw1:	tstb	@#CSR
	blss	rw2
	sobgtr	r1, rw1
	movl	#^xC4, r9
	clrl	r0
	rsb
rw2:	movzwl	@#RBUF, r0
	rsb

clrwait:
	clrl	r4
cw1:	incl	r4
	bitw	#^x10, @#CSR
	beql	cw2
	cmpl	r4, #100000
	blss	cw1
	movl	#^xC1, r9
cw2:	rsb

trdyw:	movl	#20000, r1
tw1:	tstw	@#CSR
	blss	tw2
	sobgtr	r1, tw1
	movl	#^xC2, r9
tw2:	rsb

; BR5: the receiver reads one character, the transmitter sends the next
; (r7: how many are left) or disables the line
	.align	4
h14c:	movl	@#BRRVR+4, r0
	movl	r0, (r11)+		; the vector
	incl	r5
	cmpl	r0, #^xC0
	bneq	h1
	movzwl	@#RBUF, (r11)+
	rei
h1:	cmpl	r0, #^xC4
	bneq	h3
	tstl	r7
	beql	h2
	movb	r7, @#TDR
	decl	r7
	rei
h2:	clrw	@#TCR
h3:	rei

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	halt
