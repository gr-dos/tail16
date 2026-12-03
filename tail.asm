; tail - copy the last part of files
;
;   tail [-n [+]NUMBER | -c [+]NUMBER] [--] [FILE]...
;
; 8086 assembly for MS-DOS 2.0 and later, built as a .COM with JWasm.
; See README.md for what it does; tests/run.sh is the specification.
;
; A line ends at a CR LF, a LF or a CR.  When standard output is the
; console, each line ending is written as CR LF; to a file, a pipe or
; another device the input's own bytes are written unchanged.
;
; A disk file (a redirected standard input and a pipe are disk files
; too) is never read through: its size is asked for, the start of the
; last lines is found by reading it backwards a buffer at a time, and
; the rest is copied from there.  So neither the length of a line nor
; the size of a file is limited.  A character device cannot be read
; backwards: its input is kept in a ring, the memory left after the
; program, of which the end is copied when the input ends.  Only then
; is that memory needed.
;
; Build: jwasm -bin -DVERSION=0.01 -Fotail.com tail.asm
;        -DRING=n makes the ring n bytes, for the tests

        .8086
        .model  tiny
        .code
        org     100h

BUFSIZE equ     4096                    ; the read buffer, bytes
ifdef RING
MINHOLD equ     1
else
MINHOLD equ     4096                    ; the least ring for a device
endif
STACK   equ     256                     ; least stack above the ring

CR      equ     13
LF      equ     10
CTRLZ   equ     1Ah

start:
        cld

        ; DOS puts the stack at the top of the memory it gave us: it
        ; must clear the buffer that follows the program.  What is
        ; left above that is the ring, which only a device read from
        ; its end needs (df_ring): it may be nothing.
        cmp     sp, offset buf + BUFSIZE + STACK
        jae     mem_ok
        mov     dx, offset msg_nomem
        call    eputs
        jmp     exit1
mem_ok:
ifdef RING
        mov     word ptr [holdsz], RING
else
        mov     ax, sp
        sub     ax, offset buf + BUFSIZE + STACK
        mov     [holdsz], ax
endif

        ; is standard output the console?  (a character device, bit 7,
        ; that is the console output, bit 1: not NUL, PRN or AUX, nor
        ; a device that is only the console input)
        mov     ax, 4400h               ; IOCTL: get device information
        mov     bx, 1
        int     21h
        jc      not_con
        and     dl, 82h
        cmp     dl, 82h
        jne     not_con
        inc     byte ptr [console]
not_con:

        ; the command tail: PSP:80h is its length, PSP:81h the text
        mov     si, 81h
        mov     bl, ds:[80h]
        cmp     bl, 7Eh
        jbe     tail_ok
        mov     bl, 7Eh
tail_ok:
        xor     bh, bh
        add     bx, si
        mov     [tailend], bx

; ---------------------------------------------------------------------
; options

optloop:
        mov     [operands], si
        call    nexttok
        jc      opt_done
        mov     di, dx
        cmp     byte ptr [di], '-'
        jne     opt_done                ; an operand
        cmp     byte ptr [di + 1], 0
        je      opt_done                ; "-", standard input: an operand

        mov     di, offset options
opt_word:
        mov     bx, [di]
        or      bx, bx
        jz      opt_n
        call    streq
        je      opt_found
        add     di, 4
        jmp     opt_word
opt_found:
        jmp     word ptr [di + 2]

        ; -n NUMBER and -c NUMBER (also -nNUMBER, -cNUMBER), where a
        ; + before the number counts from the start; and the
        ; historical -NUMBER, lines from the end
opt_n:
        mov     di, dx
        inc     di
        mov     al, [di]
        xor     ah, ah                  ; AH = 1 for bytes
        cmp     al, 'n'
        je      opt_arg
        inc     ah
        cmp     al, 'c'
        je      opt_arg
        cmp     al, '0'
        jb      bad_opt
        cmp     al, '9'
        ja      bad_opt
        xor     ax, ax                  ; lines, from the end
        mov     [numtext], di
        jmp     opt_number
opt_arg:
        mov     [optch], al
        inc     di
        cmp     byte ptr [di], 0
        jne     opt_sign
        push    ax
        call    nexttok
        pop     ax
        jc      no_arg
        mov     di, dx
