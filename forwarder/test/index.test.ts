import { reset, runDurableObjectAlarm, runInDurableObject } from "cloudflare:test";
import { env, exports } from "cloudflare:workers";
import { afterEach, beforeEach, expect, it, vi } from "vite-plus/test";
import { cleanHost, isPublicAddress } from "../src/address.ts";
import { sockets } from "../src/http.ts";
import worker from "../src/index.ts";
import { checksPerDay, maxCallers, requestsPerCaller, requestsPerDay } from "../src/registry.ts";

const info = JSON.stringify({
	name: "Example",
	protocol: 2259,
	version: "26.71",
	level: "World",
	players: 2,
	maxPlayers: 100,
	gameType: 0,
});

function http(body: string, head = "content-type: application/json"): string {
	return `HTTP/1.1 200 OK\r\n${head}\r\ncontent-length: ${body.length}\r\n\r\n${body}`;
}

// The stand-in for the internet: what names resolve to, and what the server sends back.
let dns: Record<string, Array<string>>;
let reply: (request: string) => string | Array<string>;
let hang: boolean;
let received: Array<string>;
const connect = vi.spyOn(sockets, "connect");
const dnsFetch = vi.fn<typeof fetch>();

function toBytes(text: string): Uint8Array {
	return Uint8Array.from(text, (c) => c.charCodeAt(0));
}

function fakeSocket(): Socket {
	let request = "";
	let controller: ReadableStreamDefaultController<Uint8Array>;
	const readable = new ReadableStream<Uint8Array>({
		start(c) {
			controller = c;
		},
	});
	const writable = new WritableStream({
		write(chunk: Uint8Array) {
			request += String.fromCharCode(...chunk.subarray(0, 4096));
			received.push(request);
			if (!hang) {
				for (const part of [reply(request)].flat()) {
					controller.enqueue(toBytes(part));
				}
				controller.close();
			}
		},
	});
	return {
		readable,
		writable,
		opened: Promise.resolve({}),
		closed: Promise.resolve(),
		close: () => Promise.resolve(),
	} as unknown as Socket;
}

beforeEach(() => {
	dns = { "play.example.net": ["93.184.215.14"] };
	reply = () => http(info);
	hang = false;
	received = [];
	connect.mockReset();
	connect.mockImplementation(fakeSocket);
	dnsFetch.mockReset();
	dnsFetch.mockImplementation((input) => {
		const url = new URL(input as string);
		expect(url.origin).toBe("https://cloudflare-dns.com");
		const v6 = url.searchParams.get("type") === "AAAA";
		const found = (dns[url.searchParams.get("name") ?? ""] ?? []).filter(
			(a) => a.includes(":") === v6,
		);
		return Promise.resolve(
			Response.json({ Answer: found.map((data) => ({ type: v6 ? 28 : 1, data })) }),
		);
	});
	vi.stubGlobal("fetch", dnsFetch);
});
afterEach(async () => {
	vi.unstubAllGlobals();
	vi.useRealTimers();
	await reset();
});

const allow = { limit: () => Promise.resolve({ success: true }) } as unknown as RateLimit;
const deny = { limit: () => Promise.resolve({ success: false }) } as unknown as RateLimit;

function send(url: string, init?: RequestInit, settings: Partial<Env> = {}): Promise<Response> {
	const request = new Request(url, init) as Parameters<typeof worker.fetch>[0];
	return worker.fetch(request, { ...env, REGISTRATIONS: allow, REQUESTS: allow, ...settings });
}

function register(host: unknown, port: unknown = 19132, settings: Partial<Env> = {}) {
	return send(
		"https://register-join.mcbi.ai/v1/servers",
		{
			method: "POST",
			headers: { "content-type": "application/json" },
			body: JSON.stringify({ host, port }),
		},
		settings,
	);
}

async function registered(host = "play.example.net", port = 19132): Promise<string> {
	const response = await register(host, port);
	expect(response.status).toBe(200);
	const { hostname } = await response.json<{ hostname: string }>();
	expect(hostname).toMatch(/^[0-9a-f]{32}-join\.mcbi\.ai$/);
	return `https://${hostname}`;
}

// The server's answer to a sign-in. It still answers a request for its info.
function answerJoinWith(answer: string | Array<string>): void {
	reply = (request) => (request.startsWith("GET ") ? http(info) : answer);
}

