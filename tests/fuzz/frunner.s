; frunner.s - runs the random programs of tests/fuzz on the core itself, over
; and over, each time with other timer interrupts and page faults, and checks
; what each leaves. Built into software/fuzztest.bin by mkfuzztest.py, which
; also writes fsuite.inc (NPROG, NPASS, the table and the programs' images).
;
; Memory:
;   00001000            each program is copied here (fuzz.inc says what it
;   to 00038200         uses)
;   002F4000            the disk's first 16 sectors, once read
;   002FC000            the runner's SCB
;   002FE800, 002FF000  the runner's kernel and interrupt stacks (tops)
;   00300000            the runner (tests/mmu/boot.s copies it here)
;
; A program starts as after power-up: mapping off, no interrupt pending,
; R0-R13 zero, PSL 041F0000 (a software interrupt puts the CPU on the
; interrupt stack). In the first pass it has the timer period and the
; handler's random numbers it was written with (fuzz.py runs it so in
; simulation), then others: neither may change the result. It comes back to
; RUN+8, on some kernel mode stack at IPL 1F, with R11 at the end of its
; log. The log, the data and the stacks are each reduced to a longword and
; compared with the same made from what the reference simulator left.
;
; If there is a disk on DRA0, the programs run while it is read (fuzz.inc,
; dma_on 1: never written).

RUN	= ^x300000
RSTK	= ^x2FF000
RKSTK	= ^x2FE800
RSCB	= ^x2FC000
RREF	= ^x2F4000
DREF	= ^x34000
PROT	= ^x30000

KSP	= 0
ESP	= 1
SSP	= 2
USP	= 3
ISP	= 4
PCBB	= ^x10
SCBB	= ^x11
IPL	= ^x12
ASTLVL	= ^x13
SIRR	= ^x14
ICCS	= ^x18
RXCS	= ^x20
TXCS	= ^x22
TXDB	= ^x23
MAPEN	= ^x38
TBIA	= ^x39

; table entry (fsuite.inc)
PE_SEED	= 0			; the program's number (fuzz.py's seed)
PE_CODE	= 4			; its first part, to 1000
PE_CLEN	= 8
PE_DATA	= 12			; its second part, to 18000
PE_DLEN	= 16
PE_VS	= 20			; the addresses of its variables seed, nicr
PE_VN	= 24
PE_HL	= 28			; what must come out: the log,
PE_HD	= 32			; the data, the stacks
PE_HS	= 36
PENT	= 40

	.org	RUN
	brw	rstart
	.org	RUN+8
	brw	done

rstart:	mtpr	#^x1F, #IPL
	mtpr	#0, #MAPEN
	mtpr	#RSTK, #ISP
	mtpr	#RKSTK, #KSP
	movl	#RSTK, sp
	movl	#RSCB, r0
	movab	rfatal+1, r1
scb1:	movl	r1, (r0)+
	cmpl	r0, #RSCB+^x80
	blssu	scb1
	movab	rdismiss+1, r1
scb2:	movl	r1, (r0)+
	cmpl	r0, #RSCB+^x200
	blssu	scb2
	movab	fresh+1, @#RSCB+^x84
	mtpr	#RSCB, #SCBB
	movab	s_ban1, r1
	jsb	puts
	movl	#NPROG, r0
	jsb	putdec
	movab	s_ban2, r1
	jsb	puts
	movl	#NPASS, r0
	jsb	putdec
	movab	s_ban3, r1
	jsb	puts
	clrl	pass
	clrl	runs
	clrl	nfail
	movl	#^x12345678, rnd
	movl	#1, dmode
	clrl	haveref
	clrl	ndma

passl:	clrl	pidx
	movab	ptab, pent

; the machine as after power-up (see tests/mmu/runner.s)
progl:	mtpr	#^x1F, #IPL
	mtpr	#0, #MAPEN
	mtpr	#0, #TBIA
	mtpr	#^x80000080, #ICCS
	mtpr	#0, #RXCS
	mtpr	#0, #TXCS
	mtpr	#0, #ESP
	mtpr	#0, #SSP
	mtpr	#0, #USP
	mtpr	#4, #ASTLVL
	mtpr	#0, #PCBB
	mtpr	#RSCB, #SCBB
	mtpr	#RKSTK, #KSP
	mtpr	#RSTK, #ISP
	pushl	#^x001F0000
	pushab	reset2
	rei