opt_sign:
        mov     [numtext], di
        xor     al, al                  ; AL = 1 to count from the start
        cmp     byte ptr [di], '-'
        je      opt_signed
        cmp     byte ptr [di], '+'
        jne     opt_number
        inc     al
opt_signed:
        inc     di
opt_number:
        mov     [fromstart], al
        mov     [bytes], ah
        call    parsenum
        jc      bad_num
        jmp     optloop

opt_end:                                ; "--": the rest are operands
        mov     [operands], si
opt_done:

; ---------------------------------------------------------------------
; operands

        mov     si, [operands]
        xor     cx, cx
count_l:
        call    nexttok
        jc      counted
        inc     cx
        jmp     count_l
counted:
        mov     [nfiles], cx
        jcxz    no_files

        mov     si, [operands]
file_l: call    nexttok
        jc      done
        push    si
        call    dofile
        pop     si
        jmp     file_l

no_files:
        mov     dx, offset s_dash
        call    dofile

done:   mov     al, [status]
exit:   mov     ah, 4Ch
        int     21h

; ---------------------------------------------------------------------
; --help, --version and bad command lines

do_help:
        mov     dx, offset msg_help
        jmp     say
do_version:
        mov     dx, offset msg_version
say:    call    strlen
        call    wr
        xor     al, al
        jmp     exit

no_arg: mov     dx, offset msg_noarg
        call    eputs
        mov     dx, offset optch
        call    eputs
        jmp     try

bad_num:
        mov     dx, [numtext]
        mov     bx, offset msg_badlines
        cmp     byte ptr [bytes], 0
        je      bad
        mov     bx, offset msg_badbytes
        jmp     bad
bad_opt:
        mov     bx, offset msg_badopt
        ; "tail: " BX DX "'", and the --help hint
bad:    push    dx
        mov     dx, offset s_prog
        call    eputs
        mov     dx, bx
        call    eputs
        pop     dx
        call    eputs
try:    mov     dx, offset msg_try
        call    eputs
exit1:  mov     al, 1
        jmp     exit

; ---------------------------------------------------------------------
; nexttok: the next word of the command tail
;   in:  SI = where to look
;   out: CF set if there is none; otherwise DX = the word, ended with a
;        NUL in place, and SI = where to look for the one after
;   Words are separated by blanks (space, tab).  A NUL counts as a
;   blank, so the tail can be walked again after words have been ended.
;   Changes AL.

nexttok:
        cmp     si, [tailend]
        jae     nt_none
        lodsb
        call    isblank
        je      nexttok
        lea     dx, [si - 1]
nt_scan:
        cmp     si, [tailend]
        jae     nt_end
        lodsb
        call    isblank
        jne     nt_scan
        dec     si
nt_end: mov     byte ptr [si], 0        ; at most PSP:0FFh
        clc
        ret
nt_none:
        stc
        ret

isblank:
        cmp     al, ' '
        je      ib_x
        cmp     al, 9
        je      ib_x
        or      al, al
ib_x:   ret

; streq: ZF set if the NUL-ended strings at DX and BX are equal.
;   Changes AL.

streq:  push    si
        push    di
        mov     si, dx
        mov     di, bx
se_l:   lodsb
        scasb
        jne     se_x
        or      al, al
        jnz     se_l
se_x:   pop     di
        pop     si
        ret

; parsenum: the count, a decimal number
;   in:  DI = the text, NUL-ended
;   out: CF set if it is not a number, otherwise [count] is its value,
;        or 0FFFFFFFFh if it is larger than that
;   Changes AX, BX, CX, DX, DI, BP.

parsenum:
        push    si
        mov     si, di
        xor     bx, bx                  ; CX:BX = the value
        xor     cx, cx
        mov     bp, 10
        cmp     byte ptr [si], 0
        je      pn_bad
pn_l:   lodsb
        or      al, al
        jz      pn_ok
        sub     al, '0'
        cmp     al, 9
        ja      pn_bad
        xor     ah, ah
        mov     di, ax
        mov     ax, cx
        mul     bp
        or      dx, dx
        jnz     pn_sat
        mov     cx, ax
        mov     ax, bx
        mul     bp
        mov     bx, ax
        add     cx, dx
        jc      pn_sat
        add     bx, di
        adc     cx, 0
        jnc     pn_l
