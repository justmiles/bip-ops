package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// httpStrategy polls a game's local HTTP status endpoint that returns a JSON
// object, and reads the player count from one numeric field of it (for example
// Rising World's query webserver: GET / -> {"playercount": 0, ...}).
type httpStrategy struct {
	url          string
	playersField string
	client       *http.Client
}

func newHTTPStrategy(port int, path, playersField string) Strategy {
	if path == "" {
		path = "/"
	}
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	return &httpStrategy{
		url:          fmt.Sprintf("http://127.0.0.1:%d%s", port, path),
		playersField: playersField,
		// Close each connection: keep-alive would hold a socket open on the
		// game's port between polls for no benefit.
		client: &http.Client{
			Timeout:   5 * time.Second,
			Transport: &http.Transport{DisableKeepAlives: true},
		},
	}
}

func (s *httpStrategy) Name() string { return "http" }

func (s *httpStrategy) Collect() (Sample, error) {
	resp, err := s.client.Get(s.url)
	if err != nil {
		return Sample{}, fmt.Errorf("http get: %w", err)
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode != http.StatusOK {
		return Sample{}, fmt.Errorf("http status %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return Sample{}, fmt.Errorf("http read: %w", err)
	}
	count, err := parseHTTPPlayers(body, s.playersField)
	if err != nil {
		return Sample{}, err
	}
	return Sample{ActivePlayerCount: count, ServerReady: true}, nil
}

// parseHTTPPlayers reads the numeric top-level field from a JSON object.
func parseHTTPPlayers(body []byte, field string) (int, error) {
	var obj map[string]json.RawMessage
	if err := json.Unmarshal(body, &obj); err != nil {
		return 0, fmt.Errorf("http parse: %w", err)
	}
	raw, ok := obj[field]
	if !ok {
		return 0, fmt.Errorf("http response has no %q field", field)
	}
	var n float64
	if err := json.Unmarshal(raw, &n); err != nil {
		return 0, fmt.Errorf("http field %q is not a number: %w", field, err)
	}
	if n < 0 {
		return 0, fmt.Errorf("http field %q is negative", field)
	}
	return int(n), nil
}
