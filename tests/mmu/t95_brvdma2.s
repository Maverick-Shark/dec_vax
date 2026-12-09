; t95_brvdma2 - a BRRVR read while a Unibus device does DMA in bursts that
; follow each other at once, as a DEUNA does (16 cycles, the bus back, a
; new NPR). t83 has one burst; here the burst ends and the device asks
; again straight away. Found with Akio Itoh's DEUNA on his Arty S7 port:
; 4.3BSD panicked under bulk telnet output with a machine check (mbox
; error, MEAR 20006034 = BRRVR 5, SBI timeout): the vector read gave way to
; DMA (t83's fix), and each new burst was granted before the read got the
; bus again, past the SBI's 102.4 us. Now, once the vector read has given
; way, no new NPR is granted until the read is done.
;
; The device asks for BR5 and starts a DATI of 512 words (two map pages,
; far more than 102.4 us) in bursts of 16 (CSR<8>, sim/cpu_tb/ubdev.v); a
; few microseconds later the CPU reads BRRVR 5 (polled: IFS without BRIE).
; Logged: the vector; 1 if WC was not yet 0 when the vector came (the read
; did not wait for the whole DMA); the device's CSR after its DONE (no NXM,
; the request gone with the grant), the sum of the words it read, WC and
; BA; UASR; R9 (0: no machine check, no timeout).
;@ noref
;@ rtl=18000:00000154,18004:00000001,18008:00000141,1800C:00000100
;@ rtl=18010:00000000,18014:00000400,18018:00000000,1801C:00000000
;@ board=skip
;@ clocks=3000000
LOG	= ^x18000
SCBB	= ^x11
UBA	= ^x20006000
UACR	= UBA+^x04
UASR	= UBA+^x08
BRRVR	= UBA+^x30
MAP	= UBA+^x800
UB	= ^x20100000		; Unibus 0
CSR	= UB+^x3FF00		; the test device, 777400
VEC	= CSR+2
BA	= CSR+4
BAE	= CSR+6
WC	= CSR+8
DAT	= CSR+^xA
MEMA	= ^x20000		; maps 0 and 1: the direct data path

	.org	^x1000
start:	movl	#^xE000, sp		; interrupt stack (PSL<IS> is set)
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	movl	#MEMA, r0		; the words 1 to 512
	movl	#1, r1
fill:	movw	r1, (r0)+
	aobleq	#512, r1, fill
	movl	#^x80000100, @#MAP	; map 0: valid, DDP, MEMA
	movl	#^x80000101, @#MAP+4	; map 1: the next page
	movl	#^x40, @#UACR		; IFS without BRIE: polled

	movw	#^x0154, @#VEC
	clrw	@#BA
	clrw	@#BAE
	movw	#512, @#WC
	clrw	@#DAT
	movw	#^x8160, @#CSR		; GO: DATI, 512 words in bursts of 16; BR5
	movl	#10, r1			; let the CSR write and the DMA start
wait:	sobgtr	r1, wait
	movl	@#BRRVR+4, (r11)+	; 00000154: the vector
	movzwl	@#WC, r2		; the words still to go
	clrl	r3
	tstl	r2
	beql	nowc
	incl	r3
nowc:	movl	r3, (r11)+		; 1: the vector came during the DMA
	jsb	done
	movzwl	@#CSR, (r11)+		; 00000141: DONE, bursts, BR5 level, no NXM
	movzwl	@#DAT, (r11)+		; 00000100: 1 + 2 + ... + 512, 16 bits
	movzwl	@#WC, (r11)+		; 0
	movzwl	@#BA, (r11)+		; 00000400
	movl	@#UASR, (r11)+		; 0
	movl	r9, (r11)+		; 0
	halt

; wait for the device's DONE
done:	movl	#20000, r1
done1:	bitw	#1, @#CSR
	bneq	done2
	sobgtr	r1, done1
	movl	#^xD0, r9
done2:	rsb

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	movl	#LOG+^x1C, r11
	movl	r9, (r11)+
	halt