function join(base: string): Promise<Response> {
	return send(`${base}/v1/join/1`, { method: "POST", body: "x" });
}

const registry = () => exports.Registry.getByName("registry");

it("registers a server and forwards to it right away", async () => {
	const base = await registered();
	const response = await send(`${base}/v1/join`);
	expect(response.status).toBe(200);
	expect(await response.text()).toBe(info);
	expect(connect).toHaveBeenLastCalledWith(
		{ hostname: "93.184.215.14", port: 19132 },
		expect.anything(),
	);
	expect(received.at(-1)).toMatch(/^GET \/v1\/join HTTP\/1\.1\r\n/);
	expect(received.at(-1)).toContain("host: play.example.net:19132\r\n");
});

it("forwards a hostname that was asked for before it was registered", async () => {
	const base = await registered();
	await reset();
	expect((await send(`${base}/v1/join`)).status).toBe(404);
	expect(await registered()).toBe(base);
	expect((await send(`${base}/v1/join`)).status).toBe(200);
});

it("gives the same server the same id, and every other one another", async () => {
	const base = await registered();
	expect(await registered("  PLAY.Example.net. ")).toBe(base);
	expect(connect).toHaveBeenCalledTimes(1);
	expect(await registered("play.example.net", 19133)).not.toBe(base);
	const other = await register("play.example.net", 19132, { ID_KEY: "another key" });
	expect(await other.text()).not.toContain(base.slice(8));
});

it("supports IPv4 addresses", async () => {
	const base = await registered("93.184.215.14", 25565);
	expect((await send(`${base}/v1/join`)).status).toBe(200);
	expect(connect).toHaveBeenLastCalledWith(
		{ hostname: "93.184.215.14", port: 25565 },
		expect.anything(),
	);
	expect(dnsFetch).not.toHaveBeenCalled();
});

it("refuses hosts that are not public", async () => {
	for (const host of [
		"127.0.0.1",
		"0x7f.1",
		"2130706433",
		"0177.0.0.1",
		"１２７.0.0.1",
		"10.1.2.3",
		"172.20.0.1",
		"192.168.0.10",
		"100.64.0.1",
		"169.254.169.254",
		"0.0.0.0",
		"255.255.255.255",
		"224.0.0.1",
		"104.16.0.1",
		"172.64.0.1",
		"[::1]",
		"::1",
		"localhost",
		"printer",
		"mcbi.ai",
		"MCBI.ai.",
		"www.mcbi.ai",
		"register-join.mcbi.ai",
		"a@play.example.net",
		"play.example.net:80",
		"play.example.net/x",
		"play.example.net?x",
		"play.example.net\r\nx",
		"play example.net",
		"",
	]) {
		expect((await register(host)).status, host).toBe(400);
	}
	expect(connect).not.toHaveBeenCalled();
	expect(dnsFetch).not.toHaveBeenCalled();
});

it("refuses names that resolve to an address that is not public", async () => {
	for (const addresses of [
		["127.0.0.1"],
		["192.168.0.1"],
		["104.16.1.1"],
		["93.184.215.14", "10.0.0.1"],
		["::1"],
		["fd00::1"],
		["fe80::1"],
		["::ffff:10.0.0.1"],
		["64:ff9b::a00:1"],
		["2002:a00:1::"],
		["2606:4700::1"],
		["93.184.215.14", "fd00::1"],
		[],
	]) {
		dns["bad.example.net"] = addresses;
		expect((await register("bad.example.net")).status, addresses.join()).toBe(422);
	}
	expect(connect).not.toHaveBeenCalled();
});

it("refuses a host that changes to a private address after it was registered", async () => {
	const base = await registered();
	connect.mockClear();
	for (const address of ["192.168.0.1", "127.0.0.1", "104.16.1.1", "fd00::1"]) {
		dns["play.example.net"] = [address];
		expect((await send(`${base}/v1/join`)).status, address).toBe(502);
		expect((await send(`${base}/v1/join/1`, { method: "POST", body: "x" })).status).toBe(502);
	}
	expect(connect).not.toHaveBeenCalled();
	dns["play.example.net"] = ["2001:4860:4860::8888"];
	expect((await send(`${base}/v1/join`)).status).toBe(200);
	expect(connect).toHaveBeenLastCalledWith(
		{ hostname: "[2001:4860:4860::8888]", port: 19132 },
		expect.anything(),
	);
});

