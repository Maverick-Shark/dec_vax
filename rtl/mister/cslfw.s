; cslfw.s - the firmware of the VAX 8600's console module (vax_csl.v): what
; plays the module's hardware for DEC's console software, which runs on the
; same processor in its other register set (t11.v).
;
;       python3 tools/mkcslfw.py        assembles it into rtl/mister/
;
; It waits for events. Most of them are the console software's accesses to
; the module's registers, which are cells of memory (174000-177777) this
; program fills and reads: what the hardware would have done happens here,
; before the software's next instruction. The parts:
;
;   the PROM            power-up, the bootstrap from the console pack, the
;                       ROM> commands B, D, E and S
;   the PCIs            the console terminal and the EMM's line (the remote
;                       port has no modem)
;   the EMM             the environmental monitoring module's processor: its
;                       registers behind the XXNET frames
;   the Q-bus adapter   and the RLV12 with its RL02 behind it
;   the SDB             the serial diagnostic bus: the clock module, the
;                       micro PC, the memory arrays, the front panel; which
;                       overlay of the console support microcode was loaded
;   CSM                 the console support microcode: the packets through
;                       which the software reads and writes the CPU
;   the CPU             running, halted, stopped; its console registers
;
; Sources: see vax_csl.v. The packets' meanings are those of the console
; program's own requests (V9.11).
;
; SPDX-License-Identifier: BSD-2-Clause

; -------------------------------------------- the module's registers (words)
ev      = 160000                ; events
 ewrite = 1                     ;  a watched cell was written
 eread  = 2                     ;  a watched cell was read
 estop  = 4                     ;  the T-11 stopped
 ems    = 10                    ;  a millisecond
 ectyr  = 20                    ;  a character from the terminal
 ectyt  = 40                    ;  the terminal takes a character
 etx    = 100                   ;  the CPU wrote TXDB or the mask of TXCS
 erx    = 200                   ;  the CPU read RXDB or wrote RXCS
 est    = 400                   ;  the CPU wrote STXCS
 ecrbt  = 1000                  ;  the CPU wrote CRBT
 ehalt  = 2000                  ;  the CPU is halted
 evfree = 4000                  ;  the CPU's console port is free
 edfree = 10000                 ;  the disk is free
 epack  = 20000                 ;  another console pack
evm     = 160002                ; those that wake this program
evwa    = 160004                ; the cell written: address<10:0>
evwd    = 160006                ;   and data
evra    = 160010                ; the cell read
go      = 160012                ; <0> the T-11 runs
irqreg  = 160014                ; its interrupt: <10:8> priority, <7:0> vector
psw0    = 160016                ; its PSW
sdbl    = 160020                ; the last 19 bits the SDB shifted singly
sdbh    = 160022                ;   <2:0> the first three of them
sdsr    = 160024                ; the last two bytes shifted out
sdck    = 160026                ; check sum of the control store's bytes
val     = 160030                ; the CPU's console port: address
vah     = 160032
vdl     = 160034                ;   data
vdh     = 160036
vc      = 160040                ;   space <1:0>, write <2>; the halt code
vgo     = 160042                ;   0 run, 1 one instruction, 2 stop, 4 hold
                                ;   TODR
cty     = 160044                ; the terminal
dlba    = 160046                ; the console pack: the block
dcmd    = 160050                ;   0 read, 1 write; 0 there is one, 1 r/o
vtx     = 160052                ; TXDB, TXCS
vrx     = 160054                ; RXDB, RXCS
vsta    = 160056                ; STXCS: the block; the answer
vstf    = 160060                ;   the function
vstd    = 160062                ; STXDB
panel   = 160064                ; the switches; the lights
toyl    = 160066                ; the time of year
toyh    = 160070
buf     = 161000                ; the block buffer

; ------------------------------------------------- the T-11's registers
cells   = 174000
txdb    = 174000                ; CBUS RAM: from the CPU
txmask  = 174001
stxfn   = 174002                ; STXCS<7:0>
stxblk  = 174003                ;   <23:8>, two bytes
stxans  = 174005                ; to the CPU: STXCS<31:24>
csmans  = 174006                ; CSM's answer, a longword
csmsta  = 174012                ;   and its status
rxdtr   = 174020                ; RXCS<19:16>
rxid    = 174021                ; RXDB<11:8>
rxcar   = 174022                ;   <19:16>
rxdata  = 174023                ;   <7:0>
stxdb   = 174024
csmpkt  = 174026                ; the console's packet to CSM
csmhdr  = 174032                ;   <7> it is there, <6> more follow
txid    = 174033                ; TXCS<11:8>; <7> only the mask was written
txrdy   = 174040                ; <7> TXCS RDY
rxdne   = 174041                ; <7> RXCS DNE
stxrdy  = 174042                ; <7> STXCS RDY
sdbsta  = 174400                ; <6> -DC LO
sdbdat  = 174401
sdbsel  = 174402
sdbcmd  = 174403                ; <2:0> command, <3> TXCS, <4> STXCS interrupts
toydat  = 175000
ctydat  = 175400                ; the PCIs: data, status, mode, command
ctysta  = 175402
ctycmd  = 175406
emmdat  = 175420
emmsta  = 175422
emmcmd  = 175426
mcsr0   = 176040                ; <1> clock interrupts, <3> the map is on
mcsr1   = 176041                ; <4> a request for the CPU
mcsr2   = 176042                ; <6> the CPU is alive
mcsr3   = 176043                ; <6> -AC LO; written: clear the clock
qcsr0   = 176400                ; the Q-bus adapter
qdata   = 176404

memtop  = 1000                  ; the CPU's memory, 32 MB, in units of 64 KB

; ------------------------------------------------------------- memory
escr    = 34000                 ; the E-box scratch pad, 256 longwords
embuf   = 36000                 ; the EMM: a frame from the console
rbuf    = 36200                 ;   its answer
eqbuf   = 36400                 ;   characters on their way, 256 of them
vars    = 37000
stack   = 40000

.       = vars
; the T-11
msreq:  .blkw   1               ; the clock interrupts
rlirq:  .blkw   1               ; the disk interrupts
; the PCIs' mode registers: two each, and which comes next
modes:  .blkw   3
modep:  .blkw   3
; the EMM
emon:   .blkw   1               ; in a frame
emesc:  .blkw   1               ; the next byte is escaped
emp:    .blkw   1               ; where the next byte goes
emend:  .blkw   1
eqh:    .blkw   1               ; the queue: next out, next in
eqt:    .blkw   1
emreg:  .blkb   10              ; its registers: 0 POWREG, 1 MARGEN, 2 MARHILO,
                                ;   4 MISREG, 5 SWREG, 7 RTDREG
empar:  .blkb   154             ; its parameter tables, 8-B
; the Q-bus adapter and the RLV12
qcs:    .blkw   1
rlcs:   .blkw   1
rlba:   .blkw   1
rlda:   .blkw   1
rlmp:   .blkw   1               ; a word count
rlm1:   .blkw   1               ; what reading RLMP gives, first and then
rlm2:   .blkw   1
rlcur:  .blkw   1               ; where the heads are
rlvc:   .blkw   1               ; volume check: another pack, until a reset
bufblk: .blkw   1               ; the block in the buffer (-1: none)
; the SDB
sdbie:  .blkw   1               ; the interrupt enables, as last seen
visb:   .blkw   1               ; the visibility byte loaded
visp:   .blkw   1               ; the front panel's (its channel is its own)
lights: .blkw   1               ; its lights (0: on)
clkon:  .blkw   1               ; the CPU's clock runs
upcl:   .blkw   1               ; the micro PC as it was shifted in
upch:   .blkw   1
upcnew: .blkw   1               ; not yet in upc
upc:    .blkw   1
cksave: .blkw   1               ; the check sum before 1080 was loaded
lastck: .blkw   1
; CSM
csmrun: .blkw   1               ; its loop runs
csmovl: .blkw   1               ; the overlay loaded, times 2
csmph:  .blkw   1               ; the answer has a second part
csmn:   .blkw   1               ; parameters taken, in bytes
csmsum: .blkw   1
csme:   .blkw   1               ; the function's error
csmp:   .blkw   10              ; the parameters
abuf:   .blkw   2               ; the ABus register file
; the CPU
vrun:   .blkw   1               ; it runs
todrh:  .blkw   1               ; TODR stands still (<4>)
vend:

; =============================================================== start
        . = 0
start:  mov     #stack, sp
        clr     @#evm
        clr     @#go
        mov     #vars, r0
1$:     clr     (r0)+
        cmp     r0, #vend
        blo     1$
        mov     #cells, r0
3$:     clr     (r0)+
        tst     r0              ; up to 177776
        bne     3$
        mov     #escr, r0
