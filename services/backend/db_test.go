package main

import (
	"context"
	"fmt"
	"io/fs"
	"os"
	"sync"
	"testing"
	"testing/fstest"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// testDB mirrors RDS: rds_iam role, a CREATEROLE (non-superuser) master that holds it
// WITH ADMIN OPTION, and a fresh database owned by that master per test.
func testDB(t *testing.T) (superURL, dbName string) {
	t.Helper()
	superURL = os.Getenv("TEST_DATABASE_URL")
	if superURL == "" {
		if os.Getenv("CI") != "" {
			t.Fatal("TEST_DATABASE_URL unset in CI")
		}
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	su, err := pgx.Connect(ctx, superURL)
	if err != nil {
		t.Fatal(err)
	}
	defer su.Close(ctx)
	dbName = fmt.Sprintf("t_%d_%d", os.Getpid(), nextID())
	for _, q := range []string{
		`DO $$ BEGIN
		   IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'rds_iam') THEN CREATE ROLE rds_iam NOLOGIN; END IF;
		   IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'tester_master') THEN CREATE ROLE tester_master LOGIN CREATEROLE; END IF;
		 END $$`,
		`GRANT rds_iam TO tester_master WITH ADMIN OPTION`,
		`CREATE DATABASE ` + dbName + ` OWNER tester_master`,
	} {
		if _, err := su.Exec(ctx, q); err != nil {
			t.Fatal(err)
		}
	}
	t.Cleanup(func() {
		c, err := pgx.Connect(ctx, superURL)
		if err != nil {
			t.Error(err)
			return
		}
		defer c.Close(ctx)
		// app is cluster-wide; drop it so every test starts from "role missing".
		for _, q := range []string{`DROP DATABASE IF EXISTS ` + dbName + ` WITH (FORCE)`, `DROP ROLE IF EXISTS app`} {
			if _, err := c.Exec(ctx, q); err != nil {
				t.Error(err)
			}
		}
	})
	return superURL, dbName
}

var (
	idMu sync.Mutex
	id   int
)

func nextID() int { idMu.Lock(); defer idMu.Unlock(); id++; return id }

func asUser(t *testing.T, superURL, user, dbName string) *pgx.ConnConfig {
	t.Helper()
	cfg, err := pgx.ParseConfig(superURL)
	if err != nil {
		t.Fatal(err)
	}
	cfg.User, cfg.Database = user, dbName
	return cfg
}

// appPool is a pool logged in as app (trust auth, no password).
func appPool(t *testing.T, superURL, dbName string) *pgxpool.Pool {
	t.Helper()
	cfg, err := pgxpool.ParseConfig(superURL)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.User, cfg.ConnConfig.Database = "app", dbName
	pool, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func runSetup(t *testing.T, superURL, dbName string) error {
	t.Helper()
	ctx := context.Background()
	c, err := pgx.ConnectConfig(ctx, asUser(t, superURL, "tester_master", dbName))
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close(ctx)
	return setupDB(ctx, c)
}

func queryBool(t *testing.T, superURL, dbName, q string) bool {
	t.Helper()
	ctx := context.Background()
	c, err := pgx.ConnectConfig(ctx, asUser(t, superURL, "postgres", dbName))
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close(ctx)
	var b bool
	if err := c.QueryRow(ctx, q).Scan(&b); err != nil {
		t.Fatal(err)
	}
	return b
}

func TestSetupDBIdempotent(t *testing.T) {
	su, db := testDB(t)
	for i := 0; i < 2; i++ {
		if err := runSetup(t, su, db); err != nil {
			t.Fatalf("run %d: %v", i+1, err)
		}
	}
	for name, q := range map[string]string{
		"app owns schema app":   `SELECT schema_owner = 'app' FROM information_schema.schemata WHERE schema_name = 'app'`,
		"public CREATE revoked": `SELECT NOT has_schema_privilege('app','public','CREATE')`,
		"app not createrole":    `SELECT NOT rolcreaterole AND NOT rolsuper FROM pg_roles WHERE rolname = 'app'`,
		"app is rds_iam member": `SELECT pg_has_role('app','rds_iam','member')`,
		// queryBool logs in as postgres, so name the master. Not pg_has_role (true for superusers). Plain PG 16+
		// also keeps CREATEROLE's implicit admin-only row (inherit/set false); RDS showed none, so ignore it.
		"master not a member of app": `SELECT NOT EXISTS (SELECT FROM pg_auth_members WHERE roleid = 'app'::regrole AND member = 'tester_master'::regrole AND (inherit_option OR set_option))`,
	} {
		if !queryBool(t, su, db, q) {
			t.Errorf("%s: false", name)
		}
	}
}

func TestMigrateOnce(t *testing.T) {
	su, db := testDB(t)
	if err := runSetup(t, su, db); err != nil {
		t.Fatal(err)
	}
	pool := appPool(t, su, db)
	ctx := context.Background()
	for i, want := range []int{1, 0} {
		n, err := migrate(ctx, pool, migrationFilesFS(t))
		if err != nil || n != want {
			t.Fatalf("call %d: applied=%d err=%v, want %d", i+1, n, err, want)
		}
	}
	if !queryBool(t, su, db, `SELECT tableowner = 'app' FROM pg_tables WHERE schemaname = 'app' AND tablename = 'items'`) {
		t.Error("app.items missing or not owned by app")
	}
}

func TestMigrateConcurrent(t *testing.T) {
	su, db := testDB(t)
	if err := runSetup(t, su, db); err != nil {
		t.Fatal(err)
	}
	files := migrationFilesFS(t)
	counts, errs := make([]int, 2), make([]error, 2)
	var wg sync.WaitGroup
	for i := range counts {
		pool := appPool(t, su, db)
		wg.Add(1)
		go func() {
			defer wg.Done()
			counts[i], errs[i] = migrate(context.Background(), pool, files)
		}()
	}
	wg.Wait()
	if errs[0] != nil || errs[1] != nil {
		t.Fatal(errs)
	}
	var rows int
	if err := appPool(t, su, db).QueryRow(context.Background(), `SELECT count(*) FROM app.schema_migrations`).Scan(&rows); err != nil {
		t.Fatal(err)
	}
	entries, _ := migrationFiles.ReadDir("migrations")
	if rows != len(entries) || counts[0]+counts[1] != len(entries) {
		t.Fatalf("rows=%d applied=%v, want %d", rows, counts, len(entries))
	}
}

func TestMigrateBroken(t *testing.T) {
	su, db := testDB(t)
	if err := runSetup(t, su, db); err != nil {
		t.Fatal(err)
	}
	pool := appPool(t, su, db)
	_, err := migrate(context.Background(), pool, fstest.MapFS{
		"001_ok.sql":  {Data: []byte(`CREATE TABLE app.ok (id int);`)},
		"002_bad.sql": {Data: []byte(`CREATE TABLE app.half (id int); SELEC 1;`)},
	})
	if err == nil {
		t.Fatal("want error")
	}
	var versions []int
	rows, err := pool.Query(context.Background(), `SELECT version FROM app.schema_migrations ORDER BY version`)
	if err != nil {
		t.Fatal(err)
	}
	if versions, err = pgx.CollectRows(rows, pgx.RowTo[int]); err != nil {
		t.Fatal(err)
	}
	if len(versions) != 1 || versions[0] != 1 {
		t.Errorf("versions = %v, want [1]", versions)
	}
	if queryBool(t, su, db, `SELECT to_regclass('app.half') IS NOT NULL`) {
		t.Error("002 was not rolled back")
	}
}

func TestMigrateBadFilename(t *testing.T) {
	su, db := testDB(t)
	if err := runSetup(t, su, db); err != nil {
		t.Fatal(err)
	}
	pool := appPool(t, su, db)
	_, err := migrate(context.Background(), pool, fstest.MapFS{
		"001_ok.sql": {Data: []byte(`CREATE TABLE app.ok (id int);`)},
		"oops.sql":   {Data: []byte(`SELECT 1;`)},
	})
	if err == nil {
		t.Fatal("want error")
	}
	if queryBool(t, su, db, `SELECT to_regclass('app.ok') IS NOT NULL`) {
		t.Error("something was applied")
	}
}

func migrationFilesFS(t *testing.T) fs.FS {
	t.Helper()
	sub, err := fs.Sub(migrationFiles, "migrations")
	if err != nil {
		t.Fatal(err)
	}
	return sub
}
