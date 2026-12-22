; fuzz.inc - the environment of the random programs that fuzz.py writes (see
; there): page tables, exception and interrupt handlers, the end.
;
; Included first; fuzz.py defines before it
;	T_PSL	the PSL the program runs with (mode, PSL<T>, IPL 0)
;	T_USER	1: in user mode (its end is a CHMK)
;	T_NICR	the interval timer's period, microseconds, negative; 0: none
;	T_SEED	of the timer handler's random numbers
; and after it the labels "main" (the program), "vtab" (64 page table
; entries' addresses, the timer handler's victims).
;
; Physical memory (S0 page n and P0 page n are physical page n):
;   00000000  SCB
;   00001000  this code and its variables
;   00002000  the program
;   00010000  system page table, 400 entries
;   00012000  P0 page table, 400 entries
;   00018000  the program's data, 2000 bytes; compared
;   0001A000  its constants (pointers, floating point numbers, tables)
;   0001DE00  the kernel stack's top; its last 400 bytes are compared
;   0001E400  the executive's, 0001E800 the supervisor's (user mode programs)
;   00020000  the interrupt stack's top
;   00020000  the log (R11): what the program and the handlers saw; compared
;   0002BE00  the user stack's top; its last 400 bytes are compared
;
; Every timer interrupt makes a few of the program's pages - of its data, its
; code, its stack - invalid or read-only, at random; the program finds out
; by a fault, whose handler makes the page as it was. So nearly every
; reference of every instruction faults now and then, and is made again,
; and the strings instructions are interrupted in the middle. All of this
; happens on the interrupt stack and leaves no trace in what is compared:
; the same program must end the same way on any VAX, whatever the timing.

S0	= ^x80000000
SPT	= ^x10000
P0PT	= ^x12000
DATA	= ^x18000
CONST	= ^x1A000
KSTK	= ^x1DE00
ISTK	= ^x20000
LOG	= ^x20000
USTK	= ^x2BE00
PTE_V	= ^x80000000
PR_UW	= ^x20000000
PR_UR	= ^x78000000
KSP	= 0
ESP	= 1
SSP	= 2
USP	= 3
P0BR	= 8
P0LR	= 9
SBR	= ^xC
SLR	= ^xD
PCBB	= ^x10
SCBB	= ^x11
IPL	= ^x12
SIRR	= ^x14
SISR	= ^x15
ICCS	= ^x18
NICR	= ^x19
MAPEN	= ^x38
TBIA	= ^x39
TBIS	= ^x3A

	.org	^x1000
start:	movl	#S0+ISTK, sp
	clrl	r0
	movl	#S0+unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x400
	blss	scbfill
	movl	#S0+mmflt_h+1, @#^x20
	movl	#S0+mmflt_h+1, @#^x24
	movl	#S0+trace_h+1, @#^x28
	movl	#S0+arith_h+1, @#^x34
	movl	#S0+chmk_h, @#^x40
	movl	#S0+chm_h, @#^x44
	movl	#S0+chm_h, @#^x48
	movl	#S0+chm_h, @#^x4C
	movl	#S0+soft_h+1, @#^x84
	movl	#S0+soft_h+1, @#^x88
	movl	#S0+soft_h+1, @#^x8C
	movl	#S0+soft_h+1, @#^x90
	movl	#S0+soft_h+1, @#^x94
	movl	#S0+clk_h+1, @#^xC0
	mtpr	#0, #SCBB
	movl	#SPT, r0
	movl	#PTE_V+PR_UW, r1
sptfill:
	movl	r1, (r0)+
	incl	r1
	cmpl	r0, #SPT+^x1000
	blss	sptfill
	movl	#P0PT, r0
	movl	#PTE_V+PR_UW, r1
p0fill:	movl	r1, (r0)+
	incl	r1
	cmpl	r0, #P0PT+^x1000
	blss	p0fill
	mtpr	#SPT, #SBR
	mtpr	#^x400, #SLR
	mtpr	#S0+P0PT, #P0BR
	mtpr	#^x400, #P0LR
	mtpr	#S0+KSTK, #KSP
	mtpr	#S0+^x1E400, #ESP
	mtpr	#S0+^x1E800, #SSP
	mtpr	#S0+USTK, #USP
	mtpr	#pcb, #PCBB		; what LDPCTX loads of the memory
	movl	#S0+P0PT, @#pcb+^x50	; management registers: as they are
	movl	#^x04000400, @#pcb+^x54
	movl	#S0+P0PT, @#pcb+^x58
	movl	#^x00200000, @#pcb+^x5C
	mtpr	#0, #TBIA
	mtpr	#1, #MAPEN
	jmp	@#S0+s0start
