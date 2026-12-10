package server

import (
	"crypto/subtle"
	"net/http"
	"strings"
)

// AuthMiddleware verifies the gateway Bearer token from Authorization header,
// X-Gateway-Token header, or ?token= query parameter.
func AuthMiddleware(expectedToken string, next http.Handler) http.Handler {
	expected := []byte(expectedToken)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if len(expected) == 0 {
			next.ServeHTTP(w, r)
			return
		}
		tok := extractToken(r)
		if tok == "" || subtle.ConstantTimeCompare([]byte(tok), expected) != 1 {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusUnauthorized)
			_, _ = w.Write([]byte(`{"error":"unauthorized"}`))
			return
		}
		next.ServeHTTP(w, r)
	})
}

func extractToken(r *http.Request) string {
	auth := strings.TrimSpace(r.Header.Get("Authorization"))
	if len(auth) > 7 && strings.EqualFold(auth[:7], "Bearer ") {
		return strings.TrimSpace(auth[7:])
	}
	if h := strings.TrimSpace(r.Header.Get("X-Gateway-Token")); h != "" {
		return h
	}
	if q := strings.TrimSpace(r.URL.Query().Get("token")); q != "" {
		return q
	}
	return ""
}
