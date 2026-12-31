# Forwarder

The Cloudflare Worker `mcbi-join`. Consoles on 26.70 do not join a server that only offers plain
HTTP. This Worker gives any such server an HTTPS address, `<id>-join.mcbi.ai`, and passes on only the
two requests of a join, `GET /v1/join` and `POST /v1/join/<id>`. Game traffic does not go through it.

The app registers a server by itself. By hand:

```sh
curl https://register-join.mcbi.ai/v1/servers -H 'content-type: application/json' \
	-d '{"host": "play.example.com", "port": 19132}'
```

It also serves the packet file, `../engine/internal/packets/packets.json`, at
`https://register-join.mcbi.ai/v1/packets`, so that new packets need no App Store update. The file goes
into the Worker when it is built.

What it accepts, limits and stores is in `../docs/requirements.md`.

| File              | Holds                                                               |
| ----------------- | ------------------------------------------------------------------- |
| `src/index.ts`    | registering, forwarding, and what is passed on                      |
| `src/packets.ts`  | the packet file                                                     |
| `src/request.ts`  | what is taken from the console's request                            |
| `src/address.ts`  | which hosts and addresses are allowed                               |
| `src/http.ts`     | the request to the server, over a TCP socket to the checked address |
| `src/registry.ts` | the Durable Object with the servers and the daily limits            |

## On Cloudflare

- The zone needs one proxied DNS record, `AAAA * 100::`.
- The Worker needs one secret, `ID_KEY`. The key makes the ids: changing it gives every server a new
  hostname, which the app then picks up by itself.
- The route `*-join.mcbi.ai/*` must fail closed: over Cloudflare's daily request limit it answers with
  an error instead of passing the request on without the Worker. `request_limit_fail_open` is `false`
  in `GET /zones/<zone>/workers/routes`.
- Cloudflare can restore a Durable Object to any point of the last 30 days, so a deleted server stays
  in that history for up to 30 days more.

`../CONTRIBUTING.md` says how to test, deploy, undo a deploy and turn it off.
