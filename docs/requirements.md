# Requirements

MCBI is an iPhone app that makes any Bedrock-ready Minecraft server appear on a console, under Play > Worlds with a blue "LAN world" label. The player adds servers, and from then on only opens the app. It was built for a Nintendo Switch 2 on Minecraft Bedrock 26.70, and tested on Xbox and PlayStation too.

This file says how the parts behave. `docs/screenshots` shows every screen, and `docs/architecture.md` says how the parts fit together.

## How it works

1. The phone announces every saved server on the home Wi-Fi as a LAN world, using Minecraft's NetherNet LAN protocol on UDP port 7551.
2. The console joins one. The phone answers as a minimal host and sends a Bedrock Transfer packet for the real server, or for its forwarder hostname if the server has no working HTTPS.
3. The console joins with the player's account. Through the forwarder go only the HTTPS join requests. Game traffic runs directly between the console and the server, and nothing passes through the phone after the transfer.

## App

### Servers

- Opening the app is the only step. With a saved server it announces by itself. There is no Start or Stop button. It stops in the background and starts again on return. The screen stays awake while the app is open.
- The home screen is the list: one line per server with its name, its status and an arrow. A tap opens Edit. A name that is too long ends in "…". At the accessibility text sizes the status is below the name.
- Every saved server is announced at once. The player picks on the console.
- **Adding:** the player types an address and a port. The port starts as `19132`. Spaces are trimmed, letter case is ignored, and `host:port` pasted into the address field fills both. The address field grows, so that a long address shows whole. The server is checked before it is saved. One that does not answer is not saved, and the form says so. One that answers but has neither HTTPS nor a forwarder hostname is not saved either, and the message is "Servers can't be added right now. Try again later." Adding a server that is already saved does not add it twice.
- **Names:** a new server gets its name from its address. The app splits the address at the dots and leaves out the last part, and also leading parts that only say what the address is for: play, mc, mco, pe, bedrock, geo, join, go, hub, server and www. The first part that is left is the name, with a capital first letter: `play.myworld.example` becomes "Myworld". The name is the full address if that is an IP address, if no part is left, or if another saved server already has the name. The player can type another name, up to 32 characters, and that one never changes by itself. Otherwise the name follows a changed address. Clearing the name brings back the one from the address. The name shows in the app and on both lines of the console's card, so a server's advert never shows.
- **Editing:** a changed address or port is checked before it is saved. A changed name is saved without a check.
- **Removing** is at the bottom of Edit and asks once, with Apple's standard dialog.
- **Storage:** on the phone only. A new install starts with an empty list. A list that can't be read is kept under another name, and the app starts with an empty one. A failed read or save goes to the iPhone's log, without names or addresses.

### States

| Status | When |
|---|---|
| Ready | it answered and is announced |
| Joining | for 10 seconds after a Transfer packet was sent |
| Waiting | before its first answer, and while Wi-Fi or Local Network is off |
| Not answering | it did not answer. It is asked again every 30 seconds and does not stop the others |
| Can't connect | it answers, but needs the forwarder, and the forwarder is down, has reached its daily limit or did not take it. While it works, the forwarder is asked every 5 minutes, so this can show about 5 minutes late. After that it is asked every 30 seconds, so this clears within a minute |

- **No Wi-Fi** and **Local Network is off** are a card above the list.
- **Ready to play** shows once, with a picture of the Worlds tab that has the server's name in it: after the first server was added and a card could be sent, which means that Local Network is allowed. It never shows again.
- **Help** is a sheet behind the ? button. It shows the same picture with the first server's name, or "Server name" if none is saved, and then three things to try, each with a small picture: the same Wi-Fi, leaving the Worlds tab and coming back, and restarting Minecraft. At the accessibility text sizes these are below each other. Privacy, Terms, Licenses, mcbi.ai and the disclaimer are at its end.
- The question about Local Network comes from Apple. The app draws none.

### Look

- SwiftUI, iOS 18 or later, iPhone only, portrait. It follows the phone's light or dark setting and supports larger text sizes, VoiceOver and Reduce Motion.
- Geist and Geist Mono are bundled with their license.
- Name on the Home Screen: `MCBI`. Icon: the 4 by 4 checker on `#0891B2`, filling the whole square.
- Bundle id `ai.mcbi.app`.
- `NSLocalNetworkUsageDescription`: `This is how the console sees the server.`
- Help links to https://mcbi.ai/privacy, https://mcbi.ai/terms and https://mcbi.ai, and opens a list of the open-source licenses.
- No ads, accounts, analytics or tracking. No Minecraft, Mojang, Nintendo or server logos or artwork.

## Engine

- Go, from https://github.com/FlowLabsWorks/NetherNetProxy at commit `c8173c9c91a552dd12f46f7f377fb44b7a651294` (MIT). Its LICENSE and THIRD_PARTY_NOTICES.md stay beside the code, and its tests keep passing. The app uses it through `gomobile bind`. A small command-line program over the same package is for tests on a Mac.
- **Server info:** `https://<host>:<port>/v1/join` and `http://` at once, and HTTPS wins if both answer. Certificates are always checked.
- **Where the console is sent:** if HTTPS answers with a valid certificate, to `<host>:<port>`, and nothing is registered. If only HTTP answers, the engine registers the server and sends the console to `<id>-join.mcbi.ai:443`. It registers again after each app start and once a day, so a deleted hostname comes back by itself. If a server needs the forwarder, the engine also asks the forwarder whether it works: when it starts, when a server is added or changed, every 5 minutes while the answer is yes, and every 30 seconds while it is no. That is a `HEAD` request to the registration address, which counts toward no limit and stores nothing.
- **direct** mode is the only one the app uses: every 2 seconds the card of each answering server goes as unicast to port 7551 at every other address in the phone's IPv4 /24, without being asked. iOS blocks receiving broadcasts unless Apple grants `com.apple.developer.networking.multicast`, which the app does not request. **listen** mode, upstream's behavior, stays for the command-line program.

