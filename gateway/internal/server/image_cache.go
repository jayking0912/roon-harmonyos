package server

import (
	"container/list"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type cacheEntry struct {
	key         string
	contentType string
	data        []byte
}

// ImageProxy fetches /api/image/* from Roon Core with bounded in-memory LRU + optional disk cache.
type ImageProxy struct {
	coreBaseURL string
	client      *http.Client
	diskDir     string
	maxBytes    int64

	mu       sync.Mutex
	curBytes int64
	lru      *list.List
	items    map[string]*list.Element
}

// NewImageProxy constructs an ImageProxy for coreHTTPBase (e.g. "http://192.0.2.10:9100").
func NewImageProxy(coreHTTPBase, diskDir string, maxMB int) *ImageProxy {
	maxBytes := int64(maxMB) * 1024 * 1024
	if maxBytes < 0 {
		maxBytes = 0
	}
	if diskDir != "" {
		_ = os.MkdirAll(diskDir, 0o755)
	}
	return &ImageProxy{
		coreBaseURL: strings.TrimRight(coreHTTPBase, "/"),
		client:      &http.Client{Timeout: 10 * time.Second},
		diskDir:     diskDir,
		maxBytes:    maxBytes,
		lru:         list.New(),
		items:       make(map[string]*list.Element),
	}
}

func (p *ImageProxy) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	// Reject path traversal or unexpected prefixes
	if !strings.HasPrefix(r.URL.Path, "/api/image/") || strings.Contains(r.URL.Path, "..") {
		http.Error(w, "invalid image path", http.StatusBadRequest)
		return
	}

	cacheKey := r.URL.RequestURI()
	if entry, ok := p.getMemory(cacheKey); ok {
		writeImageResponse(w, entry)
		return
	}
	if entry, ok := p.getDisk(cacheKey); ok {
		p.putMemory(entry)
		writeImageResponse(w, entry)
		return
	}

	targetURL, err := url.Parse(p.coreBaseURL + r.URL.Path)
	if err != nil {
		http.Error(w, "bad upstream url", http.StatusBadGateway)
		return
	}
	targetURL.RawQuery = r.URL.RawQuery

	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, targetURL.String(), nil)
	if err != nil {
		http.Error(w, "upstream request error", http.StatusBadGateway)
		return
	}
	resp, err := p.client.Do(req)
	if err != nil {
		http.Error(w, fmt.Sprintf("core image fetch failed: %v", err), http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		w.WriteHeader(resp.StatusCode)
		_, _ = io.Copy(w, io.LimitReader(resp.Body, 1024))
		return
	}

	body, err := io.ReadAll(io.LimitReader(resp.Body, 16*1024*1024))
	if err != nil {
		http.Error(w, "read upstream image failed", http.StatusBadGateway)
		return
	}
	ct := resp.Header.Get("Content-Type")
	if ct == "" {
		ct = "image/jpeg"
	}

	entry := cacheEntry{key: cacheKey, contentType: ct, data: body}
	p.putMemory(entry)
	p.putDisk(entry)
	writeImageResponse(w, entry)
}

func writeImageResponse(w http.ResponseWriter, e cacheEntry) {
	w.Header().Set("Content-Type", e.contentType)
	w.Header().Set("Cache-Control", "public, max-age=86400")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(e.data)
}

func (p *ImageProxy) getMemory(key string) (cacheEntry, bool) {
	if p.maxBytes <= 0 {
		return cacheEntry{}, false
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if elem, ok := p.items[key]; ok {
		p.lru.MoveToFront(elem)
		return elem.Value.(cacheEntry), true
	}
	return cacheEntry{}, false
}

func (p *ImageProxy) putMemory(e cacheEntry) {
	if p.maxBytes <= 0 || int64(len(e.data)) > p.maxBytes {
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if elem, ok := p.items[e.key]; ok {
		old := elem.Value.(cacheEntry)
		p.curBytes -= int64(len(old.data))
		elem.Value = e
		p.curBytes += int64(len(e.data))
		p.lru.MoveToFront(elem)
	} else {
		elem := p.lru.PushFront(e)
		p.items[e.key] = elem
		p.curBytes += int64(len(e.data))
	}
	for p.curBytes > p.maxBytes && p.lru.Len() > 0 {
		back := p.lru.Back()
		if back == nil {
			break
		}
		removed := p.lru.Remove(back).(cacheEntry)
		delete(p.items, removed.key)
		p.curBytes -= int64(len(removed.data))
	}
}

func (p *ImageProxy) diskPaths(key string) (dataPath, metaPath string) {
	h := sha256.Sum256([]byte(key))
	name := hex.EncodeToString(h[:])
	return filepath.Join(p.diskDir, name+".bin"), filepath.Join(p.diskDir, name+".ct")
}

func (p *ImageProxy) getDisk(key string) (cacheEntry, bool) {
	if p.diskDir == "" {
		return cacheEntry{}, false
	}
	dp, mp := p.diskPaths(key)
	b, err := os.ReadFile(dp)
	if err != nil {
		return cacheEntry{}, false
	}
	ctBytes, err := os.ReadFile(mp)
	ct := "image/jpeg"
	if err == nil && len(ctBytes) > 0 {
		ct = string(ctBytes)
	}
	return cacheEntry{key: key, contentType: ct, data: b}, true
}

func (p *ImageProxy) putDisk(e cacheEntry) {
	if p.diskDir == "" {
		return
	}
	dp, mp := p.diskPaths(e.key)
	_ = os.WriteFile(dp, e.data, 0o644)
	_ = os.WriteFile(mp, []byte(e.contentType), 0o644)
}
