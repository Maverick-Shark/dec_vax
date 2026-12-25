; t108_uda50 - the UDA50 on the DW780's Unibus (rtl/mister/vax_uda.v: IP at
; 772150, SA at 772152, BR5, the vector from the host), after the UNIBUS
; port's description (AA-L621A-TK) and MSCP, with two generated disks, an
; RA81 as unit 0 and an RA80 that is read only as unit 1, the way VMS's
; PUDRIVER works with it: rings of four, an interrupt for each response,
; buffered data paths that the UDA50 asks the host to purge (channel n is
; data path n), a byte offset data path for an odd buffer:
;
;   - the initialization in four steps with their interrupts, the purge/poll
;     test, the communications area zeroed;
;   - SET CONTROLLER CHARACTERISTICS; GET UNIT STATUS for the next unit from
;     0, 1 and 2; ONLINE, twice;
;   - READ of three blocks by data path 1, the data checked; WRITE of 1026
;     bytes from an odd address by data path 2, READ by the direct data path
;     (the last block's end is zeros), COMPARE HOST DATA, equal and not;
;   - WRITE to the read only unit; the replacement control table's first
;     block; a buffer that runs into a map register that is not valid: 512
;     bytes and the host buffer access error, nonexistent memory; odd byte
;     count, odd address, a block that there is not; AVAILABLE, and a READ
;     then;
;   - the adapter's Unibus initialization: step 1 again.
;
; The reference simulator's controller does not ask for purges, answers
; other sizes and has no such images (noref).
;@ noref
;@ rtl=18000:00000900,18004:00000000,18008:00001092,1800C:0000209B,18010:00004065
;@ rtl=18014:FFFFFFFF,18018:00000000,1801C:00000000,18020:00000000,18024:FFFFFFFF
;@ rtl=18028:00000000,1802C:0105003C,18030:01060000,18034:00000004,18038:00000000
;@ rtl=1803C:25641051,18040:000E0033,18044:00000004,18048:00000001,1804C:20000001
;@ rtl=18050:25641050,18054:00000000,18058:00000000,1805C:000D98C0,18060:0000558C
;@ rtl=18064:00000100,18068:00000000,1806C:00000000,18070:00000600,18074:00000001
;@ rtl=18078:00000000,1807C:00000000,18080:00000402,18084:00000002,18088:00000000
;@ rtl=1808C:00000002,18090:00000000,18094:00000000,18098:00000000,1809C:00000007
;@ rtl=180A0:00000309,180A4:00002006,180A8:00000000,180AC:0000558C,180B0:00000069
;@ rtl=180B4:00000200,180B8:00000000,180BC:00000010,180C0:00000049,180C4:00000029
;@ rtl=180C8:00001C01,180CC:00000000,180D0:00000004,180D4:00000004,180D8:0000001B
;@ rtl=180DC:00000900,180E0:00000000
;@ dua0=pattern dua1=pattern:237212:ro
;@ board=skip
;@ clocks=6000000
LOG	= ^x18000
SCBB	= ^x11
IPL	= ^x12
UBA	= ^x20006000
UACR	= UBA+^x04
UASR	= UBA+^x08
BRRVR	= UBA+^x30
DPR	= UBA+^x40
MAP	= UBA+^x800
IP	= ^x2013F468		; Unibus 772150
SA	= IP+2
MEM	= ^x20000		; Unibus 0
COMM	= MEM+^x100		; the rings: 4 responses, then 4 commands
RSP	= MEM+^x200		; the response packets' text, 128 bytes apart
CMD	= MEM+^x400		; the commands'
BUF1	= ^x24000		; Unibus 2000-3FFF, data path 1
BUF2	= ^x28000		; Unibus 4000-5FFF, data path 2, byte offset
BUF0	= ^x2C000		; Unibus 6000-7FFF, the direct data path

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
	clrl	fp			; interrupts
	movl	#-1, r7			; purges: not yet
	clrl	r8			; the ring slot, of both rings
	movl	#15, r0			; map registers 0-F: MEM
m0:	addl3	#^x80000100, r0, @#MAP[r0]
	sobgeq	r0, m0
	movl	#15, r0			; 10-1F: BUF1, data path 1
m1:	addl3	#^x80200120, r0, @#MAP+^x40[r0]
	sobgeq	r0, m1
	movl	#15, r0			; 20-2F: BUF2, data path 2, byte offset
m2:	addl3	#^x82400140, r0, @#MAP+^x80[r0]
	sobgeq	r0, m2
	movl	#15, r0			; 30-3F: BUF0
m3:	addl3	#^x80000160, r0, @#MAP+^xC0[r0]
	sobgeq	r0, m3
	clrl	@#MAP+^x100		; 40: not valid
	movc5	#0, (r0), #^xFF, #^x80, @#COMM-^x40
	movl	#^x60, @#UACR		; IFS, BRIE
	mtpr	#^x14, #IPL

; ------------------------------------------- the initialization
	movw	#0, @#IP
	movl	#^x800, r1
	jsb	sawait
	movl	r0, (r11)+		; 00000900: step 1, extended diagnostics
	movl	fp, (r11)+		; 0: no interrupt yet
	movw	#^x929B, @#SA		; 4 and 4 slots, interrupts, vector 154
	movl	#1, r1
	jsb	iwait
	movzwl	@#SA, (r11)+		; 00001092: step 2, the answer's high byte
	movw	#^x101, @#SA		; the rings at Unibus 100; purges
	movl	#2, r1
	jsb	iwait
	movzwl	@#SA, (r11)+		; 0000209B: step 3, its low byte
	movw	#^x8000, @#SA		; the purge/poll test
	movl	#1000, r0
pp1:	tstw	@#SA			; SA goes to zero
	beql	pp2
	sobgtr	r0, pp1
	movl	#^xC1, r9
pp2:	clrw	@#SA			; a purge is done
	movl	#200, r0
pp3:	sobgtr	r0, pp3
	tstw	@#IP			; a poll
	movl	#3, r1
	jsb	iwait
	movzwl	@#SA, (r11)+		; 00004065: step 4, model 6, microcode 5
	movl	@#COMM-12, (r11)+	; FFFFFFFF: before the area
	movl	@#COMM-8, (r11)+	; 0
	movl	@#COMM-4, (r11)+	; 0
	movl	@#COMM+28, (r11)+	; 0: its end
	movl	@#COMM+32, (r11)+	; FFFFFFFF: after it
	clrl	r1			; the response packets, given to it
	movab	@#RSP, r2
rs1:	movw	#60, -4(r2)
	clrw	-2(r2)
	subl3	#MEM, r2, r0
	bisl3	#^xC0000000, r0, @#COMM[r1]
	addl2	#128, r2
	aoblss	#4, r1, rs1
	clrl	r7
	movw	#1, @#SA		; GO

; ------------------------------------------- the controller and the units
	movb	#4, r0			; SET CONTROLLER CHARACTERISTICS
	clrl	r1
	jsb	newcmd
	jsb	go
	movl	r0, (r11)+		; 0
	movl	16(r6), (r11)+		; 0105003C: 60 s, versions 5 and 1
	movl	24(r6), (r11)+		; 01060000: class 1, model 6
	movb	#3, r0			; GET UNIT STATUS, next unit
	clrl	r1
	jsb	newcmd
	incw	10(r6)
	jsb	go
	movl	r0, (r11)+		; 00000004: available
	movl	4(r6), (r11)+		; 0: unit 0
	movl	28(r6), (r11)+		; 25641051: DU, RA81
	movl	36(r6), (r11)+		; 000E0033: 51 blocks, 14 tracks
	movb	#3, r0
	movl	#1, r1
	jsb	newcmd
	incw	10(r6)
	jsb	go
	movl	r0, (r11)+		; 00000004
	movl	4(r6), (r11)+		; 00000001: unit 1
	movl	12(r6), (r11)+		; 20000001: write protected
	movl	28(r6), (r11)+		; 25641050: DU, RA80
	movb	#3, r0
	movl	#2, r1
	jsb	newcmd
	incw	10(r6)
	jsb	go
	movl	4(r6), (r11)+		; 0: no more, the first one again
	movb	#9, r0			; ONLINE
	clrl	r1
	jsb	newcmd
	jsb	go
	movl	r0, (r11)+		; 0
	movl	36(r6), (r11)+		; 000D98C0: 891072 blocks
	movl	40(r6), (r11)+		; 0000558C: the volume's number
	movb	#9, r0
	clrl	r1
	jsb	newcmd
	jsb	go
	movl	r0, (r11)+		; 00000100: already on line
	movb	#9, r0
	movl	#1, r1
	jsb	newcmd
	jsb	go
	movl	r0, (r11)+		; 0

; ------------------------------------------- transfers
	movb	#^x21, r0		; READ: blocks 300-302, data path 1
	clrl	r1
	jsb	newcmd
	movl	#1536, 12(r6)
	movl	#^x01002000, 16(r6)
	movl	#300, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 0
	movl	12(r6), (r11)+		; 00000600
	movl	r7, (r11)+		; 1: a purge
	movab	@#BUF1, r1
	movl	#300, r2
	movl	#3, r3
	jsb	chk
	movl	r0, (r11)+		; 0: the data

	movab	@#BUF2+1, r1		; WRITE: 1026 bytes from an odd address,
	movl	#1026, r2		;   data path 2, blocks 1000-1002
	movl	#^x5A, r3
w1:	movb	r3, (r1)+
	mull2	#29, r3
	addl2	#7, r3
	sobgtr	r2, w1
	movb	#^x22, r0
	clrl	r1
	jsb	newcmd
	movl	#1026, 12(r6)
	movl	#^x02004000, 16(r6)
	movl	#1000, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 0
	movl	12(r6), (r11)+		; 00000402
	movl	r7, (r11)+		; 2
	movc5	#0, (r0), #^xEE, #1536, @#BUF0
	movb	#^x21, r0		; READ them: the direct data path
	clrl	r1
	jsb	newcmd
	movl	#1536, 12(r6)
	movl	#^x6000, 16(r6)
	movl	#1000, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 0
	movl	r7, (r11)+		; 2: no purge
	cmpc3	#1026, @#BUF0, @#BUF2+1
	movl	r0, (r11)+		; 0: equal
	skpc	#0, #510, @#BUF0+1026
	movl	r0, (r11)+		; 0: zeros to the last block's end

	movb	#^x20, r0		; COMPARE HOST DATA
	clrl	r1
	jsb	newcmd
	movl	#1026, 12(r6)
	movl	#^x02004000, 16(r6)
	movl	#1000, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 0
	incb	@#BUF2+1+777
	movb	#^x20, r0
	clrl	r1
	jsb	newcmd
	movl	#1026, 12(r6)
	movl	#^x02004000, 16(r6)
	movl	#1000, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 00000007: compare error
	movl	12(r6), (r11)+		; 00000309: the bytes that were equal

; ------------------------------------------- what cannot be
	movb	#^x22, r0		; WRITE to the read only unit
	movl	#1, r1
	jsb	newcmd
	movl	#512, 12(r6)
	movl	#^x6000, 16(r6)
	jsb	go
	movl	r0, (r11)+		; 00002006: hardware write protected
	movb	#^x21, r0		; READ the RCT's first block
	clrl	r1
	jsb	newcmd
	movl	#512, 12(r6)
	movl	#^x6000, 16(r6)
	movl	#891072, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 0
	movl	@#BUF0, (r11)+		; 0000558C
	movb	#^x21, r0		; READ to 7E00-81FF: 8000 is not mapped
	clrl	r1
	jsb	newcmd
	movl	#1024, 12(r6)
	movl	#^x7E00, 16(r6)
	movl	#7, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 00000069: nonexistent memory
	movl	12(r6), (r11)+		; 00000200
	movab	@#BUF0+^x1E00, r1
	movl	#7, r2
	movl	#1, r3
	jsb	chk
	movl	r0, (r11)+		; 0: the first block is there
	movl	@#UASR, (r11)+		; 00000010: the adapter, an invalid map
					;   register
	movl	@#UASR, @#UASR
	movb	#^x21, r0		; READ of an odd number of bytes
	clrl	r1
	jsb	newcmd
	movl	#511, 12(r6)
	movl	#^x6000, 16(r6)
	jsb	go
	movl	r0, (r11)+		; 00000049
	movb	#^x21, r0		; READ to an odd address
	clrl	r1
	jsb	newcmd
	movl	#512, 12(r6)
	movl	#^x6001, 16(r6)
	jsb	go
	movl	r0, (r11)+		; 00000029
	movb	#^x21, r0		; READ of a block that there is not
	clrl	r1
	jsb	newcmd
	movl	#512, 12(r6)
	movl	#^x6000, 16(r6)
	movl	#1000000, 28(r6)
	jsb	go
	movl	r0, (r11)+		; 00001C01: invalid command, the LBN
	movb	#8, r0			; AVAILABLE
	clrl	r1
	jsb	newcmd
	jsb	go
	movl	r0, (r11)+		; 0
	movb	#^x21, r0
	clrl	r1
	jsb	newcmd
	movl	#512, 12(r6)
	movl	#^x6000, 16(r6)
	jsb	go
	movl	r0, (r11)+		; 00000004: available, not on line

; ------------------------------------------- the end
	movl	r7, (r11)+		; 4: purges
	movl	#27, r1
	jsb	iwait
	movl	fp, (r11)+		; 0000001B interrupts: 3 steps, the purges,
					;   20 responses
	movl	#1, @#UACR		; the adapter's initialization, and the
	movl	#100000, r2		;   Unibus's
u1:	bitl	#^x10000, @#UBA		; until it is complete
	bneq	u2
	sobgtr	r2, u1
	movl	#^xC8, r9
u2:	movl	#^x800, r1
	jsb	sawait
	movl	r0, (r11)+		; 00000900: step 1
	mtpr	#^x1F, #IPL
	movl	r9, (r11)+		; 0: no timeout, no unexpected interrupt
	halt

; the text of the next command: r6; its operation r0, its unit r1
newcmd:	ashl	#7, r8, r6
	addl2	#CMD, r6
	pushr	#^x3F
	movc5	#0, (r0), #0, #48, (r6)
	popr	#^x3F
	addl3	#^x100, r8, (r6)	; its reference number
	movw	r1, 4(r6)
	movb	r0, 8(r6)
	rsb
; sends it, waits for its end message: r6 its text, r0 its status
go:	movl	#48, -4(r6)
	subl3	#MEM, r6, r0
	bisl3	#^xC0000000, r0, @#COMM+16[r8]
	tstw	@#IP			; poll
	movl	#200000, r1
g1:	tstl	@#COMM[r8]
	bgeq	g2
	sobgtr	r1, g1
	movl	#^xC2, r9
g2:	ashl	#7, r8, r6
	addl2	#RSP, r6
	addl3	#^x100, r8, r0		; it is this command's
	cmpl	r0, (r6)
	beql	g3
	movl	#^xC3, r9
g3:	movzwl	10(r6), r0
	movw	#60, -4(r6)
	bisl2	#^xC0000000, @#COMM[r8]
	incl	r8
	bicl2	#^xFFFFFFFC, r8
	rsb
; until SA has a bit of r1
sawait:	movl	#100000, r2
sa1:	movzwl	@#SA, r0
	bitl	r1, r0
	bneq	sa2
	sobgtr	r2, sa1
	movl	#^xC4, r9
sa2:	rsb
; until there have been r1 interrupts
iwait:	movl	#100000, r2
iw1:	cmpl	fp, r1
	bgeq	iw2
	sobgtr	r2, iw1
	movl	#^xC5, r9
iw2:	rsb
; r3 blocks at r1 against the generated disk's from r2 on: r0 zero, or where
chk:	clrl	r0
ck1:	ashl	#-8, r2, r4
	xorb2	r2, r4
	ashl	#-16, r2, r10
	xorb2	r10, r4
	clrl	ap
ck2:	cmpb	ap, (r1)+
	bneq	ck9
	cmpb	r4, (r1)+
	bneq	ck9
	aoblss	#256, ap, ck2
	incl	r2
	sobgtr	r3, ck1
	rsb
ck9:	movl	r1, r0
	rsb

	.align	4
h14c:	pushr	#^x3
	movl	@#BRRVR+4, r0
	cmpl	r0, #^o154
	beql	h1
	movl	#^xC6, r9
h1:	incl	fp
	tstl	r7
	blss	h2
	movzbl	@#COMM-5, r0		; the channel to purge
	beql	h2
	movl	#^x80000000, @#DPR[r0]
	bitl	#^x60000000, @#DPR[r0]
	beql	h3
	movl	#^xC7, r9		; a transfer error
h3:	incl	r7
	clrw	@#COMM-6
	clrw	@#SA			; done
h2:	popr	#^x3
	rei

	.align	4
unexp:	movl	#^xBAD, r9
	movl	(sp), r10
	movl	r9, (r11)+
	halt
