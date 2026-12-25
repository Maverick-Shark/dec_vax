; vtfw.s - the firmware of the terminal on the screen (vt_term.v): a subset
; of a VT100, with the VT102's insert and delete line.
;
;       python3 tools/mkudafw.py        assembles it, with udafw.s
;
; It runs in context 0 of the disk controller's processor (t11.v), whenever
; the UDA50's firmware has nothing to do. What it does is written at the top
; of vt_term.v; the hardware there has the characters coming in, the screen's
; cells, the row map and the cursor.
;
; Context 0 has no interrupts here: it asks for the next character over and
; over. A character of text takes about 110 clocks, 2 us at 50 MHz, a line
; feed that scrolls some 40 us, a cleared screen half a millisecond; the
; hardware holds the computer back meanwhile (rx_ready).
;
; Registers, everywhere: R5 the cursor's cell, R3 its column (0-79), R4 the
; rendition (bold 1000, reverse 400) as it goes into a cell.
;
; SPDX-License-Identifier: BSD-2-Clause

; ---------------------------------------------- the terminal's hardware
vcell   = 100000                ; the cells: 32 rows of 128 words
rxc     = 120000                ; read: <15> nothing came, <14> the terminal
                                ;   was reset, <7:0> the character; when
                                ;   nothing came, <13> the last answer is
                                ;   still on its way
curs    = 120000                ; write: the cell the cursor is on
modes   = 120002                ;   <0> cursor keys, <1> keypad: application
bell    = 120004                ;   the bell
ansc    = 120006                ;   a character for the computer
hmap    = 120100                ;   the RAM row (its address) of each row

lastc   = 79.
lastr   = 29.
np      = 8.                    ; parameters kept of a sequence

; ------------------------------------------------------ a reset, power-up
vtrst:  mov     #vtstk, sp
        clr     svrow                   ; nothing saved
        clr     svcol
        clr     svatt
        clr     svset
        clr     ansr
        clr     answ
        call    ris
        br      vtnext

; ------------------------------------------------- the next character
vtidle: call    vtpump
vtnext: mov     @#rxc, r0
        bmi     vtidle
vtch:   cmp     r0, #40
        blo     vtctl
        cmp     r0, #176
        bhi     vthi
        tst     @#gfx                   ; the special graphics are in use
        bne     vtgfx
vtput:  tst     @#wrapf                 ; the line is full
        bne     vtwrap
vtput1: bis     r4, r0
        mov     r0, (r5)
        cmp     r3, #lastc
        beq     vteol
        inc     r3
        tst     (r5)+
        mov     r5, @#curs
        br      vtnext
vteol:  mov     #1, @#wrapf             ; without DECAWM it only waits
        br      vtnext

vtwrap: tst     @#awm
        beq     vtput1
        mov     r0, -(sp)
        clr     r3
        call    lf
        mov     (sp)+, r0
        br      vtput1

vtgfx:  cmp     r0, #137                ; 137-176 are the first glyphs
        blo     vtput
        sub     #137, r0
        br      vtput

vthi:   bit     #40000, r0
        bne     vtrst
        cmp     r0, #240
        bhis    vtput
        cmp     r0, #233                ; CSI in 8 bits
        bne     vtnext
        call    csi
        br      vtnext

vtctl:  asl     r0
        call    @ctltab(r0)
        br      vtnext

ctltab: .word   none, none, none, none, none, none, none, bel
        .word   bs, tab, lf, lf, lf, cr, sout, sin
        .word   none, none, none, none, none, none, none, none
        .word   none, none, none, esc, none, none, none, none

bel:    clr     @#bell
none:   return

bs:     clr     wrapf
        tst     r3
        beq     none
        dec     r3
        br      vtcol

cr:     clr     wrapf
        clr     r3
        br      vtcol

tab:    clr     wrapf
1$:     cmp     r3, #lastc
        beq     vtcol
        inc     r3
        tstb    tabs(r3)
        beq     1$
vtcol:  jmp     setcur

sout:   mov     #1, so
        br      charset
sin:    clr     so
charset: mov    so, r0                  ; the set in use
        asl     r0
        mov     gset(r0), gfx
        return

; the next character of a sequence, in R0
vtget:  mov     @#rxc, r0
        bmi     1$
        bit     #40000, r0
        bne     vtrst1
        return
1$:     call    vtpump
        br      vtget
vtrst1: jmp     vtrst

