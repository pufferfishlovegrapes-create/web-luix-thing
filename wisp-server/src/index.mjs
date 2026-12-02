// SPDX-License-Identifier: MIT
// Copyright (C) 2026 Pooya Parsa <pooya@pi0.io>
import http from "node:http";
import { server as wisp, logging } from "@mercuryworkshop/wisp-js/server";

const host = process.env.WISP_HOST ?? "127.0.0.1";
const port = Number(process.env.WISP_PORT ?? 3001);

wisp.options.allow_private_ips = false;
wisp.options.allow_loopback_ips = false;
wisp.options.stream_limit_per_host = 64;
wisp.options.stream_limit_total = 256;
logging.set_level(logging.INFO);

function sameOrigin(request) {
	const origin = request.headers.origin;
	const host = request.headers.host;
	if (typeof origin !== "string" || typeof host !== "string") return false;
	try {
		const url = new URL(origin);
		return (url.protocol === "http:" || url.protocol === "https:") &&
			url.host.toLowerCase() === host.toLowerCase();
	} catch {
		return false;
	}
}

const server = http.createServer((request, response) => {
	if (request.method === "GET" && request.url === "/healthz") {
		response.writeHead(204).end();
		return;
	}
	response.writeHead(404).end();
});

server.on("upgrade", (request, socket, head) => {
	let pathname;
	try {
		pathname = new URL(request.url ?? "/", "http://localhost").pathname;
	} catch {
		pathname = "";
	}
	if (pathname !== "/wisp/" || !sameOrigin(request)) {
		socket.end("HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n");
		return;
	}
	wisp.routeRequest(request, socket, head);
});

server.listen(port, host, () => {
	logging.info(`Wisp listening on ${host}:${port}`);
});
