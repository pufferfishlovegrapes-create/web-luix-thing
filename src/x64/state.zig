// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
//! x86-64 user-mode register state.

const std = @import("std");

pub const Regs = extern struct {
    /// RAX, RCX, RDX, RBX, RSP, RBP, RSI, RDI, R8..R15.
    gpr: [16]u64 = @splat(0),
    rip: u64 = 0,
    rflags: u64 = 2,
    fsbase: u64 = 0,
    gsbase: u64 = 0,
    xmm: [16]u128 align(16) = @splat(0),
};

pub const cf: u64 = 1 << 0;
pub const pf: u64 = 1 << 2;
pub const af: u64 = 1 << 4;
pub const zf: u64 = 1 << 6;
pub const sf: u64 = 1 << 7;
pub const of: u64 = 1 << 11;

comptime {
    std.debug.assert(@alignOf(Regs) == 16);
}
