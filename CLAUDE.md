# CLAUDE.md

MCBI for iPhone shows any Bedrock Minecraft server on a console, as a world on the local network. Public source, all rights reserved. `engine/` is based on NetherNetProxy and keeps its MIT license.

- `app/`: the iPhone app. Swift 6, SwiftUI, iOS 18 and later.
- `engine/`: the Go engine that the app contains.
- `forwarder/`: the Cloudflare Worker that gives servers without HTTPS an HTTPS address.

Read `docs/architecture.md` before you change anything. It says what each part does and must not do. `docs/requirements.md` says how the parts behave.

## Build and test

Install the tools in `CONTRIBUTING.md` first.

```sh
(cd app && ./setup.sh)           # builds the Go framework and the Xcode project; again after an engine change
(cd app && xcodebuild test -project MCBI.xcodeproj -scheme MCBI -destination 'platform=iOS Simulator,name=iPhone 17')

swift format lint --strict --recursive app/Sources app/Tests app/UITests app/icon.swift
swiftlint lint --strict

(cd engine && golangci-lint run ./... && go test -race ./...)
(cd engine && go run golang.org/x/vuln/cmd/govulncheck@v1.11.0 ./...)

(cd forwarder && npm ci && npm run check && npm test)
```

`swift format --in-place`, `gofmt -w` and `npm run format` fix the formatting.

## Work

- Never commit to `main` or `develop`. Work reaches them by pull request.
- Branch from `develop`. Open every pull request as a draft into `develop`. Leland marks it ready, merges it and makes every release.
- Never merge and never push to `main`. The only pull request into `main` is a release: `develop` into `main`, titled `Release 1.0`, opened as a draft when Leland asks for it.
- Never push a commit whose checks fail.
- No attribution lines in commits or pull requests. Remove any that a tool adds.
- A commit subject and a pull request title say `area: what changed`, in lowercase and under 72 characters: `engine: announce servers on the local network`.
- A pull request says what changed in a few bullets. No checklists, review notes or history.
- No adjacent work. Name it in one line instead.
- Before a large change, write the plan in a few lines first.
- A new permission, sending data to a new place, or a new dependency needs Leland's yes.
- Before every pull request, run all checks. Then have a separate agent on another model review the diff against this file.
- Deploying the forwarder is a manual step. CI never does it.

## Privacy and safety

- Never log or store sign-in tokens, request bodies or player addresses.
- The forwarder reaches only servers it has checked. Any change to that check needs a test.
- Do not guess at Minecraft packets. Change them only from a capture or the upstream project.
- No automatic test contacts a computer other than the one it runs on. Use stand-ins, and names below `example.com`.
- What a debug build does for tests is inside `#if DEBUG`.
- A change to what the app or the forwarder sends or stores updates `SECURITY.md` in the same pull request.

## Text

- Text a player sees follows the canvas, the design that Leland keeps. `docs/screenshots` shows it. It stays short.
- Write the way people talk. No "X's own Y" or "of its own".
- `README.md` is for players. Developer steps go to `CONTRIBUTING.md`.
- `docs/app-store.md` is the text of the App Store page. It and `README.md` say the same, and change in the same pull request.
- Documents say what is true now. No history, decisions or plans.

## Code

All languages:

- Someone who has not seen the code can read it. Match the nearest existing code.
- One function does one job and is named for it. Return early. No more than two levels of nesting.
- Every limit, timeout, size and interval is a named constant, with a comment that says where the number came from: measured, chosen and why, or given by a protocol.
- Whole words in names, except `id`, `url` and what the language itself shortens. The same thing has the same name everywhere. No `Manager`, `Helper` or `Util`.
- A yes or no value reads as a question: `isRunning`, `hasError`.
- Use what exists before adding a function, type or dependency. Search first.
- Check outside data once, where it enters: what a player types, a file, an answer from a server, a request to the forwarder. Turn it into a type there, and trust it after that.
- Compare names and ids exactly, never by a part of them.
- Never hide an error. Handle it where something useful can happen, and otherwise pass it on. An error that is ignored on purpose has a comment that says why.
- No parameter that switches a function between two jobs. Write two functions.
- A linter exception has its reason beside it.
- A bug fix comes with a test that fails without it.

Comments:

- Only for what the code can't show: a unit, a limit that a caller could break, where a number came from, behavior of the game or the system that the code depends on.
- No history, no commented-out code, no mention of a prompt, session or pull request, and nothing that repeats the next line.

Swift:

- Data is a `struct` or an `enum`. Classes are `final`. Members are `private` unless something else uses them.
- No `try!`, `fatalError` or forced unwrap in Release code, except where the app can't start without it, with a comment that says why.
- `@unchecked Sendable` only with a comment that says why it is safe.
- State of the screens belongs to the main actor. Work that can block runs off it.
- A view holds only what it needs to draw, such as the text in a field.
- Text grows with the player's text size, every control has a label for VoiceOver, and nothing depends on color alone.

Go:

- Return errors with what was being done: `fmt.Errorf("listen for LAN discovery: %w", err)`.
- Every request has a context and a timeout. Every goroutine ends when its context does.
- A type guards its state with a lock that only it uses. Other types call its functions.
- Do not restyle code that came from NetherNetProxy.

TypeScript:

- No `any`, and no cast of a value whose shape is not known.
- Nothing in `forwarder/src` writes to the console. The linter checks it.
- Every wait on another server has a limit in time and in size.