s0start:
	movl	#S0+LOG, r11
	movl	@#S0+nicr, r0
	beql	fz_1
	mtpr	r0, #NICR
	mtpr	#^x51, #ICCS
fz_1:	clrq	r0
	clrl	ap
	clrl	fp
	pushl	#T_PSL
	pushl	#S0+main
	rei

; the program's end: in kernel mode from here, in user mode by CHMK #FFFF
finish:	bicpsw	#^x1F
	mtpr	#^x1F, #IPL
	mtpr	#0, #ICCS
	movq	r0, (r11)+
	movq	r2, (r11)+
	movq	r4, (r11)+
	movq	r6, (r11)+
	movq	r8, (r11)+
	movl	r10, (r11)+
	movl	ap, (r11)+
	movl	fp, (r11)+
	movl	sp, (r11)+
	mfpr	#USP, (r11)+
	movl	@#S0+thash, (r11)+
	movl	@#S0+tcount, (r11)+
fz_end:	halt

; access control violation, translation not valid: the page as it was
	.align	4
mmflt_h:
	pushr	#^x0F
	movl	20(sp), r0		; the fault's address
	extzv	#9, #21, r0, r1
	moval	@#S0+SPT[r1], r2
	tstl	r0
	blss	fz_2
	moval	@#S0+P0PT[r1], r2
fz_2:	insv	#^x14, #27, #5, (r2)	; valid, user write
	mtpr	r0, #TBIS
	incl	@#S0+nflt
	popr	#^x0F
	addl2	#8, sp
	rei

; the interval timer: some of the 64 pages invalid, some read-only
	.align	4
clk_h:	pushr	#^x3F
	movl	@#S0+seed, r0
	mull2	#^x19660D, r0
	addl2	#^x3C6EF35F, r0
	extzv	#16, #3, r0, r5
	brb	fz_5
fz_3:	mull2	#^x19660D, r0
	addl2	#^x3C6EF35F, r0
	extzv	#12, #6, r0, r1
	movl	@#S0+vtab[r1], r2
	bbs	#21, r0, fz_4
	insv	#4, #27, #5, (r2)	; not valid
	brb	fz_5
fz_4:	insv	#^x1F, #27, #5, (r2)	; valid, read only
fz_5:	sobgeq	r5, fz_3
	movl	r0, @#S0+seed
	mtpr	#0, #TBIA
	mtpr	#^xC1, #ICCS
	incl	@#S0+nclk
	popr	#^x3F
	rei

; PSL<T>: what is traced goes into a hash of the saved PCs and PSLs
	.align	4
trace_h:
	pushl	r0
	mull3	@#S0+thash, #^x41C64E6D, r0
	addl2	4(sp), r0
	addl2	8(sp), r0
	movl	r0, @#S0+thash
	incl	@#S0+tcount
	movl	(sp)+, r0
	rei

; arithmetic traps, software interrupts: into the log
	.align	4
arith_h:
	movl	(sp)+, (r11)+		; the type
	movl	(sp), (r11)+		; the next PC
	rei
	.align	4
soft_h:	movl	(sp), (r11)+
	movl	4(sp), (r11)+
	movpsl	(r11)+
	rei
	.align	4
chmk_h:	cmpl	(sp), #-1
	bneq	fz_6
	brw	finish
fz_6:	brb	chm_h
	.align	4
chm_h:	movl	(sp)+, (r11)+
	movl	(sp), (r11)+
	movl	4(sp), (r11)+
	movpsl	(r11)+
	rei

; anything else is a failure
	.align	4
unexp:	movl	#^x0BAD0BAD, (r11)+
	movl	(sp), (r11)+
	movl	4(sp), (r11)+
	movl	8(sp), (r11)+
	halt

	.align	4
seed:	.long	T_SEED			; (software/fuzztest.bin's runner puts
nicr:	.long	T_NICR			; others in these two)
thash:	.long	0
tcount:	.long	0
nflt:	.long	0
nclk:	.long	0
pcb:	.blkl	24
