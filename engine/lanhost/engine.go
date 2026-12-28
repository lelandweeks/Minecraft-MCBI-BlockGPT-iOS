// Package lanhost shows remote Minecraft Bedrock servers as LAN worlds. When a console joins one, it
// sends a Transfer packet, and the console connects to the real server itself.
//
// It is NetherNetProxy (https://github.com/FlowLabsWorks/NetherNetProxy, MIT) turned into a package.
// Engine is the part the iPhone app and cmd/lanhost use; its exported API is limited to types
// that gomobile can bind.
package lanhost

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"log/slog"
	"net"
	"os"
	"sync"
	"time"
)

// Ways to announce the server.
const (
	// ModeDirect sends the card to every address of the Wi-Fi's /24 without being asked.
	ModeDirect = "direct"
	// ModeListen answers the console's broadcast requests. iOS needs an entitlement for this.
	ModeListen = "listen"
)

// Values of "status" in the report to the StatusListener.
const (
	StatusStopped         = "stopped"
	StatusRunning         = "running"
	StatusNoWiFi          = "no-wifi"
	StatusLocalNetworkOff = "local-network-off"
)

const (
	discoveryPort = 7551 // Minecraft's
	// announceInterval is chosen: a server shows soon after the Worlds tab opens.
	announceInterval = 2 * time.Second
	// blockedSweeps is how many sweeps in a row must fail completely before the network counts as
	// blocked. A single one can fail while Wi-Fi is changing.
	blockedSweeps = 2
)

// StatusListener receives a report on every change, as JSON:
//
//	{"status": "running", "announced": true, "servers": [{"id": "…", "state": "ready", "players": 4, "max": 100}]}
//
// state is checking, ready, down, not-forwarded or joining. announced is whether the last card could
// be sent, so on an iPhone it means that Local Network is allowed. It is called from background goroutines, one call at a
// time, and must not call the engine itself.
type StatusListener interface {
	OnStatus(report string)
}

type report struct {
	Status    string         `json:"status"`
	Announced bool           `json:"announced"`
	Servers   []serverReport `json:"servers"`
}

type serverReport struct {
	ID      string `json:"id"`
	State   string `json:"state"`
	Players int32  `json:"players"`
	Max     int32  `json:"max"`
}

// Engine announces the servers between Start and Stop. It can be started again after Stop.
type Engine struct {
	mode     string
	iface    string
	listener StatusListener
	log      *slog.Logger
	dump     bool
	router   *router
	packets  *packetSource

	// transferTo replaces every server in the Transfer packet; see SetTestTransfer.
	transferTo WorldConfig

	// Replaced in tests.
	bind    string
	refresh time.Duration
	targets func(self net.IP) []net.Addr

	control sync.Mutex // serialises Start, Stop and SetServers
	cancel  context.CancelFunc
	ctx     context.Context
	conn    net.PacketConn
	mux     *mux
	tasks   sync.WaitGroup

	mu       sync.Mutex // guards the fields below and the order of the reports
	running  bool
	noWiFi   bool
	blocked  bool
	sent     bool // the last card, in direct mode
	servers  []server
	worlds   map[string]*world // by server id, while running
	reported string
}

// NewEngine returns a stopped engine without servers. iface is the Wi-Fi interface ("en0" on an
// iPhone); empty picks the first en* interface with an IPv4 address. forwarder is the address of the
// forwarder, ForwarderURL outside of tests. debug turns on debug logging and packet IDs.
func NewEngine(mode, iface, forwarder string, debug bool, listener StatusListener) (*Engine, error) {
	if mode != ModeDirect && mode != ModeListen {
		return nil, fmt.Errorf("unknown mode %q", mode)
	}
	packets, err := newPacketSource(forwarder + packetsPath)
	if err != nil {
		return nil, err
	}
	level := slog.LevelInfo
	if debug {
		level = slog.LevelDebug
	}
	return &Engine{
		mode: mode, iface: iface, listener: listener, dump: debug, router: newRouter(forwarder + serversPath), packets: packets,
		log:     slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: level})),
		bind:    fmt.Sprintf(":%d", discoveryPort),
		refresh: refreshInterval,
		targets: directTargets,
		worlds:  map[string]*world{},
	}, nil
}

// SetTestTransfer sends consoles to another "host:port" than the real server. It is for tests from
// the command line only, and must be called before Start.
func (e *Engine) SetTestTransfer(addr string) error {
	to, err := parseServerArg(addr)
	if err != nil {
		return err
	}
	e.transferTo = to
	return nil
}

// SetPacketKeeper sets who keeps a new packet file. It must be called before Start.
func (e *Engine) SetPacketKeeper(keeper PacketKeeper) { e.packets.keeper = keeper }

// UseKeptPackets reads the packet file that was kept last at path and uses it, unless the built-in one
// has a higher revision. Without a file it does nothing. It fails if the file can't be used, and the
// engine goes on with the one it has.
func (e *Engine) UseKeptPackets(path string) error {
	content, err := os.ReadFile(path) //nolint:gosec // the app's file, not a path from outside
	if errors.Is(err, fs.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("read the kept packets: %w", err)
	}
	return e.packets.use(content)
}