it("sends a sign-in only to a Minecraft server, also when the name points elsewhere later", async () => {
	const base = await registered();
	dns["play.example.net"] = ["9.9.9.9"];
	reply = () => http("hello");
	received = [];
	expect((await join(base)).status).toBe(502);
	expect((await send(`${base}/v1/join`)).status).toBe(502);
	expect(received.filter((request) => request.startsWith("POST"))).toEqual([]);
	reply = () => http(info);
	expect((await join(base)).status).toBe(200);
});

it("lets no header become another line of the request", async () => {
	const base = await registered();
	const value = "a\u010D\u010ADELETE /x HTTP/1.1\u010D\u010A";
	await send(`${base}/v1/join`, { headers: { "x-a": value } });
	const lines = (received.at(-1) ?? "").split("\r\n");
	expect(lines.filter((line) => line.startsWith("DELETE"))).toEqual([]);
	expect(lines.filter((line) => line.startsWith("x-a: a"))).toHaveLength(1);
});

it("knows which addresses are public", () => {
	for (const address of ["8.8.8.8", "9.9.9.9", "172.15.0.1", "2001:4860:4860::8888"]) {
		expect(isPublicAddress(address), address).toBe(true);
	}
	for (const address of ["", "x", "8.8.8", "2001:db8::1", "ff02::1", "2001::1", "::"]) {
		expect(isPublicAddress(address), address).toBe(false);
	}
	expect(cleanHost("bücher.example")).toBe("xn--bcher-kva.example");
});

it("accepts only Minecraft's JSON", async () => {
	for (const answer of [
		http("<html></html>"),
		http("{}"),
		http("null"),
		http('{"name":"x"}'),
		http(info.replace("2259", '"2259"')),
		http(info).replace("200 OK", "404 Not Found"),
		`HTTP/1.1 301 Moved\r\nlocation: http://93.184.215.14/\r\ncontent-length: ${info.length}\r\n\r\n${info}`,
		"SSH-2.0-OpenSSH_9.9\r\n",
		"",
	]) {
		reply = () => answer;
		expect((await register("play.example.net")).status, answer).toBe(422);
	}
	connect.mockImplementation(() => {
		throw new Error("proxy request failed");
	});
	expect((await register("play.example.net")).status).toBe(422);
});

it("checks the registration request itself", async () => {
	for (const port of [0, -1, 65_536, 1.5, "19132", null]) {
		expect((await register("play.example.net", port)).status, String(port)).toBe(400);
	}
	expect((await register(5)).status).toBe(400);
	expect((await register("a".repeat(2000))).status).toBe(400);
	const url = "https://register-join.mcbi.ai/v1/servers";
	const json = { "content-type": "application/json" };
	expect((await send(url)).status).toBe(405);
	expect((await send(url, { method: "POST", body: "{}" })).status).toBe(415);
	expect((await send(url, { method: "POST", headers: json, body: "{" })).status).toBe(400);
	expect((await send("https://register-join.mcbi.ai/v1/join")).status).toBe(404);
	expect((await send(url.replace("https", "http"), { method: "POST" })).status).toBe(404);
	expect(connect).not.toHaveBeenCalled();
});

it("forwards only the two join requests", async () => {
	const base = await registered();
	connect.mockClear();
	for (const path of [
		"/",
		"/v1/join/",
		"/v1/join/1/2",
		"/v1/join/%2F",
		"/v1/servers",
		"/V1/JOIN",
		"/v1/join/../../admin",
		"//example.com/v1/join",
	]) {
		for (const method of ["GET", "POST"]) {
			expect((await send(base + path, { method })).status, `${method} ${path}`).toBe(404);
		}
	}
	for (const method of ["HEAD", "POST", "PUT", "DELETE", "OPTIONS"]) {
		expect((await send(`${base}/v1/join`, { method })).status, method).toBe(405);
	}
	for (const method of ["GET", "HEAD", "PUT", "DELETE", "OPTIONS"]) {
		expect((await send(`${base}/v1/join/1`, { method })).status, method).toBe(405);
	}
	expect(connect).not.toHaveBeenCalled();
});

it("answers 404 for other hostnames", async () => {
	const base = await registered();
	connect.mockClear();
	for (const host of [
		"mcbi.ai",
		"www.mcbi.ai",
		"other-join.mcbi.ai",
		`${"0".repeat(32)}-join.mcbi.ai`,
		`x${base.slice(8)}`,
		`${base.slice(8)}.example.net`,
	]) {
		const response = await send(`https://${host}/v1/join`, {
			headers: { "x-forwarded-host": base.slice(8) },
		});
		expect(response.status, host).toBe(404);
	}
	expect(connect).not.toHaveBeenCalled();
});

it("passes the join on and leaves out what Cloudflare adds", async () => {
	const base = await registered();
	answerJoinWith(http("answer", "content-type: application/sdp"));
	const response = await send(`${base}/v1/join/12?a=b`, {
		method: "POST",
		body: '{"offer":"x"}',
		headers: {
			"content-type": "application/x-offer",
			authorization: "token",
			"cf-connecting-ip": "192.0.2.1",
			"x-forwarded-for": "192.0.2.1",
			"x-real-ip": "192.0.2.1",
			"true-client-ip": "192.0.2.1",
			"x-origin-token": "not-from-the-game",
			"x-smoke-bypass": "not-from-the-game",
			"accept-encoding": "gzip",
			"transfer-encoding": "chunked",
		},
	});
	const [head = "", body] = (received.at(-1) ?? "").split("\r\n\r\n");
	expect(head).toMatch(/^POST \/v1\/join\/12\?a=b HTTP\/1\.1\r\n/);
	expect(head).toContain("content-type: application/x-offer");
	expect(head).toContain("authorization: token");
	expect(head).toContain("content-length: 13");
	expect(head).toContain("accept-encoding: identity");
	expect(head).not.toMatch(/192\.0\.2\.1|not-from-the-game|transfer-encoding/);
	expect(body).toBe('{"offer":"x"}');
	expect(response.status).toBe(200);
	expect(response.headers.get("content-type")).toBe("application/sdp");
	expect(await response.text()).toBe("answer");
});

it("passes no page, cookie or redirect on", async () => {
	const base = await registered();
	answerJoinWith(
		http("<script>", "content-type: text/html\r\nset-cookie: a=b; domain=mcbi.ai\r\nx-y: z"),
	);
	const response = await join(base);
	expect(response.headers.get("content-type")).toBe("application/octet-stream");
	expect(response.headers.get("content-security-policy")).toContain("sandbox");
	expect(response.headers.has("set-cookie")).toBe(false);
	expect(response.headers.has("x-y")).toBe(false);
	connect.mockClear();
	answerJoinWith(
		"HTTP/1.1 302 Found\r\nlocation: https://example.com/\r\ncontent-length: 0\r\n\r\n",
	);
	const redirect = await join(base);
	expect(redirect.status).toBe(502);
	expect(redirect.headers.has("location")).toBe(false);
	expect(connect).toHaveBeenCalledTimes(2); // the check and the join, and nothing more
});

it("reads every way a server can send its answer", async () => {
	const base = await registered();
	const head = "HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\n";
	for (const answer of [
		`${head}\r\nhello world`,
		`HTTP/1.1 100 Continue\r\n\r\n${head}Content-Length: 11\r\n\r\nhello world, ignored`,
		`${head}Transfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6;x=y\r\n world\r\n0\r\n\r\n`,
	]) {
		for (const parts of [answer, answer.split(/(?=[^])/)]) {
			answerJoinWith(parts);
			expect(await (await join(base)).text()).toBe("hello world");
		}
	}
	answerJoinWith("HTTP/1.1 401 Unauthorized\r\ncontent-length: 0\r\n\r\n");
	const refused = await join(base);
	expect(refused.status).toBe(401);
	expect(refused.headers.has("content-type")).toBe(false);
	answerJoinWith("HTTP/1.1 204 No Content\r\n\r\n");
	expect((await join(base)).status).toBe(204);
	answerJoinWith(http("denied").replace("200 OK", "403 Forbidden"));
	const denied = await join(base);
	expect(denied.status).toBe(403);
	expect(await denied.text()).toBe("denied");
	for (const answer of [
		`${head}content-length: 20\r\n\r\nshort`,
		`${head}content-length: -1\r\n\r\n`,
		`${head}transfer-encoding: chunked\r\n\r\nzz\r\n`,
		`${head}transfer-encoding: gzip\r\n\r\n`,
		`${head}no colon\r\n\r\n`,
	]) {
		answerJoinWith(answer);
		expect((await join(base)).status, answer).toBe(502);
	}
});

it("limits request bodies to 64 KB and responses to 256 KB", async () => {
	const base = await registered();
	connect.mockClear();
	const post = (size: number) =>
		send(`${base}/v1/join/1`, { method: "POST", body: new Uint8Array(size) });
	expect((await post(65_537)).status).toBe(413);
	expect(connect).not.toHaveBeenCalled();
	expect((await post(65_536)).status).toBe(200);
	const chunked = (size: number) =>
		send(`${base}/v1/join/1`, {
			method: "POST",
			body: new ReadableStream({
				start(controller) {
					controller.enqueue(new Uint8Array(size - 1));
					controller.enqueue(new Uint8Array(1));
					controller.close();
				},
			}),
		});
	connect.mockClear();
	expect((await chunked(65_537)).status).toBe(413);
	expect(connect).not.toHaveBeenCalled();
	expect((await chunked(65_536)).status).toBe(200);

	const large = "x".repeat(256 * 1024);
	answerJoinWith(http(large));
	expect((await (await join(base)).text()).length).toBe(large.length);
	for (const answer of [
		http(`${large}x`),
		`HTTP/1.1 200 OK\r\n\r\n${large}x`,
		`HTTP/1.1 200 OK\r\n\r\n${large}${large}`,
		`HTTP/1.1 200 OK\r\nx: ${large}\r\n\r\n`,
	]) {
		answerJoinWith(answer);
		expect((await join(base)).status).toBe(502);
	}
});

it("gives up on a server that does not answer in time", async () => {
	const base = await registered();
	hang = true;
	vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
	const pending = send(`${base}/v1/join`);
	await vi.waitFor(() => {
		expect(received).toHaveLength(2);
	});
	await vi.advanceTimersByTimeAsync(10_000);
	expect((await pending).status).toBe(502);
});

it("limits callers, and gives the limiter only a hash of the address", async () => {
	const base = await registered();
	expect((await register("play.example.net", 19132, { REGISTRATIONS: deny })).status).toBe(429);
	expect((await send(`${base}/v1/join`, {}, { REQUESTS: deny })).status).toBe(429);

	const keys: Array<string> = [];
	const REQUESTS = {
		limit: ({ key }: { key: string }) => {
			keys.push(key);
			return Promise.resolve({ success: true });
		},
	};
	for (const address of [
		"198.51.100.7",
		"198.51.100.8",
		"2001:db8:1:2::9",
		"2001:DB8:1:2:3:4:5:6",
	]) {
		await send(`${base}/v1/join`, { headers: { "cf-connecting-ip": address } }, { REQUESTS });
	}
	expect(new Set(keys).size).toBe(3);
	expect(keys[2]).toBe(keys[3]);
	for (const key of keys) {
		expect(key).toMatch(/^[0-9a-f]{32}$/);
	}
});

it("enforces the limits that are configured", async () => {
	const headers = { "content-type": "application/json", "cf-connecting-ip": "198.51.100.9" };
	const statuses: Array<number> = [];
	for (let i = 0; i < 12; i++) {
		const request = { method: "POST", headers, body: "{}" };
		const { REGISTRATIONS } = env;
		statuses.push(
			(await send("https://register-join.mcbi.ai/v1/servers", request, { REGISTRATIONS })).status,
		);
	}
	expect(statuses.filter((s) => s === 400)).toHaveLength(10);
	expect(statuses.at(-1)).toBe(429);
});

function setCount(kind: string, count: number): Promise<void> {
	return runInDurableObject(registry(), (_instance, state) => {
		const today = new Date().toISOString().slice(0, 10);
		state.storage.sql.exec("INSERT OR REPLACE INTO counts VALUES (?, ?, ?)", today, kind, count);
	});
}

it("has a daily limit for the whole service", async () => {
	const base = await registered();
	await setCount("check", checksPerDay - 1);
	expect((await register("play.example.net", 1)).status).toBe(200);
	expect((await register("play.example.net", 2)).status).toBe(429);
	expect((await register("play.example.net", 1)).status).toBe(200);
	await setCount("request", requestsPerDay - 1);
	expect((await send(`${base}/v1/join`)).status).toBe(200);
	expect((await send(`${base}/v1/join`)).status).toBe(429);
	vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 24 * 60 * 60 * 1000 });
	expect((await send(`${base}/v1/join`)).status).toBe(200);
	expect((await register("play.example.net", 2)).status).toBe(200);
});

function joinFrom(base: string, address: string): Promise<Response> {
	return send(`${base}/v1/join`, { headers: { "cf-connecting-ip": address } });
}

function countOfRequests(): Promise<number> {
	return runInDurableObject(registry(), (_instance, state) => {
		const sql = "SELECT count FROM counts WHERE kind = 'request' ORDER BY date DESC LIMIT 1";
		return state.storage.sql.exec<{ count: number }>(sql).one().count;
	});
}

it("has a daily limit per caller, which stops nobody else", async () => {
	const base = await registered();
	for (let i = 0; i < requestsPerCaller; i++) {
		expect((await joinFrom(base, "2001:db8:1:2::1")).status).toBe(200);
	}
	connect.mockClear();
	expect((await joinFrom(base, "2001:db8:1:2::1")).status).toBe(429);
	expect((await joinFrom(base, "2001:db8:1:2::ffff")).status).toBe(429); // the same /64
	expect(connect).not.toHaveBeenCalled();
	expect(await countOfRequests()).toBe(requestsPerCaller); // the refused ones do not count
	expect((await joinFrom(base, "2001:db8:1:3::1")).status).toBe(200);
	expect((await joinFrom(base, "198.51.100.7")).status).toBe(200);
	vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 24 * 60 * 60 * 1000 });
	expect((await joinFrom(base, "2001:db8:1:2::1")).status).toBe(200);
});

it("counts only what is forwarded toward the limit per caller", async () => {
	const base = await registered();
	const unknown = `https://${"0".repeat(32)}-join.mcbi.ai`;
	for (let i = 0; i < requestsPerCaller; i++) {
		expect((await joinFrom(unknown, "198.51.100.7")).status).toBe(404);
	}
	expect((await joinFrom(base, "198.51.100.7")).status).toBe(200);
});

it("lets new callers join when it can't remember more, and keeps the limit of the others", async () => {
	const base = await registered();
	const id = base.slice(8, 40);
	await runInDurableObject(registry(), (instance) => {
		for (let i = 0; i < requestsPerCaller; i++) {
			instance.use(id, "first");
		}
		for (let i = 1; i < maxCallers; i++) {
			instance.use(id, `caller ${i}`);
		}
		for (let i = 0; i <= requestsPerCaller; i++) {
			expect(instance.use(id, "one too many")).toEqual({
				host: "play.example.net",
				port: 19132,
			});
		}
		expect(instance.use(id, "first")).toBe("limit");
		const { callers } = instance as unknown as { callers: Map<string, number> };
		expect(callers.size).toBe(maxCallers);
	});
});

it("tells the app whether a join would be forwarded, and nothing else", async () => {
	const health = async (settings: Partial<Env> = {}) => {
		const url = "https://register-join.mcbi.ai/v1/servers";
		const response = await send(url, { method: "HEAD" }, settings);
		expect(await response.text()).toBe("");
		expect([...response.headers.keys()]).toEqual(response.status === 405 ? ["allow"] : []);
		return response.status;
	};
	expect(await health()).toBe(405);
	const base = await registered();
	await setCount("request", requestsPerDay - 1);
	// It uses up nothing, and needs no limiter.
	expect(await health({ REGISTRATIONS: deny, REQUESTS: deny })).toBe(405);
	expect(await health()).toBe(405);
	expect((await send(`${base}/v1/join`)).status).toBe(200);
	expect(await health()).toBe(503);
	expect((await send(`${base}/v1/join`)).status).toBe(429);
	expect(await health({ ENABLED: "false" } as object)).toBe(503);
	vi.useFakeTimers({ toFake: ["Date"], now: Date.now() + 24 * 60 * 60 * 1000 });
	expect(await health()).toBe(405);
});

it("tells the app when the servers or the counters can't be read", async () => {
	for (const table of ["servers", "counts"]) {
		await registered();
		await runInDurableObject(registry(), (_instance, state) => {
			state.storage.sql.exec(`DROP TABLE ${table}`);
		});
		const url = "https://register-join.mcbi.ai/v1/servers";
		const response = await send(url, { method: "HEAD" });
		expect(response.status, table).toBe(503);
		expect(await response.text()).toBe("");
		await reset();
	}
});

it("deletes servers that were not used for 90 days", async () => {
	const kept = await registered();
	const deleted = await registered("play.example.net", 2);
	const start = Date.now();
	vi.useFakeTimers({ toFake: ["Date"], now: start + 60 * 24 * 60 * 60 * 1000 });
	expect((await send(`${kept}/v1/join`)).status).toBe(200);
	vi.setSystemTime(start + 91 * 24 * 60 * 60 * 1000);
	expect(await runDurableObjectAlarm(registry())).toBe(true);
	expect((await send(`${kept}/v1/join`)).status).toBe(200);
	expect((await send(`${deleted}/v1/join`)).status).toBe(404);
	expect(await registered("play.example.net", 2)).toBe(deleted);
	expect(await runDurableObjectAlarm(registry())).toBe(true); // it runs again every day
});

// Everything that the object has stored, as text.
function dumpStorage(): Promise<string> {
	return runInDurableObject(registry(), async (_instance, state) =>
		JSON.stringify([
			[...(await state.storage.list())],
			state.storage.sql.exec("SELECT * FROM servers").toArray(),
			state.storage.sql.exec("SELECT * FROM counts").toArray(),
		]),
	);
}

it("stores host, port, id and date only", async () => {
	const base = await registered();
	await send(`${base}/v1/join/1`, {
		method: "POST",
		body: "secret-body",
		headers: { authorization: "secret-token", "cf-connecting-ip": "198.51.100.7" },
	});
	const rows = await runInDurableObject(registry(), (_instance, state) => ({
		tables: state.storage.sql
			.exec("SELECT name FROM sqlite_master WHERE substr(name, 1, 4) <> '_cf_' ORDER BY name")
			.toArray(),
		servers: state.storage.sql.exec("SELECT * FROM servers").toArray(),
		counts: state.storage.sql.exec("SELECT kind, count FROM counts ORDER BY kind").toArray(),
	}));
	// Nothing about the caller is there: no address, and not the hash that the limits use.
	expect(await dumpStorage()).not.toMatch(/198\.51\.100\.7|secret/);
	const [caller] = await runInDurableObject(registry(), (instance) => [
		...(instance as unknown as { callers: Map<string, number> }).callers.keys(),
	]);
	expect(caller).toMatch(/^[0-9a-f]{32}$/);
	expect(await dumpStorage()).not.toContain(caller);
	expect(rows).toEqual({
		tables: [{ name: "counts" }, { name: "servers" }],
		servers: [
			{
				id: base.slice(8, 40),
				host: "play.example.net",
				port: 19132,
				last_used: new Date().toISOString().slice(0, 10),
			},
		],
		counts: [
			{ kind: "check", count: 1 },
			{ kind: "request", count: 1 },
		],
	});
});

it("logs nothing", async () => {
	const spies = (["log", "info", "warn", "error", "debug"] as const).map((name) =>
		vi.spyOn(console, name),
	);
	const base = await registered();
	await send(`${base}/v1/join/1`, { method: "POST", body: "x" });
	reply = () => "broken";
	await send(`${base}/v1/join`);
	for (const spy of spies) {
		expect(spy).not.toHaveBeenCalled();
		spy.mockRestore();
	}
});

it("can be turned off, and refuses blocked hosts", async () => {
	const base = await registered();
	connect.mockClear();
	for (const url of [base, "https://register-join.mcbi.ai"]) {
		expect((await send(`${url}/v1/join`, {}, { ENABLED: "false" } as object)).status).toBe(503);
	}
	for (const blocked of ["play.example.net", "x.org, Example.net", "93.184.215.14"]) {
		const settings = { BLOCKED_HOSTS: blocked } as object;
		expect((await send(`${base}/v1/join`, {}, settings)).status, blocked).toBe(502);
		expect((await register("play.example.net", 3, settings)).status, blocked).toBe(422);
	}
	expect(connect).not.toHaveBeenCalled();
	const settings = { BLOCKED_HOSTS: "ample.net 3.184.215.14" } as object;
	expect((await send(`${base}/v1/join`, {}, settings)).status).toBe(200);
});
