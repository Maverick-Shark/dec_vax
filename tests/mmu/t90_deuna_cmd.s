; t90_deuna_cmd - the DEUNA's port commands and port control block functions,
; after the DEUNA User's Guide (EK-DEUNA-UG-001, chapter 4: "UG"), polled:
;
;   - the power-up self-test ends in the ready state with DNI (UG table 4-8;
;     1 ms on the bench instead of seven seconds);
;   - NO-OP and the reserved codes 6 and 7 set nothing, not even DNI; the
;     reserved codes 9-14 set DNI (UG table 4-6); STOP in the ready state
;     does nothing (DNI);
;   - the INTE interlock: a write that changes INTE leaves the port command
;     field as it was and runs no command (UG 4.3.1, example 4-1);
;   - the functions' checks (UG tables 4-15 to 4-28): a receive ring of one
;     entry, MBZ bits in the ring format and the mode, a multicast list with
;     a physical address in it (the old list stays), a multicast read of 0
;     or 11 addresses, a counter length that is odd, a system ID list of 27
;     words; each a function error (PCEI);
;   - the port status: CURMLT, MAXMLT 10, MAXCTR 32; a multicast read of
;     one address returns only the first; the load server address
;     (AB-00-00-01-00-00 at first) written and read; the system ID
;     parameters' defaults (UG table 4-27); six counter words, the first
;     the number written;
;   - a port command that meets a Unibus timeout (its port control block on
;     an invalid map register): PCEI and PCSR1<07> (PCTO), which the next
;     command clears;
;   - SELF-TEST: the reset state, then ready with DNI, the physical address
;     and the multicast list back to their defaults; RSET keeps PCSR2;
;   - dump internal memory: one word, that of the board's switches (21040),
;     zero; more than one a function error.
;
; The reference simulator's DEUNA differs in these (noref).
;@ noref
;@ rtl=18000:00000880,18004:00000002,18008:00000000,1800C:00000006,18010:00000007
;@ rtl=18014:00000889,18018:0000088E,1801C:0000088F,18020:00000002,18024:00000040
;@ rtl=18028:000008C1,1802C:00000041,18030:00000001,18034:00000000,18038:00000881
;@ rtl=1803C:00004082,18040:00004082,18044:00000882,18048:00004082,1804C:00000882
;@ rtl=18050:00000882,18054:00001001,18058:00000882,1805C:00004082,18060:00000882
;@ rtl=18064:00000000,18068:0000020A,1806C:00000020,18070:00000882,18074:000000AB
;@ rtl=18078:00000300,1807C:00000000,18080:0000FFFF,18084:00004082,18088:00004082
;@ rtl=1808C:00000882,18090:000000AB,18094:00000100,18098:00000000,1809C:00000882
;@ rtl=180A0:00000882,180A4:00005501,180A8:00007733,180AC:00009955,180B0:00000882
;@ rtl=180B4:00000260,180B8:0000001C,180BC:00000007,180C0:00000303,180C4:00000502
;@ rtl=180C8:00000700,180CC:00000600,180D0:00000008,180D4:0000002B,180D8:0000014E
;@ rtl=180DC:00000064,180E0:00000101,180E4:00004082,180E8:00000882,180EC:00000006
;@ rtl=180F0:00000000,180F4:0000FFFF,180F8:00004082,180FC:00004082,18100:00000082
;@ rtl=18104:00000881,18108:00000002,1810C:00000882,18110:00000000,18114:00000883
;@ rtl=18118:00000002,1811C:00000882,18120:00000008,18124:0000002B,18128:0000014E
;@ rtl=1812C:00000882,18130:0000000A,18134:00000880,18138:00001234,1813C:00000881
;@ rtl=18140:00000882,18144:FFFF0000,18148:00004082,1814C:00004082,18150:00000000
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
UDB	= MEM+^x10		; 010: a Unibus data block
UDB2	= MEM+^x40		; 040: another
DNI	= ^x0800
PCEI	= ^x4000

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

; ------------------------------------------- the power-up self-test
	jsb	dniwait
	movl	r0, (r11)+		; 00000880: DNI
	movzwl	@#PCSR1, (r11)+		; 00000002: ready
	bicw3	#^xFF, r0, @#PCSR0

; ------------------------------------------- port command codes
	clrw	@#PCSR0			; NO-OP: no DNI
	jsb	pause
	movzwl	@#PCSR0, (r11)+		; 0
	movw	#6, @#PCSR0		; reserved: no DNI either
	jsb	pause
	movzwl	@#PCSR0, (r11)+		; 00000006
	movw	#7, @#PCSR0
	jsb	pause
	movzwl	@#PCSR0, (r11)+		; 00000007
	movl	#9, r1			; reserved: DNI
	jsb	cmd			; 00000889
	movl	#14, r1
	jsb	cmd			; 0000088E
	movl	#15, r1			; STOP in the ready state: nothing
	jsb	cmd			; 0000088F
	movzwl	@#PCSR1, (r11)+		; 00000002

