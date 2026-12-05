; t89_deuna - the DEUNA on the DW780's Unibus (rtl/mister/vax_deuna.v, PCSR0
; at 774510, vector 120, BR5; Akio Itoh's arty_deuna.v with a frame port),
; polled, the way 4.3BSD's de driver and VMS's XEDRIVER use it:
;
;   - PCSR1 after the power-up self-test: ready (2), a DEUNA (type 0);
;   - RSET: DNI; DNI written 1 clears it;
;   - GETPCBB; GETCMD with the port control block's functions: read the
;     default physical address (08-00-2B-00-4E-01), write and read the
;     physical address, write and read the mode, read the status, write
;     and read the ring format;
;   - START (running, 3); BOOT gives PCEI;
;   - PDMD: a 64-byte frame in one transmit buffer (STP and ENP) to
;     AA-00-04-00-01-04: the DEUNA puts our address in as the source, and
;     the bench's station at the other end of the frame port
;     (sim/cpu_tb/echo_station.v) sends it back with the addresses swapped:
;     TXI, then RXI with the frame in the first receive buffer, STP and ENP,
;     the message length 68 (the frame and its CRC, which the DEUNA
;     appends: the Ethernet CRC-32 of the 64 bytes); the transmit entry not
;     ours any more, no MTCH (the frame was not for us), no errors; the
;     second receive entry still the DEUNA's;
;   - STOP: ready again.
;
; Logged: the PCSR values and the words the DEUNA wrote (see the rtl=
; lines). The DMA goes through the adapter's map registers 0-7: Unibus
; 0-FFF is physical 20000-20FFF. The reference simulator's DEUNA needs a
; network attached; the bench's station is the network here (noref).
;@ noref
;@ rtl=18000:00000002,18004:00000880,18008:00000000,1800C:00000881,18010:00000882
;@ rtl=18014:00000008,18018:0000002B,1801C:0000014E,18020:00000882,18024:00000882
;@ rtl=18028:00000008,1802C:0000112B,18030:00003322,18034:00000882,18038:00000882
;@ rtl=1803C:00000000,18040:00000882,18044:00000000,18048:0000000A,1804C:00000020
;@ rtl=18050:00000882,18054:00000882,18058:00000040,1805C:00000400,18060:00000002
;@ rtl=18064:00000080,18068:00000400,1806C:00000002,18070:00000884,18074:00000003
;@ rtl=18078:00004085,1807C:00000888,18080:00003080,18084:00000300,18088:00000000
;@ rtl=1808C:00000300,18090:00000044,18094:00008000,18098:112B0008,1809C:00AA3322
;@ rtl=180A0:04010004,180A4:6C650090,180A8:BCB5AEA7,180AC:69D2139C,180B0:0000088F
;@ rtl=180B4:00000002,180B8:00000000
;@ board=skip
;@ clocks=3000000
LOG	= ^x18000
SCBB	= ^x11
UBA	= ^x20006000
MAP	= UBA+^x800
DE	= ^x2013F948		; Unibus 774510
PCSR0	= DE
PCSR1	= DE+2
PCSR2	= DE+4
PCSR3	= DE+6
MEM	= ^x20000		; Unibus 0 through map register 0
PCB	= MEM			; Unibus 000: the port control block
UDB	= MEM+^x10		; 010: the ring format, written
UDB2	= MEM+^x30		; 030: the ring format, read back
TXR	= MEM+^x40		; 040: the transmit ring, 2 entries of 4 words
RXR	= MEM+^x80		; 080: the receive ring, 2 entries of 4 words
TXBUF	= MEM+^x200		; 200: the frame to send
RXBUF0	= MEM+^x400		; 400, 600: the receive buffers, 256 bytes
RXBUF1	= MEM+^x600
DNI	= ^x0800
PCEI	= ^x4000
TXI	= ^x1000
RXI	= ^x2000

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
	clrl	r0			; map registers 0-7: valid, PFN 100-107
	movl	#^x80000100, r1
mapfill:
	movl	r1, @#MAP[r0]
	incl	r1
	aobleq	#7, r0, mapfill
	movc5	#0, (r0), #0, #^x800, @#MEM	; the Unibus memory cleared

; ------------------------------------------- power-up, RSET
	jsb	dniwait			; the self-test (1 ms on the bench)
	bicw3	#^xFF, r0, @#PCSR0
	movzwl	@#PCSR1, (r11)+		; 00000002: ready, a DEUNA
	movw	#^x20, @#PCSR0		; RSET
	jsb	dniwait
	movl	r0, (r11)+		; 00000880: DNI, INTR
	movw	r0, @#PCSR0		; DNI written 1: cleared (and NOOP)
	movzwl	@#PCSR0, (r11)+		; 0

