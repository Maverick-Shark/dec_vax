; t96_sbiflt - SBI faults forced by SBIA 0's maintenance register, as DEC's
; EDKAX (test 16) and EDCLA force them, mapping off (EK-DB86X-TD-002 3.14.10,
; 3.14.12, tables 3-19, 3-25, 3-27; DW780 TD 2.2.6.5, 2.9, 2.9.1; RH780 TD
; 3.6.1, 4.2.10). A nexus that detects a fault sets its fault bit and
; asserts SBI FAULT; the SBIA's fault latch (FS<19>) holds FAULT until
; software writes 1 to it, every nexus keeps its fault bits meanwhile and
; clears them when FAULT goes; with FS<18> the latch interrupts at IPL 1C
; through SCB 5C.
;
;   - MAINT<31> (P0) and <11> (P1) reversed: the CPU's read of the DW780's
;     CNFGR is taken by no one (SBI timeout, a machine check); the DW780,
;     the RH780 and the SBIA see a parity fault (FS 844F0000, 848F0000);
;   - MAINT<30>: a read is not affected (its tag is 011 anyway); a write's
;     data has tag 111: the DW780 detects a write sequence fault and writes
;     nothing, the SBIA times out;
;   - MAINT<29>: read data with the maintenance ID: unexpected read data in
;     the DW780 (ID 3), the RH780 (ID 8), the SBIA (ID 10000);
;   - MAINT<28>: a CPU read's data meets the maintenance ID: multiple
;     transmitter fault in the DW780 and the SBIA, read data timeout
;     (SBIER<11:10> = 10);
;   - MAINT<08>: read data timeout at once, no fault;
;   - a word and a byte written to the DW780's CNFGR: error confirmation
;     (its registers "can only be written as longwords");
;   - an interrupt summary read with reversed parity: no nexus takes it,
;     the vector has TR 0 (140 for IPL 15), every nexus sees the parity
;     fault; with MAINT<01> (the SBIA answers it itself, with bad parity
;     too) it is sent until the SBI timeout;
;   - loopback (DCR<2>): megabyte 180 mapped to the SBIA reaches memory at
;     megabyte 0 through the SBIA's own DMA side; without it, a timeout.
;
; The machine check handler logs MSTAT2, MEAR and the frame's PC minus the
; failing instruction (0), clears EHSR and continues at R8. The SBI fault
; handler logs its vector, its IPL and FS, and writes FS back (FS<19> set:
; the latch is cleared).
;@ noref
;@ rtl=18000:00180004,18004:20006000,18008:00000000,1800C:844F0000,18010:80010028,18014:80000020
;@ rtl=18018:00001000,1801C:1C800000,18020:0000005C,18024:0000001C,18028:844F0000,1802C:00040000
;@ rtl=18030:00010028,18034:00000020,18038:00180004,1803C:20006000,18040:00000000,18044:848F0000
;@ rtl=18048:80010028,1804C:80000020,18050:0000005C,18054:0000001C,18058:848F0000,1805C:00040000
;@ rtl=18060:00010028,18064:00010028,18068:00040000,1806C:00180004,18070:20006004,18074:00000000
;@ rtl=18078:040F0000,1807C:40010028,18080:00000020,18084:00000000,18088:00001000,1808C:DC800000
;@ rtl=18090:0000005C,18094:0000001C,18098:040F0000,1809C:00040000,180A0:00010028,180A4:00000040
;@ rtl=180A8:040F0000,180AC:20010028,180B0:00000020,180B4:0000005C,180B8:0000001C,180BC:040F0000
;@ rtl=180C0:00010028,180C4:040F0000,180C8:00010028,180CC:20000020,180D0:0000005C,180D4:0000001C
;@ rtl=180D8:040F0000,180DC:00000020,180E0:240F0000,180E4:00010028,180E8:00000020,180EC:0000005C
;@ rtl=180F0:0000001C,180F4:240F0000,180F8:00040000,180FC:00180004,18100:20006000,18104:00000000
;@ rtl=18108:0C0F0000,1810C:0C010028,18110:00000020,18114:00001800,18118:0000005C,1811C:0000001C
;@ rtl=18120:0C0F0000,18124:00010028,18128:00180004,1812C:20006000,18130:00000000,18134:00040000
;@ rtl=18138:00001800,1813C:00180004,18140:20006000,18144:00000000,18148:00000100,1814C:00180004
;@ rtl=18150:20006000,18154:00000000,18158:00000100,1815C:00010028,18160:00000140,18164:844F0000
;@ rtl=18168:80010028,1816C:0000005C,18170:0000001C,18174:844F0000,18178:00180004,1817C:20080094
;@ rtl=18180:00000000,18184:844F0000,18188:00001000,1818C:0000005C,18190:0000001C,18194:844F0000
;@ rtl=18198:00040000,1819C:CAFE1234,181A0:CAFE1234,181A4:5A5AA5A5,181A8:00180004,181AC:18080010
;@ rtl=181B0:00000000,181B4:00001000,181B8:00040000,181BC:00000000
;@ clocks=4000000
LOG	= ^x18000
SCBB	= ^x11
IPL	= ^x12
PAMACC	= ^x40
EHSR	= ^x4A
SBIA	= ^x20080000
ERRSUM	= SBIA+^x08
DCR	= SBIA+^x0C
SBIER	= SBIA+^x34
FS	= SBIA+^x3C
MAINT	= SBIA+^x44
UBA	= ^x20006000		; DW780, TR 3: CNFGR, CR at +4
MBA	= ^x20010000		; RH780, TR 8: CSR

	.org	^x1000
