package main

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	_ "embed"
	"errors"
	"fmt"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/feature/rds/auth"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Downloaded from https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
//
//go:embed certs/rds-global-bundle.pem
var rdsCABundle []byte

const connectTimeout = 10 * time.Second

type tokenFunc func(ctx context.Context) (string, error)

func tlsConfig(host string) (*tls.Config, error) {
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(rdsCABundle) {
		return nil, errors.New("no certificates in the embedded RDS CA bundle")
	}
	return &tls.Config{RootCAs: roots, ServerName: host, MinVersion: tls.VersionTLS12}, nil
}

// poolConfig logs in with a fresh token on every new connection. pgxpool's default
// lifetimes (1 h) mean connections are reopened, with new tokens, at least hourly.
// MinConns 1 keeps one warm: the first IAM login after RDS idle took 2-7 s, over the 2 s request deadline.
func poolConfig(host, db, user string, token tokenFunc) (*pgxpool.Config, error) {
	tc, err := tlsConfig(host)
	if err != nil {
		return nil, err
	}
	cfg, err := pgxpool.ParseConfig("sslmode=require") // require: no plaintext fallback
	if err != nil {
		return nil, err
	}
	cfg.MinConns = 1
	cc := cfg.ConnConfig
	cc.Host, cc.Port, cc.Database, cc.User, cc.TLSConfig = host, 5432, db, user, tc
	cc.ConnectTimeout = connectTimeout
	cfg.BeforeConnect = func(ctx context.Context, cc *pgx.ConnConfig) error {
		pw, err := token(ctx)
		if err != nil {
			return fmt.Errorf("iam token: %w", err)
		}
		cc.Password = pw
		return nil
	}
	return cfg, nil
}

// setupConfig is the one-shot master-password login used by setup-db.
func setupConfig(host, db, user, password string) (*pgx.ConnConfig, error) {
	tc, err := tlsConfig(host)
	if err != nil {
		return nil, err
	}
	cfg, err := pgx.ParseConfig("sslmode=require") // require: no plaintext fallback
	if err != nil {
		return nil, err
	}
	cfg.Host, cfg.Port, cfg.Database, cfg.User, cfg.Password, cfg.TLSConfig = host, 5432, db, user, password, tc
	cfg.ConnectTimeout = connectTimeout
	return cfg, nil
}

func iamToken(creds aws.CredentialsProvider, host, region, user string) tokenFunc {
	return func(ctx context.Context) (string, error) {
		return auth.BuildAuthToken(ctx, host+":5432", region, user, creds)
	}
}
