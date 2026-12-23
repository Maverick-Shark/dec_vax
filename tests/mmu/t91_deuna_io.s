; t91_deuna_io - the DEUNA's datagram service, after the DEUNA User's Guide
; (EK-DEUNA-UG-001: "UG"), 4.5-4.9: the rings, chaining, the errors in the
; entries, the modes, the counters. The bench's station at the other end of
; the frame port (sim/cpu_tb/echo_station.v) sends every packet back with
; its addresses swapped, and refuses one of type 99-99 (RTRY). Each case
; starts the DEUNA again (STOP, START: the rings from their first entries):
;
;  1 no receive buffer: thirteen packets sent come back; twelve wait in the
;    DEUNA's own memory (as many as EVDWB sends without a loss), the
;    thirteenth is lost: RCBI; given a buffer, the first of them comes;
;  2 a packet sent from two entries (STP, then ENP): the first given back
;    without status; received whole in one buffer: STP, ENP, 68 bytes;
;  3 received in three buffers of 32 bytes (chaining): STP in the first,
;    ENP and the length (with the CRC) in the last;
;  4 DRDC: one buffer, truncated: NCHN, the 32 bytes placed;
;  5 chaining, the next buffer not owned: truncated, BUFL and ERRS;
;  6 without TPAD: an entry owned without STP (BUFL), a packet of 20 bytes
;    (BUFL), one the wire refuses (RTRY); none comes back;
;  7 TPAD and LOOP: 20 bytes to itself, padded to 60, looped back inside:
;    MTCH; received with the CRC of the 60 bytes;
;  8 HDPX clear: a broadcast; the DEUNA receives what it sent (CRC set, as
;    UG table 4-22 says), then the station's answer;
;  9 the counters (UG table 4-21), then read and cleared.
;
; The reference simulator's DEUNA needs a network attached; the bench's
; station is the network here (noref).
;@ noref
;@ rtl=18000:00001480,18004:00000300,18008:00002080,1800C:00000300,18010:00000044
;@ rtl=18014:69D2139C,18018:00003080,1801C:00000200,18020:00000100,18024:00000000
;@ rtl=18028:00000300,1802C:00000044,18030:112B0008,18034:69D2139C,18038:00000200
;@ rtl=1803C:00000000,18040:00000100,18044:00000044,18048:69D2139C,1804C:00000300
;@ rtl=18050:00002020,18054:00004300,18058:00008020,1805C:00001080,18060:00000000
;@ rtl=18064:00004100,18068:00008000,1806C:00004300,18070:00008000,18074:00004300
;@ rtl=18078:00000400,1807C:00002300,18080:00000000,18084:00000300,18088:00000040
;@ rtl=1808C:112B0008,18090:00083322,18094:06050403,18098:00000000,1809C:E0B0A0CE
;@ rtl=180A0:00002300,180A4:00004B00,180A8:00000044,180AC:FFFFFFFF,180B0:0008FFFF
;@ rtl=180B4:27E2B77D,180B8:00000300,180BC:00000044,180C0:112B0008,180C4:FFFF3322
;@ rtl=180C8:DAC447A5,180CC:00000020,180D0:00000005,180D4:00000001,180D8:00000001
;@ rtl=180DC:000000F6,180E0:00000003,180E4:00000012,180E8:00000001,180EC:00000384
;@ rtl=180F0:00000032,180F4:00000001,180F8:00000001,180FC:00000000,18100:00000000
;@ rtl=18104:00000000
;@ board=skip
;@ clocks=6000000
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
UDB	= MEM+^x10		; 010: the ring format
TXR	= MEM+^x100		; 100: the transmit ring, 4 entries of 4 words
RXR	= MEM+^x140		; 140: the receive ring, 4 entries of 4 words
CTR	= MEM+^x180		; 180: the counters
DNI	= ^x0800
PCEI	= ^x4000
TXI	= ^x1000
RXI	= ^x2000
RCBI	= ^x0400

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
	movc3	#64, frame, @#MEM+^x200	; 200: A, to AA-00-04-00-01-04
	movc3	#64, frame, @#MEM+^x240	; 240: the same, sent from two entries
	movc3	#20, frame, @#MEM+^x280	; 280: its first 20 bytes
	movc3	#64, frame, @#MEM+^x2C0	; 2C0: A of type 99-99
	movw	#^x9999, @#MEM+^x2CC
	movc3	#20, frame7, @#MEM+^x300	; 300: 20 bytes to itself
	movc3	#64, frame, @#MEM+^x340	; 340: A to everyone
	movl	#-1, @#MEM+^x340
	movw	#-1, @#MEM+^x344

	jsb	dniwait			; the power-up self-test
	bicw3	#^xFF, r0, @#PCSR0
	clrw	@#PCSR2			; the PCB at Unibus 0
	clrw	@#PCSR3
	movl	#1, r1			; GET PCBB
	jsb	cmd
	movw	#^x100, @#UDB		; the rings: 4 entries of 4 words each
	movw	#^x400, @#UDB+2
	movw	#4, @#UDB+4
	movw	#^x140, @#UDB+6
	movw	#^x400, @#UDB+8
	movw	#4, @#UDB+10
	movw	#^o11, @#PCB		; write ring format
	movw	#^x10, @#PCB+2
	clrw	@#PCB+4
	jsb	getcmd
	movw	#5, @#PCB		; write the physical address 08-00-2B-11-22-33
	movw	#^x0008, @#PCB+2
	movw	#^x112B, @#PCB+4
	movw	#^x3322, @#PCB+6
	jsb	getcmd
	movl	#^x1001, r1		; TPAD, HDPX
	jsb	setmode