reset2:	mtpr	#0, #IPL
	mtpr	#1, #SIRR
rwait:	brb	rwait

	.align	4
fresh:	mtpr	#^x1F, #IPL
	movl	#RSTK, sp
	movl	pent, r6
	movc3	PE_CLEN(r6), @PE_CODE(r6), @#^x1000
	movc3	PE_DLEN(r6), @PE_DATA(r6), @#^x18000
	movc5	#0, (sp), #0, #^x400, @#^x1DA00
	movc5	#0, (sp), #0, #^x400, @#^x2BA00
	movc5	#0, (sp), #0, #^x2000, @#PROT
	movl	dmode, @#V_DON
	movl	haveref, @#V_DREF
	beql	fr1
	movc3	#^x2000, @#RREF, @#DREF
fr1:	movl	pass, r0
	beql	go			; the first pass: as it was written
	mull3	rnd, #^x19660D, r1
	addl2	#^x3C6EF35F, r1
	movl	r1, rnd
	movl	r1, @PE_VS(r6)
	movl	r1, @#V_DRND
	bicl2	#^xFFFFFFF0, r0
	movl	per[r0], @PE_VN(r6)
go:	clrq	r0
	clrq	r2
	clrq	r4
	clrq	r6
	clrq	r8
	clrq	r10
	clrq	ap
	bicpsw	#^xF
	jmp	@#^x1000

; back from fuzz.inc's finish
done:	mtpr	#^x1F, #IPL
	mtpr	#0, #MAPEN
	mtpr	#RSCB, #SCBB
	movl	#RSTK, sp
	incl	runs
	addl2	@#V_DN, ndma
	tstl	runs1			; the first: was there a disk?
	bneq	dn2
	incl	runs1
	movab	s_disk0, r1
	movl	@#V_DON, dmode
	beql	dn1
	movc3	#^x2000, @#DREF, @#RREF
	incl	haveref
	movab	s_disk1, r1
dn1:	jsb	puts
dn2:	movl	pent, r8
	clrl	r9			; what differs
	tstl	@#V_DERR
	beql	dn3
	bisl2	#8, r9
dn3:
	bicl3	#^xC0000000, r11, r7	; the log
	movl	#^x20000, r6
	subl3	r6, r7, r0		; its length counts
	cmpl	r0, #^x8000
	bgtru	bad1
	jsb	hash
	cmpl	r0, PE_HL(r8)
	beql	chk2
bad1:	bisl2	#1, r9
chk2:	movl	#^x18000, r6
	movl	#^x1A000, r7
	clrl	r0
	jsb	hash
	movl	#PROT, r6
	movl	#PROT+^x2000, r7
	jsb	hash
	cmpl	r0, PE_HD(r8)
	beql	chk3
	bisl2	#2, r9
chk3:	movl	#^x1DA00, r6
	movl	#^x1DE00, r7
	clrl	r0
	jsb	hash
	movl	#^x2BA00, r6
	movl	#^x2BE00, r7
	jsb	hash
	cmpl	r0, PE_HS(r8)
	beql	chk4
	bisl2	#4, r9
chk4:	tstl	r9
	beql	nextp
	jsb	report
nextp:	addl2	#PENT, pent
	aobleq	#NPROG-1, pidx, nextp1
	movl	#^x2E, r0		; a pass: a dot
	jsb	putc
	incl	pass
	cmpl	pass, #NPASS
	bgequ	theend
	divl3	#50, pass, r0		; 50 on a line
	mull2	#50, r0
	cmpl	r0, pass
	bneq	pass2
	movab	s_crlf, r1
	jsb	puts
pass2:	brw	passl
nextp1:	brw	progl

theend:	movab	s_sum1, r1
	jsb	puts
	movl	runs, r0
	jsb	putdec
	movab	s_sum2, r1
	jsb	puts
	movl	nfail, r0
	jsb	putdec
	movab	s_crlf, r1
	jsb	puts
	tstl	dmode
	beql	end1
	movab	s_sum3, r1
	jsb	puts
	movl	ndma, r0
	jsb	putdec
	movab	s_crlf, r1
	jsb	puts
end1:	tstl	nfail
	bneq	end2
	movab	s_allok, r1
	jsb	puts
end2:	movab	s_end, r1
	jsb	puts
	halt

