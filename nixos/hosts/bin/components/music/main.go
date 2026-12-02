package main

import (
	"bufio"
	"bytes"
	"context"
	_ "embed"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

//go:embed page.html
var page []byte

var (
	home    = env("DOWNLOADER_HOME", "/var/lib/navidrome")
	temp    = home + "/tmp"
	tidy    = [2]string{"title:(?P<artist>.+?) [-–—] (?P<title>.+)", `(?i)\s*[(\[][^)\]]*(official|video|audio|lyric|visuali[sz]er|remaster|hd|4k|mv)[^)\]]*[)\]]|\s+(ft|feat)\.?\s.*`}
	sources = map[string][]string{
		"youtube":    {"youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be"},
		"spotify":    {"open.spotify.com"},
		"soundcloud": {"soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com"},
	}
	spotify  = regexp.MustCompile(`^/(intl-[a-z]{2}(-[a-z]{2})?/)?(track|album|playlist|artist)/[A-Za-z0-9]+/?$`)
	ansi     = regexp.MustCompile(`\x1b\[[0-9;]*[A-Za-z]`)
	complete = regexp.MustCompile(`^(\d+)/(\d+) complete`)
	current  = regexp.MustCompile(`^(.+): Downloading$`)

	mu     sync.Mutex
	jobs   = []*job{}
	nextID = 1
	wake   = make(chan struct{}, 1)
	tagged = make(chan struct{}, 1)
)

type job struct {
	ID     int      `json:"id"`
	URL    string   `json:"url"`
	Kind   string   `json:"kind"`
	Dest   string   `json:"dest"`
	State  string   `json:"state"`
	Title  string   `json:"title"`
	Now    string   `json:"now"`
	Item   int      `json:"item"`
	Items  int      `json:"items"`
	Pct    float64  `json:"pct"`
	Added  []string `json:"added"`
	Dups   []string `json:"dups"`
	File   string   `json:"file"`
	Log    string   `json:"log"`
	source string
	dir    string
	path   string
	ended  time.Time
	waits  []string
	busy   bool
	got    bool
	stop   context.CancelFunc
	errs   []string
	tail   []string
}

func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func check(raw string) (string, string, bool) {
	if len(raw) > 2048 {
		return "", "", false
	}
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || (u.Scheme != "https" && u.Scheme != "http") || u.User != nil || u.Port() != "" || u.Opaque != "" {
		return "", "", false
	}
	host := strings.ToLower(u.Hostname())
	for s, hosts := range sources {
		if !slices.Contains(hosts, host) {
			continue
		}
		if s == "spotify" && !spotify.MatchString(u.Path) {
			return "", "", false
		}
		u.Scheme, u.Host, u.Fragment, u.RawFragment = "https", host, "", ""
		return s, u.String(), true
	}
	return "", "", false
}

func command(ctx context.Context, j *job, out string) *exec.Cmd {
	var c *exec.Cmd
	if j.source == "spotify" {
		c = exec.CommandContext(ctx, "spotdl", "download", j.URL, "--output", out, "--format", "mp3", "--simple-tui")
		c.Env = append(os.Environ(), "COLUMNS=1000")
	} else {
		args := []string{"-q", "--progress", "--newline", "-i",
			"--progress-template", "download:@pct %(progress._percent_str)s",
			"--print", "before_dl:@item %(playlist_index|)s\t%(n_entries|)s\t%(playlist_title|)s\t%(artist&{} - |)s%(title)s",
			"--print", "after_move:@file %(filepath)s",
			"-x", "--audio-format", "mp3", "--embed-metadata", "--embed-thumbnail", "--parse-metadata", tidy[0], "--replace-in-metadata", "title", tidy[1], "", "-o", "%(title)s.%(ext)s", "-P", out}
		if j.Kind == "song" {
			args = append(args, "--no-playlist")
		}
		c = exec.CommandContext(ctx, "yt-dlp", append(args, "--", j.URL)...)
	}
	c.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	c.Cancel = func() error { return syscall.Kill(-c.Process.Pid, syscall.SIGKILL) }
	return c
}

func lines(r io.Reader, f func(string)) {
	s := bufio.NewScanner(r)
	s.Buffer(make([]byte, 64<<10), 1<<20)
	s.Split(func(data []byte, eof bool) (int, []byte, error) {
		if i := bytes.IndexAny(data, "\r\n"); i >= 0 {
			return i + 1, data[:i], nil
		}
		if eof && len(data) > 0 {
			return len(data), data, nil
		}
		return 0, nil, nil
	})
	for s.Scan() {
		if l := strings.TrimSpace(ansi.ReplaceAllString(s.Text(), "")); l != "" {
			f(l)
		}
	}
}

func (j *job) note(l string) {
	if strings.HasPrefix(l, "ERROR") || !strings.HasPrefix(l, "WARNING") && strings.Contains(l, "Error") {
		if len(j.errs) < 20 {
			j.errs = append(j.errs, l)
		}
		return
	}
	if j.tail = append(j.tail, l); len(j.tail) > 20 {
		j.tail = j.tail[1:]
	}
}

func (j *job) parse(l string) {
	switch {
	case strings.HasPrefix(l, "@pct "):
		j.Pct, _ = strconv.ParseFloat(strings.TrimSuffix(strings.TrimSpace(l[5:]), "%"), 64)
	case strings.HasPrefix(l, "@item "):
		f := strings.SplitN(l[6:], "\t", 4)
		if len(f) < 4 {
			return
		}
		j.Item, j.Items, j.Pct, j.Now = atoi(f[0]), atoi(f[1]), 0, f[3]
		if j.Kind == "song" || f[2] == "" {
			j.Title = f[3]
		} else {
			j.Title = f[2]
		}
	case strings.HasPrefix(l, "@file "):
		if j.Dest == "server" {
			j.waits = append(j.waits, l[6:])
			poke(tagged)
		}
	case complete.MatchString(l):
		m := complete.FindStringSubmatch(l)
		j.Item, j.Items, j.Pct = atoi(m[1]), atoi(m[2]), 100
	case current.MatchString(l):
		j.Now = current.FindStringSubmatch(l)[1]
		if j.Items <= 1 {
			j.Title = j.Now
		}
	default:
		j.note(l)
	}
}

func atoi(s string) int {
	n, err := strconv.Atoi(s)
	if err != nil || n < 1 {
		return 1
	}
	return n
}

func poke(c chan struct{}) {
	select {
	case c <- struct{}{}:
	default:
	}
}

func mp3s(dir string) []string {
	es, _ := os.ReadDir(dir)
	var files []string
	for _, e := range es {
		if e.Type().IsRegular() && strings.HasSuffix(e.Name(), ".mp3") {
			files = append(files, filepath.Join(dir, e.Name()))
		}
	}
	sort.Strings(files)
	return files
}

func (j *job) finish() {
	if j.State == "cancelled" {
		if !j.busy && j.ended.IsZero() {
			j.ended = time.Now()
			remove(j.dir)
		}
		return
	}
	if !j.got || j.busy || len(j.waits) > 0 {
		return
	}
	if j.Dest == "server" && len(j.Added)+len(j.Dups) > 0 || j.Dest == "device" && j.path != "" {
		j.State = "done"
	} else {
		j.State = "failed"
	}
	if j.State == "failed" {
		j.Log = strings.Join(append(j.errs, j.tail...), "\n")
	}
	j.ended = time.Now()
	if j.Dest == "server" {
		remove(j.dir)
	}
}

func remove(dir string) {
	if dir != "" {
		if err := os.RemoveAll(dir); err != nil {
			log.Print(err)
		}
	}
}

func clean() {
	mu.Lock()
	keep := map[string]bool{}
	left := []*job{}
	for _, j := range jobs {
		if j.ended.IsZero() || time.Since(j.ended) < 24*time.Hour {
			left = append(left, j)
			keep[j.dir] = true
		} else {
			remove(j.dir)
		}
	}
	jobs = left
	mu.Unlock()
	es, _ := os.ReadDir(temp)
	for _, e := range es {
		p := filepath.Join(temp, e.Name())
		if i, err := os.Stat(p); err == nil && !keep[p] && time.Since(i.ModTime()) > time.Hour {
			remove(p)
		}
	}
}

func fetch(j *job) {
	ctx, stop := context.WithCancel(context.Background())
	defer stop()
	dir, err := os.MkdirTemp(temp, "")
	if err == nil {
		err = os.Mkdir(filepath.Join(dir, "out"), 0o750)
	}
	mu.Lock()
	j.dir, j.stop = dir, stop
	if err != nil {
		j.note("ERROR " + err.Error())
		j.got = true
		j.finish()
		mu.Unlock()
		return
	}
	out := filepath.Join(dir, "out")
	c := command(ctx, j, out)
	c.Dir = dir
	r, w, err := os.Pipe()
	if err == nil {
		c.Stdout, c.Stderr = w, w
		err = c.Start()
		w.Close()
	}
	mu.Unlock()
	if err != nil {
		if r != nil {
			r.Close()
		}
		mu.Lock()
		j.note("ERROR " + err.Error())
	} else {
		lines(r, func(l string) {
			mu.Lock()
			j.parse(l)
			mu.Unlock()
		})
		r.Close()
		err = c.Wait()
		mu.Lock()
		if err != nil {
			log.Printf("%s: %v", j.URL, err)
		}
	}
	defer mu.Unlock()
	j.got = true
	if j.State == "cancelled" {
		j.finish()
		return
	}
	files := mp3s(out)
	if j.Dest == "server" {
		for _, f := range files {
			if !slices.Contains(j.waits, f) {
				j.waits = append(j.waits, f)
			}
		}
		if len(j.waits) > 0 {
			j.State = "tagging"
			poke(tagged)
		}
	} else if len(files) == 1 {
		j.path, j.File = files[0], filepath.Base(files[0])
	} else if len(files) > 1 {
		zip := filepath.Join(dir, "music.zip")
		z := exec.Command("zip", append([]string{"-0", "-j", "-q", zip}, files...)...)
		if o, err := z.CombinedOutput(); err != nil {
			j.note(strings.TrimSpace(string(o)))
		} else {
			j.path, j.File = zip, "music.zip"
		}
	}
	j.finish()
}

func fetcher() {
	for {
		clean()
		mu.Lock()
		var j *job
		for _, x := range jobs {
			if x.State == "queued" {
				j = x
				break
			}
		}
		if j != nil {
			j.State = "downloading"
		}
		mu.Unlock()
		if j == nil {
			<-wake
			continue
		}
		fetch(j)
	}
}

func tagger() {
	for {
		mu.Lock()
		var j *job
		for _, x := range jobs {
			if len(x.waits) > 0 && !x.busy {
				j = x
				break
			}
		}
		if j == nil {
			mu.Unlock()
			<-tagged
			continue
		}
		files := j.waits
		j.waits, j.busy = nil, true
		mu.Unlock()
		added, dups, logs := tag(files)
		mu.Lock()
		j.busy = false
		j.Added = append(j.Added, added...)
		j.Dups = append(j.Dups, dups...)
		for _, l := range logs {
			j.note(l)
		}
		j.finish()
		mu.Unlock()
	}
}

func tag(files []string) (added, dups, logs []string) {
	dir, err := os.MkdirTemp(temp, "")
	if err != nil {
		return nil, nil, []string{err.Error()}
	}
	var names []string
	for _, f := range files {
		if err := os.Rename(f, filepath.Join(dir, filepath.Base(f))); err != nil {
			logs = append(logs, err.Error())
			continue
		}
		names = append(names, strings.TrimSuffix(filepath.Base(f), ".mp3"))
	}
	c := exec.Command("tag", dir)
	c.Dir = home
	o, err := c.CombinedOutput()
	if err != nil {
		log.Printf("tag: %v", err)
		logs = append(logs, "ERROR tag: "+err.Error())
	}
	lines(bytes.NewReader(o), func(l string) {
		if n, ok := strings.CutPrefix(l, "already in library: "); ok {
			dups = append(dups, strings.TrimSuffix(n, ".mp3"))
		} else {
			logs = append(logs, l)
		}
	})
	for _, n := range names {
		if !slices.Contains(dups, n) {
			added = append(added, n)
		}
	}
	return
}

func reply(w http.ResponseWriter, code int, text string) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.WriteHeader(code)
	io.WriteString(w, text)
}

