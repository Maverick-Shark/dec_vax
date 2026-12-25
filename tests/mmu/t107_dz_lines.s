; t107_dz_lines - the DZ11's lines 1-7 with something at the other end: the
; bench's null modems between lines 1 and 2, 3 and 4, 5 and 6, and line 7's
; to itself (sim/cpu_tb/dz_cables.v; in the core it is vax_dzmb.v that is
; there, and a terminal after it):
;
;   - MSR: a line's carrier is the other's DTR, its ring the other's break;
;   - a character from every line at once, each pair with its own speed and
;     format: 19200 baud and 8 bits, 9600 and 7 bits with even parity, 9600
;     and 8 bits with odd parity, 19200 and 5 bits with two stop bits;
;   - breaks on two lines: one character 0 with a framing error for each,
;     with a parity error too where the parity is odd; a character sent
;     during its line's break does not arrive;
;   - a character for a receiver that is off is lost;
;   - 200 characters one after another at 19200 baud, all there.
;
; The board has no such cables, and the reference simulator's DZ11 has no
; lines in a script: simulation only (noref).
;@ noref
;@ rtl=18000:00000000,18004:00000400,18008:0000D400,1800C:0000D410,18010:000081D2
;@ rtl=18014:000082D1,18018:00008354,1801C:00008453,18020:000085D6,18024:000086D5
;@ rtl=18028:00008717,1802C:00000000,18030:0000A400,18034:0000B600,18038:00000000
;@ rtl=1803C:00000000,18040:000000C8,18044:00000000,18048:00000000,1804C:00000000
;@ board=skip
;@ clocks=30000000
LOG	= ^x18000
TAB	= ^x18100
SCBB	= ^x11
DZ	= ^x2013E040		; Unibus 760100
CSR	= DZ
RBUF	= DZ+2
LPR	= DZ+2
TCR	= DZ+4
MSR	= DZ+6
TDR	= DZ+6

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
	movw	#^x10, @#CSR
	jsb	clrwait
	clrw	@#TCR

; ------------------------------------------- the modem status
	movzwl	@#MSR, (r11)+		; 0
	movb	#^x02, @#TCR+1		; line 1's DTR
	movzwl	@#MSR, (r11)+		; 00000400: line 2's carrier
	movb	#^xAA, @#TCR+1		; lines 1, 3, 5 and 7
	movzwl	@#MSR, (r11)+		; 0000D400: 2, 4, 6 and 7
	movb	#^x08, @#TDR+1		; line 3's break
	movzwl	@#MSR, (r11)+		; 0000D410: line 4's ring
	clrb	@#TDR+1
	movw	#^x0E18, @#LPR		; line 0: the clock, its receiver off
	movw	#^x0020, @#CSR		; MSE
	jsb	wait			; the break's character: nobody has it

; ------------------------------------------- a character from every line
	movw	#^x1F19, @#LPR		; 1 and 2: 19200, 8 bits
	movw	#^x1F1A, @#LPR
	movw	#^x1E53, @#LPR		; 3 and 4: 9600, 7 bits, even parity
	movw	#^x1E54, @#LPR
	movw	#^x1EDD, @#LPR		; 5 and 6: 9600, 8 bits, odd parity
	movw	#^x1EDE, @#LPR
	movw	#^x1F27, @#LPR		; 7: 19200, 5 bits, two stop bits
	movab	@#TAB, r8
	movl	#8, r7
tclr:	clrl	(r8)+
	sobgtr	r7, tclr
	movb	#^xFE, @#TCR
	movl	#7, r7
send:	jsb	trdyw
	movzwl	@#CSR, r2
	extzv	#8, #3, r2, r2		; TLINE
	addb3	#^xD0, r2, r3
	movb	r3, @#TDR		; D1 on line 1, D2 on line 2 ...
	ashl	r2, #1, r3
	bicb2	r3, @#TCR		; once each
	sobgtr	r7, send
	movl	#7, r7
recv:	jsb	rbufw
	extzv	#8, #3, r0, r2
	movl	r0, @#TAB[r2]
	sobgtr	r7, recv
	movab	@#TAB+4, r8
	movl	#7, r7
tlog:	movl	(r8)+, (r11)+
	sobgtr	r7, tlog
	movzwl	@#RBUF, (r11)+		; 0: nothing more

; ------------------------------------------- breaks
	movb	#^x28, @#TDR+1		; on lines 3 and 5
	movb	#^x08, @#TCR		; a character on line 3 meanwhile
	jsb	trdyw
	movb	#^x55, @#TDR
	clrb	@#TCR
	jsb	wait
	jsb	wait
	clrb	@#TDR+1
	jsb	rbufw
	movl	r0, (r11)+		; 0000A400: FE, line 4
	jsb	rbufw
	movl	r0, (r11)+		; 0000B600: FE and PE, line 6
	movzwl	@#RBUF, (r11)+		; 0: nothing more

; ------------------------------------------- a receiver that is off
	movw	#^x0F1A, @#LPR		; line 2's
	movb	#^x02, @#TCR
	jsb	trdyw
	movb	#^x55, @#TDR
	clrb	@#TCR
	jsb	wait
	movw	#^x1F1A, @#LPR		; on again
	jsb	wait
	movzwl	@#RBUF, (r11)+		; 0: lost

; ------------------------------------------- one after another
	movb	#^x02, @#TCR		; line 1 to line 2
	clrl	r5			; sent
	clrl	r6			; received
	clrl	r7			; wrong ones
	movl	#4000000, r8
sloop:	tstw	@#CSR			; TRDY
	bgeq	s1
	cmpl	r5, #200
	bgeq	s1
	movb	r5, @#TDR
	incl	r5
s1:	tstb	@#CSR			; RDONE
	bgeq	s2
	movzwl	@#RBUF, r0
	bisl3	#^x8200, r6, r1
	cmpl	r0, r1
	beql	s3
	incl	r7
s3:	incl	r6
s2:	cmpl	r6, #200
	beql	sdone
	sobgtr	r8, sloop
sdone:	movl	r6, (r11)+		; 000000C8: 200 of them
	movl	r7, (r11)+		; 0
	movzwl	@#RBUF, (r11)+		; 0

	movw	#^x10, @#CSR
	jsb	clrwait
	clrw	@#TCR
	movl	r9, (r11)+		; 0
	halt

; three character times at least, on line 0 (its receiver off)
wait:	movzbl	@#TCR, -(sp)
	movb	#^x01, @#TCR
	movl	#5, r10
w1:	jsb	trdyw
	clrb	@#TDR
	sobgtr	r10, w1
	movb	(sp), @#TCR
	addl2	#4, sp
	rsb

rbufw:	movl	#40000, r1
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

trdyw:	movl	#40000, r1
tw1:	tstw	@#CSR
	blss	tw2
	sobgtr	r1, tw1
	movl	#^xC2, r9
tw2:	rsb

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	halt
