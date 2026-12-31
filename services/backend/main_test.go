package main

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"
)

func env(m map[string]string) func(string) string {
	return func(k string) string { return m[k] }
}

func do(h http.Handler, method, path string) *httptest.ResponseRecorder {
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(method, path, nil))
	return rec
}

func TestHealthz(t *testing.T) {
	if rec := do(newHandler(nil, env(nil)), "GET", "/healthz"); rec.Code != 200 {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
}

func TestStatus(t *testing.T) {
	tests := []struct {
		name string
		env  map[string]string
		want map[string]string
	}{
		{"all off", nil, map[string]string{"postgres": "off", "valkey": "off", "s3": "off"}},
		{"valkey and s3 configured", map[string]string{"VALKEY_ENDPOINT": "v:6379", "S3_BUCKET": "b"}, map[string]string{"postgres": "off", "valkey": "configured", "s3": "configured"}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			rec := do(newHandler(nil, env(tt.env)), "GET", "/api/status")
			if rec.Code != 200 {
				t.Fatalf("status = %d, want 200", rec.Code)
			}
			if ct := rec.Header().Get("Content-Type"); ct != "application/json" {
				t.Fatalf("content-type = %q", ct)
			}
			var got map[string]string
			if err := json.Unmarshal(rec.Body.Bytes(), &got); err != nil {
				t.Fatal(err)
			}
			if len(got) != len(tt.want) {
				t.Fatalf("got %v, want %v", got, tt.want)
			}
			for k, v := range tt.want {
				if got[k] != v {
					t.Fatalf("got %v, want %v", got, tt.want)
				}
			}
		})
	}
}

func TestStatusWrongMethod(t *testing.T) {
	if rec := do(newHandler(nil, env(nil)), "POST", "/api/status"); rec.Code != 405 {
		t.Fatalf("status = %d, want 405", rec.Code)
	}
}

func TestUnknownPath(t *testing.T) {
	if rec := do(newHandler(nil, env(nil)), "GET", "/nope"); rec.Code != 404 {
		t.Fatalf("status = %d, want 404", rec.Code)
	}
}

func TestRequestLog(t *testing.T) {
	var buf bytes.Buffer
	h := logRequests(slog.New(slog.NewJSONHandler(&buf, nil)), newHandler(nil, env(nil)))
	do(h, "GET", "/nope")
	var line map[string]any
	if err := json.Unmarshal(buf.Bytes(), &line); err != nil {
		t.Fatalf("log %q: %v", buf.String(), err)
	}
	if line["method"] != "GET" || line["path"] != "/nope" || line["status"] != float64(404) {
		t.Fatalf("log = %v", line)
	}
	if _, ok := line["duration_ms"]; !ok {
		t.Fatalf("no duration_ms in %v", line)
	}
}
