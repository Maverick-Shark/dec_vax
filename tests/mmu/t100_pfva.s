; t100_pfva - the fault parameters of a data reference are its own, whatever
; the instruction prefetch does meanwhile. The instruction that faults is the
; last one of its page and the next page is not there: when the exception
; microcode starts, a prefetch into that page would fault as well and leave
; its address in the MMU's fault registers, where the microcode reads the
; frame's parameters some fifty clocks later (cpu.v, pf_start: no prefetch
; while an exception is being initiated).
; Twice: the data page not valid and the next page neither (TNV, a read);
; the data page read-only and the next page without access (ACV, a write).
;@ dump=18000:A
	.include "mmsetup.inc"
CODE	= ^x9600			; the code ends where page 4B begins
test:
	movl	#S0+fix_skip, r10
	bicl2	#PTE_V, @#S0+SPT+<^x44*4>	; the data, page 44
	bicl2	#PTE_V, @#S0+SPT+<^x4B*4>	; the page after the code
	mtpr	#0, #TBIA
	movc3	#c1e-c1, @#S0+c1, @#S0+CODE-<c1e-c1>
	movl	#S0+^x8800, r1
	movl	#S0+t2, r8
	jmp	@#S0+CODE-<c1e-c1>
t2:	movl	#PTE_V+PR_KR+^x44, @#S0+SPT+<^x44*4>
	movl	#PTE_V+PR_NA+^x4B, @#S0+SPT+<^x4B*4>
	mtpr	#0, #TBIA
	movc3	#c2e-c2, @#S0+c2, @#S0+CODE-<c2e-c2>
	movl	#S0+^x8804, r1
	movl	#S0+t3, r8
	jmp	@#S0+CODE-<c2e-c2>
t3:	halt

c1:	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	tstl	(r1)
c1e:
c2:	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	clrl	(r1)
c2e:
