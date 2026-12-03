; keys - type keystrokes, for the console-input tests
;
;   keys TEXT
;
; Test helper.  Puts each character of TEXT in the BIOS keyboard buffer
; (INT 16h 05h), so that the next program reading the console gets them
; as if typed: "~" is Enter (CR), "^" is Ctrl+Z (1Ah), "_" is Ctrl+J
; (LF), and every other character is itself.  Blanks are skipped.  The
; buffer holds 15 keys.  Keys still waiting in it are dropped first, so
; "keys" alone empties it.
; INT 16h 05h is an AT BIOS service; DOSBox-X has it, an XT BIOS does not.
;
; Build: jwasm -bin -Fokeys.com keys.asm

        .8086
        .model  tiny
        .code
        org     100h

start:
flush:  mov     ah, 01h                 ; a key waiting?
        int     16h
        jz      empty
        mov     ah, 00h                 ; take it
        int     16h
        jmp     flush
empty:
        mov     si, 81h
next:   lodsb
        cmp     al, 0Dh                 ; end of the command tail
        je      done
        cmp     al, ' '
        je      next
        mov     ch, 0                   ; CH: scan code, CL: character
        mov     cl, al
        cmp     al, '~'
        jne     ctrlz
        mov     cx, 1C0Dh               ; Enter
ctrlz:  cmp     al, '^'
        jne     ctrlj
        mov     cx, 2C1Ah               ; Ctrl+Z
ctrlj:  cmp     al, '_'
        jne     type_it
        mov     cx, 240Ah               ; Ctrl+J
type_it:
        mov     ah, 05h
        int     16h
        jmp     next

done:   mov     ax, 4C00h
        int     21h

        end     start
