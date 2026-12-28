package lanhost

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"log/slog"
	"testing"

	"github.com/lelandweeks/Minecraft-MCBI-BlockGPT-iOS/engine/internal/packets"
)

func builtInFile(t *testing.T) *packets.File {
	t.Helper()
	file, err := packets.Parse(packets.BuiltIn())
	if err != nil {
		t.Fatal(err)
	}
	return file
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
