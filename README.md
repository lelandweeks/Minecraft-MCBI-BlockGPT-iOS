# MCBI for iPhone

Your friends are on a Minecraft server, but your console won't let you add it. Add it in MCBI on your
iPhone, and it shows up in Minecraft on your console.

[Get MCBI on the App Store](https://apps.apple.com/app/id6853393333). It's free.

<table><tr><td>
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dark/04-servers.png">
<img src="docs/screenshots/light/04-servers.png" width="300" alt="The app's list of saved servers, each with its status">
</picture>
</td></tr></table>

## Works with

- Nintendo Switch 2 and Nintendo Switch
- Xbox Series X|S and Xbox One
- PlayStation 5 and PlayStation 4

You need an iPhone with iOS 18 or later.

## How to join

1. Add your servers in MCBI. They stay saved. The first time, the iPhone asks about devices on your
   local network. Tap Allow, or the console can't see the iPhone.
2. On your console, open Minecraft and go to Play, then Worlds.
3. Pick a server. Each one has a blue "LAN world" label.

Next time, just open MCBI before you play. Once you're on the server, you can close it.

To change a server's name or address, or to remove it, tap it in the list.

<table><tr><td>
<picture>
<source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dark/01-add.png">
<img src="docs/screenshots/light/01-add.png" width="300" alt="The Join a server screen, with fields for the address and the port">
</picture>
</td></tr></table>

## Good to know

- Your iPhone and your console have to be on the same Wi-Fi. Guest Wi-Fi won't work.
- The server has to let Bedrock players in. Java servers work if they run
  [Geyser](https://geysermc.org). The address and port are on the server's website or Discord.
- Your console may need an online membership.
- There are no DNS or other settings to change on your console.
- No account and no ads.

## For parents

An adult should set up MCBI. It only shows the servers you add. Other people run those servers, with
their own rules and chat, so take a look at a server before you add it.

## What each status means

| Status | What it means |
|---|---|
| Ready | The server is on the console. |
| Joining | A console is joining it now. |
| Waiting | The app has not heard from the server yet, or Wi-Fi or Local Network is off. |
| Not answering | The server did not answer. The app keeps trying. |
| Can't connect | The server answers, but the console can't be sent there right now. The app keeps trying. |

## If a server is not on your console

- Check that MCBI is open and the server says Ready.
- Leave the Worlds tab and open it again.
- Close Minecraft on the console and open it again.
- If MCBI says "Local Network is off", tap Open Settings and turn on Local Network.
- If MCBI says "No answer from that server", check the address and the port. The server may also be
  offline.

## What the app sends

Your list of servers stays on your iPhone. The app never asks for your Microsoft or Nintendo sign-in.
While it is open, it sends:

- to each saved server, a request for its name, version and number of players
- to the devices on your Wi-Fi, each server's name in your list, Minecraft version, game mode and number
  of players
- to mcbi.ai, a request for the newest file of what the app sends to the console. It says nothing about
  you or your servers.
- to mcbi.ai, only for servers without HTTPS, the server's address and port, and a check that joining
  works

**Servers without HTTPS.** Consoles refuse to join these directly, so mcbi.ai passes the join on. That
includes the sign-in your console sends to the server. mcbi.ai does not store or log it, but it travels
from mcbi.ai to the server without encryption, because the server offers none. The game itself does not
go through mcbi.ai.

mcbi.ai deletes a server's address after nobody has used it for 90 days, and Cloudflare, which runs
mcbi.ai, can keep it in a backup for up to 30 more. Cloudflare also keeps the IP address, time, web
address and app name of each request for 31 days.

[SECURITY.md](SECURITY.md) lists all of this with the code that shows it.

## Found a problem?

[Open an issue](https://github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/issues). For a security
problem, follow [SECURITY.md](SECURITY.md) instead.

## License

All rights reserved. You can read the code to check what the app does, but not reuse or republish it.
See [LICENSE](LICENSE).

The part that talks to the console is based on
[NetherNetProxy](https://github.com/FlowLabsWorks/NetherNetProxy), which is under the MIT license.

Not an official Minecraft product. Not approved by or associated with Mojang or Microsoft.
