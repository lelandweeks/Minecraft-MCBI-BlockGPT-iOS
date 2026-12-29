# Contributing

Only collaborators can open pull requests. Everyone else can
[open an issue](https://github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/issues).

[docs/architecture.md](docs/architecture.md) says how the parts fit together, and
[CLAUDE.md](CLAUDE.md) holds the rules for the code.

## Tools

CI uses these versions.

| Tool | Version | Install |
|---|---|---|
| Xcode | 27.3 | App Store |
| Go | 1.27.5 | `brew install go` |
| Node | 24.18.1 | [nodejs.org](https://nodejs.org) |
| XcodeGen | 2.49.1 | `brew install xcodegen` |
| SwiftLint | 0.65.1 | `brew install swiftlint` |
| golangci-lint | 2.16.0 | `brew install golangci-lint` |

`app/setup.sh` also needs Python 3. The version of gomobile is in `engine/go.mod`.

## App

```sh
cd app
./setup.sh             # builds the framework and the Xcode project
open MCBI.xcodeproj
```

`MCBI.xcodeproj` and `Frameworks/` are generated. Change `project.yml` instead, and run `setup.sh`
again after changing the engine. It also writes `Resources/Licenses.json`, the list behind
Help > Licenses.

The icon is `icon.svg`. After changing it, run
`swift icon.swift icon.svg Assets.xcassets/AppIcon.appiconset/icon.png`.

### Install on an iPhone

1. Copy `Local.xcconfig.example` to `Local.xcconfig` and put your Apple team id in it. Git ignores
   that file.
2. Run `./setup.sh` and open the project.
3. Connect the iPhone, choose it at the top of the Xcode window and press Run.

That installs the Release build, which starts without Xcode afterwards. With a free Apple account the
app stops opening after 7 days. Connect the iPhone and press Run again.

### Test

```sh
swift format lint --strict --recursive Sources Tests UITests icon.swift
(cd .. && swiftlint lint --strict)
xcodebuild test -project MCBI.xcodeproj -scheme MCBI -destination 'platform=iOS Simulator,name=iPhone 17'
```

- `MCBITests` runs without the engine.
- `LifecycleTests` runs the real engine with a stand-in server and a stand-in forwarder on the Mac. It
  needs UDP port 7551 to be free.
- `ScreenTests` shows every state of the screens without the engine. To write the pictures to a folder, set
  `TEST_RUNNER_SCREENSHOT_DIR`. `xcrun simctl ui <iPhone> appearance dark` gives the dark ones.

## Releasing

1. Set `MARKETING_VERSION` in `app/project.yml` to the new version and raise
   `CURRENT_PROJECT_VERSION`, in a pull request that goes into `develop` anyway. App Store Connect
   refuses a build number it already has.
2. Merge `develop` into `main` with a merge commit.
3. On `main`, run `app/upload.sh`. It builds the app and uploads it to App Store Connect.
4. In App Store Connect, choose that build, check the page against
   [docs/app-store.md](docs/app-store.md) and send it to review.
5. After Apple approves it, publish a GitHub release from `main` tagged `v` and the version, such as
   `v1.0`. The release workflow checks the tag.

If Apple asks for a change to the app, raise only `CURRENT_PROJECT_VERSION` with the fix and start
again at step 2.

## Engine

```sh
cd engine
golangci-lint run ./...
go run golang.org/x/vuln/cmd/govulncheck@v1.11.0 ./...
go test -race ./...
```

[engine/README.md](engine/README.md) says how to run it on a Mac with a console.
[engine/docs/UPDATING.md](engine/docs/UPDATING.md) says what to do when Minecraft changes.

## Forwarder

```sh
cd forwarder
npm ci
npm run check
npm test
```

### Deploy

CI never deploys it.

```sh
npx cf auth login      # once
npx cf deploy
```

Then check that it works. The first line of the answer has to say 405:

```sh
curl --head https://register-join.mcbi.ai/v1/servers
```

### Undo a deploy

`npx cf workers versions list --worker mcbi-join` lists the versions. Go back to one of them:

```sh
npx cf workers deployments create --worker mcbi-join --strategy percentage \
	--versions '[{"version_id": "<version>", "percentage": 100}]'
```

The registered servers, the hostnames and the route stay as they are.

### Publish a packet file

The packet file is `engine/internal/packets/packets.json`, and
[engine/docs/UPDATING.md](engine/docs/UPDATING.md) says how to change it.

1. Change the file and raise its `revision`. A test of the engine and one of the forwarder refuse a
   file that the app would refuse.
2. Try it on a console, and merge it.
3. Deploy the forwarder. This has to show the new revision:
   `curl https://register-join.mcbi.ai/v1/packets`

Players get it the next time they open the app.

To undo it, put the previous version of the forwarder back, as in "Undo a deploy". The app takes the
previous file also with its lower revision.

That does not undo a file that is built into a released app, because the built-in file wins over one with
a lower revision. A bad file in a released app needs a corrected file with a higher revision.

### Turn it off, or refuse a host

In `cloudflare.config.ts`, set `ENABLED` to `"false"`, or add the host or address to `BLOCKED_HOSTS`.
Then deploy.
