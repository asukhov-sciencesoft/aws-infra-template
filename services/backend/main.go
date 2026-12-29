package main

import (
	"context"
	"errors"
	"io/fs"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

func newHandler(pool *pgxpool.Pool, getenv func(string) string) http.Handler {
	state := func(name string) string {
		if getenv(name) == "" {
			return "off"
		}
		return "configured"
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {})
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{
			"postgres": postgresStatus(r.Context(), pool),
			"valkey":   state("VALKEY_ENDPOINT"),
			"s3":       state("S3_BUCKET"),
		})
	})
	mux.HandleFunc("GET /api/items", listItems(pool))
	mux.HandleFunc("POST /api/items", createItem(pool))
	return mux
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusWriter) WriteHeader(code int) {
	w.status = code
	w.ResponseWriter.WriteHeader(code)
}

func logRequests(log *slog.Logger, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		sw := &statusWriter{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(sw, r)
		log.Info("request", "method", r.Method, "path", r.URL.Path, "status", sw.status,
			"duration_ms", float64(time.Since(start).Microseconds())/1000)
	})
}

// runSetupDB connects once as the master user and exits non-zero on any error,
// so the Job's backoff retries.
func runSetupDB(log *slog.Logger) int {
	host, db := os.Getenv("POSTGRES_ENDPOINT"), os.Getenv("POSTGRES_DB")
	user, password := os.Getenv("POSTGRES_MASTER_USER"), os.Getenv("POSTGRES_MASTER_PASSWORD")
	if host == "" || db == "" || user == "" || password == "" {
		log.Error("setup-db needs POSTGRES_ENDPOINT, POSTGRES_DB, POSTGRES_MASTER_USER and POSTGRES_MASTER_PASSWORD")
		return 1
	}
	tc, err := tlsConfig(host)
	if err != nil {
		log.Error("setup-db tls", "err", err)
		return 1
	}
	cfg, err := pgx.ParseConfig("sslmode=require") // require: no plaintext fallback
	if err != nil {
		log.Error("setup-db config", "err", err)
		return 1
	}
	cfg.Host, cfg.Port, cfg.Database, cfg.User, cfg.Password, cfg.TLSConfig = host, 5432, db, user, password, tc
	cfg.ConnectTimeout = 10 * time.Second
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	conn, err := pgx.ConnectConfig(ctx, cfg)
	if err != nil {
		log.Error("setup-db connect", "err", err)
		return 1
	}
	defer conn.Close(ctx)
	if err := setupDB(ctx, conn); err != nil {
		log.Error("setup-db", "err", err)
		return 1
	}
	log.Info("setup-db done")
	return 0
}

// openPool builds the IAM-authenticated pool and blocks until Postgres answers
// (1 s backoff doubling to 30 s) or ctx is cancelled.
func openPool(ctx context.Context, log *slog.Logger, host string) (*pgxpool.Pool, error) {
	region := os.Getenv("AWS_REGION")
	awsCfg, err := config.LoadDefaultConfig(ctx, config.WithRegion(region))
	if err != nil {
		return nil, err
	}
	cfg, err := poolConfig(host, os.Getenv("POSTGRES_DB"), os.Getenv("POSTGRES_USER"),
		iamToken(awsCfg.Credentials, host, region, os.Getenv("POSTGRES_USER")))
	if err != nil {
		return nil, err
	}
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, err
	}
	for wait := time.Second; ; wait = min(wait*2, 30*time.Second) {
		err := pool.Ping(ctx)
		if err == nil {
			return pool, nil
		}
		log.Warn("postgres not ready", "err", err, "retry_in", wait.String())
		select {
		case <-ctx.Done():
			pool.Close()
			return nil, ctx.Err()
		case <-time.After(wait):
		}
	}
}

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if len(os.Args) > 1 && os.Args[1] == "setup-db" {
		os.Exit(runSetupDB(log))
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, syscall.SIGINT)
	defer stop()

	var pool *pgxpool.Pool
	if host := os.Getenv("POSTGRES_ENDPOINT"); host != "" {
		var err error
		if pool, err = openPool(ctx, log, host); err != nil {
			if ctx.Err() != nil {
				return // SIGTERM while waiting for Postgres
			}
			log.Error("postgres", "err", err)
			os.Exit(1)
		}
		defer pool.Close()
		files, err := fs.Sub(migrationFiles, "migrations")
		if err != nil {
			log.Error("migrations", "err", err)
			os.Exit(1)
		}
		applied, err := migrate(ctx, pool, files)
		if err != nil {
			log.Error("migrate", "err", err)
			os.Exit(1)
		}
		log.Info("migrated", "applied", applied)
	}

	srv := &http.Server{
		Addr:              ":8080",
		Handler:           logRequests(log, newHandler(pool, os.Getenv)),
		ReadHeaderTimeout: 5 * time.Second,
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdownCtx)
	}()
	log.Info("listening", "addr", srv.Addr)
	if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		log.Error("server", "err", err)
		os.Exit(1)
	}
	<-done // ListenAndServe returns as soon as Shutdown starts; wait for in-flight requests
}
