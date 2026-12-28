import { bindings, defineConfig, exports, triggers } from "cf/config";
import * as entrypoint from "./src/index.ts" with { type: "cf-worker" };

export default defineConfig({
	worker: {
		name: "mcbi-join",
		compatibilityDate: "2026-12-17",
		entrypoint,
		triggers: [triggers.fetch({ pattern: "*-join.mcbi.ai/*", zone: "mcbi.ai" })],
		exports: { Registry: exports.durableObject({ storage: "sqlite" }) },
		env: {
			// Anything but "true" turns the whole forwarder off.
			ENABLED: bindings.text("true"),
			// Hosts and addresses to refuse, separated by spaces. A host also refuses all below it.
			BLOCKED_HOSTS: bindings.text(""),
			// Makes the ids. Changing it gives every server a new hostname.
			ID_KEY: bindings.secret(),
			// Per caller and Cloudflare location. The daily limits are in src/registry.ts.
			REGISTRATIONS: bindings.rateLimit({
				namespace: "7551001",
				simple: { limit: 10, period: 60 },
			}),
			REQUESTS: bindings.rateLimit({ namespace: "7551002", simple: { limit: 60, period: 60 } }),
		},
		workersDev: false,
		previewUrls: false,
		// The requests carry identity tokens and player addresses, so nothing is recorded.
		logpush: false,
		observability: {
			enabled: false,
			logs: { enabled: false, invocationLogs: false },
			traces: { enabled: false },
			issues: { enabled: false },
		},
	},
});
