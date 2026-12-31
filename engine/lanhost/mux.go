package lanhost

// The discovery socket and the announced worlds, from upstream's main.go. Upstream's command line
// is replaced by Engine (engine.go) and cmd/lanhost.

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"hash/fnv"
	"log/slog"
	"net"
	"strconv"
	"sync"
	"time"
)

// mux owns the single UDP discovery socket and routes packets to the worlds.
type mux struct {
	conn net.PacketConn
	log  *slog.Logger
	ctx  context.Context

	mu     sync.RWMutex
	peers  map[uint64]peerEntry // client network ID -> last address
	worlds map[uint64]*world

	rel *reliability

	// direct ignores discovery requests: the cards are pushed by Engine instead.
	direct bool
	// dump logs the ID and size of every Bedrock packet.
	dump    bool
	router  *router
	packets *packetSource
	// refresh is the pause between two questions to a server.
	refresh time.Duration
	// onChange is called after the state of a world changed; nil in tests that do not need it.
	onChange func()

	// sem bounds simultaneous connection setups; every setup allocates an ICE agent.
	sem chan struct{}
}

const (
	maxNegotiations = 16
	peerTTL         = 15 * time.Minute
	// refreshInterval is chosen: a changed status shows within a minute, and a server gets few requests.
	refreshInterval = 30 * time.Second
)

type peerEntry struct {
	addr net.Addr
	seen time.Time
	// version is the discovery version of the client; above zero it takes reliable signals.
	version uint64
}

// add makes the mux route packets to a world.
func (m *mux) add(w *world) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.worlds[w.id] = w
}

func (m *mux) remove(w *world) {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.worlds, w.id)
}

// pruneLoop forgets clients that have not been heard from for a while.
func (m *mux) pruneLoop() {
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	for {
		select {
		case <-m.ctx.Done():
			return
		case <-t.C:
			m.mu.Lock()
			for id, p := range m.peers {
				if time.Since(p.seen) > peerTTL {
					delete(m.peers, id)
				}
			}
			m.mu.Unlock()
		}
	}
}

func (m *mux) run() {
	buf := make([]byte, 65535)
	for {
		n, addr, err := m.conn.ReadFrom(buf)
		if err != nil {
			if m.ctx.Err() == nil {
				m.log.Error("read discovery", "error", err)
			}
			return
		}
		pk, err := openPacket(buf[:n])
		if err != nil {
			m.log.Debug("unreadable packet", "from", addr.String(), "bytes", n, "error", err)
			continue
		}
		m.mu.RLock()
		_, ours := m.worlds[pk.sender]
		m.mu.RUnlock()
		if ours {
			continue
		}
		if m.direct && pk.kind == pktRequest {
			m.log.Debug("discovery request ignored", "from", addr.String(), "sender", pk.sender, "version", pk.version)
			continue
		}
		m.mu.Lock()
		m.peers[pk.sender] = peerEntry{addr: addr, seen: time.Now(), version: pk.version}
		m.mu.Unlock()

		switch pk.kind {
		case pktRequest:
			m.log.Debug("discovery request", "from", addr.String(), "sender", pk.sender, "version", pk.version)
			m.mu.RLock()
			for _, w := range m.worlds {
				if card := w.currentCard(); card != nil {
					_, _ = m.conn.WriteTo(buildResponse(w.id, card), addr)
				}
			}
			m.mu.RUnlock()
		case pktMessage:
			m.mu.RLock()
			w := m.worlds[pk.recipient]
			m.mu.RUnlock()
			if w != nil && pk.reliable {
				// Acknowledge every copy, handle only the first one.
				_, _ = m.conn.WriteTo(buildAck(w.id, pk.sender, pk.nonce, pk.sequence), addr)
				if !m.rel.first(reliableKey{pk.sender, pk.nonce, pk.sequence}) {
					continue
				}
			}
			if w == nil || pk.data == "" || pk.data == "Ping" {
				continue
			}
			sig, err := parseSignal(pk.data)
			if err != nil {
				m.log.Debug("bad signal", "error", err)
				continue
			}
			w.onSignal(pk.sender, sig)
		case pktAck:
			m.rel.acknowledged(reliableKey{pk.sender, pk.nonce, pk.sequence})
		default:
			m.log.Debug("unknown discovery packet", "kind", pk.kind, "bytes", n, "from", addr.String())
		}
	}
}

