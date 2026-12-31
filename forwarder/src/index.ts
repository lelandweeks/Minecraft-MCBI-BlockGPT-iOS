import { exports } from "cloudflare:workers";
import { cleanHost, findAddress } from "./address.ts";
import type { ServerAnswer } from "./http.ts";
import { ask } from "./http.ts";
import { servePackets } from "./packets.ts";
import { gameHeaders, readBody } from "./request.ts";

export { Registry } from "./registry.ts";

// Gives Minecraft servers without HTTPS an HTTPS address, for consoles that refuse plain HTTP.
//
// Nothing here may log: the requests carry the players' identity tokens.

const registerHost = "register-join.mcbi.ai";
const serverHost = /^([0-9a-f]{32})-join\.mcbi\.ai$/;
const joinPath = /^\/v1\/join\/[A-Za-z0-9._~-]{1,128}$/;
const maxRegistration = 1024; // chosen: a host name has at most 253 letters

function refuse(status: number, headers?: HeadersInit): Response {
	return new Response(null, { status, headers });
}

async function sign(env: Env, text: string): Promise<string> {
	const key = await crypto.subtle.importKey(
		"raw",
		new TextEncoder().encode(env.ID_KEY),
		{ name: "HMAC", hash: "SHA-256" },
		false,
		["sign"],
	);
	const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(text));
	return Array.from(new Uint8Array(mac, 0, 16), (b) => b.toString(16).padStart(2, "0")).join("");
}

// A caller is an IPv4 address or an IPv6 /64. The rate limiter and the registry get only a keyed hash of
// it.
function callerKey(request: Request, env: Env): Promise<string> {
	const address = request.headers.get("cf-connecting-ip") ?? "";
	let caller = address;
	if (address.includes(":")) {
		const [left = "", right] = address.toLowerCase().split("::");
		const start = left === "" ? [] : left.split(":");
		const end = right === undefined || right === "" ? [] : right.split(":");
		const zeros = Array.from({ length: Math.max(0, 8 - start.length - end.length) }, () => "0");
		caller = [...start, ...zeros, ...end].slice(0, 4).join(":");
	}
	return sign(env, `caller ${caller}`);
}

function registry() {
	return exports.Registry.getByName("registry");
}

function isMinecraft({ status, body }: ServerAnswer): boolean {
	if (status !== 200) {
		return false;
	}
	try {
		const info: unknown = JSON.parse(new TextDecoder().decode(body));
		return (
			typeof info === "object" &&
			info !== null &&
			"name" in info &&
			typeof info.name === "string" &&
			"version" in info &&
			typeof info.version === "string" &&
			"protocol" in info &&
			Number.isInteger(info.protocol) &&
			"players" in info &&
			Number.isInteger(info.players) &&
			"maxPlayers" in info &&
			Number.isInteger(info.maxPlayers)
		);
	} catch {
		return false;
	}
}

// checkServer asks the server for its info and tells whether it is a Minecraft server.
async function checkServer(address: string, host: string, port: number): Promise<boolean> {
	const headers = new Headers({ accept: "application/json" });
	return isMinecraft(
		await ask({ address, host, port, method: "GET", path: "/v1/join", headers, body: null }),
	);
}

async function parseRegistration(request: Request): Promise<{ host: string; port: number } | null> {
	const body = await readBody(request, maxRegistration);
	if (body === null) {
		return null;
	}
	try {
		const input: unknown = JSON.parse(new TextDecoder().decode(body));
		if (
			typeof input !== "object" ||
			input === null ||
			!("host" in input) ||
			typeof input.host !== "string" ||
			!("port" in input) ||
			typeof input.port !== "number" ||
			!Number.isInteger(input.port) ||
			input.port < 1 ||
			input.port > 65_535
		) {
			return null;
		}
		const host = cleanHost(input.host);
		return host === null ? null : { host, port: input.port };
	} catch {
		return null;
	}
}

// canForward tells whether a join would be passed on now. The answer says nothing about why not.
async function canForward(): Promise<boolean> {
	try {
		return await registry().ready();
	} catch {
		return false;
	}
}

