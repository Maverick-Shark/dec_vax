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
; Physical memory (S0 page n and P0 page n are physical page n, but for P0's
; E000-FFFF, which are the program's data too, where its PDP-11 code reaches
; them):
;   00000000  SCB
;   00001000  this code and its variables
;   00002000  the program
;   00010000  system page table, 400 entries
;   00011000  P1 page table, its last 10 entries (the user stack, in P1)
;   00012000  P0 page table, 400 entries
;   00018000  the program's data, 2000 bytes; compared
;   0001A000  its constants (pointers, floating point numbers, tables)
;   0001DE00  the kernel stack's top; its last 400 bytes are compared
;   0001E400  the executive's, 0001E800 the supervisor's (user mode programs)
;   00020000  the interrupt stack's top
;   00020000  the log (R11): what the program and the handlers saw; compared
;   0002BE00  the user stack's top; its last 400 bytes are compared
;             (used through P1: 7FFFFE00)
;   00030000  16 pages, each with another protection: at 40000 (P0 and S0)
;             valid, at 42000 not valid; compared
;   00034000  the first 16 sectors of the disk on DRA0, a copy
;   00036000  where transfers from the disk go, 2200 bytes
;
; With dma_on set (only on the core: fuzz.py -d, the runner of
; software/fuzztest.bin) the disk on DRA0 is read all the while, a transfer of
; any length to anywhere in the buffer started by the interrupt that ends the
; one before: what comes must be what the copy has, and two longwords that
; the timer's handler increments, just before and just after the transfer's
; memory and mostly in the same cache lines, must have every increment. The
; program itself knows nothing of it. dma_on 2 writes too, always the same
; data, to cylinder 1.
;
; An access to one of those that its mode is not allowed to make, or to one
; that is not valid, is logged and given up: the program goes on at the
; address in "resume".
;
; Every timer interrupt makes a few of the program's pages - of its data, its
; code, its stack - invalid or gives them another protection, at random; the
; program finds out
; by a fault, whose handler makes the page as it was. So nearly every
; reference of every instruction faults now and then, and is made again,
; and the strings instructions are interrupted in the middle. All of this
; happens on the interrupt stack and leaves no trace in what is compared:
; the same program must end the same way on any VAX, whatever the timing.

S0	= ^x80000000
SPT	= ^x10000
P1PT	= ^x11000
P0PT	= ^x12000
PROT	= ^x30000
PROTV	= ^x40000
P1BAS	= S0+P1PT-<4*^x1FFFF0>		; what P1BR holds
DATA	= ^x18000
CONST	= ^x1A000
KSTK	= ^x1DE00
ISTK	= ^x20000
LOG	= ^x20000
USTK	= ^x2BE00
USTKV	= ^x7FFFFE00
DREF	= ^x34000
DBUF	= ^x36000
MB	= S0+^x7E000			; the RH780 at TR 8 (20010000) in S0
MCR	= MB+4
MSR	= MB+8
MVAR	= MB+^xC
MBCR	= MB+^x10
MMAP	= MB+^x800
RCS1	= MB+^x400			; and DRA0, its drive 0
RDS	= MB+^x404
RDA	= MB+^x414
ROF	= MB+^x424
RDC	= MB+^x428
PTE_V	= ^x80000000
PR_UW	= ^x20000000
PR_UR	= ^x78000000
KSP	= 0
ESP	= 1
SSP	= 2
USP	= 3
P0BR	= 8
P0LR	= 9
P1BR	= ^xA
P1LR	= ^xB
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
	movl	#S0+tnv_h+1, @#^x24
	movl	#S0+trace_h+1, @#^x28
	movl	#S0+arith_h+1, @#^x34
	movl	#S0+cm_h+1, @#^x30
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
	movl	#S0+dma_h+1, @#^x160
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
	movl	#P0PT+<4*^x70>, r0
	movl	#PTE_V+PR_UW+<DATA/^x200>, r1