type negKey struct{ peer, conn uint64 }

// States of one server.
const (
	serverChecking = "checking"
	serverReady    = "ready"
	serverDown     = "down"
	serverJoining  = "joining" // a console was sent to it a moment ago
	// serverNotForwarded means that it answers, but needs the forwarder, which does not work now or
	// did not take it.
	serverNotForwarded = "not-forwarded"
)

// joiningTime is how long a server stays in the joining state after the Transfer packet. Chosen: the
// iPhone can't see when the console is in.
var joiningTime = 10 * time.Second

// world is one announced server.
type world struct {
	m     *mux
	cfg   WorldConfig // without the name, which can change
	id    uint64
	log   *slog.Logger
	nonce string
	stop  context.CancelFunc
	wake  chan struct{} // asks for a refresh now

	mu    sync.Mutex
	name  string
	info  serverInfo // the last answer
	known bool       // info or a failure is there
	up    bool
	// notForwarded says why it is not up.
	notForwarded bool
	// joined is when the last Transfer packet was sent.
	joined time.Time
	// target is where the Transfer packet points.
	target WorldConfig
	// fixed keeps the target; see Engine.SetTestTransfer.
	fixed bool
	negs  map[negKey]*negotiation
}

func newWorld(m *mux, s server) *world {
	h := fnv.New64a()
	_, _ = h.Write([]byte(s.ID))
	nonce := make([]byte, 16)
	_, _ = rand.Read(nonce)
	cfg := s.config()
	return &world{
		m: m, cfg: cfg, name: s.Name, id: h.Sum64() | 1<<62, nonce: hex.EncodeToString(nonce),
		log: m.log.With("world", s.Name), wake: make(chan struct{}, 1), stop: func() {},
		negs: map[negKey]*negotiation{},
	}
}

// currentCard returns the card for the console's Worlds tab, or nil if the server is not announced. The
// console shows two lines, and both are the player's name for the server. What the server reports there
// is often an advert.
func (w *world) currentCard() []byte {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.up {
		return nil
	}
	return serverCard{
		Name: w.name, Version: w.info.Version, Level: w.name, Nonce: w.nonce,
		Protocol: w.info.Protocol, Players: w.info.Players, Max: w.info.MaxPlayers, GameType: w.info.GameType,
	}.marshal()
}

func (w *world) rename(name string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.name = name
}

// recheck forgets the last answer and asks the server again now.
func (w *world) recheck() {
	w.mu.Lock()
	if !w.up {
		w.known = false
	}
	w.mu.Unlock()
	select {
	case w.wake <- struct{}{}:
	default:
	}
}

func (w *world) state() (state string, players, max int32) {
	w.mu.Lock()
	defer w.mu.Unlock()
	switch {
	case !w.known:
		return serverChecking, 0, 0
	case w.notForwarded:
		return serverNotForwarded, 0, 0
	case !w.up:
		return serverDown, 0, 0
	case time.Since(w.joined) < joiningTime:
		return serverJoining, w.info.Players, w.info.MaxPlayers
	}
	return serverReady, w.info.Players, w.info.MaxPlayers
}

func (w *world) changed() {
	if w.m.onChange != nil {
		w.m.onChange()
	}
}

func (w *world) refreshLoop(ctx context.Context) {
	for {
		w.refresh(ctx)
		select {
		case <-ctx.Done():
			return
		case <-w.wake:
		case <-time.After(w.m.refresh):
		}
	}
}

