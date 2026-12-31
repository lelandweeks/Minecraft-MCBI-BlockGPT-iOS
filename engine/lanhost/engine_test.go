package lanhost

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"log/slog"
	"maps"
	"net"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pion/dtls/v3"
	"github.com/pion/sctp"
)

func TestDirectTargets(t *testing.T) {
	got := directTargets(net.IPv4(192, 0, 2, 47))
	if len(got) != 253 {
		t.Fatalf("%d targets, want 253", len(got))
	}
	seen := map[string]bool{}
	for _, a := range got {
		u := a.(*net.UDPAddr)
		ip := u.IP.To4()
		if u.Port != 7551 || ip[0] != 192 || ip[1] != 0 || ip[2] != 2 {
			t.Errorf("unexpected target %v", u)
		}
		if ip[3] == 0 || ip[3] == 47 || ip[3] == 255 {
			t.Errorf("%v must not be a target", u)
		}
		seen[u.String()] = true
	}
	if len(seen) != 253 || !seen["192.0.2.1:7551"] || !seen["192.0.2.254:7551"] {
		t.Errorf("%d different targets", len(seen))
	}
	if directTargets(net.ParseIP("fe80::1")) != nil {
		t.Error("targets for an IPv6 address")
	}
}

const joinInfo = `{"name":"Example","protocol":2259,"version":"26.71","level":"Season 2","players":4,"maxPlayers":100,"gameType":0}`

func joinHandler(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(joinInfo)) }

func testServer(t *testing.T, srv *httptest.Server) WorldConfig {
	t.Helper()
	t.Cleanup(srv.Close)
	host, port := splitHostPort(t, srv.Listener.Addr().String())
	return WorldConfig{Name: "test", Host: host, Port: port}
}

func TestFetchEither(t *testing.T) {
	plain := testServer(t, httptest.NewServer(http.HandlerFunc(joinHandler)))
	info, url, err := fetchEither(context.Background(), plain)
	if err != nil || info.Name != "Example" || !strings.HasPrefix(url, "http://") {
		t.Errorf("plain server: %+v %q %v", info, url, err)
	}
	// httptest's certificate is not from a public authority, so it must be refused.
	untrusted := testServer(t, httptest.NewTLSServer(http.HandlerFunc(joinHandler)))
	if _, url, err := fetchEither(context.Background(), untrusted); err == nil || !strings.Contains(err.Error(), "certificate") {
		t.Errorf("untrusted certificate: %q %v", url, err)
	}
}

func TestInfoRequestSaysNothing(t *testing.T) {
	var got http.Header
	cfg := testServer(t, httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		got = r.Header.Clone()
		joinHandler(w, r)
	})))
	if _, _, err := fetchEither(context.Background(), cfg); err != nil {
		t.Fatal(err)
	}
	want := http.Header{"Accept-Encoding": {"gzip"}, "User-Agent": {"Go-http-client/1.1"}}
	if !maps.EqualFunc(got, want, slices.Equal) {
		t.Errorf("headers %v", got)
	}
}

type reports chan report

func (c reports) OnStatus(s string) {
	var r report
	if err := json.Unmarshal([]byte(s), &r); err != nil {
		panic(err)
	}
	c <- r
}

// expect waits until the status and the states of the servers are as given.
func (c reports) expect(t *testing.T, status string, states ...string) report {
	t.Helper()
	timeout := time.After(5 * time.Second)
	var last report
	for {
		select {
		case last = <-c:
			got := []string{}
			for _, s := range last.Servers {
				got = append(got, s.State)
			}
			if last.Status == status && slices.Equal(got, states) {
				return last
			}
		case <-timeout:
			t.Fatalf("last report %+v, want %s %v", last, status, states)
		}
	}
}

const testHostname = "0123456789abcdef0123456789abcdef-join.mcbi.ai"

// testForwarder registers every server under the same hostname and counts the requests.
func testForwarder(t *testing.T, r *router) *atomic.Int32 {
	t.Helper()
	var count atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.Method == http.MethodHead {
			w.WriteHeader(http.StatusMethodNotAllowed)
			return
		}
		count.Add(1)
		var body struct {
			Host string
			Port int
		}
		if err := json.NewDecoder(req.Body).Decode(&body); err != nil || body.Host == "" || body.Port == 0 ||
			req.Method != http.MethodPost || req.Header.Get("Content-Type") != "application/json" {
			t.Errorf("bad registration: %+v %v", body, err)
		}
		_, _ = w.Write([]byte(`{"hostname":"` + testHostname + `"}`))
	}))
	t.Cleanup(srv.Close)
	r.registerURL = srv.URL
	return &count
}

