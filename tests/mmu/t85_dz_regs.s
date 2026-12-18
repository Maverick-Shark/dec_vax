; t85_dz_regs - the DZ11 on the DW780's Unibus (rtl/mister/vax_dz11.v, CSR
; 760100, vectors 300/304, BR5), as the DZ11 User's Guide (EK-DZ110-UG-002)
; and Technical Manual (EK-DZ110-TM-002) describe it:
;
;   - the registers after a master clear, TCR by words and bytes, and by
;     BISW2 and BICW2 (a DATIP and a DATO: the VAX's byte and word modify
;     of a Unibus register);
;   - the master clear: CLR reads 1 while it lasts (15 us), and clears the
;     CSR and the line enables, not DTR;
;   - 4.3BSD's dzprobe: TIE and MSE, line 0 enabled - one transmitter
;     interrupt (IPL 15, SCB 14C, BRRVR 304), and no other while TRDY stays
;     set; TIE off and on again gives a second one (an interrupt for each
;     time the condition becomes true, as DEC's interrupt chip does);
;   - the transmitter scanner: lines 0, 3 and 5 enabled, TLINE goes round
;     them; each UART takes a second character while its first goes out
;     (holding and shift registers), and then none is ready until the
;     first character is gone - line 0's, the first to start.
;
; The reference simulator's DZ11 has no master clear time and finds a line
; at once: this test is checked against the manuals' behaviour (noref).
; Runs on the board too (nothing on line 0 is needed).
;@ noref
;@ rtl=18000:00000000,18004:00000000,18008:00000000,1800C:00000F01,18010:00008103
;@ rtl=18014:00008F03,18018:00000010,1801C:00000001,18020:00000000,18024:00008100
;@ rtl=18028:000000C4,1802C:00000001,18030:0000C020,18034:000000C4,18038:00000002
;@ rtl=1803C:00000000,18040:00000003,18044:00000005,18048:00000000,1804C:00000003
;@ rtl=18050:00000005,18054:00000020,18058:00008020,1805C:00000000,18060:00000000
;@ clocks=4000000
LOG	= ^x18000
SCBB	= ^x11
IPL	= ^x12
UBA	= ^x20006000
UACR	= UBA+^x04
BRRVR	= UBA+^x30
DZ	= ^x2013E040		; Unibus 760100
CSR	= DZ			; CSR
RBUF	= DZ+2			; RBUF (read), LPR (write)
LPR	= DZ+2
TCR	= DZ+4
MSR	= DZ+6			; MSR (read), TDR (write)
TDR	= DZ+6

	.org	^x1000
start:	movl	#^xE000, sp		; interrupt stack (PSL<IS> is set)
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	movab	h14c+1, @#^x14C		; TR 3, BR5: IPL 15
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	clrl	r5
	movw	#^x10, @#CSR		; a DZ11 as after INIT: CLR, and DTR off
	jsb	clrwait
	clrw	@#TCR

; ------------------------------------------- the registers
	movzwl	@#CSR, (r11)+		; 0
	movzwl	@#TCR, (r11)+		; 0
	movzwl	@#RBUF, (r11)+		; 0: no DATA VALID, the silo is empty
	movw	#^x0F01, @#TCR		; DTR 0-3, line 0 enabled
	movzwl	@#TCR, (r11)+		; 00000F01
	movb	#^x03, @#TCR		; the line enables alone
	movb	#^x81, @#TCR+1		; DTR alone
	movzwl	@#TCR, (r11)+		; 00008103
	bisw2	#^x0E00, @#TCR		; a modify: DATIP, then DATO
	movzwl	@#TCR, (r11)+		; 00008F03
	bicw2	#^x0E00, @#TCR

; ------------------------------------------- the master clear
	movw	#^x5068, @#CSR		; TIE, SAE, RIE, MSE, MAINT
	movw	#^x0010, @#CSR		; CLR
	movzwl	@#CSR, (r11)+		; 00000010: CLR, the rest cleared
	jsb	clrwait
	cmpl	r4, #3			; read at least 3 times as 1 (15 us)
	bgeq	clr1
	movl	#^xC3, r9
clr1:	movl	#1, (r11)+		; 1
	movzwl	@#CSR, (r11)+		; 0
	movzwl	@#TCR, (r11)+		; 00008100: DTR stays, no line enabled

; ------------------------------------------- 4.3BSD's dzprobe
	movl	#^x60, @#UACR		; IFS, BRIE
	movw	#^x4020, @#CSR		; TIE, MSE
	movw	#^x0001, @#TCR		; line 0 (DTR off)
	mtpr	#^x14, #IPL		; the interrupt: 000000C4 (304)
	movl	#400, r1		; a while: no second interrupt
pw1:	sobgtr	r1, pw1
	mtpr	#^x1F, #IPL
	movl	r5, (r11)+		; 1
	movzwl	@#CSR, (r11)+		; 0000C020: TRDY, TIE, MSE, TLINE 0
	movw	#^x0020, @#CSR		; TIE off
	movw	#^x4020, @#CSR		; and on: TIE and TRDY become true again
	mtpr	#^x14, #IPL		; 000000C4
	movl	#400, r1
pw2:	sobgtr	r1, pw2
	mtpr	#^x1F, #IPL
	movl	r5, (r11)+		; 2
	clrl	@#UACR
	movw	#^x10, @#CSR
	jsb	clrwait

; ------------------------------------------- the transmitter scanner
	movw	#^x0F18, @#LPR		; line 0: 19200 baud, 8 bits
	movw	#^x0F1B, @#LPR		; line 3
	movw	#^x0F1D, @#LPR		; line 5
	movw	#^x0029, @#TCR		; lines 0, 3 and 5
	movw	#^x0020, @#CSR		; MSE
	movl	#6, r3
scan1:	jsb	trdyw
	movzwl	@#CSR, r0
	ashl	#-8, r0, r0
	bicl2	#^xFFFFFFF8, r0
	movl	r0, (r11)+		; TLINE: 0, 3, 5, 0, 3, 5
	movb	#^x55, @#TDR		; TBUF
	sobgtr	r3, scan1
	movl	#20, r1			; more than 1.9 us
pw3:	sobgtr	r1, pw3
	bicw3	#^x0700, @#CSR, r0	; (TLINE means nothing without TRDY)
	movzwl	r0, (r11)+		; 00000020: every line has two characters
	jsb	trdyw			; line 0's first character gone (520 us)
	movzwl	@#CSR, (r11)+		; 00008020: TRDY, TLINE 0
	movw	#^x10, @#CSR		; clear the DZ11 for what comes next
	jsb	clrwait
	clrw	@#TCR
	movl	r9, (r11)+		; 0
	movl	@#BRRVR+4, (r11)+	; 0: nothing waiting
	halt

; wait for the end of a master clear (CLR reads 0); r4: the reads
clrwait:
	clrl	r4
cw1:	incl	r4
	bitw	#^x10, @#CSR
	beql	cw2
	cmpl	r4, #100000
	blss	cw1
	movl	#^xC1, r9
cw2:	rsb

; wait for TRDY
trdyw:	movl	#200000, r1
tw1:	tstw	@#CSR
	blss	tw2
	sobgtr	r1, tw1
	movl	#^xC2, r9
tw2:	rsb

	.align	4
h14c:	movl	@#BRRVR+4, (r11)+	; the vector
	incl	r5
	rei

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	halt
