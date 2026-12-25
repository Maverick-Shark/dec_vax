; udafw.s - the firmware of the UDA50 (vax_uda.v): the port, the rings and
; the disk server, for up to four RA disks.
;
;       python3 tools/mkudafw.py        assembles it, with the terminal's
;                                       (vtfw.s), into rtl/mister/
;
; The port (Storage System UNIBUS Port Description):
;
;   initialization  steps 1 to 4 as the document has them: the ring sizes,
;                   the vector, the wrap mode (SA gives back what is written
;                   to it until the next initialization), the interrupts of
;                   steps 1 to 3, the purge/poll test, the test of the DMA
;                   that leaves the communications area zeroed, the burst,
;                   the last failure's message. Step 1 without its bit 15 is
;                   106200 in SA, a communications area that is not there
;                   122240 (UDA50 Service Manual).
;   the rings       descriptors go back with F set, interrupts come when the
;                   command ring stops being full or the response ring being
;                   empty; the port polls the command ring when IP is read
;                   and after each command.
;   purges          asked for, if the host wants them, after each transfer
;                   (and between a transfer and its comparison) that uses a
;                   data path of the adapter: the channel at ringbase - 5, an
;                   interrupt, and nothing goes on until the host writes SA.
;   fatal errors    100000 + the port's codes: 1, 2 a packet, 6, 7 a ring, 11
;                   nobody at the other end (the host access timeout), 12 more
;                   commands than credits, 16 a connection that there is not,
;                   17 the interrupt words, 25 the purge/poll test
;
; The server (MSCP): the minimal disk subset, one command after another in
; the order they came, but the immediate ones - ABORT, GET COMMAND STATUS,
; GET UNIT STATUS, SET CONTROLLER CHARACTERISTICS - at once, even with a
; transfer under way. AVAILABLE, ONLINE, SET UNIT CHARACTERISTICS, ACCESS,
; COMPARE HOST DATA, ERASE, READ, WRITE and REPLACE; COMPARE CONTROLLER DATA,
; FLUSH and DETERMINE ACCESS PATHS do nothing, well. Comparison after a read
; or a write, by the modifier or the unit's flags. Software write protection;
; an image that is read only is a drive with its switch on Write Protect.
; Attention messages when a unit becomes available. 20 commands and an
; immediate one, the UDA50's limit. Error log messages for the host's memory
; errors, the last failure of the port.
;
; The drives: unit n is the drive on port n, there when it has an image, of
; the type whose size is the image's, or the next bigger one: RA80, RA60,
; RA70, RA81, RA82, RA90 or RA92. The image holds the host's blocks in
; order, and nothing else; a shorter one is a drive with fewer of them. The
; replacement control table (RCT), after them, is made up here: no block was
; ever replaced; its first sector, with the volume's serial number and the
; state of a replacement, keeps what is written there while the image is
; mounted, the others are read only. There are no bad blocks, so the host's
; bad block replacement (the UDA50 leaves it to the host) has nothing to do.
; Forced errors are kept for the last sixteen blocks written with one, while
; their images are mounted: an image has no place for them.
;
; The diagnostics protocol (DUP) answers GET DUST STATUS, and refuses
; programs: the UDA50's own diagnostics are for its two bit slice processors.
; Maintenance read and write reach the buffers, as the UDA50's own memory.
;
; Registers: R5 the packet in hand, R4 the unit's or the ring's block; the
; rest are for anybody. The event mask is set by who waits.
;
; SPDX-License-Identifier: BSD-2-Clause

; -------------------------------------------- the hardware's registers
sa      = 100000                ; what the host wrote; what it reads
csr     = 100002                ; events and state
 e.sa   = 1                     ;  the host wrote SA
 e.ip   = 2                     ;  it read IP
 e.ms   = 4                     ;  a millisecond
 e.img  = 10                    ;  another image, <15:12>
 e.dma  = 20                    ;  no DMA is running
 e.blk  = 40                    ;  no transfer of blocks is
 s.irq  = 100                   ;  (written) interrupt the host
 s.nxm  = 200                   ;  the last DMA met nobody
 s.mech = 400                   ;  the mechanics take their time
evm     = 100004                ; who wakes this program
msc     = 100004                ; milliseconds
vecr    = 100006                ; the interrupt vector
szl     = 100006                ; the image's blocks, unit 0's (the others',
dual    = 100010                ; DMA: the Unibus address    40 further on)
szh     = 100010                ;   (<15> the image is read only)
duah    = 100012                ;   its <17:16>, <2> to the host, burst
dmad    = 100014                ;   the address here
dmn     = 100016                ;   words: go; how many are left
blkl    = 100020                ; blocks: the first one
blkh    = 100022
blkc    = 100024                ;   go: drive, <2> write, <3> buffer, <7:4>

; ------------------------------------------------------------- a packet
p.lnk   = 0                     ; the next one of its queue
p.tmp   = 2
p.len   = 4                     ; the envelope: bytes of text
p.ctc   = 6                     ;   credits, type <7:4>, connection <15:8>
p.txt   = 10                    ; the text, up to 56 bytes
p.ref   = 10                    ;   command reference number
p.un    = 14                    ;   unit
p.seq   = 16                    ;   sequence number
p.op    = 20                    ;   opcode, end code
p.flg   = 21                    ;   flags
p.mod   = 22                    ;   modifiers
p.sts   = 22                    ;   status
p.par   = 24                    ;   the parameters
p.bc    = 24                    ;   byte count
p.ba    = 30                    ;   buffer: <17:0> address, <27:24> channel
p.lbn   = 44                    ;   block
p.size  = 100
npkt    = 24.                   ; 21 commands and three of our own
ncred   = 21.

.macro  ash6 x
        asl     x
        asl     x
        asl     x
        asl     x
        asl     x
        asl     x
.endm

; status codes
st.cmd  = 1                     ; invalid command: + 400 x the field's offset
st.abo  = 2
st.ofl  = 3
 so.nv  = 40                    ;   no volume
st.avl  = 4
st.wpr  = 6
 so.sw  = 10000                 ;   software, hardware
 so.hw  = 20000
st.cmp  = 7
st.dat  = 10                    ; forced error
st.hst  = 11
 so.oa  = 40                    ;   odd address, odd count, nobody there
 so.oc  = 100
 so.nxm = 140
so.on   = 400                   ; success, already on line

; ---------------------------------------------------------------- a unit
u.sta   = 0                     ; state
 us.vol = 1                     ;   there is an image
 us.knw = 2                     ;   there is a drive: it had an image
 us.onl = 4                     ;   on line
 us.ro  = 10                    ;   the image is read only
 us.att = 20                    ;   say that it is available
 us.spd = 40                    ;   the host does not want to know
u.flg   = 2                     ; the unit flags the host sets
 uf.cmr = 1
 uf.cmw = 2
 uf.wps = 10000
 uf.wph = 20000
 uf.rmv = 200
u.typ   = 4                     ; its type, in TYPES
u.siz   = 6                     ; the host's blocks
u.num   = 12                    ; its number
u.cyl   = 14                    ; the cylinder the heads are on
u.rct   = 16                    ; the RCT's first sector: 16 words
u.size  = 60

; a type
t.siz   = 0                     ; the host's blocks
t.med   = 4                     ; media type identifier
t.mod   = 10                    ; model
t.trk   = 12                    ; blocks a track
t.grp   = 14                    ; tracks a group (and a cylinder)
t.rct   = 16                    ; blocks of a copy of the RCT
t.cop   = 20                    ; copies <15:8>, RBNs a track <7:0>
t.nrb   = 22                    ; how many RBNs there are
t.rcs   = 24                    ; blocks of all the copies of the RCT
t.cyb   = 26                    ; blocks a cylinder
t.sk1   = 30                    ; a seek of one cylinder, ms
t.st1   = 32                    ;   cylinders a ms more, up to
t.trd   = 34                    ;   a third of the disk
t.ska   = 36                    ;   which takes so long
t.st2   = 40                    ;   and cylinders a ms more from there on
t.lat   = 42                    ; half a rotation, ms
t.size  = 44

