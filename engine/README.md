# Engine

The Go engine of the MCBI app. It is [NetherNetProxy](https://github.com/FlowLabsWorks/NetherNetProxy)
at commit `c8173c9c91a552dd12f46f7f377fb44b7a651294` (MIT, see `LICENSE` and `THIRD_PARTY_NOTICES.md`),
turned from a command into the package `lanhost`.

Changes from upstream:

- `lanhost/engine.go` is new: start, stop, the list of servers, checking a server, reports, and the
  `direct` mode.
- `lanhost/route.go` is new: it decides where a console is sent, and registers a server without HTTPS
  with the forwarder.
- `lanhost/packets.go` is new: it asks the forwarder for a newer packet file.
- `lanhost/mux.go` is the rest of upstream's `main.go`. It can ignore discovery requests, and it stops
  announcing a server that does not answer.
- Server info is asked over HTTPS and HTTP at once. HTTPS wins if both answer.
- The card shows the server's name in the app instead of the name that the server reports.
- The recorded packets are in a file, `internal/packets/packets.json`. Their bytes are upstream's.

Test on a Mac, with the console on the same network:

```sh
go build -o bin/lanhost ./cmd/lanhost
./bin/lanhost -v play.example.com:19132     # or -mode listen, and any number of servers
```

`-transfer host:port` points the Transfer packet somewhere else, for example at an HTTPS tunnel to
the server. It is a test option; the app does not use it.

`../CONTRIBUTING.md` says how to run the tests.
