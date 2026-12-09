package main

import (
	"archive/tar"
	"compress/gzip"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	"gopkg.in/yaml.v3"
)

var snapshotNameRe = regexp.MustCompile(`^(latest|hourly|daily|weekly)\.[0-9]+$`)

func validSnapshotName(n string) bool { return snapshotNameRe.MatchString(n) }

func snapshotExists(root, name string) bool {
	fi, err := os.Stat(filepath.Join(root, name))
	return err == nil && fi.IsDir()
}

// Snapshot describes one rsnapshot directory.
type Snapshot struct {
	Name string    `json:"name"`
	Type string    `json:"type"`
	Time time.Time `json:"time"`
	Size int64     `json:"size"`
}

// listSnapshots returns the snapshots under root, newest first.
func listSnapshots(root string) ([]Snapshot, error) {
	entries, err := os.ReadDir(root)
	if err != nil {
		if os.IsNotExist(err) {
			return []Snapshot{}, nil
		}
		return nil, err
	}
	out := []Snapshot{}
	for _, e := range entries {
		if !e.IsDir() || !validSnapshotName(e.Name()) {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		out = append(out, Snapshot{
			Name: e.Name(),
			Type: strings.SplitN(e.Name(), ".", 2)[0],
			Time: info.ModTime().UTC(),
			Size: dirSize(filepath.Join(root, e.Name())),
		})
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].Time.Equal(out[j].Time) {
			return out[i].Time.After(out[j].Time)
		}
		return snapSeq(out[i].Name) < snapSeq(out[j].Name)
	})
	return out, nil
}

func snapSeq(name string) int {
	n, _ := strconv.Atoi(name[strings.Index(name, ".")+1:])
	return n
}

func dirSize(dir string) int64 {
	var total int64
	_ = filepath.WalkDir(dir, func(_ string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if info, err := d.Info(); err == nil && info.Mode().IsRegular() {
			total += info.Size()
		}
		return nil
	})
	return total
}

// generatedConfigs returns the rendered config destinations from .bip-ops.yaml.
func generatedConfigs(yamlPath string) []string {
	data, err := os.ReadFile(yamlPath)
	if err != nil {
		return nil
	}
	var top struct {
		Configs map[string]string `yaml:"configs"`
	}
	if yaml.Unmarshal(data, &top) != nil {
		return nil
	}
	var out []string
	for _, dst := range top.Configs {
		out = append(out, dst)
	}
	sort.Strings(out)
	return out
}

// handleExport streams a tar.gz of the snapshot (under backup/) plus the
// generated configs (under configs/).
func (a *api) handleExport(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !validSnapshotName(name) {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid snapshot name"})
		return
	}
	if !snapshotExists(a.cfg.SnapshotRoot, name) {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "snapshot not found"})
		return
	}
	w.Header().Set("Content-Type", "application/gzip")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s-%s.tar.gz"`, a.cfg.Game, name))
	gz := gzip.NewWriter(w)
	tw := tar.NewWriter(gz)
	_ = addTree(tw, filepath.Join(a.cfg.SnapshotRoot, name), "backup")
	for _, c := range generatedConfigs(a.cfg.YAMLPath) {
		_ = addFile(tw, c, "configs/"+filepath.Base(c))
	}
	_ = tw.Close()
	_ = gz.Close()
}

func addTree(tw *tar.Writer, root, prefix string) error {
	return filepath.WalkDir(root, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		rel, _ := filepath.Rel(root, p)
		name := prefix
		if rel != "." {
			name = prefix + "/" + filepath.ToSlash(rel)
		}
		info, err := d.Info()
		if err != nil {
			return nil
		}
		link := ""
		if info.Mode()&fs.ModeSymlink != 0 {
			link, _ = os.Readlink(p)
		}
		if !info.IsDir() && !info.Mode().IsRegular() && link == "" {
			return nil
		}
		h, err := tar.FileInfoHeader(info, link)
		if err != nil {
			return nil
		}
		h.Name = name
		if info.IsDir() {
			h.Name += "/"
		}
		if err := tw.WriteHeader(h); err != nil {
			return err
		}
		if info.Mode().IsRegular() {
			return copyFileTo(tw, p)
		}
		return nil
	})
}

func addFile(tw *tar.Writer, path, name string) error {
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() {
		return err
	}
	h, err := tar.FileInfoHeader(info, "")
	if err != nil {
		return err
	}
	h.Name = name
	if err := tw.WriteHeader(h); err != nil {
		return err
	}
	return copyFileTo(tw, path)
}

func copyFileTo(w io.Writer, path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = io.Copy(w, f)
	return err
}