; a ring
r.lo    = 0                     ; its base
r.hi    = 2
r.ix    = 4                     ; the descriptor to look at, in bytes
r.msk   = 6                     ; its bytes, less 4
r.ilo   = 10                    ; its interrupt word
r.ihi   = 12

bufa    = 40000                 ; two buffers of sixteen blocks, all of the
bufb    = 60000                 ;   memory's second half
bufsz   = 20000
nfe     = 16.                   ; forced errors remembered

; ----------------------------------------------------------------- start
; here from the power-up, from each write of IP and each initialization of
; the bus
        . = 0
start:  mov     #stk, sp
        mov     #7, @#csr               ; nothing of before counts
        tst     cold
        bne     1$
        inc     cold
        mov     #vtrst, -(sp)           ; the terminal's program, in the other
        mtpi    pc                      ;   set of registers
1$:     mov     #e.blk, @#evm           ; the disk may still be at work
2$:     bit     #e.blk, @#csr
        bne     3$
        wait
        br      2$
3$:     mov     #v0, r0                 ; the variables: zero
4$:     clr     (r0)+
        cmp     r0, #v1
        bne     4$
        clr     r1                      ; all the packets are free
        mov     #pkts, r0
        mov     #npkt, r2
5$:     mov     r1, (r0)
        mov     r0, r1
        add     #p.size, r0
        sob     r2, 5$
        mov     r1, free
        mov     #ncred-1, cred
        mov     #60., hattim
        mov     #units, r4              ; no unit is on line
6$:     bic     #us.onl!us.att!us.spd, (r4)
        clr     u.flg(r4)
        add     #u.size, r4
        cmp     r4, #uniend
        bne     6$

; ------------------------------------------------------- initialization
init:   mov     #4400, @#sa             ; step 1: with the diagnostics
        call    getsa
        mov     r0, step1
        bmi     1$
        mov     #6200, r0               ; its <15> has to be set
        jmp     fatal
1$:     bit     #40000, r0
        beq     3$
2$:     mov     r0, @#sa                ; the wrap mode
        call    getsa
        br      2$
3$:     bic     #177600, r0
        asl     r0
        asl     r0
        mov     r0, vector
        mov     r0, @#vecr
        mov     step1, r0
        swab    r0
        bic     #177400, r0
        bis     #10000, r0
        call    step                    ; step 2: the answer is the low half
        mov     r0, r1                  ;   of the rings' address
        bic     #177776, r1
        mov     r1, purges
        bic     #1, r0
        mov     r0, base
        mov     step1, r0
        bic     #177400, r0
        bis     #20000, r0
        call    step                    ; step 3: the high half
        mov     r0, r1
        bic     #177774, r1
        mov     r1, baseh
        tst     r0
        bpl     6$
        mov     #e.ip, @#csr            ; the purge/poll test: SA is zero, the
        clr     @#sa                    ;   host writes zero and reads IP
        call    getsa
        tst     r0
        beq     4$
        mov     #25, r0
        jmp     fatal
4$:     mov     #e.ip!e.ms!e.img, @#evm
5$:     wait
        call    quiet
        bit     #e.ip, @#csr
        beq     5$
        mov     #e.ip, @#csr

6$:     mov     step1, r0               ; the response ring is at the base
        swab    r0
        mov     #rrsp, r4
        clr     r5
        call    ring
        mov     step1, r0               ; the command ring after it
        swab    r0
        asr     r0
        asr     r0
        asr     r0
        mov     #rcmd, r4
        call    ring
        mov     #2, r1                  ; the words before the base that have
        mov     #rrsp+r.ilo, r4         ;   the interrupts' reasons
        call    before
        mov     #4, r1
        mov     #rcmd+r.ilo, r4
        call    before
        mov     #6, r1
        mov     #purlo, r4
        call    before

        mov     #4, r1                  ; test the DMA and zero all of it: the
        tst     purges                  ;   rings and two words before them,
        beq     7$                      ;   or four
        asl     r1
7$:     add     r1, r5
        mov     #desc, r4
        call    before
        mov     r5, r3
        asr     r3
        mov     #bufa, r2
        mov     r3, r5
8$:     clr     (r2)+
        sob     r5, 8$
        mov     desc, r1
        mov     desc+2, r0
        bis     #4, r0
        mov     #bufa, r2
        call    dma
        bcc     9$
        mov     #22240, r0
        jmp     fatal
9$:     mov     #40145, r0              ; step 4: model 6, microcode 5; with
        call    step                    ;   its interrupt
10$:    mov     r0, r1
        bic     #177403, r1             ; the burst
        ash6    r1
        mov     r1, burst
        bit     #1, r0                  ; GO
        bne     11$
        call    getsa
        br      10$
11$:    clr     @#sa
        bit     #2, r0                  ; the last failure, if wanted
        beq     12$
        call    lastf
12$:    clr     failed

; ----------------------------------------------------------- the server
server: call    poll
        mov     cmdq, r5
        bne     1$
        mov     #e.ip!e.ms!e.img, @#evm
        wait
        br      server
1$:     mov     (r5), cmdq
        mov     r5, busy
        call    exec
        clr     busy
        inc     pollf                   ; the host may have more
        br      server

; shows the step in R0, with an interrupt if wanted; the host's answer in R0
step:   mov     r0, @#sa
        tstb    step1
        bpl     getsa
        call    inter
getsa:  mov     #e.sa!e.ms!e.img, @#evm
1$:     wait
        call    quiet
        bit     #e.sa, @#csr
        beq     1$
        mov     #e.sa, @#csr
        mov     @#sa, r0
        return

; ring R4: 2**R0<2:0> descriptors, R5 bytes after the base; R5 its end
ring:   bic     #177770, r0
        mov     #4, r1
        tst     r0
        beq     2$
1$:     asl     r1
        sob     r0, 1$
2$:     mov     base, r2
        mov     baseh, r0
        add     r5, r2
        adc     r0
        mov     r2, (r4)+
        mov     r0, (r4)+
        clr     (r4)+
        add     r1, r5
        sub     #4, r1
        mov     r1, (r4)
        return

; the address R1 bytes before the base, to (R4)
before: mov     base, r2
        mov     baseh, r0
        sub     r1, r2
        sbc     r0
        bic     #177774, r0
        mov     r2, (r4)+
        mov     r0, (r4)
        return

; a fatal error, R0: SA shows it until the host starts all over
fatal:  mov     #stk, sp
        mov     r0, failed
        bis     #100000, r0
        mov     r0, @#sa
        mov     #e.ms!e.img, @#evm
1$:     wait
        call    quiet
        br      1$

; interrupts the host, if it gave a vector
inter:  tst     vector
        beq     1$
        mov     #s.irq, @#csr
1$:     return

; ------------------------------------------------------------------ DMA
; R3 words between R0'R1 (R0<2> set: to the host) and R2 here; C set if
; somebody did not answer
dma:    bis     burst, r0
        mov     r1, @#dual
        mov     r0, @#duah
        mov     r2, @#dmad
        mov     #e.dma, @#evm
        mov     r3, @#dmn
1$:     wait
        mov     @#csr, r0
        bit     #e.dma, r0
        beq     1$
        aslb    r0                      ; C := s.nxm
        return

; ------------------------------------------------------------- the rings
; reads the descriptor that comes next in ring R4, or the one at R1; N set
; if it is ours
rdesc:  mov     r.ix(r4), r1
desc1:  mov     r.hi(r4), r0
        add     r.lo(r4), r1
        adc     r0
        mov     #desc, r2
        mov     #2, r3
        call    dma
        bcs     1$
        tst     desc+2
        return
1$:     mov     #6, r0
        jmp     fatal

