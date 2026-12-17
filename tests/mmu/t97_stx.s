; t97_stx - the VAX 8600 console block storage: STXCS (IPR 4C) and STXDB
; (IPR 4D), the CPU's way to the console's RL02 (rtl/mister/vax_stx.v; VAX
; Hardware Handbook, Volume 1, 1986, "Console Block Storage"). A request
; is a write of STXCS (DISK FUNC <3:0>, DISK ADDR <23:8>, INT ENB <6>);
; RDY <7> sets again with the console's answer in STAT <31:24>. The bench's
; console pack is a generated disk: word k of block L is k + 256 * (L ^
; L>>8 ^ L>>16) (low bytes).
;
; What DEC's programs expect of each answer (VMB's driver, the Diagnostic
; Supervisor's, EDKAX tests 17 and 18), checked here:
;  8000      STXCS at power-up: ready, no status, the write-only fields 0
;  8004-8010 device status (function 4) twice: 4 with the controller's CS
;            (controller and drive ready), then 1 with the drive's status
;            (an RL02, heads out, brushes home, lock on); the STXDB write
;            before is no data for a later write
;  8014-801C read block 5: 256 answers of 2, each with the next word (no
;            word wrong), then 1
;  8020-802C write block 7 as VMB and EDKAX do (the request, then the word
;            after its answer): 256 answers of 2, then 1; read back
;  8030-803C write block 9 as the Diagnostic Supervisor does (the word,
;            then the request): 255 answers of 2, then 1; read back
;  8040-8044 abort during a read: 2, then 3
;  8048-8054 device status during a write: protocol error 80; reset
;            (function 2) answers 4, then 1
;  8058-805C a block beyond the pack: hardware error 81; function 1 (not
;            assigned): protocol error 80
;  8060-806C INT ENB: one interrupt through SCB F0 at IPL 14 when RDY sets
;            (the handler reads STXCS: 2, ready), STXDB the block's first
;            word; none for a request without INT ENB
; The reference simulator's console storage differs (status codes 80 and
; 81 decimal, device status always 4, the word before the request not
; taken): noref.
; Not on the board (mkboard.py): it writes blocks 7 and 9 of the pack.
;@ start=1000
;@ noref
;@ board=skip
;@ disk2=pattern
;@ rtl=8000:00000080,8004:04000080,8008:00000081,800C:01000080
;@ rtl=8010:0000009D,8014:00000100,8018:00000000,801C:01000080
;@ rtl=8020:00000100,8024:01000080,8028:00000100,802C:00000000
;@ rtl=8030:000000FF,8034:01000080,8038:00000100,803C:00000000
;@ rtl=8040:02000080,8044:03000080,8048:02000080,804C:80000080
;@ rtl=8050:04000080,8054:01000080,8058:81000080,805C:80000080
;@ rtl=8060:00000001,8064:02000080,8068:00001000,806C:00000001
;@ expect=R0:0,R1:0,R2:0,R3:0,R4:0,R5:0,R6:0,R7:0
;@ clocks=3000000
	.org	^x1000
	movl	#^x9000, sp
	movl	#stxh+1, @#^x20F0	; SCB F0: console block storage
	mtpr	#^x2000, #^x11		; SCBB
	mfpr	#^x4C, @#^x8000		; STXCS at power-up
	mtpr	#^xBEEF, #^x4D		; STXDB: no write takes it
; device status, twice
	movl	#4, r0
	bsbw	req
	movl	r1, @#^x8004
	movl	r2, @#^x8008
	bsbw	req
	movl	r1, @#^x800C
	movl	r2, @#^x8010
; read block 5
	movl	#^x506, r0
	movl	#^x0500, r3		; its words: 0500, 0501, ...
	movl	#1, r4
	bsbw	rdblk
	movl	r7, @#^x8014
	movl	r6, @#^x8018
	movl	r1, @#^x801C
; write block 7, the request first; read it back
	movl	#^x705, r0
	movl	#^x5A00, r3		; 5A00, 5B01, 5C02, ...
	movl	#^x0101, r4
	bsbw	wrvmb
	movl	r7, @#^x8020
	movl	r1, @#^x8024
	movl	#^x706, r0
	bsbw	rdblk
	movl	r7, @#^x8028
	movl	r6, @#^x802C
; write block 9, the word first; read it back
	movl	#^x905, r0
	movl	#^xFF00, r3		; FF00, FEFF, FEFE, ...
	movl	#^xFFFF, r4
	bsbw	wrds
	movl	r7, @#^x8030
	movl	r1, @#^x8034
	movl	#^x906, r0
	bsbw	rdblk
	movl	r7, @#^x8038
	movl	r6, @#^x803C
; abort during a read
	movl	#^x306, r0
	bsbw	req
	movl	r1, @#^x8040
	movl	#3, r0
	bsbw	req
	movl	r1, @#^x8044
; device status during a write, then reset
	movl	#^x305, r0
	bsbw	req
	movl	r1, @#^x8048
	movl	#4, r0
	bsbw	req
	movl	r1, @#^x804C
	movl	#2, r0
	bsbw	req
	movl	r1, @#^x8050
	bsbw	req
	movl	r1, @#^x8054
; a block beyond the pack; function 1
	movl	#^xFFFF06, r0
	bsbw	req
	movl	r1, @#^x8058
	movl	#1, r0
	bsbw	req
	movl	r1, @#^x805C
; the interrupt: read block 10 with INT ENB, at IPL 13
	clrl	@#^x8060
	mtpr	#^x13, #^x12
	mtpr	#^x1046, #^x4C
	movl	#2000, r2
iw1:	tstl	@#^x8060
	bneq	iw2
	sobgtr	r2, iw1
iw2:	mtpr	#^x1F, #^x12
	mfpr	#^x4D, @#^x8068		; block 10's first word: 1000
	movl	#3, r0			; abort, no INT ENB: no interrupt
	bsbw	req
	mtpr	#^x13, #^x12
	movl	#200, r2
iw3:	sobgtr	r2, iw3
	mtpr	#^x1F, #^x12
	movl	@#^x8060, @#^x806C	; still 1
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

; write a block, the request first, the word after its answer of 2
wrvmb:	clrl	r7
	movl	r3, r5
wv1:	bsbw	req
	cmpzv	#24, #8, r1, #2
	bneq	wv2
	incl	r7
	mtpr	r5, #^x4D
	addw2	r4, r5
	cmpl	r7, #300
	blss	wv1
wv2:	rsb

; write a block, the word first, then the request
wrds:	clrl	r7
	movl	r3, r5
wd1:	mtpr	r5, #^x4D
	addw2	r4, r5
	bsbw	req
	cmpzv	#24, #8, r1, #2
	bneq	wd2
	incl	r7
	cmpl	r7, #300
	blss	wd1
wd2:	rsb

	.align	4			; an SCB vector's handler is longword aligned
stxh:	incl	@#^x8060
	mfpr	#^x4C, @#^x8064
	rei
