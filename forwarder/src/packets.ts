import packetFile from "../../engine/internal/packets/packets.json?raw";

// Serves the packet file, so that players get new packets without an App Store update. It needs no
// storage.

async function makeTag(content: string): Promise<string> {
	const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(content));
	return `"${Array.from(new Uint8Array(hash), (b) => b.toString(16).padStart(2, "0")).join("")}"`;
}

// Cloudflare turns the tag into a weak one when it compresses the answer. The hash has no comma, so the
// list can be split at them.
function hasTag(list: string, tag: string): boolean {
	return list.split(",").some((entry) => {
		const value = entry.trim();
		return value === "*" || value.replace(/^W\//, "") === tag;
	});
}

export async function servePackets(request: Request): Promise<Response> {
	if (request.method !== "GET") {
		return new Response(null, { status: 405, headers: { allow: "GET" } });
	}
	const tag = await makeTag(packetFile);
	// no-cache: ask again each time, so that an older file is back at once.
	const headers = new Headers({ etag: tag, "cache-control": "no-cache" });
	if (hasTag(request.headers.get("if-none-match") ?? "", tag)) {
		return new Response(null, { status: 304, headers });
	}
	headers.set("content-type", "application/json");
	return new Response(packetFile, { headers });
}