cmfill:	movl	r1, (r0)+
	incl	r1
	cmpl	r0, #P0PT+<4*^x80>
	blss	cmfill
	movl	#P1PT, r0		; P1's last pages: the user stack's
	movl	#PTE_V+PR_UW+<USTK/^x200>-15, r1
p1fill:	movl	r1, (r0)+
	incl	r1
	cmpl	r0, #P1PT+^x40
	blss	p1fill
	clrl	r0			; the RH780's registers
	movl	#PTE_V+^x10100080, r1
iofill:	movl	r1, @#SPT+<4*^x3F0>[r0]
	incl	r1
	aoblss	#8, r0, iofill
	clrl	r0			; a page for each protection (1, which
	movl	#<PROT/^x200>, r2	; is reserved: 0), modified
prfill:	movl	r0, r3
	cmpl	r3, #1
	bneq	pr1
	clrl	r3
pr1:	ashl	#27, r3, r1
	bisl2	r2, r1
	bisl2	#^x04000000, r1
	bicl3	#^x04000000, r1, @#SPT+<4*^x210>[r0]
	bicl3	#^x04000000, r1, @#P0PT+<4*^x210>[r0]
	bisl2	#PTE_V, r1
	movl	r1, @#SPT+<4*^x200>[r0]
	movl	r1, @#P0PT+<4*^x200>[r0]
	incl	r2
	aoblss	#16, r0, prfill
	mtpr	#SPT, #SBR
	mtpr	#^x400, #SLR
	mtpr	#P1BAS, #P1BR
	mtpr	#^x1FFFF0, #P1LR
	mtpr	#S0+P0PT, #P0BR
	mtpr	#^x400, #P0LR
	mtpr	#S0+KSTK, #KSP
	mtpr	#S0+^x1E400, #ESP
	mtpr	#S0+^x1E800, #SSP
	mtpr	#USTKV, #USP
	mtpr	#pcb, #PCBB		; what LDPCTX loads of the memory
	movl	#S0+P0PT, @#pcb+^x50	; management registers: as they are
	movl	#^x04000400, @#pcb+^x54
	movl	#P1BAS, @#pcb+^x58
	movl	#^x001FFFF0, @#pcb+^x5C
	mtpr	#0, #TBIA
	mtpr	#1, #MAPEN
	jmp	@#S0+s0start
s0start:
	movl	#S0+LOG, r11
	tstl	@#S0+dma_on
	beql	fz_8
	jsb	@#S0+dma_init
fz_8:	movl	@#S0+nicr, r0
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
	jsb	@#S0+dma_end
	movl	@#S0+dma_err, (r11)+	; 0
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
fz_end:	halt			; (the board's version returns to its runner
	.blkb	8		; here: nine bytes)

; access control violation, translation not valid: the page as it was, or
; the access given up if it is one of the pages with their own protection
	.align	4
tnv_h:	bisl2	#^x100, (sp)		; (for the log: not valid)
	brb	mmflt_h
	.align	4
mmflt_h:
	pushr	#^x0F
	movl	20(sp), r0		; the fault's address
	bicl3	#^x80003FFF, r0, r1
	cmpl	r1, #PROTV
	beql	prot_f
	extzv	#9, #21, r0, r1
	moval	@#S0+SPT[r1], r2
	tstl	r0
	blss	fz_2
	moval	@#S0+P0PT[r1], r2
	bbc	#30, r0, fz_2
	moval	@#P1BAS[r1], r2
fz_2:	insv	#^x14, #27, #5, (r2)	; valid, user write
	mtpr	r0, #TBIS
	incl	@#S0+nflt
	popr	#^x0F
	addl2	#8, sp
	rei

prot_f:	popr	#^x0F
	movl	(sp)+, (r11)+		; the parameter
	bicl3	#^x1FF, (sp)+, (r11)+	; the page
	movq	r6, (r11)+		; the operands' updates undone
	movl	@#S0+resume, (sp)
	rei

; the interval timer: some of the 64 pages invalid, some with another
; protection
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
fz_4:	extzv	#22, #4, r0, r1		; valid (1 is reserved)
	cmpl	r1, #1
	bneq	fz_7
	movl	#15, r1
fz_7:	bisl2	#^x10, r1
	insv	r1, #27, #5, (r2)
fz_5:	sobgeq	r5, fz_3
	movl	r0, @#S0+seed
	mtpr	#0, #TBIA
	mtpr	#^xC1, #ICCS
	incl	@#S0+nclk
	tstl	@#S0+dma_on
	beql	fz_10
	incl	@dma_lo
	incl	@dma_hi
	incl	@#S0+dma_g
fz_10:	popr	#^x3F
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
fz_6:	cmpl	(sp), #-2		; back from another mode
	bneq	chm_h
	addl2	#4, sp
	movl	@#S0+md_pc, (sp)
	movl	@#S0+md_psl, 4(sp)
	rei
	.align	4
chm_h:	movl	(sp)+, (r11)+
	movl	(sp), (r11)+
	movl	4(sp), (r11)+
	movpsl	(r11)+
	rei

; a compatibility mode exception: the end of a piece of PDP-11 code. Into the
; log, and on with the VAX program (on the interrupt stack: the kernel stack's
; page may be one that the timer took away)
	.align	4
cm_h:	movl	(sp)+, (r11)+		; the type
	movl	(sp), (r11)+		; PC and PSL
	movl	4(sp), (r11)+
	movq	r0, (r11)+
	movq	r2, (r11)+
	movq	r4, (r11)+
	movl	r6, (r11)+
	movl	@#S0+cm_pc, (sp)
	movl	@#S0+cm_psl, 4(sp)
	rei

; ---------------------------------------------------- the disk's transfers
dma_init:
	clrl	r0			; map registers 0-10 (hex): the buffer
	movl	#PTE_V+<DBUF/^x200>, r1	; 20-2F: the copy
	movl	#PTE_V+<DREF/^x200>, r2
di_1:	movl	r1, @#MMAP[r0]
	movl	r2, @#MMAP+^x80[r0]
	incl	r1
	incl	r2
	aobleq	#16, r0, di_1
	clrl	@#MCR
	movl	#^x13, @#RCS1		; pack acknowledge
	movl	#^x1000, @#ROF		; 16-bit words
	movl	@#MSR, @#MSR
	bitl	#^x1000, @#RDS		; is there a disk?
	bneq	di_2
	clrl	@#S0+dma_on
	rsb
di_2:	tstl	@#S0+dma_ref		; the copy is there already
	bneq	di_3
	movl	#^x39, r4		; read
	clrl	r3
	bsbb	di_all
	cmpl	@#S0+dma_on, #2
	bneq	di_3
	movl	#^x31, r4		; write
	movl	#1, r3
	bsbb	di_all
di_3:	movl	#4, @#MCR		; interrupts
	bsbw	dma_go
	rsb
di_all:	movl	r3, @#RDC		; the 16 sectors at once, waited for
	clrl	@#RDA
	movl	#^x4000, @#MVAR
	movl	#-^x2000, @#MBCR
	movl	r4, @#RCS1
di_4:	tstl	@#MSR
	blss	di_4
	movl	@#MSR, @#MSR
	rsb

; the next one: R0-R5 are used
dma_go:	mull2	#^x19660D, @#S0+dma_rnd
	addl2	#^x3C6EF35F, @#S0+dma_rnd
	movl	@#S0+dma_rnd, r0
	extzv	#8, #11, r0, r1		; 2-1000 bytes
	addl2	r1, r1
	addl2	#2, r1
	movl	r1, @#S0+dma_len
	extzv	#18, #11, r0, r2	; to 8-1006 in the buffer
	addl2	r2, r2
	addl2	#8, r2
	extzv	#27, #3, r0, r3		; from sector 0-7
	movl	r3, @#S0+dma_sec
	ashl	#9, r3, r3
	addl3	#S0+DREF, r3, @#S0+dma_src
	movl	r2, @#S0+dma_off
	addl3	#S0+DBUF, r2, @#S0+dma_adr
	bicl3	#3, @#S0+dma_adr, r4
	subl3	#4, r4, @#S0+dma_lo
	addl3	@#S0+dma_adr, r1, r4
	addl2	#3, r4
	bicl3	#3, r4, @#S0+dma_hi
	movc5	#0, (sp), #0, @#S0+dma_len, @dma_adr
	movl	@#S0+dma_rnd, @dma_lo
	movl	@#S0+dma_rnd, @dma_hi
	clrl	@#S0+dma_g
	clrl	@#S0+dma_wr
	clrl	r3			; cylinder 0
	cmpl	@#S0+dma_on, #2
	bneq	dg_1
	extzv	#30, #1, @#S0+dma_rnd, r3 ; or 1, what was written
	extzv	#4, #2, @#S0+dma_rnd, r0
	bneq	dg_1
	incl	@#S0+dma_wr		; whole sectors to cylinder 1 instead
	movl	#1, @#RDC
	movl	@#S0+dma_sec, @#RDA
	ashl	#9, @#S0+dma_sec, r0
	addl3	#^x4000, r0, @#MVAR
	addl3	#^x1FF, @#S0+dma_len, r0
	bicl2	#^x1FF, r0
	mnegl	r0, @#MBCR
	movl	#^x31, @#RCS1
	rsb
dg_1:	movl	r3, @#RDC
	movl	@#S0+dma_sec, @#RDA
	movl	@#S0+dma_off, @#MVAR
	mnegl	@#S0+dma_len, @#MBCR
	movl	#^x39, @#RCS1
	rsb

; one is over: SR in R0. R0-R5 are used
dma_chk:
	movl	r0, @#MSR
	incl	@#S0+dma_n
	cmpl	r0, #^x2000		; transfer completed, and nothing else
	bneq	dc_9
	tstl	@#S0+dma_wr
	bneq	dc_1
	cmpc3	@#S0+dma_len, @dma_src, @dma_adr
	bneq	dc_9
dc_1:	addl3	@#S0+dma_rnd, @#S0+dma_g, r0
	cmpl	r0, @dma_lo
	bneq	dc_9
	cmpl	r0, @dma_hi
	bneq	dc_9
	rsb
dc_9:	incl	@#S0+dma_err
	rsb

	.align	4
dma_h:	pushr	#^x3F
	mtpr	#^x1F, #IPL		; (the timer's handler has the guards)
	movl	@#MSR, r0
	bsbb	dma_chk
	bsbw	dma_go
	popr	#^x3F
	rei

; the program's end: the last one waited for. (With no disk too: what it
; leaves on the stack is compared.)
dma_end:
	pushr	#^x3F
	bsbb	de_1
	popr	#^x3F
	rsb
