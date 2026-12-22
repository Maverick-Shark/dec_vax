; t101_ediv - EDIV with every combination of 22 divisors, 22 low and 22 high
; longwords of the dividend: values around 0, 2**31 and 2**32, where the
; signs, the carry into the high longword and the overflow (the quotient
; out of 32 bits, -2**31 being in) are decided. For each divisor and high
; longword a hash of the quotients, remainders and condition codes. (Before
; bundle 30 a negative dividend whose low longword was between 1 and
; 7FFFFFFF was divided as 2**32 less than it is, and a quotient of -2**31
; set V.) The first six are logged whole.
;@ dump=18000:10 dump=19000:1E4 clocks=8000000
	.include "mmsetup.inc"
N	= 22
RES	= S0+^x19000
test:
	movl	#S0+arith_h, @#^x34
; some by hand: quotient, remainder, PSL
	movl	#S0+few, r7
	movl	#6, r6
few_l:	ediv	(r7)+, (r7)+, r2, r3
	movpsl	r4
	movl	r2, (r11)+
	movl	r3, (r11)+
	insv	r4, #0, #4, r5
	rotl	#4, r5, r5
	sobgtr	r6, few_l
	movl	r5, (r11)+
; all of them
	clrl	r10
	movl	#RES, r9
	clrl	r6			; the divisor
div_l:	clrl	r8			; the high longword
hi_l:	clrl	r7			; the low longword
	clrl	r5			; the hash
	movl	@#S0+tab[r8], r1
lo_l:	movl	@#S0+tab[r7], r0
	ediv	@#S0+tab[r6], r0, r2, r3
	movpsl	r4
	bicl2	#^xFFFFFFF0, r4
	mull2	#^x41C64E6D, r5
	addl2	r2, r5
	rotl	#7, r5, r5
	xorl2	r3, r5
	addl2	r4, r5
	aoblss	#N, r7, lo_l
	movl	r5, (r9)+
	aoblss	#N, r8, hi_l
	acbl	#N-1, #1, r6, div_l
	movl	r10, (r11)+		; divisions by zero
	halt
	.align	4
arith_h: incl	r10
	addl2	#4, sp
	rei
	.align	4
few:	.long	^x70, ^x00000024, ^xFFFFFFFE	; -8589934556 / 112
	.long	1, ^x80000000, ^xFFFFFFFF	; -2**31 / 1: no overflow
	.long	^xFFFFFFFF, ^x80000000, 0	; 2**31 / -1: the same
	.long	1, ^x80000000, 0		; 2**31 / 1: V
	.long	^x80000000, 0, ^x40000000	; 2**62 / -2**31 = -2**31
	.long	10, ^xFFFFFFFF, 0		; 4294967295 / 10
tab:	.long	0, 1, 2, 3, 10, ^x70, ^x7FFF, ^x10000, ^x3FFFFFFF, ^x40000000
	.long	^x7FFFFFFE, ^x7FFFFFFF, ^x80000000, ^x80000001, ^xC0000000
	.long	^xFFFF0000, ^xFFFFFF90, ^xFFFFFFF6, ^xFFFFFFFD, ^xFFFFFFFE
	.long	^xFFFFFFFF, ^x12345678