pn_sat: mov     bx, 0FFFFh
        mov     cx, bx
        jmp     pn_l
pn_ok:  mov     word ptr [count], bx
        mov     word ptr [count + 2], cx
        clc
        jmp     pn_x
pn_bad: stc
pn_x:   pop     si
        ret

; ---------------------------------------------------------------------
; dofile: copy the wanted part of one input
;   in:  DX = its name, NUL-ended; "-" is standard input
;   Changes every register but SP.
;
; There are three ways, by what is wanted and what the input is:
;
;   from the start (+NUMBER)    A disk file is positioned past the bytes
;       not wanted; the lines not wanted, and a device's bytes, are
;       read and dropped.  The rest is copied.
;   from the end, a disk file   The file's size gives the last bytes;
;       for lines it is read backwards from its end (scanback) until
;       the start of the first line wanted is found.  The file is
;       positioned there and the rest is copied.
;   from the end, a device      The input is read to its end into the
;       ring, and the wanted part of what the ring holds is copied.
;
; A disk file is what follows the handle's position: 0 for a file
; opened here, and what standard input was left at ([base]).  All of
; standard input is read, so naming it again gives nothing more; a
; device is read again, to its next Ctrl-Z.
;
; DOS reads a disk file to its last byte, whatever the bytes.  A
; character device has no size: its input ends at a Ctrl-Z, which DOS
; hands over as data unless it begins a line typed at the console.

dofile:
        mov     [fname], dx
        xor     bx, bx                  ; standard input is handle 0
        mov     di, dx
        cmp     word ptr [di], '-'      ; "-" and its NUL
        jne     df_open
        mov     word ptr [fname], offset s_stdin
        jmp     df_opened
df_open:
        mov     ax, 3D00h               ; open, read only
        int     21h
        jnc     df_isopen
        jmp     df_openerr
df_isopen:
        mov     bx, ax
df_opened:
        mov     [handle], bx

        mov     di, offset state        ; nothing is known of this input
        mov     cx, STATELEN
        xor     al, al
        rep     stosb

        ; a character device (the console, AUX) marks the end of its
        ; input with a Ctrl-Z; in a disk file it is a byte like any other
        mov     ax, 4400h               ; IOCTL: get device information
        int     21h
        jc      df_isfile
        test    dl, 80h
        jz      df_isfile
        inc     byte ptr [indev]
df_isfile:

        ; with more than one operand, "==> NAME <==" before each, and
        ; an empty line before all but the first
        cmp     word ptr [nfiles], 2
        jb      df_start
        cmp     byte ptr [headers], 0
        je      df_header
        mov     dx, offset s_crlf
        mov     cx, 2
        call    wr
df_header:
        mov     byte ptr [headers], 1
        mov     dx, offset s_open
        mov     cx, 4
        call    wr
        mov     dx, [fname]
        call    strlen
        call    wr
        mov     dx, offset s_close
        mov     cx, 6
        call    wr

df_start:
        mov     ax, word ptr [count]
        mov     dx, word ptr [count + 2]
        cmp     byte ptr [fromstart], 0
        jne     df_fromstart
        mov     word ptr [remain], ax   ; the lines to find
        mov     word ptr [remain + 2], dx
        cmp     byte ptr [indev], 0
        je      df_fromend
        jmp     df_ring

; --- from the end of a disk file

df_fromend:
        call    getsize
        jc      df_readerr1
        cmp     byte ptr [bytes], 0
        je      df_lines
        mov     ax, word ptr [count]    ; the last bytes: all, if fewer
        mov     dx, word ptr [count + 2]
        call    minavail
        mov     word ptr [sdist], ax
        mov     word ptr [sdist + 2], dx
        jmp     df_seek

        ; backwards from the end, a buffer at a time, until scanback
        ; finds the line or the start of the file is reached: [sdist]
        ; is then the size of the part wanted