; gives the descriptor in DESC back to the host, with F set, and goes on to
; the next one; an interrupt if the host wants it and the ring was full (of
; commands) or empty (of responses): the descriptor before is ours
rback:  mov     desc+2, -(sp)
        bic     #100000, desc+2
        bis     #40000, desc+2
        mov     r.ix(r4), r1
        add     #2, r1
        mov     r.hi(r4), r0
        add     r.lo(r4), r1
        adc     r0
        bis     #4, r0
        mov     #desc+2, r2
        mov     #1, r3
        call    dma
        bcs     3$
        mov     r.msk(r4), r2
        com     r2
        mov     r.ix(r4), r0
        mov     r0, r1
        add     #4, r0
        bic     r2, r0
        mov     r0, r.ix(r4)
        sub     #4, r1
        bic     r2, r1
        bit     #40000, (sp)+
        beq     2$
        tst     r.msk(r4)               ; the only one of its ring: always
        beq     1$
        call    desc1
        bpl     2$
1$:     mov     #1, desc                ; the reason, and the interrupt
        mov     r.ilo(r4), r1
        mov     r.ihi(r4), r0
        call    wword
        jmp     inter
2$:     return
3$:     mov     #7, r0
        jmp     fatal

; the word in DESC to R0'R1, one of those before the base
wword:  bis     #4, r0
        mov     #desc, r2
        mov     #1, r3
        call    dma
        bcs     1$
        return
1$:     mov     #17, r0
        jmp     fatal

; ------------------------------------------------- what must not wait
; the host: new commands, room for responses; the clock; the images. The
; DMA must be idle
poll:   call    quiet
        call    flush
        call    attent
        bit     #e.ip, @#csr
        beq     1$
        mov     #e.ip, @#csr
        inc     pollf
1$:     tst     pollf
        beq     9$
        clr     pollf
        mov     #rcmd, r4
2$:     call    rdesc
        bpl     9$
        call    getpkt
        bcc     3$
        mov     #12, r0                 ; more commands than credits
        jmp     fatal
3$:     mov     r5, r2                  ; clear it, then the envelope
        add     #p.txt, r2
        mov     #28., r0
4$:     clr     (r2)+
        sob     r0, 4$
        mov     desc, r1
        mov     desc+2, r0
        bic     #1, r1
        bic     #177774, r0
        mov     r1, p.tmp(r5)
        mov     r0, -(sp)
        sub     #4, r1
        sbc     r0
        bic     #177774, r0
        mov     r5, r2
        add     #p.len, r2
        mov     #2, r3
        call    dma
        bcs     8$
        mov     p.tmp(r5), r1           ; the text, as much as fits
        mov     (sp)+, r0
        mov     p.len(r5), r3
        inc     r3
        asr     r3
        beq     6$
        cmp     r3, #28.
        blos    5$
        mov     #28., r3
5$:     mov     r5, r2
        add     #p.txt, r2
        call    dma
        bcs     8$
6$:     call    rback
        inc     outst
        call    accept
        mov     #rcmd, r4
        br      2$
8$:     mov     #1, r0
        jmp     fatal
9$:     return

; the clock and the images
quiet:  bit     #e.img, @#csr
        beq     1$
        call    images
1$:     bit     #e.ms, @#csr
        beq     9$
        mov     #e.ms, @#csr
        inc     mstick
        cmp     mstick, #1000.
        blo     9$
        clr     mstick
        tst     hat                     ; a second: the host has been quiet
        beq     9$
        dec     hat
        bne     9$
        mov     #11, r0
        jmp     fatal
9$:     return

; ------------------------------------------------------------- packets
getpkt: mov     free, r5                ; C set if there is none
        beq     1$
        mov     (r5), free
        clc
        return
1$:     sec
        return

; the packet R5 came from the host: at once, or after the others
accept: clr     hat
        mov     p.ctc(r5), r0
        mov     r0, r1
        bic     #177417, r1             ; its type
        swab    r0
        bic     #177400, r0             ; its connection
        bne     2$
        tst     r1
        bne     5$
        movb    p.op(r5), r0
        beq     1$                      ; (no such command)
        cmp     r0, #4
        bhi     3$
1$:     jmp     mscp
2$:     cmp     r0, #2
        bne     4$
        tst     r1
        bne     5$
        jmp     dup
4$:     cmp     r0, #377
        bne     5$
        cmp     r1, #360
        bne     5$
3$:     clr     (r5)                    ; to the end of the queue
        mov     #cmdq, r0
6$:     tst     (r0)
        beq     7$
        mov     (r0), r0
        br      6$
7$:     mov     r5, (r0)
        return
5$:     mov     #16, r0                 ; there is no such thing here
        jmp     fatal

; does the command R5
exec:   tstb    p.ctc+1(r5)
        beq     mscp
        jmp     maint
mscp:   movb    p.op(r5), r0
        bmi     1$
        cmp     r0, #42
        bhi     1$
        asl     r0
        jmp     @mstab(r0)
1$:     jmp     bad

; sends the packet R5
send:   clr     (r5)
        tst     rspq
        bne     1$
        call    trysnd
        bcc     9$
1$:     mov     #rspq, r0               ; there is no room now
2$:     tst     (r0)
        beq     3$
        mov     (r0), r0
        br      2$
3$:     mov     r5, (r0)
9$:     return

; what is waiting for room
flush:  mov     rspq, r5
        beq     9$
        call    trysnd
        bcs     9$
        br      flush
9$:     return

; gives the packet R5 to the host; C set if it has no room. It leaves the
; queue, if it was in it
trysnd: mov     #rrsp, r4
        call    rdesc
        bpl     8$
        cmp     r5, rspq
        bne     1$
        mov     (r5), rspq
1$:     tstb    p.ctc(r5)               ; credits go with the end messages
        bne     3$
        tstb    p.op(r5)
        bpl     3$
        mov     cred, r0
        cmp     r0, #14.
        blos    2$
        mov     #14., r0
2$:     sub     r0, cred
        inc     r0
        bis     r0, p.ctc(r5)
        dec     outst
3$:     mov     desc, r1
        mov     desc+2, r0
        bic     #1, r1
        bic     #177774, r0
        sub     #4, r1
        sbc     r0
        bic     #177774, r0
        bis     #4, r0
        mov     r5, r2
        add     #p.len, r2
        mov     p.len(r5), r3
        add     #5, r3
        asr     r3
        call    dma
        bcs     7$
sent    = .
        mov     free, (r5)
        mov     r5, free
        tst     outst                   ; nothing left to do: the host has
        bne     4$                      ;   this long to come back
        mov     hattim, hat
4$:     call    rback
        clc
        return
7$:     mov     #2, r0
        jmp     fatal
8$:     sec
        return

; -------------------------------------------------------------- the units
; another image, or none: somebody was at the drive
images: mov     r4, -(sp)
        mov     r5, -(sp)
        mov     #units, r4
        mov     #10000, r5              ; its bit in CSR
1$:     bit     r5, @#csr
        beq     2$
        call    newvol
        mov     r5, @#csr
2$:     add     #u.size, r4
        asl     r5
        bne     1$
        mov     (sp)+, r5
        mov     (sp)+, r4
        return

newvol: bic     #us.vol!us.onl!us.ro!us.att!us.spd, (r4)
        clr     u.flg(r4)
        mov     u.num(r4), r0           ; its forced errors go
        inc     r0
        mov     #ferr, r2
1$:     cmp     r0, (r2)
        bne     2$
        clr     (r2)
2$:     add     #6, r2
        cmp     r2, #ferend
        bne     1$
        mov     u.num(r4), r2           ; its registers
        swab    r2
        asr     r2
        asr     r2
        asr     r2
        mov     szl(r2), r0
        mov     szh(r2), r1
        bpl     3$
        bis     #us.ro, (r4)
        bic     #100000, r1
3$:     mov     r0, u.siz(r4)           ; as many blocks as the image has...
        mov     r1, u.siz+2(r4)
        sub     #17., r0                ; the first type that is as big, but
        sbc     r1                      ;   for a few blocks
        bmi     9$                      ; (nothing)
        bis     #us.vol!us.knw!us.att, (r4)
        mov     #types, r2
