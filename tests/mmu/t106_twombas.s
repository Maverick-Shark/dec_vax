; t106_twombas - both Massbuses at once: the RP07 on the first RH780 reads 128
; sectors (64 KB, 1.5 MB a second) while the TU78 on the second one writes a
; record of 32 KB, and again while it reads it back (0.8 MB a second). The
; SBI's arbitration gives the disk's adapter the bus first; neither may lose
; anything (data late), and the interrupt summary has both: two interrupts
; at IPL 15, TR 8's before TR 9's, through SCB 160 and 164.
;@ noref
;@ disk0=pattern
;@ tape0=blank:600
;@ rtl=18000:00002000,18004:00002000,18008:00000101,1800C:00000000,18010:00000000
;@ rtl=18014:00002000,18018:00002000,1801C:00000101,18020:00000000,18024:00000000,18028:00000000
;@ rtl=1802C:00000160,18030:00000164,18034:00000160,18038:00000164,1803C:0000C0DE
;@ board=skip
;@ clocks=60000000
LOG	= ^x18000
SCBB	= ^x11
IPL	= ^x12
MBA	= ^x20010000
MBB	= ^x20012000
CR	= ^x04
SR	= ^x08
VAR	= ^x0C
BCR	= ^x10
MAP	= ^x800
D0	= ^x400
; RP07
CS1	= D0+^x00
DA	= D0+^x14
OF	= D0+^x24
DC	= D0+^x28
; TM78
CS	= D0+^x00
ER	= D0+^x04
CA	= D0+^x08
AS	= D0+^x10
BC	= D0+^x14
NER	= D0+^x2C
NCS	= D0+^x30
ID	= D0+^x44
BUFA	= ^x40000		; 32 KB: what goes to the tape
BUFC	= ^x48000		; 32 KB: what comes back
BUFB	= ^x50000		; 64 KB: the disk's sectors

	.org	^x1000
start:	movl	#^xE000, sp
	clrl	r0
	movab	unexp+1, r1
scbfill:
	movl	r1, (r0)+
	cmpl	r0, #^x200
	blss	scbfill
	movab	h160+1, @#^x160
	movab	h164+1, @#^x164
	mtpr	#0, #SCBB
	movl	#LOG, r11
	movl	#LOG+^x2C, r8		; the vectors as they come
	movl	#MBA, r9
	movl	#MBB, r10
	movl	#1, CR(r9)
	movl	#1, CR(r10)
	clrl	r0			; both maps: 256 KB from 40000
	movl	#^x80000200, r1
mfill:	movl	r1, MAP(r9)[r0]
	movl	r1, MAP(r10)[r0]
	incl	r1
	aoblss	#256, r0, mfill
	movl	#^x13, CS1(r9)		; pack acknowledge
	movl	#^x1000, OF(r9)
	movl	#BUFA, r1		; the record
	movl	#^x5A5A1234, r2
	movl	#^x2000, r3
pat:	movl	r2, (r1)+
	mull2	#69069, r2
	incl	r2
	sobgtr	r3, pat
rdy:	bitl	#^x8000, ID(r10)
	beql	rdy

; ------------------------------------------ the disk reads, the tape writes
	jsb	disk
	movl	#4, CA(r10)
	movl	#^x8000, BC(r10)
	movl	#-^x8000, BCR(r10)
	clrl	VAR(r10)
	movl	#^x33, CS(r10)		; write, GCR
	jsb	both
	movl	SR(r9), (r11)+		; 2000
	movl	SR(r10), (r11)+		; 2000
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0101
	movl	BCR(r10), (r11)+	; 0
	jsb	check
	movl	r0, (r11)+		; 0
	jsb	ints			; and both interrupts

; ------------------------------------------------------- it reads it back
	movl	#^x107, NCS(r10)
	jsb	atn
	jsb	atn
	jsb	disk
	movl	#4, CA(r10)
	movl	#^x8000, BC(r10)
	movl	#-^x8000, BCR(r10)
	movl	#^x8000, VAR(r10)
	movl	#^x39, CS(r10)		; read
	jsb	both
	movl	SR(r9), (r11)+		; 2000
	bicl3	#^x10000, SR(r10), (r11)+	; 2000 (ATN was there)
	bicl3	#^xFFFF0000, ER(r10), (r11)+	; 0101
	movl	BCR(r10), (r11)+	; 0
	jsb	check
	movl	r0, (r11)+		; 0
	movl	#BUFA, r1
	movl	#BUFC, r2
	movl	#^x2000, r3
	clrl	r0
cmp:	cmpl	(r1)+, (r2)+
	beql	cmp2
	incl	r0
cmp2:	sobgtr	r3, cmp
	movl	r0, (r11)+		; 0 longwords differ
	jsb	ints
	movl	#^xC0DE, (r8)+
	halt

; 128 sectors from sector 0 into BUFB, which is cleared first
disk:	movl	#BUFB, r1
	movl	#^x4000, r2
dk1:	clrl	(r1)+
	sobgtr	r2, dk1
	movl	#-1, SR(r9)
	movl	#-1, SR(r10)
	clrl	DC(r9)
	clrl	DA(r9)
	clrl	BCR(r9)			; 65536 bytes
	movl	#^x10000, VAR(r9)
	movl	#^x39, CS1(r9)
	rsb

; until both are over
both:	tstl	SR(r9)
	blss	both
	tstl	SR(r10)
	blss	both
	rsb

; BUFB is the bench's disk: byte 2k of sector L is k, byte 2k+1 is L (L < 128).
; R0: words that are not
check:	clrl	r0
	movl	#BUFB, r1
	clrl	r2			; the sector
ck1:	clrl	r3
ck2:	ashl	#8, r2, r4
	bisl2	r3, r4
	cmpw	r4, (r1)+
	beql	ck3
	incl	r0
ck3:	aoblss	#256, r3, ck2
	aoblss	#128, r2, ck1
	rsb

; DT COMP is there in both: with IE, an interrupt from each
ints:	movl	#4, CR(r9)
	movl	#4, CR(r10)
	mtpr	#1, #IPL
	nop
	nop
	mtpr	#^x1F, #IPL
	rsb

; wait for ATN and clear it
atn:	bicl3	#^xFFFF0000, AS(r10), r0
	beql	atn
	movl	#1, AS(r10)
	rsb

	.align	4
h160:	movl	#^x160, (r8)+
	clrl	CR(r9)
	rei
	.align	4
h164:	movl	#^x164, (r8)+
	clrl	CR(r10)
	rei
	.align	4
unexp:	movl	#^xBAD0BAD0, (r11)+
	halt
