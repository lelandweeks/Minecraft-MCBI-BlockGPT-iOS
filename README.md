# MCBI for iPhone

Join Bedrock Minecraft servers from a console. Save the server's address once, and after that just
open the app: the server shows up in Minecraft on your console. No account, no ads.

<table><tr><td>
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dark/04-servers.png">
<img src="docs/screenshots/light/04-servers.png" width="300" alt="The app's list of saved servers, each with its status">
</picture>
</td></tr></table>

## What you need

- An iPhone with iOS 18 or later
- A console with Minecraft, on the same Wi-Fi as the iPhone. Guest Wi-Fi won't work.
- The address and port of a server that takes Bedrock players. Both are usually on the server's site
  or Discord. Java servers need [Geyser](https://geysermc.org).

## Add a server

1. Open MCBI and type the server's address, such as `play.example.com`.
2. Change the port if the server uses another one. It starts as `19132`.
3. Tap Add server.
4. When the iPhone asks about devices on your local network, tap Allow. The console can't see the
   iPhone without it.

The app checks that the server answers before it saves it. To add another one, tap +.

<table><tr><td>
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dark/01-add.png">
<img src="docs/screenshots/light/01-add.png" width="300" alt="The Join a server screen, with fields for the address and the port">
</picture>
</td></tr></table>

## Join on the console

1. Open MCBI on the iPhone and leave it open.
2. On the console, open Minecraft and go to Play, then Worlds.
3. Pick your server. It has a blue "LAN world" label.

Once you are in, you can close the app. You play on the server directly, not through the iPhone.

Next time, start at step 1. There is nothing to tap in the app.

## Name, change or remove a server

Tap a server in the list. The app names a new server after its address, and you can type another
name. It is the one you see on the console. Remove server is at the bottom.

## What each status means

| Status | What it means |
|---|---|
| Ready | The server is on the console. |
| Joining | A console is joining it now. |
| Waiting | The app has not heard from the server yet, or Wi-Fi or Local Network is off. |
| Not answering | The server did not answer. The app keeps trying. |
| Can't connect | The server answers, but the console can't be sent there right now. The app keeps trying. |

## What the app sends

There are no accounts, ads or analytics, and the app never asks for your Microsoft or Nintendo
sign-in. Your list of servers and their names stay on your iPhone.

While the app is open, it sends:

- to each saved server, a request for its name, version and number of players
- to the devices on your Wi-Fi, the name of each server in your list, with its Minecraft version, game
  mode and number of players, so that the console can list it
- to mcbi.ai, each time you open the app with a saved server: a request for the packet file, which holds
  what the app sends to the console. It says nothing about you, your servers or your iPhone, only which
  packet file the app has. That way the app keeps working after a Minecraft update. The app saves the
  file on your iPhone.
- to mcbi.ai, only for servers without HTTPS: the server's address and port, and a check that joining
  works

**Servers without HTTPS.** The console refuses to join these directly, so mcbi.ai passes the join on
to the server. That includes the sign-in your console sends to the server. mcbi.ai does not store or
log it. From mcbi.ai to the server it travels without encryption, because the server offers none. The
game itself does not go through mcbi.ai. To limit how many joins one player can use up, mcbi.ai counts
them for a day under a code made from the IP address, in memory only. mcbi.ai keeps the server's address and port, and the date it
was last used, until nobody has used it for 90 days. A deleted server can stay in Cloudflare's backup
for up to 30 more days.

mcbi.ai runs on Cloudflare, which keeps the IP address, time, web address and app name of each request
for 31 days.

[SECURITY.md](SECURITY.md) lists all of this with the code that shows it.

## FAQ

### The server is not on my console. What do I do?

- Check that the app is open and the server says Ready.
- Check that the iPhone and the console are on the same Wi-Fi, and not on guest Wi-Fi.
- Leave the Worlds tab and open it again.
- Close Minecraft on the console and open it again.

### It says "Local Network is off". How do I turn it on?

Tap Open Settings in the app and turn on Local Network.

### It says "No answer from that server"

Check the address and the port. The server may also be offline, or may not support the way current
versions of Minecraft join servers.

### Does the app have to stay open?

Until you are in. After that you can close it. It does nothing while it is closed or in the
background, so open it again the next time you want to join.

### Can I join a Java server?

Only if it runs [Geyser](https://geysermc.org), which lets Bedrock players in. Ask the server for its
Bedrock address and port.

### Is it free?

Yes.

### Found a problem?

[Open an issue](https://github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/issues). For a security
problem, follow [SECURITY.md](SECURITY.md) instead.

## License

All rights reserved. You can read the code to check what the app does, but not reuse or republish it.
See [LICENSE](LICENSE).

The part that talks to the console is based on
[NetherNetProxy](https://github.com/FlowLabsWorks/NetherNetProxy), which is under the MIT license.

Not an official Minecraft product. Not approved by or associated with Mojang or Microsoft.
