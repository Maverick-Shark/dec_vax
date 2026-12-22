; t104_insqcc - the condition codes of INSQUE: N and C compare the entry's
; links, signed and unsigned, Z says the queue was empty. After an
; instruction that overflowed and after one that did not: until bundle 30
; N took the overflow flag of whatever ran before.
;@ dump=18000:14
	.include "mmsetup.inc"
HDR	= S0+^x9000
test:
	clrl	r5
ins_l:	movl	#HDR, @#HDR
	movl	#HDR, @#HDR+4
	jsb	flag
	insque	@#S0+^x9100, @#HDR		; empty: Z
	movpsl	(r11)+
	jsb	flag
	insque	@#S0+^x9200, @#HDR		; between header and 9100
	movpsl	(r11)+
	jsb	flag
	insque	@#S0+^x9080, @^x80009004	; at the tail: after 9100
	movpsl	(r11)+
	jsb	flag
	insque	@#^x00009300, @#S0+^x9200	; through P0
	movpsl	(r11)+
	jsb	flag
	insque	@#S0+^x9400, @#^x00009300	; after it: P0 and S0 links
	movpsl	(r11)+
	aoblss	#2, r5, ins_l
	halt
; PSL<V> and the ALU's overflow, set or not
flag:	blbc	r5, flag1
	addl3	#^x7FFFFFFF, #1, r0
	rsb
flag1:	addl3	#1, #1, r0
	rsb
