; err2out - run a program with its standard error sent to standard output
;
;   err2out PROGRAM.EXT [ARGUMENTS]
;
; Test helper.  DOS shells cannot redirect standard error, so the tests
; run "err2out tail.com ARGS >file" to capture both streams.  The rest
; of the command tail, starting with the blank before ARGUMENTS, is
; passed to PROGRAM unchanged.  The exit status is PROGRAM's, or 255 if
; it could not be run.
;
; Build: jwasm -bin -Foerr2out.com err2out.asm

        .8086
        .model  tiny
        .code
        org     100h

start:
        mov     sp, offset stack_top

        ; a .COM program owns all free memory; give back what we do not
        ; use so that there is room to run PROGRAM
        mov     bx, offset stack_top + 15
        mov     cl, 4
        shr     bx, cl                  ; paragraphs from the PSP
        mov     ah, 4Ah                 ; resize memory block (ES = PSP)
        int     21h
        jc      fail

        ; PROGRAM is the first blank-delimited word of the command tail
        mov     si, 81h
        mov     cl, ds:[80h]
        xor     ch, ch
skip:   jcxz    fail
        lodsb
        dec     cx
        cmp     al, ' '
        je      skip
        cmp     al, 9
        je      skip
        dec     si
        inc     cx
        mov     di, offset progname
name_l: jcxz    named
        lodsb
        cmp     al, ' '
        je      blank
        cmp     al, 9
        je      blank
        stosb
        dec     cx
        jmp     name_l
blank:  dec     si
named:  mov     byte ptr [di], 0

        ; the rest of the tail, CR-terminated, is PROGRAM's tail
        mov     di, offset tail
        mov     al, cl
        stosb
        rep     movsb
        mov     al, 0Dh
        stosb

        ; make handle 2 (stderr) refer to the same file as handle 1
        mov     ah, 46h
        mov     bx, 1
        mov     cx, 2
        int     21h
        jc      fail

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