df_lines:
        mov     ax, word ptr [remain]
        or      ax, word ptr [remain + 2]
        jz      df_seek                 ; no lines: nothing, [sdist] is 0
        mov     ax, word ptr [fsize]
        mov     dx, word ptr [fsize + 2]
        mov     word ptr [pos], ax
        mov     word ptr [pos + 2], dx
df_back:
        mov     ax, word ptr [pos]
        mov     dx, word ptr [pos + 2]
        sub     ax, word ptr [base]
        sbb     dx, word ptr [base + 2] ; DX:AX = the bytes not yet seen
        mov     cx, BUFSIZE
        or      dx, dx
        jnz     df_chunk
        cmp     ax, cx
        jae     df_chunk
        mov     cx, ax
        jcxz    df_seek                 ; the start: every line
df_chunk:
        sub     word ptr [pos], cx
        sbb     word ptr [pos + 2], 0
        push    cx
        mov     dx, word ptr [pos]
        mov     cx, word ptr [pos + 2]
        call    seekto
        pop     cx
        jc      df_readerr1
        mov     dx, offset buf
        mov     ah, 3Fh
        int     21h
        jc      df_readerr1
        cmp     ax, cx
        jne     df_readerr1             ; the file got shorter
        mov     si, offset buf
        add     si, cx
        call    scanback
        cmp     byte ptr [found], 0
        je      df_back

df_seek:
        mov     dx, word ptr [fsize]
        mov     cx, word ptr [fsize + 2]
        sub     dx, word ptr [sdist]
        sbb     cx, word ptr [sdist + 2]
df_seekcopy:
        call    seekto
        jnc     df_copy
df_readerr1:
        jmp     df_readerr

; --- from the start

df_fromstart:
        sub     ax, 1                   ; +NUMBER: NUMBER - 1 are dropped,
        sbb     dx, 0                   ;  and +0 is +1
        jnc     df_drop
        xor     ax, ax
        xor     dx, dx
df_drop:
        mov     word ptr [remain], ax
        mov     word ptr [remain + 2], dx
        cmp     byte ptr [bytes], 0
        je      df_skiplines
        cmp     byte ptr [indev], 0
        jne     df_skipdev

        push    ax                      ; a disk file: past the bytes
        push    dx
        call    getsize
        pop     dx
        pop     ax
        jc      df_readerr1
        call    minavail
        add     ax, word ptr [base]
        adc     dx, word ptr [base + 2]
        mov     cx, dx
        mov     dx, ax
        jmp     df_seekcopy

df_close1:
        jmp     df_close

        ; a device's bytes are read and dropped
df_skipdev:
        call    rd
        jc      df_readerr
        jcxz    df_close1
        cmp     word ptr [remain + 2], 0
        jne     df_dropall
        mov     ax, word ptr [remain]
        cmp     ax, cx
        jae     df_dropall
        add     si, ax
        sub     cx, ax
        jmp     df_rest
df_dropall:
        sub     word ptr [remain], cx
        sbb     word ptr [remain + 2], 0
        jmp     df_skipdev

        ; lines are read and dropped.  [pendcr] is set while the last
        ; byte seen was a CR, whose line is already counted: a LF right
        ; after it, even in the next buffer, belongs to the same line
        ; ending, and is dropped with it.
df_skiplines:
        or      ax, dx
        jz      df_copy
df_skipread:
        call    rd
        jc      df_readerr
        jcxz    df_close1               ; fewer lines: nothing
df_skip:
        jcxz    df_skipread
        lodsb
        dec     cx
        cmp     byte ptr [pendcr], 0
        je      df_byte
        mov     byte ptr [pendcr], 0
        cmp     al, LF
        je      df_check                ; the LF of a CR LF
        mov     dx, word ptr [remain]
        or      dx, word ptr [remain + 2]
        jnz     df_byte
        dec     si                      ; the first byte wanted
        inc     cx
        jmp     df_rest
df_byte:
        cmp     al, LF
        je      df_eol
        cmp     al, CR
        jne     df_skip
        inc     byte ptr [pendcr]
df_eol: sub     word ptr [remain], 1
        sbb     word ptr [remain + 2], 0
df_check:
        mov     ax, word ptr [remain]
        or      ax, word ptr [remain + 2]
        jnz     df_skip
        cmp     byte ptr [pendcr], 0
        jne     df_skip                 ; a LF may follow the CR
        jmp     df_rest
        ; the rest of the buffer, CX bytes at SI, and of the input
