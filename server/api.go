package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const pageSize = 20

type analyzer func(context.Context, []byte) (result, error)
type api struct {
	db       *sql.DB
	identify analyzer
	slot     chan struct{}
}

func routes(db *sql.DB, identify analyzer) http.Handler {
	a := &api{db: db, identify: identify, slot: make(chan struct{}, 1)}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/session", a.authorize(func(w http.ResponseWriter, r *http.Request, user int64) {
		respond(w, map[string]bool{"ok": true})
	}))
	mux.HandleFunc("POST /api/scan", a.authorize(a.scan))
	mux.HandleFunc("GET /api/history", a.authorize(a.history))
	mux.HandleFunc("GET /api/history/{id}/photo", a.authorize(a.photo))
	return mux
}

func respond(w http.ResponseWriter, value any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(value)
}

func (a *api) authorize(next func(http.ResponseWriter, *http.Request, int64)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok || len(token) < 16 || len(token) > 256 {
			http.Error(w, "access key required", 401)
			return
		}
		id, err := authenticate(r.Context(), a.db, token)
		if errors.Is(err, sql.ErrNoRows) {
			http.Error(w, "invalid access key", 403)
			return
		}
		if err != nil {
			http.Error(w, "storage unavailable", 503)
			return
		}
		next(w, r, id)
	}
}

var validScanID = regexp.MustCompile("^[A-Za-z0-9_-]{1,64}$")

func (a *api) scan(w http.ResponseWriter, r *http.Request, user int64) {
	key := r.Header.Get("X-Scan-ID")
	if !validScanID.MatchString(key) {
		http.Error(w, "invalid scan ID", 400)
		return
	}
	if kind, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type")); kind != "image/jpeg" {
		http.Error(w, "JPEG required", 415)
		return
	}
	select {
	case a.slot <- struct{}{}:
		defer func() { <-a.slot }()
	default:
		w.Header().Set("Retry-After", "2")
		http.Error(w, "scanner busy", 429)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 68*time.Second)
	defer cancel()
	locale := languageFor(r.Header.Get("Accept-Language"))
	send := func(c card) { respond(w, map[string]localizedCard{"car": c.localized(locale)}) }
	// A retry after a dropped response must not run inference a second time.
	var stored []byte
	err := a.db.QueryRowContext(ctx, "select card from scans where user_id=? and scan_id=?", user, key).Scan(&stored)
	if err == nil {
		var c card
		if json.Unmarshal(stored, &c) != nil {
			http.Error(w, "invalid stored card", 500)
			return
		}
		send(c)
		return
	}
	if !errors.Is(err, sql.ErrNoRows) {
		http.Error(w, "storage unavailable", 503)
		return
	}
	raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 3<<20))
	if err != nil {
		http.Error(w, "upload failed", 413)
		return
	}
	photo, err := cleanPhoto(raw)
	if err != nil {
		http.Error(w, "invalid JPEG", 400)
		return
	}
	found, err := a.identify(ctx, photo)
	if err != nil {
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			http.Error(w, "scanner timed out", 504)
			return
		}
		http.Error(w, "analysis unavailable", 502)
		return
	}
	if found.Car == nil {
		respond(w, found)
		return
	}
	small, preview, err := pictures(photo)
	if err != nil {
		http.Error(w, "preview unavailable", 500)
		return
	}
	encoded, err := json.Marshal(found.Car)
	if err != nil {
		http.Error(w, "invalid card", 500)
		return
	}
	_, err = a.db.ExecContext(ctx, `insert into scans
 (user_id,scan_id,scanned_at,card,thumbnail,photo) values (?,?,?,?,?,?)`,
		user, key, time.Now().UnixMilli(), encoded, small, preview)
	if err != nil {
		http.Error(w, "storage unavailable", 503)
		return
	}
	send(*found.Car)
}

type record struct {
	ID        int64         `json:"id"`
	ScannedAt int64         `json:"scannedAt"`
	Car       localizedCard `json:"car"`
	Thumbnail []byte        `json:"thumbnail"`
}
type page struct {
	Items []record `json:"items"`
	Next  int64    `json:"next,omitempty"`
}

func (a *api) history(w http.ResponseWriter, r *http.Request, user int64) {
	var before int64
	if cursor := r.URL.Query().Get("before"); cursor != "" {
		id, err := strconv.ParseInt(cursor, 10, 64)
		if err != nil || id < 1 {
			http.Error(w, "invalid cursor", 400)
			return
		}
		before = id
	}
	rows, err := a.db.QueryContext(r.Context(), `select id,scanned_at,card,thumbnail from scans
 where user_id=? and (?=0 or id<?) order by id desc limit ?`, user, before, before, pageSize+1)
	if err != nil {
		http.Error(w, "storage unavailable", 503)
		return
	}
	defer rows.Close()
	locale := languageFor(r.Header.Get("Accept-Language"))
	p := page{Items: []record{}}
	for rows.Next() {
		if len(p.Items) == pageSize {
			p.Next = p.Items[pageSize-1].ID
			break
		}
		var item record
		var encoded []byte
		var c card
		if err := rows.Scan(&item.ID, &item.ScannedAt, &encoded, &item.Thumbnail); err != nil || json.Unmarshal(encoded, &c) != nil {
			http.Error(w, "invalid stored card", 500)
			return
		}
		item.Car = c.localized(locale)
		p.Items = append(p.Items, item)
	}
	if rows.Err() != nil {
		http.Error(w, "storage unavailable", 503)
		return
	}
	respond(w, p)
}

func (a *api) photo(w http.ResponseWriter, r *http.Request, user int64) {
	id, err := strconv.ParseInt(r.PathValue("id"), 10, 64)
	if err != nil || id < 1 {
		http.NotFound(w, r)
		return
	}
	var data []byte
	err = a.db.QueryRowContext(r.Context(), "select photo from scans where user_id=? and id=?", user, id).Scan(&data)
	if errors.Is(err, sql.ErrNoRows) {
		http.NotFound(w, r)
		return
	}
	if err != nil {
		http.Error(w, "storage unavailable", 503)
		return
	}
	w.Header().Set("Content-Type", "image/jpeg")
	_, _ = w.Write(data)
}