func listJSON(t *testing.T, servers ...server) string {
	t.Helper()
	b, err := json.Marshal(append([]server{}, servers...))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// console is a stand-in for the game: one UDP socket for discovery and signaling.
type console struct {
	t    *testing.T
	udp  *net.UDPConn
	host *net.UDPAddr
}

const consoleID = 4242

func (c *console) send(b []byte) {
	c.t.Helper()
	if _, err := c.udp.WriteToUDP(b, c.host); err != nil {
		c.t.Fatal(err)
	}
}

// read returns the next packet of the given kind, or false when none arrives in time.
func (c *console) read(kind uint16, wait time.Duration) (discoveryPacket, bool) {
	c.t.Helper()
	buf := make([]byte, 4096)
	_ = c.udp.SetReadDeadline(time.Now().Add(wait))
	for {
		n, _, err := c.udp.ReadFromUDP(buf)
		if err != nil {
			return discoveryPacket{}, false
		}
		pk, err := openPacket(buf[:n])
		if err != nil {
			c.t.Fatal(err)
		}
		if pk.kind == kind {
			return pk, true
		}
	}
}

// loopback stands in for the Wi-Fi, so that no test needs a network. Its name differs by system.
func loopback(t *testing.T) string {
	t.Helper()
	interfaces, err := net.Interfaces()
	if err != nil {
		t.Fatal(err)
	}
	for _, i := range interfaces {
		if i.Flags&net.FlagLoopback != 0 {
			return i.Name
		}
	}
	t.Fatal("no loopback interface")
	return ""
}

// startEngine runs an engine with one server on loopback. push sends its cards to the console.
func startEngine(t *testing.T, mode string, push bool, setup ...func(*Engine)) (*Engine, reports, *console) {
	t.Helper()
	udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = udp.Close() })
	status := make(reports, 64)
	e, err := NewEngine(mode, loopback(t), ForwarderURL, true, status)
	if err != nil {
		t.Fatal(err)
	}
	testForwarder(t, e.router)
	noPackets := httptest.NewServer(http.NotFoundHandler())
	t.Cleanup(noPackets.Close)
	e.packets.url = noPackets.URL
	cfg := testServer(t, httptest.NewServer(http.HandlerFunc(joinHandler)))
	if err := e.SetServers(listJSON(t, server{"a", "My server", cfg.Host, cfg.Port})); err != nil {
		t.Fatal(err)
	}
	e.bind = "127.0.0.1:0"
	e.targets = func(net.IP) []net.Addr {
		if push {
			return []net.Addr{udp.LocalAddr()}
		}
		return []net.Addr{&net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 9}}
	}
	for _, f := range setup {
		f(e)
	}
	if err := e.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(e.Stop)
	status.expect(t, StatusRunning, serverReady)
	return e, status, &console{t: t, udp: udp, host: e.conn.LocalAddr().(*net.UDPAddr)}
}

func worldID(e *Engine) uint64 { return newWorld(&mux{log: e.log}, e.servers[0]).id }

func TestDirectIgnoresRequestsAndHandlesSignals(t *testing.T) {
	t.Parallel()
	e, _, c := startEngine(t, ModeDirect, false)
	c.send(sealPacket(pktRequest, consoleID, nil))
	if _, ok := c.read(pktResponse, 700*time.Millisecond); ok {
		t.Fatal("direct mode answered a discovery request")
	}

	// A broken offer is enough to see the signaling at work: acknowledgement, then an error.
	c.send(buildReliable(consoleID, worldID(e), 7, 1, sigOffer+" 5 not-an-sdp"))
	ack, ok := c.read(pktAck, 2*time.Second)
	if !ok || ack.recipient != consoleID || ack.nonce != 7 || ack.sequence != 1 {
		t.Fatalf("acknowledgement: %+v %v", ack, ok)
	}
	answer, ok := c.read(pktMessage, 2*time.Second)
	if !ok || !strings.HasPrefix(answer.data, sigError+" 5 ") {
		t.Fatalf("signal: %+v %v", answer, ok)
	}
	// Once acknowledged, the engine stops repeating it.
	c.send(buildAck(consoleID, worldID(e), answer.nonce, answer.sequence))
	time.Sleep(100 * time.Millisecond)
	for i := 0; ; i++ {
		if _, ok := c.read(pktMessage, 600*time.Millisecond); !ok {
			break
		}
		if i > 1 {
			t.Fatal("still repeating after the acknowledgement")
		}
	}
}