; nothing came (R0 as read): send what is left of an answer
vtpump: bit     #20000, r0
        bne     1$
        mov     ansr, r1
        cmp     r1, answ
        beq     1$
        movb    ansbuf(r1), r0
        mov     r0, @#ansc
        inc     r1
        bic     #177600, r1
        mov     r1, ansr
1$:     return

; ---------------------------------------------------------- movements
; the cursor goes to row ROW, column R3
setcur: mov     row, r0
        asl     r0
        mov     map(r0), r5
        add     r3, r5
        add     r3, r5
        mov     r5, @#curs
        return

; index: down a row; the region scrolls up when the cursor is on its last
lf:     clr     wrapf
        mov     row, r0
        cmp     r0, sbb
        beq     1$
        cmp     r0, #lastr
        beq     setcur
        inc     row
        br      setcur
1$:     mov     stb, r1
        mov     sbb, r2
        call    rotup
        br      setcur

; reverse index: up a row; the region scrolls down when it is on its first
ri:     clr     wrapf
        mov     row, r0
        cmp     r0, stb
        beq     1$
        tst     r0
        beq     setcur
        dec     row
        br      setcur
1$:     mov     stb, r1
        mov     sbb, r2
        call    rotdn
        br      setcur

nel:    clr     r3
        br      lf

; rows R1 to R2 go up one; the first one's cells are cleared and come in at
; the bottom
rotup:  mov     r2, r0
        sub     r1, r0
        asl     r1
        mov     r1, r2
        add     #map, r1
        add     #hmap, r2
        mov     (r1), -(sp)
        tst     r0
        beq     rotin
1$:     mov     2(r1), (r1)
        mov     (r1)+, (r2)+
        sob     r0, 1$
rotin:  mov     (sp), (r1)
        mov     (r1), (r2)
        mov     (sp)+, r1

; clears the row at R1
clrrow: mov     #20., r0
        mov     #40, r2
1$:     mov     r2, (r1)+
        mov     r2, (r1)+
        mov     r2, (r1)+
        mov     r2, (r1)+
        sob     r0, 1$
        return

; rows R1 to R2 go down one; the last one's cells are cleared and come in at
; the top
rotdn:  mov     r2, r0
        sub     r1, r0
        asl     r2
        mov     r2, r1
        add     #map, r1
        add     #hmap, r2
        mov     (r1), -(sp)
        tst     r0
        beq     rotin
1$:     mov     -2(r1), (r1)
        mov     (r1), (r2)
        tst     -(r1)
        sub     #2, r2
        sob     r0, 1$
        br      rotin

; clears R0 cells from R1 on (at least one)
clrcel: mov     #40, (r1)+
        sob     r0, clrcel
        return

; clears rows R1 to R2 (none if R1 is beyond)
clrrws: cmp     r1, r2
        bgt     1$
        mov     r1, -(sp)
        mov     r2, -(sp)
        asl     r1
        mov     map(r1), r1
        call    clrrow
        mov     (sp)+, r2
        mov     (sp)+, r1
        inc     r1
        br      clrrws
1$:     return

; ----------------------------------------------------------- ESC x
esc:    call    vtget
        mov     #esctab, r1
; looks R0 up in the table at R1 and goes there, or nowhere
lookup: tst     (r1)
        beq     1$
        cmp     r0, (r1)+
        beq     2$
        tst     (r1)+
        br      lookup
2$:     jmp     @(r1)+
1$:     return

