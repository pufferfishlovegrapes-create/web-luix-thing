// SPDX-License-Identifier: MIT
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import games from "../src/apps/games/index.ts";
import sober from "../src/apps/games/sober.ts";

Object.assign(globalThis, { __KW_WISP__: [] });
const { browserNetSpec } = await import("../src/net.ts");
const soberHelper = await readFile(
	new URL("../../guest/distro/debian/rootfs/usr/local/bin/kw-sober", import.meta.url),
	"utf8",
);
const debianBuild = await readFile(new URL("../../guest/distro/debian/build.sh", import.meta.url), "utf8");

test("the browser Games group exposes Sober only", () => {
	assert.deepEqual(games.apps.map((app) => app.id), ["sober"]);
});

test("Sober requires guest Vulkan for its graphics path", () => {
	assert.equal(sober.needs?.vk, true);
});

test("Sober delegates installation and launch to the Debian guest helper", () => {
	assert.deepEqual(sober.commands.slice(1), [
		"/usr/local/bin/kw-sober install",
		"/usr/local/bin/kw-sober run",
	]);
	assert.ok(sober.packages?.debian?.includes("flatpak"));
	assert.ok(sober.packages?.debian?.includes("dbus-daemon"));
});

test("the Debian guest helper installs Box64 and runs Flatpak with native /usr", () => {
	assert.match(soberHelper, /kw-binfmt --kw-install/);
	assert.match(soberHelper, /--usr-path=\/usr/);
	assert.match(soberHelper, /LD_LIBRARY_PATH=\$NATIVE_LIBRARY_PATH/);
	assert.match(soberHelper, /BOX64_LD_LIBRARY_PATH=\$BOX64_LIBRARY_PATH/);
	assert.match(soberHelper, /run\/parent\/usr/);
	assert.match(soberHelper, /dbus-run-session/);
	assert.match(debianBuild, /chmod 755 "\$stage\/usr\/local\/bin\/kw-sober"/);
});

test("the browser sends guest networking through Wisp without fetch routes", () => {
	assert.deepEqual(browserNetSpec({ enabled: true, servers: ["wss://proxy.example/"] }), {
		kind: "net",
		backend: { kind: "wisp", servers: ["wss://proxy.example/"] },
	});
});