4$:     cmp     r1, t.siz+2(r2)
        bne     5$
        cmp     r0, t.siz(r2)
5$:     blo     6$
        add     #t.size, r2
        cmp     r2, #typend
        bne     4$
        sub     #t.size, r2             ; bigger than all of them
6$:     mov     r2, u.typ(r4)
        cmp     u.siz+2(r4), t.siz+2(r2)
        bne     65$
        cmp     u.siz(r4), t.siz(r2)
65$:    blo     66$
        mov     t.siz(r2), u.siz(r4)    ; ... but not more than the type
        mov     t.siz+2(r2), u.siz+2(r4)
66$:    clr     u.cyl(r4)
        mov     r4, r2                  ; the RCT's first sector: the volume's
        add     #u.rct, r2              ;   serial number, no replacement
        mov     u.num(r4), (r2)
        add     #21900., (r2)+
        mov     #15., r0
7$:     clr     (r2)+
        sob     r0, 7$
9$:     return

; the unit of the packet R5: R4 its block, R0 zero; C set if it has no
; volume, or if there is no such drive, and R0 the status
unit:   mov     p.un(r5), r0
        cmp     r0, #3
        bhi     1$
        call    ublk
        bit     #us.knw, (r4)
        beq     1$
        mov     #st.ofl+so.nv, r0
        bit     #us.vol, (r4)
        beq     2$
        clr     r0
        return                          ; (CLR clears C)
1$:     mov     #st.ofl, r0
2$:     sec
        return

ublk:   mov     #units, r4              ; R4 := the block of unit R0
        tst     r0
        beq     2$
1$:     add     #u.size, r4
        sob     r0, 1$
2$:     return

; what GET UNIT STATUS, ONLINE, SET UNIT CHARACTERISTICS and the attention
; message have in common, about the unit R4, to the packet R5; R3 is its
; type then, and R2 at the word after the media type
uinfo:  mov     r5, r2
        add     #p.par, r2
        mov     u.num(r4), (r2)+        ; the port
        mov     u.typ(r4), r3
        mov     u.flg(r4), r0
        bit     #us.ro, (r4)
        beq     1$
        bis     #uf.wph, r0
1$:     cmpb    t.med(r3), #60.         ; an RA60's pack comes out
        bne     2$
        bis     #uf.rmv, r0
2$:     mov     r0, (r2)+
        clr     (r2)+
        clr     (r2)+
        mov     u.num(r4), (r2)         ; the unit identifier: a serial number,
        add     #21900., (r2)+          ;   the model, class 2
        clr     (r2)+
        clr     (r2)+
        mov     t.mod(r3), (r2)+
        mov     t.med(r3), (r2)+
        mov     t.med+2(r3), (r2)+
        return

; the attention messages: units that have become available
attent: tstb    cflags
        bpl     9$
        mov     #units, r4
1$:     bit     #us.att, (r4)
        beq     2$
        call    getpkt
        bcs     9$
        bic     #us.att, (r4)
        call    clrpkt
        mov     u.num(r4), p.un(r5)
        movb    #100, p.op(r5)
        call    uinfo
        mov     #32., p.len(r5)
        mov     r4, -(sp)
        call    send
        mov     (sp)+, r4
2$:     add     #u.size, r4
        cmp     r4, #uniend
        bne     1$
9$:     return

clrpkt: mov     r5, r2                  ; zeros all of the packet
        mov     #p.size/2, r0
1$:     clr     (r2)+
        sob     r0, 1$
        return

; ----------------------------------------------------------- the commands
mstab:  .word   bad, abort, gcs, gus, scc, bad, bad, bad        ; 0
        .word   avail, online, suc, donop, bad, bad, bad, bad   ; 10
        .word   xfer, donop, xfer, donop, repl, bad, bad, bad   ; 20
        .word   bad, bad, bad, bad, bad, bad, bad, bad          ; 30
        .word   xfer, xfer, xfer                                ; 40

bad:    mov     #<10*400>+st.cmd, r0    ; no such command
; the packet cannot be understood: R0 the status
badmsg: clrb    p.op(r5)
        br      short
donop:  clr     r0
; the end messages without parameters
short:  mov     #12., r1

; the end message of the packet R5: R0 the status, R1 bytes of text
endmsg: clrb    p.flg(r5)
endflg: bisb    #200, p.op(r5)
        clr     p.seq(r5)
        mov     r0, p.sts(r5)
        mov     r1, p.len(r5)
        clrb    p.ctc(r5)
        jmp     send

; SET CONTROLLER CHARACTERISTICS
scc:    mov     #<14*400>+st.cmd, r0    ; the version of MSCP
        tst     p.par(r5)
        bne     badmsg
        mov     p.par+2(r5), r0
        bic     #177417, r0
        mov     r0, cflags
        mov     r0, p.par+2(r5)
        mov     p.par+4(r5), r0         ; the host's timeout: 0 none, 10 to
        beq     3$                      ;   255 s
        cmp     r0, #10.
        bhis    2$
        mov     #10., r0
2$:     cmp     r0, #255.
        blos    3$
        mov     #255., r0
3$:     mov     r0, hattim
        mov     r5, r2
        add     #p.par+4, r2
        mov     #60., (r2)+             ; ours
        mov     #<1*400>+5, (r2)+       ; the versions
        call    ctlid
        clr     r0
        mov     #28., r1
        br      endmsg

ctlid:  mov     #8600., (r2)+           ; the controller's identifier: a serial
        clr     (r2)+                   ;   number, the model, class 1
        clr     (r2)+
        mov     #<1*400>+6, (r2)+
        return

; GET UNIT STATUS
gus:    bit     #1, p.mod(r5)
        beq     3$
        mov     p.un(r5), r1            ; the next one that there is, or 0
1$:     cmp     r1, #3
        bhi     2$
        mov     r1, r0
        call    ublk
        bit     #us.knw, (r4)
        bne     25$
        inc     r1
        br      1$
2$:     clr     r1
25$:    mov     r1, p.un(r5)
3$:     call    unit
        bcc     4$
        cmp     r0, #st.ofl
        beq     6$                      ; not there: nothing to tell
        br      5$
4$:     bit     #us.onl, (r4)
        bne     5$
        mov     #st.avl, r0
5$:     mov     r0, -(sp)
        call    uinfo
        mov     u.num(r4), (r2)+        ; (it is not in a shadow set)
        clr     (r2)+
        mov     t.trk(r3), (r2)+        ; the geometry
        mov     t.grp(r3), (r2)+
        mov     #1, (r2)+
        clr     (r2)+                   ; its versions
        mov     t.rct(r3), (r2)+
        mov     t.cop(r3), (r2)+
        mov     (sp)+, r0
6$:     mov     #48., r1
        br      endmsg

; ONLINE
online: call    unit
        bcs     1$
        bit     #us.onl, (r4)
        bne     2$
        bis     #us.onl, (r4)
        bic     #us.att!us.spd, (r4)
        call    uflags
        br      onl1
1$:     cmp     r0, #st.ofl
        beq     onl2
        br      onl1
2$:     mov     #so.on, r0
onl1:   mov     r0, -(sp)
        call    uinfo
        mov     u.num(r4), (r2)+
        clr     (r2)+
        mov     u.siz(r4), (r2)+        ; the unit's size, the volume
        mov     u.siz+2(r4), (r2)+
        mov     u.rct(r4), (r2)+
        clr     (r2)+
        mov     (sp)+, r0
onl2:   mov     #44., r1
        jmp     endmsg

; the flags that the host sets; the write protection only if it says so
uflags: mov     p.par+2(r5), r1
        bic     #177777-uf.cmr-uf.cmw-uf.wps, r1
        bit     #4, p.mod(r5)
        bne     1$
        bic     #uf.wps, r1
        bit     #uf.wps, u.flg(r4)
        beq     1$
        bis     #uf.wps, r1
1$:     mov     r1, u.flg(r4)
        return

