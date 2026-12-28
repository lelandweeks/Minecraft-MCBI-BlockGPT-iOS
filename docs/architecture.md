# Architecture

Three parts: an iPhone app, the engine inside it, and a forwarder on Cloudflare.

| Part | Folder | Written in | What it does |
|---|---|---|---|
| App | `app/` | Swift, SwiftUI | Keeps the list of servers, shows their status, and starts and stops the engine |
| Engine | `engine/` | Go, built into the app by gomobile | Shows each server on the local network, and sends a console that joins one on to the real server |
| Forwarder | `forwarder/` | TypeScript, a Cloudflare Worker | Gives a server without HTTPS an HTTPS address, passes the two requests of a join on to it, and serves the packet file |

## How a join runs

1. The app starts the engine with the saved servers when it comes to the front. The engine asks the forwarder for a newer packet file, and nothing waits for the answer.
2. Every 30 seconds the engine asks each server for its info, over HTTPS and HTTP at once. For a server that answers only over HTTP, it registers the server with the forwarder, which returns a hostname, and asks the forwarder whether it works. While it does, that question comes only every 5 minutes.
3. Every 2 seconds the engine sends a card for each working server to the devices on the Wi-Fi. The console lists it under Play > Worlds.
4. The player picks it. The console opens a connection to the iPhone, and the engine plays a small Minecraft server until it can send a Transfer packet.
5. The console leaves the iPhone and joins the address in that packet: the server itself, or its forwarder hostname.
6. Through the forwarder go `GET /v1/join` and `POST /v1/join/<id>`, which holds the player's sign-in. After that the console and the server talk directly.

## App

- `AppModel` holds the state of the screens and makes the decisions. `ServerStore` saves the servers, and `PacketStore` the packet file. No other code saves anything.
- Views draw and pass on taps. Decisions, storage and network work live outside views, where a test can reach them without a screen.
- The app reaches the engine only through the protocol `ServerEngine`. `EngineRunner` is the real one, and the only file that imports the framework.
- A new feature gets a new folder and a new type. It does not go into `AppModel`.
- It makes no network requests. The engine makes them all.

## Engine

- It knows nothing about the app's screens. It gets a list of servers and reports a state for each.
- It is based on NetherNetProxy. `engine/README.md` lists what differs. Code from there keeps its shape, so that fixes can be compared.
- It never reads or keeps the console's `Login` packet. The real server checks the player.
- The packets it sends are recordings, in one file: `engine/internal/packets/packets.json`. No other copy exists. The engine has it built in and asks the forwarder for a newer one. It checks that file before it uses it, and gives it to the app to save. The saved file it reads itself. `engine/docs/HOW-IT-WORKS.md` explains them, and `engine/docs/UPDATING.md` says how to replace them.

## Forwarder

- It shares no code with the app. The two agree only on the requests in `docs/requirements.md`.
- It serves the engine's packet file as it is. A test refuses a file that the app would refuse.
- It never stores or logs a player's sign-in, request or address.
- It registers only a server that answers like a Minecraft server, and checks that again before it passes a sign-in on. It connects only to the public address that it has checked. `src/address.ts` decides which hosts are allowed.
- It passes on only the two requests of a join, and no game traffic.
- It stores each server's address, port, id and date of last use, and two counters a day for the whole service.
