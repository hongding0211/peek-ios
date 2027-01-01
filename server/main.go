package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"time"

	_ "github.com/mattn/go-sqlite3"
)

const address = "127.0.0.1:8787"

func main() {
	if err := run(os.Args[1:]); err != nil {
		log.Fatal(err)
	}
}

func run(args []string) error {
	if err := os.MkdirAll("data", 0700); err != nil {
		return err
	}
	db, err := openDB("data/peek.sqlite")
	if err != nil {
		return err
	}
	defer db.Close()
	if len(args) > 0 {
		if len(args) != 2 || !regexp.MustCompile("^[A-Za-z0-9_-]{1,48}$").MatchString(args[1]) {
			return errors.New("usage: peek-server [add-user|revoke-user NAME]")
		}
		switch args[0] {
		case "add-user":
			key, err := addUser(db, args[1])
			if err != nil {
				return err
			}
			fmt.Println("Access key (shown once):", key)
			return nil
		case "revoke-user":
			res, err := db.Exec("update users set digest=null where name=? and digest is not null", args[1])
			if err != nil {
				return err
			}
			if rows, _ := res.RowsAffected(); rows == 0 {
				return errors.New("active user not found")
			}
			fmt.Println("Access revoked. Saved cards retained.")
			return nil
		default:
			return errors.New("unknown command")
		}
	}
	if _, err = exec.LookPath("codex"); err != nil {
		return errors.New("install Codex CLI and run codex login first")
	}
	srv := &http.Server{
		Addr: address, Handler: routes(db, analyze),
		ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 12 * time.Second,
		WriteTimeout: 85 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16 << 10,
	}
	log.Printf("Peek listening on http://%s", address)
	return srv.ListenAndServe()
}

func openDB(path string) (*sql.DB, error) {
	db, err := sql.Open("sqlite3", path+"?_foreign_keys=on&_busy_timeout=5000")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`create table if not exists users(
    id integer primary key, name text unique not null, digest blob unique
 );
 create table if not exists scans(
    id integer primary key, user_id integer not null references users(id),
    scan_id text not null, scanned_at integer not null,
    card blob not null, thumbnail blob not null, photo blob not null,
    unique(user_id,scan_id)
 );
 create index if not exists scans_by_user on scans(user_id,id desc);`)
	if err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

// Reissuing a revoked name restores its existing history. Active keys are never replaced.
func addUser(db *sql.DB, name string) (string, error) {
	key := rand.Text()
	digest := sha256.Sum256([]byte(key))
	r, err := db.Exec(`insert into users(name,digest) values (?,?)
 on conflict(name) do update set digest=excluded.digest where users.digest is null`, name, digest[:])
	if err != nil {
		return "", err
	}
	if rows, _ := r.RowsAffected(); rows != 1 {
		return "", errors.New("user already has an active key")
	}
	return key, nil
}

func authenticate(ctx context.Context, db *sql.DB, key string) (int64, error) {
	digest := sha256.Sum256([]byte(key))
	var id int64
	err := db.QueryRowContext(ctx, "select id from users where digest=?", digest[:]).Scan(&id)
	return id, err
}
