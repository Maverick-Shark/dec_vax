; t86_dz_maint - the DZ11's maintenance loop (MAINT: each line's
; transmitter is its own receiver, EK-DZ110-UG-002), its receivers and its
; silo:
;
;   - character formats: line 0 at 7 bits with even parity takes C1 back as
;     41 (the bits above the length are 0, no parity error), line 1 at 8
;     bits as C1, line 7 at 5 bits, odd parity, two stop bits as 1F; line
;     2, its receiver off, takes nothing; a break on line 0 does nothing
;     in maintenance mode;
;   - the silo alarm: SA clear after 15 characters, set by the 16th;
;   - a full silo: 64 characters; the next one waits in its line's UART,
;     and another on that line overruns it - the first is lost, the
;     second comes with OVRN when the silo has room again; reading RBUF
;     clears SA.
;
; Waits are counted in character times of line 2 (its receiver off): the
; test does not depend on the speed of the CPU. 9600 baud throughout.
; The reference simulator's DZ11 has no maintenance mode (noref).
;@ noref
;@ rtl=18000:00008041,18004:000081C1,18008:00000000,1800C:0000871F,18010:00000000
;@ rtl=18014:00000001,18018:00000000,1801C:00000040,18020:000017E0,18024:00000000
;@ rtl=18028:0000C17F,1802C:00000000,18030:00000000
;@ clocks=30000000
LOG	= ^x18000
SCBB	= ^x11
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
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	movw	#^x10, @#CSR
	jsb	clrwait
	clrw	@#TCR

; ------------------------------------------- character formats
	movw	#^x1E50, @#LPR		; line 0: RCVR ON, 9600, 7 bits, even parity
	movw	#^x1E19, @#LPR		; line 1: RCVR ON, 9600, 8 bits
	movw	#^x0E1A, @#LPR		; line 2: the receiver off
	movw	#^x1EE7, @#LPR		; line 7: 5 bits, odd parity, 2 stop bits
	movw	#^x0028, @#CSR		; MSE, MAINT
	movb	#^x01, @#TDR+1		; break on line 0
	movl	#^x87, r6		; lines 0, 1, 2 and 7
	movw	r6, @#TCR
	movl	#4, r3
f1:	jsb	trdyw
	jsb	tline
	movb	fchr[r0], @#TDR
	bbcc	r0, r6, f2		; that line's character is out:
f2:	movw	r6, @#TCR		; the line disabled
	sobgtr	r3, f1
	movl	#3, r3			; three come back, each by its line
f3:	jsb	rbufw
	extzv	#8, #3, r0, r1
	movl	r0, rslot[r1]
	sobgtr	r3, f3
	movl	rslot, (r11)+		; 00008041: line 0, 41
	movl	rslot+4, (r11)+		; 000081C1: line 1, C1
	movl	rslot+8, (r11)+		; 0: nothing on line 2
	movl	rslot+28, (r11)+	; 0000871F: line 7, 1F
	clrb	@#TDR+1			; no break

; ------------------------------------------- the silo
	movw	#^x10, @#CSR
	jsb	clrwait
	movw	#^x1E19, @#LPR		; lines 1, 3-7: RCVR ON, 9600, 8 bits
	movw	#^x0E1A, @#LPR		; line 2: the clock
	movw	#^x1E1B, @#LPR
	movw	#^x1E1C, @#LPR
	movw	#^x1E1D, @#LPR
	movw	#^x1E1E, @#LPR
	movw	#^x1E1F, @#LPR
	movw	#^x1028, @#CSR		; SAE, MSE, MAINT
	clrl	r8			; the characters sent: 40 + r8
	movl	#15, r3
	jsb	send
	jsb	wait2
	movzwl	@#CSR, r0		; (a word: a longword would read RBUF too)
	extzv	#13, #1, r0, (r11)+	; 0: 15 characters, no alarm
	movl	#1, r3
	jsb	send
	jsb	wait2
	movzwl	@#CSR, r0
	extzv	#13, #1, r0, (r11)+	; 1: the 16th
	movl	#48, r3			; 64 in all: the silo full
	jsb	send
	jsb	wait2
	movw	#^x02, @#TCR		; two more on line 1: 7E waits in the
	jsb	trdyw			; UART, 7F overruns it
	movb	#^x7E, @#TDR
	jsb	trdyw
	movb	#^x7F, @#TDR
	jsb	wait2
	jsb	rbufw			; the first of the 64
	movl	r0, r2
	movzwl	@#CSR, r0
	extzv	#13, #1, r0, (r11)+	; 0: reading RBUF cleared SA
	movl	#1, r5			; characters read
	movzbl	r2, r4			; their sum
	bicl3	#^xFFFF8FFF, r2, r7	; the OR of OVRN, FE, PE
g1:	jsb	rbufw
	movl	r0, r2
	incl	r5
	movzbl	r2, r1
	addl2	r1, r4
	bicl3	#^xFFFF8FFF, r2, r1
	bisl2	r1, r7
	cmpl	r5, #64
	blss	g1
	movl	r5, (r11)+		; 00000040
	movl	r4, (r11)+		; 000017E0: 40 + 41 + ... + 7F
	movl	r7, (r11)+		; 0: no error bits
	jsb	rbufw
	movl	r0, (r11)+		; 0000C17F: OVRN, line 1, 7F (7E lost)
	movzwl	@#RBUF, (r11)+		; 0: the silo empty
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

; three character times at least (on line 2, its receiver off): what was
; sent is in by then (a character waits a character time at most in its
; UART's holding register, and takes one to go out)
wait2:	movw	#^x04, @#TCR
	movl	#5, r10
w2:	jsb	trdyw
	clrb	@#TDR
	sobgtr	r10, w2
	clrw	@#TCR
	rsb

; r0 = TLINE
tline:	movzwl	@#CSR, r0
	extzv	#8, #3, r0, r0
	rsb

; wait for RDONE, r0 = RBUF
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

fchr:	.byte	^xC1, ^xC1, ^x55, 0, 0, 0, 0, ^xFF
	.align	2
rslot:	.long	0, 0, 0, 0, 0, 0, 0, 0

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	halt
