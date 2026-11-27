; t68_queflt - INSQUE and REMQUE leave the queue as it was when one of
; their writes faults (VAX Architecture Reference Manual, INSQUE and
; REMQUE: "if {all memory accesses can be completed} then ... else
; {backup instruction}; {initiate fault}"): each checks every location it
; writes after its first write before it writes anything, and the restart
; after the fault's fix-up does the whole operation once.
;
;   - REMQUE @0(R1), R0 (the first entry after the header H) with the
;     successor's page not valid: translation not valid on the write check
;     of the successor's backward link, the queue untouched; once the page
;     is valid the restart removes the first entry.
;   - INSQUE (R3), @4(R2): at the tail, the predecessor named by the
;     header's backward link, as VMS's image rundown moves its queues, with
;     the predecessor's page read only: access-control violation on the
;     write check of the predecessor's forward link, the queue untouched;
;     once the page is writable the restart inserts the entry at the tail.
;
; Before, REMQUE wrote the predecessor's forward link (the header's) first,
; so the restart removed the next entry and left the header pointing at an
; entry that was gone, and INSQUE wrote the entry's links and the header's
; backward link first, so the restart took the entry for its own
; predecessor. VMS went round its image rundown loop for ever.
;@ dump=18000:18 dump=8000:2 dump=8200:2 dump=8400:2
	.include "mmsetup.inc"
H	= S0+^x8000			; the header, page 40
E1	= S0+^x8200			; page 41
E2	= S0+^x8400			; page 42
test:
; H <-> E1 <-> E2 <-> H
	movl	#E1, @#H
	movl	#E2, @#H+4
	movl	#E2, @#E1
	movl	#H, @#E1+4
	movl	#H, @#E2
	movl	#E1, @#E2+4

; ------------------------------------------- REMQUE, successor not valid
	bicl2	#PTE_V, @#S0+SPT+<^x42*4>
	mtpr	#E2, #TBIS
	movl	#S0+fix_valid, r10
	movl	#H, r1
	clrl	r0
	remque	@0(r1), r0		; TNV (s+4), then E1 removed
	movpsl	(r11)+
	movl	r0, (r11)+		; E1
	movl	@#H, (r11)+		; E2
	movl	@#H+4, (r11)+		; E2
	movl	@#E2, (r11)+		; H
	movl	@#E2+4, (r11)+		; H

; ------------------------------------------- INSQUE at the tail, read only
	bicl2	#^x78000000, @#S0+SPT+<^x42*4>
	bisl2	#PR_KR, @#S0+SPT+<^x42*4>
	mtpr	#E2, #TBIS
	movl	#S0+fix_kw, r10
	movl	#H, r2
	movl	#E1, r3
	insque	(r3), @4(r2)		; ACV (pred), then E1 after E2
	movpsl	(r11)+
	movl	@#H, (r11)+		; E2
	movl	@#H+4, (r11)+		; E1
	movl	@#E2, (r11)+		; E1
	movl	@#E2+4, (r11)+		; H
	movl	@#E1, (r11)+		; H
	movl	@#E1+4, (r11)+		; E2
	movl	r9, (r11)+		; 0: nothing unexpected
	halt
