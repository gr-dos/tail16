; fault - run a program with one of its DOS calls made to fail
;
;   fault AHAL N MODE PROGRAM.EXT [ARGUMENTS]
;
; Test helper.  AHAL is four hexadecimal digits, the INT 21h function
; (AH) and subfunction (AL; FF is any): 3FFF is a read, 4200 a seek
; from the start, 4201 from the current position and 4202 from the
; end.  The Nth such call (1 to 9) that PROGRAM makes is the one:
;   MODE e   it is not made; PROGRAM gets carry set and AX = 5
;   MODE s   it is made with CX one less, and CX put back: a short read
; Every other call goes to DOS.  PROGRAM runs with standard error sent
; to standard output, like err2out.  When it has ended, the INT 21h
; vector is put back and read again, and a line says whether the call
; was reached and whether the vector is the one found:
;   fault: fired, vector restored
; The exit status is PROGRAM's, or 255 if it could not be run.
;
; Build: jwasm -bin -Fofault.com fault.asm

        .8086
        .model  tiny
        .code
        org     100h

start:
        cld
        mov     sp, offset stack_top

        ; a .COM program owns all free memory; give back what we do not
        ; use so that there is room to run PROGRAM
        mov     bx, offset stack_top + 15
        mov     cl, 4
        shr     bx, cl                  ; paragraphs from the PSP
        mov     ah, 4Ah                 ; resize memory block (ES = PSP)
        int     21h
        jnc     sized
        jmp     fail
sized:
        mov     si, 81h
        call    skipb
        call    hex2
        mov     [f_ah], al
        call    hex2
        mov     [f_al], al
        call    skipb
        lodsb
        sub     al, '0'
        mov     [count], al
        call    skipb
        lodsb
        mov     [mode], al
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

        ; make handle 2 (stderr) refer to the same file as handle 1
        mov     ah, 46h
        mov     bx, 1
        mov     cx, 2
        int     21h

        mov     ax, 3521h               ; ES:BX = the INT 21h vector
        int     21h
        mov     word ptr [old21], bx
        mov     word ptr [old21 + 2], es
        push    cs
        pop     es
        mov     dx, offset new21
        mov     ax, 2521h
        int     21h

        mov     word ptr [pb_tail + 2], cs
        mov     word ptr [pb_fcb1 + 2], cs
        mov     word ptr [pb_fcb2 + 2], cs
        mov     [save_sp], sp
        mov     dx, offset progname
        mov     bx, offset pblock
        mov     byte ptr [armed], 1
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
        mov     byte ptr [armed], 0
        mov     byte ptr [status], 0FFh
        jc      ran
        mov     ah, 4Dh                 ; AL = PROGRAM's exit status
        int     21h
        mov     [status], al
ran:
        push    ds                      ; the vector, as it was found
        lds     dx, cs:[old21]
        mov     ax, 2521h
        int     21h
        pop     ds

        mov     dx, offset m_fault
        call    puts
        mov     dx, offset m_not
        cmp     byte ptr [fired], 0
        jne     didfire
        call    puts
didfire:
        mov     dx, offset m_fired
        call    puts
        mov     ax, 3521h               ; and is it?
        int     21h
        mov     ax, es
        push    cs
        pop     es
        mov     dx, offset m_not
        cmp     bx, word ptr [old21]
        jne     notback
        cmp     ax, word ptr [old21 + 2]
        je      back
notback:
        call    puts
back:   mov     dx, offset m_restored
        call    puts

        mov     al, [status]
        mov     ah, 4Ch
        int     21h

fail:   mov     ax, 4CFFh
        int     21h

; the INT 21h handler

new21:  cmp     byte ptr cs:[armed], 0
        je      chain
        cmp     ah, cs:[f_ah]
        jne     chain
        cmp     byte ptr cs:[f_al], 0FFh
        je      match
        cmp     al, cs:[f_al]
        jne     chain
match:  dec     byte ptr cs:[count]
        jnz     chain
        mov     byte ptr cs:[armed], 0
        mov     byte ptr cs:[fired], 1
        cmp     byte ptr cs:[mode], 's'
        je      short_
        mov     ax, 5                   ; access denied
        stc
        jmp     flags
short_: dec     cx
        pushf
        call    dword ptr cs:[old21]
        inc     cx                      ; keeps the carry
        ; return with the carry as it is now
flags:  push    bp
        mov     bp, sp
        jc      carry
        and     word ptr [bp + 6], 0FFFEh
        jmp     flagged
carry:  or      word ptr [bp + 6], 1
flagged:
        pop     bp
        iret
chain:  jmp     dword ptr cs:[old21]

; skipb: SI past blanks

skipb:  lodsb
        cmp     al, ' '
        je      skipb
        cmp     al, 9
        je      skipb
        dec     si
        ret

; hex2: AL = the two hexadecimal digits at SI (0-9, A-F)

hex2:   call    hex1
        mov     cl, 4
        shl     al, cl
        mov     ah, al
        call    hex1
        or      al, ah
        ret
hex1:   lodsb
        sub     al, '0'
        cmp     al, 9
        jbe     hex_x
        sub     al, 7
hex_x:  ret

; puts: write the NUL-ended string at DX to standard output

puts:   mov     di, dx
        xor     al, al
        mov     cx, 0FFFFh
        repne   scasb
        not     cx
        dec     cx
        mov     bx, 1
        mov     ah, 40h
        int     21h
        ret

m_fault         db      'fault: ', 0
m_not           db      'not ', 0
m_fired         db      'fired, vector ', 0
m_restored      db      'restored', 13, 10, 0

old21   dd      0
f_ah    db      0
f_al    db      0
count   db      0
mode    db      0
armed   db      0
fired   db      0
status  db      0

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
