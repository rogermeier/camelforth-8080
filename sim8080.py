#!/usr/bin/env python3
"""Minimal Intel 8080 simulator for testing CamelForth/8080.

Usage (command line):
    python3 sim8080.py camel8080.bin "1 2 + . CR"      # input as an argument
    echo "1 2 + . CR" | python3 sim8080.py camel8080.bin  # or on stdin
    python3 sim8080.py --sio camel8080.bin "1 2 + . CR"   # use the 88-SIO card (default: 88-2SIO)
  Boots the binary image (loaded at address 0), types the text at it, and prints
  everything the machine writes to its serial port. It stops when the input has been
  consumed and the machine has printed nothing for a while.

Usage (from Python):
    import sim8080
    out = sim8080.run('camel8080.bin', '1 2 + . CR')            # simple helper (sio=1 for 88-SIO)
    cpu = sim8080.CPU(open('camel8080.bin','rb').read())        # or drive it yourself:
                                                                # CPU(binary, sio=1) selects the 88-SIO
    cpu.input_buf = b'1 2 + . CR\r'; cpu.step() ...             # one instruction per step()
  Useful CPU attributes: PC, SP, A/B/C/D/E/H/L, mem (64K bytearray), input_buf (bytes
  waiting to be "typed"), output_buf (list of output character codes), cycles
  (instructions executed, NOT real 8080 clock cycles), halted.

Scope: implements only the opcodes CamelForth uses; anything else raises RuntimeError
("Unimplemented opcode"), which usually means the program counter ran into data.
Timing is not modelled.

Serial I/O. Two cards are modelled; CPU(binary, sio=2) is the default.
  The sense switches (IN FFh) tell CamelForth which card to use: bit 0 = 1 for the
  88-2SIO, 0 for the 88-SIO. Both cards model a transmitter that stays busy for a few
  instructions after each character, so the "wait until ready" loops are exercised.

  88-2SIO (sio=2) - status bits are ACTIVE HIGH:
    IN  10h  status: bit 0 = 1 a received character is waiting, bit 1 = 1 transmitter ready
    IN  11h  data:   next input character (0 if none)
    OUT 11h  data:   character to the terminal
  88-SIO (sio=1) - status bits are ACTIVE LOW:
    IN  00h  status: bit 0 = 0 a received character is waiting (1 = none),
                     bit 7 = 0 transmitter ready (1 = busy); bits 1-6 read as 1
    IN  01h  data:   next input character (0 if none)
    OUT 01h  data:   character to the terminal
  Output is masked to 7 bits; CR becomes a newline; other control characters except
  newline and backspace are dropped.
"""
import sys, struct

MEM_SIZE = 0x10000

