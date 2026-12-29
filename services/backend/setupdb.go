package main

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// setupDB runs as the RDS master user and is safe to repeat. It makes the IAM-login
// role `app` and gives it its own schema; it never grants `app` more than that.
func setupDB(ctx context.Context, conn *pgx.Conn) error {
	return pgx.BeginFunc(ctx, conn, func(tx pgx.Tx) error {
		for _, q := range []string{
			`DO $$ BEGIN
			   IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app') THEN CREATE ROLE app LOGIN; END IF;
			 END $$`,
			`GRANT rds_iam TO app`,
			`GRANT app TO CURRENT_USER`, // CREATE SCHEMA ... AUTHORIZATION needs membership
			`CREATE SCHEMA IF NOT EXISTS app AUTHORIZATION app`,
			`REVOKE CREATE ON SCHEMA public FROM PUBLIC`,
			`DO $$ BEGIN EXECUTE format('GRANT CONNECT ON DATABASE %I TO app', current_database()); END $$`,
		} {
			if _, err := tx.Exec(ctx, q); err != nil {
				return err
			}
		}
		return nil
	})
}