4$:     clr     (r0)+
        cmp     r0, #embuf
        blo     4$
        mov     #301, @#ctysta  ; the terminal is there, and takes characters
        mov     #1, @#ctysta+10
        mov     #1, @#emmsta
        movb    #160, emreg+4   ; AC LO and DC LO latched (and <6>, always 1)
        movb    #10, emreg+5
        jsr     pc, setmis
        mov     #-1, bufblk
        mov     #322, @#176020  ; the jumpers for the SID, as MFPR gives it:
        mov     #4, @#176022    ; the serial number, 1234
        movb    #7, @#176403    ; the ECO level
        jmp     prom

; ============================================================ the events
loop:   mov     @#ev, r0
        ror     r0              ; a register of the T-11's was written
        bcc     1$
        mov     @#evwa, r1
        mov     @#evwd, r2
        jsr     pc, wrcell
        br      loop
1$:     ror     r0              ;   or read
        bcc     2$
        mov     @#evra, r1
        jsr     pc, rdcell
        br      loop
2$:     ror     r0
        bcc     3$
        jmp     stop
3$:     ror     r0              ; a millisecond
        bcc     4$
        mov     #ems, @#ev
        mov     #1, msreq
        tst     vrun
        beq     10$
        bisb    #100, @#mcsr2   ; the CPU is alive
10$:    jsr     pc, setirq
        br      loop
4$:     mov     @#ev, r0
        bit     @#evm, r0       ; the other events, those that are wanted
        beq     5$
        bic     #17, r0
        jsr     pc, others
        br      loop
5$:     wait
        br      loop

others: mov     #oevs, r3
1$:     bit     (r3), r0
        beq     2$
        bit     (r3), @#evm
        beq     2$
        jmp     @2(r3)
2$:     cmp     (r3)+, (r3)+
        tst     (r3)
        bne     1$
        rts     pc
oevs:   .word   ectyr, ctyrx
        .word   ectyt, ctytx
        .word   etx, vtxev
        .word   erx, vrxev
        .word   est, vstev
        .word   ehalt, halted
        .word   ecrbt, crbt
        .word   epack, newpack
        .word   0

; -------------------------------------------------- a cell was written
; R1 its address<10:0> (<15>: a byte), R2 the data (a byte in both halves)
wrcell: mov     r1, r4
        bic     #174000, r1
        cmp     r1, #2000
        bhis    wrmcsr
        cmp     r1, #1000
        bhis    1$
        cmp     r1, #400
        blo     wrcbus
        jmp     sdb
1$:     cmp     r1, #1400
        bhis    2$
        jmp     toycmd
2$:     jmp     wrpci

wrcbus: cmp     r1, #32
        beq     3$              ; a packet for CSM
        cmp     r1, #12
        beq     4$              ; CSM's answer was taken
        cmp     r1, #40
        beq     1$
        cmp     r1, #41
        beq     2$
        cmp     r1, #42
        bne     9$
        tstb    r2              ; STXCS RDY: the answer for the CPU
        bpl     8$
        mov     @#stxdb, @#vstd
        movb    @#stxans, r0
        mov     r0, @#vsta
        br      8$
1$:     tstb    r2              ; TXCS RDY: a line for the CPU's next byte
        bpl     8$
        jsr     pc, offtx
        br      8$
2$:     tstb    r2              ; RXCS DNE: a byte for the CPU
        bpl     9$
        jmp     offrx
3$:     jmp     csmpak
4$:     jmp     csmnxt
8$:     jmp     setirq
9$:     rts     pc

offtx:  movb    @#txid, r0
        bic     #177760, r0
        mov     r0, @#vtx
        rts     pc
offrx:  movb    @#rxcar, r0     ; <15:12> := the carriers
        asl     r0
        asl     r0
        asl     r0
        asl     r0
        movb    @#rxid, r1
        bic     #177760, r1
        bis     r1, r0
        swab    r0
        clrb    r0
        bisb    @#rxdata, r0
        mov     r0, @#vrx
        rts     pc

wrmcsr: cmp     r1, #2400
        blo     4$
        jmp     qbus
4$:     cmp     r1, #2041
        beq     1$
        cmp     r1, #2043
        beq     2$
        br      setirq          ; MCSR0: the clock interrupts
1$:     bitb    #20, @#mcsr1    ; a request for the CPU
        beq     9$
        tst     vrun
        beq     9$
        cmpb    @#csmpkt, #2
        bne     3$
        clrb    @#csmpkt        ; a service: done
        rts     pc
3$:     mov     #4, r0          ; stop it: it halts, code 11
        bis     todrh, r0
        mov     r0, @#vgo
9$:     rts     pc
2$:     bic     #177437, r2     ; MCSR3: <7:5> is a command
        jsr     pc, setmis      ; and the cell shows AC LO again
        cmp     r2, #340        ;   7: boot the console again
        beq     5$
        cmp     r2, #40         ;   1: the clock interrupt is dismissed
        bne     9$
        clr     msreq
        br      setirq
5$:     jmp     reboot

; ------------------------------------------- the T-11's interrupt request
setirq: tst     msreq
        beq     1$
        bitb    #2, @#mcsr0
        beq     1$
        mov     #3104, @#irqreg ; the clock: 6, vector 104
        rts     pc
1$:     tstb    @#stxrdy        ; the CPU's requests: STXCS
        bmi     2$
        bitb    #20, @#sdbcmd
        beq     2$
        mov     #3114, @#irqreg
        rts     pc
2$:     tstb    @#txrdy         ;   TXCS
        bmi     3$
        bitb    #10, @#sdbcmd
        beq     3$
        mov     #2520, @#irqreg
        rts     pc
3$:     tst     rlirq           ; the disk
        beq     4$
        mov     #2530, @#irqreg
        rts     pc
4$:     mov     #emmsta, r0
        jsr     pc, pciirq
        bcc     5$
        mov     #2534, @#irqreg
        rts     pc
5$:     mov     #ctysta, r0
        jsr     pc, pciirq
        bcc     6$
        mov     #2064, @#irqreg
        rts     pc
6$:     mov     #ctysta+10, r0
        jsr     pc, pciirq
        bcc     7$
        mov     #2060, @#irqreg
        rts     pc
7$:     clr     @#irqreg
        rts     pc

; C := the PCI with its status at (R0) interrupts
pciirq: bit     #2, (r0)        ; a character came, the receiver is on
        beq     1$
        bit     #4, 4(r0)
        bne     2$
1$:     bit     #1, (r0)        ; it takes one, the transmitter is on
        beq     3$
        bit     #1, 4(r0)
        beq     3$
2$:     sec
        rts     pc
3$:     clc
        rts     pc

; ============================================================== the PCIs
; R1 = 1400-1427, R2 the byte
wrpci:  mov     r1, r3
        bic     #177767, r3     ; R3 = 0, 10, 20: the PCI
        bit     #20, r1
        beq     1$
        mov     #20, r3
1$:     bic     #177771, r1     ; R1 = the register
        beq     wrpcid
        cmp     r1, #4
        beq     2$
        cmp     r1, #6
        bne     9$
        movb    r2, ctycmd(r3)  ; the command; the mode registers start again
        clrb    ctycmd+1(r3)
        jsr     pc, pmode0
        br      setirq
2$:     jsr     pc, pmode       ; a mode register
        movb    r2, (r0)
        jsr     pc, pmodex
9$:     rts     pc

; R0 := where the next mode register of PCI R3 is
pmode:  mov     r3, r0
        asr     r0
        asr     r0
        mov     modep(r0), -(sp)
        add     #modes, r0
        add     (sp)+, r0
        rts     pc
; the other one comes next
pmodex: mov     r3, r0
        asr     r0
        asr     r0
        mov     #1, -(sp)
        sub     modep(r0), (sp)
        mov     (sp)+, modep(r0)
        br      pmodec
; the first one comes next
pmode0: mov     r3, r0
        asr     r0
        asr     r0
        clr     modep(r0)
; the cell shows the next one
pmodec: jsr     pc, pmode
        movb    (r0), ctysta+2(r3)
        rts     pc

wrpcid: tst     r3              ; a character
        beq     1$
        cmp     r3, #20
        bne     9$              ; the remote port: nobody there
        mov     r2, r1
        jsr     pc, emmtx
        jsr     pc, emdlv
        jmp     setirq
1$:     mov     r2, @#cty       ; the terminal
        bic     #1, @#ctysta
        bis     #ectyt, @#evm
        jmp     setirq
9$:     rts     pc

ctytx:  bis     #1, @#ctysta    ; the terminal takes another one
        bic     #ectyt, @#evm
        jmp     setirq

ctyrx:  mov     @#cty, r1       ; a character was typed
        movb    r1, @#ctydat
        bis     #2, @#ctysta
        bic     #ectyr, @#evm   ; the next one waits
        jmp     setirq

; a cell was read: only PCI registers are watched
rdcell: mov     r1, r3
        bic     #177767, r3
        bit     #20, r1
        beq     1$
        mov     #20, r3
1$:     bic     #177771, r1
        beq     3$
        cmp     r1, #4
        beq     2$
        cmp     r1, #6
        beq     pmode0
        rts     pc