async function register(request: Request, env: Env, url: URL): Promise<Response> {
	if (url.pathname !== "/v1/servers") {
		return refuse(404);
	}
	// The app asks this way whether the forwarder works: 405 means yes.
	if (request.method === "HEAD" && !(await canForward())) {
		return refuse(503);
	}
	if (request.method !== "POST") {
		return refuse(405, { allow: "POST" });
	}
	// A page in a browser can't send this type to another site without asking first.
	if (request.headers.get("content-type") !== "application/json") {
		return refuse(415);
	}
	const { success } = await env.REGISTRATIONS.limit({ key: await callerKey(request, env) });
	if (!success) {
		return refuse(429);
	}
	const server = await parseRegistration(request);
	if (server === null) {
		return refuse(400);
	}
	const { host, port } = server;
	const id = await sign(env, `server ${host}:${port}`);
	const state = await registry().begin(id);
	if (state === "limit") {
		return refuse(429);
	}
	if (state === "check") {
		// Every failure gets the same answer, so that it tells nothing about the host.
		try {
			const address = await findAddress(host, env.BLOCKED_HOSTS);
			if (address === null) {
				return refuse(422);
			}
			if (!(await checkServer(address, host, port))) {
				return refuse(422);
			}
		} catch {
			return refuse(422);
		}
		await registry().add(id, host, port);
	}
	return Response.json(
		{ hostname: `${id}-join.mcbi.ai` },
		{ headers: { "cache-control": "no-store" } },
	);
}

// The answer comes from a stranger's server but shows under mcbi.ai. Only its status, body and
// content type are kept, and a browser must not run or display it as a page.
function pass({ status, contentType, body }: ServerAnswer): Response {
	if (status < 200 || status > 599 || (status >= 300 && status < 400)) {
		return refuse(502);
	}
	const headers = new Headers({
		"cache-control": "no-store",
		"content-security-policy": "default-src 'none'; sandbox",
		"x-content-type-options": "nosniff",
	});
	if (contentType !== null) {
		const isPage = /html|xml|svg/i.test(contentType);
		headers.set("content-type", isPage ? "application/octet-stream" : contentType);
	}
	return new Response(status === 204 ? null : body, { status, headers });
}

async function forward(request: Request, env: Env, url: URL, id: string): Promise<Response> {
	let method: "GET" | "POST";
	if (url.pathname === "/v1/join") {
		method = "GET";
	} else if (joinPath.test(url.pathname)) {
		method = "POST";
	} else {
		return refuse(404);
	}
	if (request.method !== method) {
		return refuse(405, { allow: method });
	}
	const caller = await callerKey(request, env);
	const { success } = await env.REQUESTS.limit({ key: caller });
	if (!success) {
		return refuse(429);
	}
	let body: Uint8Array | null = null;
	if (method === "POST") {
		body = await readBody(request);
		if (body === null) {
			return refuse(413);
		}
	}
	const server = await registry().use(id, caller);
	if (server === "unknown") {
		return refuse(404);
	}
	if (server === "limit") {
		return refuse(429);
	}
	const { host, port } = server;
	try {
		const address = await findAddress(host, env.BLOCKED_HOSTS);
		if (address === null) {
			return refuse(502);
		}
		// The name can point to another server than the one that was registered. A sign-in goes only to
		// a Minecraft server.
		if (method === "POST" && !(await checkServer(address, host, port))) {
			return refuse(502);
		}
		const headers = gameHeaders(request);
		const path = url.pathname + url.search;
		const answer = await ask({ address, host, port, method, path, headers, body });
		return method === "GET" && !isMinecraft(answer) ? refuse(502) : pass(answer);
	} catch {
		return refuse(502);
	}
}

export default {
	async fetch(request, env): Promise<Response> {
		const url = new URL(request.url);
		if (env.ENABLED !== "true") {
			return refuse(503);
		}
		if (url.protocol !== "https:") {
			return refuse(404);
		}
		if (url.hostname === registerHost) {
			return url.pathname === "/v1/packets" ? servePackets(request) : register(request, env, url);
		}
		const [, id] = serverHost.exec(url.hostname) ?? [];
		return id === undefined ? refuse(404) : forward(request, env, url, id);
	},
} satisfies ExportedHandler<Env>;
