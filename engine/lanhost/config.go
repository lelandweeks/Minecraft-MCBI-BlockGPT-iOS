package lanhost

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// WorldConfig describes one real server.
type WorldConfig struct {
	Name string // only for logs
	Host string
	Port uint16 // server-port of the server (TCP signaling, also the transfer target)
	// HTTPS asks for the server info over TLS. Minecraft 26.70 consoles only connect to servers
	// that offer it (Bedrock speaks plain HTTP, so a TLS proxy has to sit in front of it).
	HTTPS bool
}

// serverInfo is the answer of GET /v1/join on a NetherNet Bedrock server.
type serverInfo struct {
	Name       string `json:"name"`
	Protocol   int32  `json:"protocol"`
	Version    string `json:"version"`
	Level      string `json:"level"`
	Players    int32  `json:"players"`
	MaxPlayers int32  `json:"maxPlayers"`
	GameType   int32  `json:"gameType"`
}

// parseServerArg parses "host:port" (IPv6 as "[::1]:19132").
func parseServerArg(arg string) (WorldConfig, error) {
	host, portText, err := net.SplitHostPort(strings.TrimSpace(arg))
	if err != nil || host == "" {
		return WorldConfig{}, fmt.Errorf("%q: expected host:port", arg)
	}
	port, err := strconv.ParseUint(portText, 10, 16)
	if err != nil || port == 0 {
		return WorldConfig{}, fmt.Errorf("%q: invalid port", arg)
	}
	return WorldConfig{Host: host, Port: uint16(port)}, nil
}

const infoTimeout = 8 * time.Second

func infoURL(w WorldConfig) string {
	scheme := "http://"
	if w.HTTPS {
		scheme = "https://"
	}
	return scheme + net.JoinHostPort(w.Host, strconv.Itoa(int(w.Port))) + "/v1/join"
}

// fetchEither asks over HTTPS and plain HTTP at once and returns the URL that answered. HTTPS wins if
// both do. Certificates are always checked.
func fetchEither(ctx context.Context, w WorldConfig) (serverInfo, string, error) {
	type answer struct {
		info serverInfo
		url  string
		err  error
	}
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	ask := func(https bool) <-chan answer {
		out := make(chan answer, 1)
		w.HTTPS = https
		url := infoURL(w)
		go func() {
			info, err := fetchInfo(ctx, url)
			if err == nil && (info.Protocol == 0 || info.Version == "") {
				err = errors.New("not a Minecraft server")
			}
			out <- answer{info, url, err}
		}()
		return out
	}
	secure, plain := ask(true), ask(false)
	first := <-secure
	if first.err == nil {
		return first.info, first.url, nil
	}
	second := <-plain
	if second.err == nil {
		return second.info, second.url, nil
	}
	return serverInfo{}, "", errors.Join(first.err, second.err)
}

// fetchInfo asks a NetherNet server for its public info (name, version, level, players).
func fetchInfo(ctx context.Context, url string) (serverInfo, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return serverInfo{}, err
	}
	client := http.Client{
		Timeout: infoTimeout,
		// A console does not follow redirects either.
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	resp, err := client.Do(req)
	if err != nil {
		return serverInfo{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return serverInfo{}, fmt.Errorf("HTTP %d (is transport=nethernet set on the server?)", resp.StatusCode)
	}
	var info serverInfo
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64<<10)).Decode(&info); err != nil {
		return serverInfo{}, fmt.Errorf("unreadable answer: %w", err)
	}
	return info, nil
}
