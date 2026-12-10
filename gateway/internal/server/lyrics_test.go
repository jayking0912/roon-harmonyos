package server

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

const testLyricsToken = "test-secret-token"

const lyricsNotFoundJSON = `{"found":false,"synced":false,"synced_lyrics":"","plain_lyrics":"","source":"lrclib"}`

// newLyricsGateway starts a gateway wired to a dummy Roon Core.
func newLyricsGateway(t *testing.T) *httptest.Server {
	t.Helper()

	core := httptest.NewServer(http.NotFoundHandler())
	t.Cleanup(core.Close)

	srv, _, _, _ := setupTestServer(t, core)
	gw := httptest.NewServer(srv.Handler())
	t.Cleanup(gw.Close)
	return gw
}

// useLyricsUpstream points lyricsAPIBase at a mock LRCLIB server and restores it.
func useLyricsUpstream(t *testing.T, handler http.HandlerFunc) {
	t.Helper()

	upstream := httptest.NewServer(handler)
	oldBase := lyricsAPIBase
	lyricsAPIBase = upstream.URL
	t.Cleanup(func() {
		lyricsAPIBase = oldBase
		upstream.Close()
	})
}

func resetLyricsCache() {
	lyricsCache = newLyricsCacheStore()
}

type lyricsHTTPResult struct {
	status int
	body   string
	lyrics LyricsResponse
}

func requestLyrics(t *testing.T, gw *httptest.Server, title, artist, album, duration string) lyricsHTTPResult {
	t.Helper()

	q := url.Values{}
	q.Set("title", title)
	q.Set("artist", artist)
	q.Set("album", album)
	q.Set("duration", duration)
	q.Set("token", testLyricsToken)

	res, err := http.Get(gw.URL + "/ohos/lyrics?" + q.Encode())
	if err != nil {
		t.Fatalf("GET /ohos/lyrics: %v", err)
	}
	defer res.Body.Close()

	raw, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatalf("read /ohos/lyrics body: %v", err)
	}

	result := lyricsHTTPResult{
		status: res.StatusCode,
		body:   strings.TrimSpace(string(raw)),
	}
	if res.StatusCode == http.StatusOK {
		if err := json.Unmarshal(raw, &result.lyrics); err != nil {
			t.Fatalf("decode /ohos/lyrics response %q: %v", result.body, err)
		}
	}
	return result
}

func TestLyricsGetHitWithSyncedLyrics(t *testing.T) {
	resetLyricsCache()

	var getCalls, searchCalls atomic.Int32
	var userAgent, accept string
	useLyricsUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/get":
			getCalls.Add(1)
			userAgent = r.Header.Get("User-Agent")
			accept = r.Header.Get("Accept")
			query := r.URL.Query()
			if query.Get("artist_name") != "Artist A" ||
				query.Get("track_name") != "Song A" ||
				query.Get("album_name") != "Album A" ||
				query.Get("duration") != "215" {
				t.Errorf("unexpected /api/get query: %s", r.URL.RawQuery)
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `{"id":1,"trackName":"Song A","artistName":"Artist A","albumName":"Album A","duration":215,"plainLyrics":"plain a","syncedLyrics":"[00:01.00]line a"}`)
		default:
			searchCalls.Add(1)
			http.NotFound(w, r)
		}
	})

	gw := newLyricsGateway(t)
	got := requestLyrics(t, gw, "Song A", "Artist A", "Album A", "215")

	if got.status != http.StatusOK {
		t.Fatalf("status = %d, want 200 (body %s)", got.status, got.body)
	}
	want := LyricsResponse{
		Found:        true,
		Synced:       true,
		SyncedLyrics: "[00:01.00]line a",
		PlainLyrics:  "plain a",
		Source:       "lrclib",
	}
	if got.lyrics != want {
		t.Fatalf("lyrics = %+v, want %+v", got.lyrics, want)
	}
	if getCalls.Load() != 1 || searchCalls.Load() != 0 {
		t.Fatalf("upstream calls get=%d search=%d, want get=1 search=0", getCalls.Load(), searchCalls.Load())
	}
	if userAgent != lyricsUserAgent {
		t.Fatalf("User-Agent = %q, want %q", userAgent, lyricsUserAgent)
	}
	if accept != "application/json" {
		t.Fatalf("Accept = %q, want application/json", accept)
	}
}

func TestLyricsGetNotFoundFallsBackToSearch(t *testing.T) {
	resetLyricsCache()

	var searchCalls atomic.Int32
	useLyricsUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/get":
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusNotFound)
			_, _ = io.WriteString(w, `{"code":404,"name":"TrackNotFound","message":"no lyrics"}`)
		case "/api/search":
			searchCalls.Add(1)
			query := r.URL.Query()
			if query.Get("track_name") != "Song B" || query.Get("artist_name") != "Artist B" {
				t.Errorf("unexpected /api/search query: %s", r.URL.RawQuery)
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[
				{"trackName":"Unrelated","artistName":"Someone Else","syncedLyrics":"[00:00.00]wrong"},
				{"trackName":"song b","artistName":"The Artist B","plainLyrics":"plain b","syncedLyrics":"[00:01.00]line b"},
				{"trackName":"Song B","artistName":"Artist B","syncedLyrics":"[00:02.00]second"}
			]`)
		default:
			http.NotFound(w, r)
		}
	})

	gw := newLyricsGateway(t)
	got := requestLyrics(t, gw, "Song B", "Artist B", "", "")

	if got.status != http.StatusOK {
		t.Fatalf("status = %d, want 200 (body %s)", got.status, got.body)
	}
	want := LyricsResponse{
		Found:        true,
		Synced:       true,
		SyncedLyrics: "[00:01.00]line b",
		PlainLyrics:  "plain b",
		Source:       "lrclib",
	}
	if got.lyrics != want {
		t.Fatalf("lyrics = %+v, want %+v", got.lyrics, want)
	}
	if searchCalls.Load() != 1 {
		t.Fatalf("search calls = %d, want 1", searchCalls.Load())
	}
}

func TestLyricsMissingTitleArtist(t *testing.T) {
	resetLyricsCache()

	var upstreamCalls atomic.Int32
	useLyricsUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		upstreamCalls.Add(1)
		http.NotFound(w, r)
	})

	gw := newLyricsGateway(t)

	got := requestLyrics(t, gw, "", "", "", "")
	if got.status != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400 (body %s)", got.status, got.body)
	}
	if got.body != `{"error":"missing title/artist"}` {
		t.Fatalf("body = %s, want missing title/artist error", got.body)
	}
	if upstreamCalls.Load() != 0 {
		t.Fatalf("upstream calls = %d, want 0 for invalid request", upstreamCalls.Load())
	}

	// Only one of title/artist is required; a title-only lookup is valid.
	got = requestLyrics(t, gw, "Song D", "", "", "")
	if got.status != http.StatusOK {
		t.Fatalf("title-only status = %d, want 200 (body %s)", got.status, got.body)
	}
	if got.body != lyricsNotFoundJSON {
		t.Fatalf("title-only body = %s, want %s", got.body, lyricsNotFoundJSON)
	}
}

func TestLyricsUpstreamFailure(t *testing.T) {
	resetLyricsCache()

	var upstreamCalls atomic.Int32
	useLyricsUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		upstreamCalls.Add(1)
		http.Error(w, "boom", http.StatusInternalServerError)
	})

	gw := newLyricsGateway(t)
	for i := 0; i < 2; i++ {
		got := requestLyrics(t, gw, "Song E", "Artist E", "", "120")
		if got.status != http.StatusBadGateway {
			t.Fatalf("request %d status = %d, want 502 (body %s)", i, got.status, got.body)
		}
		if got.body != `{"error":"lyrics upstream failed"}` {
			t.Fatalf("request %d body = %s, want generic upstream error", i, got.body)
		}
		if strings.Contains(got.body, "boom") {
			t.Fatalf("request %d leaked upstream internals: %s", i, got.body)
		}
	}
	// Two requests, each trying get + search; failures must not be cached.
	if upstreamCalls.Load() != 4 {
		t.Fatalf("upstream calls = %d, want 4 (get+search per request)", upstreamCalls.Load())
	}
}

func TestLyricsCacheHit(t *testing.T) {
	resetLyricsCache()

	var getCalls atomic.Int32
	useLyricsUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/get" {
			t.Errorf("unexpected upstream path %q", r.URL.Path)
			http.NotFound(w, r)
			return
		}
		getCalls.Add(1)
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"trackName":"Song F","artistName":"Artist F","plainLyrics":"plain f","syncedLyrics":"[00:01.00]line f"}`)
	})

	gw := newLyricsGateway(t)
	first := requestLyrics(t, gw, "Song F", "Artist F", "Album F", "200")
	if first.status != http.StatusOK || !first.lyrics.Found {
		t.Fatalf("first request status=%d lyrics=%+v", first.status, first.lyrics)
	}
	if first.lyrics.SyncedLyrics != "[00:01.00]line f" || first.lyrics.PlainLyrics != "plain f" {
		t.Fatalf("first request lyrics = %+v", first.lyrics)
	}

	// The cache key is case-insensitive and the cached copy must not hit upstream.
	second := requestLyrics(t, gw, "song f", "ARTIST f", "album f", "200")
	if second.status != http.StatusOK {
		t.Fatalf("second request status = %d, want 200", second.status)
	}
	if second.lyrics != first.lyrics {
		t.Fatalf("cached lyrics = %+v, want %+v", second.lyrics, first.lyrics)
	}
	if getCalls.Load() != 1 {
		t.Fatalf("upstream get calls = %d, want 1 (second request served from cache)", getCalls.Load())
	}
}

func TestLyricsNotFoundIsCached(t *testing.T) {
	resetLyricsCache()

	var getCalls, searchCalls atomic.Int32
	useLyricsUpstream(t, func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/get":
			getCalls.Add(1)
			http.NotFound(w, r)
		case "/api/search":
			searchCalls.Add(1)
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `[]`)
		default:
			http.NotFound(w, r)
		}
	})

	gw := newLyricsGateway(t)
	for i := 0; i < 2; i++ {
		got := requestLyrics(t, gw, "Song G", "Artist G", "", "0")
		if got.status != http.StatusOK {
			t.Fatalf("request %d status = %d, want 200", i, got.status)
		}
		if got.body != lyricsNotFoundJSON {
			t.Fatalf("request %d body = %s, want %s", i, got.body, lyricsNotFoundJSON)
		}
	}
	if getCalls.Load() != 1 || searchCalls.Load() != 1 {
		t.Fatalf("upstream calls get=%d search=%d, want 1 each (not-found cached)", getCalls.Load(), searchCalls.Load())
	}
}

func TestLyricsCacheMaxEntries(t *testing.T) {
	cache := newLyricsCacheStore()
	base := time.Now()

	cache.mu.Lock()
	for i := 0; i < lyricsCacheMax+44; i++ {
		cache.entries[fmt.Sprintf("k%03d", i)] = lyricsCacheEntry{
			response:  LyricsResponse{Found: true},
			expiresAt: base.Add(time.Hour + time.Duration(i)*time.Second),
		}
	}
	cache.mu.Unlock()

	cache.put("fresh", LyricsResponse{Found: true})

	cache.mu.Lock()
	defer cache.mu.Unlock()
	if len(cache.entries) != lyricsCacheMax {
		t.Fatalf("cache size = %d, want %d", len(cache.entries), lyricsCacheMax)
	}
	if _, ok := cache.entries["k000"]; ok {
		t.Fatal("oldest entry k000 should have been evicted")
	}
	if _, ok := cache.entries["fresh"]; !ok {
		t.Fatal("newest entry should be present")
	}
}