; ------------------------------------------- 1: no receive buffer
	jsb	restart
	clrl	r8
t1:	extzv	#0, #2, r8, r4		; TX0-3: A, 64 bytes, OWN STP ENP
	movl	#64, r5
	movl	#^x200, r6
	movl	#^x8300, r7
	jsb	txent
	jsb	pdmd
	cmpl	r8, #12
	beql	t11
	movl	#TXI, r3
	jsb	await
	movl	#300, r2		; and back
t12:	sobgtr	r2, t12
	incl	r8
	brb	t1
t11:	movl	#RCBI, r3		; the thirteenth
	jsb	await
	movl	r0, (r11)+		; 00001480: TXI, RCBI
	movzwl	@#TXR+4, (r11)+		; 00000300: sent, no MTCH
	movl	#0, r4			; RX0: 128 bytes at 400
	movl	#128, r5
	movl	#^x400, r6
	jsb	rxent
	jsb	pdmd
	movl	#RXI, r3
	jsb	await
	movl	r0, (r11)+		; 00002080: RXI
	movzwl	@#RXR+4, (r11)+		; 00000300: STP, ENP
	movzwl	@#RXR+6, (r11)+		; 00000044
	movl	@#MEM+^x440, (r11)+	; 69D2139C: the CRC
	clrl	@#MEM+^x440

; ------------------------------------------- 2: two transmit entries
	jsb	restart
	movl	#0, r4			; RX0: 128 bytes at 400
	movl	#128, r5
	movl	#^x400, r6
	jsb	rxent
	movl	#0, r4			; TX0: 20 bytes at 240, OWN STP
	movl	#20, r5
	movl	#^x240, r6
	movl	#^x8200, r7
	jsb	txent
	movl	#1, r4			; TX1: 44 bytes at 254, OWN ENP
	movl	#44, r5
	movl	#^x254, r6
	movl	#^x8100, r7
	jsb	txent
	jsb	pdmd
	movl	#RXI, r3
	jsb	await
	movl	r0, (r11)+		; 00003080: TXI, RXI
	movzwl	@#TXR+4, (r11)+		; 00000200: given back, no status
	movzwl	@#TXR+12, (r11)+	; 00000100: ENP, no errors
	movzwl	@#TXR+14, (r11)+	; 0
	movzwl	@#RXR+4, (r11)+		; 00000300: STP, ENP
	movzwl	@#RXR+6, (r11)+		; 00000044: 64 bytes and the CRC
	movl	@#MEM+^x400, (r11)+	; 112B0008: to 08-00-2B-11-22-33
	movl	@#MEM+^x440, (r11)+	; 69D2139C: the CRC

