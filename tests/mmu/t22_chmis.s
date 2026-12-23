; t22_chmis - a CHMx on the interrupt stack halts the processor (SRM chapter
; 5, CHM; 8600 halt code A), with PC at the CHMx and nothing changed, as DEC's
; EDKAX expects it (test 23). The reference simulator stops with PC past the
; CHMx, so this test runs on the RTL only.
;@ dump=18000:4 halt=A board=skip noref expect=R5:5,R6:8000E000,R9:0
;@ expect=R14:8000E000,PC:800011A2
	.include "mmsetup.inc"
test:
	movl	#S0+chmk_h, @#^x40
	movl	#5, r5
	movl	sp, r6
	chmk	#1				; still on the interrupt stack
	movl	#^xBAD, r9			; not reached
	halt
	.align	4
chmk_h:	movl	#^xBAD, r9
	halt
