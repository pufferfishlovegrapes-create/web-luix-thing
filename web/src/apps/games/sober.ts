// SPDX-License-Identifier: MIT
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
// Sober is distributed as an x86_64-only Flatpak. Debian's guest helper
// prepares the ARM64/Box64 sandbox before launching it in the browser.
import type { TerminalApp } from "../types.ts";

const README = `Sober (an unofficial Roblox client) is available as an x86_64
Flatpak. This guest is AArch64, so Box64 translates the app; this is not an
x86_64 guest and is not supported by Sober's maintainers. Their ARM effort
ended in September 2026.

The guest's kw-sober helper installs Sober and prepares its launch environment.
It gives Flatpak the guest's native /usr, relocates the original x86_64 runtime
to /run/parent/usr, skips the incompatible ld.so.cache generation, and sets
separate native and x86_64 library search paths. This is handled by the guest
image, not by manual per-user runtime edits.

The Flatpak install downloads the app and its runtime. On first run, Sober
also downloads the Roblox Android app through its own network connection.
Both downloads use the guest's network and can fail if the Wisp proxy cannot
reach their services.

Sober's requirements include x86 SSE4.1/SSE4.2 and a Vulkan-capable GPU; it
may fall back to OpenGL. This launcher requires guest Vulkan, which renders
through the browser's WebGPU; it is unavailable if the browser cannot provide
that path. Sober's troubleshooting guide says virtual machines are unsupported
without GPU passthrough. This browser guest uses a virtual GPU, so it is
outside Sober's supported setup; graphics or x86 translation may fail even
when the app installs.
See https://vinegarhq.org/Sober/FAQ/ and
https://vinegarhq.org/Sober/Troubleshooting.html.

For launch logs, run Sober in a terminal and check
~/.var/app/org.vinegarhq.Sober/data/sober/sober_logs/.
Flatpak data and Sober settings are stored in this guest user's home.
`;

export default {
	id: "sober",
	title: "Sober",
	desc: "x86_64-only Roblox client via Box64 on ARM64; guest Vulkan required",
	icon: "S",
	colors: ["#7c3aed", "#312e81"],
	needs: { net: true, sound: true, wayland: true, vk: true },
	packages: { debian: ["flatpak", "dbus-daemon"] },
	files: { README },
	commands: [
		"cat README",
		"/usr/local/bin/kw-sober install",
		"/usr/local/bin/kw-sober run",
	],
} satisfies TerminalApp;
