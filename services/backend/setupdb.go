package main

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// setupDB runs as the RDS master user and is safe to repeat. It makes the IAM-login
// role `app` and gives it its own schema; it never grants `app` more than that.
// The master joins `app` only for CREATE SCHEMA and leaves again in the same
// transaction: RDS sends every direct or indirect `rds_iam` member to IAM login, so a
// lasting membership (app is in rds_iam) would lock the master out of its password.
func setupDB(ctx context.Context, conn *pgx.Conn) error {
	return pgx.BeginFunc(ctx, conn, func(tx pgx.Tx) error {
		for _, q := range []string{
			`DO $$ BEGIN
			   IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'app') THEN CREATE ROLE app LOGIN; END IF;
			 END $$`,
			`GRANT rds_iam TO app`,
			`GRANT app TO CURRENT_USER`, // CREATE SCHEMA ... AUTHORIZATION needs membership; revoked below
			`CREATE SCHEMA IF NOT EXISTS app AUTHORIZATION app`,
			`REVOKE app FROM CURRENT_USER`, // indirect rds_iam membership would force the master onto IAM login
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
