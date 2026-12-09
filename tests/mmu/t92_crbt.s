; t92_crbt - the VAX 8600's console reboot: a write to CRBT (IPR 48)
; reboots the console (Console Software Specification 3.4.2, 5.10,
; 10.1.2). While it reboots nothing serves the CPU: TXCS<7> stays clear,
; and TODR, which the console's kernel adds 1 to every 10 ms, stands
; still. When the console program runs again it finds the CPU running and
; says so: 40 from the logical console (RXDB<11:8> = 3), and TODR has the
; time of year again, the reboot's length later. DEC's EDKAX, test 4,
; checks the same (TODR still 15 ms after the write, then 40 from line 3).
;
; With only the logical console enabled (its microcode version request
; first, to see it work before), the test writes CRBT early in a 10 ms
; and polls: TODR, TXCS, then RXCS. Until RXCS<7> sets, every TODR read
; must be the one taken at the write (R6 bit 0) and TXCS<7> clear (bit 1);
; afterwards TODR must have moved on (bit 2), and the loop must have run
; (bit 3). The bench's reboot is 24 ms, the core's 2 s; nothing here
; depends on which.
; The reference simulator does not model CRBT: noref.
;@ start=1000
;@ noref
;@ rtl=8000:00080380,8004:000D0312,8008:000D0301,800C:000D0300
;@ rtl=8010:000D0340,8014:00000000,8018:00010080
;@ expect=R0:0,R1:0,R2:0,R3:0,R4:0,R5:0,R6:0,R7:0,R8:0
;@ clocks=4000000
	.org	^x1000
	movl	#^x9000, sp		; SP known at the end (mmutest.bin's
					; runner leaves its own in it)
	clrl	r6
	clrl	r7
	mtpr	#^x88000, #^x22		; TXCS: WMASK, enable line 3 only
w1:	mfpr	#^x22, r1
	bbc	#7, r1, w1
	movl	r1, @#^x8000		; 00080380: enable 3, ID 3, ready
	mtpr	#^x12, #^x23		; TXDB: microcode version
	movl	#^x8004, r8
	movl	#3, r2			; 12, 01, 00
w2:	mfpr	#^x20, r0		; RXCS
	bbc	#7, r0, w2
	mfpr	#^x21, (r8)+		; RXDB
	sobgtr	r2, w2
	mfpr	#^x1B, r1		; TODR: wait for it to change, so that
w3:	mfpr	#^x1B, r2		; the write comes early in a 10 ms
	cmpl	r1, r2
	beql	w3
	mtpr	#0, #^x48		; CRBT: the console reboots
	mfpr	#^x1B, r3		; TODR at the reboot
w4:	incl	r7
	mfpr	#^x1B, r4		; TODR, TXCS, then RXCS: what was read
	mfpr	#^x22, r5		; before RXCS<7> was set was read
	mfpr	#^x20, r0		; during the reboot
	bbs	#7, r0, w5
	cmpl	r4, r3
	beql	s1
	bisl2	#1, r6			; TODR moved during the reboot
s1:	bbc	#7, r5, w4
	bisl2	#2, r6			; a line was offered during the reboot
	brb	w4
w5:	mfpr	#^x21, (r8)+		; RXDB: 000D0340, the reboot is done
	mfpr	#^x1B, r4
	cmpl	r4, r3
	bneq	s2
	bisl2	#4, r6			; TODR did not go on afterwards
s2:	cmpl	r7, #20
	bgeq	s3
	bisl2	#8, r6			; the reboot was over too soon
s3:	movl	r6, (r8)+		; 0
	mtpr	#^x18000, #^x22		; TXCS: enable line 0 only
w6:	mfpr	#^x22, r1
	bbc	#7, r1, w6
	movl	r1, (r8)+		; 00010080: enable 0, ID 0, ready
	clrl	r0
	clrl	r1
	clrl	r2
	clrl	r3
	clrl	r4
	clrl	r5
	clrl	r7
	clrl	r8
	halt