df_rest:
        mov     dx, si
        call    put
df_copy:
        call    rd
        jc      df_readerr
        jcxz    df_close
        mov     dx, si
        call    put
        jmp     df_copy

df_readerr:
        mov     bx, offset msg_read
        call    fileerr
df_close:
        mov     bx, [handle]
        or      bx, bx
        jz      df_x                    ; standard input stays open
        mov     ah, 3Eh
        int     21h
df_x:   ret

df_openerr:
        mov     bx, offset msg_nofile
        cmp     ax, 2                   ; file not found
        je      df_err
        cmp     ax, 3                   ; path not found
        je      df_err
        mov     bx, offset msg_denied
        cmp     ax, 5                   ; access denied (or a directory)
        je      df_err
        mov     bx, offset msg_open
df_err: jmp     fileerr

; --- from the end of a device
;
; The ring is [holdsz] bytes at hold.  [wpos] is where the next byte
; goes; once it has come round ([full]) the oldest byte is there too,
; and the ring is in two parts: the older from [wpos] to the end, the
; newer from the start to [wpos].  [lost] is set when a byte has been
; written over.

df_ring:
        cmp     word ptr [holdsz], MINHOLD
        jae     dr_read
        mov     bx, offset msg_noring
        call    fileerr
        jmp     df_close
dr_read:
        call    rd
        jc      df_readerr
        jcxz    dr_ended
dr_add: mov     ax, [holdsz]            ; AX = what fits before the end
        sub     ax, [wpos]
        cmp     ax, cx
        jbe     dr_fits
        mov     ax, cx
dr_fits:
        mov     dl, [full]
        or      [lost], dl
        mov     di, offset hold
        add     di, [wpos]
        sub     cx, ax
        xchg    ax, cx
        add     [wpos], cx
        rep     movsb
        mov     cx, ax
        mov     ax, [wpos]
        cmp     ax, [holdsz]
        jb      dr_added
        mov     word ptr [wpos], 0
        mov     byte ptr [full], 1
dr_added:
        or      cx, cx
        jnz     dr_add
        jmp     dr_read

        ; the input has ended: BX = the bytes held, and [sdist] is made
        ; the size of the part wanted
dr_ended:
        mov     bx, [wpos]
        cmp     byte ptr [full], 0
        je      dr_held
        mov     bx, [holdsz]
dr_held:
        cmp     byte ptr [bytes], 0
        jne     dr_bytes
        mov     ax, word ptr [remain]
        or      ax, word ptr [remain + 2]
        jz      dr_have                 ; no lines
        push    bx
        mov     si, offset hold         ; the newer part, then the older
        mov     cx, [wpos]
        add     si, cx
        call    scanback
        cmp     byte ptr [found], 0
        jne     dr_scanned
        cmp     byte ptr [full], 0
        je      dr_scanned
        mov     si, offset hold
        mov     cx, [holdsz]
        add     si, cx
        sub     cx, [wpos]
        call    scanback
dr_scanned:
        pop     bx
        cmp     byte ptr [found], 0
        jne     dr_have
        jmp     dr_all                  ; fewer lines: all that is held
dr_bytes:
        cmp     word ptr [count + 2], 0
        jne     dr_more
        mov     ax, word ptr [count]
        cmp     ax, bx
        ja      dr_more
        mov     word ptr [sdist], ax
        jmp     dr_have
dr_more:
        mov     word ptr [sdist], bx
        ; all that is held is wanted: was there more?
dr_all: cmp     byte ptr [lost], 0
        je      dr_have
        push    bx
        mov     bx, offset msg_toobig
        call    fileerr
        pop     bx
dr_have:
        sub     bx, word ptr [sdist]    ; BX = the bytes held, not wanted
        xor     ax, ax                  ; AX = the size of the older part
        cmp     byte ptr [full], 0
        je      dr_newer
        mov     ax, [holdsz]
        sub     ax, [wpos]
        cmp     bx, ax
        jae     dr_newer
        mov     dx, offset hold         ; the end of the older part
        add     dx, [wpos]
        add     dx, bx
        mov     cx, ax
        sub     cx, bx
        call    put
        xor     bx, bx
        xor     ax, ax
