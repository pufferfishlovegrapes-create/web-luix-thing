// SPDX-License-Identifier: GPL-2.0-or-later
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
//! Native unit-test root for the x86-64 reference interpreter.

test {
    _ = @import("x64/tests.zig");
}
