; t98_stxwl - the console block storage with the console RL02 write locked
; (a read-only image, as the drive's WRITE PROT button makes it;
; rtl/mister/vax_stx.v): the drive's status word says so (WL, <13>), a
; write is a hardware error (81) at its first request, whichever order the
; word and the request come in, and reads still work. EDKAX test 17 asks
; the operator to press WRITE PROT and writes until a write fails.
;  8000-800C device status: 4 with the controller's CS, 1 with the drive's
;            status, write locked (209D)
;  8010      a write, the request first: 81
;  8014      a write, the word first: 81
;  8018-8020 a read of block 7: 256 answers of 2, no word wrong, then 1
; Not on the board (mkboard.py): it needs a generated pack.
;@ start=1000
;@ noref
;@ board=skip
;@ disk2=pattern:ro
;@ rtl=8000:04000080,8004:00000081,8008:01000080,800C:0000209D
;@ rtl=8010:81000080,8014:81000080,8018:00000100,801C:00000000
;@ rtl=8020:01000080
;@ expect=R0:0,R1:0,R2:0,R3:0,R4:0,R5:0,R6:0,R7:0
;@ clocks=1000000
	.org	^x1000
	movl	#^x9000, sp
	movl	#4, r0			; device status, twice
	bsbw	req
	movl	r1, @#^x8000
	movl	r2, @#^x8004
	bsbw	req
	movl	r1, @#^x8008
	movl	r2, @#^x800C
	movl	#^x705, r0		; write block 7, the request first
	bsbw	req
	movl	r1, @#^x8010
	mtpr	#^x1234, #^x4D		; the word first
	bsbw	req
	movl	r1, @#^x8014
	movl	#^x706, r0		; read block 7
	movl	#^x0700, r3
	movl	#1, r4
	bsbw	rdblk
	movl	r7, @#^x8018
	movl	r6, @#^x801C
	movl	r1, @#^x8020
	clrl	r0
	clrl	r1
	clrl	r2
	clrl	r3
	clrl	r4
	clrl	r5
	clrl	r6
	clrl	r7
	halt

; a request: STXCS <- r0, wait for RDY; r1 = STXCS, r2 = STXDB
req:	mtpr	r0, #^x4C
rq1:	mfpr	#^x4C, r1
	bbc	#7, r1, rq1
	mfpr	#^x4D, r2
	rsb

; read a block (r0 the request): r7 = answers of 2, r6 = words not
; r3 + k * r4 (word k), r1 = the last answer
rdblk:	clrl	r6
	clrl	r7
	movl	r3, r5
rb1:	bsbw	req
	cmpzv	#24, #8, r1, #2
	bneq	rb3
	incl	r7
	cmpw	r2, r5
	beql	rb2
	incl	r6
rb2:	addw2	r4, r5
	cmpl	r7, #300
	blss	rb1
rb3:	rsb
