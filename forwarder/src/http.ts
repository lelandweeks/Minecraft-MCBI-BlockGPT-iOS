import { connect } from "cloudflare:sockets";

// A small HTTP/1.1 client over a TCP socket. fetch() can't be used: it refuses IP addresses and
// resolves names itself, after they were checked.

// Chosen, far above what a server sends. Milliseconds for the timeout.
const maxHead = 16 * 1024;
const maxResponse = 256 * 1024;
const timeout = 10_000;

// Replaced in tests.
export const sockets = { connect };

export interface ServerRequest {
	address: string;
	host: string;
	port: number;
	method: "GET" | "POST";
	path: string;
	headers: Headers;
	body: Uint8Array | null;
}

export interface ServerAnswer {
	status: number;
	contentType: string | null;
	body: Uint8Array<ArrayBuffer>;
}

function encode(request: ServerRequest): Uint8Array {
	const { method, path, host, port, body } = request;
	const headers = new Headers(request.headers);
	for (const name of [
		"connection",
		"keep-alive",
		"te",
		"trailer",
		"transfer-encoding",
		"upgrade",
	]) {
		headers.delete(name);
	}
	headers.delete("expect");
	headers.set("host", `${host}:${port}`);
	headers.set("connection", "close");
	headers.set("accept-encoding", "identity");
	if (body === null) {
		headers.delete("content-length");
	} else {
		headers.set("content-length", String(body.byteLength));
	}
	const lines = [...headers].map(([name, value]) => `${name}: ${value}\r\n`);
	// As UTF-8 no letter can turn into a line break. Headers refuses the line breaks themselves.
	const head = new TextEncoder().encode(`${method} ${path} HTTP/1.1\r\n${lines.join("")}\r\n`);
	const out = new Uint8Array(head.byteLength + (body?.byteLength ?? 0));
	out.set(head);
	out.set(body ?? [], head.byteLength);
	return out;
}

// Input reads the socket and never holds more than the limit.
class Input {
	private buffer = new Uint8Array(4096);
	private start = 0;
	private end = 0;
	private total = 0;

	constructor(private readonly reader: ReadableStreamDefaultReader<Uint8Array>) {}

	private async more(): Promise<boolean> {
		const { value, done } = await this.reader.read();
		if (done) {
			return false;
		}
		this.total += value.byteLength;
		if (this.total > maxHead + maxResponse) {
			throw new Error("response too large");
		}
		if (this.end + value.byteLength > this.buffer.byteLength) {
			const larger = new Uint8Array(2 * (this.end + value.byteLength));
			larger.set(this.buffer.subarray(0, this.end));
			this.buffer = larger;
		}
		this.buffer.set(value, this.end);
		this.end += value.byteLength;
		return true;
	}

	async line(): Promise<string> {
		let from = this.start;
		for (;;) {
			const at = this.buffer.subarray(0, this.end).indexOf(10, from);
			if (at !== -1) {
				const line = String.fromCharCode(...this.buffer.subarray(this.start, at));
				this.start = at + 1;
				return line.replace(/\r$/, "");
			}
			from = this.end;
			if (this.end - this.start > maxHead || !(await this.more())) {
				throw new Error("incomplete response");
			}
		}
	}

	async take(size: number): Promise<Uint8Array<ArrayBuffer>> {
		while (this.end - this.start < size) {
			if (!(await this.more())) {
				throw new Error("incomplete response");
			}
		}
		this.start += size;
		return this.buffer.slice(this.start - size, this.start);
	}

	async rest(): Promise<Uint8Array<ArrayBuffer>> {
		while (await this.more()) {
			// more() keeps the bytes and stops at the limit.
		}
		return this.take(this.end - this.start);
	}
}

async function readHead(input: Input): Promise<{ status: number; headers: Headers }> {
	const [, status] = /^HTTP\/1\.[01] (\d{3})(?: |$)/.exec(await input.line()) ?? [];
	const headers = new Headers();
	let size = 0;
	for (let line = await input.line(); line !== ""; line = await input.line()) {
		size += line.length;
		const colon = line.indexOf(":");
		if (colon < 1 || size > maxHead) {
			throw new Error("bad response header");
		}
		headers.append(line.slice(0, colon), line.slice(colon + 1).trim());
	}
	if (status === undefined) {
		throw new Error("not HTTP");
	}
	return { status: Number(status), headers };
}

function parseSize(text: string, pattern: RegExp, base: number): number {
	const size = pattern.test(text) ? Number.parseInt(text, base) : Number.NaN;
	if (!(size <= maxResponse)) {
		throw new Error("bad or too large size");
	}
	return size;
}

async function readBody(input: Input, headers: Headers): Promise<Uint8Array<ArrayBuffer>> {
	const encoding = headers.get("transfer-encoding");
	const length = headers.get("content-length");
	if (encoding === null) {
		const body =
			length === null ? await input.rest() : await input.take(parseSize(length, /^\d+$/, 10));
		if (body.byteLength > maxResponse) {
			throw new Error("response too large");
		}
		return body;
	}
	if (encoding.toLowerCase() !== "chunked") {
		throw new Error("unknown transfer encoding");
	}
	const chunks: Array<Uint8Array<ArrayBuffer>> = [];
	for (;;) {
		const [text = ""] = (await input.line()).split(";");
		const size = parseSize(text.trim(), /^[0-9a-f]+$/i, 16);
		if (size === 0) {
			return new Uint8Array(await new Blob(chunks).arrayBuffer());
		}
		chunks.push(await input.take(size));
		await input.line();
	}
}

async function exchange(socket: Socket, request: ServerRequest): Promise<ServerAnswer> {
	const writer = socket.writable.getWriter();
	await writer.write(encode(request));
	// A socket gives bytes. Its type does not say so.
	// oxlint-disable-next-line typescript/no-unsafe-type-assertion
	const readable = socket.readable as ReadableStream<Uint8Array>;
	const input = new Input(readable.getReader());
	let head = await readHead(input);
	while (head.status >= 100 && head.status < 200) {
		head = await readHead(input);
	}
	const { status, headers } = head;
	const empty = status === 204 || status === 304;
	return {
		status,
		contentType: headers.get("content-type"),
		body: empty ? new Uint8Array() : await readBody(input, headers),
	};
}

// ask sends one request to the server and returns its whole answer. It throws if the server can't
// be reached, takes too long, or sends something that is too large or not HTTP.
export async function ask(request: ServerRequest): Promise<ServerAnswer> {
	const { address, port } = request;
	const hostname = address.includes(":") ? `[${address}]` : address;
	const socket = sockets.connect(
		{ hostname, port },
		{ secureTransport: "off", allowHalfOpen: false },
	);
	// close() settles these. Nobody else waits for them.
	socket.opened.catch(() => {});
	socket.closed.catch(() => {});
	let timer: ReturnType<typeof setTimeout> | undefined;
	try {
		return await Promise.race([
			exchange(socket, request),
			new Promise<never>((_resolve, reject) => {
				timer = setTimeout(() => {
					reject(new Error("timeout"));
				}, timeout);
			}),
		]);
	} finally {
		clearTimeout(timer);
		socket.close().catch(() => {});
	}
}