// CheckResult is what Check finds out about a server.
type CheckResult struct {
	// NotForwarded is set if the server answered, but needs the forwarder, which does not work now or
	// did not take it. No console can be sent to it now.
	NotForwarded bool
}

// Check asks a server for its info and finds out whether a console can be sent to it. It fails only
// if the server does not answer. It can take up to 40 seconds.
func (e *Engine) Check(host string, port int) (*CheckResult, error) {
	if host == "" || port < 1 || port > 65535 {
		return nil, errors.New("not an address and port")
	}
	cfg := WorldConfig{Host: host, Port: uint16(port)}
	_, url, err := fetchEither(context.Background(), cfg)
	if err != nil {
		return nil, err
	}
	result := &CheckResult{}
	if _, err := e.router.target(context.Background(), cfg, url, freshAge); err != nil {
		e.log.Warn("server not forwarded", "error", err)
		result.NotForwarded = true
	}
	return result, nil
}

// SetServers replaces the list of servers, a JSON array of {"id", "name", "host", "port"}. While the
// engine runs, only what changed is started or stopped.
func (e *Engine) SetServers(list string) error {
	servers, err := parseServers(list)
	if err != nil {
		return err
	}
	e.control.Lock()
	defer e.control.Unlock()
	e.mu.Lock()
	e.servers = servers
	e.mu.Unlock()
	if e.cancel != nil {
		e.applyServers()
	}
	e.report()
	return nil
}

// applyServers makes the running worlds match the list. e.control is held.
func (e *Engine) applyServers() {
	e.mu.Lock()
	defer e.mu.Unlock()
	wanted := map[string]server{}
	for _, s := range e.servers {
		wanted[s.ID] = s
	}
	for id, w := range e.worlds {
		s, ok := wanted[id]
		if ok && s.Host == w.cfg.Host && s.Port == w.cfg.Port {
			w.rename(s.Name)
			continue
		}
		w.stop()
		delete(e.worlds, id)
		e.mux.remove(w)
	}
	for _, s := range e.servers {
		if e.worlds[s.ID] != nil {
			continue
		}
		w := newWorld(e.mux, s)
		if e.transferTo.Host != "" {
			w.target, w.fixed = e.transferTo, true
		}
		ctx, cancel := context.WithCancel(e.ctx)
		w.stop = cancel
		e.worlds[s.ID] = w
		e.mux.add(w)
		e.tasks.Go(func() { w.refreshLoop(ctx) })
	}
}

// currentWorlds returns the running worlds in the order of the list.
func (e *Engine) currentWorlds() []*world {
	e.mu.Lock()
	defer e.mu.Unlock()
	var out []*world
	for _, s := range e.servers {
		if w := e.worlds[s.ID]; w != nil {
			out = append(out, w)
		}
	}
	return out
}

// Start begins announcing. It does nothing if the engine is already running.
func (e *Engine) Start() error {
	e.control.Lock()
	defer e.control.Unlock()
	if e.cancel != nil {
		return nil
	}
	conn, err := (&net.ListenConfig{}).ListenPacket(context.Background(), "udp4", e.bind)
	if err != nil {
		return fmt.Errorf("listen for LAN discovery: %w", err)
	}
	e.ctx, e.cancel = context.WithCancel(context.Background())
	e.conn = conn
	e.mux = &mux{
		conn: conn, log: e.log, ctx: e.ctx, peers: map[uint64]peerEntry{}, worlds: map[uint64]*world{},
		rel: newReliability(), sem: make(chan struct{}, maxNegotiations),
		direct: e.mode == ModeDirect, dump: e.dump, router: e.router, packets: e.packets, refresh: e.refresh, onChange: e.report,
	}
	_, wifiErr := wifiIPv4(e.iface)
	e.mu.Lock()
	e.running, e.noWiFi, e.blocked, e.sent = true, wifiErr != nil, false, false
	e.mu.Unlock()
	e.applyServers()
	e.report()
	e.log.Info("started", "mode", e.mode, "bind", e.bind)

	ctx := e.ctx
	e.tasks.Go(e.mux.pruneLoop)
	e.tasks.Go(e.mux.run)
	e.tasks.Go(func() { e.announceLoop(ctx, conn) })
	if len(e.currentWorlds()) > 0 {
		e.tasks.Go(func() { e.updatePackets(ctx) })
	}
	return nil
}

// updatePackets asks for newer packets once. Without an answer the engine goes on with those it has.
func (e *Engine) updatePackets(ctx context.Context) {
	if err := e.packets.update(ctx); err != nil && ctx.Err() == nil {
		e.log.Warn("no new packets", "error", err)
	}
}

