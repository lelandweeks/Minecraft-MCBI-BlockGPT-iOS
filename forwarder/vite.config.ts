import workersLint from "@cloudflare/oxlint-config/vite-plus";
import { cloudflare } from "@cloudflare/vite-plugin";
import { defineConfig } from "vite-plus";

export default defineConfig({
	plugins: [cloudflare()],
	fmt: { useTabs: true },
	lint: {
		extends: [workersLint],
		env: workersLint.env,
		ignorePatterns: workersLint.ignorePatterns,
		options: { typeAware: true, typeCheck: true },
		overrides: [
			{
				// `import * as entrypoint` lets defineConfig infer the Worker's types.
				// cf only reads the entrypoint's path and doesn't load the module.
				files: ["cloudflare.config.ts"],
				rules: { "import/no-namespace": "off" },
			},
			{
				// The requests carry identity tokens. The Worker must not log.
				files: ["src/**"],
				rules: { "no-console": "error" },
			},
			{
				files: ["test/**"],
				rules: {
					"typescript/no-unsafe-type-assertion": "off",
					"quality/no-chained-type-assertions": "off", // stand-ins for Cloudflare's objects
					"unicorn/numeric-separators-style": "off", // ports
				},
			},
		],
	},
});