2$:     br      pmodex
3$:     bic     #2, ctysta(r3)  ; the data: the receiver is empty
        tst     r3
        beq     4$
        jsr     pc, emdlv
        jmp     setirq
4$:     bis     #ectyr, @#evm
        jmp     setirq

; =============================================== the time of year (Am9513)
; Its counters 3 and 4 hold it, in 10 ms: the module's TODR has it already
toycmd: cmp     r1, #1006
        bne     9$
        bic     todrh, #20      ; the console's clock runs: TODR too
        tst     todrh
        beq     1$
        clr     todrh
        clr     @#vgo
1$:     cmpb    r2, #23         ; the hold register of counter 3
        bne     2$
        mov     @#toyl, @#toydat
        rts     pc
2$:     cmpb    r2, #24         ;   and of 4
        bne     9$
        mov     @#toyh, @#toydat
9$:     rts     pc

; ================================================================ the EMM
; The console and the EMM share one pair of wires: the console hears what
; it sends. A frame: 1 (or 2, urgent), to, from, 1, data, check sum (two
; bytes), 4; 0-2, 4 and 20 go as 20 and the byte with 100 set.
; R1 = a character from the console
emmtx:  jsr     pc, eput
        tst     emon
        bne     2$
        cmpb    r1, #1
        beq     1$
        cmpb    r1, #2
        bne     9$
1$:     inc     emon
        clr     emesc
        mov     #embuf, emp
        br      8$
2$:     tst     emesc
        beq     3$
        clr     emesc
        bic     #100, r1
        br      8$
3$:     cmpb    r1, #20
        bne     4$
        inc     emesc
        rts     pc
4$:     cmpb    r1, #4
        bne     8$
        clr     emon            ; the frame's end
        mov     emp, r0
        sub     #2, r0          ; without the check sum
        mov     r0, emend
        cmp     r0, #embuf+4
        blos    9$
        mov     #6, r1          ; received
        jsr     pc, eput
        br      emreq
8$:     cmp     emp, #embuf+177
        bhis    9$
        movb    r1, @emp
        inc     emp
9$:     rts     pc

; R1 = a character for the console
eput:   mov     eqt, r0
        movb    r1, eqbuf(r0)
        incb    eqt
        rts     pc

; the next one to the console, if its receiver is empty. At once: while it
; talks to the EMM the console does nothing else, not even take the CPU's
; characters, and at 9600 baud that was a twentieth of a second
emdlv:  bit     #2, @#emmsta
        bne     9$
        mov     eqh, r0
        cmp     r0, eqt
        beq     9$
        movb    eqbuf(r0), @#emmdat
        incb    eqh
        bis     #2, @#emmsta
9$:     rts     pc

; a request: a list of functions, each with its answer
emreq:  mov     #rbuf, r5
        movb    #1, (r5)+
        movb    embuf+2, (r5)+
        movb    embuf+1, (r5)+
        movb    embuf+3, (r5)+
        mov     #embuf+4, r4
emnext: cmp     r4, emend
        bhis    emrep
        clr     r0
        bisb    (r4)+, r0
        cmp     r0, #6
        bhi     emrep
        movb    r0, (r5)+
        asl     r0
        clr     r1
        bisb    (r4)+, r1       ; R1 = the register, the address, the channel
        jmp     @emfun(r0)
emfun:  .word   emrd, emwr, emset, emclr, empeek, empoke, emadc

emrep:  clr     r2              ; the check sum
        mov     #rbuf, r4
1$:     clr     r0
        bisb    (r4)+, r0
        add     r0, r2
        cmp     r4, r5
        blo     1$
        movb    r2, (r5)+
        swab    r2
        movb    r2, (r5)+
        mov     #26, r1
        jsr     pc, eput
        mov     #rbuf, r4
        movb    (r4)+, r1
        jsr     pc, eput
2$:     clr     r1
        bisb    (r4)+, r1
        cmp     r1, #20
        beq     3$
        cmp     r1, #4
        bhi     4$
        cmp     r1, #3
        beq     4$
3$:     mov     r1, -(sp)
        mov     #20, r1
        jsr     pc, eput
        mov     (sp)+, r1
        bis     #100, r1
4$:     jsr     pc, eput
        cmp     r4, r5
        blo     2$
        mov     #4, r1
        jmp     eput

emrd:   movb    r1, (r5)+       ; read a register
        cmp     r1, #3
        beq     1$
        cmp     r1, #6
        beq     2$
        cmp     r1, #10
        bhis    3$
        movb    emreg(r1), (r5)+
        br      emnext
1$:     jsr     pc, emok
        br      emnext
2$:     movb    emreg, (r5)+    ; all of them
        movb    emreg+1, (r5)+
        movb    emreg+2, (r5)+
        jsr     pc, emok
        movb    emreg+4, (r5)+
        movb    emreg+5, (r5)+
        br      emnext
3$:     cmp     r1, #13
        bne     5$
        jsr     pc, emstat
5$:     jsr     pc, emtab       ; a parameter table: R2 where, R3 its length
        beq     emnext
4$:     movb    (r2)+, (r5)+
        sob     r3, 4$
        jmp     emnext

emwr:   movb    r1, (r5)+       ; write a register
        cmp     r1, #10
        bhis    1$
        movb    (r4)+, r0
        cmp     r1, #7          ; (this one is a delay: RTDREG stays)
        beq     3$
        movb    r0, emreg(r1)
        jsr     pc, setmis
        jmp     emnext
1$:     jsr     pc, emtab
        beq     3$
2$:     movb    (r4)+, (r2)+
        sob     r3, 2$
3$:     jmp     emnext

emset:  movb    r1, (r5)+       ; set bits
        bisb    (r4)+, emreg(r1)
        br      emsc
emclr:  movb    r1, (r5)+       ; clear bits
        bicb    (r4)+, emreg(r1)
emsc:   movb    emreg, r0       ; not all the regulators on: DC LO, and its
        bic     #177700, r0     ; interrupt turned itself off
        cmp     r0, #77
        beq     1$
        bisb    #10, emreg+5
1$:     jsr     pc, setmis
        jmp     emnext

empeek: movb    r1, (r5)+       ; read its memory: 0007 is the PROM's revision,
        movb    (r4)+, r0       ; 66: EDKAX wants that or a later one
        movb    r0, (r5)+
        bne     1$
        cmp     r1, #7
        bne     1$
        movb    #102, (r5)+
        jmp     emnext
1$:     clrb    (r5)+
        jmp     emnext

empoke: movb    r1, (r5)+       ; write its memory: 2007 is RTDREG
        movb    (r4)+, (r5)+
        movb    (r4)+, r0
        cmp     r1, #7
        bne     1$
        movb    r0, emreg+7
1$:     jmp     emnext

; the A/D converter's channels: a magnitude in <7:0>, the channel in <11:8>, the
; sign in <15>. A volt is 36 units in 0-6, 13 in 10 and 12, 14.5 in 11 and 13;
; the thermistors' voltage is negative, 3 * degrees C - 48. A regulator that is
; off gives nothing, a margin is 5 per cent
emadc:  bic     #177760, r1
        mov     r1, r2
        asl     r2
        mov     adtab(r2), r0
        cmp     r1, #7
        bhis    3$
        movb    emreg, r3       ; is it on? (A always is)
        asl     r3
        inc     r3
        bitb    regbit(r1), r3
        bne     1$
        clrb    r0
        br      3$
1$:     bitb    regbit(r1), emreg+1
        beq     3$
        movb    regmrg(r1), r3
        bitb    regbit(r1), emreg+2
        bne     2$
        neg     r3
2$:     add     r3, r0
3$:     movb    r0, (r5)+
        swab    r0
        movb    r0, (r5)+
        jmp     emnext
adtab:  .word   0x00B5, 0x01B5, 0x02B5  ; A, B, C: +5 V
        .word   0x8348, 0x8448          ; D, E: -2 V
        .word   0x85BC, 0x86BC          ; F, H: -5.2 V
        .word   0x0700                  ; the ground current: too small to see
        .word   0x089D, 0x89AE          ; L: +12 V, -12 V
        .word   0x0AC5, 0x8BD9          ; K: +15 V, -15 V
        .word   0x8C12                  ; the air's temperature: in, 22 C,
        .word   0x8D27, 0x8E27, 0x8F2A  ;   and out, 29, 29 and 30 C
regbit: .byte   1, 2, 4, 10, 20, 40, 100
regmrg: .byte   11, 11, 11, 4, 4, 11, 11
        .even

; the last parameter table says how things are: for each regulator its margin
; (<3:2>: 1 low, 3 high) and its state (<1:0>: 0 low, 1 good); the ground
; current; L and K; and the temperatures, 0 when they are good
emstat: mov     r1, -(sp)
        mov     r4, -(sp)
        mov     #empar+122, r2
        movb    emreg, r0       ; those that are on
        asl     r0
        inc     r0
        movb    emreg+1, r1     ; MARGEN
        movb    emreg+2, r3     ; MARHILO
        mov     #7, r4