; SET UNIT CHARACTERISTICS
suc:    call    unit
        bcs     1$
        mov     #st.avl, r0
        bit     #us.onl, (r4)
        beq     onl1
        clr     r0
        call    uflags
        br      onl1
1$:     cmp     r0, #st.ofl
        beq     onl2
        br      onl1

; AVAILABLE
avail:  call    unit
        bcs     1$
        bic     #us.onl!us.att, (r4)
        clr     u.flg(r4)
        bit     #1, p.mod(r5)           ; spin down: nobody wants to know
        beq     1$
        bis     #us.spd, (r4)
1$:     jmp     short

; REPLACE: the block is as good as ever
repl:   call    unit
        bcs     1$
        mov     #st.avl, r0
        bit     #us.onl, (r4)
        beq     1$
        clr     r0
1$:     jmp     short

; ABORT
abort:  mov     p.par(r5), r1           ; which one
        mov     p.par+2(r5), r2
        mov     busy, r3
        beq     1$
        cmp     r1, p.ref(r3)
        bne     1$
        cmp     r2, p.ref+2(r3)
        bne     1$
        inc     xabort                  ; the one under way: at its next step
        br      9$
1$:     mov     #cmdq, r3               ; or one that waits
2$:     mov     (r3), r0
        beq     9$
        cmp     r1, p.ref(r0)
        bne     3$
        cmp     r2, p.ref+2(r0)
        beq     4$
3$:     mov     r0, r3
        br      2$
4$:     mov     (r0), (r3)
        mov     r5, -(sp)
        mov     r0, r5
        mov     #12., r1
        cmpb    p.op(r5), #20           ; a transfer: nothing of it was done
        blo     5$
        clr     p.bc(r5)
        clr     p.bc+2(r5)
        mov     #32., r1
5$:     mov     #st.abo, r0
        call    endmsg
        mov     (sp)+, r5
9$:     clr     r0
        mov     #16., r1
        jmp     endmsg

; GET COMMAND STATUS: the bytes that a transfer still has to do
gcs:    mov     r5, r2
        add     #p.par, r2
        mov     (r2)+, r0
        mov     (r2)+, r1
        clr     (r2)
        clr     2(r2)
        mov     busy, r3
        beq     1$
        call    gcs1
1$:     mov     #cmdq, r3
2$:     mov     (r3), r3
        beq     3$
        call    gcs1
        br      2$
3$:     clr     r0
        mov     #20., r1
        jmp     endmsg

gcs1:   cmp     r0, p.ref(r3)           ; is it the command R3?
        bne     1$
        cmp     r1, p.ref+2(r3)
        bne     1$
        cmpb    p.op(r3), #20
        blo     1$
        mov     p.bc(r3), (r2)
        mov     p.bc+2(r3), 2(r2)
        cmp     r3, busy
        bne     1$
        sub     done, (r2)
        sbc     2(r2)
        sub     done+2, 2(r2)
1$:     return

; ---------------------------------------------------------- the transfers
; ACCESS (20), ERASE (22), COMPARE HOST DATA (40), READ (41), WRITE (42)
xfer:   clr     xabort
        clr     xflags
        clr     rctb
        clr     done
        clr     done+2
        call    unit
        bcs     xend
        mov     #st.avl, r0
        bit     #us.onl, (r4)
        beq     xend
        mov     u.typ(r4), r3
        cmpb    p.op(r5), #40           ; an even buffer, if it has one
        blo     1$
        mov     #st.hst+so.oa, r0
        bit     #1, p.ba(r5)
        bne     xend
1$:     mov     #st.hst+so.oc, r0
        bit     #1, p.bc(r5)
        bne     xend
        bit     #170000, p.bc+2(r5)
        bne     xbadbc
        mov     p.bc(r5), r1            ; how many blocks they are
        mov     p.bc+2(r5), r2
        add     #511., r1
        adc     r2
        swab    r1
        bic     #177400, r1
        swab    r2
        mov     r2, r0
        bic     #377, r0
        bis     r0, r1
        bic     #177400, r2
        clc
        ror     r2
        ror     r1
        mov     r1, nblk
        mov     r2, nblk+2
        cmp     p.lbn+2(r5), u.siz+2(r4)
        bne     2$
        cmp     p.lbn(r5), u.siz(r4)
2$:     blo     3$
        mov     p.lbn(r5), r1           ; beyond the host's: the RCT
        mov     p.lbn+2(r5), r2
        sub     u.siz(r4), r1
        sbc     r2
        sub     u.siz+2(r4), r2
        bne     xbadlb
        cmp     r1, t.rcs(r3)
        bhis    xbadlb
        cmp     p.bc(r5), #512.         ; a block at a time
        bne     xbadbc
        tst     p.bc+2(r5)
        bne     xbadbc
25$:    cmp     r1, t.rct(r3)           ; (all its copies are the same one)
        blo     27$
        sub     t.rct(r3), r1
        br      25$
27$:    inc     r1
        mov     r1, rctb
        dec     r1
        beq     xgo
        movb    p.op(r5), r0            ; only the first one can be written
        bit     #2, r0
        beq     xgo
        br      xbadlb
3$:     mov     u.siz(r4), r1           ; all of them must be the host's
        mov     u.siz+2(r4), r2
        sub     p.lbn(r5), r1
        sbc     r2
        sub     p.lbn+2(r5), r2
        cmp     r2, nblk+2
        bne     4$
        cmp     r1, nblk
4$:     bhis    xgo
xbadbc: mov     #<14*400>+st.cmd, r0
        br      xend
xbadlb: mov     #<34*400>+st.cmd, r0

; the end of a transfer: R0 the status, DONE the bytes
xend:   mov     done, p.bc(r5)
        mov     done+2, p.bc+2(r5)
        mov     r5, r2
        add     #p.ba, r2
        mov     #8., r1                 ; and no bad block
1$:     clr     (r2)+
        sob     r1, 1$
        movb    xflags, p.flg(r5)
        mov     #32., r1
        jmp     endflg

; may it be written? R0 zero, or the status
wrok:   mov     #st.wpr+so.hw, r0
        bit     #us.ro, (r4)
        bne     1$
        mov     #st.wpr+so.sw, r0
        bit     #uf.wps, u.flg(r4)
        bne     1$
        clr     r0
1$:     tst     r0
        return

; go on: the table of forced errors, then the data
xgo:    mov     p.bc(r5), total
        mov     p.bc+2(r5), total+2
        clr     xforce
        movb    p.op(r5), r0
        bit     #2, r0                  ; ERASE and WRITE
        beq     3$
        call    wrok
        bne     xend
        call    feclr                   ; what was there goes
        call    xferit
        mov     r0, -(sp)
        bne     1$
        bit     #10000, p.mod(r5)       ; the blocks are to give an error
        beq     1$
        call    feset
1$:     mov     (sp)+, r0
        br      xend
3$:     call    felow                   ; reads end with the first of them
        call    xferit
        tst     r0
        bne     xend
        tst     xforce
        beq     xend
        mov     feoff, done             ; it was read, but does not count
        mov     feoff+2, done+2
        mov     #st.dat, r0
        br      xend

; the transfer, its comparison if there is one, twice if that fails, and
; the purges; R0 the status
xferit: clr     r0
        tst     total
        bne     1$
        tst     total+2
        beq     9$
1$:     mov     #2, xtry
2$:     movb    p.op(r5), r0
        cmp     r0, #40
        beq     5$
        call    pass
        mov     r0, -(sp)
        call    purge
        mov     (sp)+, r0
        bne     9$
        movb    p.op(r5), r1            ; is it to be compared?
        cmp     r1, #41
        blo     9$
        mov     u.flg(r4), r2
        cmp     r1, #41
        beq     3$
        asr     r2                      ; (uf.cmw, not uf.cmr)
3$:     bit     #1, r2
        bne     5$
        bit     #40000, p.mod(r5)
        beq     9$
5$:     call    cmpass
        mov     r0, -(sp)
        call    purge
        mov     (sp)+, r0
        cmp     r0, #st.cmp
        bne     9$
        movb    p.op(r5), r1
        cmp     r1, #40
        beq     9$
        dec     xtry
        bne     2$