; ------------------------------------------- the INTE interlock
	movw	#^x42, @#PCSR0		; INTE changes: no GET CMD
	jsb	pause
	movzwl	@#PCSR0, (r11)+		; 00000040: INTE, the command field as it was
	movw	#^x41, @#PCSR0		; INTE as it is: GET PCBB
	jsb	dniwait
	movl	r0, (r11)+		; 000008C1
	movb	#^x08, @#PCSR0+1	; DNI cleared (the high byte)
	movzwl	@#PCSR0, (r11)+		; 00000041
	clrw	@#PCSR0			; INTE changes: the field stays 1
	movzwl	@#PCSR0, (r11)+		; 00000001
	clrw	@#PCSR0			; INTE as it is: NO-OP
	movzwl	@#PCSR0, (r11)+		; 0

; ------------------------------------------- the functions' checks
	clrw	@#PCSR2			; the PCB at Unibus 0
	clrw	@#PCSR3
	movl	#1, r1			; GET PCBB
	jsb	cmd			; 00000881
	movw	#^x100, @#UDB		; the transmit ring at 100, 4 words, 4
	movw	#^x400, @#UDB+2
	movw	#4, @#UDB+4
	movw	#^x140, @#UDB+6		; the receive ring at 140, 4 words, 1
	movw	#^x400, @#UDB+8
	movw	#1, @#UDB+10
	movw	#^o11, @#PCB		; write ring format
	movw	#^x10, @#PCB+2
	clrw	@#PCB+4
	jsb	getcmd			; 00004082: RRLEN 1
	clrw	@#UDB+10		; RRLEN 0 is allowed
	movw	#^x404, @#UDB+2		; MBZ <07:02> of TELEN's word
	jsb	getcmd			; 00004082
	movw	#^x400, @#UDB+2
	jsb	getcmd			; 00000882
	movw	#^o15, @#PCB		; write mode: MBZ <01>
	movw	#^x1003, @#PCB+2
	jsb	getcmd			; 00004082
	movw	#^x1001, @#PCB+2	; TPAD, HDPX
	jsb	getcmd			; 00000882
	movw	#^o14, @#PCB		; read mode
	clrw	@#PCB+2
	jsb	getcmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 00001001
	movw	#^x00AB, @#UDB2		; AB-00-00-03-00-00
	movw	#^x0300, @#UDB2+2
	clrw	@#UDB2+4
	movw	#^x0009, @#UDB2+6	; 09-00-2B-00-00-0F
	movw	#^x002B, @#UDB2+8
	movw	#^x0F00, @#UDB2+10
	movw	#7, @#PCB		; write the multicast list: two
	movw	#^x40, @#PCB+2
	movw	#^x200, @#PCB+4
	jsb	getcmd			; 00000882
	movw	#^x0008, @#UDB2+6	; the second one not multicast
	jsb	getcmd			; 00004082: refused, the list as it was
	movw	#^o16, @#PCB		; read the port status
	jsb	getcmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 0: no errors
	movzwl	@#PCB+4, (r11)+		; 0000020A: CURMLT 2, MAXMLT 10
	movzwl	@#PCB+6, (r11)+		; 00000020: MAXCTR 32
	movl	#-1, @#UDB2		; read the list, one address
	movl	#-1, @#UDB2+4
	movw	#6, @#PCB
	movw	#^x40, @#PCB+2
	movw	#^x100, @#PCB+4
	jsb	getcmd			; 00000882
	movzwl	@#UDB2, (r11)+		; 000000AB
	movzwl	@#UDB2+2, (r11)+	; 00000300
	movzwl	@#UDB2+4, (r11)+	; 0
	movzwl	@#UDB2+6, (r11)+	; 0000FFFF: only one written
	clrw	@#PCB+4			; none: refused
	jsb	getcmd			; 00004082
	movw	#^xB00, @#PCB+4		; eleven: refused
	jsb	getcmd			; 00004082
	movw	#^o24, @#PCB		; read the load server address
	jsb	getcmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 000000AB
	movzwl	@#PCB+4, (r11)+		; 00000100
	movzwl	@#PCB+6, (r11)+		; 0: AB-00-00-01-00-00
	movw	#^o25, @#PCB		; write it
	movw	#^x5501, @#PCB+2
	movw	#^x7733, @#PCB+4
	movw	#^x9955, @#PCB+6
	jsb	getcmd			; 00000882
	clrq	@#PCB+2
	movw	#^o24, @#PCB		; read it back
	jsb	getcmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 00005501
	movzwl	@#PCB+4, (r11)+		; 00007733
	movzwl	@#PCB+6, (r11)+		; 00009955
	movw	#^o22, @#PCB		; read the system ID parameters: 28 words
	movw	#^x40, @#PCB+2
	clrw	@#PCB+4
	movw	#28, @#PCB+6
	jsb	getcmd			; 00000882
	movzwl	@#UDB2+22, (r11)+	; 00000260: TYPE
	movzwl	@#UDB2+24, (r11)+	; 0000001C: CCOUNT 28
	movzwl	@#UDB2+26, (r11)+	; 00000007: CODE
	movzwl	@#UDB2+32, (r11)+	; 00000303: MVVER, MVLEN
	movzwl	@#UDB2+38, (r11)+	; 00000502: FVAL1, FLEN
	movzwl	@#UDB2+40, (r11)+	; 00000700: HATYPE, FVAL2
	movzwl	@#UDB2+42, (r11)+	; 00000600: HALEN
	movzwl	@#UDB2+44, (r11)+	; 00000008: the default physical address
	movzwl	@#UDB2+46, (r11)+	; 0000002B
	movzwl	@#UDB2+48, (r11)+	; 0000014E
	movzwl	@#UDB2+50, (r11)+	; 00000064: DTYPE
	movzwl	@#UDB2+52, (r11)+	; 00000101: DVALUE, DLEN
	movw	#27, @#PCB+6		; 27 words: refused
	jsb	getcmd			; 00004082
	movl	#-1, @#UDB2+12		; the counters: six words
	movw	#^o12, @#PCB
	movw	#6, @#PCB+6
	jsb	getcmd			; 00000882
	movzwl	@#UDB2, (r11)+		; 00000006: the words written
	movzwl	@#UDB2+4, (r11)+	; 0: no packets received
	movzwl	@#UDB2+12, (r11)+	; 0000FFFF: the seventh not written
	movw	#5, @#PCB+6		; an odd length: refused
	jsb	getcmd			; 00004082

