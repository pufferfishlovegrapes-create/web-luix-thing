// SPDX-License-Identifier: MIT
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
// Sober is distributed as an x86_64-only Flatpak. Debian's binfmt setup
// runs its x86_64 executables through Box64; Wayland windows are shown in
// the browser through the existing guest display relay.
import type { TerminalApp } from "../types.ts";

const NATIVE_LIBRARY_PATH = "/usr/lib/aarch64-linux-gnu:/lib/aarch64-linux-gnu:/usr/lib:/lib";
const BOX64_LIBRARY_PATH = [
	"/run/parent/usr/lib/x86_64-linux-gnu",
	"/run/parent/usr/lib",
	"/run/parent/usr/lib64",
	"/app/lib/x86_64-linux-gnu",
	"/app/lib",
].join(":");

const README = `Sober (an unofficial Roblox client) is available as an x86_64
Flatpak. This guest is AArch64, so Box64 translates the app; this is not an
x86_64 guest and is not supported by Sober's maintainers. Their ARM effort
ended in September 2026.

The Flatpak install downloads the app and its runtime. On first run, Sober
also downloads the Roblox Android app through its own network connection.
Both downloads use the guest's network and can fail if the Wisp proxy cannot
reach their services.
The installer uses a temporary D-Bus session for Flatpak's parental-controls
check because this guest has no system bus.

The launcher gives Flatpak the guest's native /usr with --usr-path=/usr.
Flatpak then keeps the original x86_64 runtime at /run/parent/usr and skips
its ld.so.cache regeneration. This also makes /bin/sh and /usr/bin/box64
resolve to native AArch64 executables inside the sandbox, avoiding recursive
binfmt handling. LD_LIBRARY_PATH is restricted to native AArch64 libraries,
while BOX64_LD_LIBRARY_PATH points Box64 at the relocated x86_64 runtime and
the app's libraries.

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
		"flatpak remote-add --user --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo",
		`dbus-run-session -- sh -c 'export DBUS_SYSTEM_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS"; exec flatpak install --user --noninteractive --arch=x86_64 flathub org.vinegarhq.Sober'`,
		"/usr/local/libexec/kw-binfmt --kw-install \"$(flatpak info --show-location --user org.vinegarhq.Sober)/files/bin/sober\"",
		`PATH=/usr/sbin:/sbin:$PATH dbus-run-session -- flatpak run --user --arch=x86_64 --usr-path=/usr --env=LD_LIBRARY_PATH=${NATIVE_LIBRARY_PATH} --env=BOX64_LD_LIBRARY_PATH=${BOX64_LIBRARY_PATH} org.vinegarhq.Sober`,
	],
} satisfies TerminalApp;
