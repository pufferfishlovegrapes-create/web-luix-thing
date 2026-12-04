// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
//! Tests for the initial x86-64 decoder and reference interpreter.

const std = @import("std");
const t = std.testing;
const decode = @import("decode.zig");
const run = @import("run.zig");
const state = @import("state.zig");
const memory = @import("../a64/machine.zig");

const Machine = struct {
    backing: memory.Machine,
    regs: run.Regs = .{},

    fn init(allocator: std.mem.Allocator) !Machine {
        return .{ .backing = try memory.Machine.init(allocator) };
    }

    fn deinit(m: *Machine) void {
        m.backing.deinit();
    }

    fn code(m: *Machine, address: u64, bytes: []const u8) void {
        m.backing.code(address, &.{});
        @memcpy(m.backing.at(address)[0..bytes.len], bytes);
        m.regs.rip = address;
    }

    fn runRef(m: *Machine, budget: u64) u32 {
        m.backing.cpu.budget = budget;
        return run.runRef(m.backing.cpu, &m.regs);
    }
};

test "x64 decoder: REX, operand-size override, and immediate lengths" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    m.code(0x10000, &.{ 0x49, 0xb8, 0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11 });

    const mov = try decode.decode(m.backing.cpu, m.regs.rip);
    try t.expectEqual(decode.Op.mov_imm, mov.op);
    try t.expectEqual(decode.Width.w64, mov.width);
    try t.expectEqual(@as(u4, 8), mov.dst);
    try t.expectEqual(@as(u64, 0x1122_3344_5566_7788), mov.imm);
    try t.expectEqual(@as(u4, 10), mov.len);

    m.code(0x11000, &.{ 0x48, 0x66, 0xb8, 0x34, 0x12 });
    const overridden = try decode.decode(m.backing.cpu, m.regs.rip);
    try t.expectEqual(decode.Width.w16, overridden.width);
    try t.expectEqual(@as(u64, 0x1234), overridden.imm);
    try t.expectEqual(@as(u4, 5), overridden.len);
}

test "x64 decoder: instructions longer than 15 bytes are illegal" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    var bytes = [_]u8{0} ** 19;
    @memset(bytes[0..14], 0x66);
    const tail = [_]u8{ 0xb8, 1, 0, 0, 0 };
    @memcpy(bytes[14..], &tail);
    m.code(0x10000, &bytes);
    const insn = try decode.decode(m.backing.cpu, m.regs.rip);
    try t.expectEqual(decode.Op.illegal, insn.op);
    try t.expectEqual(@as(u4, 15), insn.len);
}

test "x64 run: arithmetic flags, syscall retirement, and exact budget" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    m.code(0x10000, &.{
        0x48, 0xb8, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f, // mov rax, 0x7fff...
        0x48, 0x83, 0xc0, 0x01, // add rax, 1
        0x0f, 0x05, // syscall
    });

    try t.expectEqual(@as(u32, memory.EV_SYSCALL), m.runRef(20));
    try t.expectEqual(@as(u64, 0x8000_0000_0000_0000), m.regs.gpr[0]);
    try t.expect(m.regs.rflags & state.of != 0);
    try t.expect(m.regs.rflags & state.sf != 0);
    try t.expect(m.regs.rflags & state.cf == 0);
    try t.expect(m.regs.rflags & state.zf == 0);
    try t.expectEqual(@as(u64, 0x10010), m.regs.gpr[1]); // SYSCALL saves next RIP in RCX
    try t.expectEqual(m.regs.rflags, m.regs.gpr[11]); // and user RFLAGS in R11
    try t.expectEqual(@as(u64, 0x10010), m.regs.rip);
    try t.expectEqual(@as(u64, 3), m.backing.cpu.icount);
    try t.expectEqual(@as(u64, 17), m.backing.cpu.budget);
}

test "x64 run: conditional branches, call and return" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    m.code(0x10000, &.{
        0x48, 0x83, 0xf8, 0x00, // cmp rax, 0
        0x74, 0x05, // jz over mov eax, 1
        0xb8, 0x01,
        0x00, 0x00,
        0x00, 0x0f,
        0x05,
    });
    try t.expectEqual(@as(u32, memory.EV_SYSCALL), m.runRef(10));
    try t.expectEqual(@as(u64, 0), m.regs.gpr[0]);
    try t.expectEqual(@as(u64, 0x1000d), m.regs.rip);
    try t.expectEqual(@as(u64, 3), m.backing.cpu.icount);

    m.backing.mapData(0x20000, 1);
    m.regs.gpr[4] = 0x21000;
    m.code(0x11000, &.{ 0xe8, 0x02, 0, 0, 0, 0x0f, 0x05, 0xc3 }); // call ret; syscall
    try t.expectEqual(@as(u32, memory.EV_SYSCALL), m.runRef(10));
    try t.expectEqual(@as(u64, 0x11007), m.regs.rip);
    try t.expectEqual(@as(u64, 0x21000), m.regs.gpr[4]);
    try t.expectEqual(@as(u64, 6), m.backing.cpu.icount);
}

test "x64 run: page-straddling instruction fetch faults precisely" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    m.code(0x10000, &.{0x90});
    m.backing.at(0x10000)[0xfff] = 0x48; // REX.W at the last executable byte
    m.regs.rip = 0x10fff;

    try t.expectEqual(@as(u32, memory.EV_FAULT), m.runRef(1));
    try t.expectEqual(@as(u64, 0x10fff), m.regs.rip);
    try t.expectEqual(@as(u32, 2), m.backing.cpu.ev.access);
    try t.expectEqual(@as(u64, 0x11000), m.backing.cpu.ev.addr);
    try t.expectEqual(@as(u64, 0), m.backing.cpu.icount);
}

test "x64 run: illegal memory form and precise call stack fault" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    m.code(0x10000, &.{ 0x48, 0x8b, 0x00 }); // unsupported memory-form mov
    try t.expectEqual(@as(u32, memory.EV_ILLEGAL), m.runRef(10));
    try t.expectEqual(@as(u64, 0x10000), m.regs.rip);
    try t.expectEqual(@as(u64, 0x8b48), m.backing.cpu.ev.insn);
    try t.expectEqual(@as(u64, 0), m.backing.cpu.icount);

    m.backing.mapData(0x20000, 1);
    m.regs.gpr[4] = 0x30000;
    m.code(0x11000, &.{ 0xe8, 0, 0, 0, 0 }); // call pushes to unmapped stack
    try t.expectEqual(@as(u32, memory.EV_FAULT), m.runRef(10));
    try t.expectEqual(@as(u64, 0x11000), m.regs.rip);
    try t.expectEqual(@as(u64, 0x30000), m.regs.gpr[4]);
    try t.expectEqual(@as(u32, 1), m.backing.cpu.ev.access);
    try t.expectEqual(@as(u64, 0), m.backing.cpu.icount);
}

test "x64 run: short backward branch stops at exact budget" {
    var m = try Machine.init(t.allocator);
    defer m.deinit();
    m.code(0x10000, &.{ 0xeb, 0xfe }); // jmp $
    try t.expectEqual(@as(u32, memory.EV_BUDGET), m.runRef(5));
    try t.expectEqual(@as(u64, 0x10000), m.regs.rip);
    try t.expectEqual(@as(u64, 5), m.backing.cpu.icount);
    try t.expectEqual(@as(u64, 0), m.backing.cpu.budget);
}