; hash: r0 with the longwords from r6 to r7 in it
hash:	cmpl	r6, r7
	bgequ	hash9
	rotl	#5, r0, r0
	addl2	(r6)+, r0
	brb	hash
hash9:	rsb

; a run that ended otherwise: r8 its entry, r9 what differs
report:	incl	nfail
	cmpl	nfail, #20		; the first twenty
	bleq	rep1
	rsb
rep1:	movab	s_rep1, r1
	jsb	puts
	movl	PE_SEED(r8), r0
	jsb	putdec
	movab	s_rep2, r1
	jsb	puts
	addl3	#1, pass, r0
	jsb	putdec
	movl	#^x3A, r0		; ':'
	jsb	putc
	blbc	r9, rep3
	movab	s_repl, r1
	jsb	puts
rep3:	bbc	#1, r9, rep4
	movab	s_repd, r1
	jsb	puts
rep4:	bbc	#2, r9, rep5
	movab	s_reps, r1
	jsb	puts
rep5:	bbc	#3, r9, rep6
	movab	s_repk, r1
	jsb	puts
rep6:	movab	s_crlf, r1
	jsb	puts
	rsb

	.align	4
rdismiss:
	rei
	.align	4
rfatal:	mtpr	#^x1F, #IPL
	mtpr	#0, #MAPEN
	movl	#RSTK, sp
	movab	s_fatal, r1
	jsb	puts
	halt

; ------------------------------------------------------------ console output
; putc: the character in r0. Uses nothing else.
putc:	pushl	r1
putc1:	mfpr	#TXCS, r1
	bbc	#7, r1, putc1
	mtpr	r0, #TXDB
	movl	(sp)+, r1
	rsb

; puts: the string at r1 (r1 advances). Uses r0.
puts:	movzbl	(r1)+, r0
	beql	puts9
	jsb	putc
	brb	puts
puts9:	rsb

; putdec: r0 in decimal. Uses r0.
putdec:	pushr	#^x0E			; r1-r3
	movl	r0, r1
	clrl	r3
putd1:	divl3	#10, r1, r2
	mull3	#10, r2, r0
	subl3	r0, r1, r0
	addl3	#^x30, r0, -(sp)
	incl	r3
	movl	r2, r1
	bneq	putd1
putd2:	movl	(sp)+, r0
	jsb	putc
	sobgtr	r3, putd2
	popr	#^x0E
	rsb

; ------------------------------------------------------------ data
	.align	4
pass:	.long	0
pidx:	.long	0
pent:	.long	0
runs:	.long	0
nfail:	.long	0
rnd:	.long	0
runs1:	.long	0			; the first run is over
dmode:	.long	0			; dma_on for the programs
haveref: .long	0			; the disk's sectors are at RREF
ndma:	.long	0			; transfers
; timer periods, microseconds: some as short as the handler allows
per:	.long	-1009, -40, -53, -67, -89, -113, -149, -191
	.long	-251, -331, -433, -571, -757, -43, -61, -101
s_ban1:	.asciz	"\r\nRandom VAX programs (tests/fuzz): "
s_ban2:	.asciz	", each run "
s_ban3:	.ascii	" times with other timer\r\ninterrupts and page faults, checked"
	.ascii	" against what a VAX 8600 reference\r\nsimulator left. A dot is"
	.asciz	" a pass over all of them.\r\n"
s_disk0: .ascii	"No disk is mounted on DRA0 (RP07 Unit 0): nothing is read"
	.asciz	" meanwhile.\r\n\r\n"
s_disk1: .ascii	"The disk on DRA0 (RP07 Unit 0) is read meanwhile, never"
	.asciz	" written.\r\n\r\n"
s_rep1:	.asciz	"\r\nprogram "
s_rep2:	.asciz	", pass "
s_repl:	.asciz	" log"
s_repd:	.asciz	" data"
s_reps:	.asciz	" stacks"
s_repk:	.asciz	" disk"
s_crlf:	.asciz	"\r\n"
s_sum1:	.asciz	"\r\n\r\nRuns: "
s_sum2:	.asciz	"   Failed: "
s_sum3:	.asciz	"Disk transfers: "
s_allok:
	.asciz	"All tests passed.\r\n"
s_end:	.asciz	"End of the random programs.\r\n"
s_fatal:
	.asciz	"\r\nRunner: unexpected exception, stopped.\r\n"

	.align	4
	.include "fsuite.inc"