func attachment(name string) string {
	var a, b strings.Builder
	for _, r := range name {
		if r < 0x20 || r > 0x7e || r == '"' || r == '\\' {
			a.WriteByte('_')
		} else {
			a.WriteRune(r)
		}
	}
	for _, c := range []byte(name) {
		if c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || strings.IndexByte("-._~", c) >= 0 {
			b.WriteByte(c)
		} else {
			fmt.Fprintf(&b, "%%%02X", c)
		}
	}
	return `attachment; filename="` + a.String() + `"; filename*=UTF-8''` + b.String()
}

func find(r *http.Request) *job {
	id, _ := strconv.Atoi(r.PathValue("id"))
	for _, j := range jobs {
		if j.ID == id {
			return j
		}
	}
	return nil
}

func add(w http.ResponseWriter, r *http.Request) {
	var body struct{ URL, Type, Dest string }
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil {
		reply(w, 400, "invalid request")
		return
	}
	source, link, ok := check(body.URL)
	if !ok {
		reply(w, 400, "only youtube, spotify and soundcloud links")
		return
	}
	j := &job{URL: link, Title: link, Kind: "song", Dest: "server", State: "queued", source: source, Added: []string{}, Dups: []string{}}
	if body.Type == "playlist" {
		j.Kind = "playlist"
	}
	if body.Dest == "device" {
		j.Dest = "device"
	}
	mu.Lock()
	defer mu.Unlock()
	waiting := 0
	for _, x := range jobs {
		if x.ended.IsZero() && x.State != "cancelled" {
			if x.URL == link && x.Dest == j.Dest {
				reply(w, 409, "already in the queue")
				return
			}
			waiting++
		}
	}
	if waiting >= 100 {
		reply(w, 429, "queue is full")
		return
	}
	j.ID = nextID
	nextID++
	jobs = append(jobs, j)
	poke(wake)
	reply(w, 202, strconv.Itoa(j.ID))
}