class CPU:
    """One 8080: registers, flags, 64K memory, and a serial port fed from input_buf."""
    def __init__(self, binary, sio=2, tx_delay=25):
        # binary: bytes loaded into memory starting at address 0
        # sio: serial card to present, 2 = 88-2SIO (default), 1 = 88-SIO
        # tx_delay: instructions the transmitter stays busy after each output character
        self.sio = sio
        self.tx_delay = tx_delay
        self.tx_busy = 0
        self.mem = bytearray(MEM_SIZE)
        self.mem[:len(binary)] = binary
        # Registers
        self.A = 0; self.B = 0; self.C = 0; self.D = 0
        self.E = 0; self.H = 0; self.L = 0
        self.SP = 0; self.PC = 0
        # Flags: S Z AC P CY
        self.SF = 0; self.ZF = 0; self.ACF = 0; self.PF = 0; self.CYF = 0
        self.halted = False
        self.input_buf = b''
        self.output_buf = []
        self.cycles = 0

    # --- memory access (addresses wrap at 64K; words are little-endian) ---
    def rb(self, addr): return self.mem[addr & 0xFFFF]
    def wb(self, addr, val): self.mem[addr & 0xFFFF] = val & 0xFF
    def rw(self, addr): return self.mem[addr & 0xFFFF] | (self.mem[(addr+1) & 0xFFFF] << 8)
    def ww(self, addr, val):
        self.mem[addr & 0xFFFF] = val & 0xFF
        self.mem[(addr+1) & 0xFFFF] = (val >> 8) & 0xFF

    # --- instruction fetch: read a byte / 16-bit word at PC and advance PC ---
    def fetch(self):
        v = self.mem[self.PC]; self.PC = (self.PC + 1) & 0xFFFF; return v
    def fetch16(self):
        lo = self.fetch(); hi = self.fetch(); return lo | (hi << 8)

    def set_flags(self, val):
        # Set Zero, Sign and Parity flags from an 8-bit result; returns the result masked to 8 bits.
        val &= 0xFF
        self.ZF = 1 if val == 0 else 0
        self.SF = (val >> 7) & 1
        self.PF = bin(val).count('1') % 2 == 0
        return val

    def set_flags16(self, val):
        # For 16-bit adds (DAD): set carry if the result overflowed; returns the 16-bit result.
        self.CYF = 1 if val > 0xFFFF or val < 0 else 0
        return val & 0xFFFF

    # --- 16-bit register pairs ---
    def get_BC(self): return (self.B << 8) | self.C
    def set_BC(self, v): self.B = (v >> 8) & 0xFF; self.C = v & 0xFF
    def get_DE(self): return (self.D << 8) | self.E
    def set_DE(self, v): self.D = (v >> 8) & 0xFF; self.E = v & 0xFF
    def get_HL(self): return (self.H << 8) | self.L
    def set_HL(self, v): self.H = (v >> 8) & 0xFF; self.L = v & 0xFF

    # --- stack (SP grows downward) ---
    def push(self, val):
        self.SP = (self.SP - 2) & 0xFFFF
        self.ww(self.SP, val)
    def pop(self):
        v = self.rw(self.SP); self.SP = (self.SP + 2) & 0xFFFF; return v

    # --- flags <-> byte, as pushed by PUSH PSW (bit 1 is always 1 on the 8080) ---
    def get_flags_byte(self):
        return (self.SF << 7) | (self.ZF << 6) | (self.ACF << 4) | (self.PF << 2) | 1 | self.CYF

    def set_flags_from_byte(self, v):
        self.SF = (v >> 7) & 1; self.ZF = (v >> 6) & 1
        self.ACF = (v >> 4) & 1; self.PF = (v >> 2) & 1; self.CYF = v & 1

    # --- 8-bit register by opcode number: 0=B 1=C 2=D 3=E 4=H 5=L 6=M (memory at HL) 7=A ---
    def get_reg(self, r):
        return [self.B, self.C, self.D, self.E, self.H, self.L,
                self.rb(self.get_HL()), self.A][r]
    def set_reg(self, r, v):
        v &= 0xFF
        if r == 0: self.B = v
        elif r == 1: self.C = v
        elif r == 2: self.D = v
        elif r == 3: self.E = v
        elif r == 4: self.H = v
        elif r == 5: self.L = v
        elif r == 6: self.wb(self.get_HL(), v)
        elif r == 7: self.A = v

    # --- ALU helpers: A = A +/- val, setting all flags ---
    def add_a(self, val, carry=0):
        result = self.A + val + carry
        self.ACF = ((self.A & 0xF) + (val & 0xF) + carry) > 0xF
        self.CYF = result > 0xFF
        self.A = self.set_flags(result & 0xFF)

    def sub_a(self, val, borrow=0):
        result = self.A - val - borrow
        self.ACF = (self.A & 0xF) < (val & 0xF) + borrow
        self.CYF = result < 0
        self.A = self.set_flags(result & 0xFF)

    def in_port(self, port):
        # IN instruction. See the module docstring for the port map.
        if self.sio == 2 and port == 0x10:          # 88-2SIO status, active high
            return (0x02 if not self.tx_busy else 0x00) | (0x01 if self.input_buf else 0x00)
        if self.sio == 1 and port == 0x00:          # 88-SIO status, active low
            return 0x7E | (0x80 if self.tx_busy else 0x00) | (0x00 if self.input_buf else 0x01)
        if (self.sio == 2 and port == 0x11) or (self.sio == 1 and port == 0x01):   # data in
            if self.input_buf:
                ch = self.input_buf[0]
                self.input_buf = self.input_buf[1:]
                return ch
            return 0
        if port == 0xFF:                            # sense switches: bit 0 selects the card
            return 0x01 if self.sio == 2 else 0x00
        return 0xFF

    def out_port(self, port, val):
        # OUT instruction: only the data port of the selected card matters.
        if (self.sio == 2 and port == 0x11) or (self.sio == 1 and port == 0x01):
            self.tx_busy = self.tx_delay            # transmitter busy for a few instructions
            ch = val & 0x7F
            if ch == 13:  # CR -> newline
                self.output_buf.append(10)
            elif ch >= 32 or ch == 10 or ch == 8:
                self.output_buf.append(ch)

    def step(self):
        # Execute one instruction (decoded by the if/elif chain below, grouped by opcode).
        if self.halted:
            return
        op = self.fetch()
        self.cycles += 1
        if self.tx_busy:
            self.tx_busy -= 1

        # NOP
        if op == 0x00: pass
        # LXI B,nn
        elif op == 0x01:
            nn = self.fetch16(); self.C = nn & 0xFF; self.B = (nn >> 8) & 0xFF
        # STAX B
        elif op == 0x02: self.wb(self.get_BC(), self.A)
        # INX B
        elif op == 0x03: self.set_BC((self.get_BC() + 1) & 0xFFFF)
        # INR B
        elif op == 0x04: self.B = self.set_flags((self.B + 1) & 0xFF)
        # DCR B
        elif op == 0x05: self.B = self.set_flags((self.B - 1) & 0xFF)
        # MVI B,n
        elif op == 0x06: self.B = self.fetch()
        # RLC
        elif op == 0x07:
            self.CYF = (self.A >> 7) & 1; self.A = ((self.A << 1) | self.CYF) & 0xFF
        # RRC
        elif op == 0x0F:
            self.CYF = self.A & 1; self.A = ((self.A >> 1) | (self.CYF << 7)) & 0xFF
        # RAL
        elif op == 0x17:
            old_cy = self.CYF; self.CYF = (self.A >> 7) & 1; self.A = ((self.A << 1) | old_cy) & 0xFF
        # RAR
        elif op == 0x1F:
            old_cy = self.CYF; self.CYF = self.A & 1; self.A = ((self.A >> 1) | (old_cy << 7)) & 0xFF
        # DAD B
        elif op == 0x09:
            r = self.get_HL() + self.get_BC()
            self.CYF = r > 0xFFFF; self.set_HL(r & 0xFFFF)
        # LDAX B
        elif op == 0x0A: self.A = self.rb(self.get_BC())
        # DCX B
        elif op == 0x0B: self.set_BC((self.get_BC() - 1) & 0xFFFF)
        # INR C
        elif op == 0x0C: self.C = self.set_flags((self.C + 1) & 0xFF)
        # DCR C
        elif op == 0x0D: self.C = self.set_flags((self.C - 1) & 0xFF)
        # MVI C,n
        elif op == 0x0E: self.C = self.fetch()
        # LXI D,nn
        elif op == 0x11:
            nn = self.fetch16(); self.E = nn & 0xFF; self.D = (nn >> 8) & 0xFF
        # STAX D
        elif op == 0x12: self.wb(self.get_DE(), self.A)
        # INX D
        elif op == 0x13: self.set_DE((self.get_DE() + 1) & 0xFFFF)
        # INR D
        elif op == 0x14: self.D = self.set_flags((self.D + 1) & 0xFF)
        # DCR D
        elif op == 0x15: self.D = self.set_flags((self.D - 1) & 0xFF)
        # MVI D,n
        elif op == 0x16: self.D = self.fetch()
        # RAL
        elif op == 0x17:
            new_cy = (self.A >> 7) & 1
            self.A = ((self.A << 1) | self.CYF) & 0xFF
            self.CYF = new_cy
        # DAD D
        elif op == 0x19:
            r = self.get_HL() + self.get_DE()
            self.CYF = r > 0xFFFF; self.set_HL(r & 0xFFFF)
        # LDAX D
        elif op == 0x1A: self.A = self.rb(self.get_DE())
        # DCX D
        elif op == 0x1B: self.set_DE((self.get_DE() - 1) & 0xFFFF)
        # INR E
        elif op == 0x1C: self.E = self.set_flags((self.E + 1) & 0xFF)
        # DCR E
        elif op == 0x1D: self.E = self.set_flags((self.E - 1) & 0xFF)
        # MVI E,n
        elif op == 0x1E: self.E = self.fetch()
        # RAR
        elif op == 0x1F:
            new_cy = self.A & 1
            self.A = ((self.A >> 1) | (self.CYF << 7)) & 0xFF
            self.CYF = new_cy
        # LXI H,nn
        elif op == 0x21:
            nn = self.fetch16(); self.L = nn & 0xFF; self.H = (nn >> 8) & 0xFF
        # SHLD addr
        elif op == 0x22:
            addr = self.fetch16(); self.wb(addr, self.L); self.wb(addr+1, self.H)
        # INX H
        elif op == 0x23: self.set_HL((self.get_HL() + 1) & 0xFFFF)
        # INR H
        elif op == 0x24: self.H = self.set_flags((self.H + 1) & 0xFF)
        # DCR H
        elif op == 0x25: self.H = self.set_flags((self.H - 1) & 0xFF)
        # MVI H,n
        elif op == 0x26: self.H = self.fetch()
        # DAA (approximate)
        elif op == 0x27:
            a = self.A
            if (a & 0xF) > 9 or self.ACF:
                a += 6; self.ACF = 1
            else:
                self.ACF = 0
            if (a >> 4) > 9 or self.CYF:
                a += 0x60; self.CYF = 1
            self.A = self.set_flags(a & 0xFF)
        # DAD H
        elif op == 0x29:
            r = self.get_HL() * 2
            self.CYF = r > 0xFFFF; self.set_HL(r & 0xFFFF)
        # LHLD addr
        elif op == 0x2A:
            addr = self.fetch16(); self.L = self.rb(addr); self.H = self.rb(addr+1)
        # DCX H
        elif op == 0x2B: self.set_HL((self.get_HL() - 1) & 0xFFFF)
        # INR L
        elif op == 0x2C: self.L = self.set_flags((self.L + 1) & 0xFF)
        # DCR L
        elif op == 0x2D: self.L = self.set_flags((self.L - 1) & 0xFF)
        # MVI L,n
        elif op == 0x2E: self.L = self.fetch()
        # CMA
        elif op == 0x2F: self.A = (~self.A) & 0xFF
        # LXI SP,nn
        elif op == 0x31: self.SP = self.fetch16()
        # STA addr
        elif op == 0x32: addr = self.fetch16(); self.wb(addr, self.A)
        # INX SP
        elif op == 0x33: self.SP = (self.SP + 1) & 0xFFFF
        # INR M
        elif op == 0x34: addr=self.get_HL(); self.wb(addr, self.set_flags((self.rb(addr)+1)&0xFF))
        # DCR M
        elif op == 0x35: addr=self.get_HL(); self.wb(addr, self.set_flags((self.rb(addr)-1)&0xFF))
        # MVI M,n
        elif op == 0x36: self.wb(self.get_HL(), self.fetch())
        # STC
        elif op == 0x37: self.CYF = 1
        # DAD SP
        elif op == 0x39:
            r = self.get_HL() + self.SP
            self.CYF = r > 0xFFFF; self.set_HL(r & 0xFFFF)
        # LDA addr
        elif op == 0x3A: self.A = self.rb(self.fetch16())
        # DCX SP
        elif op == 0x3B: self.SP = (self.SP - 1) & 0xFFFF
        # INR A
        elif op == 0x3C: self.A = self.set_flags((self.A + 1) & 0xFF)
        # DCR A
        elif op == 0x3D: self.A = self.set_flags((self.A - 1) & 0xFF)
        # MVI A,n
        elif op == 0x3E: self.A = self.fetch()
        # CMC
        elif op == 0x3F: self.CYF ^= 1
        # MOV r1,r2  (0x40-0x7F, except 0x76=HLT)
        elif 0x40 <= op <= 0x7F:
            if op == 0x76:
                self.halted = True
            else:
                dst = (op >> 3) & 7; src = op & 7
                self.set_reg(dst, self.get_reg(src))
        # ADD r
        elif 0x80 <= op <= 0x87:
            self.add_a(self.get_reg(op & 7))
        # ADC r
        elif 0x88 <= op <= 0x8F:
            self.add_a(self.get_reg(op & 7), self.CYF)
        # SUB r
        elif 0x90 <= op <= 0x97:
            self.sub_a(self.get_reg(op & 7))
        # SBB r
        elif 0x98 <= op <= 0x9F:
            self.sub_a(self.get_reg(op & 7), self.CYF)
        # ANA r
        elif 0xA0 <= op <= 0xA7:
            self.A = self.set_flags(self.A & self.get_reg(op & 7)); self.CYF = 0
        # XRA r
        elif 0xA8 <= op <= 0xAF:
            self.A = self.set_flags(self.A ^ self.get_reg(op & 7)); self.CYF = 0
        # ORA r
        elif 0xB0 <= op <= 0xB7:
            self.A = self.set_flags(self.A | self.get_reg(op & 7)); self.CYF = 0
        # CMP r
        elif 0xB8 <= op <= 0xBF:
            v = self.get_reg(op & 7)
            result = self.A - v
            self.ACF = (self.A & 0xF) < (v & 0xF)
            self.CYF = result < 0
            self.set_flags(result & 0xFF)
        # RNZ
        elif op == 0xC0:
            if not self.ZF: self.PC = self.pop()
        # POP B
        elif op == 0xC1:
            v = self.pop(); self.C = v & 0xFF; self.B = (v >> 8) & 0xFF
        # JNZ addr
        elif op == 0xC2:
            addr = self.fetch16()
            if not self.ZF: self.PC = addr
        # JMP addr
        elif op == 0xC3: self.PC = self.fetch16()
        # CNZ addr
        elif op == 0xC4:
            addr = self.fetch16()
            if not self.ZF: self.push(self.PC); self.PC = addr
        # PUSH B
        elif op == 0xC5: self.push(self.get_BC())
        # ADI n
        elif op == 0xC6: self.add_a(self.fetch())
        # RST 0
        elif op == 0xC7: self.push(self.PC); self.PC = 0x0000
        # RZ
        elif op == 0xC8:
            if self.ZF: self.PC = self.pop()
        # RET
        elif op == 0xC9: self.PC = self.pop()
        # JZ addr
        elif op == 0xCA:
            addr = self.fetch16()
            if self.ZF: self.PC = addr
        # CZ addr
        elif op == 0xCC:
            addr = self.fetch16()
            if self.ZF: self.push(self.PC); self.PC = addr
        # CALL addr
        elif op == 0xCD:
            addr = self.fetch16(); self.push(self.PC); self.PC = addr
        # ACI n
        elif op == 0xCE: self.add_a(self.fetch(), self.CYF)
        # RST 1
        elif op == 0xCF: self.push(self.PC); self.PC = 0x0008
        # RNC
        elif op == 0xD0:
            if not self.CYF: self.PC = self.pop()
        # POP D
        elif op == 0xD1:
            v = self.pop(); self.E = v & 0xFF; self.D = (v >> 8) & 0xFF
        # JNC addr
        elif op == 0xD2:
            addr = self.fetch16()
            if not self.CYF: self.PC = addr
        # OUT port
        elif op == 0xD3: self.out_port(self.fetch(), self.A)
        # CNC addr
        elif op == 0xD4:
            addr = self.fetch16()
            if not self.CYF: self.push(self.PC); self.PC = addr
        # PUSH D
        elif op == 0xD5: self.push(self.get_DE())
        # SUI n
        elif op == 0xD6: self.sub_a(self.fetch())
        # RST 2
        elif op == 0xD7: self.push(self.PC); self.PC = 0x0010
        # RC
        elif op == 0xD8:
            if self.CYF: self.PC = self.pop()
        # JC addr
        elif op == 0xDA:
            addr = self.fetch16()
            if self.CYF: self.PC = addr
        # IN port
        elif op == 0xDB: self.A = self.in_port(self.fetch())
        # CC addr
        elif op == 0xDC:
            addr = self.fetch16()
            if self.CYF: self.push(self.PC); self.PC = addr
        # SBI n
        elif op == 0xDE: self.sub_a(self.fetch(), self.CYF)
        # RST 3
        elif op == 0xDF: self.push(self.PC); self.PC = 0x0018
        # RPO
        elif op == 0xE0:
            if not self.PF: self.PC = self.pop()
        # POP H
        elif op == 0xE1:
            v = self.pop(); self.L = v & 0xFF; self.H = (v >> 8) & 0xFF
        # JPO addr
        elif op == 0xE2:
            addr = self.fetch16()
            if not self.PF: self.PC = addr
        # XTHL
        elif op == 0xE3:
            top = self.rw(self.SP)
            self.ww(self.SP, self.get_HL())
            self.set_HL(top)
        # CPO addr
        elif op == 0xE4:
            addr = self.fetch16()
            if not self.PF: self.push(self.PC); self.PC = addr
        # PUSH H
        elif op == 0xE5: self.push(self.get_HL())
        # ANI n
        elif op == 0xE6: self.A = self.set_flags(self.A & self.fetch()); self.CYF = 0
        # RST 4
        elif op == 0xE7: self.push(self.PC); self.PC = 0x0020
        # RPE
        elif op == 0xE8:
            if self.PF: self.PC = self.pop()
        # PCHL
        elif op == 0xE9: self.PC = self.get_HL()
        # JPE addr
        elif op == 0xEA:
            addr = self.fetch16()
            if self.PF: self.PC = addr
        # XCHG
        elif op == 0xEB:
            hl = self.get_HL(); de = self.get_DE()
            self.set_HL(de); self.set_DE(hl)
        # CPE addr
        elif op == 0xEC:
            addr = self.fetch16()
            if self.PF: self.push(self.PC); self.PC = addr
        # XRI n
        elif op == 0xEE: self.A = self.set_flags(self.A ^ self.fetch()); self.CYF = 0
        # RST 5
        elif op == 0xEF: self.push(self.PC); self.PC = 0x0028
        # RP
        elif op == 0xF0:
            if not self.SF: self.PC = self.pop()
        # POP PSW
        elif op == 0xF1:
            v = self.pop(); self.set_flags_from_byte(v & 0xFF); self.A = (v >> 8) & 0xFF
        # JP addr
        elif op == 0xF2:
            addr = self.fetch16()
            if not self.SF: self.PC = addr
        # DI
        elif op == 0xF3: pass  # disable interrupts (NOP in sim)
        # CP addr
        elif op == 0xF4:
            addr = self.fetch16()
            if not self.SF: self.push(self.PC); self.PC = addr
        # PUSH PSW
        elif op == 0xF5: self.push((self.A << 8) | self.get_flags_byte())
        # ORI n
        elif op == 0xF6: self.A = self.set_flags(self.A | self.fetch()); self.CYF = 0
        # RST 6
        elif op == 0xF7: self.push(self.PC); self.PC = 0x0030
        # RM
        elif op == 0xF8:
            if self.SF: self.PC = self.pop()
        # SPHL
        elif op == 0xF9: self.SP = self.get_HL()
        # JM addr
        elif op == 0xFA:
            addr = self.fetch16()
            if self.SF: self.PC = addr
        # EI
        elif op == 0xFB: pass  # enable interrupts (NOP in sim)
        # CM addr
        elif op == 0xFC:
            addr = self.fetch16()
            if self.SF: self.push(self.PC); self.PC = addr
        # CPI n
        elif op == 0xFE:
            v = self.fetch()
            result = self.A - v
            self.ACF = (self.A & 0xF) < (v & 0xF)
            self.CYF = result < 0
            self.set_flags(result & 0xFF)
        # RST 7
        elif op == 0xFF: self.push(self.PC); self.PC = 0x0038
        else:
            raise RuntimeError(f"Unimplemented opcode 0x{op:02X} at PC=0x{(self.PC-1) & 0xFFFF:04X}")