9$:     return

; the start of a pass: everything from the first byte
pstart: clr     done
        clr     done+2
        mov     p.lbn(r5), dlb
        mov     p.lbn+2(r5), dlb+2
        mov     total, dleft
        mov     total+2, dleft+2
        mov     total, hleft
        mov     total+2, hleft+2
        mov     p.ba(r5), hadr
        mov     p.ba+2(r5), r0
        bic     #177774, r0
        mov     r0, hadr+2
        clr     bsel
        jmp     seek

; one pass of the data, but for a comparison; R0 the status
pass:   call    pstart
        call    check
        bcs     pasend
        movb    p.op(r5), r0
        cmp     r0, #42
        beq     wrpass
        cmp     r0, #22
        beq     erpass

; READ and ACCESS: the disk fills a buffer while the host gets the other
        call    rdnext
1$:     call    dwait
        mov     bsel, cur
        call    more                    ; the next blocks
        beq     2$
        call    other
        call    rdnext
2$:     cmpb    p.op(r5), #20
        beq     3$
        mov     cur, r2
        mov     nbyte(r2), r3
        call    tohost
        bcs     nxmem
3$:     mov     cur, r2
        call    count
        call    check
        bcs     pasend
        call    enough
        bne     1$
        clr     r0
pasend: mov     r0, -(sp)
        call    dwait
        mov     (sp)+, r0
        return

; the host's memory was not there, @#DMN words before the end of what was
; asked for; R2 the buffer's number
nxmem:  mov     nbyte(r2), r1
        asr     r1
        sub     @#dmn, r1
        asl     r1
        add     r1, done
        adc     done+2
        call    hbe
        mov     #st.hst+so.nxm, r0
        br      pasend

; ERASE
erpass: mov     #bufsz, r3              ; whole blocks of zeros
        call    dmin
        add     #511., r3
        bic     #777, r3
        asr     r3
        mov     #bufa, r1
1$:     clr     (r1)+
        sob     r3, 1$
2$:     mov     #bufsz, r3
        call    dmin
        mov     r3, nbyte
        clr     r2
        call    wrnext
        call    dwait
        clr     r2
        call    count
        call    check
        bcs     pasend
        call    enough
        bne     2$
        clr     r0
        return

; WRITE: the disk takes a buffer while the other is filled
wrpass: clr     werr
        clr     r2
        call    frhost
1$:     mov     bsel, r2
        mov     r2, cur
        tst     nbyte(r2)
        beq     4$
        call    wrnext
        call    other
        mov     bsel, r2
        clr     nbyte(r2)
        tst     werr
        bne     2$
        tst     hleft
        bne     15$
        tst     hleft+2
        beq     2$
15$:    call    frhost
2$:     call    dwait
        mov     cur, r2
        call    count
        call    check
        bcs     pasend
        br      1$
4$:     mov     werr, r0
        return

; fills buffer R2 from the host: NBYTE says how much there is to write
frhost: mov     #bufsz, r3
        cmp     hleft+2, #0
        bne     1$
        cmp     hleft, r3
        bhis    1$
        mov     hleft, r3
1$:     mov     r3, nbyte(r2)
        mov     r2, -(sp)
        mov     r3, -(sp)
        mov     hadr, r1
        mov     hadr+2, r0
        mov     bufs(r2), r2
        asr     r3
        call    dma
        bcs     5$
        mov     (sp)+, r3
        call    hadd
        mov     (sp)+, r2
        mov     r3, r0                  ; zeros to the end of the last block
        bic     #177000, r0
        beq     4$
        add     bufs(r2), r3
        sub     #512., r0
        neg     r0
        asr     r0
3$:     clr     (r3)+
        sob     r0, 3$
4$:     return
5$:     mov     (sp)+, r3               ; as many blocks as came whole
        mov     (sp)+, r2
        asr     r3
        sub     @#dmn, r3
        asl     r3
        mov     r3, r1
        bic     #777, r3
        mov     r3, nbyte(r2)
        mov     #st.hst+so.nxm, werr
        jmp     hbe

; R3 bytes of the buffer R2 to the host; C set if it has no memory there
tohost: mov     r2, -(sp)
        mov     r3, -(sp)
        mov     hadr, r1
        mov     hadr+2, r0
        bis     #4, r0
        mov     bufs(r2), r2
        asr     r3
        call    dma
        mov     (sp)+, r3
        mov     (sp)+, r2               ; (MOV leaves C alone)
        bcs     hadd9
hadd:   sub     r3, hleft               ; R3 bytes further
        sbc     hleft+2
        add     r3, hadr
        adc     hadr+2
        bic     #177774, hadr+2
        clc
hadd9:  return

; the bytes of the buffer R2 are done
count:  add     nbyte(r2), done
        adc     done+2
        return
; Z set when all of them are
enough: cmp     done, total
        bne     1$
        cmp     done+2, total+2
1$:     return

more:   tst     dleft                   ; Z set if the disk has no more to do
        bne     1$
        tst     dleft+2
1$:     return
other:  mov     bsel, r0                ; the other buffer
        neg     r0
        add     #2, r0
        mov     r0, bsel
        return

; R3 := the smaller of R3 and the bytes left for the disk
dmin:   tst     dleft+2
        bne     1$
        cmp     dleft, r3
        bhis    1$
        mov     dleft, r3
1$:     return

; the disk begins with the next blocks, into the buffer BSEL
rdnext: mov     #bufsz, r3
        call    dmin
        mov     bsel, r2
        mov     r3, nbyte(r2)
        clr     r1
        br      blocks
; the disk begins to write the buffer R2
wrnext: mov     #4, r1
        mov     nbyte(r2), r3

; blocks between the disk of unit R4 and the buffer R2, R3 bytes; R1 zero, or
; 4 to write
blocks: sub     r3, dleft
        sbc     dleft+2
        tst     rctb
        beq     1$
        jmp     rctblk
1$:     tst     r2
        beq     2$
        bis     #10, r1
2$:     bis     u.num(r4), r1
        mov     dlb, @#blkl
        mov     dlb+2, @#blkh
        add     #511., r3
        swab    r3
        bic     #177400, r3
        asr     r3                      ; so many blocks
        add     r3, dlb
        adc     dlb+2
        dec     r3
        asl     r3
        asl     r3
        asl     r3
        asl     r3
        bis     r3, r1
        mov     r1, @#blkc
        return

; until the disk is done
dwait:  mov     #e.blk, @#evm
1$:     bit     #e.blk, @#csr
        bne     2$
        wait
        br      1$
2$:     return

; between two steps of a transfer: the host's other business. C set if the
; transfer ends here, with the status R0
check:  mov     r4, -(sp)
        mov     r5, -(sp)
        call    poll
        mov     (sp)+, r5
        mov     (sp)+, r4
        mov     #st.abo, r0
        tst     xabort
        bne     1$
        bit     #us.onl, (r4)
        beq     2$
        clc
        return
2$:     call    unit                    ; the image was taken away
        bcs     1$
        mov     #st.avl, r0
1$:     sec
        return

; the comparison of the host's data with the disk's; R0 the status
cmpass: call    pstart
1$:     clr     bsel
        call    rdnext
        mov     nbyte, r3
        mov     r3, nbyte+2
        mov     hadr, r1
        mov     hadr+2, r0
        mov     #bufb, r2
        asr     r3
        call    dma
        bcs     5$
        call    dwait
        mov     nbyte, r3
        call    hadd
        mov     #bufa, r1
        mov     #bufb, r2
        mov     nbyte, r0
        asr     r0
2$:     cmp     (r1)+, (r2)+
        bne     3$
        sob     r0, 2$
        clr     r2
        call    count
        call    check
        bcs     4$
        call    enough
        bne     1$
        clr     r0
4$:     return
3$:     cmpb    -(r1), -(r2)            ; the first byte that is not equal
        cmpb    -(r1), -(r2)
        beq     35$
        dec     r1
35$:    inc     r1
        sub     #bufa, r1
        add     r1, done
        adc     done+2
        mov     #st.cmp, r0
        return
5$:     mov     #2, r2
        jmp     nxmem

; ---------------------------------------------------------------- a purge
; of the adapter's data path, if the transfer used one and the host wants to
; be asked
purge:  tst     purges
        beq     9$
        mov     p.ba+2(r5), r0
        bic     #170377, r0
        beq     9$
        mov     #e.sa, @#csr            ; (what was written before is not it)
        mov     r0, desc
        mov     purlo, r1
        mov     purhi, r0
        call    wword
        call    inter
        call    getsa
9$:     return

; -------------------------------------------- the replacement control table
; block RCTB - 1 of it between the buffer R2 and the disk R4; R1 as in BLOCKS
rctblk: mov     rctb, r0
        mov     bufs(r2), r2
        tst     r1
        beq     2$
        add     #u.rct, r4              ; written: the first one's data stay
        mov     #16., r0
1$:     mov     (r2)+, (r4)+
        sob     r0, 1$
        sub     #u.rct+32., r4
        return
2$:     mov     r2, r1
        mov     #256., r3
3$:     clr     (r1)+
        sob     r3, 3$
        dec     r0
        bne     5$
        add     #u.rct, r4
        mov     #16., r0
4$:     mov     (r4)+, (r2)+
        sob     r0, 4$
        sub     #u.rct+32., r4
        return
5$:     dec     r0                      ; the second: a replaced block's data
        beq     9$
        dec     r0                      ; the others: 128 RBNs each, none of
        mov     u.typ(r4), r3           ;   them used, then null entries
        mov     t.nrb(r3), r3
        mov     r3, r1
        swab    r1
        bic     #177400, r1
        asl     r1
        tstb    r3
        bpl     55$
        inc     r1
55$:    cmp     r0, r1                  ; so many blocks are full of RBNs
        blo     9$
        bne     6$
        bic     #177600, r3             ; ... and in the next one, so many
        asl     r3
        asl     r3
        br      7$
6$:     clr     r3
7$:     add     r3, r2                  ; R3 bytes of descriptors
        sub     #512., r3
        neg     r3
        asr     r3
        asr     r3
8$:     clr     (r2)+
        mov     #100000, (r2)+
        sob     r3, 8$
9$:     return

; -------------------------------------------------------- forced errors
; is the block at (R2), of the table, one of the packet R5's? C set, and
; R1'R0 which one
fein:   mov     p.un(r5), r0
        inc     r0
        cmp     r0, (r2)
        bne     2$
        mov     2(r2), r0
        mov     4(r2), r1
        sub     p.lbn(r5), r0
        sbc     r1
        sub     p.lbn+2(r5), r1
        cmp     r1, nblk+2
        bne     1$
        cmp     r0, nblk
1$:     return
2$:     clc
        return

feclr:  mov     #ferr, r2               ; the packet's blocks leave the table
1$:     call    fein
        bcc     2$
        clr     (r2)
2$:     add     #6, r2
        cmp     r2, #ferend
        bne     1$
        return

feset:  mov     nblk, r3                ; they go in: to a free place, or to
        beq     9$                      ;   that of the oldest
        mov     p.lbn(r5), r0
        mov     p.lbn+2(r5), r1
1$:     mov     #ferr, r2
2$:     tst     (r2)
        beq     4$
        add     #6, r2
        cmp     r2, #ferend
        bne     2$
        mov     feptr, r2
        add     #6, r2
        cmp     r2, #nfe*6
        blo     3$
        clr     r2
3$:     mov     r2, feptr
        add     #ferr, r2
4$:     mov     p.un(r5), (r2)
        inc     (r2)+
        mov     r0, (r2)+
        mov     r1, (r2)
        add     #1, r0
        adc     r1
        sob     r3, 1$
9$:     return

; a read goes as far as the first of them (XFORCE set, FEOFF which one)
felow:  mov     nblk, feoff
        mov     nblk+2, feoff+2
        mov     #ferr, r2
1$:     call    fein
        bcc     3$
        cmp     r1, feoff+2
        bne     2$
        cmp     r0, feoff
2$:     bhis    3$
        mov     r0, feoff
        mov     r1, feoff+2
        inc     xforce
3$:     add     #6, r2
        cmp     r2, #ferend
        bne     1$
        tst     xforce
        beq     9$
        mov     feoff, r0               ; the bytes before it
        mov     feoff+2, r1
        swab    r1
        bic     #377, r1
        swab    r0
        mov     r0, r2
        bic     #177400, r2
        bis     r2, r1
        bic     #377, r0
        asl     r0
        rol     r1
        mov     r0, feoff
        mov     r1, feoff+2
        add     #512., r0               ; ... and its own, if they are wanted
        adc     r1
        cmp     r1, total+2
        bne     4$
        cmp     r0, total
4$:     bhis    9$
        mov     r0, total
        mov     r1, total+2
9$:     return

; --------------------------------------------------- error log messages
; the host's memory, R1 bytes after HADR
hbe:    mov     r5, -(sp)
        mov     r4, -(sp)
        bit     #20, cflags             ; are they wanted?
        beq     9$
        mov     r5, r4
        call    getpkt
        bcs     9$
        call    clrpkt
        mov     p.ref(r4), p.ref(r5)
        mov     p.ref+2(r4), p.ref+2(r5)
        mov     p.un(r4), p.un(r5)
        mov     #<1*400>+1, p.op(r5)    ; format 1, no sequence numbers
        mov     #st.hst+so.nxm, p.sts(r5)
        mov     r5, r2
        add     #p.par, r2
        call    ctlid
        mov     #<1*400>+5, (r2)+
        clr     (r2)+
        mov     hadr+2, r0
        add     hadr, r1
        adc     r0
        mov     r1, (r2)+
        mov     r0, (r2)
        mov     #28., p.len(r5)
        mov     #20, p.ctc(r5)          ; a datagram
        call    send
        movb    #40, xflags
9$:     mov     (sp)+, r4
        mov     (sp)+, r5
        return

; the last failure of the port
lastf:  tst     failed
        beq     9$
        call    getpkt
        call    clrpkt
        mov     #<1*400>+0, p.op(r5)    ; format 0
        mov     #12, p.sts(r5)          ; a controller error
        mov     r5, r2
        add     #p.par, r2
        call    ctlid
        mov     #<1*400>+5, (r2)+
        mov     failed, (r2)
        mov     #24., p.len(r5)
        mov     #<377*400>+20, p.ctc(r5)
        call    send
9$:     return

; ------------------------------------------ the diagnostics protocol (DUP)
dup:    movb    p.op(r5), r0
        mov     r5, r2
        add     #p.par, r2
        dec     r0
        beq     1$
        mov     #3, r1                  ; EXECUTE SUPPLIED PROGRAM: there is
        dec     r0                      ;   nowhere to run it
        beq     2$
        inc     r1                      ; EXECUTE LOCAL PROGRAM: there is none
        dec     r0
        beq     2$
        mov     #1, r1
2$:     mov     r1, r0
        jmp     short
1$:     mov     #"U5, (r2)+             ; GET DUST STATUS: the programs are
        mov     #<4*400>+'2, (r2)+      ;   "U52"s, and it takes none
        clr     (r2)+
        clr     (r2)+
        clr     (r2)+
        clr     r0
        mov     #22., r1
        jmp     endmsg

