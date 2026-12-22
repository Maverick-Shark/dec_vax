; t102_calls - CALLS and CALLG with every stack alignment (SP<1:0>) and
; entry masks from none to all of R2-R11, IV and DV in the mask, PSW bits in
; the frame; RET from each: the argument count of CALLS is where the stack
; was before SPA was taken off it, so RET puts SPA back first and pops the
; count after (SRM, RET). Logged: SP, AP, FP and PSL in the procedure, its
; frame (condition handler to the count), then the registers and SP after
; the RET. PUSHR and POPR with the same alignments, SP among the registers
; pushed, and an empty mask.
;@ dump=18000:700 clocks=3000000
	.include "mmsetup.inc"
test:
	movl	#S0+^xF000, r10
	mtpr	r10, #KSP
	clrl	r9			; skew
skew_l:	clrl	r8			; which procedure
proc_l:	movl	tab[r8], ptr
	movl	#S0+^x9000, sp
	subl2	r9, sp
	movl	#^x12345678, r0
	movl	#^x11111111, r1
	movl	#^x22222222, r2
	movl	#^x33333333, r3
	movl	#^x44444444, r4
	movl	#^x55555555, r5
	movl	#^x66666666, r6
	movl	#^x77777777, r7
	movl	#^xCCCCCCCC, ap
	movl	#^xDDDDDDDD, fp
	pushl	#^xA3
	pushl	#^xA2
	pushl	#^xA1
	bispsw	#^xF
	calls	#3, @ptr
	jsb	after
	movl	#S0+^x9000, sp
	subl2	r9, sp
	callg	@#S0+args, @ptr
	jsb	after
	pushr	#^x7FFF			; and SP itself, as it was
	movl	56(sp), (r11)+
	movl	(sp), (r11)+
	addl2	#4, sp
	popr	#^x3			; R0 <- R1, R1 <- R2
	movl	r0, (r11)+
	movl	r1, (r11)+
	movl	sp, (r11)+
	pushr	#0
	popr	#0
	movl	sp, (r11)+
	aoblss	#5, r8, proc_j
	aoblss	#4, r9, skew_j
	movl	#S0+^xE000, sp
	clrl	fp
	halt
proc_j:	brw	proc_l
skew_j:	brw	skew_l

after:	movpsl	(r11)+
	addl3	#4, sp, (r11)+
	movl	r0, (r11)+
	movl	r2, (r11)+
	addl3	r5, r7, (r11)+
	movl	ap, (r11)+
	movl	fp, (r11)+
	rsb

inside:	movpsl	(r11)+			; from a procedure: what it sees
	movl	ap, (r11)+
	movl	fp, (r11)+
	addl3	#4, sp, (r11)+
	movl	(ap), (r11)+
	movl	4(fp), (r11)+
	movl	8(fp), (r11)+
	movl	12(fp), (r11)+
	movl	20(fp), (r11)+
	rsb

	.align	4
tab:	.long	S0+p0, S0+p1, S0+p2, S0+p3, S0+p4
args:	.long	2, ^xB1, ^xB2
ptr:	.long	0
p0:	.word	0
	jsb	inside
	ret
p1:	.word	^x0FC
	jsb	inside
	clrq	r2
	clrq	r4
	clrq	r6
	pushl	#1			; RET does not mind
	ret
p2:	.word	^x7FC			; (R11 is the log's)
	jsb	inside
	movl	#1, r5
	movl	#2, r10
	ret
p3:	.word	^x4024			; IV
	jsb	inside
	clrl	r2
	clrl	r5
	bispsw	#5
	movl	@#S0+one, r0
	ret
p4:	.word	^x8003			; DV, R0 and R1 saved too
	jsb	inside
	clrq	r0
	ret
one:	.long	1
