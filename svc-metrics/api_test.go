package main

import (
	"archive/tar"
	"compress/gzip"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func testAPI(t *testing.T) (*api, string) {
	t.Helper()
	root := t.TempDir()
	for _, n := range []string{"latest.0", "hourly.0", "daily.1"} {
		d := filepath.Join(root, "snaps", n)
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(d, "save.dat"), []byte("data-"+n), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	_ = os.MkdirAll(filepath.Join(root, "snaps", "junk"), 0o755)
	cfgFile := filepath.Join(root, "server.cfg")
	_ = os.WriteFile(cfgFile, []byte("cfg"), 0o644)
	y := filepath.Join(root, "bip-ops.yaml")
	_ = os.WriteFile(y, []byte("backupdir: /game/x\nconfigs:\n  src: "+cfgFile+"\n"), 0o644)
	cfg := &apiConfig{Game: "test", SnapshotRoot: filepath.Join(root, "snaps"), BackupDir: "/game/x", YAMLPath: y}
	return newAPI(cfg), root
}

func do(h http.Handler, method, path, auth string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, nil)
	if auth != "" {
		req.Header.Set("Authorization", auth)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func TestListBackups(t *testing.T) {
	a, _ := testAPI(t)
	rec := do(a.handler(), "GET", "/api/backups", "")
	if rec.Code != 200 {
		t.Fatalf("code %d", rec.Code)
	}
	var out struct{ Backups []Snapshot }
	if err := json.Unmarshal(rec.Body.Bytes(), &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Backups) != 3 {
		t.Fatalf("want 3 snapshots, got %d", len(out.Backups))
	}
	for _, b := range out.Backups {
		if b.Size == 0 || b.Type == "" {
			t.Errorf("bad snapshot %+v", b)
		}
	}
}

func TestAuth(t *testing.T) {
	a, _ := testAPI(t)
	a.cfg.Token = "s3cret"
	h := a.handler()
	if c := do(h, "GET", "/api/backups", "").Code; c != 401 {
		t.Errorf("no token: %d", c)
	}
	if c := do(h, "GET", "/api/backups", "Bearer s3cret").Code; c != 200 {
		t.Errorf("token: %d", c)
	}
	if c := do(h, "GET", "/metrics", "").Code; c != 200 {
		t.Errorf("metrics open: %d", c)
	}
}

func TestStatus(t *testing.T) {
	a, _ := testAPI(t)
	setAPIPhase("ready")
	rec := do(a.handler(), "GET", "/api/status", "")
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), `"phase":"ready"`) {
		t.Fatalf("%d %s", rec.Code, rec.Body.String())
	}
}

func TestRestoreValidation(t *testing.T) {
	a, _ := testAPI(t)
	h := a.handler()
	if c := do(h, "POST", "/api/backups/..%2Fetc/restore", "").Code; c != 400 && c != 404 {
		t.Errorf("traversal: %d", c)
	}
	if c := do(h, "POST", "/api/backups/junk/restore", "").Code; c != 400 {
		t.Errorf("junk: %d", c)
	}
	if c := do(h, "POST", "/api/backups/weekly.9/restore", "").Code; c != 404 {
		t.Errorf("missing: %d", c)
	}
}

func waitJob(t *testing.T, a *api, id string) Job {
	t.Helper()
	for i := 0; i < 100; i++ {
		j, _ := a.jobs.get(id)
		if j.Status != "running" {
			return j
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("job did not finish")
	return Job{}
}

func TestRestoreJobAndBusy(t *testing.T) {
	a, _ := testAPI(t)
	a.cfg.RestoreCmd = []string{"sh", "-c", "sleep 0.3; echo restoring $0"}
	h := a.handler()
	rec := do(h, "POST", "/api/backups/hourly.0/restore", "")
	if rec.Code != 202 {
		t.Fatalf("code %d %s", rec.Code, rec.Body.String())
	}
	var j Job
	_ = json.Unmarshal(rec.Body.Bytes(), &j)
	if c := do(h, "POST", "/api/backups", "").Code; c != 409 {
		t.Errorf("concurrent job should conflict, got %d", c)
	}
	done := waitJob(t, a, j.ID)
	if done.Status != "succeeded" || !strings.Contains(done.Output, "hourly.0") {
		t.Errorf("%+v", done)
	}
	rec = do(h, "GET", "/api/jobs/"+j.ID, "")
	if rec.Code != 200 {
		t.Errorf("get job %d", rec.Code)
	}
	if c := do(h, "GET", "/api/jobs/999", "").Code; c != 404 {
		t.Errorf("unknown job %d", c)
	}
}

func TestBackupNowFailure(t *testing.T) {
	a, _ := testAPI(t)
	a.cfg.BackupCmd = []string{"sh", "-c", "echo boom; exit 3"}
	rec := do(a.handler(), "POST", "/api/backups", "")
	var j Job
	_ = json.Unmarshal(rec.Body.Bytes(), &j)
	done := waitJob(t, a, j.ID)
	if done.Status != "failed" || !strings.Contains(done.Output, "boom") {
		t.Errorf("%+v", done)
	}
}

func TestExport(t *testing.T) {
	a, _ := testAPI(t)
	rec := do(a.handler(), "GET", "/api/backups/daily.1/export", "")
	if rec.Code != 200 {
		t.Fatalf("code %d", rec.Code)
	}
	gz, err := gzip.NewReader(rec.Body)
	if err != nil {
		t.Fatal(err)
	}
	tr := tar.NewReader(gz)
	got := map[string]string{}
	for {
		h, err := tr.Next()
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
		b, _ := io.ReadAll(tr)
		got[h.Name] = string(b)
	}
	if got["backup/save.dat"] != "data-daily.1" {
		t.Errorf("backup content: %v", got)
	}
	if got["configs/server.cfg"] != "cfg" {
		t.Errorf("config content: %v", got)
	}
	if c := do(a.handler(), "GET", "/api/backups/bad/export", "").Code; c != 400 {
		t.Errorf("bad name %d", c)
	}
}