start:	movl	#^xE000, sp		; interrupt stack (PSL<IS> is set)
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	movab	mchk_h+1, @#^x04	; machine check: interrupt stack
	movab	flt_h+1, @#^x5C		; SBI fault, IPL 1C
	mtpr	#0, #SCBB
	movl	#LOG, r11
	clrl	r9
	movl	#^x00040000, @#FS	; fault interrupt enable

; ---------------------------------------------- P0 reversed (MAINT<31>)
	movl	#^x80000000, @#MAINT
	movab	f01, r7
	movab	n01, r8
	tstl	r8
f01:	movl	@#UBA, r0		; nobody takes it: SBI timeout
	movl	#^x600D, (r11)+
n01:	clrl	@#MAINT
	movl	@#FS, (r11)+		; 844F0000: parity, transmitter, P0;
					; latch, enable, FAULT, silo lock
	movl	@#UBA, (r11)+		; 80010028: parity fault
	movl	@#MBA, (r11)+		; 80000020: parity fault
	movl	@#SBIER, (r11)+		; 00001000: CP timeout, no response
	movl	@#ERRSUM, (r11)+	; 1C800000
	mtpr	#^x1B, #IPL		; SCB 5C at IPL 1C
	mtpr	#^x1F, #IPL
	movl	@#FS, (r11)+		; 00040000: FAULT gone
	movl	@#UBA, (r11)+		; 00010028: the bits with it
	movl	@#MBA, (r11)+		; 00000020
	bsbw	clr_err

; ---------------------------------------------- P1 reversed (MAINT<11>)
	movl	#^x00000800, @#MAINT
	movab	f02, r7
	movab	n02, r8
	tstl	r8
f02:	movl	@#UBA, r0
	movl	#^x600D, (r11)+
n02:	clrl	@#MAINT
	movl	@#FS, (r11)+		; 848F0000: P1 this time
	movl	@#UBA, (r11)+		; 80010028
	movl	@#MBA, (r11)+		; 80000020
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#FS, (r11)+		; 00040000
	movl	@#UBA, (r11)+		; 00010028
	bsbw	clr_err

; --------------------------------- write sequence fault (MAINT<30>)
	movl	#^x40000000, @#MAINT
	movl	@#UBA, (r11)+		; a read: 00010028
	movl	@#FS, (r11)+		; no fault: 00040000
	movab	f03, r7
	movab	n03, r8
	tstl	r8
f03:	movl	#^x40, @#UBA+4		; CR: the data's tag is 111: timeout
	movl	#^x600D, (r11)+
n03:	clrl	@#MAINT
	movl	@#FS, (r11)+		; 040F0000: the SBIA was transmitting
	movl	@#UBA, (r11)+		; 40010028: write sequence fault
	movl	@#MBA, (r11)+		; 00000020
	movl	@#UBA+4, (r11)+		; CR not written: 0
	movl	@#SBIER, (r11)+		; 00001000
	movl	@#ERRSUM, (r11)+	; DC800000: a write
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#FS, (r11)+		; 00040000
	movl	@#UBA, (r11)+		; 00010028
	movl	#^x40, @#UBA+4		; now it is written
	movl	@#UBA+4, (r11)+		; 00000040
	clrl	@#UBA+4
	bsbw	clr_err

; ------------------------- unexpected read data (MAINT<29>): ID 3, 8, 16
	movl	#^x21800000, @#MAINT	; ID 3: the DW780
	clrl	@#MAINT
	movl	@#FS, (r11)+		; 040F0000
	movl	@#UBA, (r11)+		; 20010028
	movl	@#MBA, (r11)+		; 00000020
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#UBA, (r11)+		; 00010028
	movl	#^x24000000, @#MAINT	; ID 8: the RH780
	clrl	@#MAINT
	movl	@#FS, (r11)+		; 040F0000
	movl	@#UBA, (r11)+		; 00010028
	movl	@#MBA, (r11)+		; 20000020
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#MBA, (r11)+		; 00000020
	movl	#^x28000000, @#MAINT	; ID 10000: the SBIA itself
	clrl	@#MAINT
	movl	@#FS, (r11)+		; 240F0000
	movl	@#UBA, (r11)+		; 00010028
	movl	@#MBA, (r11)+		; 00000020
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#FS, (r11)+		; 00040000