func TestListenAnswersRequests(t *testing.T) {
	t.Parallel()
	_, _, c := startEngine(t, ModeListen, true)
	if _, ok := c.read(pktResponse, 2500*time.Millisecond); ok {
		t.Fatal("listen mode sent a card without a request")
	}
	c.send(sealPacket(pktRequest, consoleID, nil))
	if _, ok := c.read(pktResponse, 2*time.Second); !ok {
		t.Fatal("no answer to a discovery request")
	}
}

func TestStopFreesPortAndRestarts(t *testing.T) {
	t.Parallel()
	e, status, c := startEngine(t, ModeDirect, true)
	e.bind = c.host.String()
	for range 3 {
		e.Stop()
		status.expect(t, StatusStopped, serverChecking)
		if err := e.Start(); err != nil {
			t.Fatal(err)
		}
		status.expect(t, StatusRunning, serverReady)
	}
	if _, ok := c.read(pktResponse, 5*time.Second); !ok {
		t.Fatal("no card after a restart")
	}
}

// TestDirectJoin plays a whole join: unsolicited card, offer, ICE, DTLS, SCTP, data channel, the
// Bedrock login sequence and the Transfer packet.
func TestDirectJoin(t *testing.T) {
	t.Parallel()
	t.Run("forwarder", func(t *testing.T) { // the test server has no HTTPS
		t.Parallel()
		joinWith(t, "")
	})
	t.Run("test transfer", func(t *testing.T) {
		t.Parallel()
		joinWith(t, "tunnel.example:443")
	})
}

