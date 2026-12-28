package lanhost

import (
	"encoding/json"
	"fmt"
)

// server is one saved Minecraft server.
type server struct {
	ID   string `json:"id"`   // chosen by the caller; stays the same when the rest changes
	Name string `json:"name"` // shown on the console
	Host string `json:"host"`
	Port uint16 `json:"port"`
}

func (s server) config() WorldConfig { return WorldConfig{Name: s.Name, Host: s.Host, Port: s.Port} }

func parseServers(raw string) ([]server, error) {
	var list []server
	if err := json.Unmarshal([]byte(raw), &list); err != nil {
		return nil, fmt.Errorf("server list: %w", err)
	}
	seen := map[string]bool{}
	for i, s := range list {
		if s.ID == "" || s.Name == "" || s.Host == "" || s.Port == 0 {
			return nil, fmt.Errorf("server list: entry #%d is incomplete", i+1)
		}
		if seen[s.ID] {
			return nil, fmt.Errorf("server list: entry #%d repeats an id", i+1)
		}
		seen[s.ID] = true
	}
	return list, nil
}
