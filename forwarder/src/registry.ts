import { DurableObject } from "cloudflare:workers";

// Chosen. docs/requirements.md says what each limit protects.
export const checksPerDay = 500;
export const requestsPerDay = 20_000; // a join is about 2, and Cloudflare's free plan allows 100,000
export const keepDays = 90;

const day = 24 * 60 * 60 * 1000;

function dateString(time: number): string {
	return new Date(time).toISOString().slice(0, 10);
}

export interface Server {
	host: string;
	port: number;
}

// Registry is the one object that holds every registered server and the two daily counters.
export class Registry extends DurableObject<Env> {
	private readonly sql = this.ctx.storage.sql;

	constructor(ctx: DurableObjectState, env: Env) {
		super(ctx, env);
		this.sql.exec(`
			CREATE TABLE IF NOT EXISTS servers (
				id TEXT PRIMARY KEY, host TEXT NOT NULL, port INTEGER NOT NULL, last_used TEXT NOT NULL
			) WITHOUT ROWID;
			CREATE TABLE IF NOT EXISTS counts (
				date TEXT NOT NULL, kind TEXT NOT NULL, count INTEGER NOT NULL, PRIMARY KEY (date, kind)
			) WITHOUT ROWID;
		`);
	}

	// count adds one to today's counter, or returns false if the day's limit is reached.
	private count(kind: "check" | "request", limit: number): boolean {
		const { rowsWritten } = this.sql.exec(
			`INSERT INTO counts VALUES (?, ?, 1)
			ON CONFLICT DO UPDATE SET count = count + 1 WHERE count < ?`,
			dateString(Date.now()),
			kind,
			limit,
		);
		return rowsWritten > 0;
	}

	private find(id: string): Server | null {
		const today = dateString(Date.now());
		this.sql.exec(
			"UPDATE servers SET last_used = ? WHERE id = ? AND last_used <> ?",
			today,
			id,
			today,
		);
		const [server] = this.sql
			.exec<{ host: string; port: number }>("SELECT host, port FROM servers WHERE id = ?", id)
			.toArray();
		return server ?? null;
	}

	// begin tells whether a server is known already or may be checked now.
	begin(id: string): "known" | "check" | "limit" {
		if (this.find(id) !== null) {
			return "known";
		}
		return this.count("check", checksPerDay) ? "check" : "limit";
	}

	async add(id: string, host: string, port: number): Promise<void> {
		this.sql.exec(
			"INSERT OR REPLACE INTO servers VALUES (?, ?, ?, ?)",
			id,
			host,
			port,
			dateString(Date.now()),
		);
		if ((await this.ctx.storage.getAlarm()) === null) {
			await this.ctx.storage.setAlarm(Date.now() + day);
		}
	}

	// use returns the server to forward a request to.
	use(id: string): Server | "unknown" | "limit" {
		const server = this.find(id);
		if (server === null) {
			return "unknown";
		}
		return this.count("request", requestsPerDay) ? server : "limit";
	}

	// ready tells whether use would return a server now. It changes and counts nothing, and throws if
	// the servers can't be read.
	ready(): boolean {
		this.sql.exec("SELECT host, port FROM servers LIMIT 1").toArray();
		const [today] = this.sql
			.exec<{ count: number }>(
				"SELECT count FROM counts WHERE date = ? AND kind = 'request'",
				dateString(Date.now()),
			)
			.toArray();
		return (today?.count ?? 0) < requestsPerDay;
	}

	override async alarm(): Promise<void> {
		this.sql.exec(
			"DELETE FROM servers WHERE last_used < ?",
			dateString(Date.now() - keepDays * day),
		);
		this.sql.exec("DELETE FROM counts WHERE date < ?", dateString(Date.now()));
		await this.ctx.storage.setAlarm(Date.now() + day);
	}
}