func joinWith(t *testing.T, transfer string, setup ...func(*Engine)) {
	t.Helper()
	e, status, c := startEngine(t, ModeDirect, true, append(setup, func(e *Engine) {
		if transfer != "" {
			if err := e.SetTestTransfer(transfer); err != nil {
				t.Fatal(err)
			}
		}
	})...)
	target := WorldConfig{Host: testHostname, Port: forwarderPort}
	if transfer != "" {
		target = WorldConfig{Host: "tunnel.example", Port: 443}
	}
	card, ok := c.read(pktResponse, 5*time.Second)
	if !ok || card.sender != worldID(e) {
		t.Fatalf("card: %+v %v", card, ok)
	}

	cert, fp, err := newCertificate()
	if err != nil {
		t.Fatal(err)
	}
	offer := "v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=ice-ufrag:cons\r\na=ice-pwd:consolepassword0123456\r\n" +
		"a=fingerprint:sha-256 " + fp + "\r\na=setup:actpass\r\na=max-message-size:262144\r\n"
	c.send(buildReliable(consoleID, card.sender, 9, 1, sigOffer+" 77 "+offer))
	pk, ok := c.read(pktMessage, 3*time.Second)
	if !ok {
		t.Fatal("no answer to the offer")
	}
	c.send(buildAck(consoleID, card.sender, pk.nonce, pk.sequence))
	sig, err := parseSignal(pk.data)
	if err != nil || sig.typ != sigAnswer || sig.connID != 77 {
		t.Fatalf("answer: %+v %v", sig, err)
	}
	attrs := map[string]string{}
	for _, line := range strings.Split(sig.data, "\r\n") {
		if key, value, ok := strings.Cut(strings.TrimPrefix(line, "a="), ":"); ok && attrs[key] == "" {
			attrs[key] = value
		}
	}
	candidate := strings.Fields(attrs["candidate"])
	if len(candidate) < 6 {
		t.Fatalf("no candidate in %q", sig.data)
	}
	port, _ := strconv.Atoi(candidate[5])

	media, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer media.Close()
	peer := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port}
	_, _ = media.WriteToUDP(buildTestRequest(attrs["ice-ufrag"]+":cons", []byte(attrs["ice-pwd"]), true), peer)
	_ = media.SetReadDeadline(time.Now().Add(2 * time.Second))
	if _, _, err := media.ReadFromUDP(make([]byte, 1500)); err != nil {
		t.Fatal("connectivity check not answered: ", err)
	}
	_ = media.SetReadDeadline(time.Time{})

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	tls, err := dtls.ClientWithOptions(media, peer, dtls.WithCertificates(cert), dtls.WithInsecureSkipVerify(true),
		dtls.WithLoggerFactory(pionLog),
		dtls.WithSRTPProtectionProfiles(dtls.SRTP_AEAD_AES_256_GCM))
	if err == nil {
		err = tls.HandshakeContext(ctx)
	}
	if err != nil {
		t.Fatal("DTLS: ", err)
	}
	defer tls.Close()
	assoc, err := sctp.ClientContext(ctx, sctp.WithNetConn(tls), sctp.WithLoggerFactory(pionLog), sctp.WithMTU(sctpMTU))
	if err != nil {
		t.Fatal("SCTP: ", err)
	}
	stream, err := assoc.OpenStream(0, sctp.PayloadTypeWebRTCBinary)
	if err != nil {
		t.Fatal(err)
	}
	open := make([]byte, 12)
	open[0] = dcepOpen
	binary.BigEndian.PutUint16(open[8:], uint16(len(labelReliable)))
	if _, err := stream.WriteSCTP(append(open, labelReliable...), sctp.PayloadTypeWebRTCDCEP); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 1<<16)
	if n, ppi, err := stream.ReadSCTP(buf); err != nil || ppi != sctp.PayloadTypeWebRTCDCEP || n != 1 {
		t.Fatalf("data channel: %d %v %v", n, ppi, err)
	}

	// exchange sends one packet and reads until the packet with the wanted ID arrives.
	compressed := false
	exchange := func(id uint32, payload []byte, want uint32) []byte {
		t.Helper()
		b, err := encodeBatch([]frame{{id, payload}}, compressed)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := stream.WriteSCTP(append([]byte{0}, b...), sctp.PayloadTypeWebRTCBinary); err != nil {
			t.Fatal(err)
		}
		_ = stream.SetReadDeadline(time.Now().Add(5 * time.Second))
		for {
			n, _, err := stream.ReadSCTP(buf)
			if err != nil {
				t.Fatalf("waiting for packet %d: %v", want, err)
			}
			frames, err := decodeBatch(buf[1:n], compressed)
			if err != nil {
				t.Fatal(err)
			}
			for _, f := range frames {
				if f.id == want {
					return append([]byte(nil), f.payload...)
				}
			}
		}
	}
	exchange(idRequestNetworkSettings, binary.BigEndian.AppendUint32(nil, 2259), idNetworkSettings)
	compressed = true
	exchange(idLogin, []byte("ignored"), idResourcePacksInfo)
	exchange(idResourcePackClientResponse, []byte{2}, idResourcePackStack)
	exchange(idResourcePackClientResponse, []byte{3}, idItemRegistry)
	exchange(idRequestChunkRadius, []byte{16}, idUnknown145)
	got := exchange(idSetLocalPlayerAsInitialised, []byte{1}, idTransfer)
	if want := transferPayload(target.Host, target.Port, []byte{0, 0, 0}); !bytes.Equal(got, want) {
		t.Fatalf("Transfer = %x, want %x", got, want)
	}
	status.expect(t, StatusRunning, serverJoining)
}

func TestTransferTarget(t *testing.T) {
	r := newRouter(ForwarderURL)
	count := testForwarder(t, r)
	ctx := context.Background()
	cfg := WorldConfig{Host: "play.example", Port: 19132}
	forwarded := WorldConfig{Host: testHostname, Port: forwarderPort}

	if got, err := r.target(ctx, cfg, "https://play.example:19132/v1/join", aliveAge); err != nil || got != cfg || count.Load() != 0 {
		t.Errorf("HTTPS: %+v %v, %d registrations", got, err, count.Load())
	}
	for range 2 {
		if got, err := r.target(ctx, cfg, "http://play.example:19132/v1/join", aliveAge); err != nil || got != forwarded || count.Load() != 1 {
			t.Errorf("HTTP: %+v %v, %d registrations", got, err, count.Load())
		}
	}
	old := registration{testHostname, time.Now().Add(-registrationAge - time.Minute)}
	r.known["play.example:19132"] = old
	if _, err := r.target(ctx, cfg, "http://", aliveAge); err != nil || count.Load() != 2 {
		t.Errorf("not registered again after a day: %v, %d", err, count.Load())
	}

	for _, answer := range []string{``, `{}`, `{"hostname":"evil.example"}`, `{"hostname":"x-join.mcbi.ai"}`} {
		bad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
			if req.Method == http.MethodHead {
				w.WriteHeader(http.StatusMethodNotAllowed)
				return
			}
			_, _ = w.Write([]byte(answer))
		}))
		r.registerURL = bad.URL
		if got, err := r.target(ctx, WorldConfig{Host: "other.example", Port: 1}, "http://", aliveAge); err == nil {
			t.Errorf("%s: accepted %+v", answer, got)
		}
		r.known["play.example:19132"] = old
		if got, err := r.target(ctx, cfg, "http://", aliveAge); err != nil || got != forwarded {
			t.Errorf("%s: known hostname not kept: %+v %v", answer, got, err)
		}
		bad.Close()
	}
}

