package lanhost

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/engine/internal/packets"
)

func builtInFile(t *testing.T) *packets.File {
	t.Helper()
	return parseFile(t, string(packets.BuiltIn()))
}

func parseFile(t *testing.T, content string) *packets.File {
	t.Helper()
	file, err := packets.Parse([]byte(content))
	if err != nil {
		t.Fatal(err)
	}
	return file
}

// changedFile returns the built-in file with another revision and one other packet in every set.
func changedFile(t *testing.T, revision int64, chunkRadius string) string {
	t.Helper()
	var file map[string]any
	if err := json.Unmarshal(packets.BuiltIn(), &file); err != nil {
		t.Fatal(err)
	}
	file["revision"] = revision
	for _, set := range file["sets"].([]any) {
		set.(map[string]any)["packets"].(map[string]any)[packets.ChunkRadiusUpdated] = chunkRadius
	}
	content, err := json.Marshal(file)
	if err != nil {
		t.Fatal(err)
	}
	return string(content)
}

// scriptedConsole plays the console's side of a join and keeps what it is sent.
type scriptedConsole struct {
	requests [][]byte
	sent     [][]byte
}

func (c *scriptedConsole) ReadPacket() ([]byte, error) {
	if len(c.requests) == 0 {
		return nil, errors.New("nothing left to send")
	}
	next := c.requests[0]
	c.requests = c.requests[1:]
	return next, nil
}

func (c *scriptedConsole) Write(b []byte) (int, error) {
	c.sent = append(c.sent, append([]byte(nil), b...))
	return len(b), nil
}

func (c *scriptedConsole) Close() error { return nil }

// joinAs plays a whole join and returns the batches that the console is sent, before compression.
// networkRequest is the payload of the console's first packet, which starts with its protocol number.
func joinAs(t *testing.T, file *packets.File, networkRequest []byte) [][]frame {
	t.Helper()
	console := &scriptedConsole{}
	for i, f := range []frame{
		{idRequestNetworkSettings, networkRequest},
		{idLogin, []byte("ignored")},
		{idResourcePackClientResponse, []byte{2}},
		{idResourcePackClientResponse, []byte{3}},
		{idRequestChunkRadius, []byte{16}},
		{idSetLocalPlayerAsInitialised, []byte{1}},
	} {
		request, err := encodeBatch([]frame{f}, i > 0)
		if err != nil {
			t.Fatal(err)
		}
		console.requests = append(console.requests, request)
	}
	if err := serveTransfer(console, file, "play.example.com", 19132, slog.Default(), false, nil); err != nil {
		t.Fatal(err)
	}
	var batches [][]frame
	for i, sent := range console.sent {
		frames, err := decodeBatch(sent, i > 0)
		if err != nil {
			t.Fatal(err)
		}
		batches = append(batches, frames)
	}
	return batches
}

// fingerprintOfJoin hashes the ID and the bytes of every packet and where each batch ends.
func fingerprintOfJoin(batches [][]frame) string {
	hash := sha256.New()
	for _, frames := range batches {
		_ = binary.Write(hash, binary.BigEndian, int64(len(frames)))
		for _, f := range frames {
			_ = binary.Write(hash, binary.BigEndian, []int64{int64(f.id), int64(len(f.payload))})
			_, _ = hash.Write(f.payload)
		}
	}
	return hex.EncodeToString(hash.Sum(nil))
}

// The hashes are of the bytes that consoles on 26.60 and 26.70 joined with. A change to a packet that
// was tried on a console changes them.
func TestBytesSentToAConsole(t *testing.T) {
	const (
		before2670 = "0cc739dc78fa1e9ba6956d244dc104571df8099027fb64455ff4e349e744d525"
		from2670   = "f6a402de1f4816987b865018cacc32cfd93456e947c1276567e045defb12eaf4"
	)
	for name, test := range map[string]struct {
		networkRequest []byte
		want           string
	}{
		"no number": {nil, before2670},
		"0":         {binary.BigEndian.AppendUint32(nil, 0), before2670},
		"2225":      {binary.BigEndian.AppendUint32(nil, 2225), before2670},
		"2258":      {binary.BigEndian.AppendUint32(nil, 2258), before2670},
		"2259":      {binary.BigEndian.AppendUint32(nil, 2259), from2670},
		"2300":      {binary.BigEndian.AppendUint32(nil, 2300), from2670},
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			if got := fingerprintOfJoin(joinAs(t, builtInFile(t), test.networkRequest)); got != test.want {
				t.Errorf("sent %s, want %s", got, test.want)
			}
		})
	}
}

// keptPackets stands in for the app, which keeps the files.
type keptPackets chan string

func (k keptPackets) KeepPackets(file string) { k <- file }

func newTestSource(t *testing.T, handler http.HandlerFunc) (*packetSource, keptPackets) {
	t.Helper()
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	source, err := newPacketSource(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	kept := make(keptPackets, 8)
	source.keeper = kept
	return source, kept
}

func chunkRadius(s *packetSource) string {
	return hex.EncodeToString(s.current().Newest().Packets[packets.ChunkRadiusUpdated])
}

func TestPacketRequestSaysNothing(t *testing.T) {
	var header http.Header
	var target string
	var body []byte
	source, _ := newTestSource(t, func(w http.ResponseWriter, r *http.Request) {
		header, target = r.Header.Clone(), r.Method+" "+r.RequestURI
		body, _ = io.ReadAll(r.Body)
		w.WriteHeader(http.StatusNotModified)
	})
	if err := source.update(context.Background()); err != nil {
		t.Fatal(err)
	}
	want := http.Header{
		"Accept-Encoding": {"gzip"}, "User-Agent": {"Go-http-client/1.1"}, "If-None-Match": {packetsTag(packets.BuiltIn())},
	}
	if !maps.EqualFunc(header, want, slices.Equal) || target != "GET /" || len(body) != 0 {
		t.Errorf("%s %v %q", target, header, body)
	}
}

func TestNewPacketsAreUsedAndKept(t *testing.T) {
	served := changedFile(t, 1000, "22")
	source, kept := newTestSource(t, func(w http.ResponseWriter, r *http.Request) {
		// The tag is that of the last file, also when it was not used.
		if r.Header.Get("If-None-Match") == packetsTag([]byte(served)) {
			w.WriteHeader(http.StatusNotModified)
			return
		}
		_, _ = w.Write([]byte(served))
	})
	step := func(name, want string, files int) {
		t.Helper()
		if err := source.update(context.Background()); err != nil {
			t.Fatal(name, err)
		}
		if got := chunkRadius(source); got != want || len(kept) != files {
			t.Fatalf("%s: chunk radius %s, want %s; %d files kept, want %d", name, got, want, len(kept), files)
		}
	}
	step("new file", "22", 1)
	step("same file", "22", 1)
	served = changedFile(t, 999, "24")
	step("lower revision", "24", 2)
	source.builtIn = parseFile(t, changedFile(t, 1001, "26"))
	served = changedFile(t, 1000, "28")
	step("lower than the built-in one", "26", 3)
	step("the same again", "26", 3)
	served = changedFile(t, 1001, "2a")
	step("as high as the built-in one", "2a", 4)
	for _, want := range []int64{1000, 999, 1000, 1001} {
		if got := parseFile(t, <-kept).Revision; got != want {
			t.Errorf("kept revision %d, want %d", got, want)
		}
	}
}

func keptFile(t *testing.T, content string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "packets.json")
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestNoKeptPackets(t *testing.T) {
	source, _ := newTestSource(t, http.NotFound)
	engine := &Engine{packets: source}
	folder := t.TempDir()
	if err := engine.UseKeptPackets(filepath.Join(folder, "packets.json")); err != nil || source.current() != source.builtIn {
		t.Errorf("without a file: %v", err)
	}
	if err := engine.UseKeptPackets(folder); err == nil || source.current() != source.builtIn {
		t.Error("no error for a file that can't be read, or the packets changed")
	}
}

func TestKeptPackets(t *testing.T) {
	source, _ := newTestSource(t, http.NotFound)
	engine := &Engine{packets: source}
	if err := engine.UseKeptPackets(keptFile(t, changedFile(t, 1000, "22"))); err != nil || chunkRadius(source) != "22" {
		t.Errorf("kept file not used: %v", err)
	}
	for _, broken := range []string{"", "{}", "\xff\xfe\xff", strings.Replace(changedFile(t, 1001, "24"), `"format":1`, `"format":2`, 1)} {
		source, _ := newTestSource(t, http.NotFound)
		engine := &Engine{packets: source}
		if err := engine.UseKeptPackets(keptFile(t, broken)); err == nil || source.current() != source.builtIn {
			t.Errorf("used %.20q", broken)
		}
	}
	source.builtIn = parseFile(t, changedFile(t, 1001, "26"))
	if err := engine.UseKeptPackets(keptFile(t, changedFile(t, 1000, "22"))); err != nil || chunkRadius(source) != "26" {
		t.Errorf("the built-in file has a higher revision and is not used: %v", err)
	}
}

func TestPacketsStayWithoutAGoodAnswer(t *testing.T) {
	good := changedFile(t, 1000, "22")
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(good)) }))
	t.Cleanup(other.Close)
	status := func(code int) http.HandlerFunc {
		return func(w http.ResponseWriter, _ *http.Request) {
			w.WriteHeader(code)
			_, _ = w.Write([]byte(good))
		}
	}
	text := func(content string) http.HandlerFunc {
		return func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte(content)) }
	}
	for name, handler := range map[string]http.HandlerFunc{
		"404":               status(http.StatusNotFound),
		"503":               status(http.StatusServiceUnavailable),
		"no network":        func(http.ResponseWriter, *http.Request) { panic(http.ErrAbortHandler) },
		"redirect":          func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, other.URL, http.StatusFound) },
		"broken file":       text(good[:len(good)/2]),
		"too large":         text(good + strings.Repeat(" ", packets.MaxFileSize)),
		"unknown format":    text(strings.Replace(good, `"format":1`, `"format":2`, 1)),
		"address in it":     text(strings.Replace(good, `"TransferPacket#end":"0000"`, `"TransferPacket#end":"0b6578616d706c652e6f7267"`, 1)),
		"other compression": text(strings.Replace(good, `"NetworkSettingsPacket":"0001`, `"NetworkSettingsPacket":"0002`, 1)),
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			source, kept := newTestSource(t, handler)
			if err := source.update(context.Background()); err == nil {
				t.Error("no error")
			}
			if source.current() != source.builtIn || len(kept) != 0 {
				t.Error("the packets changed")
			}
			if source.tag != packetsTag(packets.BuiltIn()) {
				t.Error("the refused file would not be asked for again")
			}
		})
	}
	source, kept := newTestSource(t, status(http.StatusNotModified))
	if err := source.update(context.Background()); err != nil || source.current() != source.builtIn || len(kept) != 0 {
		t.Errorf("304: %v", err)
	}
}

// The newest file decides about everything but the address.
func TestDownloadedPacketsKeepTheAddress(t *testing.T) {
	t.Parallel()
	batches := joinAs(t, parseFile(t, changedFile(t, 1000, "22")), binary.BigEndian.AppendUint32(nil, 2259))
	sent := map[uint32][]byte{}
	for _, f := range slices.Concat(batches...) {
		sent[f.id] = f.payload
	}
	if got := sent[idChunkRadiusUpdated]; !bytes.Equal(got, []byte{0x22}) {
		t.Errorf("ChunkRadiusUpdated = %x", got)
	}
	want := "\x10play.example.com" + "\xbc\x4a" + "\x00\x00\x00"
	if got := sent[idTransfer]; string(got) != want {
		t.Errorf("Transfer = %x, want %x", got, want)
	}
}

func TestStartAsksForPackets(t *testing.T) {
	t.Parallel()
	served := changedFile(t, 1000, "22")
	kept := make(keptPackets, 8)
	asked := make(chan struct{}, 8)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		asked <- struct{}{}
		_, _ = w.Write([]byte(served))
	}))
	t.Cleanup(server.Close)
	e, _, _ := startEngine(t, ModeDirect, true, func(e *Engine) {
		e.packets.url = server.URL
		e.SetPacketKeeper(kept)
	})
	select {
	case file := <-kept:
		if file != served || chunkRadius(e.packets) != "22" {
			t.Error("not the served file")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("no file")
	}
	e.Stop()
	if err := e.Start(); err != nil {
		t.Fatal(err)
	}
	<-asked
	select {
	case <-asked:
	case <-time.After(5 * time.Second):
		t.Error("not asked again at the next start")
	}
	e.Stop()
	if err := e.SetServers("[]"); err != nil {
		t.Fatal(err)
	}
	if err := e.Start(); err != nil {
		t.Fatal(err)
	}
	e.Stop() // waits for the request, if there is one
	if len(asked) != 0 {
		t.Error("asked without a server")
	}
}

func TestASlowPacketAnswerDelaysNothing(t *testing.T) {
	t.Parallel()
	asked := make(chan struct{}, 1)
	hanging := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		asked <- struct{}{}
		<-r.Context().Done()
	}))
	t.Cleanup(hanging.Close)
	started := time.Now()
	// It returns when the server is ready, and the card and the join follow.
	joinWith(t, "", func(e *Engine) { e.packets.url = hanging.URL })
	if took := time.Since(started); took > packetsTimeout/2 {
		t.Errorf("the start and the join took %s", took)
	}
	select {
	case <-asked:
	default:
		t.Error("the packet file was not asked for")
	}
}
