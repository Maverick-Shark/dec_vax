; t103_movcres - MOVC3 upwards, MOVC3 downwards (the destination begins inside
; the source) and MOVC5 filling, short ones, interrupted once by the interval
; timer at every point: 160 times each, started a NOP later every time
; after the timer. The instruction saves its state in R0-R5 with PSL<FPD>
; wherever it is, the very end included (all bytes moved, the interrupt
; taken before the last step), and must end the same when it goes on.
; Checked here: a hash of the registers and of the bytes around the string
; must be the first run's; the number of runs that differ is logged with the
; hash itself. (R9, the interrupts that saw PSL<FPD>, depends on the timing.)
;@ dump=18000:10 ignore=R9 clocks=6000000
	.include "mmsetup.inc"
ICCS	= ^x18
NICR	= ^x19
IPL	= ^x12
STR	= S0+^x9000
test:
	movl	#S0+clk_h+1, @#^xC0
	pushl	#^x001F0000		; to the kernel stack; the interrupts
	pushl	#S0+t103k		; have the interrupt stack to themselves
	rei
t103k:
	clrl	r9
	movc5	#0, (sp), #1, #160, @#S0+sled
	movl	#S0+up, r10
	jsb	sweep
	movl	#S0+down, r10
	jsb	sweep
	movl	#S0+fill, r10
	jsb	sweep
	clrl	r10
	halt

; the routine at r10 160 times; the hash of the first, how many differ
sweep:	mtpr	#^x1F, #IPL
	mtpr	#0, #ICCS
	clrl	r7			; how late
	clrl	ap			; how many differ
sw_l:	movl	#64, r0			; the string and what is around it
	movl	#STR, r1
sw_i:	mull3	r0, #^x01010101, (r1)+
	sobgtr	r0, sw_i
	pushl	#0			; IPL 0
	pushl	#S0+sw_go
	rei
sw_go:	subl3	r7, #S0+sled+160, r0
	mtpr	#-8, #NICR		; an interrupt in 8 us, one
	mtpr	#^x51, #ICCS
	jsb	(r0)			; R7 NOPs, and the string instruction
	movpsl	r6
	mtpr	#^x1F, #IPL
	mtpr	#0, #ICCS
	bicl2	#^xFFFFFFF0, r6		; the hash: condition codes, R0-R5
	bsbw	mix
	movl	r1, r0
	bsbw	mix
	movl	r2, r0
	bsbw	mix
	movl	r3, r0
	bsbw	mix
	movl	r4, r0
	bsbw	mix
	movl	r5, r0
	bsbw	mix
	movl	#STR, r1
	movl	#64, r2
sw_h:	movl	(r1)+, r0
	bsbw	mix
	sobgtr	r2, sw_h
	tstl	r7
	bneq	sw_c
	movl	r6, r8
sw_c:	cmpl	r6, r8
	beql	sw_e
	incl	ap
sw_e:	aoblss	#160, r7, sw_n
	movl	r8, (r11)+
	movl	ap, (r11)+
	rsb
sw_n:	brw	sw_l
mix:	rotl	#5, r6, r6
	addl2	r0, r6
	rsb

sled:	.blkb	160			; (filled with NOPs)
	jmp	(r10)

up:	movc3	#45, @#STR+34, @#STR+13
	rsb
down:	movc3	#40, @#STR+20, @#STR+28
	rsb
fill:	movc5	#5, @#STR+3, #^x5A, #60, @#STR+101
	rsb

	.align	4
clk_h:	bbc	#27, 4(sp), clk_1	; PSL<FPD> in the frame?
	incl	r9
clk_1:	mtpr	#^x80, #ICCS		; no more
	rei