dr_newer:
        sub     bx, ax
        mov     dx, offset hold
        add     dx, bx
        mov     cx, [wpos]
        sub     cx, bx
        call    put
        jmp     df_close

; ---------------------------------------------------------------------
; scanback: look backwards through a part of the input for the start
; of the first line wanted.
;   in:  SI = the end of the part, CX = its size; [remain] = the lines
;        still to find, not 0; [sdist] = the bytes that follow the
;        part, to the end of the input; [nextb] = the first of them
;   out: [found] set, and [sdist] = the bytes from the start of the
;        line to the end of the input; or [found] clear, [remain],
;        [nextb] and [sdist] ready for the part before this one
;   Changes AX, BX, CX, DX, SI, DI.
;
; A line starts after each line ending: after a LF, and after a CR
; that no LF follows.  The ending that is the very end of the input
; starts no line.

scanback:
        mov     di, si                  ; DI = the end of the part
        mov     ah, [nextb]             ; AH = the byte after this one
        jcxz    sb_x
sb_l:   dec     si
        mov     al, [si]
        cmp     al, LF
        je      sb_end
        cmp     al, CR
        jne     sb_next
        cmp     ah, LF
        je      sb_next                 ; the CR of a CR LF
sb_end: mov     bx, di                  ; DX:BX = the bytes that follow
        sub     bx, si
        dec     bx
        xor     dx, dx
        add     bx, word ptr [sdist]
        adc     dx, word ptr [sdist + 2]
        push    bx
        or      bx, dx
        pop     bx
        jz      sb_next                 ; the end of the last line
        sub     word ptr [remain], 1
        sbb     word ptr [remain + 2], 0
        push    ax
        mov     ax, word ptr [remain]
        or      ax, word ptr [remain + 2]
        pop     ax
        jnz     sb_next
        mov     word ptr [sdist], bx
        mov     word ptr [sdist + 2], dx
        mov     byte ptr [found], 1
        ret
sb_next:
        mov     ah, al
        loop    sb_l
        sub     di, si                  ; the size of the part
        add     word ptr [sdist], di
        adc     word ptr [sdist + 2], 0
sb_x:   mov     [nextb], ah
        ret

; getsize: where a disk file is, and where it ends
;   out: CF set if DOS cannot say; otherwise [base] = its position,
;        [fsize] = the position of its end, [avail] = the bytes between
;   Changes AX, BX, CX, DX.

getsize:
        mov     bx, [handle]
        mov     ax, 4201h               ; seek from here: where are we
        xor     cx, cx
        xor     dx, dx
        int     21h
        jc      gs_x
        mov     word ptr [base], ax
        mov     word ptr [base + 2], dx
        mov     ax, 4202h               ; seek from the end
        xor     cx, cx
        xor     dx, dx
        int     21h
        jc      gs_x
        sub     ax, word ptr [base]
        sbb     dx, word ptr [base + 2]
        jnc     gs_avail
        xor     ax, ax                  ; already past the end
        xor     dx, dx
gs_avail:
        mov     word ptr [avail], ax
        mov     word ptr [avail + 2], dx
        add     ax, word ptr [base]
        adc     dx, word ptr [base + 2]
        mov     word ptr [fsize], ax
        mov     word ptr [fsize + 2], dx
        clc
gs_x:   ret

; minavail: DX:AX = the lesser of DX:AX and [avail]

minavail:
        cmp     dx, word ptr [avail + 2]
        jb      ma_x
        ja      ma_avail
        cmp     ax, word ptr [avail]
        jbe     ma_x
ma_avail:
        mov     ax, word ptr [avail]
        mov     dx, word ptr [avail + 2]
ma_x:   ret

; seekto: position the input at CX:DX; CF set if DOS cannot.
;   out: BX = the handle
;   Changes AX, DX.

seekto: mov     bx, [handle]
        mov     ax, 4200h
        int     21h
        ret

; rd: read the next bytes of the input into buf
;   out: CF set if they cannot be read; otherwise SI = buf and CX = AX
;        = how many, 0 at the end of the input
;   Changes BX, DX, DI.

