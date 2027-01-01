package main

import (
	"bytes"
	"context"
	"encoding/json"
	"image"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

func fixture(t *testing.T, identify analyzer) (http.Handler, string, string) {
	t.Helper()
	db, err := openDB(filepath.Join(t.TempDir(), "test.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })
	one, err := addUser(db, "one")
	if err != nil {
		t.Fatal(err)
	}
	two, err := addUser(db, "two")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := addUser(db, "one"); err == nil {
		t.Fatal("replaced an active key")
	}
	return routes(db, identify), one, two
}

func call(h http.Handler, token, path, lang, id string, body []byte) *httptest.ResponseRecorder {
	method := http.MethodGet
	if body != nil {
		method = http.MethodPost
	}
	req := httptest.NewRequest(method, "/api/"+path, bytes.NewReader(body))
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	req.Header.Set("Content-Type", "image/jpeg")
	req.Header.Set("Accept-Language", lang)
	req.Header.Set("X-Scan-ID", id)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w
}

func demoCard() result {
	return result{&card{
		stats: stats{Year: 1993, Generation: "964", Drive: "RWD", Power: 250, Sprint: 5.7, Value: 115000, Stars: 4},
		Labels: map[string]labels{
			"en":      {"Porsche", "911 Carrera 2", "Coupe", "3.6L H6"},
			"zh-Hans": {"保时捷", "911 卡雷拉 2", "双门轿跑", "3.6L H6"},
			"zh-Hant": {"保時捷", "911 卡雷拉 2", "雙門轎跑", "3.6L H6"},
		},
	}}
}

func TestAPI(t *testing.T) {
	var jpegData bytes.Buffer
	if err := jpeg.Encode(&jpegData, image.NewGray(image.Rect(0, 0, 384, 192)), nil); err != nil {
		t.Fatal(err)
	}
	jpegData.WriteString("discard this")
	count := 0
	h, one, two := fixture(t, func(ctx context.Context, data []byte) (result, error) {
		count++
		if bytes.Contains(data, []byte("discard this")) {
			t.Fatal("JPEG was not re-encoded")
		}
		return demoCard(), nil
	})
	for _, tc := range []struct {
		user, path string
		status     int
	}{
		{"", "history", 401}, {strings.Repeat("x", 28), "session", 403}, {one, "session", 200}, {one, "history?before=no", 400},
	} {
		got := call(h, tc.user, tc.path, "en", "", nil)
		if got.Code != tc.status {
			t.Fatalf("%s returned %d", tc.path, got.Code)
		}
	}
	if call(h, one, "scan", "en", "scan1", []byte("bad image")).Code != 400 {
		t.Fatal("invalid image accepted")
	}
	for _, item := range []struct{ lang, want string }{{"zh-Hant", "保時捷"}, {"zh-Hans", "保时捷"}, {"en", "Porsche"}} {
		got := call(h, one, "scan", item.lang, "scan1", jpegData.Bytes())
		if got.Code != 200 || !strings.Contains(got.Body.String(), item.want) || strings.Contains(got.Body.String(), "labels") {
			t.Fatalf("scan: %s", got.Body)
		}
	}
	if count != 1 {
		t.Fatalf("retry analyzed %d times", count)
	}
	for i := 2; i <= pageSize+1; i++ {
		if got := call(h, one, "scan", "en", "scan"+strconv.Itoa(i), jpegData.Bytes()); got.Code != 200 {
			t.Fatal(got.Code)
		}
	}
	fetch := func(user, path string) page {
		res := call(h, user, path, "en", "", nil)
		var p page
		if res.Code != 200 || json.Unmarshal(res.Body.Bytes(), &p) != nil || p.Items == nil {
			t.Fatal("bad page")
		}
		return p
	}
	p := fetch(one, "history")
	if len(p.Items) != pageSize || p.Next == 0 || p.Items[0].Car.Make != "Porsche" || p.Items[0].ScannedAt == 0 {
		t.Fatal("first page")
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(p.Items[0].Thumbnail))
	if err != nil || cfg.Width != 216 {
		t.Fatal("bad thumbnail")
	}
	tail := fetch(one, "history?before="+strconv.FormatInt(p.Next, 10))
	if len(tail.Items) != 1 || tail.Next != 0 || tail.Items[0].ID >= p.Next {
		t.Fatal("second page")
	}
	if len(fetch(two, "history?user_id=1").Items) != 0 {
		t.Fatal("other user's history visible")
	}
	path := "history/" + strconv.FormatInt(p.Items[0].ID, 10) + "/photo"
	if call(h, two, path, "en", "", nil).Code != 404 {
		t.Fatal("other user's image visible")
	}
	photo := call(h, one, path, "en", "", nil)
	if photo.Code != 200 || photo.Header().Get("Content-Type") != "image/jpeg" {
		t.Fatal("missing preview")
	}
	if got := call(h, two, "scan", "en", "scan1", jpegData.Bytes()); got.Code != 200 || count != pageSize+2 {
		t.Fatal("shared retry ID across users")
	}
}

func TestSchemaAndCard(t *testing.T) {
	if !json.Valid([]byte(schema)) {
		t.Fatal("invalid output schema")
	}
	stored, err := json.Marshal(demoCard())
	if err != nil {
		t.Fatal(err)
	}
	data := bytes.Replace(stored, []byte(`"stars":4`), []byte(`"rarity":"special","build":"stock"`), 1)
	if c, err := parseResult(data); err != nil || c.Car.Power != 250 || c.Car.Stars != 4 {
		t.Fatalf("invalid fixture: %v", err)
	}
	if c, err := parseResult([]byte(`{"car":null}`)); err != nil || c.Car != nil {
		t.Fatal("no-vehicle response")
	}
	for _, bad := range []string{`{}`, `{"car":{}}`, string(stored), strings.Replace(string(data), "Porsche", "unknown", 1), strings.Replace(string(data), "250", "0", 1)} {
		if _, err := parseResult([]byte(bad)); err == nil {
			t.Error("accepted invalid card")
		}
	}
}

// Opt in explicitly. This sends the bundled demo image to your Codex account.
func TestCodexDemo(t *testing.T) {
	if os.Getenv("PEEK_LIVE_TEST") != "1" {
		t.Skip("set PEEK_LIVE_TEST=1 to use Codex")
	}
	data, err := os.ReadFile("../Peek/OceanDrive.jpg")
	if err != nil {
		t.Fatal(err)
	}
	h, key, _ := fixture(t, func(ctx context.Context, photo []byte) (result, error) {
		res, err := analyze(ctx, photo)
		if err != nil {
			t.Logf("Codex: %v", err)
		}
		return res, err
	})
	r := call(h, key, "scan", "en", "demo", data)
	if r.Code != 200 || strings.Contains(r.Body.String(), `"car":null`) {
		t.Fatalf("scan failed: %d %s", r.Code, r.Body)
	}
	t.Log(r.Body.String())
	for _, lang := range []string{"zh-Hans", "zh-Hant", "en"} {
		var p page
		res := call(h, key, "history", lang, "", nil)
		if json.Unmarshal(res.Body.Bytes(), &p) != nil || len(p.Items) != 1 || p.Items[0].Car.Model == "" {
			t.Fatal("missing history")
		}
		t.Log(lang, p.Items[0].Car.Make, p.Items[0].Car.Model)
	}
}

func TestPeekStars(t *testing.T) {
	for rarity, want := range map[string][3]int{
		"fleet": {1, 2, 3}, "everyday": {2, 3, 4}, "distinctive": {3, 4, 4},
		"special": {4, 4, 4}, "rare": {5, 5, 5}, "legend": {6, 6, 6},
		"unknown": {0, 0, 0},
	} {
		for i, build := range []string{"stock", "custom", "showcase"} {
			if got := peekStars(rarity, build); got != want[i] {
				t.Errorf("%s/%s = %d, want %d", rarity, build, got, want[i])
			}
		}
		if peekStars(rarity, "") != 0 {
			t.Errorf("accepted missing build for %s", rarity)
		}
	}
}
