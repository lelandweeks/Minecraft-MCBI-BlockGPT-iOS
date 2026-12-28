package lanhost

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	// ForwarderURL is where the forwarder registers servers and serves the packet file.
	ForwarderURL = "https://register-join.mcbi.ai"
	serversPath  = "/v1/servers"

	forwarderPort = 443
	// registrationAge is how long a hostname is used before the server is registered again. The
	// forwarder deletes servers that were not used for 90 days.
	registrationAge = 24 * time.Hour
	// registerTimeout is twice the 10 seconds in which the forwarder asks the server first.
	registerTimeout = 20 * time.Second
	// maxRegisterAnswer is chosen. The answer is one hostname.
	maxRegisterAnswer = 4096
	// The forwarder is asked whether it works each time a server that needs it is. A second try keeps
	// one lost packet from hiding the servers. The timeout is chosen so that "Can't connect" shows
	// within a minute.
	forwarderTimeout = 6 * time.Second
	forwarderTries   = 2
	// aliveAge lets servers that are asked at the same moment share one answer.
	aliveAge = 2 * time.Second
)

var forwarderHostname = regexp.MustCompile(`^[0-9a-f]{32}-join\.mcbi\.ai$`)

type registration struct {
	hostname string
	at       time.Time
}

// router decides where the Transfer packet points: at the server itself if it offers HTTPS, else at
// its forwarder hostname.
type router struct {
	registerURL string

	mu    sync.Mutex
	known map[string]registration // by host:port

	aliveMu sync.Mutex // held while asking, so that the others wait for the answer
	aliveAt time.Time  // when the forwarder last answered
}

func newRouter(registerURL string) *router {
	return &router{registerURL: registerURL, known: map[string]registration{}}
}

// target returns the address for a server that answered at url. It fails if the server needs the
// forwarder and the forwarder does not work now, even if the hostname is known.
func (r *router) target(ctx context.Context, cfg WorldConfig, url string) (WorldConfig, error) {
	if strings.HasPrefix(url, "https://") {
		return cfg, nil
	}
	if err := r.alive(ctx); err != nil {
		return WorldConfig{}, err
	}
	key := net.JoinHostPort(cfg.Host, strconv.Itoa(int(cfg.Port)))
	r.mu.Lock()
	reg, ok := r.known[key]
	r.mu.Unlock()
	if !ok || time.Since(reg.at) > registrationAge {
		hostname, err := r.register(ctx, cfg)
		switch {
		case err == nil:
			reg = registration{hostname, time.Now()}
			r.mu.Lock()
			r.known[key] = reg
			r.mu.Unlock()
		case !ok:
			return WorldConfig{}, err
		}
		// Otherwise the old hostname most likely still works. The next refresh asks again.
	}
	return WorldConfig{Name: cfg.Name, Host: reg.hostname, Port: forwarderPort}, nil
}

// alive fails if the forwarder does not work now.
func (r *router) alive(ctx context.Context) error {
	r.aliveMu.Lock()
	defer r.aliveMu.Unlock()
	if time.Since(r.aliveAt) < aliveAge {
		return nil
	}
	var err error
	for range forwarderTries {
		if err = r.probe(ctx); err == nil {
			r.aliveAt = time.Now()
			return nil
		}
	}
	return fmt.Errorf("forwarder: %w", err)
}

// probe sends a request that the forwarder refuses with 405 if it would pass a join on now. Turned
// off, over its daily limit or without its list of servers it answers 503, and anything else is not
// the forwarder. The request counts toward no limit.
func (r *router) probe(ctx context.Context) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodHead, r.registerURL, nil)
	if err != nil {
		return err
	}
	client := http.Client{
		Timeout: forwarderTimeout,
		// A console connects anew, so an old connection proves nothing.
		Transport:     &http.Transport{Proxy: http.ProxyFromEnvironment, DisableKeepAlives: true, ForceAttemptHTTP2: true},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusMethodNotAllowed {
		return fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	return nil
}

func (r *router) register(ctx context.Context, cfg WorldConfig) (string, error) {
	body, err := json.Marshal(map[string]any{"host": cfg.Host, "port": cfg.Port})
	if err != nil {
		return "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.registerURL, bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	client := http.Client{Timeout: registerTimeout}
	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("register with the forwarder: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("register with the forwarder: HTTP %d", resp.StatusCode)
	}
	var answer struct {
		Hostname string `json:"hostname"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, maxRegisterAnswer)).Decode(&answer); err != nil {
		return "", fmt.Errorf("register with the forwarder: %w", err)
	}
	if !forwarderHostname.MatchString(answer.Hostname) {
		return "", fmt.Errorf("register with the forwarder: unexpected hostname %q", answer.Hostname)
	}
	return answer.Hostname, nil
}
