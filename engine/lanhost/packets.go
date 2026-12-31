package lanhost

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sync"
	"time"

	"github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/engine/internal/packets"
)

const (
	packetsPath = "/v1/packets" // below ForwarderURL
	// packetsTimeout is chosen. Nothing waits for the answer, and a phone's first request can be slow.
	packetsTimeout = 15 * time.Second
)

// PacketKeeper keeps a new packet file for the next start of the app. It is called from a background
// goroutine and must not call the engine itself.
type PacketKeeper interface {
	KeepPackets(file string)
}

// packetSource holds the packets that joins are played with, and asks mcbi.ai for newer ones.
type packetSource struct {
	url     string
	keeper  PacketKeeper // nil keeps nothing
	builtIn *packets.File

	mu    sync.Mutex
	inUse *packets.File
	// tag is the ETag of the last file from mcbi.ai, or of the built-in one before there is any.
	tag string
}

func newPacketSource(url string) (*packetSource, error) {
	content := packets.BuiltIn()
	builtIn, err := packets.Parse(content)
	if err != nil {
		return nil, fmt.Errorf("built-in packets: %w", err)
	}
	return &packetSource{url: url, builtIn: builtIn, inUse: builtIn, tag: packetsTag(content)}, nil
}

// packetsTag returns the ETag that the forwarder gives a file: the hash of its content. So nothing but
// the file has to be kept.
func packetsTag(content []byte) string {
	hash := sha256.Sum256(content)
	return `"` + hex.EncodeToString(hash[:]) + `"`
}

func (s *packetSource) current() *packets.File {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.inUse
}

// use checks a file from mcbi.ai and takes it for the next join. A lower revision than that of the last
// file is fine, because that is how a bad file is undone. Only the built-in file wins by its revision.
func (s *packetSource) use(content []byte) error {
	file, err := packets.Parse(content)
	if err != nil {
		return err
	}
	if s.builtIn.Revision > file.Revision {
		file = s.builtIn
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.inUse, s.tag = file, packetsTag(content)
	return nil
}

// update asks mcbi.ai for the packet file, and uses and keeps it if it is another one than the last.
func (s *packetSource) update(ctx context.Context) error {
	content, err := s.fetch(ctx)
	if err != nil {
		return fmt.Errorf("ask for the packet file: %w", err)
	}
	if content == nil {
		return nil
	}
	if err := s.use(content); err != nil {
		return err
	}
	if s.keeper != nil {
		s.keeper.KeepPackets(string(content))
	}
	return nil
}

// fetch returns nil if the last file is still the right one.
func (s *packetSource) fetch(ctx context.Context) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.url, nil)
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	req.Header.Set("If-None-Match", s.tag)
	s.mu.Unlock()
	client := http.Client{
		Timeout:       packetsTimeout,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotModified {
		return nil, nil
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	content, err := io.ReadAll(io.LimitReader(resp.Body, packets.MaxFileSize+1))
	if err != nil {
		return nil, err
	}
	if len(content) > packets.MaxFileSize {
		return nil, errors.New("the answer is too large")
	}
	return content, nil
}
