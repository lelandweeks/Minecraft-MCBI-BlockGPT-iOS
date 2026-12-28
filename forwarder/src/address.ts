import { BlockList, isIPv4, isIPv6 } from "node:net";

// Decides which hosts the forwarder may connect to.

function list(...ranges: Array<string>): BlockList {
	const result = new BlockList();
	for (const range of ranges) {
		const [network = "", bits] = range.split("/");
		result.addSubnet(network, Number(bits), isIPv4(network) ? "ipv4" : "ipv6");
	}
	return result;
}

// Private, local, shared, documentation, benchmark, multicast and reserved ranges.
const special = list(
	"0.0.0.0/8",
	"10.0.0.0/8",
	"100.64.0.0/10",
	"127.0.0.0/8",
	"169.254.0.0/16",
	"172.16.0.0/12",
	"192.0.0.0/24",
	"192.0.2.0/24",
	"192.88.99.0/24",
	"192.168.0.0/16",
	"198.18.0.0/15",
	"198.51.100.0/24",
	"203.0.113.0/24",
	"224.0.0.0/4",
	"240.0.0.0/4",
	"2001::/23",
	"2001:db8::/32",
	"2002::/16",
	"3fff::/20",
);

// IPv6 addresses outside this range are not public. That includes the ones that hold an IPv4 address.
const globalIPv6 = list("2000::/3");

// https://www.cloudflare.com/ips/ on 2026-12-27.
const cloudflare = list(
	"173.245.48.0/20",
	"103.21.244.0/22",
	"103.22.200.0/22",
	"103.31.4.0/22",
	"141.101.64.0/18",
	"108.162.192.0/18",
	"190.93.240.0/20",
	"188.114.96.0/20",
	"197.234.240.0/22",
	"198.41.128.0/17",
	"162.158.0.0/15",
	"104.16.0.0/13",
	"104.24.0.0/14",
	"172.64.0.0/13",
	"131.0.72.0/22",
	"2400:cb00::/32",
	"2606:4700::/32",
	"2803:f800::/32",
	"2405:b500::/32",
	"2405:8100::/32",
	"2a06:98c0::/29",
	"2c0f:f248::/32",
);

export function isPublicAddress(address: string): boolean {
	if (isIPv4(address)) {
		return !special.check(address, "ipv4") && !cloudflare.check(address, "ipv4");
	}
	return (
		isIPv6(address) &&
		globalIPv6.check(address, "ipv6") &&
		!special.check(address, "ipv6") &&
		!cloudflare.check(address, "ipv6")
	);
}

// cleanHost returns a host the way it is stored, or null if it can't be a public server. It accepts
// names and IPv4 addresses. URL turns other spellings of an IPv4 address, such as 0x7f.1, into the
// usual one, so they can't get past the checks.
export function cleanHost(input: string): string | null {
	const text = input.trim().replace(/\.$/, "");
	if (!/^[^\s/\\?#@:%[\]]{1,253}$/.test(text)) {
		return null;
	}
	let host: string;
	try {
		host = new URL(`http://${text}/`).hostname;
	} catch {
		return null;
	}
	if (isIPv4(host)) {
		return isPublicAddress(host) ? host : null;
	}
	const name = /^(?:[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$/;
	return host.length <= 253 && name.test(host) && !isBelow(host, "mcbi.ai") ? host : null;
}

function isBelow(host: string, domain: string): boolean {
	return host === domain || host.endsWith(`.${domain}`);
}

function isBlocked(hostOrAddress: string, blocked: string): boolean {
	return blocked
		.toLowerCase()
		.split(/[\s,]+/)
		.some((entry) => entry !== "" && isBelow(hostOrAddress, entry));
}

const lookupTimeout = 5000; // milliseconds, chosen: half of what a request to the server may take

async function lookUp(host: string, type: "A" | "AAAA"): Promise<Array<string>> {
	const response = await fetch(
		`https://cloudflare-dns.com/dns-query?name=${encodeURIComponent(host)}&type=${type}`,
		{ headers: { accept: "application/dns-json" }, signal: AbortSignal.timeout(lookupTimeout) },
	);
	if (!response.ok) {
		throw new Error("DNS is not available");
	}
	const { Answer: answers = [] } = await response.json<{
		Answer?: Array<{ type: number; data: string }>;
	}>();
	return answers.filter((a) => a.type === (type === "A" ? 1 : 28)).map((a) => a.data);
}

// findAddress returns the address to connect to, or null if the host is refused. One bad address
// refuses the whole host. Connect to the result, not to the name: the name can change.
export async function findAddress(host: string, blocked: string): Promise<string | null> {
	if (isBlocked(host, blocked)) {
		return null;
	}
	const addresses = isIPv4(host)
		? [host]
		: (await Promise.all([lookUp(host, "A"), lookUp(host, "AAAA")])).flat();
	if (!addresses.every((a) => isPublicAddress(a) && !isBlocked(a, blocked))) {
		return null;
	}
	return addresses[0] ?? null;
}
