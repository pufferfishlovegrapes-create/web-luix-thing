// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
//! Variable-length instruction decoding for the initial x86-64 interpreter.

const core = @import("../cpu/core.zig");
const kwemu = @import("../emu/kwemu.zig");

pub const Width = enum(u8) { w16 = 16, w32 = 32, w64 = 64 };

pub const Op = enum {
    illegal,
    nop,
    mov_imm,
    mov_rr,
    add_rr,
    sub_rr,
    xor_rr,
    and_rr,
    or_rr,
    cmp_rr,
    test_rr,
    add_imm,
    sub_imm,
    xor_imm,
    and_imm,
    or_imm,
    cmp_imm,
    jmp,
    jcc,
    call,
    ret,
    syscall,
    int3,
    push_reg,
    pop_reg,
    push_imm,
};

pub const Insn = struct {
    op: Op = .illegal,
    width: Width = .w64,
    len: u4 = 1,
    raw: u64 = 0,
    dst: u4 = 0,
    src: u4 = 0,
    cc: u4 = 0,
    imm: u64 = 0,
};

const DecodeError = core.Error || error{InvalidEncoding};

fn regId(low: u8, rex: u8, extension: u8) u4 {
    return @intCast((low & 7) | (if (rex & extension != 0) @as(u8, 8) else 0));
}

fn signExtend(value: u64, bits: u7) u64 {
    const shift: u6 = @intCast(64 - @as(u32, bits));
    return @bitCast(@as(i64, @bitCast(value << shift)) >> shift);
}