; ---------------------------- multiple transmitter (MAINT<28>), ID 3
	movl	#^x11800000, @#MAINT
	movab	f04, r7
	movab	n04, r8
	tstl	r8
f04:	movl	@#UBA, r0		; the read data never arrives
	movl	#^x600D, (r11)+
n04:	clrl	@#MAINT
	movl	@#FS, (r11)+		; 0C0F0000: multiple transmitter here too
	movl	@#UBA, (r11)+		; 0C010028: and it was transmitting
	movl	@#MBA, (r11)+		; 00000020
	movl	@#SBIER, (r11)+		; 00001800: waiting for read data
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#UBA, (r11)+		; 00010028
	bsbw	clr_err

; ------------------------------------- forced read data timeout (MAINT<08>)
	movl	#^x00000100, @#MAINT
	movab	f05, r7
	movab	n05, r8
	tstl	r8
f05:	movl	@#UBA, r0
	movl	#^x600D, (r11)+
n05:	clrl	@#MAINT
	movl	@#FS, (r11)+		; no fault: 00040000
	movl	@#SBIER, (r11)+		; 00001800
	bsbw	clr_err

; ------------------------- the DW780's registers: longword writes only
	movab	f06, r7
	movab	n06, r8
	tstl	r8
f06:	movw	#0, @#UBA		; error confirmation
	movl	#^x600D, (r11)+
n06:	movl	@#SBIER, (r11)+		; 00000100
	bsbw	clr_err
	movab	f07, r7
	movab	n07, r8
	tstl	r8
f07:	movb	#0, @#UBA
	movl	#^x600D, (r11)+
n07:	movl	@#SBIER, (r11)+		; 00000100
	bsbw	clr_err
	clrl	@#UBA			; a longword is taken
	movl	@#UBA, (r11)+		; 00010028

; ----------------- an interrupt summary read with reversed parity (P0)
	movl	#^x80000000, @#MAINT
	movl	@#SBIA+^x94, (r11)+	; IPL 15, nobody answers: 140
	clrl	@#MAINT
	movl	@#FS, (r11)+		; 844F0000
	movl	@#UBA, (r11)+		; 80010028: the bad parity seen
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
; ... and answered by the SBIA itself (MAINT<01>): bad parity, timeout
	movl	#^x80000002, @#MAINT
	movab	f08, r7
	movab	n08, r8
	tstl	r8
f08:	movl	@#SBIA+^x94, r0
	movl	#^x600D, (r11)+
n08:	clrl	@#MAINT
	movl	@#FS, (r11)+		; 844F0000
	movl	@#SBIER, (r11)+		; 00001000
	mtpr	#^x1B, #IPL		; SCB 5C
	mtpr	#^x1F, #IPL
	movl	@#FS, (r11)+		; 00040000
	bsbw	clr_err

; ------------------------------------------------- loopback (DCR<2>)
; megabyte 180 to SBIA 0: with DCR<2> its SBI address goes out with
; <26:25> inverted, megabyte 0, which the SBIA's receiver takes (below the
; memory separator) and the MBox writes to memory
	mtpr	#^x18000018, #PAMACC
	movl	#4, @#DCR
	movl	#^xCAFE1234, @#^x18080010
	movl	@#^x00080010, (r11)+	; CAFE1234
	movl	#^x5A5AA5A5, @#^x00080014
	movl	@#^x18080010, (r11)+	; CAFE1234
	movl	@#^x18080014, (r11)+	; 5A5AA5A5
	clrl	@#DCR
	movab	f09, r7
	movab	n09, r8
	tstl	r8
f09:	movl	@#^x18080010, r0	; without it: beyond the separator
	movl	#^x600D, (r11)+
n09:	mtpr	#^x1800001F, #PAMACC
	movl	@#SBIER, (r11)+		; 00001000
	bsbw	clr_err
	movl	@#FS, (r11)+		; 00040000
	clrl	@#FS
	movl	r9, (r11)+		; nothing unexpected
	halt

clr_err:
	movl	#^x1000, @#SBIER
	movl	#^x00800000, @#ERRSUM
	rsb

; machine check: MSTAT2, MEAR, PC - instruction; clear EHSR; continue at R8
	.align	4
mchk_h:	movl	(sp)+, r3		; byte count
	movl	56(sp), (r11)+		; MSTAT2
	movl	72(sp), (r11)+		; MEAR
	addl2	r3, sp			; pop the frame
	subl3	r7, (sp), (r11)+	; PC - instruction
	mtpr	#0, #EHSR
	movl	r8, (sp)
	rei

; SBI fault: vector, IPL, FS; FS written back clears the latch
	.align	4
flt_h:	movl	#^x5C, (r11)+
	movpsl	r2
	extzv	#16, #5, r2, (r11)+
	movl	@#FS, r2
	movl	r2, (r11)+
	movl	r2, @#FS
	rei

	.align	4
unexp:	movl	#^xBAD, r9
	halt
