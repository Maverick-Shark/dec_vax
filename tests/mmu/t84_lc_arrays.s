; t84_lc_arrays - the VAX 8600 logical console's memory array
; configuration (function 13): enable only the logical console (TXCS<19>,
; write mask TXCS<15>), wait for TXCS<7> with TXCS<11:8> = 3, send 13, take
; the four bytes of the answer from RXDB (RXDB<11:8> = 3): 13, the slots
; in use (one bit a slot), the array types of slots 1-4 and of slots 5-8 -
; for 32 MB, two 16 MB arrays in slots 1 and 2: 13, 03, 05, 00. Then the
; microcode version (12), to see the queue go on after a four-byte answer,
; and the transmitter back to the console terminal.
; The reference simulator (and Akio Itoh's Arty S7 port, which answers as
; it does) sends the number of arrays, 02, as the second byte; DEC's EDKAX
; (test 6) reads it as the 8600 console's slot mask, slot 2 alone, and
; finds slot 1 holding an array the mask leaves out.
;@ start=1000
;@ dump=8000:9
;@ rtl=8008:000D0303
	.org	^x1000
	movl	#^x9000, sp		; SP known at the end (mmutest.bin's
					; runner leaves its own in it)
	mtpr	#^x88000, #^x22		; TXCS: WMASK, enable line 3 only
w1:	mfpr	#^x22, r1
	bbc	#7, r1, w1
	movl	r1, @#^x8000		; 00080380: enable 3, ID 3, done
	mtpr	#^x13, #^x23		; TXDB: the array configuration
	movl	#4, r2
	movl	#^x8004, r3
	jsb	answer			; 0D13, 0D03, 0D05, 0D00 (and carrier)
w4:	mfpr	#^x22, r1		; line 3 ready again
	bbc	#7, r1, w4
	mtpr	#^x12, #^x23		; TXDB: microcode version
	movl	#3, r2
	jsb	answer
	mtpr	#^x18000, #^x22		; TXCS: enable line 0 only
w3:	mfpr	#^x22, r1
	bbc	#7, r1, w3
	movl	r1, @#^x8020		; 00010080: enable 0, ID 0, done
	clrl	r0
	clrl	r1
	clrl	r2
	clrl	r3
	halt

; take r2 bytes from RXDB into (r3)+
answer:	mfpr	#^x20, r0		; RXCS
	bbc	#7, r0, answer
	mfpr	#^x21, r0		; RXDB
	movl	r0, (r3)+
	sobgtr	r2, answer
	rsb