- **Packets:** the packets that the engine sends to a console come from the packet file. One is built into the app. Each time the engine starts with a saved server, it asks `https://register-join.mcbi.ai/v1/packets` for the file in the background, and nothing waits for the answer. A new file applies to the next join.
  - The request holds only the hash of the last file, as `If-None-Match`. It ends after 15 seconds or 256 KB and follows no redirect.
  - The whole file is refused if one check fails: the format is known, there is a revision and at least one set, no protocol number is there twice, each set has every packet and no other, the hex is valid, a packet has at most 16 KB, `NetworkSettings` keeps the compression, and only zero bytes follow the host and the port in `Transfer`. The engine writes the host and the port itself.
  - A valid file is saved on the iPhone and replaces the saved one, also when its revision is lower. The app uses the saved file, unless the built-in one has a higher revision. It is checked again when it is read.
  - Without an answer or with a file that is refused, the app goes on with what it has, and the player sees nothing.

## Forwarder

The Switch refuses plain HTTP, so a server without HTTPS needs an HTTPS address. The Cloudflare Worker `mcbi-join` in `forwarder/` gives it one.

- **Registering:** `POST https://register-join.mcbi.ai/v1/servers` with `{"host": …, "port": …}`. The forwarder checks the server itself and returns `{"hostname": "<id>-join.mcbi.ai"}`. The id is an HMAC of host and port under a secret key, so it is always the same and can't be guessed from the host.
- **Routing:** one Worker route, `*-join.mcbi.ai/*`, and one proxied DNS record, `AAAA * 100::`.
- **Storage:** one SQLite Durable Object, which is strongly consistent, so a hostname works right after it was registered. It holds host, port, id and last-used date, and two counters per day for the whole service. Nothing about players. Only in its memory, it counts the day's forwarded requests of each caller.
- **Connecting:** a TCP socket to the address the name resolves to, for names and IPv4 addresses alike. The name is resolved and checked again on every request, and the connection goes to the address that was checked, so a name can't change in between. Before a player's sign-in is passed on, the server must answer like a Minecraft server again.
- **Accepted servers:** a public host whose `/v1/join` returns Minecraft's JSON. Refused: private, local, reserved and Cloudflare addresses, `mcbi.ai` and everything below it, and hosts on the block list.
- **Forwarded:** `GET /v1/join` and `POST /v1/join/<id>` only. Redirects are not followed and not passed on. Request bodies are limited to 64 KB, responses to 256 KB, and a request to the server to 10 seconds. A sign-in takes two, because the check goes first. The answer to a `GET` is passed on only if it is Minecraft's. An answer keeps its status, body and content type; no other header of the server is passed on, because the hostname is below `mcbi.ai`.
- **Health check:** `HEAD https://register-join.mcbi.ai/v1/servers` gives 405 if a join would be passed on now. It says nothing about the limits of a caller. It gives 503 if the forwarder is turned off, the day's forwarded requests are used up, or the servers can't be read. It has no body and does not say which.
- **Packet file:** `GET https://register-join.mcbi.ai/v1/packets` answers with `engine/internal/packets/packets.json`, byte for byte. Its ETag is the SHA-256 of the content, and a matching `If-None-Match`, weak or not, gets an empty 304. Other methods get 405. It uses no storage and counts toward no limit of the forwarder.
- **Over Cloudflare's daily limit** the route fails closed: every request gets Cloudflare's error, and none passes without the Worker.
- **Deleting:** servers not used for 90 days.
- **Settings**, in `forwarder/cloudflare.config.ts`: `ENABLED` turns the whole forwarder off, and `BLOCKED_HOSTS` refuses hosts, everything below them, and addresses.
- **Privacy:** a player's sign-in to a server passes through. The forwarder never logs or stores bodies, tokens, headers or player addresses. Cloudflare itself keeps the IP address, time, hostname, path and user agent of requests in the zone's analytics for 31 days, for every site on it. It keeps no bodies or tokens there.
- The forwarder removes the headers that the game did not send, such as the ones Cloudflare adds.

| Limit | Number | Protects |
|---|---|---|
| Registrations per caller | 10 a minute | other hosts from being scanned through the forwarder |
| Forwarded requests per caller | 60 a minute (a join is about 2) | one server from being flooded through the forwarder |
| Forwarded requests per caller | 200 a day (about 100 joins) | the day's requests of all from being used up by one caller |
| Checks of servers not yet registered | 500 a day | the registry from being filled, and other hosts from scans by many callers |
| Forwarded requests | 20,000 a day (about 10,000 joins) | the Cloudflare account's quota and bill |

A caller is an IPv4 address or an IPv6 /64, kept only as a keyed hash: in Cloudflare's rate limiter for a minute, and in the memory of the Durable Object until the first forwarded request of the next day or until Cloudflare restarts the object. The two limits a minute are approximate and count per Cloudflare location. The daily ones start again at 00:00 UTC. The ones for all are exact. The one per caller starts again when the object does, and a request over it gets 429 and does not count toward the 20,000. The object remembers 10,000 callers. Above that, a new caller is not counted and can still join, within the other limits.
