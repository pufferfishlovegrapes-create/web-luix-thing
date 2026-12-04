// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
//! Reference execution loop for the initial x86-64 instruction subset.

const std = @import("std");
const core = @import("../cpu/core.zig");
const kwemu = @import("../emu/kwemu.zig");
const decode = @import("decode.zig");
const state = @import("state.zig");

pub const Regs = state.Regs;
const Cpu = kwemu.Cpu;
const Insn = decode.Insn;
const Op = decode.Op;
const Width = decode.Width;

const arithmetic_flags = state.cf | state.pf | state.af | state.zf | state.sf | state.of;

fn mask(width: Width) u64 {
    const bits = @intFromEnum(width);
    return if (bits == 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(bits)) - 1;
}

fn readReg(regs: *const Regs, id: u4, width: Width) u64 {
    return regs.gpr[id] & mask(width);
}

fn writeReg(regs: *Regs, id: u4, width: Width, value: u64) void {
    switch (width) {
        .w16 => regs.gpr[id] = (regs.gpr[id] & 0xffff_ffff_ffff_0000) | (value & 0xffff),
        .w32 => regs.gpr[id] = value & 0xffff_ffff,
        .w64 => regs.gpr[id] = value,
    }
}

fn parity(value: u64) bool {
    return @popCount(@as(u8, @truncate(value))) & 1 == 0;
}

fn setResultFlags(regs: *Regs, width: Width, value: u64, carry: bool, auxiliary: bool, overflow: bool, logical: bool) void {
    const bits = @intFromEnum(width);
    const sign = @as(u64, 1) << @intCast(bits - 1);
    var flags: u64 = 0;
    if (value == 0) flags |= state.zf;
    if (value & sign != 0) flags |= state.sf;
    if (parity(value)) flags |= state.pf;
    if (carry) flags |= state.cf;
    if (!logical and auxiliary) flags |= state.af;
    if (overflow) flags |= state.of;
    regs.rflags = (regs.rflags & ~arithmetic_flags) | flags | 2;
}

fn arithmetic(regs: *Regs, op: Op, width: Width, a0: u64, b0: u64) u64 {
    const m = mask(width);
    const bits = @intFromEnum(width);
    const sign = @as(u64, 1) << @intCast(bits - 1);
    const a = a0 & m;
    const b = b0 & m;
    const logical = switch (op) {
        .xor_rr, .and_rr, .or_rr, .test_rr, .xor_imm, .and_imm, .or_imm => true,
        else => false,
    };
    const subtract = switch (op) {
        .sub_rr, .cmp_rr, .sub_imm, .cmp_imm => true,
        else => false,
    };
    const result = if (subtract) (a -% b) & m else switch (op) {
        .xor_rr, .xor_imm => a ^ b,
        .and_rr, .and_imm, .test_rr => a & b,
        .or_rr, .or_imm => a | b,
        else => (a +% b) & m,
    };
    const carry = if (logical)
        false
    else if (subtract)
        a < b
    else if (bits == 64)
        result < a
    else
        a + b > m;
    const auxiliary = (a ^ b ^ result) & 0x10 != 0;
    const overflow = if (logical) false else if (subtract)
        ((a ^ b) & (a ^ result) & sign) != 0
    else
        (~(a ^ b) & (a ^ result) & sign) != 0;
    setResultFlags(regs, width, result, carry, auxiliary, overflow, logical);
    return result;
}

fn condition(flags: u64, cc: u4) bool {
    const carry = flags & state.cf != 0;
    const parity_flag = flags & state.pf != 0;
    const zero = flags & state.zf != 0;
    const sign = flags & state.sf != 0;
    const overflow = flags & state.of != 0;
    return switch (cc) {
        0x0 => overflow,
        0x1 => !overflow,
        0x2 => carry,
        0x3 => !carry,
        0x4 => zero,
        0x5 => !zero,
        0x6 => carry or zero,
        0x7 => !carry and !zero,
        0x8 => sign,
        0x9 => !sign,
        0xa => parity_flag,
        0xb => !parity_flag,
        0xc => sign != overflow,
        0xd => sign == overflow,
        0xe => zero or sign != overflow,
        0xf => !zero and sign == overflow,
    };
}

fn event(cpu: *Cpu, kind: core.Kind, access: u32, addr: u64, insn: u64) u32 {
    cpu.ev = .{ .kind = @intFromEnum(kind), .access = access, .addr = addr, .insn = insn };
    return @intFromEnum(kind);
}

fn push(cpu: *Cpu, regs: *Regs, width: Width, value: u64) core.Error!void {
    const n: u64 = @intFromEnum(width) / 8;
    const next = regs.gpr[4] -% n;
    if (width == .w16) {
        try cpu.store(u16, next, @truncate(value));
    } else {
        try cpu.store(u64, next, value);
    }
    regs.gpr[4] = next;
}

