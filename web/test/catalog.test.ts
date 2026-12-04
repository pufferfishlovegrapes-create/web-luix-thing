// SPDX-License-Identifier: MIT
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
import assert from "node:assert/strict";
import { test } from "node:test";
import games from "../src/apps/games/index.ts";
import sober from "../src/apps/games/sober.ts";

Object.assign(globalThis, { __KW_WISP__: [] });
const { browserNetSpec } = await import("../src/net.ts");

test("the browser Games group exposes Sober only", () => {
	assert.deepEqual(games.apps.map((app) => app.id), ["sober"]);
});

test("Sober requires guest Vulkan for its graphics path", () => {
	assert.equal(sober.needs?.vk, true);
});

test("Sober installs its x86 emulator before starting the Flatpak sandbox", () => {
	const install = sober.commands.findIndex((command) =>
		command.includes("dbus-run-session -- sh -c") &&
		command.includes("DBUS_SYSTEM_BUS_ADDRESS") &&
		command.includes("exec flatpak install --user"),
	);
	const emulator = sober.commands.findIndex((command) => command.includes("kw-binfmt --kw-install"));
	const launch = sober.commands.findIndex((command) => command.includes("flatpak run "));
	assert.ok(install >= 0 && install < emulator && emulator < launch);
	assert.ok(sober.packages?.debian?.includes("dbus-daemon"));
	assert.ok(sober.commands[launch]?.startsWith("PATH=/usr/sbin:/sbin:$PATH dbus-run-session"));
});

test("the browser sends guest networking through Wisp without fetch routes", () => {
	assert.deepEqual(browserNetSpec({ enabled: true, servers: ["wss://proxy.example/"] }), {
		kind: "net",
		backend: { kind: "wisp", servers: ["wss://proxy.example/"] },
	});
});