// Stop ends announcing and any join in progress, and frees the port before it returns.
func (e *Engine) Stop() {
	e.control.Lock()
	defer e.control.Unlock()
	if e.cancel == nil {
		return
	}
	e.cancel()
	_ = e.conn.Close()
	e.tasks.Wait()
	e.cancel, e.conn, e.mux = nil, nil, nil
	e.mu.Lock()
	e.running, e.sent = false, false
	e.worlds = map[string]*world{}
	e.mu.Unlock()
	e.report()
	e.log.Info("stopped")
}

// report tells the listener about the current state if it changed since the last report.
func (e *Engine) report() {
	e.mu.Lock()
	defer e.mu.Unlock()
	r := report{Status: StatusRunning, Announced: e.sent, Servers: []serverReport{}}
	switch {
	case !e.running:
		r.Status = StatusStopped
	case e.noWiFi:
		r.Status = StatusNoWiFi
	case e.blocked:
		r.Status = StatusLocalNetworkOff
	}
	for _, s := range e.servers {
		sr := serverReport{ID: s.ID, State: serverChecking}
		if w := e.worlds[s.ID]; w != nil {
			sr.State, sr.Players, sr.Max = w.state()
		}
		r.Servers = append(r.Servers, sr)
	}
	b, err := json.Marshal(r)
	if err != nil || string(b) == e.reported {
		return
	}
	e.reported = string(b)
	e.log.Debug("report", "report", e.reported)
	if e.listener != nil {
		e.listener.OnStatus(e.reported)
	}
}

// announceLoop watches the Wi-Fi address and, in direct mode, sends the cards to the whole /24.
func (e *Engine) announceLoop(ctx context.Context, conn net.PacketConn) {
	tick := time.NewTicker(announceInterval)
	defer tick.Stop()
	failed := 0
	announced := false
	hadWiFi := true
	for {
		self, err := wifiIPv4(e.iface)
		if err == nil && !hadWiFi {
			// Answers from the time without Wi-Fi say nothing.
			for _, w := range e.currentWorlds() {
				w.recheck()
			}
		}
		hadWiFi = err == nil
		if err != nil {
			announced = false
		}
		if err == nil && e.mode == ModeDirect {
			cards, sent := 0, 0
			for _, w := range e.currentWorlds() {
				card := w.currentCard()
				if card == nil {
					continue
				}
				r := sweep(ctx, conn, buildResponse(w.id, card), e.targets(self))
				if ctx.Err() != nil {
					return
				}
				cards++
				sent += r.sent
				if r.sent == 0 {
					e.log.Debug("card not sent", "from", self.String(), "failed", r.failed, "error", r.err)
				}
			}
			if cards > 0 {
				announced = sent > 0
			}
			if cards > 0 && sent == 0 {
				failed++
			} else if sent > 0 {
				failed = 0
			}
		}
		e.mu.Lock()
		e.noWiFi, e.blocked, e.sent = err != nil, failed >= blockedSweeps, announced
		e.mu.Unlock()
		e.report()
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		}
	}
}

type sweepResult struct {
	sent, failed int
	err          error // the last one
}

// sweep sends packet to every target. Addresses without a device can fail; that is expected.
func sweep(ctx context.Context, conn net.PacketConn, packet []byte, targets []net.Addr) sweepResult {
	var r sweepResult
	for i, to := range targets {
		if ctx.Err() != nil {
			return r
		}
		if _, err := conn.WriteTo(packet, to); err != nil {
			r.failed++
			r.err = err
		} else {
			r.sent++
		}
		if i%16 == 15 {
			time.Sleep(time.Millisecond) // do not fill the send buffer in one burst
		}
	}
	return r
}

// directTargets lists the discovery port at every host address of self's /24 except self. The
// network and broadcast addresses are left out: iOS treats those as broadcasts.
func directTargets(self net.IP) []net.Addr {
	ip := self.To4()
	if ip == nil {
		return nil
	}
	out := make([]net.Addr, 0, 253)
	for host := 1; host <= 254; host++ {
		if byte(host) == ip[3] {
			continue
		}
		out = append(out, &net.UDPAddr{IP: net.IPv4(ip[0], ip[1], ip[2], byte(host)), Port: discoveryPort})
	}
	return out
}

// wifiIPv4 returns the IPv4 address of the named interface, or of the first en* interface that has
// one if name is empty.
func wifiIPv4(name string) (net.IP, error) {
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil, fmt.Errorf("list network interfaces: %w", err)
	}
	for _, ifc := range ifaces {
		if ifc.Flags&net.FlagUp == 0 || (name != "" && ifc.Name != name) ||
			(name == "" && (len(ifc.Name) < 2 || ifc.Name[:2] != "en")) {
			continue
		}
		addrs, err := ifc.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			if ipn, ok := a.(*net.IPNet); ok {
				if ip := ipn.IP.To4(); ip != nil && !ip.IsLinkLocalUnicast() {
					return ip, nil
				}
			}
		}
	}
	return nil, errors.New("no Wi-Fi IPv4 address")
}
