# Security

This page says what MCBI for iPhone and its forwarder send and store, and names the code that shows it,
so you can check it yourself. The [README](README.md#what-the-app-sends) says the same in short.

## What the app does

| Statement | Where the code shows it | Test |
| --- | --- | --- |
| Your list of servers stays on your iPhone, in one file: each server's name, address, port, a random id and whether you typed the name. A second file says whether "Ready to play" was shown. If the list can't be read, the app keeps the unreadable file beside the new one. | [ServerStore.swift](app/Sources/ServerStore.swift), [Server.swift](app/Sources/Server.swift) | [ServerTests.swift](app/Tests/ServerTests.swift) |
| The app saves one more file, the last packet file from mcbi.ai. It holds what the engine sends to a console, and nothing about you. The engine reads it again when the app starts. No other code in the app writes files. | [PacketStore.swift](app/Sources/Packets/PacketStore.swift), `UseKeptPackets` in [engine.go](engine/lanhost/engine.go) | [ServerTests.swift](app/Tests/ServerTests.swift), `TestKeptPackets` in [packets_test.go](engine/lanhost/packets_test.go), [LifecycleTests.swift](app/UITests/LifecycleTests.swift) |
| All network traffic comes from the engine. It runs only while the app is open and a server is saved, or while you add or change one. | [EngineRunner.swift](app/Sources/EngineRunner.swift), [AppModel.swift](app/Sources/AppModel.swift) | [AppModelTests.swift](app/Tests/AppModelTests.swift), [LifecycleTests.swift](app/UITests/LifecycleTests.swift) |
| To each saved server it sends a request for its info, every 30 seconds, and to a server you add or change before it is saved. The request holds nothing about you. | [config.go](engine/lanhost/config.go), [engine.go](engine/lanhost/engine.go) | `TestInfoRequestSaysNothing` in [engine_test.go](engine/lanhost/engine_test.go) |
| To the 253 addresses next to the iPhone's, which on most home networks are all of your Wi-Fi, it sends a card for each server that works, every 2 seconds. A card holds the server's name in your list, its Minecraft version, protocol and game mode, how many players are on it, a number made from the server's random id, and a random value. The console lists servers from these cards. | [engine.go](engine/lanhost/engine.go), [mux.go](engine/lanhost/mux.go), [nethernet.go](engine/lanhost/nethernet.go) | [engine_test.go](engine/lanhost/engine_test.go) |
| To `register-join.mcbi.ai` it sends the address and port of a server that has no HTTPS, and an empty request that asks whether joining works: when the engine starts, when you add or change a server, and then every 5 minutes, or every 30 seconds while joining does not work. For a server with HTTPS it sends neither. | [route.go](engine/lanhost/route.go) | [engine_test.go](engine/lanhost/engine_test.go) |
| Each time the engine starts with a saved server, which is when you open the app or come back to it, it asks `register-join.mcbi.ai` for the packet file, for every player. The request holds nothing about you, your servers or your iPhone. It names the hash of the packet file that the app has, so that the same file is not sent again. | [packets.go](engine/lanhost/packets.go) | `TestPacketRequestSaysNothing` in [packets_test.go](engine/lanhost/packets_test.go) |
| The engine checks the whole packet file before it uses it, and refuses it if one check fails. The file can't change the address that a console is sent to. | [packets.go](engine/internal/packets/packets.go), [bedrock.go](engine/lanhost/bedrock.go) | [packets_test.go](engine/internal/packets/packets_test.go), `TestDownloadedPacketsKeepTheAddress` in [packets_test.go](engine/lanhost/packets_test.go) |
| When a console joins, it sends the iPhone its `Login` packet, which holds the player's sign-in. The engine does not read, store or log what is in it. | [bedrock.go](engine/lanhost/bedrock.go) | None |
| When the app can't read or save its list or the packet file, it writes an error code to the iPhone's log, without names or addresses. | [ServerStore.swift](app/Sources/ServerStore.swift), [PacketStore.swift](app/Sources/Packets/PacketStore.swift), [EngineRunner.swift](app/Sources/EngineRunner.swift) | [ServerTests.swift](app/Tests/ServerTests.swift), except for reading the packet file |
| The engine writes messages about servers, with their names and addresses, to the app's error output. The app does not save or send that output. A message about a failed connection can name the console's address on your Wi-Fi. | [engine.go](engine/lanhost/engine.go), [mux.go](engine/lanhost/mux.go), [EngineRunner.swift](app/Sources/EngineRunner.swift) | None |
| Apple's privacy file in the app says the same in Apple's terms: no tracking, and one kind of data, "Other Data Types", that is kept and used only to make the app work. That is the address and port of a server without HTTPS, and what Cloudflare keeps of each request to mcbi.ai, which includes the IP address. Apple counts a kept IP address as linked to you, so the file says "linked", although there are no accounts. | [PrivacyInfo.xcprivacy](app/Resources/PrivacyInfo.xcprivacy) | [ServerTests.swift](app/Tests/ServerTests.swift) |
| There are no accounts, ads, analytics or tracking. The licenses screen lists all code from others that is in the app. | [Licenses.json](app/Resources/Licenses.json), [licenses.py](app/licenses.py) | [ServerTests.swift](app/Tests/ServerTests.swift) |

## What the forwarder does

A console refuses to join a server that has no HTTPS. For such a server, the console sends its join to
the forwarder, a Cloudflare Worker at `<id>-join.mcbi.ai`, which passes it on to the server. **The
player's sign-in to that server passes through the forwarder.** From the forwarder to the server it
travels without encryption, because that is all the server offers. A join to a server with
HTTPS never uses the forwarder.

| Statement | Where the code shows it | Test |
| --- | --- | --- |
| It serves the packet file to every app. It stores and logs nothing about that request. | [packets.ts](forwarder/src/packets.ts) | "stores and logs nothing about a request for the packet file" in [packets.test.ts](forwarder/test/packets.test.ts) |
| It passes on only the two requests of a join. The game itself does not go through it. | [index.ts](forwarder/src/index.ts) | "forwards only the two join requests" in [index.test.ts](forwarder/test/index.test.ts) |
| It stores each server's address, port, id and the date it was last used, and two counters a day for the whole service. It stores nothing about players: no sign-in, no request, no IP address. | [registry.ts](forwarder/src/registry.ts) | "stores host, port, id and date only" |
| It deletes a server that nobody used for 90 days. Cloudflare can restore the storage to any point of the last 30 days, so a deleted server stays in that history for up to 30 days more. | [registry.ts](forwarder/src/registry.ts) | "deletes servers that were not used for 90 days" |
| It never logs. Cloudflare's logs for it are off. | [vite.config.ts](forwarder/vite.config.ts), [cloudflare.config.ts](forwarder/cloudflare.config.ts) | "logs nothing" |
| To limit how often one caller can ask, it gives Cloudflare's rate limiter a keyed hash of the IP address, never the address. | [index.ts](forwarder/src/index.ts) | "limits callers, and gives the limiter only a hash of the address" |
| To limit how many joins one caller can use up in a day, it counts them under the same hash. The counts are only in memory. They are never stored, and they are gone with the first join of the next day or when Cloudflare restarts the object. | [registry.ts](forwarder/src/registry.ts) | "has a daily limit per caller, which stops nobody else" and "stores host, port, id and date only" |
| It removes headers that the game did not send, such as the ones that hold the player's IP address. | [request.ts](forwarder/src/request.ts) | "passes the join on and leaves out what Cloudflare adds" |
| It connects only to public addresses, and checks the address for every request. It passes a sign-in on only after the server has answered like a Minecraft server. | [address.ts](forwarder/src/address.ts), [index.ts](forwarder/src/index.ts) | "refuses hosts that are not public" and the three tests after it |
| It passes no redirect, cookie or web page from a server on under the mcbi.ai name. | [index.ts](forwarder/src/index.ts) | "passes no page, cookie or redirect on" |

mcbi.ai runs on Cloudflare. For every site there, Cloudflare keeps the IP address, time, web address
and app name of requests for 31 days. It keeps no request bodies or sign-ins there.

## What this repository can't prove

- That the forwarder on Cloudflare runs this code, and what Cloudflare itself does with a request. The
  mcbi.ai [privacy page](https://mcbi.ai/privacy) says what mcbi.ai keeps.
- What a server does with the join and the sign-in it receives. That is the same as when you join it
  without this app.
- What other devices on your Wi-Fi do with the cards. Any of them can read the names of your servers.

## Report a security problem

Use "Report a vulnerability" on the repository's
[Security tab](https://github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/security), not a public
issue.
