# Keeping up with Minecraft updates

The engine is independent of the game version in almost every respect: the version on the LAN card is
read from the real server, and the client's protocol number is not checked. The one version-dependent part is the
set of **server packets replayed before the Transfer**, in `internal/packets/packets.json`. They were
recorded from Minecraft Bedrock 26.60 (protocol 2225).

## The packet file

`internal/packets/packets.json` is the only copy of the packets. The engine has it built in.
The forwarder serves it, and the app asks for it each time it starts with a saved server, so new
packets need no App Store update. `internal/packets/packets.go` checks it.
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

## A new Minecraft version

Mojang publishes the schemas of all Bedrock packets in
[Mojang/bedrock-protocol-docs](https://github.com/Mojang/bedrock-protocol-docs), with a tag per
release and per preview. A changed schema does not prove that a join fails, and the schemas do not
show new packets in the login sequence or new checks in the client. When the console runs the new
version, join through the proxy. If that hangs, re-record the templates (below).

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