de_1:	tstl	@#S0+dma_on
	beql	de_2
	movl	@#MSR, r0
	blss	de_1
	clrl	@#MCR
	brw	dma_chk
de_2:	rsb

; anything else is a failure
	.align	4
unexp:	movl	#^x0BAD0BAD, (r11)+
	movl	(sp), (r11)+
	movl	4(sp), (r11)+
	movl	8(sp), (r11)+
	halt
	.blkb	8

; the variables, at the same place in every program
	.org	^x1F00
seed:	.long	T_SEED			; (software/fuzztest.bin's runner puts
nicr:	.long	T_NICR			; others in these two)
thash:	.long	0
tcount:	.long	0
nflt:	.long	0
nclk:	.long	0
cm_pc:	.long	0
cm_psl:	.long	0
md_pc:	.long	0
md_psl:	.long	0
resume:	.long	0
dma_on:	.long	0
dma_ref: .long	0
dma_rnd: .long	T_SEED
dma_n:	.long	0			; transfers
dma_err: .long	0			; and what was wrong
dma_len: .long	0
dma_off: .long	0
dma_sec: .long	0
dma_src: .long	0
dma_adr: .long	0
dma_lo:	.long	0
dma_hi:	.long	0
dma_g:	.long	0
dma_wr:	.long	0
pcb:	.blkl	24