const Decoder = struct {
    cpu: *kwemu.Cpu,
    pc: u64,
    len: u4 = 0,
    raw: u64 = 0,

    fn byte(d: *Decoder) DecodeError!u8 {
        if (d.len == 15) return error.InvalidEncoding;
        const b = try d.cpu.fetchByte(d.pc +% d.len);
        if (d.len < 8) d.raw |= @as(u64, b) << @intCast(@as(u32, d.len) * 8);
        d.len += 1;
        return b;
    }

    fn unsigned(d: *Decoder, n: u4) DecodeError!u64 {
        var value: u64 = 0;
        for (0..n) |i| value |= @as(u64, try d.byte()) << @intCast(i * 8);
        return value;
    }

    fn signed(d: *Decoder, n: u4) DecodeError!u64 {
        const bits: u7 = @intCast(@as(u7, n) * 8);
        return signExtend(try d.unsigned(n), bits);
    }

    fn invalid(d: Decoder) Insn {
        return .{ .len = @max(d.len, 1), .raw = d.raw };
    }

    fn finish(d: Decoder, op: Op, width: Width) Insn {
        return .{ .op = op, .width = width, .len = @max(d.len, 1), .raw = d.raw };
    }

    fn parse(d: *Decoder) DecodeError!Insn {
        var operand16 = false;
        var rex: u8 = 0;
        var opcode: u8 = undefined;
        while (true) {
            const b = try d.byte();
            if (b == 0x66) {
                operand16 = true;
                rex = 0;
            } else if (b >= 0x40 and b <= 0x4f) {
                rex = b;
            } else {
                opcode = b;
                break;
            }
        }
        const width: Width = if (rex & 8 != 0) .w64 else if (operand16) .w16 else .w32;

        if (opcode == 0x90 and rex & 1 == 0) return d.finish(.nop, width);
        if (opcode >= 0xb8 and opcode <= 0xbf) {
            const reg = regId(opcode - 0xb8, rex, 1);
            const imm = try d.unsigned(if (width == .w64) 8 else if (width == .w16) 2 else 4);
            var insn = d.finish(.mov_imm, width);
            insn.dst = reg;
            insn.imm = imm;
            return insn;
        }
        if (opcode >= 0x50 and opcode <= 0x57) {
            var insn = d.finish(.push_reg, if (operand16) .w16 else .w64);
            insn.src = regId(opcode - 0x50, rex, 1);
            return insn;
        }
        if (opcode >= 0x58 and opcode <= 0x5f) {
            var insn = d.finish(.pop_reg, if (operand16) .w16 else .w64);
            insn.dst = regId(opcode - 0x58, rex, 1);
            return insn;
        }
        if (opcode >= 0x70 and opcode <= 0x7f) {
            var insn = d.finish(.jcc, width);
            insn.cc = @intCast(opcode & 0xf);
            insn.imm = try d.signed(1);
            insn.len = d.len;
            insn.raw = d.raw;
            return insn;
        }
        if (opcode == 0xeb or opcode == 0xe9 or opcode == 0xe8) {
            const op: Op = switch (opcode) {
                0xeb, 0xe9 => .jmp,
                else => .call,
            };
            const disp = try d.signed(if (opcode == 0xeb) 1 else 4);
            var insn = d.finish(op, width);
            insn.imm = disp;
            return insn;
        }
        if (opcode == 0xc3 or opcode == 0xc2) {
            var insn = d.finish(.ret, if (operand16) .w16 else .w64);
            if (opcode == 0xc2) insn.imm = try d.unsigned(2);
            insn.len = d.len;
            insn.raw = d.raw;
            return insn;
        }
        if (opcode == 0x68 or opcode == 0x6a) {
            var insn = d.finish(.push_imm, if (operand16) .w16 else .w64);
            insn.imm = if (opcode == 0x6a)
                try d.signed(1)
            else if (operand16)
                try d.unsigned(2)
            else
                try d.signed(4);
            insn.len = d.len;
            insn.raw = d.raw;
            return insn;
        }
        if (opcode == 0xcc) return d.finish(.int3, width);
        if (opcode == 0x05 or opcode == 0x0d or opcode == 0x25 or opcode == 0x2d or opcode == 0x35 or opcode == 0x3d) {
            const op: Op = switch (opcode) {
                0x05 => .add_imm,
                0x0d => .or_imm,
                0x25 => .and_imm,
                0x2d => .sub_imm,
                0x35 => .xor_imm,
                0x3d => .cmp_imm,
                else => unreachable,
            };
            var insn = d.finish(op, width);
            insn.dst = 0;
            insn.imm = if (width == .w64) try d.signed(4) else try d.unsigned(if (width == .w16) 2 else 4);
            insn.len = d.len;
            insn.raw = d.raw;
            return insn;
        }
        if (opcode == 0x81 or opcode == 0x83) {
            const modrm = try d.byte();
            if (modrm >> 6 != 3) return error.InvalidEncoding;
            const ext = (modrm >> 3) & 7;
            const op: Op = switch (ext) {
                0 => .add_imm,
                1 => .or_imm,
                4 => .and_imm,
                5 => .sub_imm,
                6 => .xor_imm,
                7 => .cmp_imm,
                else => return error.InvalidEncoding,
            };
            var insn = d.finish(op, width);
            insn.dst = regId(modrm, rex, 1);
            insn.imm = if (opcode == 0x83)
                try d.signed(1)
            else if (width == .w64)
                try d.signed(4)
            else
                try d.unsigned(if (width == .w16) 2 else 4);
            insn.len = d.len;
            insn.raw = d.raw;
            return insn;
        }
        if (opcode == 0xc7) {
            const modrm = try d.byte();
            if (modrm >> 6 != 3 or (modrm >> 3) & 7 != 0) return error.InvalidEncoding;
            var insn = d.finish(.mov_imm, width);
            insn.dst = regId(modrm, rex, 1);
            insn.imm = if (width == .w64) try d.signed(4) else try d.unsigned(if (width == .w16) 2 else 4);
            insn.len = d.len;
            insn.raw = d.raw;
            return insn;
        }
        if (opcode == 0x01 or opcode == 0x03 or opcode == 0x09 or opcode == 0x0b or
            opcode == 0x21 or opcode == 0x23 or opcode == 0x29 or opcode == 0x2b or
            opcode == 0x31 or opcode == 0x33 or opcode == 0x39 or opcode == 0x3b or
            opcode == 0x85 or opcode == 0x89 or opcode == 0x8b)
        {
            const modrm = try d.byte();
            if (modrm >> 6 != 3) return error.InvalidEncoding;
            const rm = regId(modrm, rex, 1);
            const reg = regId(modrm >> 3, rex, 4);
            const reverse = opcode & 2 != 0;
            const op: Op = switch (opcode & 0xfc) {
                0x00 => .add_rr,
                0x08 => .or_rr,
                0x20 => .and_rr,
                0x28 => .sub_rr,
                0x30 => .xor_rr,
                0x38 => .cmp_rr,
                0x84 => .test_rr,
                0x88 => .mov_rr,
                else => return error.InvalidEncoding,
            };
            var insn = d.finish(op, width);
            if (op == .test_rr) {
                insn.dst = rm;
                insn.src = reg;
            } else {
                insn.dst = if (reverse) reg else rm;
                insn.src = if (reverse) rm else reg;
            }
            return insn;
        }
        if (opcode == 0x0f) {
            const second = try d.byte();
            if (second == 0x05) return d.finish(.syscall, width);
            if (second >= 0x80 and second <= 0x8f) {
                var insn = d.finish(.jcc, width);
                insn.cc = @intCast(second & 0xf);
                insn.imm = try d.signed(4);
                insn.len = d.len;
                insn.raw = d.raw;
                return insn;
            }
        }
        return d.invalid();
    }
};

pub fn decode(cpu: *kwemu.Cpu, pc: u64) core.Error!Insn {
    var d = Decoder{ .cpu = cpu, .pc = pc };
    return d.parse() catch |err| switch (err) {
        error.PageFault => return error.PageFault,
        error.InvalidEncoding => d.invalid(),
    };
}