; ------------------------------------------- a Unibus timeout: PCTO
	movw	#^x8000, @#PCSR2	; the PCB at Unibus 8000: map 64, invalid
	movl	#1, r1			; GET PCBB
	jsb	cmd			; (00000881, not logged)
	subl2	#4, r11
	movw	#2, r1			; GET CMD
	jsb	cmd			; 00004082
	movzwl	@#PCSR1, (r11)+		; 00000082: PCTO
	clrw	@#PCSR2
	movl	#1, r1			; GET PCBB again: PCTO cleared
	jsb	cmd			; 00000881
	movzwl	@#PCSR1, (r11)+		; 00000002

; ------------------------------------------- SELF-TEST, RSET
	movw	#5, @#PCB		; write the physical address 08-00-2B-11-22-33
	movw	#^x0008, @#PCB+2
	movw	#^x112B, @#PCB+4
	movw	#^x3322, @#PCB+6
	jsb	getcmd			; 00000882
	movw	#3, @#PCSR0		; SELF-TEST
	movzwl	@#PCSR1, (r11)+		; 0: the reset state
	jsb	dniwait
	movl	r0, (r11)+		; 00000883
	bicw3	#^xFF, r0, @#PCSR0
	movzwl	@#PCSR1, (r11)+		; 00000002
	movw	#4, @#PCB		; read the physical address
	jsb	getcmd			; 00000882
	movzwl	@#PCB+2, (r11)+		; 00000008: the default one again
	movzwl	@#PCB+4, (r11)+		; 0000002B
	movzwl	@#PCB+6, (r11)+		; 0000014E
	movw	#^o16, @#PCB		; the multicast list emptied
	jsb	getcmd			; 00000882
	movzwl	@#PCB+4, (r11)+		; 0000000A: CURMLT 0
	movw	#^x1234, @#PCSR2
	movw	#^x20, @#PCSR0		; RSET
	jsb	dniwait
	movl	r0, (r11)+		; 00000880
	movzwl	@#PCSR2, (r11)+		; 00001234: kept

; ------------------------------------------- dump internal memory
	clrw	@#PCSR2
	movl	#1, r1			; GET PCBB
	jsb	cmd			; 00000881
	movw	#^o20, @#PCB
	movw	#^x10, @#PCB+2
	clrw	@#PCB+4
	movw	#2, @#UDB		; a word ...
	movw	#^x40, @#UDB+2		; ... to Unibus 40 ...
	clrw	@#UDB+4
	movw	#^o21040, @#UDB+6	; ... from where the T-11 has the switches
	movl	#-1, @#UDB2
	jsb	getcmd			; 00000882
	movl	@#UDB2, (r11)+		; FFFF0000: none set
	movw	#^o40000, @#UDB+6	; its ROM: not here
	movw	#^x400, @#UDB
	jsb	getcmd			; 00004082
	movw	#^o21040, @#UDB+6
	movw	#3, @#UDB		; an odd length
	jsb	getcmd			; 00004082
	movl	r9, (r11)+		; 0: no timeout, no unexpected interrupt
	halt

; GET CMD with the PCB as it is
getcmd:	movl	#2, r1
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
; some 100 us
pause:	movl	#500, r2
pause1:	sobgtr	r2, pause1
	rsb

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	movl	r9, (r11)+
	halt
