package main

import (
	"context"
	"embed"
	"fmt"
	"io/fs"
	"regexp"
	"slices"
	"strconv"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed migrations/*.sql
var migrationFiles embed.FS

// Arbitrary fixed key so replicas starting together migrate one at a time.
const migrateLockKey int64 = 7_405_120_404

var migrationName = regexp.MustCompile(`^(\d+)_.+\.sql$`)

// migrate applies unapplied NNN_<name>.sql files from the root of files, each in its
// own transaction with its version row. Returns how many it applied.
func migrate(ctx context.Context, pool *pgxpool.Pool, files fs.FS) (applied int, err error) {
	entries, err := fs.ReadDir(files, ".")
	if err != nil {
		return 0, err
	}
	byVersion := map[int]string{}
	for _, e := range entries {
		m := migrationName.FindStringSubmatch(e.Name())
		if m == nil {
			return 0, fmt.Errorf("migration %q: want NNN_<name>.sql", e.Name())
		}
		v, _ := strconv.Atoi(m[1])
		if prev, dup := byVersion[v]; dup {
			return 0, fmt.Errorf("migrations %q and %q share version %d", prev, e.Name(), v)
		}
		byVersion[v] = e.Name()
	}
	versions := make([]int, 0, len(byVersion))
	for v := range byVersion {
		versions = append(versions, v)
	}
	slices.Sort(versions)

	conn, err := pool.Acquire(ctx)
	if err != nil {
		return 0, err
	}
	defer conn.Release()
	if _, err := conn.Exec(ctx, `SELECT pg_advisory_lock($1)`, migrateLockKey); err != nil {
		return 0, err
	}
	defer conn.Exec(context.WithoutCancel(ctx), `SELECT pg_advisory_unlock($1)`, migrateLockKey)

	if _, err := conn.Exec(ctx, `CREATE TABLE IF NOT EXISTS app.schema_migrations (version int PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())`); err != nil {
		return 0, err
	}
	for _, v := range versions {
		var done bool
		if err := conn.QueryRow(ctx, `SELECT EXISTS (SELECT FROM app.schema_migrations WHERE version = $1)`, v).Scan(&done); err != nil {
			return applied, err
		}
		if done {
			continue
		}
		sql, err := fs.ReadFile(files, byVersion[v])
		if err != nil {
			return applied, err
		}
		err = pgx.BeginFunc(ctx, conn, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, string(sql)); err != nil {
				return err
			}
			_, err := tx.Exec(ctx, `INSERT INTO app.schema_migrations (version) VALUES ($1)`, v)
			return err
		})
		if err != nil {
			return applied, fmt.Errorf("migration %s: %w", byVersion[v], err)
		}
		applied++
	}
	return applied, nil
}
