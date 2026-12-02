// SPDX-License-Identifier: MIT
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
import { createHash } from "node:crypto";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { bundleInfo } from "../guest/tools/distros-json.mjs";

const repo = "pithings/unkernel";
const github = "https://github.com";
const api = "https://api.github.com";
const ua = { "user-agent": "unkernel-docker-build" };
const out = process.argv[2];
const requestedTag = process.argv[3] || undefined;
if (!out) throw new Error("usage: node docker/download-release.mjs <output-dir> [release-tag]");

const headers = { ...ua, accept: "application/vnd.github+json" };
if (process.env.GITHUB_TOKEN) headers.authorization = `Bearer ${process.env.GITHUB_TOKEN}`;

async function releaseTag() {
	const endpoint = `${api}/repos/${repo}/releases/${requestedTag ? `tags/${encodeURIComponent(requestedTag)}` : "latest"}`;
	const response = await fetch(endpoint, { headers });
	if (response.ok) {
		const release = await response.json();
		return { tag: release.tag_name, assets: new Map(release.assets.map((asset) => [asset.name, asset])) };
	}
	if (requestedTag && response.status === 404) throw new Error(`GitHub release ${requestedTag} does not exist`);

	const latest = requestedTag ? null : await fetch(`${github}/${repo}/releases/latest`, { headers: ua, redirect: "manual" });
	const tag = requestedTag ?? decodeURIComponent(/\/releases\/tag\/([^/?#]+)/.exec(latest.headers.get("location") ?? "")?.[1] ?? "");
	if (!tag) throw new Error(`Could not resolve latest release: GitHub API returned ${response.status}`);
	console.warn(`GitHub release API returned ${response.status}; using the release download URLs for ${tag}`);
	return { tag, assets: null };
}

function safeFile(name) {
	if (typeof name !== "string" || !/^[a-z0-9][a-z0-9.-]*$/.test(name)) {
		throw new Error(`Invalid release asset filename: ${JSON.stringify(name)}`);
	}
	return name;
}

const digest = (bytes) => createHash("sha256").update(bytes).digest("hex");
const { tag, assets } = await releaseTag();
const baseUrl = `${github}/${repo}/releases/download/${encodeURIComponent(tag)}`;

async function download(file, expected = {}) {
	safeFile(file);
	const asset = assets?.get(file);
	if (assets && !asset) throw new Error(`Release ${tag} has no ${file}`);
	const response = await fetch(asset?.browser_download_url ?? `${baseUrl}/${encodeURIComponent(file)}`, { headers: ua });
	if (!response.ok) throw new Error(`Release ${tag}: ${file}: ${response.status} ${response.statusText}`);
	const bytes = Buffer.from(await response.arrayBuffer());
	const sum = digest(bytes);
	const apiDigest = asset?.digest?.replace(/^sha256:/, "");
	if ((expected.sha256 && sum !== expected.sha256) || (apiDigest && sum !== apiDigest)) {
		throw new Error(`Release ${tag}: ${file}: sha256 mismatch (got ${sum})`);
	}
	if (expected.size !== undefined && bytes.length !== expected.size) {
		throw new Error(`Release ${tag}: ${file}: expected ${expected.size} bytes, got ${bytes.length}`);
	}
	await writeFile(path.join(out, file), bytes);
	return bytes;
}

await mkdir(out, { recursive: true });
const page = JSON.parse((await download("page.json")).toString("utf8"));
const header = await readFile(new URL("../include/kw_emu.h", import.meta.url), "utf8");
const abi = Number(/^#define KW_ABI_VERSION (\d+)$/m.exec(header)?.[1]);
if (!Number.isInteger(abi) || page.tag !== tag || page.abi !== abi) {
	throw new Error(`Release ${tag}: page.json ABI ${page.abi ?? "unknown"} does not match this checkout's ABI ${abi}`);
}
if (!Array.isArray(page.distros) || page.distros.length === 0) {
	throw new Error(`Release ${tag}: page.json lists no distro images`);
}

const index = JSON.parse((await download("distros.json")).toString("utf8"));
if (index.abi !== abi || JSON.stringify(index.distros) !== JSON.stringify(page.distros)) {
	throw new Error(`Release ${tag}: distros.json does not match page.json or this checkout's ABI`);
}

const files = new Map([
	["unkernel.wasm", {}],
	...page.distros.map((distro) => [safeFile(distro.file), { sha256: distro.sha256, size: distro.size }]),
	...(page.gl ?? []).map((file) => [safeFile(file.file), { sha256: file.sha256, size: file.size }]),
	...(page.vk ? [[safeFile(page.vk.file), { sha256: page.vk.sha256, size: page.vk.size }]] : []),
]);

for (const [file, expected] of files) {
	if (file === "unkernel.wasm") continue;
	await download(file, expected);
}
const bundle = await download("unkernel.wasm");
const info = bundleInfo(new Uint8Array(bundle));
if (info.abi !== abi || (page.base && info.base !== page.base)) {
	throw new Error(`Release ${tag}: bundle ABI/base ${info.abi ?? "unknown"}/${info.base ?? "unknown"} does not match page.json`);
}
console.log(`Downloaded release ${tag} page assets to ${path.resolve(out)}`);
