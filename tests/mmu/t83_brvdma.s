; t83_brvdma - a BRRVR read while a Unibus device is master for a DMA burst
; (EK-DW780-TD-001 2.6, 2.7). Akio Itoh's DEUNA found it on his Arty S7 port
; of the core: the adapter's microsequencer waited in U_BRV1 for the Unibus
; to be free and served a master's DMA cycles only when idle, so the
; device waited for slave sync and the vector read waited for the bus. With
; the bench's test device (sim/cpu_tb/ubdev.v), which gives up after 10 us
; without slave sync, the DMA stopped with NXM; a device that waits, as the
; DEUNA does, kept the vector read until the SBI timed out (a machine
; check). Now the cycles that come while the vector read waits are served,
; and the read starts again: the burst ends, then the read takes the bus
; and the vector.
;
; The device asks for BR5 and starts a DATI burst of 32 words in one CSR
; write; a few microseconds later, with the burst under way, the CPU reads
; BRRVR 5 (polled: IFS without BRIE). Logged: the vector; the device's CSR
; after its DONE (no NXM, the request gone with the grant), the sum of the
; words it read, WC and BA; UASR; R9 (0: no machine check, no timeout).
;@ noref
;@ rtl=18000:00000154,18004:00000041,18008:00000210,1800C:00000000,18010:00000040
;@ rtl=18014:00000000,18018:00000000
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
MEMA	= ^x20000		; map 0: the direct data path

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
	movl	#MEMA, r0		; the words 1 to 32
	movl	#1, r1
fill:	movw	r1, (r0)+
	aobleq	#32, r1, fill
	movl	#^x80000100, @#MAP	; map 0: valid, DDP, MEMA
	movl	#^x40, @#UACR		; IFS without BRIE: polled

	movw	#^x0154, @#VEC
	clrw	@#BA
	clrw	@#BAE
	movw	#32, @#WC
	clrw	@#DAT
	movw	#^x8060, @#CSR		; GO: DATI, 32 words; and BR5
	movl	#10, r1			; let the CSR write and the burst start
wait:	sobgtr	r1, wait
	movl	@#BRRVR+4, (r11)+	; 00000154: the vector, after the burst
	jsb	done
	movzwl	@#CSR, (r11)+		; 00000041: DONE, BR5 level, no NXM
	movzwl	@#DAT, (r11)+		; 00000210: 1 + 2 + ... + 32
	movzwl	@#WC, (r11)+		; 0
	movzwl	@#BA, (r11)+		; 00000040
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
	movl	#LOG+^x18, r11
	movl	r9, (r11)+
	halt
