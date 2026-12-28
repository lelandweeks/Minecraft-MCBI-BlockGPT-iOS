# Keeping up with Minecraft updates

The engine is independent of the game version in almost every respect: the version on the LAN card is
read from the real server, and the client's protocol number is not checked. The one version-dependent part is the
set of **server packets replayed before the Transfer**, in `internal/packets/packets.json`. They were
recorded from Minecraft Bedrock 26.60 (protocol 2225).

## The packet file

`internal/packets/packets.json` is the only copy of the packets. The engine has it built in, and the
protocol watch reads it. The forwarder serves it, and the app asks for it each time it starts with a
saved server, so new packets need no App Store update. `internal/packets/packets.go` checks it.
[CONTRIBUTING.md](../../CONTRIBUTING.md) says how to publish it and how to undo that.

- `format` says how to read the file. The engine reads format 1 and refuses any other.
- `revision` goes up by one with every change to the file. The app uses the file from mcbi.ai unless the
  built-in one has a higher revision.
- `sets` holds one or more full sets of packets. `protocol` is the lowest Minecraft protocol number that
  a set is for. A console tells its number at the start of a join and gets the set with the highest
  number that is not above its own. Below every set, or without a number, it gets the lowest set.
- `packets` holds the bytes after the packet header, as hex. The names are those of Mojang's schemas.
  `PlayStatusPacket` is the login, and `PlayStatusPacket#spawn` is the spawn.
- `TransferPacket#end` holds what follows the host and the port. The engine always writes those itself.
  Only zero bytes are allowed here.
- `NetworkSettingsPacket` has to keep the threshold of 256 bytes and flate, because the engine
  compresses that way.
- A packet can have 16 KB and the file 256 KB.

The set for 2259 (26.70) differs from the one for 2225 in one more byte each at the end of
`NetworkSettings`, the SCTP recovery profile, and of `Transfer`, for the transfer screen settings.

## Early warning: the protocol watch

Mojang publishes the schemas of all Bedrock packets in
[Mojang/bedrock-protocol-docs](https://github.com/Mojang/bedrock-protocol-docs), with a tag per
release and per preview. The "Protocol watch" workflow (`.github/workflows/protocol-watch.yml`) runs
once a day, hashes the schemas of the packets the proxy replays, builds or reads
(`tools/protocolwatch`) and compares them with `docs/protocol-baseline.json`. For a change in a newer
version it opens an issue labelled `protocol-change` with the schema diff, which notifies the
repository owner. Each change is reported once, also when its issue is closed; a failing run (for example after Mojang restructured
the repository) is reported by GitHub as a failed workflow. GitHub turns scheduled workflows off in a public repository
after 60 days without activity; the Actions tab turns them on again.

### Template check

A schema change often does not touch the bytes the proxy sends: a new optional field that the
recorded packet leaves out, or a boolean that became a one-byte enum, look the same on the wire.
So the issue also answers the question that matters. The bot decodes the packets of the newest set
with the schemas of the baseline version, proves that it gets the recorded bytes back, and writes them with the schemas
of the new version (`internal/schemacodec`). The issue gets one of three labels:

- `templates-unchanged`: every template encodes to identical bytes. The documented change needs no
  template update.
- `templates-changed`: some bytes differ. The issue lists the recorded and the candidate bytes. The
  candidates come from the schemas (new fields get the schema's default, removed ones are dropped)
  and have not been tried on a console.
- `templates-unknown`: the check could not be completed, for example because a schema uses a
  construct the codec does not know. Treat the schema diff as the only information.

### What the watch cannot tell

The watch only sees what Mojang documents. New packets in the login sequence, new checks in the
client or a different meaning of a value are invisible to it, so it does not prove that a join works
or fails, and the issue may be about a preview version that has not reached the consoles yet. When
the console runs the new version:

1. Join through the proxy. If it works, accept the new state:
   `go run ./tools/protocolwatch -update <tag>`, commit `docs/protocol-baseline.json`. If the
   issue listed candidate bytes, take them over first (see "Re-recording the templates", step 3).
2. If the join hangs, re-record the templates (below), then update the baseline.

Run `go run ./tools/protocolwatch` by hand to check right now (`-tags v1.2.3,...` to name tags).

## Symptoms of a changed packet

- The console shows the LAN world, accepts the join, then hangs on "connecting" or returns to the
  menu with an error, **and** the log (`-v`) stops after `StartGame` (packet 11) or after
  `ResourcePackStack` (packet 7) without `console transferred`.
- The server and the game are on a newer version than the proxy was recorded against.

If the join works, nothing needs to be done – packets the proxy does not know are ignored.

## Re-recording the templates

You need *any* server implementation that is current for the new version and joinable from the
console over the LAN list (for example a Bedrock library such as
[gophertunnel](https://github.com/Sandertv/gophertunnel) with a `minecraft.ListenConfig`, a
NetherNet listener and `PacketFunc` set). Log every packet **sent to the client** with its ID and
payload, skipping `Login`:

1. Join the test server from the console and let it complete `StartGame`.
2. Keep the payloads (without the packet header) of: `NetworkSettings` (143), `PlayStatus` (2, login
   success and spawn), `ResourcePacksInfo` (6), `ResourcePackStack` (7), 313, 337, `StartGame` (11),
   `ItemRegistry` (162), `ChunkRadiusUpdated` (70) and 145. Of a `Transfer` (85), keep what follows the
   host and the port.
3. Add a set for the new protocol number to `internal/packets/packets.json`, and raise `revision`. Keep
   the older sets for consoles that are not updated yet. Schema names of the numbers: 313 is
   `JigsawStructureDataPacket`, 337 is `VoxelShapesPacket` and 145 is `CreativeContentPacket`. In
   `StartGame`, replace the name of your world with `transfer` or another name of the same length.
4. `go test ./...`, build, and try it with the console. `TestBytesSentToAConsole` pins the bytes that
   were tried on a console, so it fails for the numbers that get other bytes now. Put the new hash
   there after the join worked.

Run the proxy with `-v` while testing: it logs the ID and size of every packet in both
directions, which shows quickly where the console stops answering.

If a packet's *layout* grew (a new field), the safest route is to take the new bytes unchanged from
the recording – the proxy never interprets these templates.