func TestCheck(t *testing.T) {
	e, err := NewEngine(ModeDirect, "", ForwarderURL, false, nil)
	if err != nil {
		t.Fatal(err)
	}
	count := testForwarder(t, e.router)
	serve := func(body string) WorldConfig {
		return testServer(t, httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(body)) })))
	}
	cfg := serve(joinInfo)
	if r, err := e.Check(cfg.Host, int(cfg.Port)); err != nil || r.NotForwarded || count.Load() != 1 {
		t.Errorf("Check = %+v %v", r, err)
	}
	for _, body := range []string{"{}", "<html>", `{"name":"x"}`} {
		bad := serve(body)
		if _, err := e.Check(bad.Host, int(bad.Port)); err == nil {
			t.Errorf("accepted %s", body)
		}
	}
	redirect := testServer(t, httptest.NewServer(http.RedirectHandler("http://"+net.JoinHostPort(cfg.Host, strconv.Itoa(int(cfg.Port))), http.StatusFound)))
	if _, err := e.Check(redirect.Host, int(redirect.Port)); err == nil {
		t.Error("followed a redirect")
	}
	for _, port := range []int{0, -1, 65536, 1} {
		if _, err := e.Check("127.0.0.1", port); err == nil {
			t.Errorf("accepted port %d", port)
		}
	}
	if count.Load() != 1 {
		t.Errorf("%d registrations", count.Load())
	}
	// The server answers, but the forwarder is away or refuses it.
	refuses := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.Method == http.MethodHead {
			w.WriteHeader(http.StatusMethodNotAllowed)
			return
		}
		w.WriteHeader(http.StatusTooManyRequests)
	}))
	t.Cleanup(refuses.Close)
	other := serve(joinInfo)
	for _, url := range []string{"http://127.0.0.1:1", refuses.URL} {
		e.router.registerURL = url
		e.router.aliveAt = time.Time{}
		if r, err := e.Check(other.Host, int(other.Port)); err != nil || !r.NotForwarded {
			t.Errorf("Check with the forwarder at %s = %+v %v", url, r, err)
		}
	}
}

func TestParseServers(t *testing.T) {
	if list, err := parseServers(`[]`); err != nil || len(list) != 0 {
		t.Errorf("empty list: %v %v", list, err)
	}
	for _, bad := range []string{``, `{`, `[{"id":"a","name":"A","host":"h"}]`, `[{"id":"a","name":"A","host":"h","port":70000}]`,
		`[{"id":"a","name":"","host":"h","port":1}]`, `[{"id":"a","name":"A","host":"h","port":1},{"id":"a","name":"B","host":"i","port":1}]`} {
		if _, err := parseServers(bad); err == nil {
			t.Errorf("accepted %s", bad)
		}
	}
}

// cardNames reads for a while and returns the names on the cards that arrived.
func (c *console) cardNames(wait time.Duration) map[string]bool {
	c.t.Helper()
	names := map[string]bool{}
	buf := make([]byte, 4096)
	_ = c.udp.SetReadDeadline(time.Now().Add(wait))
	for {
		n, _, err := c.udp.ReadFromUDP(buf)
		if err != nil {
			return names
		}
		const header = 2 + 18 + 4 // length, header and the length of the card
		plain := ecbCrypt(buf[32:n], false)
		plain = plain[header : len(plain)-int(plain[len(plain)-1])]
		card, err := hex.DecodeString(string(plain))
		if err != nil || card[0] != 7 {
			c.t.Fatalf("card %q: %v", plain, err)
		}
		names[string(card[2:2+card[1]])] = true
	}
}

func TestManyServers(t *testing.T) {
	t.Parallel()
	e, status, c := startEngine(t, ModeDirect, true)
	a := e.servers[0]
	cfg := testServer(t, httptest.NewServer(http.HandlerFunc(joinHandler)))
	b := server{"b", "Second", cfg.Host, cfg.Port}
	dead := server{"c", "Dead", "127.0.0.1", 1}
	set := func(list ...server) {
		t.Helper()
		if err := e.SetServers(listJSON(t, list...)); err != nil {
			t.Fatal(err)
		}
	}
	first := e.worlds["a"]

	set(a, b, dead)
	r := status.expect(t, StatusRunning, serverReady, serverReady, serverDown)
	if r.Servers[1].ID != "b" || r.Servers[1].Players != 4 || r.Servers[1].Max != 100 {
		t.Errorf("report %+v", r)
	}
	if got := c.cardNames(3 * time.Second); len(got) != 2 || !got["My server"] || !got["Second"] {
		t.Errorf("cards %v", got)
	}

	// A new name shows at once and keeps the world; a removed server goes away.
	a.Name = "Renamed"
	set(b, a)
	status.expect(t, StatusRunning, serverReady, serverReady)
	if e.worlds["a"] != first || len(e.worlds) != 2 || len(e.mux.worlds) != 2 {
		t.Error("renaming restarted the server, or the removed one is still there")
	}
	c.cardNames(200 * time.Millisecond) // cards from before
	if got := c.cardNames(3 * time.Second); len(got) != 2 || !got["Renamed"] || !got["Second"] {
		t.Errorf("cards %v", got)
	}

	// Another address is another server.
	b.Host, b.Port = dead.Host, dead.Port
	set(a, b)
	status.expect(t, StatusRunning, serverReady, serverDown)
	set()
	status.expect(t, StatusRunning)
	if err := e.SetServers("nonsense"); err == nil {
		t.Error("accepted a broken list")
	}
}

func TestServerGoesAwayAndComesBack(t *testing.T) {
	t.Parallel()
	var down atomic.Bool
	e, status, _ := startEngine(t, ModeDirect, true)
	cfg := testServer(t, httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if down.Load() {
			http.Error(w, "", http.StatusBadGateway)
			return
		}
		joinHandler(w, r)
	})))
	if err := e.SetServers(listJSON(t, server{"a", "A", cfg.Host, cfg.Port})); err != nil {
		t.Fatal(err)
	}
	status.expect(t, StatusRunning, serverReady)
	w := e.currentWorlds()[0]
	down.Store(true)
	w.recheck()
	status.expect(t, StatusRunning, serverDown)
	if w.currentCard() != nil {
		t.Error("still announced")
	}
	down.Store(false)
	w.recheck()
	status.expect(t, StatusRunning, serverReady)
}

func TestForwarderAway(t *testing.T) {
	t.Parallel()
	e, status, _ := startEngine(t, ModeDirect, true)
	working := e.router.registerURL
	e.router.mu.Lock()
	e.router.known = map[string]registration{}
	e.router.mu.Unlock()
	refuses := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusServiceUnavailable) }))
	t.Cleanup(refuses.Close)
	e.Stop() // nothing else reads registerURL now
	e.router.aliveAt = time.Time{}
	e.router.registerURL = refuses.URL
	if err := e.Start(); err != nil {
		t.Fatal(err)
	}
	status.expect(t, StatusRunning, serverNotForwarded)
	if e.currentWorlds()[0].currentCard() != nil {
		t.Error("announced a server that no console can be sent to")
	}
	e.Stop()
	e.router.registerURL = working
	if err := e.Start(); err != nil {
		t.Fatal(err)
	}
	status.expect(t, StatusRunning, serverReady)
}

// The hostname is known and the engine keeps running, as while the app is open.
func TestForwarderGoesDownAndComesBack(t *testing.T) {
	t.Parallel()
	var status atomic.Int32 // the forwarder's answer; 0 closes the connection without one
	status.Store(http.StatusMethodNotAllowed)
	var registrations atomic.Int32
	forwarder := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		s := int(status.Load())
		switch {
		case s == 0:
			panic(http.ErrAbortHandler)
		case s == http.StatusMethodNotAllowed && req.Method == http.MethodPost:
			registrations.Add(1)
			_, _ = w.Write([]byte(`{"hostname":"` + testHostname + `"}`))
		default:
			w.WriteHeader(s)
		}
	}))
	t.Cleanup(forwarder.Close)
	e, reports, c := startEngine(t, ModeDirect, true, func(e *Engine) {
		e.router.registerURL = forwarder.URL
		e.router.aliveAge = 0
		e.refresh = 100 * time.Millisecond
	})
	for _, down := range []int32{http.StatusServiceUnavailable, http.StatusNotFound, http.StatusOK, 0} {
		status.Store(down)
		reports.expect(t, StatusRunning, serverNotForwarded)
		if e.currentWorlds()[0].currentCard() != nil {
			t.Errorf("%d: still announced", down)
		}
		status.Store(http.StatusMethodNotAllowed)
		reports.expect(t, StatusRunning, serverReady)
	}
	c.cardNames(200 * time.Millisecond) // cards from before
	if got := c.cardNames(3 * time.Second); !got["My server"] {
		t.Errorf("not announced again: %v", got)
	}
	if n := registrations.Load(); n != 1 {
		t.Errorf("%d registrations", n)
	}
}

// The slowest way to notice that it works again: the server's HTTPS hangs, and the forwarder's answer
// comes at the last moment.
func TestForwarderIsNoticedAgainWithinAMinute(t *testing.T) {
	if d := refreshInterval + infoTimeout + forwarderTries*forwarderTimeout; d >= time.Minute {
		t.Errorf("can take %s", d)
	}
}

// countingForwarder answers the question whether it works with status, and counts it.
func countingForwarder(t *testing.T, status *atomic.Int32) (url string, asked *atomic.Int32) {
	t.Helper()
	asked = &atomic.Int32{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.Method == http.MethodHead {
			asked.Add(1)
			w.WriteHeader(int(status.Load()))
			return
		}
		_, _ = w.Write([]byte(`{"hostname":"` + testHostname + `"}`))
	}))
	t.Cleanup(srv.Close)
	return srv.URL, asked
}

func TestTimesBetweenQuestionsToTheForwarder(t *testing.T) {
	var status atomic.Int32
	status.Store(http.StatusMethodNotAllowed)
	url, asked := countingForwarder(t, &status)
	r := newRouter(url)
	clock := time.Now()
	r.now = func() time.Time { return clock }
	// refresh asks for two servers at once, as every refresh does, and returns whether the forwarder was asked.
	refresh := func() bool {
		before := asked.Load()
		for _, host := range []string{"a.example", "b.example"} {
			_, _ = r.target(context.Background(), WorldConfig{Host: host, Port: 1}, "http://", r.aliveAge)
		}
		clock = clock.Add(refreshInterval + 100*time.Millisecond) // the pause and the answer of the server
		return asked.Load() > before
	}
	var times []int
	for i := range 21 {
		if refresh() {
			times = append(times, i)
		}
	}
	if want := []int{0, 10, 20}; !slices.Equal(times, want) { // every 5 minutes
		t.Errorf("while it works, asked at refresh %v, want %v", times, want)
	}
	status.Store(http.StatusServiceUnavailable)
	clock = clock.Add(aliveAge)
	for i := range 5 {
		if !refresh() {
			t.Errorf("while it does not work, not asked at refresh %d", i)
		}
	}
	status.Store(http.StatusMethodNotAllowed)
	if !refresh() || refresh() {
		t.Error("not asked once and then left alone when it works again")
	}
}

// A no for one server is a no for all: the others do not keep an older yes.
func TestANoReplacesAnOlderYes(t *testing.T) {
	var status atomic.Int32
	status.Store(http.StatusMethodNotAllowed)
	url, _ := countingForwarder(t, &status)
	r := newRouter(url)
	clock := time.Now()
	r.now = func() time.Time { return clock }
	if err := r.alive(context.Background(), freshAge); err != nil {
		t.Fatal(err)
	}
	status.Store(http.StatusServiceUnavailable)
	clock = clock.Add(time.Minute)
	if r.alive(context.Background(), freshAge) == nil || r.alive(context.Background(), aliveAge) == nil {
		t.Error("still counts as working")
	}
}

func TestForwarderIsAskedAtTheStartAndForANewServer(t *testing.T) {
	t.Parallel()
	var status atomic.Int32
	status.Store(http.StatusMethodNotAllowed)
	url, asked := countingForwarder(t, &status)
	clock := time.Now()
	var passed atomic.Int64
	e, reports, _ := startEngine(t, ModeDirect, true, func(e *Engine) {
		e.router.registerURL = url
		e.router.now = func() time.Time { return clock.Add(time.Duration(passed.Load())) }
		e.refresh = 50 * time.Millisecond
	})
	expect := func(name string, want int32) {
		t.Helper()
		time.Sleep(300 * time.Millisecond) // some refreshes
		if got := asked.Load(); got != want {
			t.Errorf("%s: asked %d times, want %d", name, got, want)
		}
		passed.Add(int64(freshAge))
	}
	expect("start", 1)
	first := e.servers[0]
	cfg := testServer(t, httptest.NewServer(http.HandlerFunc(joinHandler)))
	second := server{"b", "Second", cfg.Host, cfg.Port}
	set := func(states []string, list ...server) {
		t.Helper()
		if err := e.SetServers(listJSON(t, list...)); err != nil {
			t.Fatal(err)
		}
		reports.expect(t, StatusRunning, states...)
	}
	both := []string{serverReady, serverReady}
	set(both, first, second)
	expect("a new server", 2)
	second.Name = "Renamed"
	set(both, first, second)
	expect("another name", 2)
	other := testServer(t, httptest.NewServer(http.HandlerFunc(joinHandler)))
	second.Port = other.Port
	set(both, first, second)
	expect("another address", 3)
	e.Stop()
	if err := e.Start(); err != nil {
		t.Fatal(err)
	}
	reports.expect(t, StatusRunning, both...)
	expect("the next start", 4)
}

func TestDirectServerNeverAsksTheForwarder(t *testing.T) {
	r := newRouter(ForwarderURL)
	r.registerURL = "http://127.0.0.1:1"
	cfg := WorldConfig{Host: "play.example", Port: 19132}
	if got, err := r.target(context.Background(), cfg, "https://play.example:19132/v1/join", aliveAge); err != nil || got != cfg {
		t.Errorf("%+v %v", got, err)
	}
}

func TestAnnounced(t *testing.T) {
	t.Parallel()
	e, _, _ := startEngine(t, ModeDirect, true)
	announced := func() bool {
		e.mu.Lock()
		defer e.mu.Unlock()
		return e.sent
	}
	for deadline := time.Now().Add(5 * time.Second); !announced(); time.Sleep(10 * time.Millisecond) {
		if time.Now().After(deadline) {
			t.Fatal("a sent card is not reported")
		}
	}
	e.Stop()
	if announced() {
		t.Error("still reported after Stop")
	}
}

func TestCardShowsOnlyTheSavedName(t *testing.T) {
	w := newWorld(&mux{log: slog.Default()}, server{"a", "My name", "h", 1})
	w.up, w.info = true, serverInfo{Name: "BUY RANKS", Level: "NEW GAME", Version: "1.26.70"}
	card := string(w.currentCard())
	if strings.Count(card, "My name") != 2 || strings.Contains(card, "BUY RANKS") || strings.Contains(card, "NEW GAME") {
		t.Errorf("%q", card)
	}
}

func TestJoiningEnds(t *testing.T) {
	w := newWorld(&mux{log: slog.Default()}, server{"a", "A", "h", 1})
	w.known, w.up = true, true
	w.transferred()
	if s, _, _ := w.state(); s != serverJoining {
		t.Error(s)
	}
	w.joined = time.Now().Add(-10 * time.Second)
	if s, _, _ := w.state(); s != serverReady {
		t.Error(s)
	}
}

func TestNewEngine(t *testing.T) {
	if _, err := NewEngine("other", "", ForwarderURL, false, nil); err == nil {
		t.Error("accepted an unknown mode")
	}
	e, err := NewEngine(ModeDirect, "", ForwarderURL, false, nil)
	if err != nil || e.bind != ":7551" || e.router.registerURL != ForwarderURL+"/v1/servers" ||
		e.packets.url != ForwarderURL+"/v1/packets" {
		t.Errorf("%+v %v", e, err)
	}
}
