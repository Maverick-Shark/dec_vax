; edsaastart.s - the start of software/edsaa_ds.bin (built by mkedsaa.py).
;
; The file is the VAX 8600 Diagnostic Supervisor, EDSAA.EXE, placed at FE00
; as the console's LOAD/START:0FE00 puts it (its image header block in
; FE00-FFFF, the image from 10000 on), with this code at 200. Loaded at 0
; and started at 200 (the OSD settings of the other diagnostics), it does
; what the rest of the console's EDSAA.COM does and starts the supervisor
; at 10000:
;
;   INIT                      the OSD's Load Program (processor initialization)
;   SET SNAP OFF              a console setting: nothing to do here
;   DEP CSWP 8                cache off
;   CLEAR MEMORY              every megabyte the PAMM maps to a memory array
;                             (codes 00-07), above the image this file put
;                             there; below it the file itself holds zeros
;   LOAD/START:0FE00 EDSAA    this file
;   DEP CSWP B                cache on
;   UNJAM                     a write to SBIA 0's UNJAM register
;   START 10000               with the general registers 0, as the reference
;                             simulator has them after power-up
;
; IMGEND, the end of the supervisor's image, comes from mkedsaa.py
; (edsaaend.inc). The supervisor sets up its own stacks, SCB and console.

	.include "edsaaend.inc"

IPL	= ^x12
PAMACC	= ^x40
PAMLOC	= ^x41
CSWP	= ^x42
UNJAM	= ^x20080048		; SBIA 0's UNJAM register

	.org	^x200
start:	mtpr	#^x1F, #IPL
	mtpr	#8, #CSWP
	clrl	r6			; the megabytes from 0 that are memory
mb1:	ashl	#20, r6, r7
	mtpr	r7, #PAMLOC
	mfpr	#PAMACC, r8
	bicl2	#^xFFFFFFE0, r8		; the PAMM code of megabyte r6
	cmpl	r8, #7
	bgtru	mb2			; not a memory array (00-07): the top
	aobleq	#1023, r6, mb1
mb2:	ashl	#20, r6, r9		; the top of memory
	movl	#IMGEND, r6
clr1:	cmpl	r6, r9
	bgequ	clr2
	clrq	(r6)+
	clrq	(r6)+
	brb	clr1
clr2:	mtpr	#^xB, #CSWP
	clrl	@#UNJAM
	clrq	r0
	clrq	r2
	clrq	r4
	clrq	r6
	clrq	r8
	clrq	r10
	clrq	ap			; AP and FP
	clrl	sp
	jmp	@#^x10000		; START 10000