def run(binary_path, input_text, max_cycles=50_000_000, sio=2):
    """Boot binary_path, type input_text (newlines become CR), return the console output.
    Stops at max_cycles instructions, on HALT, or after 500000 silent instructions once the
    input is used up. Note: boot (with the prelude) needs ~8M instructions before the banner."""
    with open(binary_path, 'rb') as f:
        binary = f.read()
    cpu = CPU(binary, sio=sio)
    cpu.input_buf = input_text.encode('ascii') if isinstance(input_text, str) else input_text
    # CamelForth ends a line with CR (0Dh), so convert newlines.
    cpu.input_buf = cpu.input_buf.replace(b'\n', b'\r')
    if not cpu.input_buf.endswith(b'\r'):   # an unterminated last line would never be executed
        cpu.input_buf += b'\r'

    output_start = 0
    last_output_cycle = 0

    for _ in range(max_cycles):
        cpu.step()
        if cpu.halted:
            break
        # Check for new output
        if len(cpu.output_buf) > output_start:
            last_output_cycle = cpu.cycles
            output_start = len(cpu.output_buf)
        # If input exhausted and no output for a while, done
        if not cpu.input_buf and cpu.cycles - last_output_cycle > 500000:
            break

    return bytes(cpu.output_buf).decode('ascii', errors='replace')

if __name__ == '__main__':
    args = sys.argv[1:]
    sio = 1 if '--sio' in args else 2
    args = [a for a in args if a != '--sio']
    binary = args[0]
    text = sys.stdin.read() if len(args) < 2 else args[1]
    print(run(binary, text, sio=sio), end='')
