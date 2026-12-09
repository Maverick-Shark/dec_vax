; t27_ipr - the VAX 8600 internal processor registers that are not memory
; management ones (DEC STD 032 table B-25): what reads
; back after writing all ones, and which register numbers do not exist
; (reserved operand fault): the 11/780 and 11/750 ones, the 8600 ones that
; are not implemented, write-only ones for MFPR and read-only ones for MTPR.
; Found with EVKAE, which writes ACCS (no accelerator: the write is ignored
; and it reads as zero), and DEC's 8600 CPU kernel exerciser, EDKAX, whose
; test 1 checks which of them can be read and written. The log gets the
; value read, 600D after an MTPR that did not fault, or 5E5E5E5E for a
; reserved operand fault; then the number of faults.
;@ dump=18000:30
;
; Where the RTL is the 8600 and the reference simulator is not:
; EHSR is an E-box scratch pad longword (VAX 8600/8650 Fault Isolation
; Manual, appendix K) and reads back all 32 bits; MERG keeps <12:9> and
; <5:0>, and its <8> (memory management enabled) is MAPEN. MDECC keeps
; <7:1> and reads <18:17> as ones, MENA keeps <23:19,11:8,7:3,0>, MCCTL
; <13:8,1:0> (VAX Hardware Handbook, Volume 1, 1986, figures 10-61, 10-62,
; 10-64); the reference simulator has none of the three. A write to DFI
; or ESPD is taken without effect, ESPA is written, ESPD read (0 for
; scratch pad 0), and NICR, write-only, cannot be read: EDKAX test 1.
;@ rtl=18010:FFFFFFFF,18014:00001F3F,18018:000600FE,1801C:00F80FF9,18020:00003F03
;@ rtl=18040:0000600D,18044:0000600D,18048:0000600D,1804C:0000600D
;@ rtl=18068:00000000,1806C:5E5E5E5E,18078:0000000D
	.include "mmsetup.inc"
ACCS	= ^x28
PME	= ^x3D
CSWP	= ^x42
MDECC	= ^x43
MENA	= ^x44
MDCTL	= ^x45
MCCTL	= ^x46
MERG	= ^x47
EHSR	= ^x4A
NICR	= ^x19
SISR	= ^x15
test:
	movl	#S0+resop_h2, @#^x18
	clrl	r7
; registers that keep (part of) what is written
	mtpr	#-1, #ACCS			; no accelerator: ignored
	mfpr	#ACCS, (r11)+			; 0
	mtpr	#-1, #PME			; bit 0
	mfpr	#PME, (r11)+
	mtpr	#0, #PME
	mtpr	#-1, #CSWP			; <3:0>
	mfpr	#CSWP, (r11)+
	mtpr	#-1, #MDCTL			; <14:13,11:8,3:0>
	mfpr	#MDCTL, (r11)+
	mtpr	#-1, #EHSR			; all of it
	mfpr	#EHSR, (r11)+
	mtpr	#0, #EHSR
	mtpr	#-1, #MERG			; <12:9,5:0>, <8> MAPEN
	mfpr	#MERG, (r11)+
	mtpr	#0, #MERG
	movab	m1, r8
	mtpr	#-1, #MDECC			; <7:1>, <18:17> read as ones
	mfpr	#MDECC, (r11)+
	mtpr	#0, #MDECC
m1:	movab	m2, r8
	mfpr	#MENA, r9			; as the console left it
	mtpr	#-1, #MENA			; <23:19,11:8,7:3,0>
	mfpr	#MENA, (r11)+
	mtpr	r9, #MENA
m2:	movab	m3, r8
	mtpr	#-1, #MCCTL			; <13:8,1:0>
	mfpr	#MCCTL, (r11)+
	mtpr	#0, #MCCTL
m3:	clrl	r9
	mtpr	#^x12345678, #NICR		; write-only
	mtpr	#^xFFFF, #SISR			; <15:1>, at IPL 1F nothing is taken
	mfpr	#SISR, (r11)+
	mtpr	#0, #SISR
	mfpr	#SISR, (r11)+
; MTPR to registers that do not exist or cannot be written
	movab	w1, r8
	mtpr	#0, #^x1A			; ICR: read only
	movl	#^x600D, (r11)+			; (skipped after a fault)
w1:	movab	w2, r8
	mtpr	#0, #^x21			; RXDB: read only
	movl	#^x600D, (r11)+
w2:	movab	w3, r8
	mtpr	#0, #^x25			; 11/750 CADR
	movl	#^x600D, (r11)+
w3:	movab	w4, r8
	mtpr	#0, #^x26			; 11/750 MCESR
	movl	#^x600D, (r11)+
w4:	movab	w5, r8
	mtpr	#0, #^x3E			; SID: read only
	movl	#^x600D, (r11)+
w5:	movab	w6, r8
	mtpr	#0, #^x43			; MDECC
	movl	#^x600D, (r11)+
w6:	movab	w7, r8
	mtpr	#0, #^x4E			; ESPA
	movl	#^x600D, (r11)+
w7:	movab	w9, r8
	mtpr	#0, #^x49			; DFI: no fault insertion
	movl	#^x600D, (r11)+
w9:	movab	w10, r8
	mtpr	#0, #^x4F			; ESPD: read only
	movl	#^x600D, (r11)+
w10:	movab	w8, r8
	mtpr	#0, #^x50			; above the last one, 4F
	movl	#^x600D, (r11)+
; MFPR of registers that do not exist or cannot be read
w8:	movab	q1, r8
	mfpr	#^x14, r0			; SIRR: write only
	movl	r0, (r11)+
q1:	movab	q2, r8
	mfpr	#^x23, r0			; TXDB: write only
	movl	r0, (r11)+
q2:	movab	q3, r8
	mfpr	#^x25, r0			; 11/750 CADR
	movl	r0, (r11)+
q3:	movab	q4, r8
	mfpr	#^x3A, r0			; TBIS: write only
	movl	r0, (r11)+
q4:	movab	q5, r8
	mfpr	#^x48, r0			; CRBT: write only
	movl	r0, (r11)+
q5:	movab	q6, r8
	mfpr	#^x4F, r0			; ESPD
	movl	r0, (r11)+
q6:	movab	q8, r8
	mfpr	#^x19, r0			; NICR: write only
	movl	r0, (r11)+
q8:	movab	q7, r8
	mfpr	#^x7F, r0			; no such register
	movl	r0, (r11)+
q7:	movl	#^xE0D, (r11)+
	movl	r7, (r11)+			; the faults
	clrl	r0
	clrl	r7
	clrl	r8
	halt
	.align	4
resop_h2:
	incl	r7
	movl	#^x5E5E5E5E, (r11)+
	movl	r8, (sp)			; resume after the faulting instruction
	rei