// refresh asks the server for its info and finds out where to send consoles. A server that does not
// answer, or that a console could not reach, is not announced.
func (w *world) refresh(ctx context.Context) {
	info, url, err := fetchEither(ctx, w.cfg)
	target := w.target
	notForwarded := false
	if err == nil && !w.fixed {
		target, err = w.m.router.target(ctx, w.cfg, url, w.forwarderAge())
		notForwarded = err != nil
	}
	if ctx.Err() != nil {
		return
	}
	w.mu.Lock()
	first := err == nil && !w.up
	w.known, w.up, w.notForwarded = true, err == nil, notForwarded
	if err == nil {
		w.info, w.target = info, target
	}
	w.mu.Unlock()
	w.changed()
	if err != nil {
		w.log.Warn("server not available", "error", err)
		return
	}
	w.log.Debug("server info", "url", url, "version", info.Version, "protocol", info.Protocol, "players", info.Players)
	if first {
		w.log.Info("world announced", "version", info.Version, "id", w.id, "target", target.Host, "port", target.Port)
	}
}

// forwarderAge is how old the forwarder's last answer may be. The engine starts with new worlds, and a
// server that is added or gets another address is one too, so each of these asks the forwarder now.
func (w *world) forwarderAge() time.Duration {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.known {
		return freshAge
	}
	return w.m.router.aliveAge
}

// sendSignal delivers a signaling message to a client over LAN discovery.
func (w *world) sendSignal(peer uint64, s signal) {
	w.m.mu.RLock()
	entry, ok := w.m.peers[peer]
	w.m.mu.RUnlock()
	addr := entry.addr
	if !ok {
		w.log.Debug("no address for peer", "peer", peer)
		return
	}
	text := s.String()
	if len(text) > 1140 {
		w.log.Warn("LAN message exceeds 1140 bytes; clients may drop it", "bytes", len(text), "type", s.typ)
	}
	w.log.Debug("signal out", "type", s.typ, "bytes", len(text))
	if entry.version > 0 {
		w.m.rel.send(w.m.conn, addr, w.id, peer, text)
		return
	}
	_, _ = w.m.conn.WriteTo(buildMessage(w.id, peer, text), addr)
}

// onSignal handles a signaling message addressed to this world.
func (w *world) onSignal(peer uint64, s signal) {
	key := negKey{peer, s.connID}
	w.log.Debug("signal in", "type", s.typ, "bytes", len(s.data))
	switch s.typ {
	case sigOffer:
		select {
		case w.m.sem <- struct{}{}:
		default:
			w.log.Warn("too many simultaneous connection setups, offer dropped", "peer", peer)
			w.sendSignal(peer, signal{typ: sigError, connID: s.connID, data: strconv.Itoa(errCodeCreatePeerConnection)})
			return
		}
		w.mu.Lock()
		if _, dup := w.negs[key]; dup {
			w.mu.Unlock()
			<-w.m.sem
			return
		}
		n := newNegotiation()
		w.negs[key] = n
		w.mu.Unlock()
		go func() {
			defer func() { <-w.m.sem }()
			w.negotiate(s, peer, n, w.transfer)
			w.mu.Lock()
			delete(w.negs, key)
			w.mu.Unlock()
		}()
	case sigCandidate:
		w.mu.Lock()
		n := w.negs[key]
		w.mu.Unlock()
		if n != nil {
			select {
			case n.cands <- s.data:
			default:
			}
		}
	case sigError:
		w.mu.Lock()
		n := w.negs[key]
		w.mu.Unlock()
		if n != nil {
			n.abortOnce.Do(func() { close(n.abort) })
		}
	}
}

func (w *world) transfer(conn *nnConn) {
	w.mu.Lock()
	to := w.target
	w.mu.Unlock()
	target := fmt.Sprintf("%s:%d", to.Host, to.Port)
	w.log.Info("console joined, transferring", "target", target)
	if err := serveTransfer(conn, w.m.packets.current(), to.Host, to.Port, w.log, w.m.dump, w.transferred); err != nil {
		w.log.Warn("session ended", "error", err)
		return
	}
	w.log.Info("console transferred", "target", target)
}

func (w *world) transferred() {
	w.mu.Lock()
	w.joined = time.Now()
	w.mu.Unlock()
	w.changed()
	time.AfterFunc(joiningTime+10*time.Millisecond, w.changed)
}
