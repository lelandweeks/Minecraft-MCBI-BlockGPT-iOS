package lanhost

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestParseServerArg(t *testing.T) {
	good := map[string]WorldConfig{
		"minecraft.example.com:19132": {Host: "minecraft.example.com", Port: 19132},
		" 10.0.0.5:22448 ":            {Host: "10.0.0.5", Port: 22448},
		"[::1]:19132":                 {Host: "::1", Port: 19132},
	}
	for in, want := range good {
		got, err := parseServerArg(in)
		if err != nil || got != want {
			t.Errorf("parseServerArg(%q) = %+v, %v; want %+v", in, got, err, want)
		}
	}
	for _, in := range []string{"", "example.com", "example.com:", ":19132", "example.com:0", "example.com:70000", "example.com:abc"} {
		if _, err := parseServerArg(in); err == nil {
			t.Errorf("parseServerArg(%q) accepted invalid input", in)
		}
	}
}

func TestFetchInfo(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/join", func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"name":"Test","protocol":2225,"version":"1.26.60","level":"SURVIVAL","players":1,"maxPlayers":2,"gameType":0}`))
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()

	info, err := fetchInfo(context.Background(), srv.URL+"/v1/join")
	if err != nil || info.Level != "SURVIVAL" || info.Protocol != 2225 || info.MaxPlayers != 2 {
		t.Fatalf("fetchInfo = %+v, %v", info, err)
	}
	if _, err := fetchInfo(context.Background(), srv.URL+"/missing"); err == nil || !strings.Contains(err.Error(), "404") {
		t.Fatalf("expected an HTTP 404 error, got %v", err)
	}

	bad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { _, _ = w.Write([]byte("not json")) }))
	defer bad.Close()
	if _, err := fetchInfo(context.Background(), bad.URL); err == nil {
		t.Fatal("accepted a non-JSON answer")
	}
}

func splitHostPort(t *testing.T, addr string) (string, uint16) {
	t.Helper()
	w, err := parseServerArg(addr)
	if err != nil {
		t.Fatal(err)
	}
	return w.Host, w.Port
}