; ------------------------------------------- 3: three receive buffers
	jsb	restart
	movl	#0, r4			; RX0-2: 32 bytes at 400, 420, 440
	movl	#32, r5
	movl	#^x400, r6
	jsb	rxent
	movl	#1, r4
	movl	#^x420, r6
	jsb	rxent
	movl	#2, r4
	movl	#^x440, r6
	jsb	rxent
	jsb	txa
	jsb	pdmd
	movl	#RXI, r3
	jsb	await
	movzwl	@#RXR+4, (r11)+		; 00000200: STP
	movzwl	@#RXR+12, (r11)+	; 0
	movzwl	@#RXR+20, (r11)+	; 00000100: ENP
	movzwl	@#RXR+22, (r11)+	; 00000044
	movl	@#MEM+^x440, (r11)+	; 69D2139C: the CRC, bytes 64-67

; ------------------------------------------- 4: DRDC, one buffer of 32
	jsb	restart
	movl	#^x3001, r1		; DRDC, TPAD, HDPX
	jsb	setmode
	movl	#0, r4
	movl	#32, r5
	movl	#^x400, r6
	jsb	rxent
	jsb	txa
	jsb	pdmd
	movl	#RXI, r3
	jsb	await
	movzwl	@#RXR+4, (r11)+		; 00000300: STP, ENP
	movzwl	@#RXR+6, (r11)+		; 00002020: NCHN, 32 bytes placed
	movl	#^x1001, r1
	jsb	setmode

; ------------------------------------------- 5: the next buffer not owned
	jsb	restart
	movl	#0, r4
	movl	#32, r5
	movl	#^x400, r6
	jsb	rxent
	jsb	txa
	jsb	pdmd
	movl	#RXI, r3
	jsb	await
	movzwl	@#RXR+4, (r11)+		; 00004300: ERRS, STP, ENP
	movzwl	@#RXR+6, (r11)+		; 00008020: BUFL, 32 bytes placed

; ------------------------------------------- 6: errors on transmit
	jsb	restart
	movl	#^x0001, r1		; HDPX: no TPAD
	jsb	setmode
	movl	#0, r4
	movl	#128, r5
	movl	#^x400, r6
	jsb	rxent
	movl	#0, r4			; TX0: owned, no STP
	movl	#64, r5
	movl	#^x200, r6
	movl	#^x8100, r7
	jsb	txent
	movl	#1, r4			; TX1: 20 bytes
	movl	#20, r5
	movl	#^x280, r6
	movl	#^x8300, r7
	jsb	txent
	movl	#2, r4			; TX2: type 99-99
	movl	#64, r5
	movl	#^x2C0, r6
	jsb	txent
	jsb	pdmd
	movl	#TXI, r3
	jsb	await
	movl	r0, (r11)+		; 00001080: TXI
	movl	#2000, r2		; anything else coming?
w6:	sobgtr	r2, w6
	movzwl	@#PCSR0, (r11)+		; 0: nothing received
	movzwl	@#TXR+4, (r11)+		; 00004100: ERRS, ENP
	movzwl	@#TXR+6, (r11)+		; 00008000: BUFL
	movzwl	@#TXR+12, (r11)+	; 00004300: ERRS, STP, ENP
	movzwl	@#TXR+14, (r11)+	; 00008000: BUFL (too short)
	movzwl	@#TXR+20, (r11)+	; 00004300
	movzwl	@#TXR+22, (r11)+	; 00000400: RTRY