rd:     xor     cx, cx
        xor     ax, ax
        cmp     byte ptr [ateof], 0
        jne     rd_ok                   ; a device's Ctrl-Z was read
        mov     bx, [handle]
        mov     dx, offset buf
        mov     cx, BUFSIZE
        mov     ah, 3Fh
        int     21h
        jc      rd_x
        mov     cx, ax
        cmp     byte ptr [indev], 0
        je      rd_ok
        jcxz    rd_ok
        mov     di, offset buf          ; from a device: up to a Ctrl-Z
        mov     al, CTRLZ
        repne   scasb
        jne     rd_whole
        inc     byte ptr [ateof]
        dec     di
rd_whole:
        mov     cx, di
        sub     cx, offset buf
        mov     ax, cx
rd_ok:  mov     si, offset buf
        clc
rd_x:   ret

; fileerr: write "tail: NAME: TEXT" to standard error and make the exit
; status 1.
;   in:  BX = TEXT, NUL-ended; [fname] = NAME
;   Changes AX, BX, CX, DX.

fileerr:
        mov     dx, offset s_prog
        call    eputs
        mov     dx, [fname]
        call    eputs
        mov     dx, offset s_colon
        call    eputs
        mov     dx, bx
        call    eputs
        mov     dx, offset s_crlf
        call    eputs
        mov     byte ptr [status], 1
        ret

; ---------------------------------------------------------------------
; put: write CX bytes of the input, at DX, to standard output.
;   Changes AX, BX, CX, DX, SI, DI.
;
; To a file, a pipe or another device they are written as they are.
; To the console each line ending, a CR LF, a LF or a CR, is written
; as CR LF.  [outcr] is set while the last byte written was a CR: a LF
; right after it, even in the next call, is the same line ending.

put:    cmp     byte ptr [console], 0
        je      wr
        mov     si, dx
        mov     di, dx                  ; DI = the first byte not written
        jcxz    put_x
put_l:  lodsb
        cmp     byte ptr [outcr], 0
        je      put_byte
        mov     byte ptr [outcr], 0
        cmp     al, LF
        jne     put_byte
        mov     di, si                  ; CR LF went out at the CR
        jmp     put_next
put_byte:
        cmp     al, LF
        je      put_eol
        cmp     al, CR
        jne     put_next
        inc     byte ptr [outcr]
put_eol:
        push    cx                      ; the text, then CR LF
        mov     dx, di
        lea     cx, [si - 1]
        sub     cx, dx
        call    wr
        mov     dx, offset s_crlf
        mov     cx, 2
        call    wr
        pop     cx
        mov     di, si
put_next:
        loop    put_l
        mov     dx, di
        mov     cx, si
        sub     cx, dx
        ; and what follows the last line ending

; wr: write CX bytes at DX to standard output; does not return if they
; cannot be written.
;   Changes AX, BX, CX, DX.
;
; A short write to a disk file is a full disk.  The DOS console driver
; ends a write at a Ctrl-Z, which a file may hold anywhere: the Ctrl-Z
; is skipped and the rest written.

wr:     jcxz    wr_x
wr_l:   mov     bx, 1
        mov     ah, 40h
        int     21h
        jc      wr_err
        cmp     ax, cx
        je      wr_x
        cmp     byte ptr [console], 0
        je      wr_err
        mov     bx, dx
        add     bx, ax
        cmp     byte ptr [bx], CTRLZ
        jne     wr_err
        inc     ax
        add     dx, ax
        sub     cx, ax
        ja      wr_l
put_x:
wr_x:   ret
wr_err: mov     dx, offset msg_write
        call    eputs
        jmp     exit1

; eputs: write the NUL-ended string at DX to standard error.
;   Changes AX, CX.

eputs:  push    bx
        call    strlen
        mov     bx, 2
        mov     ah, 40h
        int     21h
        pop     bx
        ret

; strlen: CX = the length of the NUL-ended string at DX.
;   Changes AL.

strlen: push    di
        mov     di, dx
        xor     al, al
        mov     cx, 0FFFFh
        repne   scasb
        not     cx
        dec     cx
        pop     di
        ret

; ---------------------------------------------------------------------
; data

        ; the options spelled out, each with where to go for it