fn pop(cpu: *Cpu, regs: *Regs, width: Width) core.Error!u64 {
    const addr = regs.gpr[4];
    const value = if (width == .w16)
        @as(u64, try cpu.load(u16, addr))
    else
        try cpu.load(u64, addr);
    regs.gpr[4] +%= @intFromEnum(width) / 8;
    return value;
}

fn execute(cpu: *Cpu, regs: *Regs, insn: Insn) core.Error!core.Exit {
    const h = &cpu.priv.hart;
    switch (insn.op) {
        .illegal => {
            h.trap = .illegal;
            h.trap_val = insn.raw;
            return .trap;
        },
        .nop => return .next,
        .mov_imm => writeReg(regs, insn.dst, insn.width, insn.imm),
        .mov_rr => writeReg(regs, insn.dst, insn.width, readReg(regs, insn.src, insn.width)),
        .add_rr, .sub_rr, .xor_rr, .and_rr, .or_rr, .cmp_rr, .test_rr => {
            const a = readReg(regs, insn.dst, insn.width);
            const b = readReg(regs, insn.src, insn.width);
            const result = arithmetic(regs, insn.op, insn.width, a, b);
            if (insn.op != .cmp_rr and insn.op != .test_rr) writeReg(regs, insn.dst, insn.width, result);
        },
        .add_imm, .sub_imm, .xor_imm, .and_imm, .or_imm, .cmp_imm => {
            const a = readReg(regs, insn.dst, insn.width);
            const result = arithmetic(regs, insn.op, insn.width, a, insn.imm);
            if (insn.op != .cmp_imm) writeReg(regs, insn.dst, insn.width, result);
        },
        .jmp => {
            regs.rip = regs.rip +% insn.len +% insn.imm;
            return .jump;
        },
        .jcc => {
            if (condition(regs.rflags, insn.cc)) {
                regs.rip = regs.rip +% insn.len +% insn.imm;
                return .jump;
            }
        },
        .call => {
            const return_pc = regs.rip +% insn.len;
            try push(cpu, regs, .w64, return_pc);
            regs.rip = return_pc +% insn.imm;
            return .jump;
        },
        .ret => {
            if (insn.width != .w64) {
                h.trap = .illegal;
                h.trap_val = insn.raw;
                return .trap;
            }
            const target = try pop(cpu, regs, .w64);
            regs.gpr[4] +%= insn.imm;
            regs.rip = target;
            return .jump;
        },
        .syscall => {
            regs.gpr[1] = regs.rip +% insn.len;
            regs.gpr[11] = regs.rflags;
            h.trap = .syscall;
            return .trap;
        },
        .int3 => {
            h.trap = .breakpoint;
            h.trap_val = insn.raw;
            return .trap;
        },
        .push_reg => try push(cpu, regs, insn.width, readReg(regs, insn.src, insn.width)),
        .pop_reg => {
            const value = try pop(cpu, regs, insn.width);
            writeReg(regs, insn.dst, insn.width, value);
        },
        .push_imm => try push(cpu, regs, insn.width, insn.imm),
    }
    return .next;
}

/// One reference interpreter pass through the shared kwemu MMU.
pub fn runRef(cpu: *Cpu, regs: *Regs) u32 {
    const start = cpu.budget;
    var left = start;
    defer {
        cpu.budget = left;
        cpu.icount +%= start - left;
    }
    const irq = cpu.irq_pending;
    if (irq) |p| if (p.* != 0) return event(cpu, .interrupt, 0, 0, 0);

    var since_poll: u32 = 0;
    while (true) {
        if (left == 0) return event(cpu, .budget, 0, 0, 0);
        const insn = decode.decode(cpu, regs.rip) catch {
            return event(cpu, .fault, cpu.priv.fault_access, cpu.priv.fault_addr, 0);
        };
        const exit = execute(cpu, regs, insn) catch {
            return event(cpu, .fault, cpu.priv.fault_access, cpu.priv.fault_addr, 0);
        };
        switch (exit) {
            .next => {
                regs.rip +%= insn.len;
                left -= 1;
                since_poll += 1;
                if (since_poll < 64) continue;
            },
            .jump => {
                left -= 1;
            },
            .trap => return switch (cpu.priv.hart.trap) {
                .syscall => blk: {
                    regs.rip +%= insn.len;
                    left -= 1;
                    break :blk event(cpu, .syscall, 0, 0, 0);
                },
                .breakpoint => event(cpu, .breakpoint, 0, regs.rip, cpu.priv.hart.trap_val),
                else => event(cpu, .illegal, 0, regs.rip, cpu.priv.hart.trap_val),
            },
        }
        since_poll = 0;
        if (irq) |p| if (p.* != 0) return event(cpu, .interrupt, 0, 0, 0);
    }
}
