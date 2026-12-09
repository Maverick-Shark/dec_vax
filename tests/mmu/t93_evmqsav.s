; t93_evmqsav - the E-box's references and registers in a VAX 8600 machine
; check. EVMQSAV, the second longword of the frame, holds the virtual
; address of the E-box's last reference
; ("during EBox port requests", EK-8600S-MM-004 appendix K): the E-box's
; are the microcode's own and its implied operands' - the pushes of BSBB,
; JSB and PUSHL, the pops of RSB and REI, exception frames -, while a
; specifier's read or a result's write is the I-box's and leaves EVMQSAV
; alone. DEC's EDKAX (test 2) checks the frame so: its BSBB with SP at
; FFFFFFFC gives FFFFFFF8.
;
; In kernel mode on the kernel stack (the machine check is taken on the
; interrupt stack, E000), references to non-existent memory (2000000, past
; the 32 MB) by
;   1. BSBB with SP = 2000004: its push of the PC, the E-box's: 2000000
;   2. PUSHL with SP = 2000004: the same
;   3. JSB with SP = 2000004: the same
;   4. RSB with SP = 2000000: its pop, an E-box read: 2000000
;   5. MOVL R0, -(R6) with R6 = 2000004: the I-box's write; EVMQSAV is
;      still the PSL the handler's REI popped (DFFC)
;   6. TSTL (R6) with R6 = 2000000: the I-box's read, the same
; The error handling microcode "rolls back the RLog and PCs" (EK-8600S-MM-
; 004, 1-5): the I-box's register log, what the explicit specifiers
; changed, and nothing the E-box changed, so after 1-3 SP stays at
; 2000000, the push's decrement (EDKAX's FFFFFFF8), after 4 at 2000004
; (here the pop's increment comes before the read), and after 5 R6 is
; 2000004 again.
; The handler logs EVMQSAV, IVASAV (the failing reference, 2000000 each
; time) and KSP, clears EHSR as VMS does and continues at R8.
; The reference simulator has no 8600 machine check frame: noref.
;@ start=1000
;@ noref
;@ rtl=18000:02000000,18004:02000000,18008:02000000
;@ rtl=1800C:02000000,18010:02000000,18014:02000000
;@ rtl=18018:02000000,1801C:02000000,18020:02000000
;@ rtl=18024:02000000,18028:02000000,1802C:02000004
;@ rtl=18030:0000DFFC,18034:02000000,18038:0000C000,1803C:02000004
;@ rtl=18040:0000DFFC,18044:02000000,18048:0000C000
;@ rtl=1804C:00000000
;@ expect=R9:0
;@ clocks=2000000
LOG	= ^x18000
SCBB	= ^x11
EHSR	= ^x4A

	.org	^x1000
start:	movl	#^xE000, sp		; interrupt stack (PSL<IS> is set)
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	movab	mchk_h+1, @#^x04	; machine check: interrupt stack
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	mtpr	#^xC000, #0		; KSP
	pushl	#^x001F0000		; kernel mode, kernel stack, IPL 1F
	pushab	kern
	rei

kern:	movab	n1, r8			; 1. BSBB
	movl	#^x2000004, sp
	bsbb	n1
	movl	#^x600D, (r11)+
n1:	movab	n2, r8			; 2. PUSHL
	movl	#^x2000004, sp
	pushl	r0
	movl	#^x600D, (r11)+
n2:	movab	n3, r8			; 3. JSB
	movl	#^x2000004, sp
	jsb	n3
	movl	#^x600D, (r11)+
n3:	movab	n4, r8			; 4. RSB
	movl	#^x2000000, sp
	rsb
	movl	#^x600D, (r11)+
n4:	movl	#^xC000, sp		; 5. MOVL R0, -(R6)
	movab	n5, r8
	movl	#^x2000004, r6
	movl	r0, -(r6)
	movl	#^x600D, (r11)+
n5:	movl	r6, (r11)+		; 2000004: put back
	movab	n6, r8			; 6. TSTL (R6)
	movl	#^x2000000, r6
	tstl	(r6)
	movl	#^x600D, (r11)+
n6:	movl	#^xC000, sp
	movl	r9, (r11)+		; no unexpected interrupt or exception
	clrl	r0
	clrl	r1
	clrl	r3
	clrl	r6
	clrl	r8
	movl	#LOG, r11
	halt

; machine check: log EVMQSAV, IVASAV and KSP, clear EHSR, continue at R8
	.align	4
mchk_h:	movl	(sp)+, r3		; byte count
	movl	4(sp), (r11)+		; EVMQSAV
	movl	32(sp), (r11)+		; IVASAV
	mfpr	#0, (r11)+		; KSP
	addl2	r3, sp			; pop the frame
	mtpr	#0, #EHSR		; as VMS does before its REI
	movl	r8, (sp)
	rei

	.align	4
unexp:	movl	#^xBAD, r9
	halt
