; t88_dz_line0 - the DZ11's line 0 as a real serial line, through the
; bench's null modem (sim/cpu_tb/tb_cpu.v: TXD to RXD, DTR to carrier):
;
;   - MSR: line 0's carrier follows its DTR (TCR<8>);
;   - a character out and back in at 9600 baud, 8 bits, even parity, and
;     at 7 bits, even parity (C1 comes back as 41: the eighth bit is not
;     sent);
;   - a break (TDR<8>) longer than a character: one character 0 with a
;     framing error, and no other until the line has marked again.
;
; The board has no such loop (line 0 is the MiSTer UART there): simulation
; only. The reference simulator's DZ11 has no lines in a script (noref).
;@ noref
;@ rtl=18000:00000000,18004:00000100,18008:00008041,1800C:00008041,18010:0000A000
;@ rtl=18014:00000000,18018:00000000
;@ board=skip
;@ clocks=20000000
LOG	= ^x18000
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
	movzwl	@#MSR, (r11)+		; 0: no DTR, no carrier
	movb	#1, @#TCR+1		; DTR on line 0
	movzwl	@#MSR, (r11)+		; 00000100: carrier

; ------------------------------------------- out and back in
	movw	#^x1E58, @#LPR		; line 0: RCVR ON, 9600, 8 bits, even
	movw	#^x0E1A, @#LPR		; line 2: the clock, receiver off
	movw	#^x0020, @#CSR		; MSE (no MAINT)
	movw	#^x0101, @#TCR		; DTR and line 0
	jsb	trdyw
	movb	#^x41, @#TDR
	jsb	rbufw
	movl	r0, (r11)+		; 00008041
	movw	#^x1E50, @#LPR		; 7 bits, even parity
	jsb	trdyw
	movb	#^xC1, @#TDR
	jsb	rbufw
	movl	r0, (r11)+		; 00008041
; a break: one character 0 with a framing error
	movw	#^x1E18, @#LPR		; 8 bits, no parity
	clrb	@#TCR			; no line enabled (DTR stays)
	movb	#1, @#TDR+1		; break on line 0
	jsb	wait			; three character times
	clrb	@#TDR+1
	jsb	wait
	jsb	rbufw
	movl	r0, (r11)+		; 0000A000: FE, line 0, 0
	movzwl	@#RBUF, (r11)+		; 0: no other character
	movw	#^x10, @#CSR
	jsb	clrwait
	clrw	@#TCR
	movl	r9, (r11)+		; 0
	halt

; three character times at least, on line 2 (its receiver off)
wait:	movb	#^x04, @#TCR
	movl	#5, r10
w1:	jsb	trdyw
	clrb	@#TDR
	sobgtr	r10, w1
	clrb	@#TCR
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

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	halt
