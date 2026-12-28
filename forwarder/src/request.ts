// What is taken from a console's request.

// Chosen, far above the size of a join request.
const maxBody = 64 * 1024;

const dropped = new Set([
	"x-origin-token",
	"x-smoke-bypass",
	"x-real-ip",
	"true-client-ip",
	"cdn-loop",
]);

// readBody returns null as soon as the body is larger than the limit.
export async function readBody(request: Request, limit = maxBody): Promise<Uint8Array | null> {
	if (Number(request.headers.get("content-length") ?? 0) > limit) {
		return null;
	}
	const body = new Uint8Array(limit);
	let size = 0;
	const chunks: AsyncIterable<Uint8Array> | Array<Uint8Array> = request.body ?? [];
	for await (const chunk of chunks) {
		if (size + chunk.byteLength > limit) {
			return null;
		}
		body.set(chunk, size);
		size += chunk.byteLength;
	}
	return body.subarray(0, size);
}

// The server gets only what the game sent. The other headers tell where the player is, or are meant
// for mcbi.ai alone.
export function gameHeaders(request: Request): Headers {
	const headers = new Headers(request.headers);
	for (const name of request.headers.keys()) {
		if (name.startsWith("cf-") || name.startsWith("x-forwarded-") || dropped.has(name)) {
			headers.delete(name);
		}
	}
	return headers;
}
