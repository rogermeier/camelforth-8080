; ===============================================
; CamelForth for the Intel 8080 / Altair 8800
; Converted from Z80 CamelForth by Brad Rodriguez
; (c) 1994,1995 Bradford J. Rodriguez - GPL v3+
;
; Intel 8080 / Altair 8800 port: 2026
;   Ported by Roger Meier and Claude (Anthropic)
;
; Assemble with: asm8080 camel8080.asm
; Output: camel8080.hex and camel8080.bin (flat image,
; load at address 0000h). See build_and_test_readme.txt.
;
; ===============================================
; SCOPE OF THIS PORT
; ------------------
; The Z80 original is an ANS Forth Core implementation
; with a few extras. This port keeps that kernel, rewritten
; for the 8080 instruction set (no index registers, no
; block moves, no exchange registers), and goes well beyond
; it. Besides the Core and Core-Ext words it adds:
;
;   Double-Number   2CONSTANT 2VARIABLE 2VALUE D+ D. M+
;                   and double-number literals (e.g. 123.)
;   String          SUBSTITUTE REPLACES UNESCAPE
;                   -TRAILING /STRING and relatives
;   Exception       CATCH THROW; ABORT and ABORT" throw
;                   (-1/-2); an undefined word throws -13
;   Programming-Tools  [IF] [ELSE] [THEN] [DEFINED]
;                   [UNDEFINED] AHEAD CS-PICK CS-ROLL
;                   N>R NR> SYNONYM DUMP
;   Search-Order    WORDLIST GET-ORDER SET-ORDER ONLY ALSO
;                   PREVIOUS FORTH DEFINITIONS ORDER
;                   SEARCH-WORDLIST GET-CURRENT SET-CURRENT
;   Facility        BEGIN-STRUCTURE END-STRUCTURE +FIELD
;                   FIELD: CFIELD:
;   Memory-Alloc    ALLOCATE FREE RESIZE
;   Locals          {: ... :} (LOCAL) and TO; up to 32
;                   locals (ENVIRONMENT? #LOCALS)
;
; Many of these are written in Forth, in the PRELUDE block
; near the end of this file. It is generated from
; prelude.fth by mkprelude.py and EVALUATEd at COLD.
; Edit prelude.fth, not the DB lines.
;
; The Forth Standard test suites (core, coreext, double,
; string, exception, tools, searchorder, facility, memory,
; locals) all run clean on a 64K build; see the README.
;
; Differences from the Z80 version worth knowing:
;   - IMMEDIATE no longer makes a word immediate by
;     default (the flag byte is 0, not 80h).
;   - ALIGN/ALIGNED do nothing (byte-addressed).
;   - Input lines are limited to 80 characters.
;   - The prelude adds ~9M instructions to startup (ten
;     asterisks are printed as a progress indicator) and
;     uses dictionary space, so a 32K machine has about
;     6K left for user code. Set RAMTOP for more RAM.
;   - Not implemented: Block, File-Access, Floating-Point,
;     Extended-Character word sets.
; ===============================================
;
; SERIAL CARD SELECTION
; ---------------------
; At power-on, the front-panel SENSE switches are
; read to select the serial card:
;
;   Sense bit 0 = 0  ->  88-SIO
;                         Status port: 00h
;                         Data port:   01h
;
;   Sense bit 0 = 1  ->  88-2SIO (port A)
;                         Status port: 10h
;                         Data port:   11h
;
; The 88-SIO reports its status ACTIVE LOW (0 = ready), the
; 88-2SIO ACTIVE HIGH (1 = ready); the code handles both.
;
; Set the desired switch position BEFORE powering
; on (or before releasing the RESET button).
; All other sense bits are ignored.
;
; ===============================================
;
; Direct-Threaded Forth for Intel 8080
;   cell = 16 bits, char = 8 bits
;   byte-addressed memory
;
; Register usage:
;   BC = TOS (Top Of Stack)
;   DE = IP  (Interpreter Pointer)
;   HL = W   (Working register / temp)
;   SP = PSP (Parameter Stack Pointer)
;   RSP stored in memory cell RSP_PTR
;   UP  stored in memory cell UP_PTR
;
; ===============================================
; SCRATCH CELLS (in RAM above all code, ~4000h+)
; Code extends from 0000h to ~1800h, so place
; scratch and data well above that.
; ===============================================
SCRATCH equ 5000h   ; base of scratch/data RAM

; UM* temporaries
UM_U1   equ SCRATCH+00h ; 2 bytes
UM_U2   equ SCRATCH+02h ; 2 bytes
UM_RLO  equ SCRATCH+04h ; 2 bytes (result lo)
UM_RHI  equ SCRATCH+06h ; 2 bytes (result hi)
UM_IP   equ SCRATCH+08h ; 2 bytes (loop counter)
UM_U1H  equ SCRATCH+0Ah ; 2 bytes (hi part of shifted u1)

; UM/MOD temporaries
UD_DLO  equ SCRATCH+0Ch ; 2 bytes (dividend lo / IP save)
UD_DHI  equ SCRATCH+0Eh ; 2 bytes (dividend hi)
UD_DIV  equ SCRATCH+10h ; 2 bytes (divisor)
UD_QUO  equ SCRATCH+12h ; 2 bytes (quotient)

; CMOVE/CMOVE> temporaries
CM_SRC  equ SCRATCH+14h ; 2 bytes
CM_DST  equ SCRATCH+16h ; 2 bytes
CM_CNT  equ SCRATCH+18h ; 2 bytes

; SKIP/SCAN character
SK_CHR  equ SCRATCH+1Ah ; 1 byte (sign flag / xplusloop temp)
XL_TOS  equ SCRATCH+1Ch ; 2 bytes (xloop TOS save)

; Return stack pointer and user pointer cells
RSP_PTR equ SCRATCH+20h ; 2 bytes: return stack pointer
UP_PTR  equ SCRATCH+22h ; 2 bytes: user area pointer

; (SPORT/DPORT/TXMASK etc no longer used - kept as stubs)
SPORT   equ SCRATCH+24h
DPORT   equ SCRATCH+25h
TXMASK  equ SCRATCH+26h
TXPOL   equ SCRATCH+27h
RXMASK  equ SCRATCH+28h
RXPOL   equ SCRATCH+29h
DUMP_ADDR equ SCRATCH+2Ah ; 2 bytes: DUMP current address
DUMP_CNT  equ SCRATCH+2Ch ; 2 bytes: DUMP remaining count
CREATE_TOS equ SCRATCH+2Eh ; 2 bytes: CREATE saves caller's TOS here
DOES_VEC   equ SCRATCH+30h ; 2 bytes: DOES> body address (set by (DOES>))
PREOLD     equ SCRATCH+32h ; 2 bytes: BASE saved while parsing a #/$/% prefixed number

; ===============================================
; SERIAL PORT CONSTANTS
; ===============================================
SIO_STAT    equ 00h     ; 88-SIO status port
SIO_DATA    equ 01h     ; 88-SIO data port
SIO_TXMASK  equ 80h     ; bit 7: 0=transmitter ready (active low)
SIO_RXMASK  equ 01h     ; bit 0: 0=character waiting (active low)

SIO2_STAT   equ 10h     ; 88-2SIO status port
SIO2_DATA   equ 11h     ; 88-2SIO data port
SIO2_TXMASK equ 02h     ; bit 1: 1=TX ready
SIO2_RXMASK equ 01h     ; bit 0: 1=char ready

; ===============================================
; MEMORY MAP
; ===============================================
; Stacks in high RAM (simh default 64KB)
RAMTOP  equ 8000h   ; top of RAM + 1 (8000h = 32K machine; rebuild with a larger value for more room)
DICTLIM equ RAMTOP-800h ; dictionary / heap limit; locals names, ESCBUF and locals stack live above
RSTACK  equ RAMTOP  ; return stack grows down from here
PSTACK  equ RAMTOP-100h ; parameter stack grows down from here
; Data areas above code (code ends ~1800h)
ESCBUF  equ DICTLIM+200h   ; staging buffer for S\" (above the dictionary limit used by UNUSED)
TIBAREA equ 5100h   ; terminal input buffer (128 bytes)
WORD_BUF equ 5180h  ; WORD output buffer (counted string, 32 bytes)
UAREA   equ 5200h   ; user area (~40 bytes)
COLDSTART equ 5400h ; dictionary/heap starts here

; ===============================================
; ENTRY POINT
; ===============================================
        org 0000h

        ; Initialize stack pointer (parameter stack)
        ; Start 2 above PSTACK so DEPTH sees SP>PSTACK as truly empty (depth=0).
        ; The first PUSH B (from lit) will land exactly at PSTACK.
        LXI SP, PSTACK+2

        ; Initialize return stack pointer
        LXI H, RSTACK
        SHLD RSP_PTR

        ; Read sense switches to select serial card
        IN  0FFh
        ANI 01h             ; bit 0: 0=88-SIO, 1=88-2SIO
        JNZ use_2sio

use_sio:
        ; Patch jump vectors to 88-SIO routines
        LXI H, sio_tx
        SHLD SER_TX_VEC+1
        LXI H, sio_rx
        SHLD SER_RX_VEC+1
        LXI H, sio_rxr
        SHLD SER_RXR_VEC+1
        JMP boot_done

use_2sio:
        ; Patch jump vectors to 88-2SIO routines
        LXI H, sio2_tx
        SHLD SER_TX_VEC+1
        LXI H, sio2_rx
        SHLD SER_RX_VEC+1
        LXI H, sio2_rxr
        SHLD SER_RXR_VEC+1

boot_done:
        ; Jump to Forth cold start
        JMP COLD_J

; ===============================================
; NEXT MACRO (inline everywhere)
; NEXT: advance IP, fetch word address into W,
;       jump to it.
;   XCHG          ; HL<->DE: HL=IP, DE=old_W
;   MOV E,M       ; E = lo byte of [IP]
;   INX H
;   MOV D,M       ; D = hi byte [IP]
;   INX H
;   XCHG          ; DE=IP+2, HL=W
;   PCHL          ; jump to W (the code field)
; ===============================================

; Shared NEXT dispatch (jumped to by docon/dovar etc)
donext: XCHG
        MOV E,M
        INX H
        MOV D,M
        INX H
        XCHG
        PCHL

; ===============================================
; DICTIONARY HEADER MACRO (implemented inline)
; Format: DW link / DB flags / DB len, name... / code
; link = previous header address (0 for first)
; flags: bit 7 = immediate, bit 6 = smudge
; ===============================================

; We define the dictionary with explicit headers.
; lastword tracks the previous header link.

; ===============================================
; SECTION 1: INNER INTERPRETER
; ===============================================

; docolon: start a colon definition
; On entry: W (HL) = CFA of called word
; Push IP (DE) to return stack, set IP = PFA = W+3
docolon:
        ; push IP to return stack
        LHLD RSP_PTR
        DCX H
        MOV M,D         ; push IP hi
        DCX H
        MOV M,E         ; push IP lo
        SHLD RSP_PTR
        ; set IP = PFA (W+3: skip CALL docolon = 3 bytes)
        ; W was in HL when docolon was called
        ; but HL was clobbered loading RSP - need to re-derive
        ; W is the CFA address. We need W+3.
        ; The CALL instruction that got us here left return address on 8080 stack
        ; Actually on 8080, CALL pushes return address (= CFA+3 for 3-byte CALL)
        ; and jumps to docolon. The return address IS the PFA.
        ; So we can pop it into DE (new IP).
        POP D           ; DE = CFA+3 (return address from CALL docolon)
        INX D           ; skip reserved DW slot: CFA+4
        INX D           ; DE = CFA+5 = start of thread
        JMP donext

; CFA LAYOUT (new unified layout after CREATE):
;
;   CFA+0: CDh         CALL opcode
;   CFA+1: lo(handler) \  handler = dovar / docon / docolon / dodoes
;   CFA+2: hi(handler) /
;   CFA+3: lo(does_body)  \ reserved slot: 0 for non-DOES> words;
;   CFA+4: hi(does_body)  /   does_body ptr written here by pardoes
;   CFA+5: data...         user data (comma'd by defining/colon word)
;
; CREATE always writes CDh/lo(dovar)/hi(dovar)/00h/00h (5 bytes),
; then sets HERE to CFA+5 so user data starts there.
; CONSTANT/VALUE patch CFA+1..2 to docon after CREATE.
; COLON      patches CFA+1..2 to docolon after CREATE.
; DOES>      patches CFA+1..2 to dodoes and CFA+3..4 to does_body via pardoes.

; docon: code for CONSTANT / VALUE
; CFA+5 = data (the constant value)
docon:
        POP H           ; HL = CFA+3 (return addr from CALL docon)
        INX H           ; HL = CFA+4
        INX H           ; HL = CFA+5 = data address
        PUSH B          ; push old TOS
        MOV C,M         ; BC = constant value (lo)
        INX H
        MOV B,M         ; BC = constant value (hi)
        JMP donext

; do2con: code for 2CONSTANT / 2VALUE.  Data at CFA+5 = x2 (low addr), CFA+7 = x1
do2con:
        POP H           ; HL = CFA+3
        INX H
        INX H           ; HL = CFA+5
        PUSH B          ; save old TOS
        INX H
        INX H           ; HL = CFA+7
        MOV C,M
        INX H
        MOV B,M         ; BC = x1
        PUSH B
        DCX H
        DCX H
        DCX H           ; HL = CFA+5
        MOV C,M
        INX H
        MOV B,M         ; BC = x2 (TOS)
        JMP donext

; dovar: code for VARIABLE / CREATE'd words
; CFA+5 = data address
dovar:
        POP H           ; HL = CFA+3 (return addr from CALL dovar)
        INX H           ; HL = CFA+4
        INX H           ; HL = CFA+5 = data address
        PUSH B          ; push old TOS
        MOV C,L         ; BC = data address
        MOV B,H
        JMP donext

; dodoes: code for DOES> words
; CFA layout (see docon comment above):
;   CFA+3: lo(does_body) — per-word, written by pardoes
;   CFA+4: hi(does_body)
;   CFA+5: user data
; On entry: BC=TOS, DE=caller's IP
; 8080 CALL pushed CFA+3 as return address on hardware SP
dodoes:
        ; Save caller's IP (DE) to RSP first
        LHLD RSP_PTR
        DCX H
        MOV M,D
        DCX H
        MOV M,E
        SHLD RSP_PTR
        ; Read does_body ptr from CFA+3..4, advance to data at CFA+5
        POP H           ; HL = CFA+3
        MOV E,M         ; E = lo(does_body)
        INX H
        MOV D,M         ; D = hi → DE = new IP (does_body)
        INX H           ; HL = CFA+5 = data address
        PUSH B          ; save old TOS
        MOV C,L
        MOV B,H         ; BC = data address
        JMP donext

; (DOES>): runtime word compiled by DOES>
; Called inside a defining word after CREATE has run.
; DE=IP points at [DW does_body_addr] in defining word's thread.
; Action:
;   1. Find LAST's CFA (via LAST user var)
;   2. Write does_body_addr into CFA+3 (per-word slot)
;   3. Patch CFA+0..2 to CALL dodoes
;   4. EXIT the defining word
pardoes:
        ; Step 1: read does_body_addr from thread [IP], advance IP by 2
        MOV L,E
        MOV H,D         ; HL = IP
        MOV A,M
        INX H
        MOV E,A         ; E = lo(does_body)
        MOV A,M
        INX H           ; HL = IP+2 (new IP after consuming the DW)
        PUSH H          ; save new IP on 8080 stack
        MOV H,A
        MOV L,E         ; HL = does_body_addr
        ; Step 2: find LAST's CFA
        PUSH H          ; save does_body_addr
        LHLD UP_PTR
        LXI D,U_LAST
        DAD D           ; HL = addr of LAST user variable
        MOV E,M
        INX H
        MOV D,M         ; DE = LFA of last-defined word
        XCHG            ; HL = LFA
        ; walk past link(2) + flags(1) + len(1) + name(len) to reach CFA
        INX H
        INX H
        INX H           ; HL = LFA+3 = length byte
        MOV A,M         ; A = name length
        INX H           ; HL = LFA+4 = first name char
pd_cfalp:
        ORA A
        JZ  pd_patch
        INX H
        DCR A
        JMP pd_cfalp
pd_patch:
        ; HL = CFA — patch bytes 0..2 to CALL dodoes
        MVI M,0CDh
        INX H
        MVI M,low dodoes
        INX H
        MVI M,high dodoes
        INX H           ; HL = CFA+3 = per-word does_body slot
        ; Step 3: write does_body_addr into CFA+3..4
        POP D           ; DE = does_body_addr
        MOV M,E         ; CFA+3 = lo(does_body)
        INX H
        MOV M,D         ; CFA+4 = hi(does_body)
        ; Step 4: EXIT defining word — restore caller's IP from RSP
        POP H           ; discard the new-IP we saved (pardoes is exiting)
        LHLD RSP_PTR
        MOV E,M
        INX H
        MOV D,M
        INX H
        SHLD RSP_PTR    ; pop one cell from RSP
        JMP donext

; ===============================================
; SECTION 2: THE FORTH DICTIONARY
; ===============================================

; Header format used below:
;   PREV_LINK DW (address of previous header)
;   DB 0           immediate flag (0=normal, 80h=immediate)
;   DB len, 'N','A','M','E',...
;   CALL docolon (or inline code)

; We track link chain with label "link_xxx"

; =====================
; EXIT  ( -- )  R: addr --
; =====================
link_EXIT equ 0         ; first word, no previous

; =====================
; EMIT_DBG  ( c -- )  debug: print C and discard (CODE word, not in dict)
; Used only via DW EMIT_DBG in threaded code.
; =====================
EMIT_DBG:
        MOV A,C         ; A = char to print (low byte of TOS)
        CALL serial_tx  ; print it
        POP B           ; discard TOS, restore previous TOS
        JMP donext

; =====================
; SP_DBG  ( -- )  debug: print '|SP=xxxx|' without touching stack/regs
; =====================
SP_DBG:
        ; Save DE (IP) and BC (TOS) in scratch, print SP, restore
        MOV A,D
        STA UD_QUO
        MOV A,E
        STA UD_QUO+1
        MOV A,B
        STA UD_DIV
        MOV A,C
        STA UD_DIV+1
        MVI A,'|'
        CALL serial_tx
        LXI H,0
        DAD SP              ; HL = SP
        MOV A,H
        STA UM_IP           ; save SP_hi
        MOV A,L
        STA UM_IP+1         ; save SP_lo
        LDA UM_IP
        CALL ud_printhex    ; print SP_hi (ud_printhex clobbers L, that's ok)
        LDA UM_IP+1
        CALL ud_printhex    ; print SP_lo
        MVI A,'|'
        CALL serial_tx
        LDA UD_QUO
        MOV D,A
        LDA UD_QUO+1
        MOV E,A
        LDA UD_DIV
        MOV B,A
        LDA UD_DIV+1
        MOV C,A
        JMP donext

h_EXIT:
        DW link_EXIT
        DB 0            ; not immediate
        DB 4,'E','X','I','T'
EXIT:
        ; pop IP from return stack
        LHLD RSP_PTR
        MOV E,M
        INX H
        MOV D,M
        INX H
        SHLD RSP_PTR
        JMP donext

; =====================
; (LIT)  ( -- n )  push inline literal
; =====================
h_LIT:
        DW h_EXIT
        DB 0
        DB 5,'(','L','I','T',')'
lit:
        PUSH B          ; push old TOS
        XCHG            ; HL = IP
        MOV C,M
        INX H
        MOV B,M
        INX H           ; BC = literal, HL = IP+2
        XCHG            ; DE = IP+2
        JMP donext

; =====================
; EXECUTE  ( xt -- )
; =====================
h_EXECUTE:
        DW h_LIT
        DB 0
        DB 7,'E','X','E','C','U','T','E'
EXECUTE:
        ; xt in BC (TOS). Save xt to UD_DLO scratch, then pop new TOS if PSP not empty.
        MOV A,C
        STA UD_DLO
        MOV A,B
        STA UD_DLO+1
        ; Check if PSP empty (SP >= PSTACK+2). Use HL=SP.
        LXI H,0
        DAD SP              ; HL = SP
        MOV A,H
        CPI (PSTACK+2) >> 8
        JNZ exec_pop
        MOV A,L
        CPI (PSTACK+2) & 0FFh
        JNC exec_nopop      ; SP >= PSTACK+2: truly empty, don't pop
exec_pop:
        POP B               ; BC = new TOS
        JMP exec_done
exec_nopop:
        LXI B,0             ; BC = 0 (PSP was empty, no valid TOS below xt)
exec_done:
        LHLD UD_DLO         ; HL = xt
        PCHL                ; jump to xt (its code field)

; =====================
; +  ( n1 n2 -- n1+n2 )
; =====================
h_PLUS:
        DW h_EXECUTE
        DB 0
        DB 1,'+'
PLUS:
        POP H           ; HL = n1
        DAD B           ; HL = n1+n2
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; -  ( n1 n2 -- n1-n2 )
; =====================
h_MINUS:
        DW h_PLUS
        DB 0
        DB 1,'-'
MINUS:
        POP H           ; HL = n1
        MOV A,L
        SUB C
        MOV L,A
        MOV A,H
        SBB B
        MOV H,A
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; 1+  ( n -- n+1 )
; =====================
h_ONEPLUS:
        DW h_MINUS
        DB 0
        DB 2,'1','+'
ONEPLUS:
        INX B
        JMP donext

; =====================
; 1-  ( n -- n-1 )
; =====================
h_ONEMINUS:
        DW h_ONEPLUS
        DB 0
        DB 2,'1','-'
ONEMINUS:
        DCX B
        JMP donext

; =====================
; 2+  ( n -- n+2 )
; =====================
h_TWOPLUS:
        DW h_ONEMINUS
        DB 0
        DB 2,'2','+'
TWOPLUS:
        INX B
        INX B
        JMP donext

; =====================
; 2*  ( n -- n*2 )
; =====================
h_TWOSTAR:
        DW h_TWOPLUS
        DB 0
        DB 2,'2','*'
TWOSTAR:
        MOV A,C
        ADD C
        MOV C,A
        MOV A,B
        ADC B
        MOV B,A
        JMP donext

; =====================
; 2/  ( n -- n/2 ) arithmetic right shift
; =====================
h_TWOSLASH:
        DW h_TWOSTAR
        DB 0
        DB 2,'2','/'
TWOSLASH:
        MOV A,B
        RAL             ; get sign into carry
        MOV A,B
        RAR             ; shift B right with sign
        MOV B,A
        MOV A,C
        RAR             ; shift C right
        MOV C,A
        JMP donext

; =====================
; AND  ( n1 n2 -- n1&n2 )
; =====================
h_AND:
        DW h_TWOSLASH
        DB 0
        DB 3,'A','N','D'
AND:
        POP H
        MOV A,C
        ANA L
        MOV C,A
        MOV A,B
        ANA H
        MOV B,A
        JMP donext

; =====================
; OR  ( n1 n2 -- n1|n2 )
; =====================
h_OR:
        DW h_AND
        DB 0
        DB 2,'O','R'
OR:
        POP H
        MOV A,C
        ORA L
        MOV C,A
        MOV A,B
        ORA H
        MOV B,A
        JMP donext

; =====================
; XOR  ( n1 n2 -- n1^n2 )
; =====================
h_XOR:
        DW h_OR
        DB 0
        DB 3,'X','O','R'
XOR_w:
        POP H
        MOV A,C
        XRA L
        MOV C,A
        MOV A,B
        XRA H
        MOV B,A
        JMP donext

; =====================
; INVERT  ( n -- ~n )
; =====================
h_INVERT:
        DW h_XOR
        DB 0
        DB 6,'I','N','V','E','R','T'
INVERT:
        MOV A,C
        CMA
        MOV C,A
        MOV A,B
        CMA
        MOV B,A
        JMP donext

; =====================
; NEGATE  ( n -- -n )
; =====================
h_NEGATE:
        DW h_INVERT
        DB 0
        DB 6,'N','E','G','A','T','E'
NEGATE:
        MOV A,C
        CMA
        ADI 1
        MOV C,A
        MOV A,B
        CMA
        ACI 0
        MOV B,A
        JMP donext

; =====================
; DNEGATE  ( d -- -d )
; =====================
h_DNEGATE:
        DW h_NEGATE
        DB 0
        DB 7,'D','N','E','G','A','T','E'
DNEGATE:
        ; Stack: ( d_lo d_hi -- )  BC=d_hi, [SP]=d_lo
        POP H           ; HL = d_lo
        ; negate HL:BC as 32-bit
        MOV A,L
        CMA
        MOV L,A
        MOV A,H
        CMA
        MOV H,A
        MOV A,C
        CMA
        MOV C,A
        MOV A,B
        CMA
        MOV B,A
        ; add 1 to 32-bit ~d
        INX H           ; HL+1
        MOV A,H
        ORA L
        JNZ dn_no_carry  ; if HL != 0, no carry into BC
        INX B           ; carry into BC
dn_no_carry:
        PUSH H          ; push d_lo back
        JMP donext

; =====================
; >  ( n1 n2 -- flag )
; =====================
h_GREATER:
        DW h_DNEGATE
        DB 0
        DB 1,'>'
GREATER:
        ; ( n1 n2 -- flag )   flag=-1 if n1>n2
        POP H           ; HL=n1, BC=n2
        ; if signs differ, n1>n2 iff n2 is negative; else test sign of n2-n1
        MOV A,H
        XRA B
        JP  gt_same
        MOV A,B
        ORA A
        JM  gt_true
        JMP gt_false
gt_same:
        MOV A,C
        SUB L
        MOV A,B
        SBB H
        JM  gt_true
gt_false:
        MVI B,0
        MVI C,0
        JMP donext
gt_true:
        MVI B,0FFh
        MVI C,0FFh
        JMP donext

; =====================
; <  ( n1 n2 -- flag )
; =====================
h_LESS:
        DW h_GREATER
        DB 0
        DB 1,'<'
LESS:
        ; ( n1 n2 -- flag )   flag=-1 if n1<n2
        POP H           ; HL=n1, BC=n2
        ; if signs differ, n1<n2 iff n1 is negative; else test sign of n1-n2
        MOV A,H
        XRA B
        JP  lt_same
        MOV A,H
        ORA A
        JM  lt_true
        JMP lt_false
lt_same:
        MOV A,L
        SUB C
        MOV A,H
        SBB B
        JM  lt_true
lt_false:
        MVI B,0
        MVI C,0
        JMP donext
lt_true:
        MVI B,0FFh
        MVI C,0FFh
        JMP donext

; =====================
; =  ( n1 n2 -- flag )
; =====================
h_EQUAL:
        DW h_LESS
        DB 0
        DB 1,'='
EQUAL:
        POP H           ; HL=n1
        MOV A,C
        SUB L
        JNZ eq_false
        MOV A,B
        SUB H
        JNZ eq_false
        MVI B,0FFh
        MVI C,0FFh
        JMP donext
eq_false:
        MVI B,0
        MVI C,0
        JMP donext

; =====================
; <>  ( n1 n2 -- flag )
; =====================
h_NOTEQUAL:
        DW h_EQUAL
        DB 0
        DB 2,'<','>'
NOTEQUAL:
        POP H
        MOV A,C
        SUB L
        JNZ ne_true
        MOV A,B
        SUB H
        JNZ ne_true
        MVI B,0
        MVI C,0
        JMP donext
ne_true:
        MVI B,0FFh
        MVI C,0FFh
        JMP donext

; =====================
; 0=  ( n -- flag )
; =====================
h_ZEROEQUAL:
        DW h_NOTEQUAL
        DB 0
        DB 2,'0','='
ZEROEQUAL:
        MOV A,B
        ORA C
        JNZ ze_false
        MVI B,0FFh
        MVI C,0FFh
        JMP donext
ze_false:
        MVI B,0
        MVI C,0
        JMP donext

; =====================
; 0<  ( n -- flag )
; =====================
h_ZEROLESS:
        DW h_ZEROEQUAL
        DB 0
        DB 2,'0','<'
ZEROLESS:
        MOV A,B
        RAL             ; sign into carry
        MVI B,0
        MVI C,0
        JNC donext
        MVI B,0FFh
        MVI C,0FFh
        JMP donext

; =====================
; U<  ( u1 u2 -- flag )  unsigned less than
; =====================
h_ULESS:
        DW h_ZEROLESS
        DB 0
        DB 2,'U','<'
ULESS:
        POP H           ; HL=u1, BC=u2
        MOV A,L
        SUB C
        MOV A,H
        SBB B
        JC  ul_true
        MVI B,0
        MVI C,0
        JMP donext
ul_true:
        MVI B,0FFh
        MVI C,0FFh
        JMP donext

; =====================
; DROP  ( n -- )
; =====================
h_DROP:
        DW h_ULESS
        DB 0
        DB 4,'D','R','O','P'
DROP:
        POP B
        JMP donext

; =====================
; DUP  ( n -- n n )
; =====================
h_DUP:
        DW h_DROP
        DB 0
        DB 3,'D','U','P'
DUP:
        PUSH B
        JMP donext

; =====================
; ?DUP  ( n -- n n | 0 )
; =====================
h_QDUP:
        DW h_DUP
        DB 0
        DB 4,'?','D','U','P'
QDUP:
        MOV A,B
        ORA C
        JZ  donext      ; zero: leave as is
        PUSH B
        JMP donext

; =====================
; SWAP  ( n1 n2 -- n2 n1 )
; =====================
h_SWAP:
        DW h_QDUP
        DB 0
        DB 4,'S','W','A','P'
SWAP:
        POP H
        PUSH B
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; OVER  ( n1 n2 -- n1 n2 n1 )
; =====================
h_OVER:
        DW h_SWAP
        DB 0
        DB 4,'O','V','E','R'
OVER:
        POP H           ; HL = n1
        PUSH H          ; restore n1 to stack
        PUSH B          ; push n2
        MOV C,L
        MOV B,H         ; BC = n1
        JMP donext

; =====================
; ROT  ( n1 n2 n3 -- n2 n3 n1 )
; =====================
h_ROT:
        DW h_OVER
        DB 0
        DB 3,'R','O','T'
ROT:
        ; BC=n3, [SP]=n2 lo/hi, [SP+2]=n1 lo/hi
        POP H           ; HL=n2
        XTHL            ; HL=n1, [SP]=n2
        PUSH B          ; push n3, [SP]=n3, [SP+2]=n2, [SP+4]=n1
        MOV C,L
        MOV B,H         ; BC=n1
        JMP donext

; =====================
; >R  ( n -- )  R: -- n
; =====================
h_TOR:
        DW h_ROT
        DB 0
        DB 2,'>','R'
TOR:
        LHLD RSP_PTR
        DCX H
        MOV M,B         ; push BC hi to RSP
        DCX H
        MOV M,C         ; push BC lo to RSP
        SHLD RSP_PTR
        POP B           ; new TOS
        JMP donext

; =====================
; R>  ( -- n )  R: n --
; =====================
h_RFROM:
        DW h_TOR
        DB 0
        DB 2,'R','>'
RFROM:
        PUSH B          ; push old TOS
        LHLD RSP_PTR
        MOV C,M
        INX H
        MOV B,M
        INX H
        SHLD RSP_PTR
        JMP donext

; =====================
; R@  ( -- n )  R: n -- n
; =====================
h_RFETCH:
        DW h_RFROM
        DB 0
        DB 2,'R','@'
RFETCH:
        PUSH B
        LHLD RSP_PTR
        MOV C,M
        INX H
        MOV B,M
        JMP donext

; =====================
; SP@  ( -- addr )  get param stack pointer
; =====================
h_SPFETCH:
        DW h_RFETCH
        DB 0
        DB 3,'S','P','@'
SPFETCH:
        PUSH B          ; push old TOS (make room)
        MOV H,B         ; save old BC... no, we need SP
        ; After PUSH B, SP points to old TOS on stack
        ; We want the SP value BEFORE the push (pointing to old TOS location)
        ; But we already pushed. SP now = addr of old TOS.
        ; That's actually what we want: addr of TOS slot = current SP
        MOV L,A         ; can't use A for SP
        ; Use SPHL / HLSP... 8080 doesn't have HLSP
        ; Trick: XTHL gets SP value indirectly
        ; Actually: XTHL exchanges HL with [SP], meaning HL becomes old value at stack top
        ; We need: LXI H, 0 / DAD SP
        LXI H, 0
        DAD SP          ; HL = SP (current stack pointer)
        ; HL now points to [BC_old we just pushed]
        ; That is the address of TOS, which is what SP@ returns
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; SP!  ( addr -- )  set param stack pointer
; =====================
h_SPSTORE:
        DW h_SPFETCH
        DB 0
        DB 3,'S','P','!'
SPSTORE:
        MOV H,B
        MOV L,C
        SPHL            ; SP = HL = addr
        POP B           ; new TOS
        JMP donext

; =====================
; RP@  ( -- addr )
; =====================
h_RPFETCH:
        DW h_SPSTORE
        DB 0
        DB 3,'R','P','@'
RPFETCH:
        PUSH B
        LHLD RSP_PTR
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; RP!  ( addr -- )
; =====================
h_RPSTORE:
        DW h_RPFETCH
        DB 0
        DB 3,'R','P','!'
RPSTORE:
        SHLD RSP_PTR    ; wait, we need BC not HL
        MOV H,B
        MOV L,C
        SHLD RSP_PTR
        POP B
        JMP donext

; =====================
; @  ( addr -- n )
; =====================
h_FETCH:
        DW h_RPSTORE
        DB 0
        DB 1,'@'
FETCH:
        MOV H,B
        MOV L,C
        MOV C,M
        INX H
        MOV B,M
        JMP donext

; =====================
; !  ( n addr -- )
; =====================
h_STORE:
        DW h_FETCH
        DB 0
        DB 1,'!'
STORE:
        MOV H,B
        MOV L,C         ; HL = addr
        POP B           ; BC = n
        MOV M,C         ; store lo
        INX H
        MOV M,B         ; store hi
        POP B           ; new TOS
        JMP donext

; =====================
; C@  ( addr -- c )
; =====================
h_CFETCH:
        DW h_STORE
        DB 0
        DB 2,'C','@'
CFETCH:
        MOV H,B
        MOV L,C
        MOV C,M
        MVI B,0
        JMP donext

; =====================
; C!  ( c addr -- )
; =====================
h_CSTORE:
        DW h_CFETCH
        DB 0
        DB 2,'C','!'
CSTORE:
        MOV H,B
        MOV L,C         ; HL = addr
        POP B           ; BC = c
        MOV M,C         ; store byte
        POP B           ; new TOS
        JMP donext

; =====================
; 2@  ( addr -- d )
; =====================
h_TWOFETCH:
        DW h_CSTORE
        DB 0
        DB 2,'2','@'
TWOFETCH:
        ; ( a-addr -- x1 x2 )  x2 (TOS) is the cell at a-addr, x1 the next cell
        MOV H,B
        MOV L,C         ; HL = addr
        INX H
        INX H           ; HL = addr+2
        MOV A,M
        INX H
        MOV H,M
        MOV L,A         ; HL = cell at addr+2
        PUSH H          ; becomes NOS
        MOV H,B
        MOV L,C         ; HL = addr
        MOV A,M
        INX H
        MOV B,M
        MOV C,A         ; BC = cell at addr (TOS)
        JMP donext

; =====================
; 2!  ( d addr -- )
; =====================
h_TWOSTORE:
        DW h_TWOFETCH
        DB 0
        DB 2,'2','!'
TWOSTORE:
        ; ( x1 x2 a-addr -- )  x2 -> [addr], x1 -> [addr+2].  DE (IP) untouched.
        MOV H,B
        MOV L,C         ; HL = addr
        POP B           ; BC = x2
        MOV M,C
        INX H
        MOV M,B
        INX H
        POP B           ; BC = x1
        MOV M,C
        INX H
        MOV M,B
        POP B           ; new TOS
        JMP donext

; =====================
; +!  ( n addr -- )
; =====================
h_PLUSSTORE:
        DW h_TWOSTORE
        DB 0
        DB 2,'+','!'
PLUSSTORE:
        MOV H,B
        MOV L,C         ; HL = addr
        POP B           ; BC = n
        MOV A,M
        ADD C
        MOV M,A
        INX H
        MOV A,M
        ADC B
        MOV M,A
        POP B
        JMP donext

; =====================
; BRANCH  ( -- )  unconditional branch
; =====================
h_BRANCH:
        DW h_PLUSSTORE
        DB 0
        DB 6,'B','R','A','N','C','H'
BRANCH:
        XCHG            ; HL = IP
        MOV E,M
        INX H
        MOV D,M         ; DE = branch target
        JMP donext

; =====================
; ?BRANCH  ( flag -- )  conditional branch
; =====================
h_QBRANCH:
        DW h_BRANCH
        DB 0
        DB 7,'?','B','R','A','N','C','H'
QBRANCH:
        MOV A,B
        ORA C
        POP B           ; new TOS
        JNZ qb_skip     ; non-zero (true): skip branch
        XCHG            ; HL = IP
        MOV E,M
        INX H
        MOV D,M         ; DE = branch target
        JMP donext
qb_skip:
        ; skip the branch address
        XCHG
        INX H
        INX H
        XCHG
        JMP donext

; =====================
; (do)  ( limit index -- )  R: -- sys
; =====================
h_XDO:
        DW h_QBRANCH
        DB 0
        DB 4,'(','d','o',')'
xdo:
        ; ( limit index -- )  R: -- limit index
        ; BC=index (TOS), [SP]=limit (PSP), DE=IP (must preserve throughout)
        ;
        ; Rstack layout after (RSP_PTR points to lowest byte = index_lo):
        ;   [RSP+0] = index_lo
        ;   [RSP+1] = index_hi
        ;   [RSP+2] = limit_lo
        ;   [RSP+3] = limit_hi
        ;
        ; Strategy: save index (BC) and limit (popped) to scratch cells,
        ; then write all 4 bytes to rstack using A register one at a time
        ; to avoid any HL collision with LHLD/SHLD.
        ;
        ; Step 1: save index from BC to UD_DHI scratch
        MOV H,B
        MOV L,C
        SHLD UD_DHI         ; UD_DHI = index (hi=B, lo=C)
        ; Step 2: pop limit from PSP into HL, save to UD_DLO scratch
        POP H               ; HL = limit (DE=IP unaffected by POP H)
        SHLD UD_DLO         ; UD_DLO = limit (hi=H, lo=L)
        ; Step 3: load old RSP, subtract 4 to get new RSP, save it
        LHLD RSP_PTR        ; HL = old RSP
        DCX H
        DCX H
        DCX H
        DCX H               ; HL = new RSP = old RSP - 4
        SHLD RSP_PTR        ; RSP_PTR = new RSP
        ; Step 4: write index bytes at [new_RSP+0] and [new_RSP+1]
        ; HL still = new RSP
        LDA UD_DHI+0        ; A = index lo  (UD_DHI is lo-byte first: lo at +0, hi at +1)
        MOV M,A             ; [new_RSP+0] = index_lo
        INX H
        LDA UD_DHI+1        ; A = index hi
        MOV M,A             ; [new_RSP+1] = index_hi
        ; Step 5: write limit bytes at [new_RSP+2] and [new_RSP+3]
        INX H
        LDA UD_DLO+0        ; A = limit lo
        MOV M,A             ; [new_RSP+2] = limit_lo
        INX H
        LDA UD_DLO+1        ; A = limit hi
        MOV M,A             ; [new_RSP+3] = limit_hi
        ; Step 6: pop new PSP TOS into BC
        POP B               ; BC = new TOS (stack now has one fewer item)
        JMP donext

; =====================
; (loop)  ( -- )  R: limit index -- | limit index+1
; =====================
h_XLOOP:
        DW h_XDO
        DB 0
        DB 6,'(','l','o','o','p',')'
xloop:
        ; (loop) takes no stack items: BC=TOS must be preserved throughout.
        ; DE=IP must also be preserved (save to scratch).
        ;
        ; Save TOS (BC) and IP (DE) to scratch
        MOV H,B
        MOV L,C
        SHLD XL_TOS         ; XL_TOS = TOS (BC save) -- separate from UD_DHI used by xdo
        MOV H,D
        MOV L,E
        SHLD UD_DLO         ; UD_DLO = IP (save)
        ; LEAVE pending for this loop frame?  (LV_FRAME == RSP_PTR)
        LHLD RSP_PTR
        LDA LV_FRAME
        CMP L
        JNZ xl_noleave
        LDA LV_FRAME+1
        CMP H
        JNZ xl_noleave
        LXI H,0
        SHLD LV_FRAME
        JMP xloop_done
xl_noleave:
        ; Load index and limit from rstack into temp regs (BC/DE free to use)
        LHLD RSP_PTR        ; HL = RSP
        MOV E,M             ; index lo
        INX H
        MOV D,M             ; index hi  → DE = index
        INX H
        MOV C,M             ; limit lo
        INX H
        MOV B,M             ; limit hi  → BC = limit
        ; index+1
        INX D               ; DE = index+1
        ; compare (index+1) == limit: 16-bit equality
        MOV A,E
        SUB C               ; lo: (index+1)_lo - limit_lo
        MOV H,A             ; save lo result
        MOV A,D
        SBB B               ; hi: (index+1)_hi - limit_hi (with borrow)
        ORA H               ; OR both bytes: zero only if both are zero
        JZ  xloop_done      ; index+1 == limit: exit loop
        ; Store new index back at [RSP+0,1]
        LHLD RSP_PTR
        MOV M,E             ; [RSP+0] = (index+1) lo
        INX H
        MOV M,D             ; [RSP+1] = (index+1) hi
        ; Restore TOS into BC, restore IP, read branch-back address
        LHLD XL_TOS         ; HL = saved TOS
        MOV B,H
        MOV C,L             ; BC = TOS restored
        LHLD UD_DLO         ; HL = saved IP
        MOV E,M             ; branch lo
        INX H
        MOV D,M             ; branch hi  → DE = branch target (loop body addr)
        JMP donext
xloop_done:
        ; Pop loop frame from return stack (4 bytes)
        LHLD RSP_PTR
        INX H
        INX H
        INX H
        INX H
        SHLD RSP_PTR
        ; Restore TOS, restore IP, skip over branch address word in thread
        LHLD XL_TOS         ; HL = saved TOS
        MOV B,H
        MOV C,L             ; BC = TOS restored
        LHLD UD_DLO         ; HL = saved IP
        INX H
        INX H               ; skip the 2-byte branch address
        MOV D,H
        MOV E,L             ; DE = IP past branch word
        JMP donext

; =====================
; (+loop)  ( n -- )  R: limit index -- | limit index+n
; =====================
h_XPLUSLOOP:
        DW h_XLOOP
        DB 0
        DB 7,'(','+',6Ch,6Fh,6Fh,70h,')'
xplusloop:
        ; BC=increment (TOS), DE=IP (must preserve)
        ; ANS termination: ((new-limit) XOR (old-limit)) bit15 set → done
        ;
        ; Scratch usage:
        ;   UD_DLO = IP save
        ;   UD_DHI = increment save (so we can reload after using BC for limit)
        ;   SK_CHR = (old-limit) hi byte (for final XOR test)
        ;
        ; Step 1: save IP and increment to scratch
        MOV H,D
        MOV L,E
        SHLD UD_DLO         ; save IP
        MOV H,B
        MOV L,C
        SHLD UD_DHI         ; save increment
        ; LEAVE pending for this loop frame?  (LV_FRAME == RSP_PTR)
        LHLD RSP_PTR
        LDA LV_FRAME
        CMP L
        JNZ xpl_noleave
        LDA LV_FRAME+1
        CMP H
        JNZ xpl_noleave
        LXI H,0
        SHLD LV_FRAME
        JMP xpl_done
xpl_noleave:
        ; Step 2: load old_index and limit from rstack into registers
        LHLD RSP_PTR        ; HL = RSP
        MOV E,M             ; old_index lo
        INX H
        MOV D,M             ; old_index hi  → DE = old_index
        INX H
        MOV C,M             ; limit lo
        INX H
        MOV B,M             ; limit hi      → BC = limit
        ; Step 3: compute (old_index - limit) hi byte, save to SK_CHR
        MOV A,E
        SUB C               ; lo part (sets borrow)
        MOV A,D
        SBB B               ; A = (old - limit) hi
        STA SK_CHR          ; save for XOR test later
        ; Step 4: compute new_index = old_index + increment
        LHLD UD_DHI         ; HL = increment
        MOV A,E
        ADD L               ; old_lo + incr_lo
        MOV E,A
        MOV A,D
        ADC H               ; old_hi + incr_hi
        MOV D,A             ; DE = new_index
        ; Step 5: compute (new_index - limit) hi byte
        MOV A,E
        SUB C               ; lo part
        MOV A,D
        SBB B               ; A = (new - limit) hi
        ; Step 6: ANS termination XOR test
        LDA SK_CHR          ; A_old = (old - limit) hi (oops: this overwrites A)
        ; We need BOTH (new-limit) hi AND (old-limit) hi simultaneously.
        ; Save (new-limit) hi first, then XOR.
        ; The SBB result is in A from step 5; SK_CHR has the old result.
        ; Use H as temp: H = (new-limit) hi, then XOR with SK_CHR
        MOV H,A             ; wait — A was just overwritten by LDA SK_CHR
        ; LDA clobbers A. Restructure: save (new-limit) hi BEFORE LDA.
        ; --- inline fix: save to L before LDA ---
        ; Step 5b (redo): recompute new-limit and save properly
        MOV A,E
        SUB C
        MOV A,D
        SBB B               ; A = (new-limit) hi again
        MOV H,A             ; H = (new-limit) hi
        LDA SK_CHR          ; A = (old-limit) hi
        XRA H               ; A = (old-limit hi) XOR (new-limit hi)
        ; bit7 set (sign bit) → done
        JP  xpl_cont        ; bit7 clear: continue loop
        ; Fall through: done
xpl_done:
        ; Pop loop frame from rstack
        LHLD RSP_PTR
        INX H
        INX H
        INX H
        INX H
        SHLD RSP_PTR
        ; Restore IP, skip branch address
        LHLD UD_DLO
        INX H
        INX H
        MOV D,H
        MOV E,L
        POP B               ; new PSP TOS
        JMP donext
xpl_cont:
        ; Store new index back at [RSP+0,1]
        LHLD RSP_PTR
        MOV M,E
        INX H
        MOV M,D
        ; Restore IP, read branch-back address
        LHLD UD_DLO         ; HL = IP
        MOV E,M             ; branch lo
        INX H
        MOV D,M             ; branch hi → DE = loop body addr
        POP B               ; new PSP TOS
        JMP donext

; =====================
; I  ( -- index )  R: limit index --
; =====================
h_I:
        DW h_XPLUSLOOP
        DB 0
        DB 1,'I'
I_word:
        PUSH B
        LHLD RSP_PTR
        MOV C,M
        INX H
        MOV B,M
        JMP donext

; =====================
; J  ( -- outer_index )  R: lim2 idx2 lim1 idx1 --
; =====================
h_J:
        DW h_I
        DB 0
        DB 1,'J'
J_word:
        PUSH B
        LHLD RSP_PTR
        INX H
        INX H
        INX H
        INX H           ; skip inner loop (index+limit = 4 bytes)
        MOV C,M
        INX H
        MOV B,M
        JMP donext

; =====================
; UNLOOP  ( -- )  R: limit index --
; =====================
h_UNLOOP:
        DW h_J
        DB 0
        DB 6,'U','N','L','O','O','P'
UNLOOP:
        LHLD RSP_PTR
        INX H
        INX H
        INX H
        INX H
        SHLD RSP_PTR
        JMP donext

; =====================
; Shared serial subroutines (called from EMIT, KEY, ?KEY, TYPE, ACCEPT)
; serial_tx: send char in A; clobbers A only
; serial_rx: receive char into A; clobbers A only
; serial_rx_ready: check if char available; returns Z=1 if none, Z=0 if ready
; All use SPORT/DPORT/TXMASK/RXMASK from zero-page (set at boot)
; =====================
; =====================================================================
; Serial I/O subroutines - two concrete implementations, dispatched
; via jump vectors stored at boot time. No self-modifying code.
;
; SER_TX_VEC / SER_RX_VEC / SER_RXR_VEC are 3-byte JMP instructions
; patched at boot to jump to the right card's routine.
; =====================================================================

; Jump vectors (3 bytes each: C3 lo hi)
SER_TX_VEC:  JMP sio_tx     ; patched at boot to sio_tx or sio2_tx
SER_RX_VEC:  JMP sio_rx     ; patched at boot to sio_rx or sio2_rx
SER_RXR_VEC: JMP sio_rxr    ; patched at boot to sio_rxr or sio2_rxr

; Thin wrappers called by EMIT/KEY/?KEY/TYPE/ACCEPT/dotq_do
serial_tx:
        JMP SER_TX_VEC
serial_rx:
        JMP SER_RX_VEC
serial_rx_ready:
        JMP SER_RXR_VEC

; ------------------------------------------------------------------
; 88-SIO implementation (ports 00h status, 01h data)
; The 88-SIO status bits are ACTIVE LOW:
; TX: bit7=0 means ready to transmit (bit7=1 = busy)
; RX: bit0=0 means a character is waiting (bit0=1 = none)
; ------------------------------------------------------------------
sio_tx:
        PUSH PSW            ; save char
sio_tx_wait:
        IN  00h             ; read status port
        ANI 80h             ; bit 7: 1=busy
        JNZ sio_tx_wait     ; nonzero = busy, wait
        POP PSW             ; restore char
        OUT 01h             ; send to data port
        RET

sio_rx:
sio_rx_wait:
        IN  00h             ; read status port
        ANI 01h             ; bit 0: 0=char waiting, 1=none
        JNZ sio_rx_wait     ; nonzero = no char, wait
        IN  01h             ; read char from data port
        RET

sio_rxr:
        IN  00h             ; read status port
        ANI 01h             ; bit 0: 0=char waiting
        XRI 01h             ; invert: nonzero = char waiting
        RET                 ; Z=0 char ready, Z=1 none

; ------------------------------------------------------------------
; 88-2SIO implementation (ports 10h status, 11h data)
; TX: bit1=1 means READY
; RX: bit0=1 means char ready
; ------------------------------------------------------------------
sio2_tx:
        PUSH PSW            ; save char
sio2_tx_wait:
        IN  10h             ; read status port
        ANI 02h             ; bit 1: 1=TX ready
        JZ  sio2_tx_wait    ; zero = not ready, wait
        POP PSW             ; restore char
        OUT 11h             ; send to data port
        RET

sio2_rx:
sio2_rx_wait:
        IN  10h             ; read status port
        ANI 01h             ; bit 0: 1=char ready
        JZ  sio2_rx_wait    ; zero = no char, wait
        IN  11h             ; read char from data port
        RET

sio2_rxr:
        IN  10h             ; read status port
        ANI 01h             ; bit 0: 1=char ready
        RET                 ; Z=0 char ready, Z=1 none

; =====================
; EMIT  ( c -- )  output character
; =====================
h_EMIT:
        DW h_UNLOOP
        DB 0
        DB 4,'E','M','I','T'
EMIT:
        MOV A,C         ; char to send
        CALL serial_tx
        POP B           ; restore TOS
        JMP donext

; =====================
; KEY  ( -- c )  read character
; =====================
h_KEY:
        DW h_EMIT
        DB 0
        DB 3,'K','E','Y'
KEY:
        PUSH B          ; save TOS
        CALL serial_rx  ; A = received char
        MOV C,A
        MVI B,0
        JMP donext

; =====================
; ?KEY  ( -- c t | f )  non-blocking key check
; =====================
h_QKEY:
        DW h_KEY
        DB 0
        DB 4,'?','K','E','Y'
QKEY:
        PUSH B          ; save TOS
        CALL serial_rx_ready
        JZ  qkey_none   ; Z=1: no char
        CALL serial_rx  ; get the char
        MOV C,A
        MVI B,0
        PUSH B          ; push char
        MVI B,0FFh
        MVI C,0FFh      ; push true flag
        JMP donext
qkey_none:
        MVI B,0
        MVI C,0         ; push false
        JMP donext

; =====================
; (  ( -- )  parse comment  IMMEDIATE
; =====================
h_PAREN:
        DW h_QKEY
        DB 80h          ; immediate
        DB 1,'('
PAREN:
        ; skip to closing ) by scanning TIB from >IN
        ; BC=TOS DE=IP must be preserved; HL is free scratch
        ; Save IP to temp memory (cannot use PUSH — SP is PSP)
        XCHG                    ; HL = IP
        SHLD paren_ip_save      ; save IP
        XCHG                    ; DE = IP restored
        ; Load TIB base address into DE
        LHLD UAREA+U_TIB        ; HL = TIB base (LHLD reads 16-bit from fixed addr)
        XCHG                    ; DE = TIB base
        ; Load >IN into HL
        LHLD UAREA+U_TOIN       ; HL = >IN
        DAD D                   ; HL = TIB + >IN = scan ptr
        SHLD paren_ptr          ; save scan pointer
        ; compute limit = TIB_base + #TIB
        LHLD UAREA+U_NTIB       ; HL = #TIB
        DAD D                   ; HL = TIB_base + #TIB (DE still = TIB_base)
        SHLD paren_lim
paren_scan:
        LHLD paren_ptr          ; HL = current scan ptr
        XCHG                    ; DE = scan ptr
        LHLD paren_lim          ; HL = limit
        ; if scan_ptr >= limit: done (no ')' found)
        MOV A,E
        SUB L
        MOV A,D
        SBB H
        JNC paren_done
        XCHG                    ; HL = scan ptr
        MOV A,M                 ; read char
        INX H                   ; advance
        SHLD paren_ptr          ; save updated ptr
        CPI ')'
        JNZ paren_scan
paren_done:
        ; compute new >IN = paren_ptr - TIB_base
        LHLD paren_ptr          ; HL = updated scan ptr
        XCHG                    ; DE = updated scan ptr
        LHLD UAREA+U_TIB        ; HL = TIB base
        MOV A,E
        SUB L
        MOV L,A
        MOV A,D
        SBB H
        MOV H,A                 ; HL = new >IN = scan_ptr - TIB_base
        SHLD UAREA+U_TOIN
        ; restore IP
        LHLD paren_ip_save
        XCHG                    ; DE = IP
        JMP donext

paren_ip_save:  DW 0
paren_ptr:      DW 0
paren_lim:      DW 0

; =====================
; HERE  ( -- addr )  pointer to top of dictionary
; =====================
h_HERE:
        DW h_PAREN
        DB 0
        DB 4,'H','E','R','E'
HERE:
        PUSH B
        LXI H, VAR_DP
        MOV C,M
        INX H
        MOV B,M
        JMP donext

; HERE word must come after VAR_DP is defined in user area or as a variable.
; We'll put system variables in the user area. For now, define:
; VAR_DP is a 2-byte cell in RAM (the dictionary pointer).
; We'll set it up in COLD.

; =====================
; DP  ( -- addr )  address of dictionary pointer var
; =====================
h_DP:
        DW h_HERE
        DB 0
        DB 2,'D','P'
DP_word:
        PUSH B
        LXI H, VAR_DP
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; ALLOT  ( n -- )  advance HERE by n
; =====================
h_ALLOT:
        DW h_DP
        DB 0
        DB 5,'A','L','L','O','T'
ALLOT:
        LHLD VAR_DP
        DAD B           ; HL = DP + n
        SHLD VAR_DP
        POP B
        JMP donext

; =====================
; ,  ( n -- )  store n at HERE, advance HERE by 2
; =====================
h_COMMA:
        DW h_ALLOT
        DB 0
        DB 1,','
COMMA:
        LHLD VAR_DP
        MOV M,C
        INX H
        MOV M,B
        INX H
        SHLD VAR_DP
        POP B
        JMP donext

; =====================
; C,  ( c -- )  store byte at HERE, advance by 1
; =====================
h_CCOMMA:
        DW h_COMMA
        DB 0
        DB 2,'C',','
CCOMMA:
        LHLD VAR_DP
        MOV M,C
        INX H
        SHLD VAR_DP
        POP B
        JMP donext

; =====================
; RSHIFT  ( n u -- n>>u )
; =====================
h_RSHIFT:
        DW h_CCOMMA
        DB 0
        DB 6,'R','S','H','I','F','T'
RSHIFT:
        ; BC = shift count (u), [SP] = n
        MOV A,C         ; shift count (assume < 16)
        ORA A
        JZ  shift_zero
        MOV B,A         ; B = count (use B as counter, since RAR doesn't use it)
        POP H           ; HL = n
rs_loop:
        ; logical right shift HL by 1
        MOV A,H
        ORI 0           ; clear carry
        RAR             ; wait: RAR uses carry flag for MSB
        ; For logical shift: clear carry, then RAR
        ORA A           ; clears carry? No, ORA sets flags but not carry explicitly.
        ; Use XRA A to clear carry? No: RLC/RRC/RAL/RAR all use carry
        ; To do logical right shift:
        ;   STC then CMC to clear carry, then RAR
        ;   Or: shift 0 into MSB by: MOV A,H; RAR; MOV H,A; MOV A,L; RAR; MOV L,A
        ;   but we need carry=0 going in.
        STC
        CMC             ; carry = 0
        MOV A,H
        RAR
        MOV H,A
        MOV A,L
        RAR
        MOV L,A
        DCR B
        JNZ rs_loop
rs_done:
        MOV C,L
        MOV B,H
        JMP donext

shift_zero:
        POP B                   ; n unchanged, becomes TOS
        JMP donext

; =====================
; LSHIFT  ( n u -- n<<u )
; =====================
h_LSHIFT:
        DW h_RSHIFT
        DB 0
        DB 6,'L','S','H','I','F','T'
LSHIFT:
        MOV A,C
        ORA A
        JZ  shift_zero
        MOV B,A
        POP H
ls_loop:
        MOV A,L
        ADD L           ; shift left = add to itself
        MOV L,A
        MOV A,H
        ADC H
        MOV H,A
        DCR B
        JNZ ls_loop
ls_done:
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; UM*  ( u1 u2 -- ud )  unsigned multiply
; =====================
h_UMSTAR:
        DW h_LSHIFT
        DB 0
        DB 3,'U','M','*'
UMSTAR:
        ; ( u1 u2 -- ud )  BC=u2, [SP]=u1.  MSB-first shift-add, 16 iterations.
        ; Does not touch DE (IP) except via save/restore.
        MOV H,D
        MOV L,E
        SHLD UM_U2              ; save IP
        POP H
        SHLD UM_U1              ; multiplicand
        LXI H,0
        SHLD UM_RLO
        SHLD UM_RHI
        MVI A,16
        STA UM_IP               ; loop counter
umstar_loop:
        LHLD UM_RLO             ; result <<= 1 (32-bit)
        DAD H
        SHLD UM_RLO
        LHLD UM_RHI
        MOV A,L
        RAL
        MOV L,A
        MOV A,H
        RAL
        MOV H,A
        SHLD UM_RHI
        MOV H,B                 ; multiplier <<= 1, MSB -> carry
        MOV L,C
        DAD H
        MOV B,H
        MOV C,L
        JNC umstar_next
        LHLD UM_U1              ; result += multiplicand
        XCHG
        LHLD UM_RLO
        DAD D
        SHLD UM_RLO
        JNC umstar_next
        LHLD UM_RHI
        INX H
        SHLD UM_RHI
umstar_next:
        LXI H,UM_IP
        DCR M
        JNZ umstar_loop
        LHLD UM_RLO
        PUSH H                  ; low cell under TOS
        LHLD UM_RHI
        MOV B,H
        MOV C,L                 ; high cell is TOS
        LHLD UM_U2
        MOV D,H
        MOV E,L                 ; restore IP
        JMP donext

; =====================
; UM/MOD  ( ud u1 -- u2 u3 )  unsigned divide
; ud / u1 = u3 remainder u2
; =====================
h_UMMOD:
        DW h_UMSTAR
        DB 0
        DB 6,'U','M','/','M','O','D'
UMMOD:
        ; ( ud_lo ud_hi u1 -- u-rem u-quot )
        ; 32/16 unsigned divide using byte-at-a-time memory ops.
        ; DE=IP preserved throughout. No XCHG. No stack push/pop except setup.
        ;
        ; Memory layout (all in SCRATCH area):
        ;   UD_DLO: dividend lo word (2 bytes, lo first)
        ;   UD_DHI: partial remainder (2 bytes, lo first)
        ;   UD_DIV: divisor (2 bytes, lo first)
        ;   UD_QUO: quotient (2 bytes, lo first)
        ;   UM_U1H: temp for 33rd bit flag (1 byte)
        ;   UM_IP:  loop counter (1 byte)
        ;
        ; Save divisor (BC = u1 = divisor on entry)
        MOV A,C
        STA UD_DIV
        MOV A,B
        STA UD_DIV+1
        ; Pop ud_hi into UD_DHI
        POP H
        MOV A,L
        STA UD_DHI
        MOV A,H
        STA UD_DHI+1
        ; Pop ud_lo into UD_DLO
        POP H
        MOV A,L
        STA UD_DLO
        MOV A,H
        STA UD_DLO+1
        ; Init quotient = 0
        XRA A
        STA UD_QUO
        STA UD_QUO+1
        ; Loop 16 times
        MVI A,16
        STA UM_IP
udloop:
        ; Step 1: Shift DLO left 1 bit using DAD H (HL+HL = HL<<1, carry = old bit15)
        ; DAD H does NOT use ANI so carry propagates correctly.
        LDA UD_DLO
        MOV L,A
        LDA UD_DLO+1
        MOV H,A             ; HL = DLO
        DAD H               ; HL = DLO<<1, carry = old MSB of DLO_hi
        MOV A,L
        STA UD_DLO
        MOV A,H
        STA UD_DLO+1
        ; carry = old bit15 of DLO (now feeds into DHI shift)

        ; Step 2: Shift DHI left 1, carry in from DLO, carry out = 33rd bit
        LDA UD_DHI
        RAL
        STA UD_DHI
        LDA UD_DHI+1
        RAL
        STA UD_DHI+1
        ; Save 33rd bit (carry) before it gets clobbered
        MVI A,0
        RAL                 ; A = carry (0 or 1)
        STA UM_U1H          ; save 33rd bit

        ; Step 3: Shift quotient left 1 using DAD H
        LDA UD_QUO
        MOV L,A
        LDA UD_QUO+1
        MOV H,A             ; HL = QUO
        DAD H               ; HL = QUO<<1, carry = old MSB of QUO_hi (don't care)
        MOV A,L
        STA UD_QUO
        MOV A,H
        STA UD_QUO+1

        ; Step 4: Should we subtract DIV from DHI?
        ; Yes if: 33rd bit=1 (DHI overflowed), OR DHI >= DIV
        LDA UM_U1H
        ORA A               ; test 33rd bit
        JNZ udloop_sub      ; 33rd bit set: always subtract

        ; Compare DHI with DIV (unsigned): DHI - DIV, check borrow
        LDA UD_DHI          ; DHI lo
        MOV C,A
        LDA UD_DHI+1        ; DHI hi
        MOV B,A             ; BC = DHI
        LDA UD_DIV          ; DIV lo
        MOV L,A
        LDA UD_DIV+1        ; DIV hi
        MOV H,A             ; HL = DIV
        MOV A,C
        SUB L               ; A = DHI_lo - DIV_lo
        MOV A,B
        SBB H               ; A = DHI_hi - DIV_hi - borrow
        JC  udloop_no       ; borrow: DHI < DIV

udloop_sub:
        ; DHI -= DIV
        LDA UD_DHI
        MOV C,A
        LDA UD_DHI+1
        MOV B,A             ; BC = DHI
        LDA UD_DIV
        MOV L,A
        LDA UD_DIV+1
        MOV H,A             ; HL = DIV
        MOV A,C
        SUB L
        STA UD_DHI          ; DHI_lo -= DIV_lo
        MOV A,B
        SBB H
        STA UD_DHI+1        ; DHI_hi -= DIV_hi - borrow
        ; Set quotient bit 0
        LDA UD_QUO
        ORI 1
        STA UD_QUO

udloop_no:
        LDA UM_IP
        DCR A
        STA UM_IP
        JNZ udloop

        ; Result: push remainder, quotient in BC
        LDA UD_DHI
        MOV L,A
        LDA UD_DHI+1
        MOV H,A
        PUSH H              ; push remainder
        LDA UD_QUO
        MOV C,A
        LDA UD_QUO+1
        MOV B,A
        JMP donext

ud_printhex:
        ; Print A as 2 hex digits, preserves DE
        MOV L,A
        RRC
        RRC
        RRC
        RRC
        ANI 0Fh
        CALL ud_hexnib
        MOV A,L
        ANI 0Fh
        CALL ud_hexnib
        RET
ud_hexnib:
        CPI 10
        JC  ud_hexnib2
        ADI 7
ud_hexnib2:
        ADI '0'
        JMP serial_tx

; =====================
; M+  ( d n -- d )  add single to double
; =====================
h_MPLUS:
        DW h_UMMOD
        DB 0
        DB 2,'M','+'
MPLUS:
        ; Stack: ( d_lo d_hi n ) BC=n
        MOV H,D
        MOV L,E
        SHLD UD_DLO     ; save IP
        POP D           ; DE = d_hi
        POP H           ; HL = d_lo
        ; d_lo + sign_extend(n) = d_lo + {n_hi_extended, n}
        ; Just add n to 32-bit d:
        ; d_lo in HL, n_lo in C, n_hi in B (signed)
        MOV A,L
        ADD C
        MOV L,A
        MOV A,H
        ADC B
        MOV H,A
        ; carry into d_hi
        MOV A,E
        ACI 0
        MOV E,A
        MOV A,D
        ACI 0
        MOV D,A
        ; sign extend n further into d_hi:
        ; if n was negative (B had bit 7 set), we also need to add 0FFFFh to d_hi
        MOV A,B
        RAL
        JNC mp2_done
        ; n is negative: add 0FFFFh to d_hi
        DCX D           ; DE = d_hi - 1 (= d_hi + 0FFFFh)
mp2_done:
        PUSH H          ; push d_lo
        MOV C,E
        MOV B,D         ; BC = d_hi
        LHLD UD_DLO
        XCHG            ; DE = IP
        JMP donext

; =====================
; FILL  ( c-addr u c -- )
; =====================
h_FILL:
        DW h_MPLUS
        DB 0
        DB 4,'F','I','L','L'
FILL:
        ; ( c-addr u c -- )  BC=c, [SP]=u, [SP+2]=c-addr.  DE (IP) must stay untouched.
        MOV A,C
        STA SK_CHR              ; fill byte
        POP B                   ; BC = u
        POP H                   ; HL = c-addr
fill_loop:
        MOV A,B
        ORA C
        JZ  fill_done2
        LDA SK_CHR
        MOV M,A
        INX H
        DCX B
        JMP fill_loop
fill_done2:
        POP B                   ; new TOS
        JMP donext

; =====================
; CMOVE  ( src dst u -- )  move u bytes forward
; =====================
h_CMOVE:
        DW h_FILL
        DB 0
        DB 5,'C','M','O','V','E'
CMOVE:
        ; BC=u, [SP]=dst, [SP+2]=src
        MOV H,B
        MOV L,C
        SHLD CM_CNT
        POP H
        SHLD CM_DST
        POP H
        SHLD CM_SRC
        POP B
        ; loop
cm_loop:
        LHLD CM_CNT
        MOV A,L
        ORA H
        JZ  donext
        LHLD CM_SRC
        MOV A,M
        INX H
        SHLD CM_SRC
        LHLD CM_DST
        MOV M,A
        INX H
        SHLD CM_DST
        LHLD CM_CNT
        DCX H
        SHLD CM_CNT
        JMP cm_loop

; =====================
; CMOVE>  ( src dst u -- )  move u bytes backward
; =====================
h_CMOVEGT:
        DW h_CMOVE
        DB 0
        DB 6,'C','M','O','V','E','>'
CMOVEGT:
        ; ( src dst u -- )  copy u bytes backward (high to low addresses)
        ; TOS=u in BC, [SP]=dst, [SP+2]=src
        MOV H,B
        MOV L,C
        SHLD CM_CNT         ; save count
        POP H
        SHLD CM_DST         ; save dst
        POP H
        SHLD CM_SRC         ; save src
        POP B               ; restore new TOS
        ; check count zero
        LHLD CM_CNT
        MOV A,L
        ORA H
        JZ  donext
        ; advance src and dst to last byte: ptr += count-1
        ; Use HL arithmetic only — no XCHG (would clobber DE=IP)
        LHLD CM_SRC
        PUSH B              ; save TOS (BC) on PSP temporarily
        LHLD CM_CNT
        MOV B,H
        MOV C,L             ; BC = count (temporary, TOS already saved)
        LHLD CM_SRC
        DAD B               ; HL = src + count
        DCX H               ; HL = src + count - 1
        SHLD CM_SRC
        LHLD CM_DST
        DAD B               ; HL = dst + count
        DCX H               ; HL = dst + count - 1
        SHLD CM_DST
        POP B               ; restore TOS
cmgt_loop:
        LHLD CM_CNT
        MOV A,L
        ORA H
        JZ  donext
        LHLD CM_SRC
        MOV A,M
        DCX H
        SHLD CM_SRC
        LHLD CM_DST
        MOV M,A
        DCX H
        SHLD CM_DST
        LHLD CM_CNT
        DCX H
        SHLD CM_CNT
        JMP cmgt_loop

; =====================
; SKIP  ( c-addr u c -- c-addr' u' )  skip matching chars
; =====================
h_SKIP:
        DW h_CMOVEGT
        DB 0
        DB 4,'S','K','I','P'
SKIP:
        ; BC=c, [SP]=u, [SP+2]=c-addr
        MOV A,C
        STA SK_CHR
        POP H           ; HL = u
        SHLD CM_CNT
        POP D           ; DE = c-addr
        SHLD CM_SRC     ; reuse CM_SRC
skip_loop:
        LHLD CM_CNT
        MOV A,L
        ORA H
        JZ  skip_done
        LDAX D          ; get char at c-addr
        LDA SK_CHR
        CMP M           ; wait, that's wrong
        LDAX D
        MOV B,A
        LDA SK_CHR
        CMP B
        JNZ skip_done   ; char != c: done
        INX D
        LHLD CM_CNT
        DCX H
        SHLD CM_CNT
        JMP skip_loop
skip_done:
        PUSH D          ; push c-addr'
        LHLD CM_CNT
        MOV C,L
        MOV B,H         ; BC = u'
        JMP donext

; =====================
; SCAN  ( c-addr u c -- c-addr' u' )  scan for matching char
; =====================
h_SCAN:
        DW h_SKIP
        DB 0
        DB 4,'S','C','A','N'
SCAN:
        MOV A,C
        STA SK_CHR
        POP H
        SHLD CM_CNT
        POP D
        SHLD CM_SRC
scan_loop:
        LHLD CM_CNT
        MOV A,L
        ORA H
        JZ  scan_done
        LDAX D
        MOV B,A
        LDA SK_CHR
        CMP B
        JZ  scan_done   ; found it
        INX D
        LHLD CM_CNT
        DCX H
        SHLD CM_CNT
        JMP scan_loop
scan_done:
        PUSH D
        LHLD CM_CNT
        MOV C,L
        MOV B,H
        JMP donext

; =====================
; S=  ( c-addr1 u1 c-addr2 u2 -- n )  compare strings
; n=0 equal, n<0 s1<s2, n>0 s1>s2
; =====================
h_SEQUAL:
        DW h_SCAN
        DB 0
        DB 2,'S','='
SEQUAL:
        ; ( addr1 u1 addr2 u2 -- f )   f=-1 if equal, 0 if not
        ; BC=u2 on entry. Stack: [SP]=addr2, [SP+2]=u1, [SP+4]=addr1
        ; Step 1: save all to scratch. Use only HL, scratch cells.
        MOV H,B
        MOV L,C
        SHLD CM_CNT         ; save u2
        POP H
        SHLD CM_DST         ; save addr2
        POP H
        SHLD UM_IP          ; save u1 (reusing UM_IP scratch)
        POP H
        SHLD CM_SRC         ; save addr1
        ; Load u1, u2; compute min
        LHLD UM_IP          ; HL=u1
        MOV B,H
        MOV C,L   ; BC=u1 (temp; not "real" BC=TOS)
        LHLD CM_CNT         ; HL=u2
        ; Check u1==u2 first (required for equality)
        MOV A,L
        CMP C
        JNZ seq_unequal
        MOV A,H
        CMP B
        JNZ seq_unequal
        ; u1==u2, compare BC chars
        MOV A,B
        ORA C
        JZ  seq_equal       ; zero-length strings are equal
        ; BC = count = u1 = u2
seq_cmp:
        LHLD CM_SRC
        MOV A,M
        INX H
        SHLD CM_SRC
        MOV H,B
        MOV L,C   ; save count to HL momentarily
        MOV B,A             ; B = char1
        LHLD CM_DST
        MOV A,M
        INX H
        SHLD CM_DST
        CMP B               ; char2 == char1?
        JNZ seq_unequal
        ; Restore and decrement count
        MOV B,H
        MOV C,L   ; restore BC=count from HL
        DCX B               ; BC--
        MOV A,B
        ORA C
        JNZ seq_cmp
seq_equal:
        MVI B,0FFh
        MVI C,0FFh          ; TRUE = -1
        JMP donext
seq_unequal:
        MVI B,0
        MVI C,0             ; FALSE = 0
        JMP donext

; =====================
; PC!  ( port -- )  set I/O port (self-modifying)
; =====================
; PC! and PC@ are for the number conversion I/O port variable
; In CamelForth Z80 these use out (c),l and in c,(c)
; For 8080, we store/read the port cell directly
h_PCSTORE:
        DW h_SEQUAL
        DB 0
        DB 3,'P','C','!'
PCSTORE:
        ; BC = port number (not needed in 8080 - just a no-op or store)
        ; In this implementation, the port is set via SPORT/DPORT cells
        ; Just drop TOS
        POP B
        JMP donext

h_PCFETCH:
        DW h_PCSTORE
        DB 0
        DB 3,'P','C','@'
PCFETCH:
        ; Return current port number
        PUSH B
        LDA DPORT
        MOV C,A
        MVI B,0
        JMP donext

; =====================
; SYSTEM VARIABLES (in user area)
; =====================
; These are defined as DOUSER words - they return the address
; of the user variable cell.

; User variable offsets:
U_NEXT0 equ 0           ; (not used directly)
U_TIB   equ 0
U_BASE  equ 2
U_ATBL  equ 4           ; abort table
U_CNTXT equ 6           ; context (FORTH vocab ptr)
U_CURNT equ 8           ; current (compile vocab)
U_STATE equ 10
U_SPAN  equ 12
U_TOIN  equ 14          ; >IN
U_NTIB  equ 16          ; #TIB
U_DOTPAREN equ 18
U_RADIX equ 20          ; BASE
U_DP    equ 22          ; here ptr
U_SCR   equ 24
U_BLK   equ 26
U_HLD   equ 28
U_HANDLER equ 30        ; exception handler
U_LAST  equ 32          ; latest word

; The douser code field: returns UP + offset
douser:
        ; On entry: BC=old TOS, DE=IP (preserve!), stack top = PFA
        ; SP=PSP: CALL douser pushed PFA on the Forth param stack
        POP H           ; HL = PFA (address of DW U_xxx)
        PUSH B          ; push old TOS onto param stack
        MOV C,M         ; C = offset lo
        INX H
        MOV B,M         ; B = offset hi  — BC = U_xxx offset
        LHLD UP_PTR     ; HL = UP
        DAD B           ; HL = UP + offset = address of user variable
        MOV C,L
        MOV B,H         ; BC = new TOS
        JMP donext      ; DE=IP untouched throughout

; =====================
; User variable words
; =====================
h_TIB:
        DW h_PCFETCH
        DB 0
        DB 3,'T','I','B'
TIB:
        CALL douser
        DW U_TIB

h_BASE:
        DW h_TIB
        DB 0
        DB 4,'B','A','S','E'
BASE:
        CALL douser
        DW U_BASE

; =====================
; HEX  ( -- )  set base to 16
; =====================
h_HEX:
        DW h_BASE
        DB 0
        DB 3,'H','E','X'
HEX:
        CALL docolon
        DW 0
        DW lit,16,BASE,STORE,EXIT

; =====================
; DECIMAL  ( -- )  set base to 10
; =====================
h_DECIMAL:
        DW h_HEX
        DB 0
        DB 7,'D','E','C','I','M','A','L'
DECIMAL:
        CALL docolon
        DW 0
        DW lit,10,BASE,STORE,EXIT

h_STATE:
        DW h_DECIMAL
        DB 0
        DB 5,'S','T','A','T','E'
STATE:
        CALL douser
        DW U_STATE

h_SPAN:
        DW h_STATE
        DB 0
        DB 4,'S','P','A','N'
SPAN:
        CALL douser
        DW U_SPAN

h_TOIN:
        DW h_SPAN
        DB 0
        DB 3,'>','I','N'
TOIN:
        CALL douser
        DW U_TOIN

h_NTIB:
        DW h_TOIN
        DB 0
        DB 4,'#','T','I','B'
NTIB:
        CALL douser
        DW U_NTIB

h_HLD:
        DW h_NTIB
        DB 0
        DB 3,'H','L','D'
HLD:
        CALL douser
        DW U_HLD

h_DP2:
        DW h_HLD
        DB 0
        DB 2,'D','P'
DP2:
        CALL douser
        DW U_DP

h_HANDLER:
        DW h_DP2
        DB 0
        DB 7,'H','A','N','D','L','E','R'
HANDLER:
        CALL douser
        DW U_HANDLER

h_LAST:
        DW h_HANDLER
        DB 0
        DB 4,'L','A','S','T'
LAST_WORD:
        CALL douser
        DW U_LAST

h_CONTEXT:
        DW h_LAST
        DB 0
        DB 7,'C','O','N','T','E','X','T'
CONTEXT:
        CALL douser
        DW U_CNTXT

h_CURRENT:
        DW h_CONTEXT
        DB 0
        DB 7,'C','U','R','R','E','N','T'
CURRENT:
        CALL douser
        DW U_CURNT

; =====================
; COLON DEFINITIONS (high-level words)
; These use docolon threading
; =====================

; =====================
; ALIGN  ( -- )  noop for byte-addressed 8080
; =====================
h_ALIGN:
        DW h_CURRENT
        DB 0
        DB 5,'A','L','I','G','N'
ALIGN:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW EXIT

; =====================
; ALIGNED  ( addr -- addr )  noop
; =====================
h_ALIGNED:
        DW h_ALIGN
        DB 0
        DB 7,'A','L','I','G','N','E','D'
ALIGNED:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW EXIT

; =====================
; CELL  ( -- 2 )  size of one cell
; =====================
h_CELL:
        DW h_ALIGNED
        DB 0
        DB 4,'C','E','L','L'
CELL:
        CALL docon
        DW 2

; =====================
; CELL+  ( a -- a+2 )
; =====================
h_CELLPLUS:
        DW h_CELL
        DB 0
        DB 5,'C','E','L','L','+'
CELLPLUS:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,2,PLUS,EXIT

; =====================
; CELLS  ( n -- n*2 )
; =====================
h_CELLS:
        DW h_CELLPLUS
        DB 0
        DB 5,'C','E','L','L','S'
CELLS:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TWOSTAR,EXIT

; =====================
; CHAR+  ( c-addr -- c-addr+1 )
; =====================
h_CHARPLUS:
        DW h_CELLS
        DB 0
        DB 5,'C','H','A','R','+'
CHARPLUS:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW ONEPLUS,EXIT

; =====================
; CHARS  ( n -- n )  noop for byte-addressed
; =====================
h_CHARS:
        DW h_CHARPLUS
        DB 0
        DB 5,'C','H','A','R','S'
CHARS:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW EXIT

; =====================
; >BODY  ( xt -- a-addr )  xt+5 (skip CALL+DW-slot = 5 bytes)
; =====================
h_TOBODY:
        DW h_CHARS
        DB 0
        DB 5,'>','B','O','D','Y'
TOBODY:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,5,PLUS,EXIT

; =====================
; COMPILE,  ( xt -- )  compile xt (= , for DTC)
; =====================
h_COMMAXT:
        DW h_TOBODY
        DB 0
        DB 8,'C','O','M','P','I','L','E',','
COMMAXT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW COMMA,EXIT

; =====================
; !CF  ( adrs cfa -- )  set code field to CALL adrs
; =====================
h_STORECF:
        DW h_COMMAXT
        DB 0
        DB 3,'!','C','F'
STORECF:
        ; ( cfa addr -- )  write CALL cfa at addr  (3 bytes, doesn't advance DP)
        ; TOS=addr, NOS=cfa
        MOV H,B
        MOV L,C         ; HL = addr
        MVI M,0CDh      ; [addr] = CALL opcode
        INX H
        POP B           ; BC = cfa
        MOV M,C         ; [addr+1] = cfa lo
        INX H
        MOV M,B         ; [addr+2] = cfa hi
        POP B           ; new TOS
        JMP donext

; =====================
; ,CF  ( adrs -- )  append code field CALL adrs
; =====================
h_COMMACF:
        DW h_STORECF
        DB 0
        DB 3,',','C','F'
COMMACF:
        ; ( cfa -- )  append CALL cfa at HERE, advance DP by 3
        ; BC = cfa address
        LHLD VAR_DP     ; HL = HERE
        MVI M,0CDh      ; [HERE] = CALL opcode
        INX H
        MOV M,C         ; [HERE+1] = cfa lo
        INX H
        MOV M,B         ; [HERE+2] = cfa hi
        INX H
        SHLD VAR_DP     ; VAR_DP = HERE+3
        POP B           ; new TOS
        JMP donext

; =====================
; ,EXIT  ( -- )  append EXIT token
; =====================
h_COMMAEXIT:
        DW h_COMMACF
        DB 0
        DB 5,',','E','X','I','T'
COMMAEXIT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,EXIT,COMMAXT,EXIT

; =====================
; ,BRANCH  ( xt -- )  = COMPILE,
; =====================
h_COMMABRANCH:
        DW h_COMMAEXIT
        DB 0
        DB 7,',','B','R','A','N','C','H'
COMMABRANCH:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW COMMA,EXIT

; =====================
; ,DEST  ( dest -- )  append branch address (= ,)
; =====================
h_COMMADEST:
        DW h_COMMABRANCH
        DB 0
        DB 5,',','D','E','S','T'
COMMADEST:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW COMMA,EXIT

; =====================
; !DEST  ( dest addr -- )  store branch dest (= !)
; =====================
h_STOREDEST:
        DW h_COMMADEST
        DB 0
        DB 5,'!','D','E','S','T'
STOREDEST:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW STORE,EXIT

; =====================
; NFA>LFA  ( nfa -- lfa )   nfa - 3
; =====================
h_NFATOLFA:
        DW h_STOREDEST
        DB 0
        DB 7,'N','F','A','>','L','F','A'
NFATOLFA:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,3,MINUS,EXIT

; =====================
; NFA>CFA  ( nfa -- cfa )  skip name
; nfa points to: DB len, name...
; cfa = nfa + 1 + name_len
; =====================
h_NFATOCFA:
        DW h_NFATOLFA
        DB 0
        DB 7,'N','F','A','>','C','F','A'
NFATOCFA:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW DUP,CFETCH,ONEPLUS,PLUS,EXIT

; =====================
; IMMED?  ( nfa -- flag )  immediate flag at nfa-1
; =====================
h_IMMEDQ:
        DW h_NFATOCFA
        DB 0
        DB 6,'I','M','M','E','D','?'
IMMEDQ:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW ONEMINUS,CFETCH,lit,80h,AND,EXIT

; =====================
; IMMEDIATE  ( -- )  set immediate flag on latest word
; =====================
h_IMMEDIATE:
        DW h_IMMEDQ
        DB 0
        DB 9,'I','M','M','E','D','I','A','T','E'
IMMEDIATE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW LAST_WORD,FETCH,lit,2,PLUS,DUP,CFETCH,lit,80h,OR,SWAP,CSTORE,EXIT

; =====================
; HIDE  ( -- )  smudge latest word
; =====================
h_HIDE:
        DW h_IMMEDIATE
        DB 0
        DB 4,'H','I','D','E'
HIDE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW LAST_WORD,FETCH,lit,2,PLUS,DUP,CFETCH,lit,40h,OR,SWAP,CSTORE,EXIT

; =====================
; REVEAL  ( -- )  unsmudge
; =====================
h_REVEAL:
        DW h_HIDE
        DB 0
        DB 6,'R','E','V','E','A','L'
REVEAL:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW LAST_WORD,FETCH,lit,2,PLUS,DUP,CFETCH,lit,0BFh,AND,SWAP,CSTORE,EXIT

; =====================
; FIND  ( c-addr -- c-addr 0 | xt 1 | xt -1 )
; =====================
; Dictionary search: compare counted string at c-addr with each word
h_FIND:
        DW h_REVEAL
        DB 0
        DB 4,'F','I','N','D'
FIND:
        ; search every wordlist of the search order, top first
        CALL docolon
        DW 0
        DW lit,ORDN,FETCH
fo_lp:
        DW DUP,QBRANCH,fo_none
        DW ONEMINUS,DUP,CELLS,lit,ORD,PLUS,FETCH
        DW DUP,lit,CURWL,FETCH,EQUAL,QBRANCH,fo_oth
        DW DROP,LAST_WORD,FETCH,BRANCH,fo_h
fo_oth:
        DW FETCH
fo_h:
        DW LAST_WORD,FETCH,TOR,LAST_WORD,STORE
        DW SWAP,FIND0,RFROM,LAST_WORD,STORE
        DW DUP,QBRANCH,fo_nf
        DW ROT,DROP,EXIT
fo_nf:
        DW DROP,SWAP,BRANCH,fo_lp
fo_none:
        DW DROP,lit,0,EXIT

ORDN:   DW 1
ORD:    DW FORTH_WL,0,0,0,0,0,0,0,0
CURWL:  DW FORTH_WL
FORTH_WL: DW 0

FIND0:
        ; ( c-addr -- c-addr 0 | xt -1 | xt 1 )  (1 = immediate)  -- one wordlist (head in U_LAST)
        ; BC = c-addr (counted string to find)
        ; Header layout: [DW link][DB flags][DB len,name...][code]
        ;   LFA = h_xxx, NFA = LFA+3 (the DB len byte)
        ;   CFA = NFA + 1 + [NFA]  (skip len byte + name chars)
        ;   flags = [LFA+2] = [NFA-1]
        ;   link_val = [LFA] = prev LFA (0 = end of dictionary)
        ;
        ; IMPORTANT: Save DE (=IP) to scratch before we use DE for dict traversal
        MOV H,D
        MOV L,E
        SHLD UD_DLO         ; save IP to scratch (UD_DLO = 2 bytes)
        ; Get LATEST from user area -> start of search (this is the LFA)
        PUSH B              ; save c-addr on stack
        LHLD UP_PTR
        LXI D, U_LAST       ; DE = offset (U_LAST=32)
        DAD D               ; HL = UP + U_LAST
        MOV E,M
        INX H
        MOV D,M             ; DE = [UP+U_LAST] = current LATEST (an LFA address)
        ; DE = current word's LFA
find_loop:
        ; DE = LFA of current word (or 0 = end of dictionary)
        MOV A,D
        ORA E
        JZ  find_notfound       ; reached end (link = 0)
        ; Compute NFA = LFA + 3, save to CM_SRC
        MOV H,D
        MOV L,E
        INX H
        INX H
        INX H                   ; HL = NFA
        SHLD CM_SRC             ; save NFA for nomatch traversal
        ; Check smudge bit: flags byte is at LFA+2 = NFA-1
        DCX H                   ; HL = NFA-1 = flags
        MOV A,M
        ANI 40h                 ; bit 6 = smudge
        JNZ find_nomatch        ; smudged: skip to next word
        ; Get dict name length from NFA
        LHLD CM_SRC             ; HL = NFA
        MOV A,M                 ; A = dict name length
        MOV B,A                 ; B = dict name length (save)
        ; Peek at search string c-addr on PSP (was PUSH B'd at FIND entry)
        ; [SP] = lo byte, [SP+1] = hi byte of c-addr
        LXI H,0
        DAD SP                  ; HL = SP
        MOV E,M
        INX H
        MOV D,M                 ; DE = c-addr (counted string)
        ; Compare lengths: [DE] = search len
        MOV H,D
        MOV L,E                 ; HL = c-addr
        MOV A,M                 ; A = search string length
        CMP B
        JNZ find_nomatch        ; different lengths: no match
        ; Lengths match. Compare chars if nonzero.
        MOV B,A                 ; B = char count
        ORA A
        JZ  find_match          ; zero-length: match
        INX H                   ; HL -> first char of search string
        SHLD CM_DST             ; save search str pointer
        LHLD CM_SRC
        INX H                   ; HL -> NFA+1 = first dict char
        SHLD CM_CNT             ; save dict name pointer
find_cmp:
        LHLD CM_DST
        MOV A,M                 ; A = next search char
        INX H
        SHLD CM_DST
        ; uppercase search char: if 'a'-'z', clear bit 5
        CPI 'a'
        JC  find_cmp_su
        CPI 'z'+1
        JNC find_cmp_su
        ANI 0DFh
find_cmp_su:
        MOV C,A                 ; C = uppercased search char
        LHLD CM_CNT
        MOV A,M                 ; A = next dict char
        INX H
        SHLD CM_CNT
        ; uppercase dict char too (user words may be stored lowercase)
        CPI 'a'
        JC  find_cmp_du
        CPI 'z'+1
        JNC find_cmp_du
        ANI 0DFh
find_cmp_du:
        CMP C
        JNZ find_nomatch        ; mismatch
        DCR B
        JNZ find_cmp
        ; Fall through: all chars matched
find_match:
        ; Match! NFA is in CM_SRC.
        ; Get flags (immediate bit) from NFA-1
        LHLD CM_SRC             ; HL = NFA
        DCX H                   ; HL = flags byte
        MOV A,M                 ; A = flags
        STA SK_CHR              ; save flags
        ; Compute CFA = NFA + 1 + name_len
        LHLD CM_SRC             ; HL = NFA
        MOV A,M                 ; A = name_len
        INX H                   ; HL = NFA+1
        MVI B,0
        MOV C,A
        DAD B                   ; HL = CFA
        ; Stack has [c-addr] from PUSH B at FIND entry — pop and discard
        POP B                   ; discard c-addr
        ; Push xt (CFA), set TOS to 1 (normal) or -1 (immediate)
        PUSH H                  ; push xt
        LDA SK_CHR
        ANI 80h                 ; immediate bit?
        JNZ find_immed
        LXI B,0FFFFh            ; normal word: flag = -1
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext
find_immed:
        LXI B,1                 ; immediate word: flag = 1
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext

find_nomatch:
        ; Step back to previous word: prev_LFA = [LFA], LFA = NFA-3
        LHLD CM_SRC             ; HL = NFA
        DCX H                   ; HL = LFA
        DCX H
        DCX H
        MOV E,M
        INX H
        MOV D,M                 ; DE = [LFA] = previous LFA
        JMP find_loop

find_notfound:
        ; Stack has [c-addr] from the PUSH B at start of FIND.
        ; Return: c-addr 0  (c-addr on stack, TOS=0)
        ; Stack already has c-addr. Just set BC=0.
        LHLD UD_DLO         ; restore IP
        MOV D,H
        MOV E,L
        MVI B,0
        MVI C,0             ; BC = 0
        JMP donext


; =====================
; WORD  ( c -- c-addr )  parse word
; =====================
h_WORD:
        DW h_FIND
        DB 0
        DB 4,'W','O','R','D'
WORD_w:
        ; CODE word: ( delim -- c-addr )
        ; BC = delimiter char (C = delim byte), DE = IP (preserve via UD_DLO)
        ; Parses TIB[>IN..NTIB]: skips delimiters, collects word, updates >IN.
        ; Returns counted string address (WORD_BUF) in BC.
        ;
        ; All mutable state in scratch: SK_CHR, CM_SRC(src), CM_CNT(end), CM_DST(dst)
        ; B used as char count during collect phase.

        MOV A,C
        STA SK_CHR              ; SK_CHR = delimiter
        MOV H,D
        MOV L,E
        SHLD UD_DLO             ; save IP

        ; Build src = TIB + >IN
        LHLD UP_PTR
        MOV E,M
        INX H
        MOV D,M                 ; DE = TIB base (UP[U_TIB])
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B                        ; HL = &>IN
        MOV C,M
        INX H
        MOV B,M                 ; BC = >IN
        MOV H,D
        MOV L,E
        DAD B                        ; HL = TIB + >IN = src
        SHLD CM_SRC

        ; Build end = TIB + NTIB
        LHLD UP_PTR
        LXI B,U_NTIB
        DAD B                        ; HL = &NTIB
        MOV C,M
        INX H
        MOV B,M                 ; BC = NTIB
        MOV H,D
        MOV L,E
        DAD B                        ; HL = TIB + NTIB = end
        SHLD CM_CNT

        ; dst = WORD_BUF+1 (count byte goes at WORD_BUF)
        LXI H,WORD_BUF+1
        SHLD CM_DST

        ; --- Phase 1: skip leading delimiters ---
        ; Invariant: CM_SRC=src, CM_CNT=end. No live registers needed between iterations.
word_skip:
        ; if src == end: empty input
        LHLD CM_SRC                  ; HL = src
        XCHG                         ; DE = src
        LHLD CM_CNT                  ; HL = end
        MOV A,H
        SUB D                        ; end_hi - src_hi
        JNZ word_skip_cont           ; high bytes differ: not equal
        MOV A,L
        SUB E                        ; end_lo - src_lo
        JZ  word_empty               ; src == end: nothing left
word_skip_cont:
        ; *src == delim?
        LHLD CM_SRC
        MOV B,M                      ; B = *src
        LDA SK_CHR                   ; A = delim
        CMP B
        JNZ word_collect             ; not delim: start collecting
        INX H
        SHLD CM_SRC                  ; src++
        JMP word_skip

word_empty:
        LXI H,WORD_BUF
        MVI M,0                      ; count = 0
        LXI B,WORD_BUF
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext

        ; --- Phase 2: collect non-delimiter chars ---
word_collect:
        MVI B,0                      ; B = char count
word_coll_lp:
        ; if src == end: done
        LHLD CM_SRC
        XCHG
        LHLD CM_CNT
        MOV A,H
        SUB D
        JNZ word_coll_cont
        MOV A,L
        SUB E
        JZ  word_finish
word_coll_cont:
        ; C = *src; src++
        LHLD CM_SRC
        MOV C,M
        INX H
        SHLD CM_SRC
        ; if C == delim: done
        LDA SK_CHR
        CMP C
        JZ  word_finish
        ; store char to dst
        MOV A,C
        LHLD CM_DST
        MOV M,A
        INX H
        SHLD CM_DST
        INR B
        JMP word_coll_lp

word_finish:
        ; store count at WORD_BUF
        MOV A,B
        LXI H,WORD_BUF
        MOV M,A

        ; >IN = CM_SRC - TIB_base
        LHLD UP_PTR
        MOV C,M
        INX H
        MOV B,M                      ; BC = TIB base
        LHLD CM_SRC                  ; HL = final src
        MOV A,L
        SUB C
        MOV E,A
        MOV A,H
        SBB B
        MOV D,A                      ; DE = src - TIB = new >IN
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B                        ; HL = &>IN
        MOV M,E
        INX H
        MOV M,D                      ; store new >IN

        LXI B,WORD_BUF
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext

; =====================
; SOURCE  ( -- c-addr u )
; =====================
h_SOURCE:
        DW h_WORD
        DB 0
        DB 6,'S','O','U','R','C','E'
SOURCE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TIB,FETCH,NTIB,FETCH,EXIT

; =====================
; /STRING  ( c-addr u n -- c-addr+n u-n )
; =====================
h_SLASH_STRING:
        DW h_SOURCE
        DB 0
        DB 7,'/',53h,'T','R','I','N','G'
SLASH_STRING:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW ROT,OVER,PLUS,ROT,ROT,MINUS,EXIT   ; ( c u n -- c+n u-n )

; =====================
; PARSE  ( c -- c-addr u )  parse to delimiter c
; =====================
h_PARSE:
        DW h_SLASH_STRING
        DB 0
        DB 5,'P','A','R','S','E'
PARSE:
        ; ( char -- c-addr u )  parse from >IN up to char; >IN moves past the delimiter.
        ; Machine code; DE (IP) saved in prs_ip.
        MOV H,D
        MOV L,E
        SHLD prs_ip
        MOV D,C                 ; D = delimiter (old TOS no longer needed)
        LHLD UAREA+U_NTIB
        MOV B,H
        MOV C,L                 ; BC = #TIB
        LHLD UAREA+U_TIB
        DAD B
        SHLD prs_lim             ; limit = TIB + #TIB
        LHLD UAREA+U_TOIN
        MOV B,H
        MOV C,L                 ; BC = >IN
        LHLD UAREA+U_TIB
        DAD B                   ; HL = TIB + >IN
        SHLD prs_start
prs_scan:
        LDA prs_lim              ; lim - ptr : stop if ptr >= lim
        SUB L
        MOV E,A
        LDA prs_lim+1
        SBB H
        JC  prs_done
        ORA E
        JZ  prs_done
        MOV A,M
        CMP D
        JZ  prs_found
        INX H
        JMP prs_scan
prs_found:
        SHLD prs_end             ; end of string = delimiter position
        INX H                   ; step over the delimiter
        JMP prs_set
prs_done:
        SHLD prs_end
prs_set:
        LDA UAREA+U_TIB         ; >IN = HL - TIB
        MOV E,A
        MOV A,L
        SUB E
        MOV L,A
        LDA UAREA+U_TIB+1
        MOV E,A
        MOV A,H
        SBB E
        MOV H,A
        SHLD UAREA+U_TOIN
        LHLD prs_start
        PUSH H                  ; c-addr (NOS)
        LDA prs_start            ; u = end - start
        MOV E,A
        LDA prs_end
        SUB E
        MOV C,A
        LDA prs_start+1
        MOV E,A
        LDA prs_end+1
        SBB E
        MOV B,A                 ; BC = u (TOS)
        LHLD prs_ip
        MOV D,H
        MOV E,L
        JMP donext
prs_ip:    DW 0
prs_lim:   DW 0
prs_start: DW 0
prs_end:   DW 0

; At this point I'm going to implement the essential I/O and startup
; primitives properly, then do the high-level interpreter in Forth.

; =====================
; TYPE  ( c-addr u -- )  output string
; =====================
h_TYPE:
        DW h_PARSE
        DB 0
        DB 4,'T','Y','P','E'
TYPE:
        ; ( c-addr u -- )  BC=u, [SP]=c-addr, [SP+2]=old-TOS-below.
        ; DE=IP preserved (CODE word, doesn't touch DE).
        ; Callers must ensure a valid item below c-addr (use #> which provides one).
        POP H           ; HL = c-addr
        MOV A,B
        ORA C
        JZ  type_zero   ; count=0: nothing to print
type_lp:
        MOV A,M         ; A = next char
        PUSH H          ; save addr
        PUSH B          ; save count
        CALL serial_tx  ; send char in A
        POP B           ; restore count
        POP H           ; restore addr
        INX H           ; advance addr
        DCX B           ; decrement count
        MOV A,B
        ORA C
        JNZ type_lp
type_zero:
        POP B           ; new TOS = item that was below c-addr
        JMP donext

; =====================
; CR  ( -- )  output carriage return and line feed
; =====================
h_CR:
        DW h_TYPE
        DB 0
        DB 2,'C','R'
CR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,13,EMIT,lit,10,EMIT,EXIT

; =====================
; SPACE  ( -- )  output space
; =====================
h_SPACE:
        DW h_CR
        DB 0
        DB 5,'S','P','A','C','E'
SPACE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',EMIT,EXIT

; =====================
; SPACES  ( n -- )  output n spaces
; =====================
h_SPACES:
        DW h_SPACE
        DB 0
        DB 6,'S','P','A','C','E','S'
SPACES:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
spaces_lp:
        DW DUP,lit,0,GREATER
        DW QBRANCH, spaces_done
        DW SPACE,ONEMINUS
        DW BRANCH, spaces_lp
spaces_done:
        DW DROP,EXIT
; .  ( n -- )  print signed number
; =====================
h_DOT:
        DW h_SPACES
        DB 0
        DB 1,'.'
DOT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( n -- )  print signed integer followed by space.
        ; Stack discipline for TYPE ( c-addr u -- ):
        ;   TYPE's final POP B needs an item below c-addr.
        ;   DUP provides that: dup'd n sits below c-addr after HASHGT.
        ;   After TYPE's POP B restores dup'd n to BC, depth=0 (SP=PSTACK+2).
        ;   The stale BC=n is harmless; no DROP needed.
        DW DUP,ZEROLESS
        DW QBRANCH, dot_pos
        ; Negative: negate, DUP for TYPE's POP B, convert+print
        DW NEGATE,DUP,lit,0,LESSHASH,HASHS,lit,'-',HOLD,HASHGT,TYPE,SPACE,EXIT
dot_pos:
        ; Positive: DUP for TYPE's POP B, convert+print
        DW DUP,lit,0,LESSHASH,HASHS,HASHGT,TYPE,SPACE,EXIT

; =====================
; .S  ( -- )  print all stack items, bottom to top, non-destructive
; =====================
h_DOTS:
        DW h_DOT
        DB 0
        DB 2,'.','S'
DOTS:
        ; CODE word: ( -- )  print all stack items bottom-to-top, non-destructive.
        ; Does NOT modify the parameter stack.
        ;
        ; Stack layout (SP=PSP grows downward):
        ;   depth=0: SP=PSTACK+2, TOS=junk
        ;   depth=1: SP=PSTACK,   TOS=BC, PSP empty
        ;   depth=d: SP=PSTACK-(d-1)*2, PSP items at [SP],[SP+2],...,[PSTACK-2], TOS=BC
        ;
        ; Print order (bottom to top): [PSTACK-2], [PSTACK-4], ..., [SP], then TOS=BC.
        ; UD_DLO = saved IP, UD_DHI = saved TOS, UD_DIV = saved SP (stop address).
        ;
        ; Save IP (DE)
        MOV H,D
        MOV L,E
        SHLD UD_DLO
        ; Save TOS (BC)
        MOV H,B
        MOV L,C
        SHLD UD_DHI
        ; Save SP → UD_DIV
        LXI H,0
        DAD SP
        SHLD UD_DIV
        ;
        ; depth=0 check: SP == PSTACK+2 → nothing to print
        MOV A,H
        CPI (PSTACK+2) >> 8
        JNZ dots_notd0
        MOV A,L
        CPI (PSTACK+2) & 0FFh
        JZ  dots_restore    ; depth=0: done
dots_notd0:
        ; depth=1 check: SP == PSTACK → only TOS, skip PSP walk
        MOV A,H
        CPI PSTACK >> 8
        JNZ dots_walk
        MOV A,L
        CPI PSTACK & 0FFh
        JZ  dots_tosprt     ; depth=1: just print TOS
dots_walk:
        ; depth >= 2: walk PSP from bottom (PSTACK-2) down to SP, then print TOS.
        ; ptr starts at PSTACK-2 (bottom-most PSP item), steps DOWN by 2.
        ; Stop after printing item at SP (UD_DIV).
        LXI H,PSTACK-2      ; ptr = address of bottom PSP item
dots_wlp:
        ; Read word at [ptr] into BC
        MOV C,M
        INX H
        MOV B,M             ; BC = [ptr]
        ; Save ptr+1 → UD_QUO (we'll subtract 2 to get next ptr)
        SHLD UD_QUO
        ; Print BC
        CALL dots_numprint
        ; Did we just print the item at SP? If so, done with PSP.
        LHLD UD_DIV         ; HL = SP
        XCHG                ; DE = SP
        LHLD UD_QUO         ; HL = ptr+1
        DCX H               ; HL = ptr
        ; Compare ptr (HL) with SP (DE)
        MOV A,H
        CMP D
        JNZ dots_next
        MOV A,L
        CMP E
        JZ  dots_tosprt     ; ptr == SP: done with PSP walk
dots_next:
        ; ptr != SP: advance ptr down by 2 (ptr -= 2)
        DCX H
        DCX H               ; HL = ptr - 2
        JMP dots_wlp
dots_tosprt:
        ; Print TOS (saved in UD_DHI)
        LHLD UD_DHI
        MOV B,H
        MOV C,L
        CALL dots_numprint
dots_restore:
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        LHLD UD_DHI
        MOV B,H
        MOV C,L
        JMP donext

        ; =====================
        ; dots_numprint: print BC as signed decimal + space.
        ; Uses VAR_DP, HLD user var, serial_tx.
        ; serial_tx uses PUSH PSW/POP PSW internally (balanced, net SP=0).
        ; Caller PUSH/POPs here are also balanced. Net PSP change = 0.
        ; =====================
dots_numprint:
        ; Test sign
        MOV A,B
        ORA A
        JP  dnp_pos
        ; Negative: negate BC, print '-'
        MOV A,C
        CMA
        MOV C,A
        MOV A,B
        CMA
        MOV B,A
        INX B               ; BC = -BC (two's complement)
        PUSH B
        MVI A,'-'
        CALL serial_tx
        POP B
dnp_pos:
        ; BC = absolute value. Handle zero specially.
        MOV A,B
        ORA C
        JNZ dnp_convert
        MVI A,'0'
        CALL serial_tx
        MVI A,' '
        CALL serial_tx
        RET
dnp_convert:
        ; Set HLD = VAR_DP+36 (same as <#), store in user area and keep in DE.
        LHLD VAR_DP
        LXI D,36
        DAD D               ; HL = VAR_DP+36
        PUSH H              ; [PSP] = VAR_DP+36 (balanced: popped below)
        LHLD UP_PTR
        LXI D,U_HLD
        DAD D               ; HL = &HLD in user area
        POP D               ; DE = VAR_DP+36 (restores balanced push above)
        MOV M,E
        INX H
        MOV M,D             ; [&HLD] = VAR_DP+36
        ; DE = write ptr (starts at VAR_DP+36, grows down)
        ; BC = number to convert
dnp_divlp:
        ; Divide BC by 10: quotient→HL, remainder→A
        MOV H,B
        MOV L,C             ; HL = BC (dividend)
        MVI A,0
        MVI B,16            ; loop counter (B free: dividend already in HL)
dnp_dvbit:
        DAD H               ; HL <<= 1, MSB → carry
        RAL                 ; A = (A<<1) | carry (remainder accumulator)
        CPI 10
        JC  dnp_dvno
        SUI 10
        INX H               ; set LSB of quotient
dnp_dvno:
        DCR B
        JNZ dnp_dvbit
        ; A = digit (0-9), HL = quotient
        ADI '0'             ; digit char
        DCX D               ; HLD-- (write ptr)
        MOV B,H
        MOV C,L             ; BC = quotient (new dividend)
        MOV H,D
        MOV L,E
        MOV M,A             ; [HLD] = digit char
        ; Update HLD in user area
        PUSH D              ; save DE = current HLD (balanced: popped below)
        LHLD UP_PTR
        LXI D,U_HLD
        DAD D               ; HL = &HLD
        POP D               ; DE = current HLD (restores balanced push)
        MOV M,E
        INX H
        MOV M,D             ; [&HLD] = DE
        ; Continue if quotient != 0
        MOV A,B
        ORA C
        JNZ dnp_divlp
        ; DE = c-addr (address of most-significant digit = lowest HLD reached)
        ; Buffer end = VAR_DP+36. Count = (VAR_DP+36) - DE.
        LHLD VAR_DP
        LXI B,36
        DAD B               ; HL = VAR_DP+36
        MOV A,L
        SUB E
        MOV C,A
        MOV A,H
        SBB D
        MOV B,A             ; BC = digit count
        MOV H,D
        MOV L,E             ; HL = c-addr
dnp_prtlp:
        MOV A,M
        PUSH H              ; save HL (balanced: popped below)
        PUSH B              ; save BC (balanced: popped below)
        CALL serial_tx
        POP B
        POP H
        INX H
        DCX B
        MOV A,B
        ORA C
        JNZ dnp_prtlp
        MVI A,' '
        CALL serial_tx
        RET

; Actually . needs BASE and proper number->string conversion.
; Let's implement the number output words:

; =====================
; <#  ( -- )  begin numeric output
; =====================
h_LESSHASH:
        DW h_DOTS
        DB 0
        DB 2,'<','#'
LESSHASH:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW HERE,lit,36,PLUS,HLD,STORE,EXIT

; The number buffer goes at HERE+36 and grows down.
; HLD holds the current pointer.

; =====================
; #>  ( xd -- c-addr u )  end numeric output
; =====================
h_HASHGT:
        DW h_LESSHASH
        DB 0
        DB 2,'#','>'
HASHGT:
        ; CODE word: ( ud_lo ud_hi -- c-addr u )
        ; BC=ud_hi (discard), [SP]=ud_lo (discard).  DE=IP must be preserved.
        ; Net stack effect: 2 items in, 2 items out (depth unchanged).
        ;
        ; Save DE=IP into scratch cell before we clobber DE.
        MOV H,D
        MOV L,E
        SHLD UD_DLO     ; UD_DLO = DE = IP
        ;
        ; Discard ud_lo from PSP.
        POP H           ; HL = ud_lo (discard)
        ;
        ; c-addr = HLD value = UP + U_HLD contents
        LHLD UP_PTR     ; HL = UP base
        LXI D,U_HLD
        DAD D           ; HL = &HLD user variable
        MOV E,M
        INX H
        MOV D,M         ; DE = c-addr (value of HLD variable)
        ;
        ; Push c-addr onto PSP (goes into the slot we just popped ud_lo from)
        PUSH D          ; [SP] = c-addr, DE still = c-addr
        ;
        ; Compute HERE+36 into HL
        ; Use VAR_DP directly (same source as LESSHASH/HERE) so they match.
        LHLD VAR_DP     ; HL = HERE
        LXI B,36
        DAD B           ; HL = HERE+36
        ;
        ; u = (HERE+36) - c-addr  (HL - DE)
        MOV A,L
        SUB E
        MOV C,A
        MOV A,H
        SBB D
        MOV B,A         ; BC = u
        ;
        ; Restore DE=IP
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        ;
        ; Result: BC=u (new TOS), [SP]=c-addr.  DE=IP restored.
        JMP donext

; =====================
; HOLD  ( c -- )  add char to output string
; =====================
h_HOLD:
        DW h_HASHGT
        DB 0
        DB 4,'H','O','L','D'
HOLD:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW HLD,FETCH,ONEMINUS,DUP,HLD,STORE,CSTORE,EXIT

; =====================
; #  ( ud -- ud' )  convert one digit
; =====================
h_HASH:
        DW h_HOLD
        DB 0
        DB 1,'#'
HASH:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( lo hi -- q0 q1 )  full 32/16 divide in two steps so the high cell can be >= BASE
        DW SWAP,TOR                     ; ( hi )        R: lo
        DW lit,0,BASE,FETCH,UMMOD       ; ( r1 q1 )     hi / base
        DW SWAP,RFROM,SWAP              ; ( q1 lo r1 )
        DW BASE,FETCH,UMMOD             ; ( q1 rem q0 )
        DW ROT,ROT                      ; ( q0 q1 rem )
        DW lit,'0',PLUS
        DW DUP,lit,'9',GREATER
        DW QBRANCH, hash_num
        DW lit,7,PLUS           ; A-F
hash_num:
        DW HOLD                 ; ( q0 q1 )
        DW EXIT

; =====================
; #S  ( ud -- 0 0 )  convert all digits
; =====================
h_HASHS:
        DW h_HASH
        DB 0
        DB 2,'#','S'
HASHS:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
hashs_lp:
        DW HASH
        DW TWODUP,OR
        DW ZEROEQUAL,QBRANCH, hashs_lp
        DW EXIT

; =====================
; SIGN  ( n -- )  add sign if negative
; =====================
h_SIGN:
        DW h_HASHS
        DB 0
        DB 4,'S','I','G','N'
SIGN:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW ZEROLESS
        DW QBRANCH, sign_done
        DW lit,'-',HOLD
sign_done:
        DW EXIT

; =====================
; U.  ( u -- )  print unsigned
; =====================
h_UDOT:
        DW h_SIGN
        DB 0
        DB 2,'U','.'
UDOT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,0,LESSHASH,HASHS,HASHGT,TYPE,SPACE,EXIT

UDOT_BODY equ UDOT+3    ; PFA of UDOT for use in DOT

; =====================
; .  ( n -- )  print signed (redo with proper ref)
; =====================
h_DOT2:
        DW h_UDOT
        DB 0
        DB 1,'.'
DOT2:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW DUP,ZEROLESS
        DW QBRANCH, dot2_pos
        DW NEGATE,lit,0,LESSHASH,HASHS,lit,'-',HOLD,HASHGT,TYPE,SPACE,EXIT
dot2_pos:
        DW lit,0                ; ( n 0 ) -- ud hi
        DW LESSHASH
        DW HASHS
        DW HASHGT
        DW TYPE
        DW SPACE,EXIT

; =====================
; U.R  ( u n -- )  right-justified unsigned
; =====================
h_UDOTR:
        DW h_DOT2
        DB 0
        DB 3,'U','.','R'
UDOTR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW SWAP,lit,0,LESSHASH,HASHS,HASHGT
        DW ROT,OVER,MINUS,SPACES,TYPE,EXIT

; =====================
; .R  ( n w -- )  right-justified signed
; =====================
h_DOTR:
        DW h_UDOTR
        DB 0
        DB 2,'.','R'
DOTR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW SWAP,DUP,ZEROLESS
        DW QBRANCH, dotr_pos
        DW NEGATE,lit,0,LESSHASH,HASHS,lit,'-',HOLD
        DW HASHGT,ROT,ONEMINUS,OVER,MINUS,SPACES,TYPE,EXIT
dotr_pos:
        DW lit,0,LESSHASH,HASHS,HASHGT
        DW ROT,OVER,MINUS,SPACES,TYPE,EXIT

; =====================
; D.  ( d -- )  print double
; =====================
h_DDOT:
        DW h_DOTR
        DB 0
        DB 2,'D','.'
DDOT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TUCK,DABS,LESSHASH,HASHS,ROT,SIGN,HASHGT,TYPE,SPACE,EXIT

; =====================
; Key input word: ACCEPT
; =====================
h_ACCEPT:
        DW h_DDOT
        DB 0
        DB 6,'A','C','C','E','P','T'
ACCEPT:
        ; ( buf max -- count )  BC=max, [SP]=buf.
        ; Save IP (DE) to zero-page so we can use DE freely inside.
        MOV H,D
        MOV L,E
        SHLD UD_DLO         ; save IP
        ; Now free to use BC, DE, HL as needed
        MOV D,B
        MOV E,C             ; DE = max
        POP H               ; HL = buf addr
        LXI B, 0            ; BC = count
acpt_loop:
        ; check count < max
        MOV A,C
        SUB E
        MOV A,B
        SBB D
        JNC acpt_done       ; count >= max, done
        ; receive a char
        PUSH B              ; save count
        PUSH D              ; save max
        PUSH H              ; save buf ptr
        CALL serial_rx      ; A = received char
        POP H               ; restore buf ptr
        POP D               ; restore max
        POP B               ; restore count
        CPI 13              ; CR = end of line
        JZ  acpt_done
        CPI 8               ; BS = backspace
        JZ  acpt_bs
        CPI 127             ; DEL = backspace
        JZ  acpt_bs
        ; echo and store char
        PUSH H
        PUSH D
        PUSH B
        CALL serial_tx      ; echo char (still in A)
        POP B
        POP D
        POP H
        MOV M,A             ; store char to buffer
        INX H               ; advance buf ptr
        INX B               ; increment count (lo byte)...
        ; BC is 16-bit count: INX B increments BC as a pair
        JMP acpt_loop
acpt_bs:
        MOV A,B
        ORA C
        JZ  acpt_loop       ; count=0, ignore BS
        DCX H               ; back up buf ptr
        DCX B               ; decrement count
        ; erase: BS SPACE BS
        PUSH H
        PUSH D
        PUSH B
        MVI A,8
        CALL serial_tx
        MVI A,' '
        CALL serial_tx
        MVI A,8
        CALL serial_tx
        POP B
        POP D
        POP H
        JMP acpt_loop
acpt_done:
        ; BC = count, restore IP
        LHLD UD_DLO
        MOV D,H
        MOV E,L             ; DE = IP restored
        JMP donext

; =====================
; DIGIT?  ( c base -- n true | c false )  char to digit
; =====================
h_DIGITQ:
        DW h_ACCEPT
        DB 0
        DB 6,'D','I','G','I','T','?'
DIGITQ:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( c base -- n true | c false )
        ; QBRANCH branches when TOS=0 (false). Falls through when TOS≠0 (true).
        ; fold lower case a-z to upper case
        DW SWAP,DUP,lit,96,GREATER,OVER,lit,123,LESS,AND,lit,32,AND,MINUS,SWAP
        DW OVER              ; ( c base c )
        DW lit,48,LESS       ; ( c base flag ) flag=1 if c<'0'
        DW QBRANCH,dq_ok1   ; flag=0 (c>='0'): branch to ok1; falls through when c<'0'=fail
        DW DROP,lit,0,EXIT   ; c < '0': QBRANCH popped flag, DROP drops base -> ( c 0 )
dq_ok1:                      ; ( c base ) -- c >= '0'  [QBRANCH popped flag]
        DW OVER,lit,57,GREATER  ; ( c base flag ) flag=1 if c>'9'
        DW QBRANCH,dq_decimal   ; flag=0 (c<='9'): branch to decimal; falls through when c>'9'
        ; c > '9': check c >= 'A'  [QBRANCH popped flag, stack = ( c base )]
        DW OVER,lit,65,LESS  ; ( c base flag ) flag=1 if c<'A'
        DW QBRANCH,dq_hexok  ; flag=0 (c>='A'): branch to hexok; falls through when c<'A'=fail
        DW DROP,lit,0,EXIT   ; c < 'A': QBRANCH popped flag, DROP drops base -> ( c 0 )
dq_hexok:                    ; ( c base ) -- c >= 'A'
        DW OVER,lit,55,MINUS ; ( c base digit )  'A'=65, 65-55=10 ✓
        DW BRANCH,dq_check
dq_decimal:                  ; ( c base ) -- c is '0'..'9'
        DW OVER,lit,48,MINUS ; ( c base digit )
dq_check:                    ; ( c base digit )
        ; DUP,ROT: (c base digit) -> DUP -> (c base digit digit)
        ;          -> ROT -> (c digit digit base)
        ; LESS: digit < base? -> (c digit flag)  flag=1 if digit<base (good), flag=0 if digit>=base (fail)
        DW DUP,ROT,LESS      ; ( c digit flag )
        DW QBRANCH,dq_toobig ; flag=0 (digit>=base): branch to fail
        DW NIP,lit,0FFFFh,EXIT  ; digit<base: drop c, leave ( digit true )
dq_toobig:
        DW DROP,lit,0,EXIT   ; digit >= base: fail  ( c 0 )

; =====================
; >NUMBER  ( ud c-addr u -- ud' c-addr' u' )
; =====================
h_TONUMBER:
        DW h_DIGITQ
        DB 0
        DB 7,'>','N','U','M','B','E','R'
TONUMBER:
        CALL docolon
        DW 0
        ; >NUMBER  ( ud_lo ud_hi c-addr u -- ud_lo' ud_hi' c-addr' u' )
        ; Loop while u>0 and next char is a valid digit in current BASE:
        ;   ud' = ud * base + digit  (double precision)
        ;   c-addr++ u--
        ;
        ; Stack during loop (TOS at right): ud_lo ud_hi c-addr u
tonum_lp:
        DW DUP,ZEROEQUAL,QBRANCH,tonum_go
        DW EXIT                            ; u=0: return
tonum_go:
        ; Peek at next char and try DIGIT?
        DW OVER,CFETCH                     ; ( ud_lo ud_hi c-addr u char )
        DW BASE,FETCH,DIGITQ               ; ( ud_lo ud_hi c-addr u digit ff ) or ( ... char 0 )
        DW QBRANCH,tonum_notdig            ; flag=0 (false): not a digit, branch
        DW BRANCH,tonum_acc               ; flag true: valid digit, go accumulate
tonum_notdig:
        DW DROP,EXIT                       ; not a valid digit: drop char, return
tonum_acc:
        ; Stack: ( ud_lo ud_hi c-addr u digit )
        ; ud' = ud * BASE + digit, full 32-bit
        DW TOR                             ; R:digit  ( lo hi c u )
        DW SWAP,ONEPLUS,SWAP,ONEMINUS      ; ( lo hi c' u' )
        DW TWOSWAP                         ; ( c' u' lo hi )
        DW BASE,FETCH,UMSTAR,DROP          ; ( c' u' lo hi*base )
        DW SWAP                            ; ( c' u' hb lo )
        DW BASE,FETCH,UMSTAR               ; ( c' u' hb plo phi )
        DW ROT,PLUS                        ; ( c' u' plo hi' )
        DW SWAP                            ; ( c' u' hi' plo )
        DW DUP,RFROM,PLUS                  ; ( c' u' hi' plo lo' )
        DW SWAP,OVER,SWAP,ULESS,NEGATE     ; ( c' u' hi' lo' carry )
        DW ROT,PLUS                        ; ( c' u' lo' hi'' )
        DW TWOSWAP                         ; ( lo' hi'' c' u' )
        DW BRANCH,tonum_lp

; =====================
; NUMBER?  ( c-addr -- n true | c-addr false )
; Tries to convert counted string to integer using BASE.
; Handles optional leading '-' for negation.
; =====================
h_NUMBERQ:
        DW h_TONUMBER
        DB 0
        DB 7,'N','U','M','B','E','R','?'
NUMBERQ:
        ; Machine-code implementation (not docolon) for efficiency
        ; BC = c-addr.  DE = IP (must preserve).
        ; Save IP
        MOV H,D
        MOV L,E
        SHLD UD_DLO
        ; Get length from count byte
        MOV H,B
        MOV L,C             ; HL = c-addr
        SHLD UM_U2          ; remember c-addr for the false return
        MOV A,M             ; A = length byte
        ORA A
        JZ  nq_false        ; empty string: not a number
        MOV E,A             ; E = remaining char count
        INX H               ; HL -> first char
        ; Check for leading '-'
        MOV A,M
        CPI '-'
        MVI D,0             ; D = 0 (positive sign flag)
        JNZ nq_noSign
        INR D               ; D = 1 (negative)
        INX H               ; skip '-'
        DCR E               ; one fewer char
        MOV A,E
        ORA A
        JZ  nq_false        ; just '-': not a number
nq_noSign:
        ; Save: HL=char ptr, E=count, D=sign in scratch
        SHLD CM_SRC         ; CM_SRC = char ptr
        MOV A,E
        STA SK_CHR          ; SK_CHR = remaining count
        MOV A,D
        STA CM_CNT          ; CM_CNT lo = sign flag (reuse as byte)
        ; Accumulate result in CM_DST (2 bytes) = 0
        LXI H,0
        SHLD CM_DST         ; result = 0
        ; Get BASE from user area
        LHLD UP_PTR
        LXI D,U_BASE
        DAD D               ; HL = UP+U_BASE
        MOV E,M
        INX H
        MOV D,M             ; DE = BASE value (should be 10)
nq_loop:
        ; Load char ptr and count
        LHLD CM_SRC
        MOV A,M             ; A = current char
        INX H
        SHLD CM_SRC         ; advance ptr
        ; Convert char to digit: A >= '0'?
        CPI '0'
        JC  nq_false        ; < '0': invalid
        SUI '0'             ; A = A - '0'
        CPI 10
        JC  nq_digit        ; 0-9
        ; Check A-F / a-f
        MOV B,A             ; save
        CPI 'A'-'0'
        JC  nq_false        ; between '9' and 'A': invalid
        CPI 23              ; 'F'-'0'+1 = 23: JC if A < 23 (i.e., A-F range)
        JC  nq_hex
        CPI 49              ; 'a'-'0' = 49
        JC  nq_false
        CPI 55              ; 'f'-'0'+1 = 55
        JC  nq_lhex
        JMP nq_false
nq_lhex:
        SUI 'a'-'A'         ; lowercase to uppercase offset (=32)
nq_hex:
        SUI 7               ; 'A'-'0'-10 = 7: map A-F (17-22) -> 10-15
nq_digit:
        ; A = digit value.  Check < BASE (DE)
        CMP E               ; digit < BASE lo? (BASE usually <=16, hi=0)
        JNC nq_false        ; digit >= base: invalid
        ; Save digit to scratch before we clobber registers
        STA UM_U1           ; UM_U1 = digit byte
        ; result = result * BASE + digit
        ; Load result into BC for multiply
        LHLD CM_DST         ; HL = old result
        MOV B,H
        MOV C,L             ; BC = old result
        ; HL = old_result * BASE (repeated add): save BASE count in A
        PUSH D              ; save BASE (DE) onto PSP
        LXI H,0             ; HL = 0 (accumulator)
        MOV A,E             ; A = BASE lo (<=16)
        ORA A
        JZ  nq_muldone
nq_mulloop:
        DAD B               ; HL += old_result
        DCR A
        JNZ nq_mulloop
nq_muldone:
        POP D               ; restore BASE into DE
        ; HL = old_result * BASE.  Add digit.
        LDA UM_U1           ; A = digit
        MOV C,A             ; C = digit
        MVI B,0             ; B = 0  → BC = digit (zero extended)
        DAD B               ; HL = result*BASE + digit
        SHLD CM_DST         ; save result
        ; Decrement count
        LDA SK_CHR
        DCR A
        STA SK_CHR
        JNZ nq_loop
        ; Done: HL = numeric result
        LHLD CM_DST
        ; Apply sign
        LDA CM_CNT
        ORA A
        JZ  nq_positive
        ; Negate: HL = -HL
        MOV A,L
        CMA
        MOV L,A
        MOV A,H
        CMA
        MOV H,A
        INX H
nq_positive:
        ; ( c-addr -- n true ): c-addr consumed (was in BC, not on stack).
        ; HL = n (computed result). Push n, set BC = -1 (true).
        PUSH H              ; push n onto param stack
        LXI B,0FFFFh        ; BC = true = -1
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext
nq_false:
        ; Return false: ( c-addr -- c-addr false )
        ; BC = c-addr (unchanged from NUMBERQ entry)
        LHLD UM_U2
        PUSH H              ; push c-addr
        LXI B,0             ; BC = false = 0
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext

; =====================
; INTERPRET  ( -- )  interpret input
; =====================
h_INTERPRET:
        DW h_NUMBERQ
        DB 0
        DB 9,'I','N','T','E','R','P','R','E','T'
INTERPRET:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
interp_lp:
        DW lit,' ',WORD_w       ; parse a word  ( c-addr )
        DW DUP,CFETCH           ; ( c-addr len )
        DW ZEROEQUAL
        DW QBRANCH, interp_got
        DW DROP,EXIT            ; empty input: done
interp_got:
        DW FIND                 ; ( xt flag | c-addr 0 )
        DW DUP,ZEROEQUAL
        DW QBRANCH, interp_found
        ; not found in dictionary: try as number
        DW DROP                 ; drop 0 flag  ( c-addr )
        DW PRE                  ; handle #  $  % base prefixes
        DW NUMBERQ              ; ( n true | c-addr false )
        DW ZEROEQUAL
        DW QBRANCH, interp_num
        ; try a double literal  n.
        DW DNUMQ,ZEROEQUAL
        DW QBRANCH, interp_dnum
        ; not a number either: error
        DW PREREST
        DW HANDLER,FETCH,QBRANCH,interp_hard
        DW lit,-13,THROW_w
interp_hard:
        DW COUNT,TYPE
        DW lit,interp_err,lit,interp_err_len,TYPE,CR
        DW ABORT
interp_num:
        DW PREREST
        ; number n is on TOS
        ; if compiling, compile it as a literal
        DW STATE,FETCH
        DW ZEROEQUAL
        DW QBRANCH, interp_num_compile
        DW BRANCH, interp_lp    ; interpreting: leave n on stack, loop
interp_dnum:
        DW PREREST
        DW STATE,FETCH,ZEROEQUAL,QBRANCH,interp_dcomp
        DW BRANCH, interp_lp
interp_dcomp:
        DW TWOLIT,BRANCH, interp_lp
interp_num_compile:
        DW lit,lit,COMMAXT      ; compile LIT token
        DW COMMAXT              ; compile the number value
        DW BRANCH, interp_lp
interp_found:
        ; ( xt flag )  flag: -1=normal, 1=immediate  (ANS)
        ; if immediate OR interpreting: execute
        ; if compiling and not immediate: compile (COMMA the xt)
        DW DUP,ONEMINUS         ; flag-1: 0 if immediate (1-1), nonzero if normal (-1-1=-2)
        DW ZEROEQUAL            ; true if immediate
        DW QBRANCH, interp_check_state
        ; immediate word: always execute regardless of state
        DW DROP                 ; drop flag  ( xt )
        DW EXECUTE
        DW BRANCH, interp_lp
interp_check_state:
        DW DROP                 ; drop flag  ( xt )
        DW STATE,FETCH
        DW ZEROEQUAL
        DW QBRANCH, interp_compile
        ; interpreting: execute
        DW EXECUTE
        DW BRANCH, interp_lp
interp_compile:
        ; compiling: append xt to dictionary
        DW COMMAXT
        DW BRANCH, interp_lp

interp_err: DB '?'
interp_err_len equ 1

; =====================
; EVALUATE  ( c-addr u -- )
; =====================
h_EVALUATE:
        DW h_INTERPRET
        DB 0
        DB 8,'E','V','A','L','U','A','T','E'
EVALUATE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( c-addr u ) -- interpret the string in place, then restore the input state
        DW lit,SRCID,FETCH,TOR
        DW lit,-1,lit,SRCID,STORE   ; SOURCE-ID = -1 while evaluating a string
        DW TIB,FETCH,TOR
        DW NTIB,FETCH,TOR
        DW TOIN,FETCH,TOR
        DW NTIB,STORE               ; #TIB = u
        DW TIB,STORE                ; TIB = c-addr
        DW lit,0,TOIN,STORE         ; >IN = 0
        DW INTERPRET
        DW RFROM,TOIN,STORE
        DW RFROM,NTIB,STORE
        DW RFROM,TIB,STORE
        DW RFROM,lit,SRCID,STORE
        DW EXIT

; =====================
; QUIT  ( -- )  main interpreter loop
; =====================
h_QUIT:
        DW h_EVALUATE
        DB 0
        DB 4,'Q','U','I','T'
QUIT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,0,STATE,STORE    ; QUIT enters interpretation state
quit_lp:
        DW lit,TIBAREA,TIB,STORE
        DW TIB,FETCH,lit,80,ACCEPT,NTIB,STORE
        DW lit,0,TOIN,STORE
        DW INTERPRET
        DW STATE,FETCH
        DW ZEROEQUAL
        DW QBRANCH, quit_lp
        DW lit,quit_ok,lit,quit_ok_len,TYPE,CR
        DW BRANCH, quit_lp

quit_ok: DB ' ok'
quit_ok_len equ 3

; =====================
; ABORT  ( -- )  reset stacks and QUIT
; =====================
h_ABORT:
        DW h_QUIT
        DB 0
        DB 5,'A','B','O','R','T'
ABORT:
        ; Code word: reset stacks
        ; SP starts 2 above PSTACK so the first PUSH B (from lit) lands at PSTACK.
        ; DEPTH treats SP > PSTACK as empty (depth=0).
        LXI SP, PSTACK+2
        LXI H, RSTACK
        SHLD RSP_PTR
        LXI B, 0       ; BC=0; not a real stack item until first push
        ; jump to QUIT
        LXI D, ABORT_thread
        JMP donext
ABORT_thread:
        DW QUIT

; =====================
; CREATE  ( "name" -- )  create a new word
; =====================
h_CREATE:
        DW h_ABORT
        DB 0
        DB 6,'C','R','E','A','T','E'
CREATE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( "name" -- )  build a new dictionary header at HERE
        ; Header layout: [DW link][DB flags][DB len][name chars][CFA...]
        ; After CREATE, HERE points at CFA (ready for COMMACF etc.)
        ;
        ; FIX: We save caller's TOS to CREATE_TOS at the start and restore
        ; it at the end, so callers like CONSTANT (which have a value in TOS)
        ; are not affected by the PSP depth changes inside CREATE.
        ;
        ; Step 0: save caller's TOS (e.g. 31416 for CONSTANT)
        DW lit,CREATE_TOS,STORE  ; [CREATE_TOS]=TOS; new TOS = whatever was under it
        ; Step 1: parse name from input  ( -- c-addr )
        DW lit,' ',WORD_w
        ; c-addr = WORD_BUF (counted string: len byte + chars)
        ; Step 2: capture current HERE as the new word's LFA address
        DW HERE                         ; ( c-addr lfa )
        ; Step 3: write link field = current LAST (previous LFA) at HERE, advance 2
        DW LAST_WORD,FETCH              ; ( c-addr lfa last-lfa )
        DW OVER,STORE                   ; [lfa] = last-lfa  ( c-addr lfa )
        DW lit,2,ALLOT                  ; HERE += 2 (past link field)
        ; Step 4: write flags byte = 0
        DW lit,0,CCOMMA                 ; ( c-addr lfa )
        ; Step 5: copy counted name (len + chars) from c-addr to HERE
        DW OVER                         ; ( c-addr lfa c-addr )
        DW DUP,CFETCH,ONEPLUS           ; ( c-addr lfa c-addr len+1 )
        DW HERE,SWAP                    ; ( c-addr lfa c-addr here len+1 )
        DW CMOVE                        ; copy  ( c-addr lfa )
        ; Step 6: advance HERE past the name bytes
        DW OVER,CFETCH,ONEPLUS,ALLOT    ; allot len+1 bytes  ( c-addr lfa )
        ; Step 7: update LAST to point to our new LFA
        DW LAST_WORD,STORE              ; LAST = lfa  ( c-addr )
        DW DROP                         ; drop c-addr  ( )
        ; Step 8: write default 5-byte CFA: CALL dovar (3 bytes) + DW 0 (2 bytes)
        ; After this, HERE = CFA+5 and user data starts there.
        DW lit,dovar,COMMACF            ; write CALL dovar at CFA+0..2, HERE=CFA+3
        DW lit,0,COMMA                  ; write DW 0 at CFA+3..4, HERE=CFA+5
        ; Step 9: restore caller's TOS from CREATE_TOS scratch cell.
        DW RESTORE_TOS                  ; ( saved-TOS )
        DW EXIT

; =====================
; :  ( "name" -- )  begin colon definition
; =====================
h_COLON:
        DW h_CREATE
        DB 0
        DB 1,':'
COLON:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; CREATE writes CALL dovar + DW 0; patch CFA to docolon
        ; After CREATE, HERE = CFA+5 (where thread will be compiled)
        DW CREATE
        DW HERE,lit,5,MINUS     ; ( cfa )
        DW lit,docolon,SWAP     ; ( docolon cfa )
        DW STORECF,HIDE         ; patch and hide the word
        DW HERE,lit,5,MINUS,lit,CURDEF,STORE   ; remember xt for RECURSE
        DW lit,1,STATE,STORE,EXIT

; =====================
; ;  ( -- )  end colon definition  IMMEDIATE
; =====================
h_SEMICOLON:
        DW h_COLON
        DB 80h          ; immediate
        DB 1,03Bh
SEMICOLON:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,EXIT,COMMAXT,REVEAL
        DW lit,0,STATE,STORE,EXIT

; =====================
; DOES>  IMMEDIATE
; =====================
h_RECURSE:
        DW h_SEMICOLON
        DB 80h                  ; immediate
        DB 7,'R','E','C','U','R','S','E'
RECURSE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; Compile a call to the word currently being defined.
        ; LAST holds its LFA; NFA = LFA+3; CFA = NFA>CFA
        DW lit,CURDEF,FETCH     ; xt of the definition in progress (works for :NONAME too)
        DW COMMAXT
        DW EXIT
CURDEF: DW 0

h_DOES:
        DW h_RECURSE
        DB 80h
        DB 5,'D','O','E','S','>'
DOES:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; DOES> is IMMEDIATE: runs at compile time inside a defining word.
        ; Compile (DOES>) into the current definition, followed by a DW
        ; that holds the does-body start address (computed as HERE+4:
        ;   2 bytes for the DW itself + 2... actually HERE after COMMA).
        ; Then continue compiling the DOES> body normally.
        ; Step 1: compile token for pardoes (the runtime patcher)
        DW lit,pardoes,COMMAXT
        ; Step 2: compile does_body address = HERE+4
        ;   +2 to skip past the DW slot itself
        ;   +2 to skip past the EXIT token (compiled in step 3)
        ;   = first token of the DOES> body
        DW HERE,lit,4,PLUS,COMMA
        ; Step 3: compile EXIT to end the defining-word's setup thread
        DW lit,EXIT,COMMAXT
        DW EXIT

; =====================
; IF THEN ELSE  ( compile-time )
; =====================
h_IF:
        DW h_DOES
        DB 80h
        DB 2,'I','F'
IF_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,QBRANCH,COMMA,HERE,lit,0,COMMA,EXIT

h_THEN:
        DW h_IF
        DB 80h
        DB 4,'T','H','E','N'
THEN_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW HERE,SWAP,STORE,EXIT

h_ELSE:
        DW h_THEN
        DB 80h
        DB 4,'E','L','S','E'
ELSE_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,BRANCH,COMMA,HERE,lit,0,COMMA,SWAP,HERE,SWAP,STORE,EXIT

; =====================
; BEGIN UNTIL AGAIN WHILE REPEAT
; =====================
h_BEGIN:
        DW h_ELSE
        DB 80h
        DB 5,'B','E','G','I','N'
BEGIN_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW HERE,EXIT

h_UNTIL:
        DW h_BEGIN
        DB 80h
        DB 5,'U','N','T','I','L'
UNTIL_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,QBRANCH,COMMA,COMMA,EXIT

h_AGAIN:
        DW h_UNTIL
        DB 80h
        DB 5,'A','G','A','I','N'
AGAIN_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,BRANCH,COMMA,COMMA,EXIT

h_WHILE:
        DW h_AGAIN
        DB 80h
        DB 5,'W','H','I','L','E'
WHILE_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,QBRANCH,COMMA,HERE,lit,0,COMMA,SWAP,EXIT   ; ( dest -- orig dest )

h_REPEAT:
        DW h_WHILE
        DB 80h
        DB 6,'R','E','P','E','A','T'
REPEAT_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; stack on entry: ( hole-addr back-addr )
        ; compile BRANCH <back-addr>, then patch hole-addr with HERE
        DW lit,BRANCH,COMMA,COMMA,HERE,SWAP,STORE,EXIT

; =====================
; DO LOOP +LOOP LEAVE
; =====================
h_DO:
        DW h_REPEAT
        DB 80h
        DB 2,'D','O'
DO_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; Push ( 0 body_start ) — 0 means no forward-ref slot to patch
        DW lit,xdo,COMMA,lit,0,HERE,EXIT

h_LOOP:
        DW h_DO
        DB 80h
        DB 4,'L','O','O','P'
LOOP_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; Stack: ( orig dest ) where orig=0 means DO, orig!=0 means ?DO
        ; 1. compile xloop
        ; 2. COMMA: compile dest (backward address)
        ; 3. if orig != 0: patch [orig] with HERE
        DW lit,xloop,COMMA,COMMA
        DW DUP,ZEROEQUAL,QBRANCH,loop_patch_fwd
        DW DROP,EXIT
loop_patch_fwd:
        DW HERE,SWAP,STORE,EXIT

h_PLUSLOOP:
        DW h_LOOP
        DB 80h
        DB 5,'+','L','O','O','P'
PLUSLOOP_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; Same protocol as LOOP but compile xplusloop
        DW lit,xplusloop,COMMA,COMMA
        DW DUP,ZEROEQUAL,QBRANCH,plusloop_patch_fwd
        DW DROP,EXIT
plusloop_patch_fwd:
        DW HERE,SWAP,STORE,EXIT

; =====================
; LITERAL  IMMEDIATE
; =====================
h_LITERAL:
        DW h_PLUSLOOP
        DB 80h
        DB 7,'L','I','T','E','R','A','L'
LITERAL_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,lit,COMMA,COMMA,EXIT

; =====================
; POSTPONE  IMMEDIATE
; =====================
h_POSTPONE:
        DW h_LITERAL
        DB 80h
        DB 8,'P','O','S','T','P','O','N','E'
POSTPONE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',WORD_w,FIND
        DW DUP,ZEROEQUAL
        DW QBRANCH, pp_found
        DW DROP,NUMBERQ,DROP,LITERAL_w,EXIT
pp_found:
        DW lit,1,EQUAL          ; immediate?
        DW QBRANCH, pp_normal
        DW COMMA,EXIT           ; compile directly
pp_normal:
        DW lit,lit,COMMA,COMMA,lit,COMMA,COMMA,EXIT

; =====================
; ."  ( -- )  compile string literal  IMMEDIATE
; =====================
; PARSE_QUOTE  ( -- c-addr u )  parse input to closing ", return string
; Internal helper for ." and S" — not in dictionary.
; DE=IP is preserved by saving/restoring via RSP (use 8080 stack since it's a CODE word).
; =====================
PARSE_QUOTE:
        ; On entry: BC=TOS, DE=IP.  We call this as a CODE word via CALL from docolon,
        ; so the 8080 stack has the CALL return address on top (which is in the thread).
        ; Actually PARSE_QUOTE is called via DW PARSE_QUOTE in the thread, so donext
        ; dispatched here. DE=IP, BC=TOS. We must leave DE=IP intact.
        ;
        ; Save DE (IP) on the 8080 stack temporarily so we can use DE freely.
        ; But SP is the PSP — pushing to it is fine (it's the parameter stack).
        ; Strategy: save IP by pushing it as two bytes via PUSH D onto PSP,
        ; then pop at end. This displaces PSP by 2 words temporarily but that's safe.
        ;
        ; Better: use dedicated scratch. UD_DLO is used by xloop; use CM_SRC instead.
        MOV H,D
        MOV L,E
        SHLD CM_SRC         ; CM_SRC = IP save
        ; Push old TOS (BC) so PSP reflects the full stack
        PUSH B
        ; Load >IN from user area (U_TOIN = 10 bytes from UAREA base = offset 10)
        ; U_TOIN equ 4 in the user variable offsets * 2 bytes each = offset 8? Let's check.
        ; From earlier: U_TOIN equ 4 means 4th user var, each 2 bytes → byte offset 8
        ; Actually check the equates:
        LHLD UP_PTR         ; HL = UAREA base (e.g. 4200h)
        LXI D,U_TOIN      ; byte offset of >IN  (U_TOIN equ 4, so offset = 8)
        DAD D               ; HL = &>IN
        MOV E,M
        INX H
        MOV D,M             ; DE = >IN (offset into input buffer)
        ; Compute start address: TIB + >IN
        LHLD UAREA+U_TIB        ; TIB base (variable, so EVALUATE can redirect input)
        DAD D               ; HL = c-addr = TIB + >IN  (start of string)
        MOV B,H
        MOV C,L             ; BC = c-addr (save)
        ; Scan for closing " to find length
        MVI D,0             ; D = length counter
pq_loop:
        MOV A,M
        CPI 22h             ; closing "?
        JZ  pq_end
        ORA A               ; null / end of buffer?
        JZ  pq_end
        INX H
        INR D               ; length++
        JMP pq_loop
pq_end:
        ; HL points to closing " (or null). Skip closing ".
        INX H
        ; Update >IN = HL - TIBAREA
        XCHG                    ; DE = ptr (IP already saved by caller)
        LHLD UAREA+U_TIB
        MOV A,E
        SUB L
        MOV E,A
        MOV A,D
        SBB H
        MOV D,A                 ; DE = new >IN = ptr - TIB
        ; DE = new >IN
        ; Store back to user area
        PUSH B              ; save c-addr
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B               ; HL = &>IN
        MOV M,E
        INX H
        MOV M,D             ; >IN updated
        POP B               ; BC = c-addr again
        ; Stack result: push c-addr, make length=D the new TOS
        ; PSP currently has: [old_TOS, ...]. We pushed B at start.
        ; We need: ( old_TOS c-addr u ) with u=TOS=BC
        PUSH B              ; push c-addr onto PSP
        MVI B,0
        MOV C,D             ; BC = u (length, 0-255)
        ; Restore IP
        LHLD CM_SRC
        MOV D,H
        MOV E,L             ; DE = IP restored
        JMP donext

; =====================
h_DOTQUOTE:
        DW h_POSTPONE
        DB 80h
        DB 2,'.',22h
DOTQUOTE:
        ; CODE IMMEDIATE: parse input to closing ", compile dotq_do + length word + char bytes.
        ; Entry: BC=TOS, DE=IP.
        ; Scratch used: CM_SRC=IP, CM_DST=c-addr of string in TIB, CM_CNT=length (1 byte)
        ; No Forth DO loop — pure assembly (DO loop would corrupt RSP inside docolon).
        MOV H,D
        MOV L,E
        SHLD CM_SRC             ; save IP

        ; --- Scan TIB from >IN for closing " ---
        LHLD UP_PTR
        LXI D,U_TOIN
        DAD D                   ; HL = &>IN
        MOV E,M
        INX H
        MOV D,M                 ; DE = >IN (16-bit offset)
        LHLD UAREA+U_TIB        ; TIB base (variable, so EVALUATE can redirect input)
        DAD D                   ; HL = c-addr = TIB + >IN
        SHLD CM_DST             ; save c-addr
        MVI A,0
        STA CM_CNT              ; length = 0
dq_scan:
        MOV A,M
        CPI 22h                 ; closing "?
        JZ  dq_scan_end
        ORA A                   ; null?
        JZ  dq_scan_end
        INX H
        LDA CM_CNT
        INR A
        STA CM_CNT
        JMP dq_scan
dq_scan_end:
        INX H                   ; skip past closing "
        ; Compute new >IN = HL - TIBAREA
        XCHG                    ; DE = ptr (IP already saved by caller)
        LHLD UAREA+U_TIB
        MOV A,E
        SUB L
        MOV E,A
        MOV A,D
        SBB H
        MOV D,A                 ; DE = new >IN = ptr - TIB
        ; DE = new >IN value. Update user area >IN.
        PUSH B                  ; preserve TOS across >IN update
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B                   ; HL = &>IN
        MOV M,E
        INX H
        MOV M,D
        POP B                   ; restore TOS

        ; --- Compile dotq_do token (2 bytes) ---
        LHLD VAR_DP
        MVI M,low dotq_do
        INX H
        MVI M,high dotq_do
        INX H
        ; --- Compile length as 16-bit word ---
        LDA CM_CNT
        MOV M,A                 ; low byte = length
        INX H
        MVI M,0                 ; high byte = 0
        INX H
        SHLD VAR_DP             ; update HERE

        ; --- Compile each character byte ---
        PUSH B                  ; preserve TOS
        LHLD CM_DST             ; HL = c-addr (start of string in TIB)
        LDA CM_CNT
        MOV B,A                 ; B = char count
        ORA A
        JZ  dq_no_chars
dq_char_loop:
        MOV A,M                 ; A = char from TIB
        MOV E,A                 ; save char
        SHLD CM_DST             ; save c-addr
        LHLD VAR_DP             ; HL = HERE
        MOV M,E                 ; store char
        INX H
        SHLD VAR_DP             ; update HERE
        LHLD CM_DST             ; restore c-addr
        INX H                   ; advance c-addr
        DCR B
        JNZ dq_char_loop
dq_no_chars:
        POP B                   ; restore TOS
        LHLD CM_SRC
        MOV D,H
        MOV E,L                 ; restore IP
        JMP donext

dotq_do:        ; runtime: ( -- )  IP points to: DW length, then length bytes of string
        ; On entry BC=TOS (must be preserved), DE=IP.
        ; Read length word, then print each char, advance IP past string data.
        PUSH B          ; preserve TOS on PSP
        XCHG            ; HL = IP
        MOV C,M
        INX H
        MOV B,M
        INX H           ; BC = length, HL = pointer to first char (c-addr)
        ; Compute new IP = c-addr + length, save in DE
        PUSH H          ; save c-addr
        DAD B           ; HL = past string = new IP
        XCHG            ; DE = new IP, HL = junk
        POP H           ; HL = c-addr
        ; Print BC chars from HL
        MOV A,B
        ORA C
        JZ  dotq_done
dotq_lp:
        MOV A,M         ; get char
        PUSH H
        PUSH B
        CALL serial_tx  ; send it
        POP B
        POP H
        INX H
        DCX B
        MOV A,B
        ORA C
        JNZ dotq_lp
dotq_done:
        POP B           ; restore original TOS
        JMP donext

; =====================
; S"  ( -- c-addr u )  string literal  IMMEDIATE
; =====================
h_SQUOTE:
        DW h_DOTQUOTE
        DB 80h
        DB 2,'S',22h
SQUOTE:
        ; CODE IMMEDIATE: parse to closing ", compile sq_do + length word + char bytes;
        ; in interpret mode just call PARSE_QUOTE logic and push ( c-addr u ).
        ; Entry: BC=TOS, DE=IP.
        ; First check STATE to decide compile vs interpret.
        MOV H,D
        MOV L,E
        SHLD CM_SRC             ; save IP

        ; Check STATE
        LHLD UP_PTR
        LXI D,U_STATE
        DAD D                   ; HL = &STATE
        MOV A,M
        INX H
        ORA M                   ; STATE == 0?
        JZ  sq_interp           ; zero = interpreting

        ; --- Compiling mode: same as DOTQUOTE but compile sq_do instead ---
        ; Scan TIB from >IN for closing "
        LHLD UP_PTR
        LXI D,U_TOIN
        DAD D
        MOV E,M
        INX H
        MOV D,M                 ; DE = >IN
        LHLD UAREA+U_TIB        ; TIB base (variable, so EVALUATE can redirect input)
        DAD D                   ; HL = c-addr
        SHLD CM_DST
        MVI A,0
        STA CM_CNT
sq_scan:
        MOV A,M
        CPI 22h
        JZ  sq_scan_end
        ORA A
        JZ  sq_scan_end
        INX H
        LDA CM_CNT
        INR A
        STA CM_CNT
        JMP sq_scan
sq_scan_end:
        INX H
        XCHG                    ; DE = ptr (IP already saved by caller)
        LHLD UAREA+U_TIB
        MOV A,E
        SUB L
        MOV E,A
        MOV A,D
        SBB H
        MOV D,A                 ; DE = new >IN = ptr - TIB
        PUSH B
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B
        MOV M,E
        INX H
        MOV M,D
        POP B

        ; Compile sq_do token
        LHLD VAR_DP
        MVI M,low sq_do
        INX H
        MVI M,high sq_do
        INX H
        ; Compile length word
        LDA CM_CNT
        MOV M,A
        INX H
        MVI M,0
        INX H
        SHLD VAR_DP

        ; Compile each char
        PUSH B
        LHLD CM_DST
        LDA CM_CNT
        MOV B,A
        ORA A
        JZ  sq_no_chars
sq_char_loop:
        MOV A,M
        MOV E,A
        SHLD CM_DST
        LHLD VAR_DP
        MOV M,E
        INX H
        SHLD VAR_DP
        LHLD CM_DST
        INX H
        DCR B
        JNZ sq_char_loop
sq_no_chars:
        POP B
        LHLD CM_SRC
        MOV D,H
        MOV E,L
        JMP donext

sq_interp:
        ; Interpret mode: call PARSE_QUOTE inline, push ( c-addr u )
        ; Scan TIB from >IN for closing "
        LHLD UP_PTR
        LXI D,U_TOIN
        DAD D
        MOV E,M
        INX H
        MOV D,M                 ; DE = >IN
        LHLD UAREA+U_TIB        ; TIB base (variable, so EVALUATE can redirect input)
        DAD D                   ; HL = c-addr
        PUSH H                  ; save c-addr
        MVI A,0
        STA CM_CNT
sqi_scan:
        MOV A,M
        CPI 22h
        JZ  sqi_scan_end
        ORA A
        JZ  sqi_scan_end
        INX H
        LDA CM_CNT
        INR A
        STA CM_CNT
        JMP sqi_scan
sqi_scan_end:
        INX H
        XCHG                    ; DE = ptr (IP already saved by caller)
        LHLD UAREA+U_TIB
        MOV A,E
        SUB L
        MOV E,A
        MOV A,D
        SBB H
        MOV D,A                 ; DE = new >IN = ptr - TIB
        PUSH B
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B
        MOV M,E
        INX H
        MOV M,D
        POP B
        ; Stack result: push c-addr, BC = u
        POP H                   ; HL = c-addr
        PUSH B                  ; push old TOS
        MOV B,H
        MOV C,L                 ; BC = c-addr (push it)
        PUSH B
        LDA CM_CNT
        MVI B,0
        MOV C,A                 ; BC = u (new TOS)
        LHLD CM_SRC
        MOV D,H
        MOV E,L
        JMP donext

sq_do:  ; runtime: ( -- c-addr u )
        ; On entry: BC=old TOS, DE=IP pointing to [length word][chars...]
        XCHG            ; HL = IP (points to length word)
        PUSH B          ; push old TOS onto param stack
        MOV C,M         ; C = lo(length)
        INX H
        MOV B,M         ; B = hi(length) → BC = u
        INX H           ; HL = c-addr (first char of string)
        PUSH H          ; push c-addr; u stays in BC as new TOS
        DAD B           ; HL = c-addr + u = one past end of string
        XCHG            ; DE = new IP (past the inline string)
        ; Stack: ( old_TOS c-addr ) BC=u
        JMP donext

; =====================
; CHAR  ( "c" -- c )  get next char from input
; =====================
h_CHAR:
        DW h_SQUOTE
        DB 0
        DB 4,'C','H','A','R'
CHAR_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',WORD_w,ONEPLUS,CFETCH,EXIT

; =====================
; [CHAR]  IMMEDIATE
; =====================
h_BCHAR:
        DW h_CHAR
        DB 80h
        DB 6,'[','C','H','A','R',']'
BCHAR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',WORD_w,ONEPLUS,CFETCH,LITERAL_w,EXIT

; =====================
; [  IMMEDIATE - enter interpret state
; =====================
h_LBRACKET:
        DW h_BCHAR
        DB 80h
        DB 1,'['
LBRACKET:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,0,STATE,STORE,EXIT

; =====================
; ]  - enter compile state
; =====================
h_RBRACKET:
        DW h_LBRACKET
        DB 0
        DB 1,']'
RBRACKET:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,1,STATE,STORE,EXIT

; =====================
; VARIABLE  ( "name" -- )
; =====================
h_VARIABLE:
        DW h_RBRACKET
        DB 0
        DB 8,'V','A','R','I','A','B','L','E'
VARIABLE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; CREATE writes CALL dovar + DW 0 (5-byte CFA), HERE=CFA+5
        ; Write one cell of storage (initial value 0) at CFA+5
        DW CREATE,lit,0,COMMA,EXIT

; =====================
; (RESTORE-TOS)  ( -- n )  internal: load CREATE_TOS into TOS without pushing
; Used by CREATE to restore caller's TOS after building the dict header.
; Stack effect: replaces current TOS (which must be meaningless/"empty") with
; the value saved in CREATE_TOS.  Does NOT pop or push PSP.
; =====================
h_RESTORE_TOS:
        DW h_VARIABLE
        DB 0
        DB 13,'(','R','E','S','T','O','R','E','-','T','O','S',')'
RESTORE_TOS:
        PUSH B                  ; push current TOS down so the stack stays balanced
        LHLD CREATE_TOS
        MOV B,H
        MOV C,L
        JMP donext

; =====================
; CONSTANT  ( n "name" -- )
; =====================
h_CONSTANT:
        DW h_RESTORE_TOS
        DB 0
        DB 8,'C','O','N','S','T','A','N','T'
CONSTANT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; CREATE writes CALL dovar + DW 0; HERE = CFA+5
        ; Patch CFA handler from dovar to docon, then write value at CFA+5
        DW CREATE
        DW HERE,lit,5,MINUS     ; ( cfa )
        DW lit,docon,SWAP       ; ( docon cfa )
        DW STORECF              ; patch CALL docon into CFA+0..2
        DW COMMA,EXIT           ; write constant value at CFA+5

; =====================
; 2VARIABLE
; =====================
h_TWOVARIABLE:
        DW h_CONSTANT
        DB 0
        DB 9,'2','V','A','R','I','A','B','L','E'
TWOVARIABLE:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; CREATE writes CALL dovar + DW 0 (5-byte CFA), HERE=CFA+5
        ; Allocate two cells at CFA+5 and CFA+7
        DW CREATE,lit,0,COMMA,lit,0,COMMA,EXIT

; =====================
; 2CONSTANT
; =====================
h_TWOCONSTANT:
        DW h_TWOVARIABLE
        DB 0
        DB 9,'2','C','O','N','S','T','A','N','T'
TWOCONSTANT:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; CREATE writes CALL dovar + DW 0; patch to docon, write hi then lo
        DW CREATE
        DW HERE,lit,5,MINUS     ; ( cfa )
        DW lit,do2con,SWAP      ; ( do2con cfa )
        DW STORECF              ; patch CFA to CALL do2con
        DW COMMA,COMMA,EXIT     ; x2 at CFA+5, x1 at CFA+7

; =====================
; Misc: TUCK  2DUP  2DROP  2SWAP  2OVER  NIP
; =====================
h_TUCK:
        DW h_TWOCONSTANT
        DB 0
        DB 4,'T','U','C','K'
TUCK:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW SWAP,OVER,EXIT

h_TWODUP:
        DW h_TUCK
        DB 0
        DB 4,'2','D','U','P'
TWODUP:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW OVER,OVER,EXIT

h_TWODROP:
        DW h_TWODUP
        DB 0
        DB 5,'2','D','R','O','P'
TWODROP:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW DROP,DROP,EXIT

h_TWOSWAP:
        DW h_TWODROP
        DB 0
        DB 5,'2','S','W','A','P'
TWOSWAP:
        ; ( a b c d -- c d a b )
        ; Before: BC=d, [SP+0]=c lo, [SP+1]=c hi, [SP+2]=b lo, [SP+3]=b hi, [SP+4]=a lo, [SP+5]=a hi
        ; After:  BC=b, PSP top-to-bottom: a, d, c  (so bottom-to-top: c d a, TOS=b)
        POP H           ; HL=c, BC=d still
        SHLD CM_SRC     ; save c
        POP H           ; HL=b
        SHLD CM_DST     ; save b
        POP H           ; HL=a, stack=[]
        SHLD CM_CNT     ; save a (cannot use XCHG: DE=IP)
        LHLD CM_SRC     ; HL=c
        PUSH H          ; push c (deepest)
        PUSH B          ; push d (BC=d)
        LHLD CM_CNT     ; HL=a
        PUSH H          ; push a (top of PSP)
        LHLD CM_DST
        MOV B,H
        MOV C,L         ; BC=b (new TOS)
        JMP donext

h_TWOOVER:
        DW h_TWOSWAP
        DB 0
        DB 5,'2','O','V','E','R'
TWOOVER:
        ; ( a b c d -- a b c d a b )
        ; BC=d, [SP+0]=c, [SP+2]=b, [SP+4]=a
        ; Copy a and b from stack, push them, then restore d as TOS
        ; Use scratch memory to avoid clobbering DE=IP
        ; Pop c -> scratch, pop b -> scratch, pop a -> scratch
        POP H           ; HL=c
        SHLD CM_SRC     ; save c
        POP H           ; HL=b
        SHLD CM_DST     ; save b
        POP H           ; HL=a
        SHLD CM_CNT     ; save a
        ; Stack is now empty (all 3 cells popped)
        ; Re-push in original order: a, b, c, d(BC)
        PUSH H          ; push a (HL still = a)
        LHLD CM_DST     ; HL=b
        PUSH H          ; push b
        LHLD CM_SRC     ; HL=c
        PUSH H          ; push c
        PUSH B          ; push d (original TOS)
        ; Now push copies of a and b
        LHLD CM_CNT     ; HL=a
        PUSH H          ; push a
        LHLD CM_DST     ; HL=b
        MOV B,H
        MOV C,L         ; BC=b (new TOS)
        JMP donext

h_NIP:
        DW h_TWOOVER
        DB 0
        DB 3,'N','I','P'
NIP:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW SWAP,DROP,EXIT

; =====================
; DEPTH  ( -- n )  number of items on parameter stack
; Stack layout: TOS is in BC (not on SP stack).
; Items below TOS are at SP+0 (2nd), SP+2 (3rd), etc.
; PSTACK is the initial empty-stack address (7F00h).
; Items on SP-stack = (PSTACK - SP) / 2
; Total depth = items_on_sp_stack + 1  (for TOS in BC)
; =====================
h_DEPTH:
        DW h_NIP
        DB 0
        DB 5,'D','E','P','T','H'
DEPTH:
        ; Save IP (DE clobbered below by LXI D)
        MOV H,D
        MOV L,E
        SHLD UD_DLO
        ; Stack convention with ABORT setting SP=PSTACK+2:
        ;   SP > PSTACK (i.e. SP=PSTACK+2): truly empty, depth=0
        ;   SP == PSTACK: one real item in BC (first lit pushed old BC to PSTACK),
        ;                 depth = 1
        ;   SP < PSTACK: depth = (PSTACK-SP)/2 + 1
        ; Do NOT push BC before measuring — measure SP directly.
        LXI H,0
        DAD SP              ; HL = SP
        LXI D,PSTACK        ; DE = PSTACK (IP saved, safe to clobber DE)
        ; If HL > DE (SP > PSTACK): truly empty
        ; Compare: subtract DE from HL and check sign/carry
        ; Easier: check if SP >= PSTACK+2 (i.e. SP > PSTACK)
        ; Since SP is either PSTACK+2, PSTACK, or PSTACK-2n:
        ;   SP == PSTACK+2 → empty
        ;   SP == PSTACK   → depth 1
        ;   SP <  PSTACK   → depth (PSTACK-SP)/2 + 1
        ; Check SP == PSTACK+2:
        MOV A,L
        SUI 2               ; A = SP_lo - 2
        MOV A,H
        SBI 0               ; A = SP_hi - borrow (handles carry from low byte)
        ; Now check if original SP_lo-2 == PSTACK_lo and SP_hi-borrow == PSTACK_hi
        ; Simpler: just compare HL with PSTACK+2 directly
        ; HL = SP. Load PSTACK+2 into a reg and compare.
        ; Actually: check if SP > PSTACK by seeing if SP == PSTACK+2
        ; (SP can only be PSTACK+2 when empty after ABORT, never otherwise
        ;  since stack only grows down from there)
        LXI H,0
        DAD SP              ; HL = SP (reload, since we clobbered A)
        ; Check SP == PSTACK+2
        MOV A,H
        CPI (PSTACK+2) >> 8
        JNZ depth_check_pstack
        MOV A,L
        CPI (PSTACK+2) & 0FFh
        JNZ depth_check_pstack
        ; SP == PSTACK+2: truly empty, return 0
        PUSH B
        LXI B,0
        JMP depth_done
depth_check_pstack:
        ; Check SP == PSTACK (one item, TOS in BC)
        MOV A,H
        CPI PSTACK >> 8
        JNZ depth_notempty
        MOV A,L
        CPI PSTACK & 0FFh
        JNZ depth_notempty
        ; SP == PSTACK: depth = 1
        PUSH B
        LXI B,1
        JMP depth_done
depth_notempty:
        ; SP < PSTACK: depth = (PSTACK-SP)/2 + 1
        ; HL = SP, DE = PSTACK
        MOV A,H
        CMA
        MOV H,A
        MOV A,L
        CMA
        MOV L,A
        INX H               ; HL = -SP (two's complement)
        DAD D               ; HL = PSTACK - SP = 2 * (items below TOS)
        ; Divide by 2
        MOV A,H
        ORA A
        RAR
        MOV H,A
        MOV A,L
        RAR
        MOV L,A             ; HL = items below TOS
        INX H               ; add 1 for TOS in BC
        PUSH B
        MOV B,H
        MOV C,L             ; BC = depth
depth_done:
        LHLD UD_DLO
        MOV D,H
        MOV E,L             ; restore IP
        JMP donext

; =====================
; SPY  ( -- )  print stack depth as a single hex char without touching pstack
; Useful for debugging inside colon definitions.
; =====================
h_SPY:
        DW h_DEPTH
        DB 0
        DB 3,'S','P','Y'
SPY:
        ; Compute depth (same as DEPTH) but emit as ASCII hex, leave stack untouched.
        ; Save DE=IP
        MOV H,D
        MOV L,E
        SHLD UD_DLO
        ; HL = SP
        LXI H,0
        DAD SP
        ; Check SP == PSTACK+2 → depth 0
        MOV A,H
        CPI (PSTACK+2) >> 8
        JNZ spy_check_pstack
        MOV A,L
        CPI (PSTACK+2) & 0FFh
        JNZ spy_check_pstack
        MVI A,'0'
        JMP spy_emit
spy_check_pstack:
        ; Check SP == PSTACK → depth 1
        MOV A,H
        CPI PSTACK >> 8
        JNZ spy_notempty
        MOV A,L
        CPI PSTACK & 0FFh
        JNZ spy_notempty
        MVI A,'1'
        JMP spy_emit
spy_notempty:
        ; depth = (PSTACK-SP)/2 + 1
        ; HL=SP, negate and add PSTACK
        MOV A,H
        CMA
        MOV H,A
        MOV A,L
        CMA
        MOV L,A
        INX H           ; HL = -SP (two's complement)
        LXI D,PSTACK
        DAD D           ; HL = PSTACK-SP
        ; divide by 2
        MOV A,H
        ORA A
        RAR
        MOV H,A
        MOV A,L
        RAR
        MOV L,A
        INX H           ; +1 for TOS in BC
        ; HL = depth. Print as single hex char (0-9 A-F)
        MOV A,L
        CPI 10
        JC  spy_digit
        ADI 'A'-10
        JMP spy_emit
spy_digit:
        ADI '0'
spy_emit:
        CALL serial_tx  ; print the depth digit
        ; Restore IP and BC unchanged (pstack untouched)
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext

; =====================
; PICK  ( xu ... x1 x0 u -- xu ... x1 x0 xu )
; Copy the uth item (0-indexed: 0 PICK = DUP, 1 PICK = OVER)
; Stack layout (TOS=BC not on SP-stack):
;   TOS     = BC           (index 0)
;   SP+0,1  = 2nd item     (index 1)
;   SP+2,3  = 3rd item     (index 2)
;   SP+(n-1)*2 = nth item
; =====================
h_PICK:
        DW h_SPY
        DB 0
        DB 4,'P','I','C','K'
PICK:
        ; BC = u. Consumes u, copies the uth item of the remaining stack.
        ; After u is removed from TOS, the remaining stack has:
        ;   index 0 = new TOS = [SP+0]
        ;   index 1 = second  = [SP+2]
        ;   index u = target  = [SP + u*2]
        ; Result: pop new TOS from SP into old BC slot (don't push anything),
        ;         then copy target, push old TOS, set BC = target.
        ; Wait — simpler: just replace BC with target, push nothing.
        ; ( xu ... x1 x0 u -- xu ... x1 x0 xu )
        ; u consumed. x0 stays on stack. We set BC = xu = [SP + u*2].
        ; But first pop x0 from SP into... hmm, x0 must stay.
        ; Actually: u is consumed (BC), stack below is x0..xu.
        ; We want to leave x0..xu unchanged and push xu on top.
        ; xu is at SP + u*2. We don't remove it. We just set BC = xu
        ; and push the old TOS (x0 = [SP+0]) ... no.
        ;
        ; Let's think step by step:
        ; Before: stack = ... xu xu-1 ... x1 x0, TOS(BC) = u
        ; After:  stack = ... xu xu-1 ... x1 x0 xu  (xu copied to TOS, x0..xu untouched)
        ;
        ; So: BC (=u) is replaced by xu. x0..xu stay on SP-stack.
        ; xu is at SP + u*2.
        ; We just need to read [SP + u*2] into BC. No push/pop of data items needed.
        MOV H,B
        MOV L,C             ; HL = u
        DAD H               ; HL = u*2
        DAD SP              ; HL = SP + u*2 = address of xu
        MOV C,M             ; lo byte of xu
        INX H
        MOV B,M             ; hi byte of xu  =>  BC = xu
        JMP donext

; =====================
; ROLL  ( xu xu-1 ... x1 x0 u -- xu-1 ... x1 x0 xu )
; Remove xu from position u and bring to TOS.
; 0 ROLL = nop, 1 ROLL = SWAP, 2 ROLL = ROT
;
; Implemented as a colon word using recursion:
;   : ROLL  DUP 0= IF DROP EXIT THEN  >R SWAP R> 1- RECURSE ;
; (Recursively swaps the target up one position at a time)
; =====================
h_ROLL:
        DW h_PICK
        DB 0
        DB 4,'R','O','L','L'
ROLL:
        ; : ROLL  DUP 0= IF DROP EXIT THEN  SWAP >R 1- RECURSE  R> SWAP ;
        ; ( xu ... x1 x0 u -- xu-1 ... x1 x0 xu )
        ; Base: u=0 -> just drop u, x0 stays as TOS.
        ; Step: SWAP x0 below u-1, >R save x0, recurse to bring xu up,
        ;        R> restore x0, SWAP to put xu on top.
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW DUP,ZEROEQUAL
        DW QBRANCH,roll_nonzero
        DW DROP,EXIT
roll_nonzero:
        DW SWAP,TOR
        DW ONEMINUS
        DW ROLL             ; recursive call to self
        DW RFROM,SWAP
        DW EXIT

; =====================
; UD* U* M*
; =====================
h_UDSTAR:
        DW h_ROLL
        DB 0
        DB 3,'U','D','*'
UDSTAR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( ud u -- ud' )  ud * u -> ud'
        DW DUP,TOR,UMSTAR,DROP
        DW SWAP,RFROM,UMSTAR
        DW ROT,PLUS,EXIT

h_USTAR:
        DW h_UDSTAR
        DB 0
        DB 2,'U','*'
USTAR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW UMSTAR,DROP,EXIT

h_MSTAR:
        DW h_USTAR
        DB 0
        DB 2,'M','*'
MSTAR:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TWODUP,XOR_w,ZEROLESS,TOR
        DW ABS_w,SWAP,ABS_w
        DW UMSTAR
        DW RFROM
        DW QBRANCH, mstar_pos
        DW DNEGATE
mstar_pos:
        DW EXIT

; =====================
; ABS  ( n -- |n| )
; =====================
h_ABS:
        DW h_MSTAR
        DB 0
        DB 3,'A','B','S'
ABS_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW DUP,ZEROLESS
        DW QBRANCH, abs_done
        DW NEGATE
abs_done:
        DW EXIT

; =====================
; MAX MIN
; =====================
h_MAX:
        DW h_ABS
        DB 0
        DB 3,'M','A','X'
MAX:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TWODUP,LESS
        DW QBRANCH, max_a
        DW SWAP
max_a:
        DW DROP,EXIT

h_MIN:
        DW h_MAX
        DB 0
        DB 3,'M','I','N'
MIN:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TWODUP,GREATER
        DW QBRANCH, min_a
        DW SWAP
min_a:
        DW DROP,EXIT

; =====================
; /  MOD  /MOD  */  */MOD
; =====================
h_STAR:
        DW h_MIN
        DB 0
        DB 1,'*'
STAR:
        ; ( n1 n2 -- n1*n2 )  16x16 -> 16 bit signed multiply
        ; On entry: BC = n2 (TOS), top of PSP = n1
        ; Uses scratch: UM_U1 = |n1|, UM_RLO = accumulator
        ; SK_CHR = sign byte (bit7 set = negate result)
        MOV H,D
        MOV L,E
        SHLD UD_DLO             ; save IP (DE) to scratch
        POP H                   ; HL = n1
        ; sign = n1_hi XOR n2_hi (bit 7 tells us if signs differ)
        MOV A,H
        XRA B
        STA SK_CHR              ; save sign flag
        ; compute |n1|
        MOV A,H
        ORA A
        JP  star_n1pos
        MOV A,L
        CMA
        MOV L,A
        MOV A,H
        CMA
        MOV H,A
        INX H
star_n1pos:
        SHLD UM_U1              ; UM_U1 = |n1|
        ; compute |n2| in BC
        MOV A,B
        ORA A
        JP  star_n2pos
        MOV A,C
        CMA
        MOV C,A
        MOV A,B
        CMA
        MOV B,A
        INX B
star_n2pos:
        ; accumulator = 0
        LXI H,0
        SHLD UM_RLO
        ; if n2==0, result is 0
        MOV A,B
        ORA C
        JZ  star_done
        ; loop: UM_RLO += UM_U1, BC times
star_mulloop:
        LHLD UM_RLO             ; HL = running total
        XCHG                    ; DE = running total
        LHLD UM_U1              ; HL = |n1|
        DAD D                   ; HL = total + |n1|
        SHLD UM_RLO
        DCX B
        MOV A,B
        ORA C
        JNZ star_mulloop
star_done:
        LHLD UM_RLO             ; HL = |result|
        ; apply sign: if SK_CHR bit7 set, negate
        LDA SK_CHR
        ORA A
        JP  star_positive
        MOV A,L
        CMA
        MOV L,A
        MOV A,H
        CMA
        MOV H,A
        INX H
star_positive:
        MOV B,H
        MOV C,L                 ; BC = result (new TOS)
        LHLD UD_DLO
        MOV D,H
        MOV E,L                 ; restore IP
        JMP donext

h_SLASH:
        DW h_STAR
        DB 0
        DB 1,'/'
SLASH:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW SLASH_MOD,SWAP,DROP,EXIT

h_MOD:
        DW h_SLASH
        DB 0
        DB 3,'M','O','D'
MOD:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW SLASH_MOD,DROP,EXIT

h_SLASH_MOD:
        DW h_MOD
        DB 0
        DB 4,'/',4Dh,'O','D'
SLASH_MOD:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( n1 n2 -- rem quot )  symmetric division
        DW OVER,ZEROLESS,TOR            ; remainder takes sign of n1 (popped 2nd)
        DW TWODUP,XOR_w,ZEROLESS,TOR    ; quotient negative if signs differ (popped 1st)
        DW ABS_w,SWAP,ABS_w,SWAP
        ; stack now: ( |n1| |n2| )  need ( |n1| 0 |n2| ) for UMMOD
        DW TOR,lit,0,RFROM  ; ( |n1| 0 |n2| )
        DW UMMOD
        DW RFROM,QBRANCH, sm_pos1
        DW NEGATE
sm_pos1:
        DW RFROM,QBRANCH, sm_pos2
        DW SWAP,NEGATE,SWAP
sm_pos2:
        DW EXIT

h_STARSLASH:
        DW h_SLASH_MOD
        DB 0
        DB 2,'*','/'
STARSLASH:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW STARSLASH_MOD,SWAP,DROP,EXIT

h_STARSLASH_MOD:
        DW h_STARSLASH
        DB 0
        DB 5,'*','/','M','O','D'
STARSLASH_MOD:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW TOR,MSTAR,RFROM,SM_REM,EXIT

; =====================
; FORTH vocab  DEFINITIONS  VOCABULARY
; =====================
h_FORTH:
        DW h_STARSLASH_MOD
        DB 0
        DB 5,'F','O','R','T','H'
FORTH_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; Sets CONTEXT to point to FORTH word list (which starts at h_STARSLASH_MOD)
        ; FORTH word list pointer is the latest word's NFA
        DW lit,LATEST_NFA,CONTEXT,STORE,EXIT

h_DEFINITIONS:
        DW h_FORTH
        DB 0
        DB 11,'D','E','F','I','N','I','T','I','O','N','S'
DEFINITIONS:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW CONTEXT,FETCH,CURRENT,STORE,EXIT

; =====================
; UINIT data  (initial user area values)
; =====================
UINIT:
        DW TIBAREA      ; TIB address
        DW 10           ; BASE
        DW 0            ; ATBL
        DW LATEST_NFA   ; CONTEXT (Forth vocab)
        DW LATEST_NFA   ; CURRENT
        DW 0            ; STATE
        DW 0            ; SPAN
        DW 0            ; TOIN
        DW 0            ; NTIB
        DW 0            ; DOTPAREN (unused)
        DW 10           ; BASE (again, for RADIX)
        DW COLDSTART    ; DP (dictionary pointer start)
        DW 0            ; SCR
        DW 0            ; BLK
        DW 0            ; HLD
        DW 0            ; HANDLER
UINIT_LATEST:
        DW LATEST_NFA   ; LAST

UINIT_SIZE equ UINIT_LATEST-UINIT+2

; =====================
; VAR_DP: the system dictionary pointer
; (In this implementation we use a fixed cell)
; =====================
VAR_DP: DW COLDSTART

; =====================
; DUMP  ( addr u -- )  hex+ASCII memory dump, 16 bytes/line
; =====================
h_DUMP:
        DW h_DEFINITIONS
        DB 0
        DB 4,'D','U','M','P'
DUMP:
        ; BC=u (count), [SP]=addr
        ; Uses DUMP_ADDR (dedicated scratch) for current address,
        ; DUMP_CNT for remaining count. CM_DST for line start (ASCII pass).
        ; DE=IP saved to UD_DLO.
        ; Using dedicated DUMP_ADDR/DUMP_CNT avoids clobbering by FIND/WORD/NUMBER?
        MOV H,D
        MOV L,E
        SHLD UD_DLO             ; save IP
        MOV H,B
        MOV L,C
        SHLD DUMP_CNT           ; DUMP_CNT = remaining bytes
        POP H                   ; HL = addr
        SHLD DUMP_ADDR          ; DUMP_ADDR = current addr
        POP B                   ; restore TOS from below addr

dump_line:
        ; Check remaining > 0
        LHLD DUMP_CNT
        MOV A,H
        ORA L
        JZ  dump_done

        ; Print address (4 hex digits) from DUMP_ADDR
        LHLD DUMP_ADDR
        SHLD CM_DST             ; CM_DST = line start (for ASCII pass)
        MOV A,H
        CALL dump_hex_byte
        MOV A,L
        CALL dump_hex_byte
        MVI A,' '
        CALL serial_tx

        ; Print up to 16 hex bytes
        MVI B,0                 ; B = bytes printed this line
dump_hex_loop:
        MOV A,B
        CPI 16
        JZ  dump_hex_done
        LHLD DUMP_CNT
        MOV A,H
        ORA L
        JZ  dump_hex_pad        ; ran out — pad with spaces
        LHLD DUMP_ADDR
        MOV A,M
        INX H
        SHLD DUMP_ADDR
        PUSH B
        CALL dump_hex_byte
        MVI A,' '
        CALL serial_tx
        POP B
        ; decrement DUMP_CNT
        PUSH B
        LHLD DUMP_CNT
        DCX H
        SHLD DUMP_CNT
        POP B
        INR B
        JMP dump_hex_loop
dump_hex_pad:
        ; pad remaining hex slots with '   ' (3 spaces)
        MVI A,' '
        CALL serial_tx
        CALL serial_tx
        CALL serial_tx
        INR B
        JMP dump_hex_loop       ; B<16 still, DUMP_CNT=0 so keeps padding
dump_hex_done:
        ; Print 2-space separator
        MVI A,' '
        CALL serial_tx
        CALL serial_tx

        ; Print ASCII for the line (CM_DST=line start, B=count printed)
        LHLD CM_DST             ; HL = line start
        MVI C,0
dump_ascii_loop:
        MOV A,C
        CMP B
        JZ  dump_ascii_done
        MOV A,M
        INX H
        ; printable? 20h..7Eh
        CPI 20h
        JC  dump_ascii_dot
        CPI 7Fh
        JNC dump_ascii_dot
        JMP dump_ascii_print
dump_ascii_dot:
        MVI A,'.'
dump_ascii_print:
        PUSH H
        PUSH B
        CALL serial_tx
        POP B
        POP H
        INR C
        JMP dump_ascii_loop
dump_ascii_done:
        ; Print CR+LF
        MVI A,0Dh
        CALL serial_tx
        MVI A,0Ah
        CALL serial_tx
        JMP dump_line

dump_done:
        LHLD UD_DLO
        MOV D,H
        MOV E,L
        JMP donext

dump_hex_byte:
        ; Print A as 2 hex digits, preserves BC, HL, DE
        PUSH B
        MOV B,A
        RRC
        RRC
        RRC
        RRC
        ANI 0Fh
        CALL dump_hex_nib
        MOV A,B
        ANI 0Fh
        CALL dump_hex_nib
        POP B
        RET
dump_hex_nib:
        CPI 10
        JC  dump_hex_09
        ADI 'A'-10
        JMP dump_hex_emit
dump_hex_09:
        ADI '0'
dump_hex_emit:
        JMP serial_tx

; =====================
; '  ( -- xt )  tick: parse next word, return its CFA (xt)
; =====================
h_TICK:
        DW h_DUMP
        DB 0
        DB 1,27h        ; 27h = ASCII '
TICK_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',WORD_w,FIND
        DW ZEROEQUAL,QBRANCH,tick_found
        ; not found: print "?" and ABORT
        DW lit,'?',EMIT,ABORT
tick_found:
        ; QBRANCH already popped bool and restored xt as TOS via POP B
        DW EXIT

; =====================
; [']  ( -- )  compile-time tick  IMMEDIATE
; Parse next word, find its xt, compile LIT <xt> into current definition
; =====================
h_BRACKETTICK:
        DW h_TICK
        DB 80h
        DB 3,'[',27h,']'    ; [']
BRACKETTICK_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',WORD_w,FIND
        DW ZEROEQUAL,QBRANCH,btick_found
        ; not found: print "?" and ABORT
        DW lit,'?',EMIT,ABORT
btick_found:
        ; xt is TOS (QBRANCH already popped the bool flag and did POP B)
        DW LITERAL_w,EXIT

; =====================
; CATCH  ( xt -- 0 | n )  execute xt; return 0 if ok, n if THROW n called
; =====================
h_CATCH:
        DW h_BRACKETTICK
        DB 0
        DB 5,'C','A','T','C','H'
CATCH_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,SRCID,FETCH,TOR,TIB,FETCH,TOR,NTIB,FETCH,TOR,TOIN,FETCH,TOR
        DW SPFETCH,TOR          ; save PSP on rstack
        DW HANDLER,FETCH,TOR    ; save old HANDLER on rstack
        DW RPFETCH,HANDLER,STORE ; HANDLER = current RSP (our frame)
        DW EXECUTE              ; run xt (xt consumed)
        DW RFROM,HANDLER,STORE  ; normal return: restore old HANDLER
        DW RFROM,DROP           ; discard saved PSP
        DW RFROM,DROP,RFROM,DROP,RFROM,DROP,RFROM,DROP
        DW lit,0,EXIT           ; return 0 (no error)

; =====================
; THROW  ( n -- )  signal exception n; if n=0, no-op
; =====================
h_THROW:
        DW h_CATCH
        DB 0
        DB 5,'T','H','R','O','W'
THROW_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW DUP,ZEROEQUAL,QBRANCH,throw_nonzero
        DW DROP,EXIT            ; n=0, no-op
throw_nonzero:
        DW HANDLER,FETCH,QBRANCH,throw_top
        DW HANDLER,FETCH,RPSTORE  ; restore RSP to CATCH's frame
        DW RFROM,HANDLER,STORE    ; pop and restore old HANDLER
        DW RFROM,SWAP,TOR         ; pop saved PSP, move n above it
        DW SPSTORE,DROP           ; restore PSP, drop stale TOS
        DW RFROM                  ; retrieve n (the throw value)
        DW RFROM,TOIN,STORE,RFROM,NTIB,STORE,RFROM,TIB,STORE,RFROM,lit,SRCID,STORE
        DW EXIT
throw_top:
        DW DUP,lit,-2,EQUAL,QBRANCH,throw_tn
        DW lit,ABQ_A,FETCH,lit,ABQ_U,FETCH,TYPE,CR
throw_tn:
        DW DROP,ABORT

; =====================
; VALUE  ( n "name" -- )  create a named value
; The created word behaves like CONSTANT but TO can update it
; =====================
h_VALUE:
        DW h_THROW
        DB 0
        DB 5,'V','A','L','U','E'
VALUE_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW CREATE
        DW HERE,lit,5,MINUS
        DW lit,docon,SWAP
        DW STORECF
        DW COMMA,EXIT

; =====================
; TO  ( n "name" -- )  store n into named VALUE
; Interpret: ' >BODY !
; Compile: compile (lit addr !)  -- not using STATE check for simplicity
; =====================
h_TO:
        DW h_VALUE
        DB 80h          ; immediate
        DB 2,'T','O'
TO_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW lit,' ',WORD_w,FIND
        DW ZEROEQUAL,QBRANCH,to_found
        DW lit,'?',EMIT,ABORT
to_found:
        ; QBRANCH already popped flag and did POP B → xt is now TOS
        DW DUP,ONEPLUS,FETCH,lit,do2con,EQUAL,QBRANCH,to_single
        DW TOBODY,STATE,FETCH,ZEROEQUAL,QBRANCH,to_c2
        DW TWOSTORE,EXIT
to_c2:
        DW LITERAL_w,lit,TWOSTORE,COMMA,EXIT
to_single:
        DW TOBODY       ; get data address (xt+3)
        DW STATE,FETCH,ZEROEQUAL,QBRANCH,to_compiling
        ; interpret mode: store value
        DW STORE,EXIT
to_compiling:
        ; compile mode: compile  LIT addr  STORE
        DW LITERAL_w    ; compile: lit <addr>
        DW lit,STORE,COMMA,EXIT

; =====================
; WITHIN  ( u ul uh -- flag )  true if ul <= u < uh
; Standard: OVER - >R - R> U<
; =====================
h_WITHIN:
        DW h_TO
        DB 0
        DB 6,'W','I','T','H','I','N'
WITHIN_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        DW OVER,MINUS,TOR,MINUS,RFROM,ULESS,EXIT

; =====================
; MOVE  ( src dst u -- )  copy u bytes, direction-smart
; =====================
h_MOVE:
        DW h_WITHIN
        DB 0
        DB 4,'M','O','V','E'
MOVE_w:
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; ( src dst u -- )  copy u bytes, direction-smart
        ; ROT ROT: ( src dst u ) -> ( u src dst )  TOS=dst, 2nd=src
        ; TWODUP ULESS: ( u src dst ) -> ( u src dst flag )  flag = src U< dst
        ; If src < dst (overlapping forward region), use CMOVE> (backward copy)
        ; else CMOVE (forward copy).  Both consume ( src dst u ) so ROT restores order.
        DW ROT,ROT             ; ( u src dst )
        DW TWODUP,ULESS        ; ( u src dst flag )  flag=1 if src<dst
        DW QBRANCH,move_fwd    ; flag=0 (src>=dst): forward copy safe
        DW ROT,CMOVEGT,EXIT    ; src<dst: backward copy ( src dst u )
move_fwd:
        DW ROT,CMOVE,EXIT      ; src>=dst: forward copy ( src dst u )

; =====================
; HDUMP  ( -- )  dump LAST word's header (15 bytes from LFA)
; Useful for debugging DOES> / pardoes header patching
; =====================
; =====================
; PAD  ( -- addr )  scratch buffer above user area
; Fixed at 42C0h (between UAREA and COLDSTART), 64 bytes available
; =====================
h_PAD:
        DW h_MOVE
        DB 0
        DB 3,'P','A','D'
PAD_w:
        CALL docolon
        DW 0
        DW lit,52C0h,EXIT

; =====================
; BL  ( -- 32 )  space character constant
; =====================
h_BL:
        DW h_PAD
        DB 0
        DB 2,'B','L'
BL_w:
        CALL docolon
        DW 0
        DW lit,32,EXIT

; =====================
; TRUE  ( -- -1 )
; =====================
h_TRUE:
        DW h_BL
        DB 0
        DB 4,'T','R','U','E'
TRUE_w:
        CALL docolon
        DW 0
        DW lit,0FFFFh,EXIT

; =====================
; FALSE  ( -- 0 )
; =====================
h_FALSE:
        DW h_TRUE
        DB 0
        DB 5,'F','A','L','S','E'
FALSE_w:
        CALL docolon
        DW 0
        DW lit,0,EXIT

; =====================
; 0<>  ( n -- flag )  true if nonzero
; =====================
h_ZERONOTEQUAL:
        DW h_FALSE
        DB 0
        DB 3,'0','<','>'
ZERONOTEQUAL:
        CALL docolon
        DW 0
        DW ZEROEQUAL,INVERT,EXIT

; =====================
; 0>  ( n -- flag )  true if positive
; =====================
h_ZEROGREATER:
        DW h_ZERONOTEQUAL
        DB 0
        DB 2,'0','>'
ZEROGREATER:
        CALL docolon
        DW 0
        DW lit,0,GREATER,EXIT

; =====================
; COUNT  ( c-addr -- c-addr+1 u )  counted string to addr/len
; =====================
h_COUNT:
        DW h_ZEROGREATER
        DB 0
        DB 5,'C','O','U','N','T'
COUNT:
        CALL docolon
        DW 0
        DW DUP,ONEPLUS,SWAP,CFETCH,EXIT

; =====================
; COMPILE,  ( xt -- )  append xt to current definition (like COMMAXT)
; =====================
h_COMMAXTWORD:
        DW h_COUNT
        DB 0
        DB 8,'C','O','M','P','I','L','E',','
COMMAXTWORD:
        CALL docolon
        DW 0
        DW COMMAXT,EXIT

; =====================
; 2>R  ( x1 x2 -- ) ( R: -- x1 x2 )  push double to return stack
; Machine-code primitive inside colon word.
; Entry: BC=x2(TOS), [PSP]=x1(NOS), RSP top = caller retaddr.
; RSP layout after: RSP+0,1=retaddr  RSP+2,3=x2  RSP+4,5=x1 (x1 deepest)
;
; Helper: rsp_push_HL — pushes HL onto RSP (RSP -= 2, [RSP]=L lo, [RSP+1]=H hi)
; Helper: rsp_pop_HL  — pops HL from RSP (HL={H=hi,L=lo}, RSP += 2)
;
; Scratch use: UD_DHI saves retaddr word, UD_DIV saves x2 word.
; All 8080 word stores are little-endian (lo byte at lower address).
; SHLD stores L at [addr], H at [addr+1].  LHLD loads L from [addr], H from [addr+1].
; =====================
h_TWOTOR:
        DW h_COMMAXTWORD
        DB 0
        DB 3,'2','>','R'
TWOTOR_w:
        ; ( x1 x2 -- ) ( R: -- x1 x2 )  BC=x2, [PSP]=x1.  DE (IP) untouched.
        ; Same convention as >R: values go on top of the saved IP already on RSP.
        POP H                   ; HL = x1
        SHLD UD_DIV
        LHLD RSP_PTR
        DCX H
        DCX H
        DCX H
        DCX H                   ; RSP -= 4
        SHLD RSP_PTR
        MOV M,C
        INX H
        MOV M,B                 ; [RSP+0,1] = x2 (top)
        INX H
        LDA UD_DIV
        MOV M,A
        INX H
        LDA UD_DIV+1
        MOV M,A                 ; [RSP+2,3] = x1
        POP B                   ; new TOS
        JMP donext

; =====================
; 2R>  ( -- x1 x2 ) ( R: x1 x2 -- )
; RSP on entry: RSP+0,1=retaddr  RSP+2,3=x2  RSP+4,5=x1 (x1 deepest)
; Result: BC=x2(new TOS), [PSP]=x1(NOS), [PSP+2]=old-TOS
; Scratch: UD_DHI=retaddr
; =====================
h_TWORFROM:
        DW h_TWOTOR
        DB 0
        DB 3,'2','R','>'
TWORFROM_w:
        ; ( -- x1 x2 ) ( R: x1 x2 -- )
        PUSH B                  ; save old TOS
        LHLD RSP_PTR
        MOV C,M
        INX H
        MOV B,M                 ; BC = x2
        INX H
        MOV A,M
        STA UD_DIV
        INX H
        MOV A,M
        STA UD_DIV+1            ; x1
        INX H
        SHLD RSP_PTR            ; RSP += 4
        LHLD UD_DIV
        PUSH H                  ; NOS = x1
        JMP donext

; =====================
; 2R@  ( -- x1 x2 ) ( R: x1 x2 -- x1 x2 )  copy double from return stack
; RSP on entry: RSP+0,1=retaddr  RSP+2,3=x2  RSP+4,5=x1 (non-destructive peek)
; Result: BC=x2(new TOS), [PSP]=x1(NOS), [PSP+2]=old-TOS
; =====================
h_TWORFETCH:
        DW h_TWORFROM
        DB 0
        DB 3,'2','R','@'
TWORFETCH_w:
        ; ( -- x1 x2 ) ( R: x1 x2 -- x1 x2 )
        PUSH B
        LHLD RSP_PTR
        MOV C,M
        INX H
        MOV B,M                 ; BC = x2
        INX H
        MOV A,M
        STA UD_DIV
        INX H
        MOV A,M
        STA UD_DIV+1            ; x1
        LHLD UD_DIV
        PUSH H
        JMP donext

; =====================
; CASE  ( -- )  IMMEDIATE  begin CASE structure
; Compiles nothing; marks stack with sentinel 0
; =====================
h_CASE:
        DW h_TWORFETCH
        DB 80h          ; IMMEDIATE
        DB 4,'C','A','S','E'
CASE_w:
        CALL docolon
        DW 0
        DW lit,0,EXIT   ; push 0 as OF-count sentinel

; =====================
; OF  ( -- ) IMMEDIATE  begin OF clause: compile (OVER = IF DROP)
; =====================
h_OF:
        DW h_CASE
        DB 80h          ; IMMEDIATE
        DB 2,'O','F'
OF_w:
        CALL docolon
        DW 0
        DW lit,OVER,COMMAXT
        DW lit,EQUAL,COMMAXT
        DW lit,QBRANCH,COMMAXT
        DW HERE,lit,0,COMMA    ; placeholder branch dest
        DW lit,DROP,COMMAXT    ; consume matched value
        DW EXIT

; =====================
; ENDOF  ( branch-dest -- ) IMMEDIATE  end OF clause: compile BRANCH to after ENDCASE
; =====================
h_ENDOF:
        DW h_OF
        DB 80h          ; IMMEDIATE
        DB 5,'E','N','D','O','F'
ENDOF_w:
        CALL docolon
        DW 0
        ; compile forward BRANCH, then backpatch the OF's QBRANCH
        DW lit,BRANCH,COMMAXT
        DW HERE,lit,0,COMMA    ; BRANCH placeholder (to be patched by ENDCASE)
        DW SWAP                ; ( branch-dest of-dest )
        DW HERE,SWAP,STORE     ; patch OF's QBRANCH to skip to here
        DW EXIT                ; leave BRANCH dest on stack for ENDCASE

; =====================
; ENDCASE  ( branch-dest*n 0 -- ) IMMEDIATE  end CASE: patch all BRANCH destinations
; =====================
h_ENDCASE:
        DW h_ENDOF
        DB 80h          ; IMMEDIATE
        DB 7,'E','N','D','C','A','S','E'
ENDCASE_w:
        CALL docolon
        DW 0
        DW lit,DROP,COMMAXT    ; compile DROP (discard unmatched selector)
endcase_lp:
        DW DUP,ZEROEQUAL,QBRANCH,endcase_patch
        DW DROP,EXIT           ; sentinel 0: drop it, done
endcase_patch:
        DW HERE,SWAP,STORE     ; patch this BRANCH dest to HERE (consumes the addr)
        DW BRANCH,endcase_lp

; =====================
; (leave)  ( -- )  runtime: set loop index = limit so (loop) exits immediately
; Writes limit value into index slot of the topmost DO-loop frame on the rstack.
; =====================
h_XLEAVE:
        DW h_ENDCASE
        DB 0
        DB 7,'(','l','e','a','v','e',')'
xleave:
        ; Set index = limit-1 so (loop)'s index+1==limit check exits immediately.
        ; LEAVE_w is now a pure primitive, so xleave is no longer called.
        ; Kept for reference.  Cannot use DE (=IP).
        LHLD RSP_PTR        ; HL = RSP
        INX H
        INX H
        INX H
        INX H               ; HL = RSP+4 = limit lo byte
        MOV A,M             ; A = limit lo
        INX H               ; HL = RSP+5 = limit hi byte
        MOV L,M             ; L = limit hi (temp)
        ; limit-1: A=lo, L=hi
        DCR A
        JNC xleave_nb
        DCR L
xleave_nb:
        STA UD_DHI
        MOV A,L
        STA UD_DHI+1
        LHLD RSP_PTR
        INX H
        INX H               ; HL = RSP+2 = index lo byte
        LDA UD_DHI
        MOV M,A             ; [RSP+2] = (limit-1) lo
        INX H
        LDA UD_DHI+1
        MOV M,A             ; [RSP+3] = (limit-1) hi
        JMP donext

; =====================
; LEAVE  ( -- )  exit DO loop immediately
; Pure machine-code primitive: same as (leave) but directly callable by name.
; RSP layout when called: RSP+0,1=caller retaddr (none, primitive), RSP+2,3=index, RSP+4,5=limit
; As a primitive (no docolon), RSP+0,1 IS the loop index directly.
; =====================
h_LEAVE:
        DW h_XLEAVE
        DB 0
        DB 5,'L','E','A','V','E'
LEAVE_w:
        ; Mark the current loop frame; (loop)/(+loop) will terminate it when reached.
        ; Works for any increment sign (index tweaking cannot).
        LHLD RSP_PTR
        SHLD LV_FRAME
        JMP donext
LV_FRAME: DW 0

; =====================
; .(  ( "string)" -- )  print string up to closing )  IMMEDIATE
; =====================
h_DOTPAREN:
        DW h_LEAVE
        DB 80h          ; immediate
        DB 2,'.',28h    ; '.' '('  (28h = ASCII '(')
DOTPAREN_w:
        ; Like ( but prints chars until ')' instead of discarding
        ; DE=IP must be preserved throughout — never use XCHG
        ; Save IP to scratch
        MOV H,D
        MOV L,E
        SHLD dparen_ip
        ; Save TOS (BC) to PSP, freeing BC as scratch
        PUSH B
        ; Load TIB base into HL
        LHLD UAREA+U_TIB
        MOV B,H
        MOV C,L                 ; BC = TIB base
        ; scan ptr = TIB + >IN
        LHLD UAREA+U_TOIN       ; HL = >IN
        DAD B                   ; HL = TIB + >IN
        SHLD dparen_ptr
        ; limit = TIB + #TIB
        LHLD UAREA+U_NTIB       ; HL = #TIB
        DAD B                   ; HL = TIB + #TIB
        SHLD dparen_lim
        ; Restore TOS
        POP B
dparen_scan:
        ; Check ptr < lim
        PUSH B                  ; save TOS
        LHLD dparen_ptr
        MOV B,H
        MOV C,L                 ; BC = ptr
        LHLD dparen_lim         ; HL = lim
        MOV A,C
        SUB L
        MOV A,B
        SBB H                   ; CY if ptr < lim
        POP B                   ; restore TOS
        JNC dparen_done         ; ptr >= lim, done
        ; Load char at ptr
        LHLD dparen_ptr
        MOV A,M
        INX H
        SHLD dparen_ptr
        CPI ')'
        JZ dparen_done
        PUSH B                  ; save TOS
        MOV C,A
        CALL serial_tx          ; print char in C
        POP B                   ; restore TOS
        JMP dparen_scan
dparen_done:
        ; update >IN = scan_ptr - TIB_base
        PUSH B                  ; save TOS
        LHLD UAREA+U_TIB
        MOV B,H
        MOV C,L                 ; BC = TIB base
        LHLD dparen_ptr         ; HL = scan ptr
        MOV A,L
        SUB C
        MOV L,A
        MOV A,H
        SBB B
        MOV H,A                 ; HL = scan_ptr - TIB_base = new >IN
        SHLD UAREA+U_TOIN
        POP B                   ; restore TOS
        ; restore IP and dispatch
        LHLD dparen_ip
        MOV D,H
        MOV E,L
        JMP donext

dparen_ip:  DW 0
dparen_ptr: DW 0
dparen_lim: DW 0

; =====================
; SOURCE-ID  ( -- 0 )  ANS: 0 = keyboard/TIB (no file I/O)
; =====================
h_SOURCEID:
        DW h_DOTPAREN
        DB 0
        DB 9,'S','O','U','R','C','E','-','I','D'
SOURCEID:
        CALL docolon
        DW 0
        DW lit,SRCID,FETCH,EXIT
SRCID:  DW 0                    ; 0 = terminal, -1 = EVALUATE string

; =====================
; REFILL  ( -- flag )  re-fill TIB from input; always true here
; =====================
h_REFILL:
        DW h_SOURCEID
        DB 0
        DB 6,'R','E','F','I','L','L'
REFILL:
        CALL docolon
        DW 0
        ; EVALUATE strings cannot be refilled
        DW lit,SRCID,FETCH,QBRANCH,rf_term
        DW lit,0,EXIT
rf_term:
        ; Accept a new line into TIB; set #TIB and >IN=0
        DW TIB,FETCH,lit,80,ACCEPT,NTIB,STORE
        DW lit,0,TOIN,STORE
        DW TRUE_w,EXIT

; =====================
; SAVE-INPUT  ( -- xn..x1 n )  save input state  (TIB-only: n=2)
; =====================
h_SAVE_INPUT:
        DW h_REFILL
        DB 0
        DB 10,'S','A','V','E','-','I','N','P','U','T'
SAVE_INPUT:
        CALL docolon
        DW 0
        ; Push #TIB and >IN, then count=2
        DW NTIB,FETCH,TOIN,FETCH,lit,2,EXIT

; =====================
; RESTORE-INPUT  ( xn..x1 n -- flag )  restore input state
; =====================
h_RESTORE_INPUT:
        DW h_SAVE_INPUT
        DB 0
        DB 13,'R','E','S','T','O','R','E','-','I','N','P','U','T'
RESTORE_INPUT:
        CALL docolon
        DW 0
        ; ( >IN-val #TIB-val 2 ) -- restore; flag = FALSE (0) means success (ANS)
        DW DROP                     ; drop count (we only handle n=2)
        DW TOIN,STORE               ; restore >IN
        DW NTIB,STORE               ; restore #TIB
        DW lit,0,EXIT

; =====================
; COMPARE  ( c-addr1 u1 c-addr2 u2 -- n )
; n=0 if equal, n<0 if s1<s2, n>0 if s1>s2 (by length then lex)
; =====================
h_COMPARE:
        DW h_RESTORE_INPUT
        DB 0
        DB 7,'C','O','M','P','A','R','E'
COMPARE:
        ; BC=u2, [SP]=c-addr2, [SP+2]=u1, [SP+4]=c-addr1, DE=IP
        ; Save IP
        MOV H,D
        MOV L,E
        SHLD cmp_ip
        ; Pop all four args: TOS=u2, then c-addr2, u1, c-addr1
        MOV H,B
        MOV L,C             ; HL = u2
        SHLD cmp_u2
        POP H               ; HL = c-addr2
        SHLD cmp_s2
        POP H               ; HL = u1
        SHLD cmp_u1
        POP H               ; HL = c-addr1
        SHLD cmp_s1
        ; Compare min(u1,u2) bytes
        LHLD cmp_u1         ; HL = u1
        XCHG
        LHLD cmp_u2         ; HL = u2
        ; min_len = min(u1,u2): subtract, if borrow use u1, else use u2
        MOV A,L
        SUB E
        MOV A,H
        SBB D
        JC cmp_use_u1       ; u2 < u1, so min=u2 (already in HL)
        XCHG                ; HL = u1
cmp_use_u1:
        SHLD cmp_min        ; cmp_min = min(u1,u2)
        ; Load s1 and s2 pointers
        LHLD cmp_s1
        XCHG                ; DE = s1
        LHLD cmp_s2         ; HL = s2
cmp_loop:
        LHLD cmp_min
        MOV A,L
        ORA H
        JZ cmp_lens         ; exhausted min chars — compare lengths
        ; decrement min
        DCX H
        SHLD cmp_min
        ; reload current pointers and compare one byte
        LHLD cmp_s1
        XCHG                ; DE = s1_ptr
        LHLD cmp_s2         ; HL = s2_ptr
        LDAX D              ; A = s1[i]
        CMP M               ; A - s2[i]; CY if s1[i]<s2[i]
        JC cmp_lt
        JNZ cmp_gt
        ; equal: advance both pointers
        INX D               ; DE = s1+1
        XCHG                ; HL = s1+1, DE = old s2
        SHLD cmp_s1         ; save new s1
        INX D               ; DE = s2+1
        XCHG                ; HL = s2+1, DE = new s1
        SHLD cmp_s2         ; save new s2
        JMP cmp_loop
cmp_lt:
        LXI B,0FFFFh        ; -1
        JMP cmp_done
cmp_gt:
        LXI B,1
        JMP cmp_done
cmp_lens:
        ; equal prefix: compare lengths (u1 vs u2)
        ; if u1 < u2: s1 shorter → s1 < s2 → return -1
        ; if u1 > u2: s1 longer  → s1 > s2 → return +1
        ; if u1 = u2: equal → return 0
        LHLD cmp_u1
        XCHG                ; DE = u1
        LHLD cmp_u2         ; HL = u2
        ; Compare u1 and u2: compute u1-u2 (not u2-u1)
        MOV A,E
        SUB L               ; A = u1.lo - u2.lo
        MOV A,D
        SBB H               ; A = u1.hi - u2.hi - borrow; CY if u1 < u2
        JC cmp_lt2          ; u1 < u2 → s1 shorter → return -1
        ; check if zero: u1 == u2 means A=0 and no borrow from low byte
        ; re-check by seeing if lo-byte was also 0
        MOV A,E
        SUB L
        ORA D               ; combine hi difference (after sub, D still=u1.hi but H=u2.hi)
        ; Actually just compare: if no carry and u1!=u2 → u1>u2
        LHLD cmp_u1
        XCHG
        LHLD cmp_u2
        ; Are they equal? If DE==HL then equal
        MOV A,L
        CMP E
        JNZ cmp_len_ne
        MOV A,H
        CMP D
        JNZ cmp_len_ne
        LXI B,0
        JMP cmp_done
cmp_len_ne:
        ; u1 != u2; determine which is bigger
        ; u1 > u2 → JNC after u1-u2 subtraction → return 1
        MOV A,E
        SUB L
        MOV A,D
        SBB H               ; CY if u1 < u2
        JC cmp_lt2          ; u1 < u2 → return -1
cmp_gt2:
        LXI B,1
        JMP cmp_done
cmp_lt2:
        LXI B,0FFFFh
cmp_done:
        LHLD cmp_ip
        XCHG
        JMP donext

cmp_ip:  DW 0
cmp_u1:  DW 0
cmp_u2:  DW 0
cmp_s1:  DW 0
cmp_s2:  DW 0
cmp_min: DW 0

; =====================
; ENVIRONMENT?  ( c-addr u -- false | i*x true )
; =====================
h_ENVIRONMENTQ:
        DW h_COMPARE
        DB 0
        DB 12,'E','N','V','I','R','O','N','M','E','N','T','?'
ENVIRONMENTQ:
        CALL docolon
        DW 0
        ; ( c-addr u ) -- check known strings, return value+true or false
        ; For each: TWODUP puts (c-addr u c-addr u) on stack,
        ; then lit,table_str,lit,len gives (c-addr u c-addr u tstr tlen),
        ; COMPARE consumes top 4: (c-addr u c-addr u tstr tlen) -> (c-addr u n)
        ; ZEROEQUAL: n=0 -> true match; DROP DROP removes (c-addr u) on success.
        DW DUP,lit,15,EQUAL,QBRANCH,envq_not_cs
        DW TWODUP,lit,envq_cs_str,lit,15,COMPARE,ZEROEQUAL,QBRANCH,envq_false2
        DW TWODROP,lit,255,TRUE_w,EXIT
envq_not_cs:
        DW DUP,lit,8,EQUAL,QBRANCH,envq_not_mc
        DW TWODUP,lit,envq_mc_str,lit,8,COMPARE,ZEROEQUAL,QBRANCH,envq_false2
        DW TWODROP,lit,255,TRUE_w,EXIT
envq_not_mc:
        DW DUP,lit,5,EQUAL,QBRANCH,envq_not_mn
        DW TWODUP,lit,envq_mn_str,lit,5,COMPARE,ZEROEQUAL,QBRANCH,envq_not_mn
        DW TWODROP,lit,07FFFh,TRUE_w,EXIT
envq_not_mn:
        DW DUP,lit,5,EQUAL,QBRANCH,envq_not_mu
        DW TWODUP,lit,envq_mu_str,lit,5,COMPARE,ZEROEQUAL,QBRANCH,envq_not_mu
        DW TWODROP,lit,0FFFFh,TRUE_w,EXIT
envq_not_mu:
        DW DUP,lit,17,EQUAL,QBRANCH,envq_not_aub
        DW TWODUP,lit,envq_aub_str,lit,17,COMPARE,ZEROEQUAL,QBRANCH,envq_not_aub
        DW TWODROP,lit,8,TRUE_w,EXIT
envq_not_aub:
        DW DUP,lit,7,EQUAL,QBRANCH,envq_false2
        DW TWODUP,lit,envq_fl_str,lit,7,COMPARE,ZEROEQUAL,QBRANCH,envq_not_fl
        DW TWODROP,FALSE_w,TRUE_w,EXIT     ; FLOORED = false (symmetric div)
envq_not_fl:
        DW TWODUP,lit,envq_lc_str,lit,7,COMPARE,ZEROEQUAL,QBRANCH,envq_false2
        DW TWODROP,lit,32,TRUE_w,EXIT      ; #LOCALS
envq_false2:
        DW TWODROP,FALSE_w,EXIT

envq_cs_str:  DB '/COUNTED-STRING'
envq_mc_str:  DB 'MAX-CHAR'
envq_mn_str:  DB 'MAX-N'
envq_mu_str:  DB 'MAX-U'
envq_aub_str: DB 'ADDRESS-UNIT-BITS'    ; 17 chars
envq_fl_str:  DB 'FLOORED'
envq_lc_str:  DB '#LOCALS'

; =====================
; SM/REM  ( d1 n1 -- n2 n3 )  symmetric signed division
; d1 / n1 = n3 remainder n2 (symmetric: remainder has sign of dividend)
; =====================
h_SM_REM:
        DW h_ENVIRONMENTQ
        DB 0
        DB 6,'S','M','/','R','E','M'
SM_REM:
        CALL docolon
        DW 0
        ; ( d-lo d-hi n -- rem quot )  symmetric signed division
        ; Use: sign = d-hi XOR n (for quotient sign), save signs, make positive,
        ; do UM/MOD, fix signs.
        ; Simpler: FM/MOD gives floored; SM/REM = FM/MOD adjusted if remainder != 0
        ; and signs differ.
        ; Stack: ( dl dh n )
        DW OVER,OVER                        ; ( dl dh n dh n )
        DW XOR_w                            ; ( dl dh n dh^n ) sign of quotient
        DW lit,SM_REM_SIGN,STORE            ; save quot sign
        ; save remainder sign = sign of dh
        DW OVER                             ; ( dl dh n dh )
        DW lit,SM_REM_DSIGN,STORE           ; save dh sign
        ; Make n positive
        DW DUP,ZEROLESS,QBRANCH,smrem_npos
        DW NEGATE
smrem_npos:
        ; Make d positive: if dh < 0, negate d (DNEGATE)
        DW lit,SM_REM_DSIGN,FETCH,ZEROLESS
        DW QBRANCH,smrem_dpos
        DW ROT,ROT,DNEGATE,ROT
smrem_dpos:
        ; ( dl dh n ) all positive — do UM/MOD
        DW UMMOD                            ; ( rem quot )
        ; Fix quotient sign: if SM_REM_SIGN < 0, negate quot
        DW lit,SM_REM_SIGN,FETCH,ZEROLESS
        DW QBRANCH,smrem_qok
        DW NEGATE
smrem_qok:
        ; Fix remainder sign: if SM_REM_DSIGN < 0, negate rem
        DW SWAP                             ; ( quot rem )
        DW lit,SM_REM_DSIGN,FETCH,ZEROLESS
        DW QBRANCH,smrem_rok
        DW NEGATE
smrem_rok:
        DW SWAP,EXIT                        ; ( rem quot )

SM_REM_SIGN:  DW 0
SM_REM_DSIGN: DW 0

; =====================
; ?DO  ( limit index -- )  IMMEDIATE — like DO but skips if limit=index
; =====================
h_QDO:
        DW h_SM_REM
        DB 80h          ; immediate
        DB 3,'?','D','O'
QDO_w:
        CALL docolon
        DW 0
        ; Compile mode: emit (xqdo) + a 2-byte forward-branch placeholder.
        ; Push ( fwd-slot-addr body-start ) for LOOP to use.
        ; LOOP protocol: ( orig dest ) where orig!=0 → patch [orig] with HERE after LOOP.
        DW STATE,FETCH,QBRANCH,qdo_interp
        DW lit,XQDOx,COMMA      ; compile XQDOx into thread
        DW HERE                  ; ( fwd-slot-addr ) = slot we're about to reserve
        DW lit,0,COMMA           ; compile DW 0 placeholder; HERE advances past it
        DW HERE                  ; ( fwd-slot-addr body-start ) = first word of loop body
        DW EXIT
qdo_interp:
        ; Interpret mode: just run (xqdo) directly
        DW lit,XQDOx,EXECUTE
        DW EXIT

; =====================
; (xqdo)  ( limit index -- )  runtime for ?DO
; If limit=index skip the loop (jump to forward-branch target at [IP]).
; Otherwise set up DO-loop frame and advance IP past the skip slot.
; =====================
h_XQDOx:
        DW h_QDO
        DB 0
        DB 6,40h,'x','q','d','o',40h   ; '(xqdo)'
XQDOx:
        ; BC=index (TOS), PSP-top=limit, DE=IP
        ; Use HL=SP trick to peek at limit without popping
        LXI H,0
        DAD SP              ; HL = SP → [HL]=limit_lo, [HL+1]=limit_hi
        MOV A,M
        CMP C               ; limit_lo == index_lo?
        JNZ xqdo_run
        INX H
        MOV A,M
        CMP B               ; limit_hi == index_hi?
        JNZ xqdo_run
        ; limit == index: skip loop
        POP B               ; discard limit from PSP (BC now = limit, don't care)
        ; jump to skip-addr stored at [IP]
        MOV H,D
        MOV L,E             ; HL = IP
        MOV A,M
        INX H
        MOV H,M
        MOV L,A             ; HL = skip-addr (little-endian read)
        XCHG                ; DE = skip-addr = new IP
        POP B               ; BC = new TOS (was under limit)
        JMP donext
xqdo_run:
        ; limit != index: set up frame like (do), skip over the 2-byte slot
        INX D
        INX D               ; advance IP past the skip-addr slot
        ; Save index (BC) and limit (PSP-top) to scratch
        MOV H,B
        MOV L,C
        SHLD UD_DHI         ; index → UD_DHI
        POP H               ; HL = limit
        SHLD UD_DLO         ; limit → UD_DLO
        POP B               ; BC = new TOS (was under limit)
        ; Allocate 4 bytes on RSP and write frame
        LHLD RSP_PTR
        DCX H
        DCX H
        DCX H
        DCX H
        SHLD RSP_PTR        ; RSP -= 4
        ; Write [RSP+0,1]=index [RSP+2,3]=limit
        LDA UD_DHI
        MOV M,A
        INX H
        LDA UD_DHI+1
        MOV M,A
        INX H
        LDA UD_DLO
        MOV M,A
        INX H
        LDA UD_DLO+1
        MOV M,A
        JMP donext

; =====================
; :NONAME  ( -- xt )  begin anonymous colon definition
; =====================
h_NONAME:
        DW h_XQDOx
        DB 0
        DB 7,':','N','O','N','A','M','E'
NONAME_w:
        ; Machine-code primitive.
        ; Push old TOS, set new TOS = HERE (the xt), emit CALL docolon + 0 slot,
        ; enter compile state.
        PUSH B              ; save old TOS to PSP
        LHLD VAR_DP         ; HL = HERE = xt of new word
        SHLD CURDEF         ; remember xt for RECURSE
        MOV B,H
        MOV C,L             ; BC = xt (new TOS)
        ; Emit CALL docolon (3 bytes: CDh lo hi)
        MVI M,0CDh
        INX H
        MVI M,LOW docolon
        INX H
        MVI M,HIGH docolon
        INX H
        ; Emit reserved 2-byte slot (DW 0)
        MVI M,0
        INX H
        MVI M,0
        INX H
        SHLD VAR_DP         ; update HERE
        ; Enter compile state: STATE = -1
        LXI H,UAREA+U_STATE
        MVI M,0FFh
        INX H
        MVI M,0FFh
        JMP donext

; =====================
; (xmarker)  ( -- )  runtime for words created by MARKER
; Body layout: DW saved-here, DW saved-last (immediately after CALL xmarker + slot)
; IP points to saved-here on entry.  Read both cells, restore, skip over them.
; =====================
h_XMARKER:
        DW h_NONAME
        DB 0
        DB 8,40h,'x','m','a','r','k','e','r',40h  ; '(xmarker)'
XMARKER:
        PUSH B                  ; preserve TOS (BC is used as scratch below)
        ; Called as a Forth word inside a docolon thread.
        ; DE=IP → [IP+0..1]=saved-here, [IP+2..3]=saved-last
        MOV H,D
        MOV L,E             ; HL = IP
        ; Read [IP+0],[IP+1] = saved-here
        MOV A,M
        STA xmrk_here
        INX H
        MOV A,M
        STA xmrk_here+1
        INX H
        ; Read [IP+2],[IP+3] = saved-last
        MOV A,M
        STA xmrk_last
        INX H
        MOV A,M
        STA xmrk_last+1
        INX H               ; HL = IP+4 (past the data, but we don't need new IP)
        ; Restore VAR_DP (dictionary pointer)
        LHLD xmrk_here
        SHLD VAR_DP
        ; Restore LAST in user area: mem[UP+U_LAST] = xmrk_last
        ; Compute UP+U_LAST → store in xmrk_last_addr
        LHLD UP_PTR         ; HL = UP base address
        LXI D,U_LAST        ; DE = offset (U_LAST=32=0x20, fits in LXI)
        DAD D               ; HL = UP + U_LAST (the user area cell address)
        ; HL = addr to store into. Store xmrk_last value there byte-by-byte.
        MOV B,H
        MOV C,L             ; BC = target address (save it; BC=TOS was TOS but
                            ;   PUSH B already saved it at the entry PUSH above?
                            ;   Actually we need a different approach.)
        ; Use A and B to store 2 bytes at HL:
        PUSH H              ; save target addr on PSP
        LHLD xmrk_last      ; HL = value to store (lo=L, hi=H)
        MOV A,L
        MOV B,H             ; B = hi byte, A = lo byte
        POP H               ; HL = target address
        MOV M,A             ; [target] = lo byte
        INX H
        MOV M,B             ; [target+1] = hi byte
        POP B                   ; restore TOS
        ; Return from the docolon frame (like EXIT): pop IP from RSP
        LHLD RSP_PTR        ; HL = RSP (points to lo byte of top)
        MOV E,M             ; E = saved IP lo
        INX H
        MOV D,M             ; D = saved IP hi  → DE = restored IP
        INX H
        SHLD RSP_PTR        ; commit popped RSP
        JMP donext          ; dispatch with restored IP

xmrk_here: DW 0
xmrk_last: DW 0

; =====================
; MARKER  ( "name" -- )  create a word that restores dict state when executed
; =====================
h_MARKER:
        DW h_XMARKER
        DB 0
        DB 6,'M','A','R','K','E','R'
MARKER_w:
        CALL docolon
        DW 0
        ; Save HERE and LAST before CREATE changes them
        DW HERE,lit,MARKER_HERE,STORE
        DW LAST_WORD,FETCH,lit,MARKER_LAST,STORE
        ; CREATE the named word as a colon definition running XMARKER
        ; CREATE emits CALL dovar + DW 0; we patch CFA to docolon
        DW CREATE
        ; Patch CFA to docolon: CFA = HERE - 5
        DW HERE,lit,5,MINUS         ; ( cfa )
        DW lit,docolon,SWAP,STORECF ; [cfa] = CALL docolon
        ; Now HERE is still CFA+5; compile: DW XMARKER, DW saved-here, DW saved-last
        DW lit,XMARKER,COMMA        ; thread word 1: XMARKER runtime
        DW lit,MARKER_HERE,FETCH,COMMA   ; inline saved HERE value
        DW lit,MARKER_LAST,FETCH,COMMA   ; inline saved LAST value
        DW EXIT

MARKER_HERE: DW 0
MARKER_LAST: DW 0

; =====================
; C"  ( -- c-addr )  counted string literal  IMMEDIATE
; At compile time: parses to closing ", compiles cq_do + counted string inline.
; At runtime (cq_do): advances IP past the string, pushes c-addr of count byte.
; In interpret mode: copies string into PAD as counted string, pushes addr.
; =====================
h_CQUOTE:
        DW h_MARKER
        DB 80h                  ; IMMEDIATE
        DB 2,'C',22h
CQUOTE:
        ; Entry: BC=TOS, DE=IP
        ; Check STATE
        MOV H,D
        MOV L,E
        SHLD cq_save_ip
        LHLD UP_PTR
        LXI D,U_STATE
        DAD D
        MOV A,M
        INX H
        ORA M
        JZ cq_interp

        ; --- Compile mode: scan to ", compile cq_do + counted string ---
        LHLD UP_PTR
        LXI D,U_TOIN
        DAD D
        MOV E,M
        INX H
        MOV D,M                 ; DE = >IN value
        LHLD UAREA+U_TIB        ; TIB base (variable, so EVALUATE can redirect input)
        DAD D                   ; HL = start of string in TIB
        SHLD cq_src             ; save source ptr
        MVI A,0
        STA cq_cnt
cq_scan:
        MOV A,M
        CPI 22h                 ; '"'
        JZ cq_scan_end
        ORA A
        JZ cq_scan_end
        INX H
        LDA cq_cnt
        INR A
        STA cq_cnt
        JMP cq_scan
cq_scan_end:
        INX H                   ; skip closing "
        XCHG                    ; DE = ptr (IP already saved by caller)
        LHLD UAREA+U_TIB
        MOV A,E
        SUB L
        MOV E,A
        MOV A,D
        SBB H
        MOV D,A                 ; DE = new >IN = ptr - TIB
        PUSH B
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B
        MOV M,E
        INX H
        MOV M,D
        POP B
        ; Compile cq_do CFA (2 bytes)
        LHLD VAR_DP
        MVI M,low cq_do
        INX H
        MVI M,high cq_do
        INX H
        ; Compile length byte
        LDA cq_cnt
        MOV M,A
        INX H
        SHLD VAR_DP             ; update dict ptr past cq_do(2) + count(1)
        ; Compile string bytes
        PUSH B
        LHLD cq_src
        LDA cq_cnt
        MOV B,A
        ORA A
        JZ cq_no_chars
cq_char_loop:
        MOV A,M
        MOV E,A
        SHLD cq_src
        LHLD VAR_DP
        MOV M,E
        INX H
        SHLD VAR_DP
        LHLD cq_src
        INX H
        DCR B
        JNZ cq_char_loop
cq_no_chars:
        ; Pad to even address if needed
        LHLD VAR_DP
        MOV A,L
        ANI 1
        JZ cq_even
        MVI M,0                 ; pad byte
        INX H
        SHLD VAR_DP
cq_even:
        POP B
        LHLD cq_save_ip
        MOV D,H
        MOV E,L
        JMP donext

cq_interp:
        ; Interpret mode: build counted string in PAD area, push addr
        LHLD UP_PTR
        LXI D,U_TOIN
        DAD D
        MOV E,M
        INX H
        MOV D,M                 ; DE = >IN
        LHLD UAREA+U_TIB        ; TIB base (variable, so EVALUATE can redirect input)
        DAD D                   ; HL = string start
        SHLD cq_src
        MVI A,0
        STA cq_cnt
cqi_scan:
        MOV A,M
        CPI 22h
        JZ cqi_scan_end
        ORA A
        JZ cqi_scan_end
        INX H
        LDA cq_cnt
        INR A
        STA cq_cnt
        JMP cqi_scan
cqi_scan_end:
        INX H                   ; skip closing "
        XCHG                    ; DE = ptr (IP already saved by caller)
        LHLD UAREA+U_TIB
        MOV A,E
        SUB L
        MOV E,A
        MOV A,D
        SBB H
        MOV D,A                 ; DE = new >IN = ptr - TIB
        PUSH B
        LHLD UP_PTR
        LXI B,U_TOIN
        DAD B
        MOV M,E
        INX H
        MOV M,D
        POP B
        ; Write counted string to static buffer cq_buf
        LXI H,cq_buf
        LDA cq_cnt
        MOV M,A                 ; store count byte at cq_buf[0]
        INX H
        SHLD cq_buf_ptr         ; cq_buf_ptr = cq_buf+1 (data area)
        LHLD cq_src
        LDA cq_cnt
        MOV B,A
        ORA A
        JZ cqi_no_chars
cqi_copy:
        MOV A,M
        MOV E,A
        SHLD cq_src
        LHLD cq_buf_ptr
        MOV M,E
        INX H
        SHLD cq_buf_ptr
        LHLD cq_src
        INX H
        DCR B
        JNZ cqi_copy
cqi_no_chars:
        ; Push old TOS (but we have no old TOS on PSP — need to push BC first)
        PUSH B
        LXI B,cq_buf           ; BC = addr of counted string
        LHLD cq_save_ip
        XCHG
        JMP donext

; Runtime word for C": ( -- c-addr )
; IP points to: DB len, DB char... [pad?] DW next_word
cq_do:
        ; BC=TOS, DE=IP; IP points to counted string inline in thread
        PUSH B                  ; save old TOS to PSP
        MOV B,D
        MOV C,E                 ; BC = c-addr (points to count byte)
        ; Advance IP past counted string: len+1 bytes, padded to even
        MOV H,D
        MOV L,E
        MOV A,M                 ; A = count byte
        INX H                   ; past count byte
        ; add count to HL
        ADD L
        MOV L,A
        MOV A,H
        ACI 0
        MOV H,A                 ; HL = IP + 1 + count (past string data)
        ; round up to even
        MOV A,L
        ANI 1
        JZ cq_do_even
        INX H
cq_do_even:
        MOV D,H
        MOV E,L                 ; DE = new IP (past string)
        JMP donext

cq_save_ip: DW 0
cq_cnt:     DB 0
cq_src:     DW 0
cq_buf:     DB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0  ; 16-byte interpret buffer
            DB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
            DB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
            DB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
            DB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0 ; total 80 bytes (max 79-char string)
cq_buf_ptr: DW 0

h_BACKSLASH:
        DW h_CQUOTE
        DB 80h                  ; IMMEDIATE
        DB 1,5Ch
BACKSLASH:
        CALL docolon
        DW 0
        DW NTIB,FETCH,TOIN,STORE,EXIT   ; discard rest of line: >IN = #TIB

h_STOD:
        DW h_BACKSLASH
        DB 0
        DB 3,'S','>','D'
STOD:
        CALL docolon
        DW 0
        DW DUP,ZEROLESS,EXIT

h_FM_MOD:
        DW h_STOD
        DB 0
        DB 6,'F','M','/','M','O','D'
FM_MOD:
        CALL docolon
        DW 0
        DW DUP,TOR,DUP,ZEROLESS,QBRANCH,fm_a
        DW NEGATE,TOR,DNEGATE,RFROM
fm_a:
        DW TOR,DUP,ZEROLESS,QBRANCH,fm_b
        DW RFETCH,PLUS
fm_b:
        DW RFROM,UMMOD,RFROM,ZEROLESS,QBRANCH,fm_c
        DW SWAP,NEGATE,SWAP
fm_c:
        DW EXIT

h_UGREATER:
        DW h_FM_MOD
        DB 0
        DB 2,'U','>'
UGREATER:
        CALL docolon
        DW 0
        DW SWAP,ULESS,EXIT

h_ABORTQ:
        DW h_UGREATER
        DB 80h                  ; IMMEDIATE
        DB 6,'A','B','O','R','T',22h
ABORTQ:
        CALL docolon
        DW 0
        DW lit,QBRANCH,COMMA    ; compile ?BRANCH
        DW HERE,lit,0,COMMA     ; ( fwd-slot )
        DW SQUOTE               ; compile inline string
        DW lit,ABQRT,COMMA      ; compile runtime
        DW HERE,SWAP,STORE      ; patch forward branch
        DW EXIT

h_UNUSED:
        DW h_ABORTQ
        DB 0
        DB 6,'U','N','U','S','E','D'
UNUSED:
        CALL docolon
        DW 0
        DW lit,DICTLIM,HERE,MINUS,EXIT    ; dictionary may grow up to DICTLIM (stacks live above)

h_ERASE:
        DW h_UNUSED
        DB 0
        DB 5,'E','R','A','S','E'
ERASE:
        CALL docolon
        DW 0
        DW lit,0,FILL,EXIT

h_BUFFERCOLON:
        DW h_ERASE
        DB 0
        DB 7,'B','U','F','F','E','R',':'
BUFFERCOLON:
        CALL docolon
        DW 0
        DW CREATE,ALLOT,EXIT

h_BRCOMPILE:
        DW h_BUFFERCOLON
        DB 80h                  ; IMMEDIATE
        DB 9,'[','C','O','M','P','I','L','E',']'
BRCOMPILE:
        CALL docolon
        DW 0
        DW lit,' ',WORD_w,FIND,DROP,COMMA,EXIT

h_HOLDS:
        DW h_BRCOMPILE
        DB 0
        DB 5,'H','O','L','D','S'
HOLDS:
        CALL docolon
        DW 0
holds_lp:
        DW DUP,QBRANCH,holds_done
        DW ONEMINUS,TWODUP,PLUS,CFETCH,HOLD
        DW BRANCH,holds_lp
holds_done:
        DW TWODROP,EXIT

h_PARSENAME:
        DW h_HOLDS
        DB 0
        DB 10,'P','A','R','S','E','-','N','A','M','E'
PARSENAME:
        CALL docolon
        DW 0
pn_lp:
        DW SOURCE,TOIN,FETCH,SLASH_STRING     ; ( c-addr u ) remaining input
        DW DUP,ZEROEQUAL,QBRANCH,pn_chk
        DW TWODROP,lit,' ',PARSE,EXIT         ; nothing left: empty result
pn_chk:
        DW OVER,CFETCH,lit,' ',EQUAL,QBRANCH,pn_go
        DW TWODROP,lit,1,TOIN,PLUSSTORE
        DW BRANCH,pn_lp
pn_go:
        DW TWODROP,lit,' ',PARSE,EXIT

h_DEFER:
        DW h_PARSENAME
        DB 0
        DB 5,'D','E','F','E','R'
DEFER:
        CALL docolon
        DW 0
        ; word body (thread): lit <cell> @ EXECUTE EXIT <cell = xt>   (cell is at CFA+15)
        DW CREATE
        DW HERE,lit,5,MINUS,lit,docolon,SWAP,STORECF
        DW HERE,lit,10,PLUS                 ; ( cell-addr )
        DW lit,lit,COMMA,COMMA
        DW lit,FETCH,COMMA
        DW lit,EXECUTE,COMMA
        DW lit,EXIT,COMMA
        DW lit,ABORT,COMMA                  ; unset deferred word aborts
        DW EXIT

h_DEFERFETCH:
        DW h_DEFER
        DB 0
        DB 6,'D','E','F','E','R','@'
DEFERFETCH:
        CALL docolon
        DW 0
        DW lit,15,PLUS,FETCH,EXIT

h_DEFERSTORE:
        DW h_DEFERFETCH
        DB 0
        DB 6,'D','E','F','E','R','!'
DEFERSTORE:
        CALL docolon
        DW 0
        DW lit,15,PLUS,STORE,EXIT

h_IS:
        DW h_DEFERSTORE
        DB 80h                  ; IMMEDIATE
        DB 2,'I','S'
IS_w:
        CALL docolon
        DW 0
        DW TICK_w
        DW STATE,FETCH,ZEROEQUAL,QBRANCH,is_comp
        DW DEFERSTORE,EXIT
is_comp:
        DW LITERAL_w
        DW lit,DEFERSTORE,COMMA,EXIT

h_ACTIONOF:
        DW h_IS
        DB 80h                  ; IMMEDIATE
        DB 9,'A','C','T','I','O','N','-','O','F'
ACTIONOF:
        CALL docolon
        DW 0
        DW TICK_w
        DW STATE,FETCH,ZEROEQUAL,QBRANCH,ao_comp
        DW DEFERFETCH,EXIT
ao_comp:
        DW LITERAL_w
        DW lit,DEFERFETCH,COMMA,EXIT

h_SQESC:
        DW h_ACTIONOF
        DB 80h                  ; IMMEDIATE
        DB 3,'S',5Ch,22h
SQESC:
        ; S\"  ( -- c-addr u )  string with escapes.  Interpret: buffer ESCBUF.  Compile: inline like S".
        MOV H,D
        MOV L,E
        SHLD CM_SRC             ; save IP
        PUSH B                  ; save TOS
        ; --- parse and unescape into ESCBUF ---
        LHLD UAREA+U_NTIB
        MOV B,H
        MOV C,L
        LHLD UAREA+U_TIB
        DAD B
        SHLD ue_lim             ; limit = TIB + #TIB
        LHLD UAREA+U_TOIN
        MOV B,H
        MOV C,L
        LHLD UAREA+U_TIB
        DAD B                   ; HL = source pointer
        LXI D,ESCBUF            ; DE = destination
        MVI C,0                 ; C = count
ue_lp:
        LDA ue_lim              ; stop at end of input
        SUB L
        MOV B,A
        LDA ue_lim+1
        SBB H
        JC  ue_end
        ORA B
        JZ  ue_end
        MOV A,M
        CPI 22h
        JZ  ue_quote
        CPI 5Ch
        JZ  ue_esc
ue_store:
        STAX D
        INX D
        INR C
        INX H
        JMP ue_lp
ue_esc:
        INX H
        MOV A,M
        CPI 'a'
        JNZ ue_n1
        MVI A,7
        JMP ue_store
ue_n1:  CPI 'b'
        JNZ ue_n2
        MVI A,8
        JMP ue_store
ue_n2:  CPI 'e'
        JNZ ue_n3
        MVI A,27
        JMP ue_store
ue_n3:  CPI 'f'
        JNZ ue_n4
        MVI A,12
        JMP ue_store
ue_n4:  CPI 'l'
        JNZ ue_n5
        MVI A,10
        JMP ue_store
ue_n5:  CPI 'q'
        JNZ ue_n6
        MVI A,22h
        JMP ue_store
ue_n6:  CPI 'r'
        JNZ ue_n7
        MVI A,13
        JMP ue_store
ue_n7:  CPI 't'
        JNZ ue_n8
        MVI A,9
        JMP ue_store
ue_n8:  CPI 'v'
        JNZ ue_n9
        MVI A,11
        JMP ue_store
ue_n9:  CPI 'z'
        JNZ ue_n10
        MVI A,0
        JMP ue_store
ue_n10: CPI 'm'
        JZ  ue_crlf
        CPI 'n'
        JZ  ue_crlf
        CPI 'x'
        JZ  ue_hex
        JMP ue_store            ; \" \\ and anything else: the character itself
ue_crlf:
        MVI A,13
        STAX D
        INX D
        INR C
        MVI A,10
        JMP ue_store
ue_hex:
        INX H
        MOV A,M
        CALL ue_hexval
        RLC
        RLC
        RLC
        RLC
        ANI 0F0h
        MOV B,A                 ; high nibble
        INX H
        MOV A,M
        CALL ue_hexval
        ORA B
        JMP ue_store
ue_hexval:
        CPI 'a'
        JC  ue_hv1
        ANI 0DFh                ; to upper case
ue_hv1: SUI '0'
        CPI 10
        RC
        SUI 7
        RET
ue_quote:
        INX H                   ; step over the closing "
ue_end:
        MOV A,C
        STA CM_CNT              ; length
        LDA UAREA+U_TIB         ; >IN = HL - TIB
        MOV E,A
        MOV A,L
        SUB E
        MOV L,A
        LDA UAREA+U_TIB+1
        MOV E,A
        MOV A,H
        SBB E
        MOV H,A
        SHLD UAREA+U_TOIN
        ; --- compile or interpret ---
        LHLD UAREA+U_STATE
        MOV A,L
        ORA H
        JZ  sqe_interp
        POP B                   ; restore TOS
        LHLD VAR_DP
        MVI M,low sq_do
        INX H
        MVI M,high sq_do
        INX H
        LDA CM_CNT
        MOV M,A
        INX H
        MVI M,0
        INX H
        LDA CM_CNT
        ORA A
        JZ  sqe_fin
        MOV B,A
        LXI D,ESCBUF
sqe_cp:
        LDAX D
        MOV M,A
        INX H
        INX D
        DCR B
        JNZ sqe_cp
sqe_fin:
        SHLD VAR_DP
        LHLD CM_SRC
        MOV D,H
        MOV E,L
        JMP donext
sqe_interp:
        LXI H,ESCBUF
        PUSH H                  ; c-addr (old TOS already on PSP)
        LDA CM_CNT
        MOV C,A
        MVI B,0                 ; BC = u
        LHLD CM_SRC
        MOV D,H
        MOV E,L
        JMP donext
ue_lim: DW 0


; ---------------- Double-number words ----------------
PREREST:
        CALL docolon
        DW 0
        DW lit,PREOLD,FETCH,BASE,STORE,EXIT

PRE:
        ; ( c-addr -- c-addr' )  strip a #/$/% prefix, setting BASE (restored by PREREST)
        CALL docolon
        DW 0
        DW BASE,FETCH,lit,PREOLD,STORE
        DW DUP,CFETCH,lit,2,LESS,QBRANCH,pre_a,EXIT
pre_a:
        DW DUP,ONEPLUS,CFETCH
        DW DUP,lit,'#',EQUAL,QBRANCH,pre_h
        DW DROP,lit,10,BRANCH,pre_set
pre_h:
        DW DUP,lit,'$',EQUAL,QBRANCH,pre_p
        DW DROP,lit,16,BRANCH,pre_set
pre_p:
        DW lit,'%',EQUAL,QBRANCH,pre_none
        DW lit,2
pre_set:
        DW BASE,STORE
        DW DUP,CFETCH,ONEMINUS,OVER,ONEPLUS,CSTORE
        DW ONEPLUS
pre_none:
        DW EXIT

DNUMQ:
        ; ( c-addr -- d -1 | c-addr 0 )   parse  [-]digits.
        CALL docolon
        DW 0
        DW DUP,COUNT
        DW DUP,lit,2,LESS,QBRANCH,dn_a,BRANCH,dn_bad
dn_a:
        DW TWODUP,PLUS,ONEMINUS,CFETCH,lit,'.',EQUAL,QBRANCH,dn_bad
        DW ONEMINUS
        DW OVER,CFETCH,lit,'-',EQUAL,DUP,TOR
        DW QBRANCH,dn_b
        DW lit,1,SLASH_STRING
dn_b:
        DW DUP,QBRANCH,dn_badr
        DW lit,0,lit,0,TWOSWAP
        DW TONUMBER
        DW QBRANCH,dn_good
        DW DROP,TWODROP,RFROM,DROP,lit,0,EXIT
dn_good:
        DW DROP,RFROM,QBRANCH,dn_pos
        DW DNEGATE
dn_pos:
        DW ROT,DROP,lit,-1,EXIT
dn_badr:
        DW RFROM,DROP,DROP,DROP,lit,0,EXIT
dn_bad:
        DW TWODROP,lit,0,EXIT

TWOLIT:
        ; ( x1 x2 -- )  compile as two literals
        CALL docolon
        DW 0
        DW SWAP,LITERAL_w,LITERAL_w,EXIT

h_TWOLITERAL:
        DW h_SQESC
        DB 80h
        DB 8,'2','L','I','T','E','R','A','L'
TWOLITERAL:
        CALL docolon
        DW 0
        DW TWOLIT,EXIT

h_DPLUS:
        DW h_TWOLITERAL
        DB 0
        DB 2,'D','+'
DPLUS:
        CALL docolon
        DW 0
        DW TOR,ROT,OVER,PLUS,TUCK,SWAP,ULESS,NEGATE,ROT,PLUS,RFROM,PLUS,EXIT

h_DMINUS:
        DW h_DPLUS
        DB 0
        DB 2,'D','-'
DMINUS:
        CALL docolon
        DW 0
        DW DNEGATE,DPLUS,EXIT

h_DZEROEQ:
        DW h_DMINUS
        DB 0
        DB 3,'D','0','='
DZEROEQ:
        CALL docolon
        DW 0
        DW OR,ZEROEQUAL,EXIT

h_DZEROLT:
        DW h_DZEROEQ
        DB 0
        DB 3,'D','0','<'
DZEROLT:
        CALL docolon
        DW 0
        DW NIP,ZEROLESS,EXIT

h_DEQ:
        DW h_DZEROLT
        DB 0
        DB 2,'D','='
DEQ:
        CALL docolon
        DW 0
        DW ROT,EQUAL,TOR,EQUAL,RFROM,AND,EXIT

h_DLT:
        DW h_DEQ
        DB 0
        DB 2,'D','<'
DLT:
        CALL docolon
        DW 0
        DW ROT,TWODUP,EQUAL,QBRANCH,dlt_a
        DW TWODROP,ULESS,EXIT
dlt_a:
        DW SWAP,LESS,TOR,TWODROP,RFROM,EXIT

h_DULT:
        DW h_DLT
        DB 0
        DB 3,'D','U','<'
DULT:
        CALL docolon
        DW 0
        DW ROT,TWODUP,EQUAL,QBRANCH,dult_a
        DW TWODROP,ULESS,EXIT
dult_a:
        DW SWAP,ULESS,TOR,TWODROP,RFROM,EXIT

h_DABS:
        DW h_DULT
        DB 0
        DB 4,'D','A','B','S'
DABS:
        CALL docolon
        DW 0
        DW DUP,ZEROLESS,QBRANCH,dabs_a
        DW DNEGATE
dabs_a:
        DW EXIT

h_DMAX:
        DW h_DABS
        DB 0
        DB 4,'D','M','A','X'
DMAX:
        CALL docolon
        DW 0
        DW TWOOVER,TWOOVER,DLT,QBRANCH,dmax_a
        DW TWOSWAP
dmax_a:
        DW TWODROP,EXIT

h_DMIN:
        DW h_DMAX
        DB 0
        DB 4,'D','M','I','N'
DMIN:
        CALL docolon
        DW 0
        DW TWOOVER,TWOOVER,DLT,ZEROEQUAL,QBRANCH,dmin_a
        DW TWOSWAP
dmin_a:
        DW TWODROP,EXIT

h_DTWOSTAR:
        DW h_DMIN
        DB 0
        DB 3,'D','2','*'
DTWOSTAR:
        CALL docolon
        DW 0
        DW OVER,ZEROLESS,NEGATE,SWAP,TWOSTAR,PLUS,SWAP,TWOSTAR,SWAP,EXIT

h_DTWOSLASH:
        DW h_DTWOSTAR
        DB 0
        DB 3,'D','2','/'
DTWOSLASH:
        CALL docolon
        DW 0
        DW DUP,lit,1,AND,lit,15,LSHIFT,ROT,lit,1,RSHIFT,OR,SWAP,TWOSLASH,EXIT

h_DTOS:
        DW h_DTWOSLASH
        DB 0
        DB 3,'D','>','S'
DTOS:
        CALL docolon
        DW 0
        DW DROP,EXIT

h_TWOROT:
        DW h_DTOS
        DB 0
        DB 4,'2','R','O','T'
TWOROT:
        CALL docolon
        DW 0
        DW TWOTOR_w,TWOSWAP,TWORFROM_w,TWOSWAP,EXIT

h_DDOTR:
        DW h_TWOROT
        DB 0
        DB 3,'D','.','R'
DDOTR:
        CALL docolon
        DW 0
        DW TOR,TUCK,DABS,LESSHASH,HASHS,ROT,SIGN,HASHGT
        DW RFROM,OVER,MINUS,SPACES,TYPE,EXIT

h_MSTARSLASH:
        DW h_DDOTR
        DB 0
        DB 3,'M','*','/'
MSTARSLASH:
        ; ( d n +n -- d )
        CALL docolon
        DW 0
        DW TOR
        DW TWODUP,XOR_w,ZEROLESS,TOR
        DW ABS_w,TOR,DABS
        DW SWAP,RFETCH,UMSTAR
        DW ROT,RFETCH,UMSTAR
        DW RFROM,DROP,TOR
        DW TUCK,PLUS
        DW TUCK,SWAP,ULESS,NEGATE
        DW RFROM,PLUS
        DW RFROM,RFROM,SWAP,TOR,DUP,TOR
        DW UMMOD
        DW ROT,ROT
        DW RFROM,UMMOD
        DW NIP,SWAP
        DW RFROM,QBRANCH,msl_a
        DW DNEGATE
msl_a:
        DW EXIT

h_TWOVALUE:
        DW h_MSTARSLASH
        DB 0
        DB 6,'2','V','A','L','U','E'
TWOVALUE:
        CALL docolon
        DW 0
        DW CREATE
        DW HERE,lit,5,MINUS
        DW lit,do2con,SWAP
        DW STORECF
        DW COMMA,COMMA,EXIT


h_MTRAILING:
        DW h_TWOVALUE
        DB 0
        DB 9,'-','T','R','A','I','L','I','N','G'
MTRAILING:
        CALL docolon
        DW 0
tr_lp:
        DW DUP,QBRANCH,tr_d
        DW TWODUP,PLUS,ONEMINUS,CFETCH,lit,32,EQUAL,QBRANCH,tr_d
        DW ONEMINUS,BRANCH,tr_lp
tr_d:
        DW EXIT

h_BLANK:
        DW h_MTRAILING
        DB 0
        DB 5,'B','L','A','N','K'
BLANK_w:
        CALL docolon
        DW 0
        DW lit,32,FILL,EXIT

h_SLITERAL:
        DW h_BLANK
        DB 80h
        DB 8,'S','L','I','T','E','R','A','L'
SLITERAL:
        CALL docolon
        DW 0
        DW lit,sq_do,COMMA,DUP,COMMA
        DW DUP,TOR,HERE,SWAP,MOVE_w,RFROM,ALLOT,EXIT

h_SEARCH:
        DW h_SLITERAL
        DB 0
        DB 6,'S','E','A','R','C','H'
SEARCH:
        CALL docolon
        DW 0
        DW TWOSWAP,TWODUP,TWOTOR_w,TWOSWAP,TWOTOR_w
sr_lp:
        DW DUP,RFETCH,LESS,QBRANCH,sr_try
        DW TWORFROM_w,TWODROP,TWODROP,TWORFROM_w,lit,0,EXIT
sr_try:
        DW OVER,RFETCH,TWORFETCH_w,COMPARE,QBRANCH,sr_ok
        DW lit,1,SLASH_STRING,BRANCH,sr_lp
sr_ok:
        DW TWORFROM_w,TWODROP,TWORFROM_w,TWODROP,lit,-1,EXIT


; ---- substitution table and SUBSTITUTE / REPLACES / UNESCAPE ----
SUBLIST: DW 0
ABQ_A:   DW 0
ABQ_U:   DW 0

ABQRT:  ; ( flag-already-tested; a u -- )  store message, throw -2
        CALL docolon
        DW 0
        DW lit,ABQ_U,STORE,lit,ABQ_A,STORE,lit,-2,THROW_w,EXIT

h_ABORTW:
        DW h_SUBSTITUTE
        DB 0
        DB 5,'A','B','O','R','T'
ABORTW:
        CALL docolon
        DW 0
        DW lit,-1,THROW_w,EXIT

S_SRC:   DW 0
S_LEN:   DW 0
S_OUT:   DW 0
S_END:   DW 0
S_D0:    DW 0
S_N:     DW 0
S_ERR:   DW 0

CSTRC:  ; ( a u -- )  compile string bytes at HERE
        CALL docolon
        DW 0
        DW DUP,TOR,HERE,SWAP,MOVE_w,RFROM,ALLOT,EXIT

UPPER:  ; ( a u -- )  upper-case in place
        CALL docolon
        DW 0
up_lp:
        DW DUP,QBRANCH,up_d
        DW OVER,CFETCH,DUP,lit,96,GREATER,OVER,lit,123,LESS,AND,lit,32,AND,MINUS
        DW lit,2,PICK,CSTORE
        DW SWAP,ONEPLUS,SWAP,ONEMINUS,BRANCH,up_lp
up_d:
        DW TWODROP,EXIT

h_REPLACES:
        DW h_SEARCH
        DB 0
        DB 8,'R','E','P','L','A','C','E','S'
REPLACES:
        CALL docolon
        DW 0
        DW HERE,TOR
        DW lit,SUBLIST,FETCH,COMMA
        DW DUP,COMMA
        DW TWOSWAP,DUP,COMMA,TWOSWAP
        DW DUP,TOR,HERE,TOR,CSTRC,RFROM,RFROM,UPPER
        DW CSTRC
        DW RFROM,lit,SUBLIST,STORE,EXIT

FINDSUB: ; ( a u -- text tlen true | false )
        CALL docolon
        DW 0
        DW DUP,TOR,HERE,SWAP,MOVE_w,HERE,RFROM,TWODUP,UPPER
        DW lit,SUBLIST,FETCH
fs_lp:
        DW DUP,QBRANCH,fs_none
        DW TOR
        DW TWODUP,RFETCH,lit,6,PLUS,RFETCH,lit,2,PLUS,FETCH,COMPARE
        DW ZEROEQUAL,QBRANCH,fs_next
        DW TWODROP,RFROM
        DW DUP,lit,6,PLUS,OVER,lit,2,PLUS,FETCH,PLUS
        DW SWAP,lit,4,PLUS,FETCH
        DW lit,-1,EXIT
fs_next:
        DW RFROM,FETCH,BRANCH,fs_lp
fs_none:
        DW DROP,TWODROP,lit,0,EXIT

UE_PUTC: ; ( dst src u c -- dst' src u )
        CALL docolon
        DW 0
        DW TOR,ROT,RFETCH,OVER,CSTORE,ONEPLUS,ROT,ROT,RFROM,DROP,EXIT

h_UNESCAPE:
        DW h_REPLACES
        DB 0
        DB 8,'U','N','E','S','C','A','P','E'
UNESCAPE:
        ; ( ca1 u1 ca2 -- ca2 u2 )
        CALL docolon
        DW 0
        DW ROT,ROT
        DW lit,2,PICK,TOR
un_lp:
        DW DUP,QBRANCH,un_end
        DW OVER,CFETCH
        DW DUP,lit,37,EQUAL,QBRANCH,un_n
        DW DROP,lit,37,UE_PUTC,lit,37,UE_PUTC,BRANCH,un_adv
un_n:
        DW UE_PUTC
un_adv:
        DW SWAP,ONEPLUS,SWAP,ONEMINUS,BRANCH,un_lp
un_end:
        DW TWODROP,RFROM,TUCK,MINUS,EXIT

S_PUT:  ; ( c -- )
        CALL docolon
        DW 0
        DW lit,S_OUT,FETCH,DUP,lit,S_END,FETCH,ULESS,QBRANCH,sp_err
        DW SWAP,OVER,CSTORE,ONEPLUS,lit,S_OUT,STORE,EXIT
sp_err:
        DW lit,-1,lit,S_ERR,STORE,TWODROP,EXIT

S_PUTS: ; ( a u -- )
        CALL docolon
        DW 0
spp_lp:
        DW DUP,QBRANCH,spp_d
        DW OVER,CFETCH,S_PUT
        DW SWAP,ONEPLUS,SWAP,ONEMINUS,BRANCH,spp_lp
spp_d:
        DW TWODROP,EXIT

S_ADV:  ; ( n -- )  src+=n  len-=n
        CALL docolon
        DW 0
        DW DUP,lit,S_SRC,FETCH,PLUS,lit,S_SRC,STORE
        DW NEGATE,lit,S_LEN,FETCH,PLUS,lit,S_LEN,STORE,EXIT

S_FIND: ; ( a u -- k | -1 )  index of next %
        CALL docolon
        DW 0
        DW lit,0,TOR
sf_lp:
        DW DUP,QBRANCH,sf_no
        DW OVER,CFETCH,lit,37,EQUAL,QBRANCH,sf_nx
        DW TWODROP,RFROM,EXIT
sf_nx:
        DW SWAP,ONEPLUS,SWAP,ONEMINUS,RFROM,ONEPLUS,TOR,BRANCH,sf_lp
sf_no:
        DW TWODROP,RFROM,DROP,lit,-1,EXIT

h_SUBSTITUTE:
        DW h_UNESCAPE
        DB 0
        DB 10,'S','U','B','S','T','I','T','U','T','E'
SUBSTITUTE:
        ; ( src sl dst dl -- dst u n )
        CALL docolon
        DW 0
        DW OVER,PLUS,lit,S_END,STORE
        DW DUP,lit,S_OUT,STORE,lit,S_D0,STORE
        DW lit,S_LEN,STORE,lit,S_SRC,STORE
        DW lit,0,lit,S_N,STORE,lit,0,lit,S_ERR,STORE
        ; overlap check
        DW lit,S_SRC,FETCH,lit,S_END,FETCH,ULESS
        DW lit,S_D0,FETCH,lit,S_SRC,FETCH,lit,S_LEN,FETCH,PLUS,ULESS,AND
        DW lit,S_LEN,FETCH,ZERONOTEQUAL,AND
        DW QBRANCH,ss_lp
        DW lit,S_D0,FETCH,lit,0,lit,-1,EXIT
ss_lp:
        DW lit,S_LEN,FETCH,QBRANCH,ss_done
        DW lit,S_SRC,FETCH,CFETCH,lit,37,EQUAL,QBRANCH,ss_plain
        DW lit,S_LEN,FETCH,lit,2,LESS,QBRANCH,ss_p1
        DW BRANCH,ss_plain
ss_p1:
        DW lit,S_SRC,FETCH,ONEPLUS,CFETCH,lit,37,EQUAL,QBRANCH,ss_name
        DW lit,37,S_PUT,lit,2,S_ADV,BRANCH,ss_lp
ss_plain:
        DW lit,S_SRC,FETCH,CFETCH,S_PUT,lit,1,S_ADV,BRANCH,ss_lp
ss_name:
        DW lit,S_SRC,FETCH,ONEPLUS,lit,S_LEN,FETCH,ONEMINUS,S_FIND
        DW DUP,lit,0,LESS,QBRANCH,ss_have
        DW DROP,BRANCH,ss_plain
ss_have:
        DW lit,S_SRC,FETCH,ONEPLUS,OVER,FINDSUB,QBRANCH,ss_nf
        DW S_PUTS
        DW lit,S_N,FETCH,ONEPLUS,lit,S_N,STORE
        DW lit,2,PLUS,S_ADV,BRANCH,ss_lp
ss_nf:
        DW lit,S_SRC,FETCH,OVER,lit,2,PLUS,S_PUTS
        DW lit,2,PLUS,S_ADV,BRANCH,ss_lp
ss_done:
        DW lit,S_ERR,FETCH,QBRANCH,ss_okend
        DW lit,S_D0,FETCH,lit,0,lit,-1,EXIT
ss_okend:
        DW lit,S_D0,FETCH,lit,S_OUT,FETCH,lit,S_D0,FETCH,MINUS,lit,S_N,FETCH,EXIT


h_NTOR:
        DW h_ABORTW
        DB 0
        DB 3,'N','>','R'
NTOR:
        ; ( x1..xn n -- ) ( R: -- x1..xn n )
        MOV H,D
        MOV L,E
        SHLD UD_DLO
        MOV H,B
        MOV L,C
        SHLD UM_U2
        SHLD UM_U1
        LHLD RSP_PTR
        XCHG                    ; DE = RSP ptr
nt_lp:
        LHLD UM_U1
        MOV A,H
        ORA L
        JZ  nt_done
        DCX H
        SHLD UM_U1
        POP B
        DCX D
        MOV A,B
        STAX D
        DCX D
        MOV A,C
        STAX D
        JMP nt_lp
nt_done:
        LHLD UM_U2
        DCX D
        MOV A,H
        STAX D
        DCX D
        MOV A,L
        STAX D
        XCHG
        SHLD RSP_PTR
        POP B
        LHLD UD_DLO
        XCHG
        JMP donext

h_NRFROM:
        DW h_NTOR
        DB 0
        DB 3,'N','R','>'
NRFROM:
        ; ( -- x1..xn n ) ( R: x1..xn n -- )
        MOV H,D
        MOV L,E
        SHLD UD_DLO
        PUSH B
        LHLD RSP_PTR
        MOV E,M
        INX H
        MOV D,M
        INX H
        XCHG
        SHLD UM_U2
        XCHG
nr_lp:
        MOV A,D
        ORA E
        JZ  nr_done
        DCX D
        MOV C,M
        INX H
        MOV B,M
        INX H
        PUSH B
        JMP nr_lp
nr_done:
        SHLD RSP_PTR
        LHLD UM_U2
        MOV B,H
        MOV C,L
        LHLD UD_DLO
        XCHG
        JMP donext


h_ORDNW:
        DW h_NRFROM
        DB 0
        DB 6,'(','O','R','D','N',')'
        CALL docon
        DW 0
        DW ORDN
h_ORDW:
        DW h_ORDNW
        DB 0
        DB 5,'(','O','R','D',')'
        CALL docon
        DW 0
        DW ORD
h_CURWLW:
        DW h_ORDW
        DB 0
        DB 7,'(','C','U','R','W','L',')'
        CALL docon
        DW 0
        DW CURWL
h_FORTHWL:
        DW h_CURWLW
        DB 0
        DB 14,'F','O','R','T','H','-','W','O','R','D','L','I','S','T'
        CALL docon
        DW 0
        DW FORTH_WL
h_FIND1:
        DW h_FORTHWL
        DB 0
        DB 7,'(','F','I','N','D','1',')'
        JMP FIND0

h_HDUMP:
        DW h_FIND1
        DB 0
        DB 5,'H','D','U','M','P'
HDUMP:
        CALL docolon
        DW 0
        DW LAST_WORD,FETCH,lit,15,DUMP,EXIT

; =====================
; COLD  ( -- )  cold start
; =====================
h_COLD:
        DW h_HDUMP
        DB 0
        DB 4,'C','O','L','D'
COLD_w:
        MVI A,'*'           ; DEBUG: COLD_w entered
        CALL serial_tx
        CALL docolon
        DW 0            ; reserved CFA+3..4 slot
        ; Copy UINIT to user area
        DW lit,UINIT,lit,UAREA,lit,UINIT_SIZE,CMOVE
        ; Set UP
        DW lit,UAREA,lit,UP_PTR,STORE
        ; Reset VAR_DP to COLDSTART (also set by UINIT U_DP, but VAR_DP is a separate cell)
        DW lit,COLDSTART,lit,VAR_DP,STORE
        ; Print banner
        DW lit,PRELUDE,lit,PRELUDE_LEN,EVALUATE
        DW lit,banner_str,lit,banner_len,TYPE,CR
        DW ABORT        ; ABORT resets stacks, clears TOS (BC=0), then enters QUIT

PRELUDE:
        DB ': CS-PICK PICK ',3Bh,' : CS-ROLL ROLL ',3Bh,' : AHEAD POSTPONE BRANCH HE'
        DB 'RE 0 , ',3Bh,' IMMEDIATE : [ELSE] 1 BEGIN BEGIN PARSE-NAME DUP WHI'
        DB 'LE 2DUP S',22h,' [IF]',22h,' COMPARE 0= IF 2DROP 1+ ELSE 2DUP S',22h,' [ELSE]',22h
        DB ' COMPARE 0= IF 2DROP 1- DUP IF 1+ THEN ELSE S',22h,' [THEN]',22h,' COMPA'
        DB 'RE 0= IF 1- THEN THEN THEN ?DUP 0= IF EXIT THEN REPEAT 2DROP'
        DB ' REFILL 0= UNTIL DROP ',3Bh,' IMMEDIATE : [IF] 0= IF POSTPONE [ELS'
        DB 'E] THEN ',3Bh,' IMMEDIATE : [THEN] ',3Bh,' IMMEDIATE : [DEFINED] BL WORD'
        DB ' FIND NIP 0= 0= ',3Bh,' IMMEDIATE : [UNDEFINED] BL WORD FIND NIP 0'
        DB '= ',3Bh,' IMMEDIATE : SYNONYM CREATE [',27h,'] AHEAD 1+ @ HERE 4 - ! BL '
        DB 'WORD FIND DUP 0= IF ABORT THEN >R , [',27h,'] EXIT , R> 0> IF IMME'
        DB 'DIATE THEN ',3Bh,' 42 EMIT : GET-ORDER (ORDN) @ 0 ?DO I CELLS (ORD'
        DB ') + @ LOOP (ORDN) @ ',3Bh,' : SET-ORDER DUP -1 = IF DROP FORTH-WOR'
        DB 'DLIST 1 THEN DUP (ORDN) ! 0 ?DO (ORDN) @ I - 1- CELLS (ORD) '
        DB '+ ! LOOP ',3Bh,' : ONLY FORTH-WORDLIST 1 SET-ORDER ',3Bh,' : ALSO GET-OR'
        DB 'DER OVER SWAP 1+ SET-ORDER ',3Bh,' : PREVIOUS GET-ORDER SWAP DROP '
        DB '1- SET-ORDER ',3Bh,' : FORTH GET-ORDER NIP FORTH-WORDLIST SWAP SET'
        DB '-ORDER ',3Bh,' : GET-CURRENT (CURWL) @ ',3Bh,' : SET-CURRENT LAST @ (CUR'
        DB 'WL) @ ! DUP @ LAST ! (CURWL) ! ',3Bh,' : DEFINITIONS GET-ORDER OVE'
        DB 'R >R 0 ?DO DROP LOOP R> SET-CURRENT ',3Bh,' : WORDLIST HERE 0 , ',3Bh,' '
        DB '42 EMIT : SEARCH-WORDLIST >R DUP HERE C! HERE 1+ SWAP CMOVE '
        DB 'R> DUP GET-CURRENT = IF DROP LAST @ ELSE @ THEN LAST @ >R LA'
        DB 'ST ! HERE (FIND1) R> LAST ! DUP 0= IF NIP THEN ',3Bh,' : ORDER GET'
        DB '-ORDER 0 ?DO . LOOP SPACE GET-CURRENT . ',3Bh,' : ? @ . ',3Bh,' VARIABLE'
        DB ' (WC) : (.NAME) 3 + COUNT 31 AND DUP (WC) @ + 1+ 78 > IF CR '
        DB '0 (WC) ! THEN DUP 1+ (WC) +! TYPE SPACE ',3Bh,' : WORDS 0 (WC) ! C'
        DB 'R (ORD) (ORDN) @ 1- CELLS + @ DUP GET-CURRENT = IF DROP LAST'
        DB ' @ ELSE @ THEN BEGIN DUP WHILE DUP (.NAME) @ REPEAT DROP ',3Bh,' 4'
        DB '2 EMIT : BEGIN-STRUCTURE CREATE HERE 0 0 , DOES> @ ',3Bh,' : END-S'
        DB 'TRUCTURE SWAP ! ',3Bh,' : +FIELD CREATE OVER , + DOES> @ + ',3Bh,' : FIE'
        DB 'LD: ALIGNED 1 CELLS +FIELD ',3Bh,' : CFIELD: 1 CHARS +FIELD ',3Bh,' VARI'
        DB 'ABLE LBASE HERE UNUSED + LBASE ! VARIABLE HLIM LBASE @ HLIM '
        DB '! VARIABLE HP VARIABLE HU VARIABLE RA : HEAP-FIND HU ! HLIM '
        DB '@ HP ! BEGIN HP @ LBASE @ U< WHILE HP @ 2 + @ 0= IF HP @ @ H'
        DB 'U @ U< 0= IF HP @ 4 + EXIT THEN THEN HP @ DUP @ + 4 + HP ! R'
        DB 'EPEAT 0 ',3Bh,' 42 EMIT : ALLOCATE DUP 28000 U> IF DROP 0 -1 EXIT '
        DB 'THEN ALIGNED DUP HEAP-FIND ?DUP IF NIP 1 OVER 2 - ! 0 EXIT T'
        DB 'HEN DUP 4 + HLIM @ SWAP - DUP HERE 512 + U< IF 2DROP 0 -1 EX'
        DB 'IT THEN DUP HLIM ! OVER OVER ! 1 OVER 2 + ! 4 + SWAP DROP 0 '
        DB 3Bh,' : FREE 2 - 0 SWAP ! 0 ',3Bh,' 42 EMIT : RESIZE OVER 4 - @ OVER U'
        DB '< 0= IF DROP 0 EXIT THEN OVER RA ! DUP ALLOCATE ?DUP IF >R D'
        DB 'ROP DROP R> EXIT THEN NIP DUP >R OVER 4 - @ MOVE RA @ FREE D'
        DB 'ROP R> 0 ',3Bh,' VARIABLE LFP VARIABLE LSP LBASE @ 1280 + LSP ! VA'
        DB 'RIABLE LT VARIABLE LA VARIABLE LREV : (LENTER) LREV ! LT ! L'
        DB 'A ! LSP @ LT @ 2 + CELLS - LSP ! LFP @ LSP @ ! LT @ LSP @ 2 '
        DB '+ ! LSP @ LFP ! LT @ 0 ?DO 0 LFP @ 4 + I CELLS + ! LOOP LA @'
        DB ' 0 ?DO LREV @ IF I ELSE LA @ 1- I - THEN CELLS LFP @ 4 + + !'
        DB ' LOOP ',3Bh,' 42 EMIT : (LLEAVE) LFP @ DUP 2 + @ 2 + CELLS OVER + '
        DB 'LSP ! @ LFP ! ',3Bh,' : (L@) CELLS LFP @ + 4 + @ ',3Bh,' : (L!) CELLS LF'
        DB 'P @ + 4 + ! ',3Bh,' : LIT, POSTPONE LITERAL ',3Bh,' : LOCAL-DEF CREATE ,'
        DB ' IMMEDIATE DOES> @ LIT, [',27h,'] (L@) COMPILE, ',3Bh,' 0 LOCAL-DEF (LRE'
        DB 'F) : LOCAL? DUP 3 + @ [',27h,'] (LREF) 3 + @ = ',3Bh,' 0 0 2CONSTANT (2C'
        DB ') ',27h,' (2C) 1+ @ CONSTANT DO2CON VARIABLE LACTIVE 42 EMIT VARIA'
        DB 'BLE LWL VARIABLE LAPTR VARIABLE LIDX VARIABLE NA VARIABLE NV'
        DB ' VARIABLE LMODE VARIABLE LCNT WORDLIST LWL ! : LCLEAN LACTIV'
        DB 'E @ IF PREVIOUS 0 LACTIVE ! THEN ',3Bh,' : SETHERE HERE - ALLOT ',3Bh,' '
        DB ': (MAKE-LOCAL) LIDX ! GET-CURRENT >R LWL @ SET-CURRENT HERE '
        DB '>R LAPTR @ SETHERE TIB @ >R #TIB @ >R >IN @ >R #TIB ! TIB ! '
        DB '0 >IN ! LIDX @ LOCAL-DEF R> >IN ! R> #TIB ! R> TIB ! HERE LA'
        DB 'PTR ! R> SETHERE R> SET-CURRENT ',3Bh,' 42 EMIT : LSTART LWL @ 0 S'
        DB 'WAP ! LBASE @ LAPTR ! GET-ORDER LWL @ SWAP 1+ SET-ORDER 1 LA'
        DB 'CTIVE ! ',3Bh,' : ADDLOC LMODE @ IF NA @ NV @ + 1 NV +! ELSE NA @ '
        DB '1 NA +! THEN (MAKE-LOCAL) ',3Bh,' : {: LSTART 0 NA ! 0 NV ! 0 LMOD'
        DB 'E ! BEGIN PARSE-NAME DUP 0= IF 2DROP REFILL DROP TRUE ELSE 2'
        DB 'DUP S',22h,' :}',22h,' COMPARE 0= IF 2DROP FALSE ELSE 2DUP S',22h,' |',22h,' COMPARE'
        DB ' 0= IF 2DROP 1 LMODE ! TRUE ELSE 2DUP S',22h,' --',22h,' COMPARE 0= IF 2'
        DB 'DROP 2 LMODE ! TRUE ELSE LMODE @ 2 = IF 2DROP ELSE ADDLOC TH'
        DB 'EN TRUE THEN THEN THEN THEN 0= UNTIL NA @ LIT, NA @ NV @ + L'
        DB 'IT, 0 LIT, [',27h,'] (LENTER) COMPILE, ',3Bh,' IMMEDIATE 42 EMIT : (LOCA'
        DB 'L) DUP 0= IF 2DROP LCNT @ LIT, LCNT @ LIT, 1 LIT, [',27h,'] (LENTE'
        DB 'R) COMPILE, 0 LCNT ! ELSE LACTIVE @ 0= IF LSTART THEN LCNT @'
        DB ' 1 LCNT +! (MAKE-LOCAL) THEN ',3Bh,' : ',3Bh,' LACTIVE @ IF [',27h,'] (LLEAVE)'
        DB ' COMPILE, LCLEAN THEN POSTPONE ',3Bh,' ',3Bh,' IMMEDIATE : DOES> LACTIVE'
        DB ' @ IF [',27h,'] (LLEAVE) COMPILE, LCLEAN THEN POSTPONE DOES> ',3Bh,' IMM'
        DB 'EDIATE : TO BL WORD FIND DROP LOCAL? IF >BODY @ STATE @ IF L'
        DB 'IT, [',27h,'] (L!) COMPILE, ELSE (L!) THEN EXIT THEN DUP 1+ @ DO2C'
        DB 'ON = IF >BODY STATE @ IF LIT, [',27h,'] 2! COMPILE, ELSE 2! THEN E'
        DB 'LSE >BODY STATE @ IF LIT, [',27h,'] ! COMPILE, ELSE ! THEN THEN ',3Bh,' '
        DB 'IMMEDIATE'
PRELUDE_END:
PRELUDE_LEN equ PRELUDE_END-PRELUDE

banner_str: DB 'CamelForth/8080 for Altair 8800'
banner_len equ 31

COLD_J: JMP COLD_code

COLD_code:
        ; Enter Forth from machine code
        LXI D, COLD_thread
        JMP donext

COLD_thread:
        DW COLD_w

; =====================
; LATEST_LFA = LFA (link field address) of the last defined word.
; FIND uses LFA as the starting point; it adds 3 to reach NFA.
; h_COLD is the DW link field of the COLD word.
; =====================
LATEST_NFA equ h_COLD   ; name kept for compatibility; actually the LFA

; =====================
; End of dictionary
; =====================

        end