1$:     clrb    (r2)
        asr     r0
        bcc     2$
        incb    (r2)
2$:     asr     r1
        bcc     3$
        bisb    #4, (r2)
        bit     #1, r3
        beq     3$
        bisb    #10, (r2)
3$:     asr     r3
        inc     r2
        sob     r4, 1$
        clrb    (r2)+
        mov     #4, r4
4$:     movb    #1, (r2)+
        sob     r4, 4$
        mov     (sp)+, r4
        mov     (sp)+, r1
        rts     pc

; MODOK: regulator A, those POWREG turned on, L, K and the two of the arrays
emok:   movb    emreg, r0
        bic     #177700, r0
        asl     r0
        inc     r0
        movb    r0, (r5)+
        movb    #17, (r5)+
        rts     pc

; R1 = a parameter table: R2 := its address, R3 := its length (Z: none)
emtab:  clr     r3
        cmp     r1, #13
        bhi     9$
        sub     #10, r1
        asl     r1
        mov     emtabs(r1), r2
        mov     emtabl(r1), r3
9$:     tst     r3
        rts     pc
emtabs: .word   empar, empar+4, empar+65, empar+122
emtabl: .word   4, 61, 35, 30

; the cells that show MISREG's AC LO and DC LO
setmis: mov     #100, r0
        bitb    #40, emreg+4
        beq     1$
        clr     r0
1$:     movb    r0, @#sdbsta
        mov     #100, r0
        bitb    #20, emreg+4
        beq     2$
        clr     r0
2$:     movb    r0, @#mcsr3
        rts     pc

; ================================================= the Q-bus adapter, RLV12
; QCSR0: <0> the bus is wanted, <1> it is ours until the cycle is over, <2>
; write, <3> read, <4> the interrupt is acknowledged
qbus:   cmp     r1, #2400
        bne     qcycle
        mov     qcs, r0
        bic     #177402, r2
        mov     r0, r3
        bic     #177775, r3
        bis     r2, r3          ; the grant stays
        bit     #1, r2
        beq     1$
        bit     #1, r0
        bne     1$
        bis     #2, r3          ; a new request: granted
1$:     mov     r3, qcs
        movb    r3, @#qcsr0
        bit     #20, r2
        beq     9$
        bit     #20, r0
        bne     9$
        clr     rlirq
        jmp     setirq
9$:     rts     pc

; QADR written: the cycle
qcycle: mov     qcs, r0
        bic     #177774, r0
        cmp     r0, #3
        bne     9$
        bic     #2, qcs
        bicb    #2, @#qcsr0
        mov     r2, r1
        sub     #174400, r1     ; R1 = the RLV12's register
        cmp     r1, #10
        bhi     9$
        bit     #4, qcs
        bne     1$
        cmp     r1, #6
        beq     2$
        mov     rlcs(r1), @#qdata
        rts     pc
2$:     mov     rlm1, @#qdata   ; RLMP: the drive's status or a header
        mov     rlm2, rlm1
        rts     pc
1$:     mov     @#qdata, r2     ; write
        tst     r1
        beq     3$
        cmp     r1, #6
        bhi     9$
        mov     r2, rlcs(r1)
9$:     rts     pc
3$:     bic     #176001, r2     ; RLCS: the function
        bic     #1776, rlcs
        bis     r2, rlcs
        tstb    r2
        bmi     9$              ; without a go

; the RLV12's functions
rlgo:   bic     #176200, rlcs
        mov     rlcs, r0
        bit     #1400, r0       ; only drive 0 is there
        bne     rlerr
        bic     #177761, r0
        cmp     r0, #4
        beq     rlgst
        bit     #1, @#dcmd      ; and it has a pack
        beq     rlerr
        jmp     @rlfun(r0)
rlfun:  .word   rldone, rldone, rlgst, rlseek, rlhdr, rlwr, rlrd, rlrd

rlerr:  bic     #1, rlcs        ; not ready: operation incomplete
        bis     #102200, rlcs
        br      rlint
rldone: bis     #201, rlcs
        tst     rlvc            ; the drive has an error to tell
        beq     rlint
        bis     #140000, rlcs
rlint:  bit     #100, rlcs
        beq     1$
        inc     rlirq
1$:     jmp     setirq

; its status: an RL02, heads out, brushes home, lock on; the head; or no pack
rlgst:  bit     #10, rlda       ; a reset first
        beq     1$
        clr     rlvc
1$:     mov     #210, r0
        bit     #1, @#dcmd
        beq     3$
        mov     rlcur, r0
        bic     #177677, r0
        bis     #235, r0
        bis     rlvc, r0
        bit     #6, @#dcmd
        beq     2$
        bis     #20000, r0      ; write locked
2$:     mov     r0, rlm1
        mov     r0, rlm2
        jmp     rldone
3$:     mov     r0, rlm1
        mov     r0, rlm2
        bic     #1, rlcs
        bis     #200, rlcs
        br      rlint

rlseek: mov     rlda, r0        ; <15:7> how far, <2> in, <4> the head
        mov     r0, r1
        bic     #177, r1
        mov     rlcur, r2
        bic     #177, r2
        bit     #4, r0
        bne     1$
        sub     r1, r2
        bcc     2$
        clr     r2              ; the guard band
        br      2$
1$:     add     r1, r2
        bcc     2$
        mov     #177600, r2
2$:     bit     #20, r0
        beq     3$
        bis     #100, r2
3$:     mov     r2, rlcur
        br      rldone

rlhdr:  mov     rlcur, rlm1     ; a sector's header
        clr     rlm2
        br      rldone

; R1 := the block of RLDA's sector, C := its second half
rlblk:  mov     rlda, r0
        mov     r0, r1
        bic     #77, r1         ; track * 100
        asr     r1
        bic     #100000, r1     ;   * 40
        mov     r1, r2
        asr     r2
        asr     r2              ;   * 10
        add     r2, r1          ;   * 50: 40. sectors
        bic     #177700, r0
        add     r0, r1
        clc
        ror     r1
        rts     pc

rlrd:   jsr     pc, rlblk
        mov     #buf, r4
        bcc     1$
        add     #400, r4
1$:     cmp     r1, bufblk
        beq     2$
        jsr     pc, dskrd
2$:     jsr     pc, rlcnt       ; R3 := the words of this sector
        mov     rlba, r2
3$:     mov     (r4)+, -(sp)
        mtpi    (r2)+
        sob     r3, 3$
        jsr     pc, rlnext
        bne     rlrd
        jmp     rldone

rlwr:   bit     #6, @#dcmd
        bne     rlwerr
1$:     jsr     pc, rlblk
        mov     #buf, r4
        bcc     2$
        add     #400, r4
        br      3$
2$:     cmp     rlmp, #177400   ; all of the block
        blos    4$
3$:     cmp     r1, bufblk
        beq     4$
        jsr     pc, dskrd
4$:     mov     r1, bufblk
        jsr     pc, rlcnt
        mov     rlba, r2
5$:     mfpi    (r2)+
        mov     (sp)+, (r4)+
        sob     r3, 5$
        jsr     pc, rlnext
        beq     6$
        bit     #1, rlda        ; the second half of the block comes next
        bne     1$
6$:     mov     bufblk, @#dlba
        mov     #2, @#dcmd
7$:     bit     #edfree, @#ev
        beq     7$
        tst     rlmp
        bne     1$
        jmp     rldone
rlwerr: bis     #142200, rlcs   ; the drive is write locked: drive error
        jmp     rlint

; R3 := the words left, at most a sector's
rlcnt:  mov     rlmp, r3
        neg     r3
        beq     1$
        cmp     r3, #200
        blos    2$
1$:     mov     #200, r3
2$:     mov     r3, -(sp)
        add     r3, rlmp        ; (R3 comes back below)
        mov     (sp)+, r3
        rts     pc