; ------------------------------------------------ maintenance messages
; read (30) and write (31) of the controller's memory, its region 1: the
; buffers. (The text's last two longwords are the region and the offset.)
maint:  clr     xflags
        clr     done
        clr     done+2
        movb    p.op(r5), r0
        bic     #1, r0
        cmp     r0, #30
        bne     8$
        mov     p.ba(r5), hadr
        mov     p.ba+2(r5), r0
        bic     #177774, r0
        mov     r0, hadr+2
        mov     p.lbn+4(r5), r2         ; where, and how much of it there is
        bic     #140001, r2
        mov     #2*bufsz, r3
        sub     r2, r3
        tst     p.bc+2(r5)
        bne     1$
        cmp     p.bc(r5), r3
        bhis    1$
        mov     p.bc(r5), r3
1$:     mov     r3, done
        beq     3$
        add     #bufa, r2
        mov     hadr, r1
        mov     hadr+2, r0
        bitb    #1, p.op(r5)
        beq     2$
        inc     r3                      ; written: the byte after an odd one
        asr     r3                      ;   comes too
        call    dma
        bcs     4$
        br      3$
2$:     bis     #4, r0                  ; read: it must not go
        asr     r3
        call    dma
        bcs     4$
        mov     done, r3
        bit     #1, r3
        beq     3$
        dec     r3                      ; the last byte, into the host's word
        add     r3, r2
        mov     r2, -(sp)
        mov     hadr+2, r0
        add     r3, r1
        adc     r0
        mov     r0, -(sp)
        mov     #desc, r2
        mov     #1, r3
        call    dma
        mov     (sp)+, r0               ; (MOV and MOVB leave C alone)
        movb    @(sp)+, desc
        bcs     4$
        bis     #4, r0
        call    dma
        bcs     4$
3$:     call    purge
        mov     done, p.bc(r5)
        clr     r0
        mov     #16., r1
        jmp     endmsg
4$:     clr     r1
        call    hbe
        mov     #st.hst+so.nxm, r0
        clr     p.bc(r5)
        mov     #16., r1
        jmp     endmsg
8$:     jmp     bad

; ------------------------------------------------------- the mechanics
; with the OSD's speed at the real machine's: the heads go to the cylinder of
; the first block, and half a rotation goes by, on average. The host's other
; business goes on meanwhile
seek:   bit     #s.mech, @#csr
        beq     9$
        mov     u.typ(r4), r3
        mov     dlb, r2                 ; R2 := the cylinder: its block by
        mov     dlb+2, r1               ;   their size
        mov     #16., r0
1$:     asl     r2
        rol     r1
        cmp     r1, t.cyb(r3)
        blo     2$
        sub     t.cyb(r3), r1
        inc     r2
2$:     sob     r0, 1$
        mov     u.cyl(r4), r1           ; how far it is
        mov     r2, u.cyl(r4)
        sub     r2, r1
        beq     6$                      ; (R0 is zero)
        bpl     3$
        neg     r1
3$:     mov     t.sk1(r3), r0           ; the first third of the way is slower
        mov     t.st1(r3), r2
        cmp     r1, t.trd(r3)
        blo     4$
        sub     t.trd(r3), r1
        mov     t.ska(r3), r0
        mov     t.st2(r3), r2
4$:     sub     r2, r1
        blo     6$
        inc     r0
        br      4$
6$:     add     t.lat(r3), r0
        mov     r0, stime
        mov     @#msc, sfrom
7$:     mov     r4, -(sp)
        mov     r5, -(sp)
        call    poll
        mov     (sp)+, r5
        mov     (sp)+, r4
        tst     xabort
        bne     9$
        mov     @#msc, r0
        sub     sfrom, r0
        cmp     r0, stime
        bhis    9$
        mov     #e.ip!e.ms!e.img, @#evm
        wait
        br      7$
9$:     return

; ---------------------------------------------------------- the drives
.macro  drive siz, mhi, mlo, mod, trk, grp, rct, cop, nrb, cyl, sk1, ska, skm, lat
        .word   siz&177777, siz/65536., mlo, mhi, <2*400>+mod, trk, grp, rct
        .word   <cop*400>+1, nrb, rct*cop, trk*grp
        .word   sk1, cyl/3/<ska-sk1>, cyl/3, ska, cyl*2/3/<skm-ska>, lat
.endm
types:
        drive   237212., 0x2564, 0x1050,  1., 31., 14.,  806., 4.,  7652.,  546., 6., 25., 50., 8.      ; RA80
        drive   400176., 0x22A4, 0x103C,  4., 42.,  4.,  504., 4.,  9528., 2382., 7., 42., 75., 8.      ; RA60
        drive   547041., 0x2564, 0x1046, 18., 33., 11.,  198., 7., 16577., 1507., 6., 21., 38., 7.      ; RA70
        drive   891072., 0x2564, 0x1051,  5., 51., 14., 1428., 4., 17472., 1248., 7., 28., 50., 8.      ; RA81
        drive  1216665., 0x2564, 0x1052, 11., 57., 15.,  855., 4., 21345., 1423., 6., 24., 45., 8.      ; RA82
        drive  2376153., 0x2564, 0x105A, 19., 69., 13.,  897., 2., 34437., 2649., 5., 18., 32., 8.      ; RA90
        drive  2940951., 0x2564, 0x105C, 29., 73., 13.,  949., 2., 40287., 3099., 3., 16., 29., 9.      ; RA92
typend:

bufs:   .word   bufa, bufb

        .include "vtfw.s"

; ---------------------------------------------------------- variables
units:  .word   0, 0, types, 0, 0, 0
        .blkw   <u.size/2>-6
        .word   0, 0, types, 0, 0, 1
        .blkw   <u.size/2>-6
        .word   0, 0, types, 0, 0, 2
        .blkw   <u.size/2>-6
        .word   0, 0, types, 0, 0, 3
        .blkw   <u.size/2>-6
uniend:
cold:   .word   0                       ; not the power-up any more
failed: .word   0                       ; the last fatal error
ferr:   .blkw   nfe*3                   ; forced errors: unit + 1, block
ferend:
v0:                                     ; from here on, zero at each start
feptr:  .blkw   1                       ; the one replaced last, x 6
step1:  .blkw   1                       ; the host's answer to step 1
vector: .blkw   1
purges: .blkw   1                       ; the host wants to be asked for them
base:   .blkw   1                       ; the rings' address
baseh:  .blkw   1
burst:  .blkw   1
rrsp:   .blkw   6                       ; the ring of responses
rcmd:   .blkw   6                       ; the ring of commands
purlo:  .blkw   1                       ; the word of the purges
purhi:  .blkw   1
desc:   .blkw   2                       ; a descriptor, on its way
free:   .blkw   1                       ; the packets that nobody uses
cmdq:   .blkw   1                       ; the commands that wait
rspq:   .blkw   1                       ; the responses that wait for room
busy:   .blkw   1                       ; the command under way
pollf:  .blkw   1                       ; look at the command ring
cred:   .blkw   1                       ; credits the host has not got yet
outst:  .blkw   1                       ; commands not answered yet
cflags: .blkw   1                       ; the controller's flags
hattim: .blkw   1                       ; how long the host may be quiet, s
hat:    .blkw   1                       ;   and what is left of it
mstick: .blkw   1
xabort: .blkw   1                       ; the transfer under way: it is to end
xflags: .blkw   1                       ;   its end message's flags
xforce: .blkw   1                       ;   it ends with a forced error
feoff:  .blkw   2                       ;     here
xtry:   .blkw   1                       ;   how often it may be tried
werr:   .blkw   1                       ;   the host's memory failed
rctb:   .blkw   1                       ;   a block of the RCT, + 1
nblk:   .blkw   2                       ;   its blocks
total:  .blkw   2                       ;   its bytes
done:   .blkw   2                       ;   those done
dlb:    .blkw   2                       ;   the disk's next block
dleft:  .blkw   2                       ;     and bytes to go
hadr:   .blkw   2                       ;   the host's next byte
hleft:  .blkw   2                       ;     and bytes to go
nbyte:  .blkw   2                       ;   the bytes in each buffer
bsel:   .blkw   1                       ;   the buffer for the disk (0, 2)
cur:    .blkw   1                       ;   the one for the host
stime:  .blkw   1                       ;   the drive's mechanics: so many ms
sfrom:  .blkw   1                       ;     from here on
v1:
pkts:   .blkw   npkt*p.size/2
        .blkw   64.
stk:
