package main

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5/pgxpool"
)

// dbTimeout bounds every request-path database call, so an unreachable database gives 503 fast.
const dbTimeout = 2 * time.Second

type item struct {
	ID        int64     `json:"id"`
	Name      string    `json:"name"`
	CreatedAt time.Time `json:"created_at"`
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

func listItems(pool *pgxpool.Pool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if pool == nil {
			writeErr(w, http.StatusServiceUnavailable, "postgres is not configured")
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), dbTimeout)
		defer cancel()
		rows, err := pool.Query(ctx, `SELECT id, name, created_at FROM app.items ORDER BY created_at DESC, id DESC LIMIT 100`)
		if err != nil {
			slog.Warn("list items", "err", err)
			writeErr(w, http.StatusServiceUnavailable, "database unavailable")
			return
		}
		defer rows.Close()
		items := []item{} // [] not null when empty
		for rows.Next() {
			var it item
			if err := rows.Scan(&it.ID, &it.Name, &it.CreatedAt); err != nil {
				slog.Warn("list items scan", "err", err)
				writeErr(w, http.StatusServiceUnavailable, "database unavailable")
				return
			}
			items = append(items, it)
		}
		if err := rows.Err(); err != nil {
			slog.Warn("list items rows", "err", err)
			writeErr(w, http.StatusServiceUnavailable, "database unavailable")
			return
		}
		writeJSON(w, http.StatusOK, items)
	}
}

func createItem(pool *pgxpool.Pool) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if pool == nil {
			writeErr(w, http.StatusServiceUnavailable, "postgres is not configured")
			return
		}
		var body struct {
			Name string `json:"name"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil {
			var tooBig *http.MaxBytesError
			if errors.As(err, &tooBig) {
				writeErr(w, http.StatusRequestEntityTooLarge, "body over 4096 bytes")
				return
			}
			writeErr(w, http.StatusBadRequest, "body must be JSON like {\"name\": \"...\"}")
			return
		}
		name := strings.TrimSpace(body.Name)
		if n := utf8.RuneCountInString(name); n < 1 || n > 200 || strings.ContainsRune(name, 0) {
			writeErr(w, http.StatusBadRequest, "name must be 1-200 characters, without NUL")
			return
		}
		var it item
		ctx, cancel := context.WithTimeout(r.Context(), dbTimeout)
		defer cancel()
		err := pool.QueryRow(ctx, `INSERT INTO app.items (name) VALUES ($1) RETURNING id, name, created_at`, name).
			Scan(&it.ID, &it.Name, &it.CreatedAt)
		if err != nil {
			slog.Warn("create item", "err", err)
			writeErr(w, http.StatusServiceUnavailable, "database unavailable")
			return
		}
		writeJSON(w, http.StatusCreated, it)
	}
}

// postgresStatus is computed per request; SELECT 1 must answer within 2 s.
func postgresStatus(ctx context.Context, pool *pgxpool.Pool) string {
	if pool == nil {
		return "off"
	}
	ctx, cancel := context.WithTimeout(ctx, dbTimeout)
	defer cancel()
	if _, err := pool.Exec(ctx, "SELECT 1"); err != nil {
		slog.Warn("postgres status check", "err", err)
		return "failing"
	}
	return "ok"
}
