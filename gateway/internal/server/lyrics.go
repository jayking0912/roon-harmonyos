package server

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// lyricsAPIBase is the root of the LRCLIB API. It is a package variable so tests
// can point it at a local httptest server.
var lyricsAPIBase = "https://lrclib.net"

const (
	lyricsSource    = "lrclib"
	lyricsUserAgent = "RoonOHOSGateway/0.1 (https://github.com/longshot/roon-harmonyos)"
	lyricsTimeout   = 6 * time.Second

	lyricsCacheTTL = 24 * time.Hour
	lyricsCacheMax = 256

	lyricsBodyLimit = 8 << 20
)

// LyricsResponse is the JSON payload returned by GET /ohos/lyrics.
type LyricsResponse struct {
	Found        bool   `json:"found"`
	Synced       bool   `json:"synced"`
	SyncedLyrics string `json:"synced_lyrics"`
	PlainLyrics  string `json:"plain_lyrics"`
	Source       string `json:"source"`
}

// lyricsRecord mirrors the subset of an LRCLIB track object the gateway needs.
type lyricsRecord struct {
	TrackName    string `json:"trackName"`
	ArtistName   string `json:"artistName"`
	PlainLyrics  string `json:"plainLyrics"`
	SyncedLyrics string `json:"syncedLyrics"`
}

var lyricsHTTPClient = &http.Client{}

// handleLyrics resolves lyrics for a track via LRCLIB.
func (s *Server) handleLyrics(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	title := strings.TrimSpace(q.Get("title"))
	artist := strings.TrimSpace(q.Get("artist"))
	album := strings.TrimSpace(q.Get("album"))
	if title == "" && artist == "" {
		writeLyricsJSON(w, http.StatusBadRequest, map[string]string{"error": "missing title/artist"})
		return
	}

	duration := 0
	if raw := strings.TrimSpace(q.Get("duration")); raw != "" {
		if n, err := strconv.Atoi(raw); err == nil && n > 0 {
			duration = n
		}
	}

	key := lyricsCacheKey(artist, title, album, duration)
	if cached, ok := lyricsCache.get(key); ok {
		writeLyricsJSON(w, http.StatusOK, cached)
		return
	}

	resp, err := lookupLyrics(r.Context(), artist, title, album, duration)
	if err != nil {
		writeLyricsJSON(w, http.StatusBadGateway, map[string]string{"error": "lyrics upstream failed"})
		return
	}

	lyricsCache.put(key, resp)
	writeLyricsJSON(w, http.StatusOK, resp)
}

// lookupLyrics tries LRCLIB's exact-match endpoint first and falls back to search.
func lookupLyrics(ctx context.Context, artist, title, album string, duration int) (LyricsResponse, error) {
	record, ok, err := lyricsGet(ctx, artist, title, album, duration)
	if err != nil {
		return LyricsResponse{}, err
	}
	if !ok {
		record, ok, err = lyricsSearch(ctx, artist, title)
		if err != nil {
			return LyricsResponse{}, err
		}
	}
	if !ok {
		return LyricsResponse{Source: lyricsSource}, nil
	}
	return lyricsResponseFor(record), nil
}

func lyricsResponseFor(record lyricsRecord) LyricsResponse {
	return LyricsResponse{
		Found:        true,
		Synced:       strings.TrimSpace(record.SyncedLyrics) != "",
		SyncedLyrics: record.SyncedLyrics,
		PlainLyrics:  record.PlainLyrics,
		Source:       lyricsSource,
	}
}

// lyricsGet queries /api/get. A non-200 response (including 404) is reported as
// "no exact match" so the caller can fall back to search.
func lyricsGet(ctx context.Context, artist, title, album string, duration int) (lyricsRecord, bool, error) {
	ctx, cancel := context.WithTimeout(ctx, lyricsTimeout)
	defer cancel()

	params := url.Values{}
	params.Set("artist_name", artist)
	params.Set("track_name", title)
	params.Set("album_name", album)
	params.Set("duration", strconv.Itoa(duration))

	resp, err := lyricsRequest(ctx, "/api/get", params)
	if err != nil {
		return lyricsRecord{}, false, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
		return lyricsRecord{}, false, nil
	}

	var record lyricsRecord
	if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsBodyLimit)).Decode(&record); err != nil {
		return lyricsRecord{}, false, fmt.Errorf("decode lyrics: %w", err)
	}
	return record, true, nil
}

// lyricsSearch queries /api/search and picks the best matching record.
func lyricsSearch(ctx context.Context, artist, title string) (lyricsRecord, bool, error) {
	ctx, cancel := context.WithTimeout(ctx, lyricsTimeout)
	defer cancel()

	params := url.Values{}
	params.Set("track_name", title)
	params.Set("artist_name", artist)

	resp, err := lyricsRequest(ctx, "/api/search", params)
	if err != nil {
		return lyricsRecord{}, false, err
	}
	defer resp.Body.Close()

	if resp.StatusCode == http.StatusNotFound {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
		return lyricsRecord{}, false, nil
	}
	if resp.StatusCode != http.StatusOK {
		_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
		return lyricsRecord{}, false, fmt.Errorf("lyrics search status %d", resp.StatusCode)
	}

	var records []lyricsRecord
	if err := json.NewDecoder(io.LimitReader(resp.Body, lyricsBodyLimit)).Decode(&records); err != nil {
		return lyricsRecord{}, false, fmt.Errorf("decode lyrics search: %w", err)
	}
	record, ok := pickLyricsRecord(records, artist, title)
	return record, ok, nil
}

// pickLyricsRecord prefers a case-insensitive track match whose artist contains
// the requested artist, then any result with synced lyrics, then the first result.
func pickLyricsRecord(records []lyricsRecord, artist, title string) (lyricsRecord, bool) {
	wantArtist := strings.ToLower(strings.TrimSpace(artist))
	wantTitle := strings.TrimSpace(title)

	for _, record := range records {
		if strings.EqualFold(strings.TrimSpace(record.TrackName), wantTitle) &&
			strings.Contains(strings.ToLower(record.ArtistName), wantArtist) {
			return record, true
		}
	}
	for _, record := range records {
		if strings.TrimSpace(record.SyncedLyrics) != "" {
			return record, true
		}
	}
	if len(records) > 0 {
		return records[0], true
	}
	return lyricsRecord{}, false
}

func lyricsRequest(ctx context.Context, path string, params url.Values) (*http.Response, error) {
	endpoint := strings.TrimRight(lyricsAPIBase, "/") + path
	if encoded := params.Encode(); encoded != "" {
		endpoint += "?" + encoded
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", lyricsUserAgent)
	req.Header.Set("Accept", "application/json")
	return lyricsHTTPClient.Do(req)
}

func writeLyricsJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

type lyricsCacheEntry struct {
	response  LyricsResponse
	expiresAt time.Time
}

// lyricsCacheStore is a small mutex-guarded TTL cache shared by all servers.
type lyricsCacheStore struct {
	mu      sync.Mutex
	entries map[string]lyricsCacheEntry
}

var lyricsCache = newLyricsCacheStore()

func newLyricsCacheStore() *lyricsCacheStore {
	return &lyricsCacheStore{entries: make(map[string]lyricsCacheEntry)}
}

func lyricsCacheKey(artist, title, album string, duration int) string {
	return strings.ToLower(artist) + "|" + strings.ToLower(title) + "|" +
		strings.ToLower(album) + "|" + strconv.Itoa(duration)
}

func (c *lyricsCacheStore) get(key string) (LyricsResponse, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()

	entry, ok := c.entries[key]
	if !ok {
		return LyricsResponse{}, false
	}
	if !time.Now().Before(entry.expiresAt) {
		delete(c.entries, key)
		return LyricsResponse{}, false
	}
	return entry.response, true
}

func (c *lyricsCacheStore) put(key string, response LyricsResponse) {
	now := time.Now()

	c.mu.Lock()
	defer c.mu.Unlock()

	for k, entry := range c.entries {
		if !now.Before(entry.expiresAt) {
			delete(c.entries, k)
		}
	}

	if entry, ok := c.entries[key]; ok {
		entry.response = response
		entry.expiresAt = now.Add(lyricsCacheTTL)
		c.entries[key] = entry
		return
	}

	for len(c.entries) >= lyricsCacheMax {
		oldestKey := ""
		var oldestExpiry time.Time
		for k, entry := range c.entries {
			if oldestKey == "" || entry.expiresAt.Before(oldestExpiry) {
				oldestKey, oldestExpiry = k, entry.expiresAt
			}
		}
		if oldestKey == "" {
			break
		}
		delete(c.entries, oldestKey)
	}

	c.entries[key] = lyricsCacheEntry{response: response, expiresAt: now.Add(lyricsCacheTTL)}
}
