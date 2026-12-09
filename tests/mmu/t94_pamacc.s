; t94_pamacc - the VAX 8600's physical address memory map registers: a
; write to PAMACC puts its code (<4:0>) into the entry of the megabyte its
; own <29:20> names, wherever PAMLOC points; a read of PAMACC gives the
; entry PAMLOC names, with PAMLOC's <29:20> (VAX Hardware Handbook,
; volume 1, figures 10-58 and 10-59; DEC's EDKAX, test 7, writes PAMACC
; and only then sets PAMLOC to read the entry back).
; With PAMLOC at megabyte 0, PAMACC = 0300 0002 maps megabyte 30 (hex) to
; array slot 2 and leaves megabyte 0 (slot 0) alone; megabyte 30 is then
; slot 2's memory at the same offset (0080 0010), and 0300 001F makes it
; non-existent again.
; The reference simulator does not take PAMACC writes: noref.
;@ start=1000
;@ noref
;@ rtl=8000:00000000,8004:03000002,8008:11223344,800C:0300001F
;@ expect=R0:0
;@ clocks=200000
PAMACC	= ^x40
PAMLOC	= ^x41

	.org	^x1000
	mtpr	#0, #PAMLOC		; PAMLOC: megabyte 0
	mtpr	#^x03000002, #PAMACC	; megabyte 30 to array slot 2
	mfpr	#PAMACC, @#^x8000	; 00000000: megabyte 0 still slot 0
	mtpr	#^x03000000, #PAMLOC
	mfpr	#PAMACC, @#^x8004	; 03000002
	movl	#^x11223344, @#^x00800010
	movl	@#^x03000010, @#^x8008	; 11223344, through slot 2
	mtpr	#^x0300001F, #PAMACC	; back to non-existent
	mfpr	#PAMACC, @#^x800C	; 0300001F
	clrl	r0
	halt