options dw      opt_dd, opt_end
        dw      opt_help, do_help
        dw      opt_h, do_help
        dw      opt_q, do_help
        dw      opt_version, do_version
        dw      0

opt_dd          db      '--', 0
opt_help        db      '--help', 0
opt_h           db      '-h', 0
opt_q           db      '-?', 0
opt_version     db      '--version', 0

s_dash          db      '-', 0
s_stdin         db      'standard input', 0
s_open          db      '==> '
s_close         db      ' <=='
s_crlf          db      CR, LF, 0
s_prog          db      'tail: ', 0
s_colon         db      ': ', 0

msg_version     db      'tail (dos-tail16) ', @CatStr(<!'>, %VERSION, <!'>), CR, LF, 0

msg_help        db      'Usage: tail [-n [+]NUMBER | -c [+]NUMBER] [FILE]...', CR, LF
                db      'Copy the last 10 lines of each FILE to standard output.', CR, LF
                db      'With no FILE, or when FILE is -, read standard input.', CR, LF
                db      'With more than one FILE, each is preceded by a header', CR, LF
                db      'giving its name.', CR, LF
                db      CR, LF
                db      '  -n NUMBER      copy the last NUMBER lines instead of 10', CR, LF
                db      '  -n +NUMBER     copy from line NUMBER on', CR, LF
                db      '  -c NUMBER      copy the last NUMBER bytes', CR, LF
                db      '  -c +NUMBER     copy from byte NUMBER on', CR, LF
                db      '  -h, --help     display this help and exit', CR, LF
                db      '      --version  output version information and exit', CR, LF
                db      CR, LF
                db      'A line ends at a CR LF, a LF or a CR.', CR, LF, 0

msg_badopt      db      "unrecognized option '", 0
msg_badlines    db      "invalid number of lines: '", 0
msg_badbytes    db      "invalid number of bytes: '", 0
msg_noarg       db      "tail: option requires an argument -- '", 0
msg_try         db      "'", CR, LF
                db      "Try 'tail --help' for more information.", CR, LF, 0

msg_nofile      db      'No such file or directory', 0
msg_denied      db      'Permission denied', 0
msg_open        db      'cannot open', 0
msg_read        db      'read error', 0
msg_toobig      db      'too much input: only its end is copied', 0
msg_noring      db      'not enough memory', 0
msg_write       db      'tail: write error', CR, LF, 0
msg_nomem       db      'tail: not enough memory', CR, LF, 0

count           dd      10              ; the NUMBER of lines or bytes
operands        dw      0               ; where in the tail they start
tailend         dw      0               ; the end of the command tail
numtext         dw      0               ; the text of a NUMBER
nfiles          dw      0               ; how many operands
fname           dw      0               ; this input's name
handle          dw      0               ; and its handle
holdsz          dw      0               ; the size of the ring
base            dd      0               ; where a disk file starts,
fsize           dd      0               ;  where it ends,
avail           dd      0               ;  and the bytes between
pos             dd      0               ; where it has been read back to
optch           db      0, 0            ; the option that lacks its NUMBER
bytes           db      0               ; 1 if NUMBER counts bytes (-c)
fromstart       db      0               ; 1 if it counts from the start (+)
console         db      0               ; 1 if standard output is the console
headers         db      0               ; 1 once a header has been written
status          db      0               ; the exit status

        ; what is known of the input at hand: cleared for each
state           label   byte
remain          dd      0               ; lines to find, or to drop
sdist           dd      0               ; bytes from a point to the end
wpos            dw      0               ; where the ring is written next
full            db      0               ; 1 once the ring has come round
lost            db      0               ; 1 once it has lost a byte
found           db      0               ; 1 once scanback found the line
nextb           db      0               ; the byte after the one scanned
pendcr          db      0               ; 1 if the last byte dropped was a CR
outcr           db      0               ; 1 if the last byte written was a CR
indev           db      0               ; 1 if this input is a character device
ateof           db      0               ; 1 once a device's Ctrl-Z has been read
STATELEN        equ     $ - state

        ; the read buffer and the ring follow the program: they are
        ; not in the file
buf     label   byte
hold    equ     buf + BUFSIZE

        end     start
