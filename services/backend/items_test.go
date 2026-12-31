package main

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// closedPool is a password-auth pool on a port nothing listens on, no TLS.
func closedPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	cfg, err := pgxpool.ParseConfig("host=127.0.0.1 port=1 user=app dbname=app sslmode=disable")
	if err != nil {
		t.Fatal(err)
	}
	pool, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func post(h http.Handler, body string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest("POST", "/api/items", strings.NewReader(body)))
	return rec
}

func errorBody(t *testing.T, rec *httptest.ResponseRecorder) {
	t.Helper()
	var e map[string]string
	if err := json.Unmarshal(rec.Body.Bytes(), &e); err != nil || e["error"] == "" {
		t.Fatalf("body %q is not {\"error\": ...}", rec.Body.String())
	}
	if ct := rec.Header().Get("Content-Type"); ct != "application/json" {
		t.Fatalf("content-type = %q", ct)
	}
}

func TestTLSConfig(t *testing.T) {
	cfg, err := tlsConfig("db.example.com")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.RootCAs == nil || len(cfg.RootCAs.Subjects()) < 1 {
		t.Fatal("no root CAs loaded")
	}
	if cfg.ServerName != "db.example.com" || cfg.InsecureSkipVerify || cfg.MinVersion != tls.VersionTLS12 {
		t.Fatalf("bad config: %+v", cfg)
	}
}

func TestPoolConfigTokenPerConnect(t *testing.T) {
	calls := 0
	tok := func(context.Context) (string, error) { calls++; return fmt.Sprintf("tok-%d", calls), nil }
	cfg, err := poolConfig("db.example.com", "app", "app", tok)
	if err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if err := cfg.BeforeConnect(context.Background(), cfg.ConnConfig); err != nil {
			t.Fatal(err)
		}
	}
	cc := cfg.ConnConfig
	if cc.Password != "tok-2" || calls != 2 {
		t.Fatalf("password %q, calls %d", cc.Password, calls)
	}
	if cc.Port != 5432 || cc.User != "app" || cc.TLSConfig == nil || cc.TLSConfig.ServerName != "db.example.com" {
		t.Fatalf("bad conn config: port %d user %q tls %v", cc.Port, cc.User, cc.TLSConfig)
	}
	if cfg.MinConns != 1 {
		t.Fatalf("MinConns %d, want 1", cfg.MinConns)
	}
	if len(cc.Fallbacks) != 0 || cc.TLSConfig.InsecureSkipVerify || cc.ConnectTimeout != 10*time.Second {
		t.Fatalf("unsafe conn config: fallbacks %d, skip-verify %v, timeout %s", len(cc.Fallbacks), cc.TLSConfig.InsecureSkipVerify, cc.ConnectTimeout)
	}
}

func TestSetupConfig(t *testing.T) {
	cc, err := setupConfig("db.example.com", "app", "master", "pw")
	if err != nil {
		t.Fatal(err)
	}
	if len(cc.Fallbacks) != 0 || cc.TLSConfig.InsecureSkipVerify || cc.TLSConfig.ServerName != "db.example.com" || cc.ConnectTimeout != 10*time.Second {
		t.Fatalf("unsafe setup config: fallbacks %d, skip-verify %v, server %q, timeout %s", len(cc.Fallbacks), cc.TLSConfig.InsecureSkipVerify, cc.TLSConfig.ServerName, cc.ConnectTimeout)
	}
}

func TestStatusFailing(t *testing.T) {
	h := newHandler(closedPool(t), env(nil))
	start := time.Now()
	rec := do(h, "GET", "/api/status")
	if d := time.Since(start); d > 3*time.Second {
		t.Fatalf("status took %s", d)
	}
	var got map[string]string
	if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil || got["postgres"] != "failing" {
		t.Fatalf("got %v (%v)", got, err)
	}
	if rec := do(h, "GET", "/healthz"); rec.Code != 200 {
		t.Fatalf("healthz = %d", rec.Code)
	}
}

func TestItemsOff(t *testing.T) {
	h := newHandler(nil, env(nil))
	for _, rec := range []*httptest.ResponseRecorder{do(h, "GET", "/api/items"), post(h, `{"name":"x"}`)} {
		if rec.Code != 503 {
			t.Fatalf("status = %d, want 503", rec.Code)
		}
		errorBody(t, rec)
	}
}

func TestItemsValidation(t *testing.T) {
	h := newHandler(closedPool(t), env(nil))
	tests := []struct {
		name, body string
		want       int
	}{
		{"empty object", `{}`, 400},
		{"empty name", `{"name":""}`, 400},
		{"blank name", `{"name":"   "}`, 400},
		{"too long", `{"name":"` + strings.Repeat("é", 201) + `"}`, 400},
		{"nul in name", `{"name":"a\u0000b"}`, 400},
		{"not json", `not json`, 400},
		{"too big", `{"name":"` + strings.Repeat("a", 5000) + `"}`, 413},
		{"valid reaches db", `{"name":"ok"}`, 503},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			rec := post(h, tt.body)
			if rec.Code != tt.want {
				t.Fatalf("status = %d, want %d", rec.Code, tt.want)
			}
			errorBody(t, rec)
		})
	}
}

func list(t *testing.T, h http.Handler) []item {
	t.Helper()
	rec := do(h, "GET", "/api/items")
	if rec.Code != 200 {
		t.Fatalf("GET status = %d: %s", rec.Code, rec.Body)
	}
	if strings.TrimSpace(rec.Body.String()) == "null" {
		t.Fatal("list is null, want []")
	}
	var items []item
	if err := json.Unmarshal(rec.Body.Bytes(), &items); err != nil {
		t.Fatal(err)
	}
	return items
}

func TestItemsPostgres(t *testing.T) {
	superURL, dbName := testDB(t)
	if err := runSetup(t, superURL, dbName); err != nil {
		t.Fatal(err)
	}
	pool := appPool(t, superURL, dbName)
	if _, err := migrate(context.Background(), pool, migrationFilesFS(t)); err != nil {
		t.Fatal(err)
	}
	h := newHandler(pool, env(nil))

	if got := list(t, h); len(got) != 0 {
		t.Fatalf("empty table gave %v", got)
	}
	rec := post(h, `{"name":"  first  "}`)
	var it item
	if rec.Code != 201 || json.Unmarshal(rec.Body.Bytes(), &it) != nil || it.Name != "first" || it.ID == 0 {
		t.Fatalf("POST = %d %s", rec.Code, rec.Body)
	}
	if rec := post(h, `{"name":"second"}`); rec.Code != 201 {
		t.Fatalf("POST = %d", rec.Code)
	}
	if got := list(t, h); len(got) != 2 || got[0].Name != "second" || got[1].Name != "first" {
		t.Fatalf("order: %v", got)
	}
	if rec := post(h, `{"name":"`+strings.Repeat("é", 200)+`"}`); rec.Code != 201 {
		t.Fatalf("200 runes = %d %s", rec.Code, rec.Body)
	}
	for i := range 105 {
		if rec := post(h, fmt.Sprintf(`{"name":"n%d"}`, i)); rec.Code != 201 {
			t.Fatalf("insert %d = %d", i, rec.Code)
		}
	}
	if got := list(t, h); len(got) != 100 {
		t.Fatalf("len = %d, want 100", len(got))
	}
	var st map[string]string
	if err := json.Unmarshal(do(h, "GET", "/api/status").Body.Bytes(), &st); err != nil || st["postgres"] != "ok" {
		t.Fatalf("status %v (%v)", st, err)
	}
}

func TestItemsUnreachable(t *testing.T) {
	cfg, err := pgxpool.ParseConfig("host=192.0.2.1 port=5432 user=app dbname=app sslmode=disable")
	if err != nil {
		t.Fatal(err)
	}
	pool, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	h := newHandler(pool, env(nil))
	for name, fn := range map[string]func() *httptest.ResponseRecorder{
		"GET":  func() *httptest.ResponseRecorder { return do(h, "GET", "/api/items") },
		"POST": func() *httptest.ResponseRecorder { return post(h, `{"name":"x"}`) },
	} {
		start := time.Now()
		rec := fn()
		d := time.Since(start)
		t.Logf("%s took %s", name, d)
		if d > 3*time.Second || rec.Code != 503 {
			t.Fatalf("%s: status %d after %s, want 503 within 3s", name, rec.Code, d)
		}
		errorBody(t, rec)
	}
}