func list(w http.ResponseWriter, r *http.Request) {
	mu.Lock()
	b, err := json.Marshal(jobs)
	mu.Unlock()
	if err != nil {
		reply(w, 500, err.Error())
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Write(b)
}

func cancel(w http.ResponseWriter, r *http.Request) {
	mu.Lock()
	defer mu.Unlock()
	j := find(r)
	if j == nil || !j.ended.IsZero() || j.State == "cancelled" {
		reply(w, 404, "no.")
		return
	}
	j.State = "cancelled"
	j.waits = nil
	if j.stop != nil {
		j.stop()
	}
	if j.dir == "" {
		j.finish()
	}
	reply(w, 200, "ok")
}

func clear(w http.ResponseWriter, r *http.Request) {
	mu.Lock()
	defer mu.Unlock()
	left := []*job{}
	for _, j := range jobs {
		if j.ended.IsZero() {
			left = append(left, j)
		} else {
			remove(j.dir)
		}
	}
	jobs = left
	reply(w, 200, "ok")
}

func file(w http.ResponseWriter, r *http.Request) {
	mu.Lock()
	j := find(r)
	path, name := "", ""
	if j != nil {
		path, name = j.path, j.File
	}
	mu.Unlock()
	if path == "" {
		reply(w, 404, "no.")
		return
	}
	f, err := os.Open(path)
	if err != nil {
		reply(w, 404, "no.")
		return
	}
	defer f.Close()
	i, err := f.Stat()
	if err != nil {
		reply(w, 500, err.Error())
		return
	}
	mime := "audio/mpeg"
	if strings.HasSuffix(name, ".zip") {
		mime = "application/zip"
	}
	w.Header().Set("Content-Type", mime)
	w.Header().Set("Content-Length", fmt.Sprint(i.Size()))
	w.Header().Set("Content-Disposition", attachment(name))
	if _, err := io.Copy(w, f); err != nil {
		log.Printf("send %s: %v", name, err)
	}
}

func main() {
	l, err := net.FileListener(os.NewFile(3, "downloader.sock"))
	if err != nil {
		log.Fatal(err)
	}
	if err := os.MkdirAll(temp, 0o750); err != nil {
		log.Fatal(err)
	}
	go fetcher()
	go tagger()
	m := http.NewServeMux()
	m.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(page)
	})
	m.HandleFunc("POST /dl", add)
	m.HandleFunc("GET /jobs", list)
	m.HandleFunc("POST /cancel/{id}", cancel)
	m.HandleFunc("POST /clear", clear)
	m.HandleFunc("GET /file/{id}", file)
	nope := string(page[:bytes.Index(page, []byte("<body>"))]) + "<body>\n  <main class=\"wrap\">\n    <a class=\"up\" href=\"https://music.1f2t.org/\">../</a>\n    <h1 style=\"margin-top:1.5rem\">music</h1>\n    <p class=\"dim\">no.</p>\n  </main>\n</body>\n</html>\n"
	m.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusNotFound)
		io.WriteString(w, nope)
	})
	c := http.NewCrossOriginProtection()
	for _, o := range strings.Fields(os.Getenv("DOWNLOADER_ORIGINS")) {
		if err := c.AddTrustedOrigin(o); err != nil {
			log.Fatal(err)
		}
	}
	log.Fatal(http.Serve(l, c.Handler(m)))
}