; the next sector; Z: no words left. R2 = the memory address
rlnext: mov     r2, rlba
        inc     rlda
        mov     rlda, r0        ; after sector 39. the next track (the RT-11
        bic     #177700, r0     ; monitor's bootstrap reads across them)
        cmp     r0, #50
        blo     1$
        add     #30, rlda
1$:     mov     rlda, rlcur
        bic     #77, rlcur
        tst     rlmp
        rts     pc

; read block R1 of the pack into the buffer
dskrd:  mov     r1, bufblk
        mov     r1, @#dlba
        mov     #1, @#dcmd
1$:     bit     #edfree, @#ev
        beq     1$
        rts     pc

newpack: mov    #epack, @#ev    ; another pack, or none
        mov     #-1, bufblk
        mov     #1000, rlvc     ; volume check, a drive error
        bic     #1, rlcs
        bit     #1, @#dcmd
        beq     1$
        inc     rlcs            ; the drive is ready
1$:     bis     #140000, rlcs
        rts     pc

; ================================================ the serial diagnostic bus
; R1 = 402 or 403, R2 = the command in the high byte. Only a byte written to
; 174403 is a command: the interrupt routines put 174402 and 174403 back with
; a word
sdb:    swab    r2
        mov     r2, r0          ; the interrupt enables
        bic     #177747, r0
        cmp     r0, sdbie
        beq     1$
        mov     r0, sdbie
        mov     r2, -(sp)
        jsr     pc, setirq
        mov     (sp)+, r2
1$:     tst     r4
        bpl     9$
        bic     #177770, r2
        clr     r1
        bisb    @#sdbsel, r1
        mov     r1, r3
        asr     r3
        asr     r3
        asr     r3              ; R3 = the channel
        bic     #177770, r1     ; R1 = its control
        cmp     r3, #16
        bne     3$
        jmp     sdecs
3$:     cmp     r3, #7
        bne     4$
        jmp     sdclk
4$:     cmp     r2, #1
        beq     sdin
        cmp     r2, #5
        beq     sdin
        cmp     r2, #4
        bne     9$
        cmp     r3, #34
        beq     2$
        cmp     r1, #3          ; load the visibility byte
        bne     9$
        cmp     r3, #17
        beq     vupc
        cmp     r3, #12
        beq     varr
        cmp     r3, #24
        beq     vtyp
        clr     visb
9$:     rts     pc
; channel 34, the front panel: control 1 sets the lights, 6 loads what comes
; in, with 0 in the data register the switches, else the lights
2$:     cmp     r1, #6
        beq     5$
        cmp     r1, #1
        bne     9$
        mov     @#sdsr, lights
        mov     lights, @#panel
        rts     pc
5$:     movb    @#panel, visp
        tstb    @#sdbdat
        beq     9$
        movb    lights, visp
        comb    visp
        rts     pc

; shift in: eight bits (1), or one by one the low four (5)
sdin:   cmp     r3, #34
        beq     1$
        movb    visb, @#sdbdat
        cmp     r2, #1
        bne     2$
        clr     visb
        rts     pc
1$:     movb    visp, @#sdbdat
2$:     rts     pc

; channel 12: ARRAY AVAIL 0-7. The 32 MB are eight arrays of 4 MB, in slots 1-8,
; as the 8600 was sold with
varr:   jsr     pc, vsel
        clr     visb
        sub     #20, r0
        blo     1$
        cmp     r0, #7
        bhi     1$
        movb    varrt(r0), visb
1$:     rts     pc
varrt:  .byte   200, 0, 40, 40, 200, 200, 20, 220
; channel 24: -ARRAY TYPE 0 and 1 (0 and 1: 4 MB, 1 and 0: 16 MB)
vtyp:   jsr     pc, vsel
        clr     visb
        cmp     r0, #17
        bne     1$
        mov     #2, visb
1$:     rts     pc
; channel 17: the micro PC, a few bits at a time
vupc:   jsr     pc, vsel
        jsr     pc, upcval
        clr     visb
        cmp     r0, #7
        bhi     3$
        asl     r0
        mov     vupct(r0), r3
1$:     tst     (r3)
        beq     3$
        bit     (r3)+, upc
        beq     2$
        bis     (r3), visb
2$:     tst     (r3)+
        br      1$
3$:     rts     pc
vupct:  .word   8$, 1$, 2$, 3$, 4$, 5$, 6$, 7$
1$:     .word   40, 4, 0        ; <5>
2$:     .word   10000, 1, 20, 4, 0      ; <12>, <4>
3$:     .word   4000, 1, 2000, 4, 2, 10, 0      ; <11>, <10>, <1>
4$:     .word   200, 4, 0
5$:     .word   1000, 4, 0
6$:     .word   4, 1, 10, 4, 0
7$:     .word   1, 1, 400, 2, 100, 4    ; <0>, <8>, <6>
8$:     .word   0

; R0 := the signals a visibility byte's select names, 0-37
vsel:   movb    @#sdsr, r0
        mov     r0, r1
        bic     #177770, r0
        bic     #177607, r1
        cmp     r1, #160
        beq     9$
        cmp     r1, #150
        bne     1$
        bis     #10, r0
        rts     pc
1$:     cmp     r1, #130
        bne     2$
        bis     #20, r0
        rts     pc
2$:     bis     #30, r0
9$:     rts     pc

; ------------------------------------------------ channel 7: the clock module
sdclk:  cmp     r2, #6
        beq     1$
        cmp     r2, #4
        beq     3$
        cmp     r2, #1
        beq     4$
        cmp     r2, #5
        bne     9$
4$:     jmp     sdin
1$:     bic     #177774, r1     ; a register: the address, then the data
        cmp     r1, #1
        bne     9$
        mov     @#sdsr, r0
        mov     r0, r1
        swab    r1
        bic     #177760, r1
        cmp     r1, #10
        bne     9$
        bit     #2, r0          ; the clock's control
        beq     2$
        bic     #177674, r0
        cmp     r0, #103
        bne     9$
        tst     clkon
        bne     9$
        inc     clkon
        jmp     csmgo
2$:     clr     clkon
9$:     rts     pc
3$:     tst     r1              ; the visibility byte
        bne     9$
        jsr     pc, vsel
        clr     visb
        cmp     r0, #3
        bhi     5$
        tst     clkon           ; 0-3, <6>: the clock stands
        bne     9$
        mov     #100, visb
        rts     pc
5$:     cmp     r0, #4          ; 4, <4>: -VERSION E (the module is a C, as
        bne     9$              ; the console pack's CDF860.DAT has it)
        mov     #20, visb
        rts     pc

; ------------------------------- channel 16: the E-box control store, micro PC
sdecs:  cmp     r2, #4
        beq     1$
        cmp     r2, #1
        bne     9$
        clrb    @#sdbdat        ; what it holds is not kept
9$:     rts     pc
1$:     cmp     r1, #1
        bne     9$
        cmpb    @#sdsr, #4      ; the control: load the address
        bne     9$
        mov     @#sdbl, upcl
        mov     @#sdbh, r0
        bic     #177770, r0
        mov     r0, upch
        inc     upcnew
        cmp     r0, #4          ; 1080: an overlay begins, or starts there
        bne     9$
        cmp     upcl, #4000
        bne     9$
        mov     @#sdck, cksave
        clr     @#sdck
        rts     pc

; UPC := the micro PC, from its bits in the order they are shifted
upcval: tst     upcnew
        beq     9$
        clr     upcnew
        mov     r0, -(sp)
        mov     upch, r0        ; the first 13 of the 19 bits: to the left
        swab    r0
        asl     r0
        asl     r0
        asl     r0
        asl     r0
        asl     r0              ; <15:13>
        mov     upcl, r1
        asr     r1
        asr     r1
        asr     r1
        bic     #160000, r1
        bis     r1, r0
        clr     upc
        mov     #upcbit, r3
1$:     asl     r0
        bcc     2$
        bis     (r3), upc
2$:     tst     (r3)+
        cmp     r3, #upcbit+32
        blo     1$
        mov     (sp)+, r0
9$:     rts     pc
upcbit: .word   10000, 2000, 400, 100, 20, 4000, 1000, 200, 40, 10, 4, 2, 1

; ====================================================================== CSM
; The CPU's clock starts: which microcode runs? 100D is CSM's start and 0D27
; its loop; 40 and 41 are its initialization, started at 1080
csmgo:  clr     csmph
        clr     csmn
        tst     upcnew
        beq     3$              ; where it was
        cmp     upch, #4
        bne     2$
        cmp     upcl, #1555     ; 100D
        beq     4$
        cmp     upcl, #4000     ; 1080
        bne     1$
        cmp     cksave, #64422  ; 40: it ends in a loop of its own, at 1087
        bne     5$
        clr     upcnew
        mov     #10207, upc
        rts     pc
2$:     cmp     upch, #3
        bne     1$
        cmp     upcl, #22777    ; 0D27
        beq     4$
1$:     clr     csmrun
9$:     rts     pc
3$:     tst     csmrun
        beq     9$
4$:     mov     @#sdck, r1      ; which overlay?
        cmp     r1, lastck
        beq     5$
        mov     r1, lastck
        mov     #ovltab, r0
6$:     cmp     r1, (r0)+
        beq     7$
        cmp     r0, #ovltab+110
        blo     6$
        clr     r0
        br      8$
7$:     sub     #ovltab, r0     ; its number, times 2
8$:     mov     r0, csmovl
5$:     clr     upcnew
        mov     #6447, upc      ; 0D27
        mov     #1, csmrun
        tst     vrun            ; the CPU was running (and hung, it seems)
        beq     9$
        mov     #4, @#vgo
        rts     pc

; the overlays' check sums, 1-36
ovltab: .word   0xACDD, 0xF829, 0x889E, 0xD1D5, 0x65C2, 0x7C6A, 0x5DA2, 0x35A8
        .word   0xA769, 0x2178, 0x75A8, 0xAFBE, 0xCE2F, 0x7274, 0x45D9, 0xC279
        .word   0xCFDE, 0x4589, 0xDB7E, 0xEB84, 0x6D99, 0xE78B, 0x0AF3, 0xE9CC
        .word   0xD0F3, 0x9023, 0x32D7, 0xAD0D, 0x151A, 0x770E, 0x5166, 0x2675
        .word   0x0CF6, 0x49F3, 0x5CBE, 0x12E4
csmtab: .word   csnone
        .word   cs1, cs2, csnone, cs4, csread0, csread0, cs7, csnone    ; 1-8
        .word   cs9, csnone, cs11, cs12, cs13, csread0, cs15, csnone    ; 9-16
        .word   cs17, csnone, cs12, cs20, csnone, cs22, cs23, csread0   ; -24
        .word   cs25, cs26, cs27, cs28, cs29, cs30, cs31, cs32          ; -32
        .word   cs33, cs34, cs35, cs36

; a packet: one longword a time, the last one with a word at most
csmpak: tst     csmrun
        beq     9$
        tst     csmph
        bne     9$
        tstb    @#csmhdr
        bpl     9$
        mov     csmn, r1
        cmp     r1, #14
        bhis    2$
        bitb    #100, @#csmhdr
        beq     1$
        mov     @#csmpkt, csmp(r1)
        mov     @#csmpkt+2, csmp+2(r1)
        add     #4, csmn
        bicb    #200, @#csmhdr
9$:     rts     pc
1$:     tst     @#csmpkt+2
        beq     2$
        mov     @#csmpkt+2, csmp(r1)
        clr     csmp+2(r1)
        add     #4, r1
2$:     bicb    #200, @#csmhdr
3$:     cmp     r1, #14         ; what was not sent is 0
        bhis    4$
        clr     csmp(r1)
        tst     (r1)+
        br      3$
4$:     clr     csmn
        clr     csme
        mov     csmovl, r0
        jsr     pc, @csmtab(r0)
        bcs     5$
        mov     csme, r0        ; no data: the end, or the error
        bne     6$
        mov     #6, r0
6$:     clr     csmsum
        br      csmend
5$:     mov     r1, @#csmans    ; R1, R2 = the answer
        mov     r2, @#csmans+2
        mov     #105, r0
        jsr     pc, addsum
        mov     r0, csmsum
        inc     csmph
        movb    #105, @#csmsta
        rts     pc
; R0 := R0 + the bytes of R1 and R2
addsum: jsr     pc, 1$
        mov     r2, r1
1$:     clr     -(sp)
        movb    r1, (sp)
        add     (sp), r0
        swab    r1
        movb    r1, (sp)
        add     (sp)+, r0
        rts     pc

; the software took an answer's first part: the end
csmnxt: tst     csmph
        beq     9$
        tstb    @#csmsta
        bpl     9$
        clr     csmph
        mov     #5, r0
        br      csmend
9$:     rts     pc
; the answer's end: R0 = the status
csmend: add     r0, csmsum
        movb    csmsum, @#csmans
        clrb    @#csmans+1
        clr     @#csmans+2
        movb    r0, @#csmsta
        rts     pc

; ------------------------------------------------------- the CPU's console port
; R0 = 0 physical memory, 1 virtual, 2 a general register, 3 a processor
; register; R1, R2 = the address. vrd: R1, R2 := the data; vwr: from VDL, VDH
vrd:    mov     r1, @#val
        mov     r2, @#vah
        mov     r0, @#vc
        jsr     pc, vwait
        mov     @#vdl, r1
        mov     @#vdh, r2
        rts     pc
vwr:    mov     r1, @#val
        mov     r2, @#vah
        bis     #4, r0
        mov     r0, @#vc
vwait:  mov     #20000, r0      ; it always answers; not for ever, though
1$:     bit     #evfree, @#ev
        bne     2$
        sob     r0, 1$
        mov     #4, csme
2$:     rts     pc

; ------------------------------------------------------------- the functions
; parameters in CSMP; C set: R1, R2 = the data
csread0: clr    r1              ; registers the core does not have
        clr     r2
        sec
        rts     pc
csnone: clc
        rts     pc

; 4, 7: the E-box scratch pad; 0-E are the CPU's general registers
cs4:    mov     csmp, r1
        bic     #177400, r1
        cmp     r1, #16
        bhi     cs4s
        mov     #2, r0
        clr     r2
        jsr     pc, vrd
        sec
        rts     pc
cs4s:   asl     r1
        asl     r1
        mov     escr+2(r1), r2
        mov     escr(r1), r1
        sec
        rts     pc
cs7:    mov     csmp, r1
        bic     #177400, r1
        mov     r1, r3
        asl     r3
        asl     r3
        mov     csmp+4, escr(r3)
        mov     csmp+6, escr+2(r3)
        cmp     r1, #16
        bhi     1$
        mov     #2, r0
        jmp     csput
1$:     clc
        rts     pc
; write parameter 1 to register R1 of space R0
csput:  clr     r2
        mov     csmp+4, @#vdl
        mov     csmp+6, @#vdh
        jsr     pc, vwr
        clc
        rts     pc

; 15, 17: 1 is the PSL
cs15:   cmp     csmp, #1
        bne     csread0
        mov     #2, r0
        mov     #37, r1
        clr     r2
        jsr     pc, vrd
        sec
        rts     pc
cs17:   cmp     csmp, #1
        bne     csnone
        mov     #2, r0
        mov     #37, r1
        br      csput

; processor registers: R3 = a table of CSM's number, the register's
csipr:  mov     csmp, r1
1$:     tstb    (r3)
        bmi     csnoip
        cmpb    (r3)+, r1
        beq     2$
        inc     r3
        br      1$
2$:     clr     r1
        bisb    (r3), r1
        clr     r2
        mov     #3, r0
        rts     pc
csnoip: tst     (sp)+           ; not one of its registers
        mov     #3, csme
        clc
        rts     pc
csiprr: jsr     pc, csipr       ; read it
        jsr     pc, vrd
        sec
        rts     pc
csiprw: jsr     pc, csipr       ; write it
        br      csput

cs1:    mov     #ipr1, r3
        br      csiprr
cs28:   mov     #ipr1, r3
        br      csiprw
cs25:   mov     #ipr25, r3
        cmp     csmp, #14       ; the SID: the console wrote it into the E-box
        bne     csiprr
        mov     #337, r1        ; scratch pad
        br      cs4s
cs26:   mov     #ipr26, r3
        br      csiprr
cs27:   mov     #ipr27, r3
        br      csiprr
cs33:   mov     #ipr33, r3
        br      csiprr
cs29:   mov     #ipr29, r3
        br      csiprw
cs30:   mov     #ipr30, r3
        br      csiprw
cs31:   mov     #ipr31, r3
        br      csiprw
cs32:   mov     #ipr32, r3
        br      csiprw
cs34:   mov     #ipr33, r3
        bic     #20, csmp       ; 13-17 there, 3-7 here
        br      csiprw
cs35:   mov     #ipr35, r3
        br      csiprw
ipr1:   .byte   0, 0,  1, 1,  2, 2,  3, 3,  4, 4,  6, 10,  7, 11,  10, 20
        .byte   12, 12,  13, 13,  14, 21,  16, 14,  17, 15,  -1, 0
ipr25:  .byte   0, 22,  1, 23,  2, 33,  3, 25,  4, 32,  5, 112,  10, 30
        .byte   11, 101,  15, 102,  -1, 0
ipr26:  .byte   0, 40,  2, 70,  3, 75,  4, 42,  10, 41,  -1, 0
ipr27:  .byte   0, 114,  1, 100,  2, 50,  4, 115,  -1, 0
ipr29:  .byte   0, 22,  1, 23,  2, 24,  3, 25,  4, 31,  10, 30,  -1, 0
ipr30:  .byte   0, 40,  1, 111,  2, 112,  3, 101,  5, 100,  10, 43,  11, 75
        .byte   14, 50,  -1, 0
ipr31:  .byte   0, 70,  1, 71,  2, 72,  4, 102,  10, 110,  -1, 0
ipr32:  .byte   0, 114,  1, 115,  -1, 0
ipr33:  .byte   3, 103,  4, 104,  5, 105,  6, 106,  7, 107,  -1, 0
ipr35:  .byte   0, 33,  1, 42,  -1, 0
        .even

; 9, 11: physical memory; a byte (0), a word (1), a longword (2)
cs9:    jsr     pc, csphys
        jsr     pc, vrd
        cmp     csmp+4, #1
        bhi     2$
        beq     1$
        bic     #177400, r1
1$:     clr     r2
2$:     tst     csme
        bne     3$
        sec
        rts     pc
3$:     clc
        rts     pc
cs11:   mov     csmp+4, @#vdl
        mov     csmp+6, @#vdh
        mov     csmp+10, csmp+4
        jsr     pc, csphys
        jsr     pc, vwr
        clc
        rts     pc
; R1, R2 := the address, R0 := the space with the size in parameter 1
csphys: mov     csmp, r1
        mov     csmp+2, r2
        mov     #2, r0
        sub     csmp+4, r0
        asl     r0
        asl     r0
        asl     r0
        asl     r0
        rts     pc

; 12, 19: a virtual address, to be read or written: its physical address
cs12:   jsr     pc, vatopa
        bcs     1$
        sec
        rts     pc
1$:     clc
        rts     pc

; R1, R2 := the physical address of the virtual one in CSMP; C: CSME says why
; there is none
vatopa: mov     #3, r0          ; MAPEN
        mov     #70, r1
        clr     r2
        jsr     pc, vrd
        ror     r1
        bcs     1$
        mov     csmp, r1        ; no mapping
        mov     csmp+2, r2
        bic     #140000, r2
        clc
        rts     pc
1$:     tst     csmp+2
        bmi     vasys
        ; P0, P1: the PTE is at a system address, PxBR + 4 * VPN
        mov     #10, r3         ; P0BR, P0LR
        bit     #40000, csmp+2
        beq     2$
        mov     #12, r3         ; P1BR, P1LR
2$:     jsr     pc, pteoff      ; R4, R5 := 4 * VPN
        mov     r3, r1
        jsr     pc, chklen
        bcs     vaerr
        mov     r3, r1
        jsr     pc, rdipr
        add     r1, r4
        adc     r5
        add     r2, r5
        mov     csmp, -(sp)     ; that address first
        mov     csmp+2, -(sp)
        mov     r4, csmp
        mov     r5, csmp+2
        jsr     pc, vasys
        mov     (sp)+, csmp+2
        mov     (sp)+, csmp
        bcs     9$
        br      vapte
9$:     rts     pc

; a system address: the PTE is at SBR + 4 * VPN
vasys:  jsr     pc, pteoff
        mov     #14, r1
        jsr     pc, chklen
        bcs     vaerr
        mov     #14, r1
        jsr     pc, rdipr
        add     r4, r1
        adc     r2
        add     r5, r2
; R1, R2 = the PTE's physical address
vapte:  clr     r0
        jsr     pc, vrd
        tst     r2              ; valid?
        bpl     vaerr
        ; PFN<20:0> -> <29:9>
        mov     #11, r0
1$:     asl     r1
        rol     r2
        sob     r0, 1$
        bic     #140000, r2
        mov     csmp, r0
        bic     #177000, r0
        bis     r0, r1
        clc
        rts     pc
vaerr:  mov     #1, csme
        sec
        rts     pc

; R4, R5 := 4 * VPN of the address in CSMP
pteoff: mov     csmp, r4
        mov     csmp+2, r5
        bic     #140000, r5
        mov     #7, r0
1$:     asr     r5
        ror     r4
        sob     r0, 1$
        bic     #3, r4
        rts     pc

; C := 4 * VPN is beyond the length register R1 + 1 (P1: below it)
chklen: mov     r1, -(sp)
        inc     r1
        jsr     pc, rdipr
        asl     r1              ; 4 * the length
        rol     r2
        asl     r1
        rol     r2
        cmp     r5, r2
        blo     1$              ; below
        bhi     2$
        cmp     r4, r1
        blo     1$
2$:     cmp     (sp)+, #12      ; at or above: P1's are there
        beq     3$
4$:     sec
        rts     pc
1$:     cmp     (sp)+, #12
        beq     4$
3$:     clc
        rts     pc

; R1, R2 := processor register R1
rdipr:  mov     #3, r0
        clr     r2
        jmp     vrd

; 13: 64 KB of good memory, from 0 up: the first ones are
cs13:   clr     r3              ; an address in <17:2>, as pattern too
1$:     mov     r3, r1
        clr     r2
        mov     r1, @#vdl
        mov     r1, @#vdh
        com     @#vdh
        clr     r0
        jsr     pc, vwr
        add     #4, r3
        bne     1$
2$:     mov     r3, r1
        clr     r2
        clr     r0
        jsr     pc, vrd
        cmp     r1, r3
        bne     3$
        com     r2
        cmp     r2, r3
        bne     3$
        add     #4, r3
        bne     2$
        jmp     csread0
3$:     mov     #7, csme
        clc
        rts     pc

; 23: the restart parameter block: a page that begins with its own address,
; the restart routine's address and the sum of its first 31 longwords
cs23:   clr     r4              ; R4, R5 = the page
        clr     r5
1$:     mov     r4, r1
        mov     r5, r2
        clr     r0
        jsr     pc, vrd
        cmp     r1, r4
        bne     2$
        cmp     r2, r5
        bne     2$
        jsr     pc, chkrpb
        bcc     3$
2$:     add     #1000, r4
        adc     r5
        cmp     r5, csmp+2
        blo     1$
        cmp     r4, csmp
        blos    1$
        mov     #10, csme
        clc
        rts     pc
3$:     mov     r4, r1
        mov     r5, r2
        sec
        rts     pc
; the page R4, R5: C set if it is not one
chkrpb: mov     r4, r1
        add     #4, r1
        mov     r5, r2
        clr     r0
        jsr     pc, vrd
        bit     #140000, r2     ; a physical address, not 0
        bne     9$
        mov     r1, r0
        bis     r2, r0
        beq     9$
        mov     r4, -(sp)
        mov     r5, -(sp)
        mov     r1, r4
        mov     r2, r5
        clr     -(sp)           ; the sum
        clr     -(sp)
        mov     #37, r3
1$:     mov     r4, r1
        mov     r5, r2
        clr     r0
        jsr     pc, vrd
        add     r1, 2(sp)
        adc     (sp)
        add     r2, (sp)
        add     #4, r4
        adc     r5
        sob     r3, 1$
        mov     (sp)+, r3       ; high
        mov     (sp)+, r0       ; low
        mov     (sp)+, r5
        mov     (sp)+, r4
        mov     r0, -(sp)
        mov     r4, r1
        add     #10, r1
        mov     r5, r2
        clr     r0
        jsr     pc, vrd
        cmp     r1, (sp)+
        bne     9$
        cmp     r2, r3
        bne     9$
        clc
        rts     pc
9$:     sec
        rts     pc

; 20: an entry of the PAMM: the address with its code
cs20:   mov     #3, r0
        mov     #101, r1        ; PAMLOC
        clr     r2
        mov     csmp, @#vdl
        mov     csmp+2, @#vdh
        jsr     pc, vwr
        mov     #3, r0
        mov     #100, r1        ; PAMACC
        clr     r2
        jsr     pc, vrd
        bic     #177740, r1
        mov     csmp+2, r2
        bic     #140017, r2
        sec
        rts     pc

; 22: the ABus adapters' register file, write (5) and read (4). The address goes
; to the adapter its entry in the PAMM names: 30, the first, is the only one
cs22:   jsr     pc, cs20
        cmp     r1, #30
        bne     3$
        cmp     csmp+10, #5
        bne     1$
        mov     csmp+4, abuf
        mov     csmp+6, abuf+2
1$:     mov     abuf, r1
        mov     abuf+2, r2
        sec
        rts     pc
3$:     jmp     csread0

; 36: clear all of memory, 256 KB at a time
cs36:   clr     @#vdl
        clr     @#vdh
        clr     r2
1$:     mov     r2, @#vah
        clr     @#val
        mov     #14, @#vc
2$:     bit     #evfree, @#ev
        beq     2$
        add     #4, r2
        cmp     r2, #memtop
        blo     1$
        jmp     csnone

; 2: the CPU runs, from the PC in the scratch pad. There is no answer
cs2:    mov     #2, r0
        mov     #17, r1
        clr     r2
        mov     escr+270, @#vdl
        mov     escr+272, @#vdh
        jsr     pc, vwr
        mov     #1, r0
        bitb    #20, @#mcsr1    ; the request stands: one instruction
        beq     1$
        mov     #3, r0
1$:     bis     todrh, r0
        mov     r0, -(sp)
        tstb    @#txrdy         ; what the console has offered it stands, even
        bpl     2$              ; if the CPU was initialized meanwhile
        jsr     pc, offtx
2$:     tstb    @#rxdne
        bpl     3$
        jsr     pc, offrx
3$:     mov     (sp)+, @#vgo
        inc     vrun
        clr     csmrun
        mov     #1000, upc
        bisb    #100, @#mcsr2
        bis     #ehalt, @#evm
        tst     (sp)+
        rts     pc

; ================================================================== the CPU
; it halted: CSM runs, with the PC and the halt code in the scratch pad
halted: bic     #ehalt, @#evm
        clr     vrun
        mov     #2, r0
        mov     #17, r1
        clr     r2
        jsr     pc, vrd
        mov     r1, escr+270
        mov     r2, escr+272
        clr     r0
        bisb    @#vc, r0
        beq     2$              ; the OSD loaded a program: the CPU was reset
        cmp     r0, #3          ; a single step ends as a halt request does
        beq     2$
        cmp     r0, #2          ; the bus hung: the 8600's code for that is 0
        bne     1$
        clr     r0
        br      1$
2$:     mov     #21, r0
1$:     mov     r0, escr+1400
        clr     escr+1402
        mov     #1, csmrun
        clr     csmph
        clr     csmn
        mov     #6447, upc
        clr     upcnew
        rts     pc

; TXDB or TXCS's mask written
vtxev:  mov     #etx, @#ev
        mov     @#vtx, r0
        bpl     1$
        movb    r0, @#txdb
        br      2$
1$:     bisb    #200, @#txid
2$:     swab    r0
        bic     #177760, r0
        movb    r0, @#txmask
        bicb    #200, @#txrdy
        jmp     setirq

; RXDB read or RXCS written
vrxev:  mov     #erx, @#ev
        mov     @#vrx, r0
        mov     r0, r1
        bic     #177760, r1
        movb    r1, @#rxdtr
        tstb    r0
        bmi     1$
        bicb    #200, @#rxdne
1$:     rts     pc

; STXCS written
vstev:  mov     #est, @#ev
        mov     @#vstf, r0
        movb    r0, @#stxfn
        mov     @#vsta, r0
        movb    r0, @#stxblk
        swab    r0
        movb    r0, @#stxblk+1
        mov     @#vstd, @#stxdb
        bicb    #200, @#stxrdy
        jmp     setirq

; ================================================================= the PROM
; CRBT: the console boots again, the CPU goes on
crbt:   mov     #ecrbt, @#ev
        tst     (sp)+
        mov     #20, todrh      ; TODR waits for the console's clock
        mov     #20, @#vgo
        br      reboot

; the T-11 stopped: it went to the PROM, or ran a HALT
stop:   mov     #estop, @#ev
        mfpi    pc
        mov     (sp)+, r0
        sub     #2, r0
        cmp     r0, #172000
        beq     prom
        cmp     r0, #172004
        beq     reboot
        mov     #haltms, r1     ; a HALT in its memory
        bic     #7777, r0
        cmp     r0, #160000
        blo     1$
        mov     #trapms, r1     ; or an unexpected interrupt: its vector is the
1$:     jsr     pc, type        ; PROM's
        mov     @#psw0, -(sp)   ; R0-R7, the PSW
        mfpi    pc
        mfpi    sp
        mfpi    r5
        mfpi    r4
        mfpi    r3
        mfpi    r2
        mfpi    r1
        mfpi    r0
        mov     #11, r4
2$:     mov     #40, r0
        jsr     pc, putc
        mov     (sp)+, r1
        jsr     pc, typoct
        sob     r4, 2$
        jmp     romcmd

reboot: clr     @#go
        clr     @#evm
        mov     #rebms, r1
        jsr     pc, type
        br      boot

prom:   clr     @#go
        clr     @#evm
        mov     #17, lights     ; the tests pass: the lights go out
        mov     lights, @#panel
        mov     #promms, r1
        jsr     pc, type
        mov     #5670, r3       ; 3 s for a character from the operator
1$:     mov     #ems, @#ev
2$:     bit     #ectyr, @#ev
        bne     3$
        bit     #ems, @#ev
        beq     2$
        sob     r3, 1$
        br      boot
3$:     tst     @#cty
        jmp     romcmd

; the bootstrap: the pack's first block, at 0
boot:   mov     #epack, @#ev
        bit     #1, @#dcmd
        beq     nopack
        clr     rlvc            ; (a reset of the drive)
        clr     r1
        jsr     pc, dskrd
        cmp     @#buf, #240     ; a NOP, or it is no bootstrap
        bne     noboot
        clrb    @#mcsr0         ; the map is off
        clr     r2
        mov     #buf, r1
        mov     #400, r3
1$:     mov     (r1)+, -(sp)
        mtpi    (r2)+
        sob     r3, 1$
        clr     -(sp)           ; R0 = the drive, R1 = the RLV12's CSR
        mtpi    r0
        mov     #174400, -(sp)
        mtpi    r1
        mov     #2000, -(sp)
        mtpi    sp
        clr     r0
startt: mov     #340, @#psw0    ; start the T-11 at R0
        mov     r0, -(sp)
        mtpi    pc
        clr     msreq
        clr     rlirq
        clr     qcs
        clr     sdbie
        clr     @#qcsr0
        clr     @#irqreg
        bic     #7, @#ctycmd
        bic     #7, @#emmcmd
        clr     emon
        clr     eqh
        clr     eqt
        mov     #1, @#emmsta
        mov     #301, @#ctysta
        mov     #21737, r0      ; everything but ECTYT and EHALT
        tst     vrun
        beq     2$
        bis     #ehalt, r0
2$:     mov     r0, @#evm
        mov     #stack, sp
        mov     #1, @#go
        jmp     loop
nopack: mov     #nopms, r1      ; it waits for one, or for a character
        jsr     pc, type
1$:     bit     #1, @#dcmd
        bne     boot
        bit     #ectyr, @#ev
        beq     1$
        tst     @#cty
        br      romcmd
noboot: mov     #nobms, r1
booterr: jsr    pc, type
        br      romcmd

; ROM> commands: B, D addr data, E addr, S addr
romcmd: mov     #stack, sp
        clr     @#evm
        mov     #romms, r1
        jsr     pc, type
        jsr     pc, getlin
        mov     #embuf, r5
        jsr     pc, skip
        movb    (r5)+, r0
        beq     romcmd
        cmpb    r0, #'B
        beq     boot
        cmpb    r0, #'E
        beq     1$
        cmpb    r0, #'D
        beq     2$
        cmpb    r0, #'S
        beq     3$
4$:     mov     #whatms, r1
        jsr     pc, type
        br      romcmd
3$:     jsr     pc, getnum
        bcs     4$
        bit     #1, r1
        bne     4$
        mov     r1, r0
        br      startt
1$:     jsr     pc, getnum
        bcs     4$
        bic     #1, r1
        mov     r1, r4
        jsr     pc, typoct
        mov     #slasms, r1
        jsr     pc, type
        mfpi    (r4)
        mov     (sp)+, r1
        jsr     pc, typoct
        br      romcmd
2$:     jsr     pc, getnum
        bcs     4$
        bit     #1, r1
        bne     4$
        mov     r1, r4
        jsr     pc, getnum
        bcs     4$
        mov     r1, -(sp)
        mtpi    (r4)
        br      romcmd

; a line from the terminal, into EMBUF
getlin: mov     #embuf, r5
1$:     bit     #ecrbt, @#ev
        beq     6$
        jmp     crbt            ; the CPU boots the console
6$:     bit     #ectyr, @#ev
        beq     1$
        mov     @#cty, r0
        bic     #177600, r0
        cmp     r0, #15
        beq     5$
        cmp     r0, #177
        beq     3$
        cmp     r0, #10
        beq     3$
        cmp     r0, #25
        beq     getlin
        cmp     r0, #40
        blo     1$
        cmp     r0, #'a
        blo     2$
        cmp     r0, #'z
        bhi     2$
        bic     #40, r0
2$:     cmp     r5, #embuf+100
        bhis    1$
        movb    r0, (r5)+
        jsr     pc, putc
        br      1$
3$:     cmp     r5, #embuf
        beq     1$
        dec     r5
        mov     #rubms, r1
        jsr     pc, type
        br      1$
5$:     clrb    (r5)
        mov     #crlfms, r1
        br      type

skip:   cmpb    (r5)+, #40
        beq     skip
        dec     r5
        rts     pc
; R1 := an octal number; C: there is none
getnum: jsr     pc, skip
        clr     r1
        movb    (r5), r0
        beq     2$
1$:     movb    (r5), r0
        sub     #'0, r0
        cmp     r0, #7
        bhi     3$
        asl     r1
        asl     r1
        asl     r1
        bis     r0, r1
        inc     r5
        br      1$
3$:     tstb    (r5)
        beq     4$
        cmpb    (r5), #40
        beq     4$
2$:     sec
        rts     pc
4$:     clc
        rts     pc

typoct: mov     #6, r3          ; R1 in octal
        clr     r0
        asl     r1
        rol     r0
        br      2$
1$:     clr     r0
        asl     r1
        rol     r0
        asl     r1
        rol     r0
        asl     r1
        rol     r0
2$:     add     #'0, r0
        jsr     pc, putc
        sob     r3, 1$
        rts     pc

type:   movb    (r1)+, r0       ; the text at R1
        beq     putcx
        jsr     pc, putc
        br      type
putc:   bit     #ectyt, @#ev
        beq     putc
        mov     r0, @#cty
putcx:  rts     pc

promms: .asciz  <15><12>/PROM V1.0/<15><12><7>
rebms:  .asciz  <15><12>/?Console Reboot Initiated/<15><12>
haltms: .asciz  <15><12>/?T11 HLT/
trapms: .asciz  <15><12>/?Unexpected interrupt/
nopms:  .asciz  <15><12>/?No console pack in the drive/<15><12>
nobms:  .asciz  <15><12>/?The console pack has no bootstrap/
romms:  .asciz  <15><12>/ROM> /
whatms: .asciz  /?/
crlfms: .asciz  <15><12>
slasms: .asciz  | / |
rubms:  .asciz  <10>/ /<10>
        .even
fwend:
