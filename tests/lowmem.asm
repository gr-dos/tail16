; lowmem - run a program with little memory
;
;   lowmem KB PROGRAM.EXT [ARGUMENTS]
;
; Test helper.  Takes all the free memory but KB kilobytes (a decimal
; number), and runs PROGRAM in what is left: its environment and its
; own memory block, a little less than KB kilobytes together.  A .COM
; program finds its stack at the top of that block.  PROGRAM runs with
; standard error sent to standard output, like err2out.  The exit
; status is PROGRAM's, or 255 if it could not be run.
;
; Build: jwasm -bin -Folowmem.com lowmem.asm

        .8086
        .model  tiny
        .code
        org     100h

start:
        cld
        mov     sp, offset stack_top

        ; a .COM program owns all free memory; give back what we do not
        ; use
        mov     bx, offset stack_top + 15
        mov     cl, 4
        shr     bx, cl                  ; paragraphs from the PSP
        mov     ah, 4Ah                 ; resize memory block (ES = PSP)
        int     21h
        jc      fail

        mov     si, 81h
        call    skipb
        xor     bx, bx                  ; BX = KB
num_l:  lodsb
        sub     al, '0'
        cmp     al, 9
        ja      num_x
        xor     ah, ah
        xchg    ax, bx
        mov     dx, 10
        mul     dx
        add     bx, ax
        jmp     num_l
num_x:  dec     si
        mov     cl, 6
        shl     bx, cl                  ; paragraphs to leave
        mov     [keep], bx
        call    skipb

        mov     di, offset progname
name_l: lodsb
        cmp     al, ' '
        je      named
        cmp     al, 9
        je      named
        cmp     al, 0Dh
        je      named
        stosb
        jmp     name_l
named:  dec     si
        mov     byte ptr [di], 0

        ; the rest of the tail, CR-terminated, is PROGRAM's tail
        mov     di, offset tail + 1
        xor     cx, cx
tail_l: lodsb
        cmp     al, 0Dh
        je      tailed
        stosb
        inc     cx
        jmp     tail_l
tailed: stosb
        mov     [tail], cl

        ; the free memory is one block after ours: take its start, so
        ; that its end is what is left
        mov     bx, 0FFFFh
        mov     ah, 48h                 ; fails: BX = the largest block
        int     21h
        sub     bx, [keep]
        jbe     fail
        mov     ah, 48h
        int     21h
        jc      fail

        ; make handle 2 (stderr) refer to the same file as handle 1
        mov     ah, 46h
        mov     bx, 1
        mov     cx, 2
        int     21h

        mov     word ptr [pb_tail + 2], cs
        mov     word ptr [pb_fcb1 + 2], cs
        mov     word ptr [pb_fcb2 + 2], cs
        mov     [save_sp], sp
        mov     dx, offset progname
        mov     bx, offset pblock
        mov     ax, 4B00h               ; load and execute
        int     21h

        ; DOS 2.x keeps only CS:IP across EXEC
        cli
        mov     ax, cs
        mov     ss, ax
        mov     sp, cs:[save_sp]
        sti
        mov     ds, ax
        mov     es, ax
        jc      fail

        mov     ah, 4Dh                 ; AL = PROGRAM's exit status
        int     21h
        mov     ah, 4Ch
        int     21h

fail:   mov     ax, 4CFFh
        int     21h

; skipb: SI past blanks

skipb:  lodsb
        cmp     al, ' '
        je      skipb
        cmp     al, 9
        je      skipb
        dec     si
        ret

keep    dw      0

pblock  dw      0                       ; inherit the environment
pb_tail dw      tail, 0
pb_fcb1 dw      5Ch, 0
pb_fcb2 dw      6Ch, 0

save_sp  dw     0
progname db     128 dup (0)
tail     db     128 dup (0)
         db     256 dup (0)
stack_top label byte

        end     start