; ------------------------------------------- 7: TPAD and LOOP
	jsb	restart
	movl	#^x1005, r1		; TPAD, LOOP, HDPX
	jsb	setmode
	movl	#0, r4
	movl	#128, r5
	movl	#^x400, r6
	jsb	rxent
	movl	#0, r4			; TX0: 20 bytes to itself
	movl	#20, r5
	movl	#^x300, r6
	movl	#^x8300, r7
	jsb	txent
	jsb	pdmd
	movl	#RXI, r3
	jsb	await
	movzwl	@#TXR+4, (r11)+		; 00002300: MTCH, STP, ENP
	movzwl	@#TXR+6, (r11)+		; 0
	movzwl	@#RXR+4, (r11)+		; 00000300
	movzwl	@#RXR+6, (r11)+		; 00000040: 60 bytes and the CRC
	movl	@#MEM+^x400, (r11)+	; 112B0008
	movl	@#MEM+^x404, (r11)+	; 00083322: its own address as the source
	movl	@#MEM+^x410, (r11)+	; 06050403
	movl	@#MEM+^x438, (r11)+	; 0: the padding
	movl	@#MEM+^x43C, (r11)+	; E0B0A0CE: the CRC of the 60 bytes

; ------------------------------------------- 8: HDPX clear
	jsb	restart
	movl	#^x1000, r1		; TPAD
	jsb	setmode
	movl	#0, r4
	movl	#128, r5
	movl	#^x400, r6
	jsb	rxent
	movl	#1, r4
	movl	#^x480, r6
	jsb	rxent
	movl	#0, r4			; TX0: A to everyone
	movl	#64, r5
	movl	#^x340, r6
	movl	#^x8300, r7
	jsb	txent
	jsb	pdmd
	movl	#100000, r2		; both buffers filled
w8:	tstw	@#RXR+12
	bgeq	w81
	sobgtr	r2, w8
	movl	#^xD2, r9
w81:	movzwl	@#TXR+4, (r11)+		; 00002300: MTCH (broadcast)
	movzwl	@#RXR+4, (r11)+		; 00004B00: ERRS, CRC, STP, ENP
	movzwl	@#RXR+6, (r11)+		; 00000044
	movl	@#MEM+^x400, (r11)+	; FFFFFFFF
	movl	@#MEM+^x404, (r11)+	; 0008FFFF
	movl	@#MEM+^x440, (r11)+	; 27E2B77D
	movzwl	@#RXR+12, (r11)+	; 00000300: the station's answer
	movzwl	@#RXR+14, (r11)+	; 00000044
	movl	@#MEM+^x480, (r11)+	; 112B0008
	movl	@#MEM+^x484, (r11)+	; FFFF3322
	movl	@#MEM+^x4C0, (r11)+	; DAC447A5
	movzwl	@#PCSR0, r0
	bicw3	#^xFF, r0, @#PCSR0

; ------------------------------------------- 9: the counters
	movw	#^o12, @#PCB		; read the counters: 32 words at 180
	movw	#^x180, @#PCB+2
	clrw	@#PCB+4
	movw	#32, @#PCB+6
	jsb	getcmd
	movzwl	@#CTR, (r11)+		; 00000020: 32 words
	movzwl	@#CTR+4, (r11)+		; 00000005: packets received
	movzwl	@#CTR+12, (r11)+	; 00000001: the error bitmap: CRC
	movzwl	@#CTR+14, (r11)+	; 00000001: received with errors
	movzwl	@#CTR+16, (r11)+	; 000000F6: data bytes received, 246
	movzwl	@#CTR+26, (r11)+	; 00000003: lost (no buffer, truncated)
	movzwl	@#CTR+28, (r11)+	; 00000012: packets sent
	movzwl	@#CTR+32, (r11)+	; 00000001: multicast packets sent
	movzwl	@#CTR+48, (r11)+	; 00000384: data bytes sent, 900
	movzwl	@#CTR+52, (r11)+	; 00000032: multicast data bytes sent, 50
	movzwl	@#CTR+56, (r11)+	; 00000001: the abort bitmap: RTRY
	movzwl	@#CTR+58, (r11)+	; 00000001: aborted
	movzwl	@#CTR+62, (r11)+	; 0
	movw	#^o13, @#PCB		; read and clear
	jsb	getcmd
	movw	#^o12, @#PCB		; read again
	movw	#4, @#PCB+6
	jsb	getcmd
	movzwl	@#CTR+4, (r11)+		; 0
	movl	r9, (r11)+		; 0: no timeout, no unexpected interrupt
	halt

; STOP, the rings cleared, START
restart:
	movl	#15, r1
	jsb	cmd
	movc5	#0, (r0), #0, #^x60, @#TXR
	movl	#4, r1
	jsb	cmd
	rsb
; the mode (r1)
setmode:
	movw	#^o15, @#PCB
	movw	r1, @#PCB+2
	jsb	getcmd
	rsb
; TX0: A
txa:	movl	#0, r4
	movl	#64, r5
	movl	#^x200, r6
	movl	#^x8300, r7
; a transmit entry (r4): length r5, Unibus address r6, flags r7 (last)
txent:	ashl	#2, r4, r4		; the word index of the entry
	movw	r5, @#TXR[r4]
	movw	r6, @#TXR+2[r4]
	clrw	@#TXR+6[r4]
	movw	r7, @#TXR+4[r4]
	rsb
; a receive entry (r4) owned by the DEUNA: length r5, Unibus address r6
rxent:	ashl	#2, r4, r4
	movw	r5, @#RXR[r4]
	movw	r6, @#RXR+2[r4]
	clrw	@#RXR+6[r4]
	movw	#^x8000, @#RXR+4[r4]
	rsb
pdmd:	movl	#8, r1
	jsb	cmd
	rsb
; wait for a PCSR0 bit (r3); r0 = PCSR0, the bits written back to clear them
await:	movl	#100000, r2
aw1:	movzwl	@#PCSR0, r0
	bitw	r3, r0
	bneq	aw2
	sobgtr	r2, aw1
	movl	#^xD1, r9
aw2:	bicw3	#^xFF, r0, @#PCSR0
	rsb
; GET CMD with the PCB as it is
getcmd:	movl	#2, r1
; a port command (r1): wait for DNI or PCEI, then clear them
cmd:	movw	r1, @#PCSR0
	jsb	dniwait
	bitw	#PCEI, r0
	beql	cmd1
	movl	#^xD3, r9		; a function error
cmd1:	bicw3	#^xFF, r0, @#PCSR0	; written 1: cleared; NOOP
	rsb
dniwait:
	movl	#40000, r2
dni1:	movzwl	@#PCSR0, r0
	bitw	#DNI+PCEI, r0
	bneq	dni2
	sobgtr	r2, dni1
	movl	#^xD0, r9
dni2:	rsb

; the packet: to AA-00-04-00-01-04, the source left to the DEUNA, type 9000
frame:	.byte	^xAA, ^x00, ^x04, ^x00, ^x01, ^x04, ^x00, ^x00, ^x00, ^x00, ^x00, ^x00, ^x90, ^x00, ^x65, ^x6C
	.byte	^x73, ^x7A, ^x81, ^x88, ^x8F, ^x96, ^x9D, ^xA4, ^xAB, ^xB2, ^xB9, ^xC0, ^xC7, ^xCE, ^xD5, ^xDC
	.byte	^xE3, ^xEA, ^xF1, ^xF8, ^xFF, ^x06, ^x0D, ^x14, ^x1B, ^x22, ^x29, ^x30, ^x37, ^x3E, ^x45, ^x4C
	.byte	^x53, ^x5A, ^x61, ^x68, ^x6F, ^x76, ^x7D, ^x84, ^x8B, ^x92, ^x99, ^xA0, ^xA7, ^xAE, ^xB5, ^xBC
; 20 bytes to 08-00-2B-11-22-33 (the DEUNA itself)
frame7:	.byte	^x08, ^x00, ^x2B, ^x11, ^x22, ^x33, ^x00, ^x00, ^x00, ^x00, ^x00, ^x00, ^x90, ^x00, ^x01, ^x02
	.byte	^x03, ^x04, ^x05, ^x06

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	movl	r9, (r11)+
	halt
