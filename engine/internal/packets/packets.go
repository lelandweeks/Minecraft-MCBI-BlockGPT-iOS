// Package packets holds the recorded packets that the engine sends to a console, and reads the file
// that they come in.
package packets

import (
	"cmp"
	_ "embed"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"unicode/utf8"
)

// The names of the packets in a set. They are the names of Mojang's schemas. What follows a "#" tells
// two uses of one schema apart.
const (
	NetworkSettings    = "NetworkSettingsPacket"
	PlayStatusLogin    = "PlayStatusPacket"
	PlayStatusSpawn    = "PlayStatusPacket#spawn"
	ResourcePacksInfo  = "ResourcePacksInfoPacket"
	ResourcePackStack  = "ResourcePackStackPacket"
	JigsawStructure    = "JigsawStructureDataPacket"
	VoxelShapes        = "VoxelShapesPacket"
	StartGame          = "StartGamePacket"
	ItemRegistry       = "ItemRegistryPacket"
	ChunkRadiusUpdated = "ChunkRadiusUpdatedPacket"
	CreativeContent    = "CreativeContentPacket"
	// TransferEnd is what follows the host and the port. The engine writes those itself.
	TransferEnd = "TransferPacket#end"
)

var names = []string{
	NetworkSettings, PlayStatusLogin, PlayStatusSpawn, ResourcePacksInfo, ResourcePackStack, JigsawStructure,
	VoxelShapes, StartGame, ItemRegistry, ChunkRadiusUpdated, CreativeContent, TransferEnd,
}

const (
	// CompressionThreshold is the size in bytes from which the engine compresses. NetworkSettings
	// tells it to the console.
	CompressionThreshold = 256
	// flateCompression is Minecraft's number for the compression that the engine uses.
	flateCompression = 0

	// format is the only way to write the file that this code can read.
	format = 1
	// MaxFileSize is chosen, in bytes: about 70 times the first file.
	MaxFileSize = 256 << 10
	// maxPacketSize is chosen, in bytes: about 40 times the largest packet of the first file.
	maxPacketSize = 16 << 10
)

//go:embed packets.json
var builtIn []byte

// BuiltIn returns the content of the file that is part of the engine.
func BuiltIn() []byte { return slices.Clone(builtIn) }

// File is a packet file that passed every check.
type File struct {
	Revision int64
	sets     []Set // at least one, the lowest protocol first
}

// Set is one full set of packets. Protocol is the lowest protocol number that it is for.
type Set struct {
	Protocol uint32
	Packets  map[string][]byte
}

// Parse checks a packet file and reads it. One failed check refuses the whole file.
func Parse(data []byte) (*File, error) {
	if len(data) > MaxFileSize {
		return nil, fmt.Errorf("packet file: %d bytes are too many", len(data))
	}
	// The app keeps the file as text, and JSON is UTF-8.
	if !utf8.Valid(data) {
		return nil, errors.New("packet file: not UTF-8")
	}
	var raw struct {
		Format   int   `json:"format"`
		Revision int64 `json:"revision"`
		Sets     []struct {
			Protocol uint32            `json:"protocol"`
			Packets  map[string]string `json:"packets"`
		} `json:"sets"`
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, fmt.Errorf("packet file: %w", err)
	}
	if raw.Format != format {
		return nil, fmt.Errorf("packet file: unknown format %d", raw.Format)
	}
	if raw.Revision < 1 {
		return nil, errors.New("packet file: no revision")
	}
	if len(raw.Sets) == 0 {
		return nil, errors.New("packet file: no sets")
	}
	file := &File{Revision: raw.Revision}
	for _, s := range raw.Sets {
		if s.Protocol == 0 {
			return nil, errors.New("packet file: a set has no protocol number")
		}
		if slices.ContainsFunc(file.sets, func(other Set) bool { return other.Protocol == s.Protocol }) {
			return nil, fmt.Errorf("packet file: two sets for protocol %d", s.Protocol)
		}
		packets, err := parsePackets(s.Packets)
		if err != nil {
			return nil, fmt.Errorf("packet file: protocol %d: %w", s.Protocol, err)
		}
		file.sets = append(file.sets, Set{Protocol: s.Protocol, Packets: packets})
	}
	slices.SortFunc(file.sets, func(a, b Set) int { return cmp.Compare(a.Protocol, b.Protocol) })
	return file, nil
}

func parsePackets(encoded map[string]string) (map[string][]byte, error) {
	packets := map[string][]byte{}
	for _, name := range names {
		text, ok := encoded[name]
		if !ok {
			return nil, fmt.Errorf("%s is missing", name)
		}
		if len(text) > hex.EncodedLen(maxPacketSize) {
			return nil, fmt.Errorf("%s is too large", name)
		}
		packet, err := hex.DecodeString(text)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		packets[name] = packet
	}
	if len(encoded) != len(names) {
		return nil, errors.New("there is a packet that the engine does not send")
	}
	if !keepsCompression(packets[NetworkSettings]) {
		return nil, errors.New("NetworkSettings changes the compression")
	}
	// Anything but zeros could hold another address or a setting that nobody has tried.
	if slices.ContainsFunc(packets[TransferEnd], func(b byte) bool { return b != 0 }) {
		return nil, errors.New("the end of Transfer is not all zeros")
	}
	return packets, nil
}

// keepsCompression reads the first two fields of NetworkSettings, the threshold and the algorithm.
func keepsCompression(networkSettings []byte) bool {
	return len(networkSettings) >= 4 &&
		binary.LittleEndian.Uint16(networkSettings) == CompressionThreshold &&
		binary.LittleEndian.Uint16(networkSettings[2:]) == flateCompression
}

// For returns the set for a console: the highest one that is not above its protocol number, and
// otherwise the lowest.
func (f *File) For(protocol uint32) Set {
	set := f.sets[0]
	for _, s := range f.sets {
		if s.Protocol <= protocol {
			set = s
		}
	}
	return set
}

// Newest returns the set with the highest protocol number.
func (f *File) Newest() Set { return f.sets[len(f.sets)-1] }
