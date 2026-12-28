package packets

import (
	"encoding/json"
	"maps"
	"strings"
	"testing"
)

type testSet struct {
	Protocol int               `json:"protocol"`
	Packets  map[string]string `json:"packets"`
}

type testFile struct {
	Format   int       `json:"format"`
	Revision int       `json:"revision"`
	Sets     []testSet `json:"sets"`
}

// firstSets returns the built-in file with the sets for 2225 and 2259 only, so that these tests stay the
// same when a set is added.
func firstSets(t *testing.T) testFile {
	t.Helper()
	var file testFile
	if err := json.Unmarshal(BuiltIn(), &file); err != nil {
		t.Fatal(err)
	}
	file.Sets = file.Sets[:2]
	return file
}

func encode(t *testing.T, file testFile) []byte {
	t.Helper()
	data, err := json.Marshal(file)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestBuiltInFileIsValid(t *testing.T) {
	if _, err := Parse(BuiltIn()); err != nil {
		t.Error(err)
	}
}

func TestEachProtocolGetsItsSet(t *testing.T) {
	file, err := Parse(encode(t, firstSets(t)))
	if err != nil {
		t.Fatal(err)
	}
	for protocol, want := range map[uint32]uint32{0: 2225, 2224: 2225, 2225: 2225, 2258: 2225, 2259: 2259, 2300: 2259, 1<<32 - 1: 2259} {
		if got := file.For(protocol).Protocol; got != want {
			t.Errorf("protocol %d gets the set for %d, want %d", protocol, got, want)
		}
	}
}

func TestAThirdSet(t *testing.T) {
	raw := firstSets(t)
	third := testSet{Protocol: 2300, Packets: maps.Clone(raw.Sets[1].Packets)}
	third.Packets[VoxelShapes] = "0102"
	raw.Sets = append([]testSet{third}, raw.Sets...) // the order in the file does not matter
	file, err := Parse(encode(t, raw))
	if err != nil {
		t.Fatal(err)
	}
	for protocol, want := range map[uint32]uint32{0: 2225, 2225: 2225, 2259: 2259, 2299: 2259, 2300: 2300, 2301: 2300} {
		if got := file.For(protocol).Protocol; got != want {
			t.Errorf("protocol %d gets the set for %d, want %d", protocol, got, want)
		}
	}
	if got := file.Newest(); got.Protocol != 2300 || string(got.Packets[VoxelShapes]) != "\x01\x02" {
		t.Errorf("newest set: %+v", got)
	}
}

func TestParseRefuses(t *testing.T) {
	for name, change := range map[string]func(*testFile){
		"an unknown format":          func(f *testFile) { f.Format = 2 },
		"no format":                  func(f *testFile) { f.Format = 0 },
		"no revision":                func(f *testFile) { f.Revision = 0 },
		"no sets":                    func(f *testFile) { f.Sets = nil },
		"no protocol":                func(f *testFile) { f.Sets[0].Protocol = 0 },
		"a negative protocol":        func(f *testFile) { f.Sets[0].Protocol = -1 },
		"a protocol twice":           func(f *testFile) { f.Sets[0].Protocol = f.Sets[1].Protocol },
		"a missing packet":           func(f *testFile) { delete(f.Sets[1].Packets, StartGame) },
		"another packet":             func(f *testFile) { f.Sets[1].Packets["TextPacket"] = "00" },
		"another packet for one":     func(f *testFile) { delete(f.Sets[1].Packets, StartGame); f.Sets[1].Packets["TextPacket"] = "00" },
		"broken hex":                 func(f *testFile) { f.Sets[1].Packets[ItemRegistry] = "0g" },
		"half a byte":                func(f *testFile) { f.Sets[1].Packets[ItemRegistry] = "000" },
		"a packet that is too large": func(f *testFile) { f.Sets[1].Packets[ItemRegistry] = strings.Repeat("00", maxPacketSize+1) },
		"a file that is too large": func(f *testFile) {
			for protocol := range 9 {
				packets := maps.Clone(f.Sets[1].Packets)
				packets[ItemRegistry] = strings.Repeat("00", maxPacketSize)
				f.Sets = append(f.Sets, testSet{Protocol: 3000 + protocol, Packets: packets})
			}
		},
		"another threshold":              func(f *testFile) { f.Sets[1].Packets[NetworkSettings] = "0101000000000000000000" },
		"another compression":            func(f *testFile) { f.Sets[1].Packets[NetworkSettings] = "0001010000000000000000" },
		"a short NetworkSettings":        func(f *testFile) { f.Sets[1].Packets[NetworkSettings] = "000100" },
		"an address in Transfer":         func(f *testFile) { f.Sets[1].Packets[TransferEnd] = "0b6578616d706c652e636f6dbc4a000000" },
		"a setting in the older set too": func(f *testFile) { f.Sets[0].Packets[TransferEnd] = "0001" },
	} {
		file := firstSets(t)
		change(&file)
		if _, err := Parse(encode(t, file)); err == nil {
			t.Errorf("accepted %s", name)
		}
	}
	for _, text := range []string{"", "null", "[]", "<html>", string(BuiltIn()) + "x", string(BuiltIn()[:1000]),
		strings.Replace(string(BuiltIn()), "{", "{\"note\": \"\xff\",", 1)} {
		if _, err := Parse([]byte(text)); err == nil {
			t.Errorf("accepted %.20q", text)
		}
	}
}

func TestParseAcceptsTheLargestPacket(t *testing.T) {
	file := firstSets(t)
	file.Sets[1].Packets[ItemRegistry] = strings.Repeat("00", maxPacketSize)
	if _, err := Parse(encode(t, file)); err != nil {
		t.Error(err)
	}
}