; ------------------------------------------- GETPCBB, GETCMD
	movw	#^x0000, @#PCSR2	; the PCB at Unibus 0
	clrw	@#PCSR3
	movl	#1, r1			; GETPCBB
	jsb	cmd			; 00000881
	movw	#2, @#PCB		; read the default physical address
	movl	#2, r1			; GETCMD
	jsb	cmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 00000008
	movzwl	@#PCB+4, (r11)+		; 0000002B
	movzwl	@#PCB+6, (r11)+		; 0000014E: 08-00-2B-00-4E-01
	movw	#5, @#PCB		; write the physical address 08-00-2B-11-22-33
	movw	#^x0008, @#PCB+2
	movw	#^x112B, @#PCB+4
	movw	#^x3322, @#PCB+6
	jsb	cmd			; 00000882
	clrq	@#PCB+2
	movw	#4, @#PCB		; read it
	jsb	cmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 00000008
	movzwl	@#PCB+4, (r11)+		; 0000112B
	movzwl	@#PCB+6, (r11)+		; 00003322
	movw	#^xD, @#PCB		; write the mode: 0
	clrw	@#PCB+2
	jsb	cmd			; 00000882
	movw	#^xC, @#PCB		; read it
	movw	#^xFFFF, @#PCB+2
	jsb	cmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 0
	movw	#^xE, @#PCB		; read the status
	jsb	cmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 0
	movzwl	@#PCB+4, (r11)+		; 0000000A
	movzwl	@#PCB+6, (r11)+		; 00000020
	movw	#^x0040, @#UDB		; the transmit ring at 040, 4 words, 2
	movw	#^x0400, @#UDB+2
	movw	#2, @#UDB+4
	movw	#^x0080, @#UDB+6	; the receive ring at 080, 4 words, 2
	movw	#^x0400, @#UDB+8
	movw	#2, @#UDB+10
	movw	#9, @#PCB		; write the ring format from 010
	movw	#^x0010, @#PCB+2
	clrw	@#PCB+4
	jsb	cmd			; 00000882
	movw	#8, @#PCB		; read it to 030
	movw	#^x0030, @#PCB+2
	jsb	cmd			; 00000882
	movzwl	@#UDB2, (r11)+		; 00000040
	movzwl	@#UDB2+2, (r11)+	; 00000400
	movzwl	@#UDB2+4, (r11)+	; 00000002
	movzwl	@#UDB2+6, (r11)+	; 00000080
	movzwl	@#UDB2+8, (r11)+	; 00000400
	movzwl	@#UDB2+10, (r11)+	; 00000002

; ------------------------------------------- START; BOOT
	movl	#4, r1			; START
	jsb	cmd			; 00000884
	movzwl	@#PCSR1, (r11)+		; 00000003: running
	movl	#5, r1			; BOOT: not for us
	jsb	cmd			; 00004085: PCEI

; ------------------------------------------- a frame out and back
	movc3	#64, frame, @#TXBUF
	movw	#64, @#TXR		; entry 0: 64 bytes at 200, OWN STP ENP
	movw	#^x0200, @#TXR+2
	clrw	@#TXR+6
	movw	#^x8300, @#TXR+4
	movw	#256, @#RXR		; receive entries: 256 bytes at 400, 600
	movw	#^x0400, @#RXR+2
	movw	#^x8000, @#RXR+4
	movw	#256, @#RXR+8
	movw	#^x0600, @#RXR+10
	movw	#^x8000, @#RXR+12
	movl	#8, r1			; PDMD
	jsb	cmd			; 00000888
	movl	#100000, r2
rxwait:	bitw	#RXI, @#PCSR0
	bneq	rxin
	sobgtr	r2, rxwait
	movl	#^xD1, r9
rxin:	movzwl	@#PCSR0, r0
	movl	r0, (r11)+		; 00003080: TXI, RXI
	movw	r0, @#PCSR0
	movzwl	@#TXR+4, (r11)+		; 00000300: done, no MTCH, no ERRS
	movzwl	@#TXR+6, (r11)+		; 0
	movzwl	@#RXR+4, (r11)+		; 00000300: STP, ENP
	movzwl	@#RXR+6, (r11)+		; 00000044: 64 bytes and the CRC
	movzwl	@#RXR+12, (r11)+	; 00008000: still the DEUNA's
	movl	@#RXBUF0, (r11)+	; 112B0008: to 08-00-2B-11-22-33,
	movl	@#RXBUF0+4, (r11)+	; 00AA3322
	movl	@#RXBUF0+8, (r11)+	; 04010004: from AA-00-04-00-01-04
	movl	@#RXBUF0+12, (r11)+	; 6C650090: type 9000, the data
	movl	@#RXBUF0+60, (r11)+	; BCB5AEA7
	movl	@#RXBUF0+64, (r11)+	; 69D2139C: the CRC

; ------------------------------------------- STOP
	movl	#15, r1			; STOP
	jsb	cmd			; 0000088F
	movzwl	@#PCSR1, (r11)+		; 00000002: ready
	movl	r9, (r11)+		; 0: no timeout, no unexpected interrupt
	halt

; a port command (r1): log PCSR0 when DNI or PCEI comes, then clear them
cmd:	movw	r1, @#PCSR0
	jsb	dniwait
	movl	r0, (r11)+
	bicw3	#^xFF, r0, @#PCSR0	; written 1: cleared; NOOP
	rsb
dniwait:
	movl	#40000, r2
dni1:	movzwl	@#PCSR0, r0
	bitw	#DNI+PCEI, r0
	bneq	dni2
	sobgtr	r2, dni1
	movl	#^xD0, r9
dni2:	rsb

; the frame: to AA-00-04-00-01-04, the source left to the DEUNA, type 9000
frame:	.byte	^xAA, ^x00, ^x04, ^x00, ^x01, ^x04, ^x00, ^x00, ^x00, ^x00, ^x00, ^x00, ^x90, ^x00, ^x65, ^x6C
	.byte	^x73, ^x7A, ^x81, ^x88, ^x8F, ^x96, ^x9D, ^xA4, ^xAB, ^xB2, ^xB9, ^xC0, ^xC7, ^xCE, ^xD5, ^xDC
	.byte	^xE3, ^xEA, ^xF1, ^xF8, ^xFF, ^x06, ^x0D, ^x14, ^x1B, ^x22, ^x29, ^x30, ^x37, ^x3E, ^x45, ^x4C
	.byte	^x53, ^x5A, ^x61, ^x68, ^x6F, ^x76, ^x7D, ^x84, ^x8B, ^x92, ^x99, ^xA0, ^xA7, ^xAE, ^xB5, ^xBC

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	movl	r9, (r11)+
	halt