esctab: .word   '[, csi, '(, scs0, '), scs1, '#, vtget
        .word   'D, lf, 'E, nel, 'M, ri, 'H, hts
        .word   '=, kpam, '>, kpnm, '7, decsc, '8, decrc
        .word   'Z, da, 'c, ris, 33, esc, 0

scs0:   clr     r1
        br      scs
scs1:   mov     #2, r1
scs:    mov     r1, -(sp)               ; ESC ( x, ESC ) x
        call    vtget
        mov     (sp)+, r1
        clr     gset(r1)
        cmp     r0, #'0
        bne     1$
        inc     gset(r1)
1$:     jmp     charset

hts:    movb    #1, tabs(r3)
        return

kpam:   bis     #2, vtmod
        br      setmod
kpnm:   bic     #2, vtmod
setmod: mov     vtmod, @#modes
        return

decsc:  mov     row, svrow              ; the cursor, the rendition, the sets
        mov     r3, svcol
        mov     r4, svatt
        mov     gset, r0
        asl     r0
        bis     gset+2, r0
        asl     r0
        bis     so, r0
        mov     r0, svset
        return

decrc:  mov     svrow, row
        mov     svcol, r3
        mov     svatt, r4
        clr     gset
        clr     gset+2
        clr     so
        mov     svset, r0
        asr     r0
        adc     so
        asr     r0
        adc     gset+2
        asr     r0
        adc     gset
        clr     wrapf
        call    charset
        jmp     setcur

; RIS: everything but what DECSC saved
ris:    clr     row
        clr     r3
        clr     r4
        clr     wrapf
        clr     gset
        clr     gset+2
        clr     so
        clr     gfx
        clr     om
        mov     #1, awm
        clr     vtmod
        clr     @#modes
        clr     stb
        mov     #lastr, sbb
        mov     #tabs+80., r1           ; a stop every 8 columns, not in the
1$:     clrb    -(r1)                   ;   first
        cmp     r1, #tabs
        bne     1$
        mov     #9., r0
2$:     add     #10, r1
        incb    (r1)
        sob     r0, 2$
        mov     #vcell, r0              ; row n in the RAM's row n
        mov     #map, r1
        mov     #hmap, r2
3$:     mov     r0, (r1)+
        mov     r0, (r2)+
        add     #400, r0
        cmp     r1, #map+60.
        bne     3$
        call    erall
        jmp     setcur

; ----------------------------------------------------------- CSI ...
csi:    mov     #parm, r1
        mov     #np+3, r0               ; and PARN, CPRV, CQM after them
1$:     clr     (r1)+
        sob     r0, 1$

csi1:   call    vtget
        cmp     r0, #'0
        blo     csi2
        cmp     r0, #'9
        bhi     csi3
        sub     #'0, r0                 ; a digit: up to 255
        mov     parn, r1
        cmp     r1, #np*2
        bhis    csi1
        mov     parm(r1), r2
        cmp     r2, #25.
        bhi     1$
        asl     r2                      ; times 10
        add     r2, r0
        asl     r2
        asl     r2
        add     r2, r0
        cmp     r0, #255.
        blos    2$
1$:     mov     #255., r0
2$:     mov     r0, parm(r1)
        br      csi1

csi2:   cmp     r0, #40                 ; SP to /: an intermediate
        bhis    csipv
        cmp     r0, #30                 ; CAN and SUB end it
        beq     1$
        cmp     r0, #32
        beq     1$
        cmp     r0, #33                 ; ESC begins another
        bne     csi1
        jmp     esc
1$:     return

csi3:   cmp     r0, #';
        bne     1$
        cmp     parn, #np*2
        bhis    csi1
        add     #2, parn
        br      csi1
1$:     cmp     r0, #74
        blo     csi1
        cmp     r0, #77                 ; < = > ?
        blos    csipv
        cmp     r0, #176
        bhi     csi1
        mov     #csitab, r1             ; the last character
        jmp     lookup

csipv:  tst     cprv                    ; ? at the start, alone: a DEC mode
        bne     1$
        tst     parn
        bne     1$
        tst     parm
        bne     1$
        cmp     r0, #'?
        bne     1$
        inc     cqm
        br      2$
1$:     clr     cqm
2$:     mov     #1, cprv
        br      csi1

csitab: .word   'A, cuu, 'B, cud, 'C, cuf, 'D, cub
        .word   'H, cup, 'f, cup, 'r, stbm, 'h, sm
        .word   'l, rm, 'L, il, 'M, dl, 'g, tbc
        .word   'J, ed, 'K, el, 'm, sgr, 'c, da0
        .word   'n, dsr, 0

; the first two parameters, 1 when they are 0 or missing, in R0 and R1
par1:   mov     parm, r0
        bne     1$
        inc     r0
1$:     mov     parm+2, r1
        bne     2$
        inc     r1
2$:     return

cuu:    clr     wrapf                   ; up, to the region's top from inside
        call    par1
        clr     r1
        cmp     row, stb
        blo     1$
        mov     stb, r1
1$:     mov     row, r2
        sub     r0, r2
        cmp     r2, r1
        bge     setrow
        mov     r1, r2
setrow: mov     r2, row
        jmp     setcur

cud:    clr     wrapf                   ; down, to its bottom from inside
        call    par1
        mov     #lastr, r1
        cmp     row, sbb
        bhi     1$
        mov     sbb, r1
1$:     mov     row, r2
        add     r0, r2
        cmp     r2, r1
        ble     setrow
        mov     r1, r2
        br      setrow

cuf:    clr     wrapf
        call    par1
        add     r0, r3
        cmp     r3, #lastc
        blos    1$
        mov     #lastc, r3
1$:     jmp     setcur

cub:    clr     wrapf
        call    par1
        sub     r0, r3
        bge     1$
        clr     r3
1$:     jmp     setcur

cup:    clr     wrapf
        call    par1
        dec     r0
        dec     r1
        mov     r1, r3
        cmp     r3, #lastc
        blos    1$
        mov     #lastc, r3
1$:     mov     r0, r2
        mov     #lastr, r1
        tst     om                      ; origin mode: in the region, from
        beq     2$                      ;   its top
        add     stb, r2
        mov     sbb, r1
2$:     cmp     r2, r1
        ble     setrow
        mov     r1, r2
        br      setrow

stbm:   tst     cprv                    ; DECSTBM: at least two lines
        bne     home9
        call    par1
        cmp     r0, #30.
        blos    1$
        mov     #30., r0
1$:     tst     parm+2
        beq     2$
        cmp     r1, #30.
        blos    3$
2$:     mov     #30., r1
3$:     cmp     r0, r1
        bhis    home9
        dec     r0
        dec     r1
        mov     r0, stb
        mov     r1, sbb
home:   clr     r3                      ; the cursor goes home
        clr     wrapf
        clr     r2
        tst     om
        beq     1$
        mov     stb, r2
1$:     br      setrow
home9:  return

; ESC [ ? n h, ESC [ ? n l: each parameter
sm:     mov     #1, r2
        br      modset
rm:     clr     r2
modset: tst     cqm
        beq     9$
        clr     r1
1$:     mov     r1, -(sp)
        mov     r2, -(sp)
        call    decmod
        mov     (sp)+, r2
        mov     (sp)+, r1
        tst     (r1)+
        cmp     r1, #np*2
        bhis    9$
        cmp     r1, parn
        blos    1$
9$:     return

decmod: mov     parm(r1), r0
        cmp     r0, #1
        bne     1$
        bic     #1, vtmod               ; DECCKM
        bis     r2, vtmod
        jmp     setmod
1$:     cmp     r0, #6
        bne     2$
        mov     r2, om                  ; DECOM: the cursor goes home
        br      home
2$:     cmp     r0, #7
        bne     3$
        mov     r2, awm                 ; DECAWM: a pending wrap waits for it
3$:     return

; insert lines, down from the cursor's row, delete lines, up to it, inside
; the region
il:     mov     #rotdn, r2
        br      idl
dl:     mov     #rotup, r2
idl:    tst     cprv
        bne     9$
        cmp     row, stb
        blo     9$
        cmp     row, sbb
        bhi     9$
        mov     r2, -(sp)
        call    par1
        mov     sbb, r1                 ; no more than there are
        sub     row, r1
        inc     r1
        cmp     r0, r1
        blos    1$
        mov     r1, r0
1$:     mov     r0, -(sp)
        mov     row, r1
        mov     sbb, r2
        call    @2(sp)
        mov     (sp)+, r0
        sob     r0, 1$
        tst     (sp)+
        clr     r3
        clr     wrapf
        jmp     setcur
9$:     return

tbc:    tst     cprv
        bne     9$
        mov     parm, r0
        bne     1$
        clrb    tabs(r3)
        return
1$:     cmp     r0, #3
        bne     9$
        mov     #tabs, r1
        mov     #40., r0
2$:     clr     (r1)+
        sob     r0, 2$
9$:     return

ed:     mov     parm, r0
        beq     1$
        cmp     r0, #2
        bhi     9$
        beq     erall
        clr     r1                      ; to the cursor
        mov     row, r2
        dec     r2
        call    clrrws
        br      el1
1$:     mov     row, r1                 ; from the cursor
        inc     r1
        mov     #lastr, r2
        call    clrrws
        br      el0
9$:     return

erall:  clr     r1                      ; everything
        mov     #lastr, r2
        jmp     clrrws

el:     mov     parm, r0
        beq     el0
        cmp     r0, #2
        bhi     el9
        beq     el2
el1:    mov     row, r1                 ; the row up to the cursor
        asl     r1
        mov     map(r1), r1
        mov     r3, r0
        inc     r0
        jmp     clrcel
el0:    mov     r5, r1                  ; from the cursor on
        mov     #80., r0
        sub     r3, r0
        jmp     clrcel
el2:    mov     row, r1                 ; all of it
        asl     r1
        mov     map(r1), r1
        jmp     clrrow
el9:    return

sgr:    clr     r1                      ; the rendition: each parameter
1$:     mov     parm(r1), r0
        bne     2$
        clr     r4
2$:     cmp     r0, #1
        bne     3$
        bis     #1000, r4
3$:     cmp     r0, #22.
        bne     4$
        bic     #1000, r4
4$:     cmp     r0, #7
        bne     5$
        bis     #400, r4
5$:     cmp     r0, #27.
        bne     6$
        bic     #400, r4
6$:     tst     (r1)+
        cmp     r1, #np*2
        bhis    7$
        cmp     r1, parn
        blos    1$
7$:     return

; ----------------------------------------------------------- answers
da0:    tst     cprv                    ; ESC [ c, ESC [ 0 c
        bne     dsr9
        tst     parm
        bne     dsr9
da:     mov     #damsg, r2              ; a VT100 without options
        mov     #7, r1
        br      answer

dsr:    tst     cprv
        bne     dsr9
        mov     parm, r0
        cmp     r0, #5
        beq     dsr5
        cmp     r0, #6
        bne     dsr9
        mov     #10, r1                 ; the cursor's position
        call    room
        bcs     dsr9
        mov     #33, r0
        call    putans
        mov     #'[, r0
        call    putans
        mov     row, r0
        tst     om
        beq     1$
        sub     stb, r0
1$:     call    putnum
        mov     #';, r0
        call    putans
        mov     r3, r0
        call    putnum
        mov     #'R, r0
        jmp     putans
dsr5:   mov     #dsrmsg, r2             ; all is well
        mov     #4, r1
; R1 bytes at R2, if there is room for all of them
answer: call    room
        bcs     dsr9
1$:     movb    (r2)+, r0
        call    putans
        dec     r1
        bne     1$
dsr9:   return

damsg:  .byte   33, '[, '?, '1, ';, '0, 'c
dsrmsg: .byte   33, '[, '0, 'n
        .even

; C clear: the buffer has room for R1 bytes
room:   mov     ansr, r0
        sub     answ, r0
        dec     r0
        bic     #177600, r0
        cmp     r0, r1
        return

; R0 + 1, one or two digits
putnum: inc     r0
        clr     -(sp)
1$:     cmp     r0, #10.
        blo     2$
        sub     #10., r0
        inc     (sp)
        br      1$
2$:     mov     r0, -(sp)
        mov     2(sp), r0
        beq     3$
        add     #'0, r0
        call    putans
3$:     mov     (sp)+, r0
        tst     (sp)+
        add     #'0, r0

putans: mov     r1, -(sp)
        mov     answ, r1
        movb    r0, ansbuf(r1)
        inc     r1
        bic     #177600, r1
        mov     r1, answ
        mov     (sp)+, r1
        return

; ---------------------------------------------------------- variables
map:    .blkw   30.                     ; the first cell of each row
row:    .blkw   1                       ; the cursor's row, 0-29
wrapf:  .blkw   1                       ; the next character goes to a new line
stb:    .blkw   1                       ; the scrolling region
sbb:    .blkw   1
om:     .blkw   1                       ; DECOM
awm:    .blkw   1                       ; DECAWM
vtmod:  .blkw   1                       ; <0> DECCKM, <1> DECKPAM
gset:   .blkw   2                       ; G0, G1: 1 the special graphics
so:     .blkw   1                       ; 1 G1, 0 G0 in use
gfx:    .blkw   1                       ; the one in use
svrow:  .blkw   1                       ; DECSC
svcol:  .blkw   1
svatt:  .blkw   1
svset:  .blkw   1
parm:   .blkw   np                      ; the parameters of a sequence
parn:   .blkw   1                       ;   the last one's index, times 2
cprv:   .blkw   1                       ;   a private marker, an intermediate
cqm:    .blkw   1                       ;   ... and it was a ? before all else
ansr:   .blkw   1                       ; the answers, a ring
answ:   .blkw   1
ansbuf: .blkb   200
tabs:   .blkb   80.                     ; the tab stops
        .blkw   24.
vtstk:
