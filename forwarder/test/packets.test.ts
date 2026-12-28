import { runInDurableObject } from "cloudflare:test";
import { env, exports } from "cloudflare:workers";
import { expect, it, vi } from "vite-plus/test";
import packetFile from "../../engine/internal/packets/packets.json?raw";
import worker from "../src/index.ts";

const url = "https://register-join.mcbi.ai/v1/packets";

function send(init?: RequestInit, settings: Partial<Env> = {}): Promise<Response> {
	const request = new Request(url, init) as Parameters<typeof worker.fetch>[0];
	return worker.fetch(request, { ...env, ...settings });
}

// The same checks as in engine/internal/packets/packets.go, so that no file is deployed that every
// app refuses.
const packetNames = [
	"ChunkRadiusUpdatedPacket",
	"CreativeContentPacket",
	"ItemRegistryPacket",
	"JigsawStructureDataPacket",
	"NetworkSettingsPacket",
	"PlayStatusPacket",
	"PlayStatusPacket#spawn",
	"ResourcePackStackPacket",
	"ResourcePacksInfoPacket",
	"StartGamePacket",
	"TransferPacket#end",
	"VoxelShapesPacket",
];
const maxFileSize = 256 * 1024;
const maxPacketSize = 16 * 1024;

interface PacketFile {
	format: number;
	revision: number;
	sets: Array<{ protocol: number; packets: Record<string, string> }>;
}

function checkFile(text: string): void {
	expect(new TextEncoder().encode(text).byteLength).toBeLessThanOrEqual(maxFileSize);
	// The engine refuses a number like 1.0, which is 1 for JSON.parse.
	expect(text).not.toMatch(/"(?:format|revision|protocol)":\s*\d+[.e]/i);
	const file = JSON.parse(text) as PacketFile;
	expect(file.format).toBe(1);
	expect(Number.isSafeInteger(file.revision) && file.revision >= 1).toBe(true);
	expect(file.sets.length).toBeGreaterThan(0);
	const protocols = file.sets.map((set) => set.protocol);
	expect(new Set(protocols).size).toBe(protocols.length);
	for (const { protocol, packets } of file.sets) {
		expect(Number.isInteger(protocol) && protocol >= 1 && protocol < 2 ** 32).toBe(true);
		expect(Object.keys(packets).sort()).toEqual(packetNames);
		for (const [name, hex] of Object.entries(packets)) {
			expect(hex, name).toMatch(/^(?:[0-9a-f]{2})*$/i);
			expect(hex.length / 2, name).toBeLessThanOrEqual(maxPacketSize);
		}
		// The threshold of 256 bytes and flate.
		expect(packets["NetworkSettingsPacket"]).toMatch(/^00010000/);
		expect(packets["TransferPacket#end"]).toMatch(/^0*$/);
	}
}

it("has a valid packet file", () => {
	checkFile(packetFile);
});

it("finds a broken packet file", () => {
	const breaks: Record<string, (file: PacketFile, set: PacketFile["sets"][number]) => void> = {
		format: (file) => (file.format = 2),
		revision: (file) => (file.revision = 0),
		"no sets": (file) => (file.sets = []),
		"a protocol twice": (file, set) => file.sets.push(set),
		"a missing packet": (_, { packets }) => delete packets["StartGamePacket"],
		"another packet": (_, { packets }) => (packets["TextPacket"] = "00"),
		"half a byte": (_, { packets }) => (packets["ItemRegistryPacket"] = "0"),
		"a large packet": (_, { packets }) =>
			(packets["ItemRegistryPacket"] = "00".repeat(maxPacketSize + 1)),
		compression: (_, { packets }) => (packets["NetworkSettingsPacket"] = "00020000"),
		transfer: (_, { packets }) => (packets["TransferPacket#end"] = "01"),
	};
	for (const [name, change] of Object.entries(breaks)) {
		const file = JSON.parse(packetFile) as PacketFile;
		for (const set of file.sets.slice(0, 1)) {
			change(file, set);
		}
		expect(() => {
			checkFile(JSON.stringify(file));
		}, name).toThrow();
	}
	expect(() => {
		checkFile(packetFile + " ".repeat(maxFileSize));
	}).toThrow();
	expect(() => {
		checkFile(packetFile.slice(1));
	}).toThrow();
	expect(() => {
		checkFile(packetFile.replace('"format": 1', '"format": 1.0'));
	}).toThrow();
});

it("serves the packet file as it is", async () => {
	const response = await send();
	expect(response.status).toBe(200);
	expect(response.headers.get("content-type")).toBe("application/json");
	expect(await response.text()).toBe(packetFile);
});

it("makes the tag from the content, and answers 304 to it", async () => {
	const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(packetFile));
	const hex = Array.from(new Uint8Array(hash), (b) => b.toString(16).padStart(2, "0")).join("");
	const tag = `"${hex}"`;
	expect((await send()).headers.get("etag")).toBe(tag);
	for (const known of [tag, `W/${tag}`, `"other", W/${tag}`, "*"]) {
		const response = await send({ headers: { "if-none-match": known } });
		expect(response.status, known).toBe(304);
		expect(response.headers.get("etag")).toBe(tag);
		expect(await response.text()).toBe("");
	}
	for (const other of ['"other"', hex, `"${hex.slice(1)}"`, ""]) {
		expect((await send({ headers: { "if-none-match": other } })).status, other).toBe(200);
	}
});

it("answers only GET, and 503 when it is turned off", async () => {
	for (const method of ["HEAD", "POST", "PUT", "DELETE", "OPTIONS"]) {
		const response = await send({ method });
		expect(response.status, method).toBe(405);
		expect(response.headers.get("allow")).toBe("GET");
	}
	expect((await send({}, { ENABLED: "false" } as object)).status).toBe(503);
});

it("stores and logs nothing about a request for the packet file", async () => {
	const spies = (["log", "info", "warn", "error", "debug"] as const).map((name) =>
		vi.spyOn(console, name),
	);
	const limit = vi.fn<RateLimit["limit"]>();
	await send(
		{ headers: { "cf-connecting-ip": "198.51.100.7" } },
		{ REGISTRATIONS: { limit }, REQUESTS: { limit } },
	);
	expect(limit).not.toHaveBeenCalled();
	for (const spy of spies) {
		expect(spy).not.toHaveBeenCalled();
		spy.mockRestore();
	}
	const rows = await runInDurableObject(exports.Registry.getByName("registry"), (_, state) => [
		...state.storage.sql.exec("SELECT id FROM servers").toArray(),
		...state.storage.sql.exec("SELECT kind FROM counts").toArray(),
	]);
	expect(rows).toEqual([]);
});
