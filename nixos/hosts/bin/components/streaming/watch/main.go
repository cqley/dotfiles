package main

import (
	"bytes"
	"crypto/sha256"
	"embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"html/template"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

//go:embed page.html static
var embedded embed.FS

type video struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Season  int    `json:"season"`
	Episode int    `json:"episode"`
}

type item struct {
	ID     string  `json:"id"`
	IMDB   string  `json:"imdb_id"`
	Type   string  `json:"type"`
	Name   string  `json:"name"`
	Poster string  `json:"poster"`
	Year   string  `json:"releaseInfo"`
	Text   string  `json:"description"`
	Videos []video `json:"videos"`
}

type entry struct {
	URL    string
	File   string
	ID     string
	Type   string
	Name   string
	Poster string
	Video  string
	Label  string
	Season int
	Made   time.Time
	Seen   time.Time
}

type row struct {
	Name, Text, Raw string
	Play            template.URL
}

type view struct {
	Q        string
	Movies   []item
	Shows    []item
	Recent   []*entry
	Meta     *item
	Seasons  []int
	Season   int
	Episodes []video
	Seen     map[string]bool
	Label    string
	Streams  []row
	Others   []row
	Err      string
}

type cached struct {
	at   time.Time
	data any
}

var (
	pages   = template.Must(template.New("").Funcs(template.FuncMap{"img": img, "path": url.PathEscape, "label": label}).ParseFS(embedded, "page.html"))
	csp     = "default-src 'none'; img-src 'self'; style-src 'self'; font-src 'self'; script-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
	addon   string
	local   string
	origins []string
	file    string
	posters string
	mu      sync.Mutex
	tokens  = map[string]*entry{}
	final   = map[string]cached{}
	cache   = map[string]cached{}
	api     = &http.Client{Timeout: 30 * time.Second, CheckRedirect: refuse}
	client  = &http.Client{Transport: &http.Transport{Proxy: nil, ResponseHeaderTimeout: 30 * time.Second, IdleConnTimeout: time.Minute}, CheckRedirect: safe}
	poster  = regexp.MustCompile(`^https://image\.tmdb\.org/t/p/w\d+/([A-Za-z0-9]+\.(?:jpg|png))$`)
	picture = regexp.MustCompile(`^[A-Za-z0-9]+\.(?:jpg|png)$`)
	apple   = regexp.MustCompile(`iPhone|iPad|iPod`)
	nonword = regexp.MustCompile(`[^\p{L}\p{N}]+`)
	marked  = regexp.MustCompile(`^(?:s(\d{1,2})e(\d{1,4})|(\d{1,2})x(\d{1,4}))$`)
	number  = regexp.MustCompile(`^(?:e|ep)?(\d{1,4})$`)
	tags    = regexp.MustCompile(`^\s*(?:[\[(【][^\])】]*[\])】]\s*)+`)
	year    = regexp.MustCompile(`^(?:19|20)\d\d$`)
	season1 = regexp.MustCompile(`^s\d{1,2}$`)
	plain   = strings.NewReplacer("ā", "a", "ē", "e", "ī", "i", "ō", "o", "ū", "u", "á", "a", "à", "a", "é", "e", "è", "e", "í", "i", "ó", "o", "ú", "u", "ä", "a", "ö", "o", "ü", "u", "&", "and")
)

func main() {
	b, err := os.ReadFile(filepath.Join(os.Getenv("CREDENTIALS_DIRECTORY"), "addon"))
	if err != nil {
		log.Fatal("no addon credential")
	}
	addon = strings.TrimSuffix(strings.TrimSpace(string(b)), "/manifest.json")
	u, err := url.Parse(addon)
	if err != nil || u.Host == "" {
		log.Fatal("bad addon credential")
	}
	local = u.Host
	origins = strings.Fields(os.Getenv("WATCH_ORIGINS"))
	file = filepath.Join(os.Getenv("STATE_DIRECTORY"), "state.json")
	posters = filepath.Join(os.Getenv("STATE_DIRECTORY"), "img")
	if err := os.MkdirAll(posters, 0700); err != nil {
		log.Fatal(err)
	}
	load()
	static, _ := fs.Sub(embedded, "static")
	m := http.NewServeMux()
	m.Handle("GET /static/", http.StripPrefix("/static/", http.FileServerFS(static)))
	m.HandleFunc("GET /static/rules.json", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/speculationrules+json")
		http.ServeFileFS(w, r, static, "rules.json")
	})
	m.HandleFunc("GET /{$}", home)
	m.HandleFunc("GET /t/{type}/{id}", title)
	m.HandleFunc("GET /s/{id}/{video}", streams)
	m.HandleFunc("GET /play/{token}/{name}", play)
	m.HandleFunc("GET /img/{name}", cover)
	m.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { show(w, http.StatusNotFound, "no", view{}) })
	l, err := net.FileListener(os.NewFile(3, "watch.sock"))
	if err != nil {
		log.Fatal(err)
	}
	s := &http.Server{Handler: m, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute}
	log.Fatal(s.Serve(l))
}

func refuse(*http.Request, []*http.Request) error {
	return errors.New("redirect refused")
}

func allowed(u *url.URL) bool {
	return u.Scheme == "https" || u.Scheme == "http" && u.Host == local
}

func safe(r *http.Request, via []*http.Request) error {
	if len(via) >= 5 || !allowed(r.URL) {
		return refuse(r, via)
	}
	return nil
}

func show(w http.ResponseWriter, code int, name string, v view) {
	var b bytes.Buffer
	if err := pages.ExecuteTemplate(&b, name, v); err != nil {
		log.Print(err)
		http.Error(w, "broken.", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Content-Security-Policy", csp)
	w.Header().Set("Speculation-Rules", `"/static/rules.json"`)
	w.WriteHeader(code)
	b.WriteTo(w)
}

func get(path string, v any) error {
	mu.Lock()
	c, ok := cache[path]
	mu.Unlock()
	if ok && time.Since(c.at) < time.Hour {
		return json.Unmarshal(c.data.([]byte), v)
	}
	resp, err := api.Get(addon + path)
	if err != nil {
		var u *url.Error
		if errors.As(err, &u) {
			err = u.Err
		}
		return fmt.Errorf("aiostreams: %v", err)
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	if err != nil || resp.StatusCode != http.StatusOK {
		return fmt.Errorf("aiostreams: %d", resp.StatusCode)
	}
	if err := json.Unmarshal(b, v); err != nil {
		return err
	}
	mu.Lock()
	for k, c := range cache {
		if time.Since(c.at) > time.Hour {
			delete(cache, k)
		}
	}
	cache[path] = cached{time.Now(), b}
	mu.Unlock()
	return nil
}

func search(kind, q string) ([]item, error) {
	var m struct {
		Catalogs []struct {
			ID, Type string
			Extra    []struct{ Name string }
		}
	}
	if err := get("/manifest.json", &m); err != nil {
		return nil, err
	}
	for _, c := range m.Catalogs {
		if c.Type == kind && slices.ContainsFunc(c.Extra, func(e struct{ Name string }) bool { return e.Name == "search" }) {
			var out struct{ Metas []item }
			err := get("/catalog/"+kind+"/"+url.PathEscape(c.ID)+"/search="+url.PathEscape(q)+".json", &out)
			return out.Metas, err
		}
	}
	return nil, nil
}

func meta(kind, id string) (*item, error) {
	var out struct{ Meta *item }
	if err := get("/meta/"+kind+"/"+url.PathEscape(id)+".json", &out); err != nil {
		return nil, err
	}
	if out.Meta == nil {
		return nil, errors.New("aiostreams: no meta")
	}
	return out.Meta, nil
}

func kind(w http.ResponseWriter, r *http.Request) string {
	k := r.PathValue("type")
	if k != "movie" && k != "series" {
		show(w, http.StatusNotFound, "no", view{})
		return ""
	}
	return k
}

func img(u string) string {
	if m := poster.FindStringSubmatch(u); m != nil {
		return "/img/" + m[1]
	}
	return ""
}

func label(season, episode int) string {
	return "s" + strconv.Itoa(season) + "e" + strconv.Itoa(episode)
}

func home(w http.ResponseWriter, r *http.Request) {
	q := r.FormValue("q")
	v := view{Q: strings.TrimSpace(strings.ToValidUTF8(q[:min(len(q), 200)], ""))}
	if v.Q == "" {
		mu.Lock()
		last := map[string]*entry{}
		for _, e := range tokens {
			if !e.Seen.IsZero() && (last[e.ID] == nil || e.Seen.After(last[e.ID].Seen)) {
				last[e.ID] = e
			}
		}
		for _, e := range last {
			v.Recent = append(v.Recent, e)
		}
		sort.Slice(v.Recent, func(i, j int) bool { return v.Recent[i].Seen.After(v.Recent[j].Seen) })
		mu.Unlock()
		v.Recent = v.Recent[:min(len(v.Recent), 24)]
		show(w, http.StatusOK, "home", v)
		return
	}
	var wg sync.WaitGroup
	var e1, e2 error
	wg.Go(func() { v.Movies, e1 = search("movie", v.Q) })
	wg.Go(func() { v.Shows, e2 = search("series", v.Q) })
	wg.Wait()
	if err := errors.Join(e1, e2); err != nil {
		log.Print(err)
		v.Err = "aiostreams is down."
	}
	show(w, http.StatusOK, "home", v)
}

func title(w http.ResponseWriter, r *http.Request) {
	k := kind(w, r)
	if k == "" {
		return
	}
	m, err := meta(k, r.PathValue("id"))
	if err != nil {
		log.Print(err)
		show(w, http.StatusNotFound, "no", view{})
		return
	}
	if k == "movie" {
		list(w, r, m, movie(m), "")
		return
	}
	v := view{Meta: m, Seen: map[string]bool{}}
	var last *entry
	mu.Lock()
	for _, e := range tokens {
		if e.ID == m.ID && !e.Seen.IsZero() {
			v.Seen[e.Video] = true
			if last == nil || e.Seen.After(last.Seen) {
				last = e
			}
		}
	}
	mu.Unlock()
	for _, x := range m.Videos {
		if !slices.Contains(v.Seasons, x.Season) {
			v.Seasons = append(v.Seasons, x.Season)
		}
	}
	sort.Slice(v.Seasons, func(i, j int) bool {
		a, b := v.Seasons[i], v.Seasons[j]
		return (a != 0 && (b == 0 || a < b))
	})
	if len(v.Seasons) > 0 {
		v.Season = v.Seasons[0]
	}
	if last != nil {
		v.Season = last.Season
	}
	if s, err := strconv.Atoi(r.FormValue("s")); err == nil && slices.Contains(v.Seasons, s) {
		v.Season = s
	}
	for _, x := range m.Videos {
		if x.Season == v.Season {
			v.Episodes = append(v.Episodes, x)
		}
	}
	sort.Slice(v.Episodes, func(i, j int) bool { return v.Episodes[i].Episode < v.Episodes[j].Episode })
	next := ""
	if last != nil {
		next = last.Video
	}
	ahead(m, next)
	show(w, http.StatusOK, "show", v)
}

func movie(m *item) string {
	if m.IMDB != "" {
		return m.IMDB
	}
	return m.ID
}

func streams(w http.ResponseWriter, r *http.Request) {
	m, err := meta("series", r.PathValue("id"))
	if err != nil {
		log.Print(err)
		show(w, http.StatusNotFound, "no", view{})
		return
	}
	id := r.PathValue("video")
	i := slices.IndexFunc(m.Videos, func(x video) bool { return x.ID == id })
	if i < 0 {
		show(w, http.StatusNotFound, "no", view{})
		return
	}
	list(w, r, m, id, label(m.Videos[i].Season, m.Videos[i].Episode))
}

type stream struct {
	Name, Description, URL string
	Hints                  struct {
		Filename string
	} `json:"behaviorHints"`
}

type found struct {
	Streams []stream
}

func fetch(kind, id string) (found, error) {
	var out found
	path := "/stream/" + kind + "/" + url.PathEscape(id) + ".json"
	err := get(path, &out)
	if !slices.ContainsFunc(out.Streams, func(s stream) bool {
		return strings.HasPrefix(s.URL, "http")
	}) {
		mu.Lock()
		delete(cache, path)
		mu.Unlock()
	}
	return out, err
}

func order(m *item) []video {
	out := slices.Clone(m.Videos)
	sort.Slice(out, func(i, j int) bool {
		a, b := out[i], out[j]
		if (a.Season == 0) != (b.Season == 0) {
			return b.Season == 0
		}
		return a.Season < b.Season || a.Season == b.Season && a.Episode < b.Episode
	})
	return out
}

func ahead(m *item, id string) {
	all := order(m)
	i := slices.IndexFunc(all, func(x video) bool { return x.ID == id }) + 1
	if i < len(all) {
		go fetch(m.Type, all[i].ID)
	}
}

func list(w http.ResponseWriter, r *http.Request, m *item, id, lab string) {
	v := view{Meta: m, Label: lab}
	out, err := fetch(m.Type, id)
	if err != nil {
		log.Print(err)
		v.Err = "aiostreams is down."
	}
	if m.Type == "series" {
		ahead(m, id)
	}
	var warm []string
	season, episode, abs := 0, 0, 1
	for _, x := range m.Videos {
		if x.ID == id {
			season, episode = x.Season, x.Episode
		}
	}
	for _, x := range m.Videos {
		if x.Season > 0 && (x.Season < season || x.Season == season && x.Episode < episode) {
			abs++
		}
	}
	base := origin(r)
	mu.Lock()
	for k, e := range tokens {
		if e.Seen.IsZero() && time.Since(e.Made) > 12*time.Hour {
			delete(tokens, k)
		}
	}
	for _, s := range out.Streams {
		u, err := url.Parse(s.URL)
		if err != nil || !allowed(u) {
			continue
		}
		sum := sha256.Sum256([]byte(s.URL))
		t := hex.EncodeToString(sum[:12])
		name := s.Hints.Filename
		if name == "" {
			for _, l := range strings.Split(s.Description, "\n") {
				if f, ok := strings.CutPrefix(strings.TrimSpace(l), "📁"); ok {
					name = strings.TrimSpace(f[strings.LastIndex(f, "/")+1:])
				}
			}
		}
		fits := fit(name, m.Name, m.Year, m.Type == "series", season, episode, abs)
		if name == "" || strings.ContainsAny(name, "/\\") {
			name = "video.mkv"
		}
		if tokens[t] == nil {
			tokens[t] = &entry{URL: s.URL, File: name, ID: m.ID, Type: m.Type, Name: m.Name, Poster: m.Poster, Video: id, Label: lab, Season: season, Made: time.Now()}
		}
		raw := base + "/play/" + t + "/" + url.PathEscape(name)
		p := "mpv:" + url.PathEscape(raw)
		if apple.MatchString(r.UserAgent()) {
			p = "infuse://x-callback-url/play?url=" + url.QueryEscape(raw)
		}
		x := row{Name: s.Name, Text: s.Description, Raw: raw, Play: template.URL(p)}
		if fits {
			v.Streams = append(v.Streams, x)
			if len(warm) < 3 && strings.Contains(s.Name, "⚡") {
				warm = append(warm, t)
			}
		} else {
			v.Others = append(v.Others, x)
		}
	}
	for _, t := range warm {
		go resolve(t, tokens[t], false)
	}
	mu.Unlock()
	show(w, http.StatusOK, "streams", v)
}

func norm(s string) string {
	return " " + strings.TrimSpace(nonword.ReplaceAllString(plain.Replace(strings.ToLower(s)), " ")) + " "
}

func fit(file, title, since string, series bool, season, episode, abs int) bool {
	f := norm(tags.ReplaceAllString(file, ""))
	names := []string{norm(title), norm(strings.TrimPrefix(strings.ToLower(title), "the "))}
	if i := strings.Index(title, ":"); i >= 4 {
		names = append(names, norm(title[:i]))
	}
	i := slices.IndexFunc(names, func(n string) bool { return strings.TrimSpace(n) != "" && strings.HasPrefix(f, n) })
	if i < 0 {
		return false
	}
	words := strings.Fields(f[len(names[i]):])
	if y, err := strconv.Atoi(since[:min(len(since), 4)]); err == nil {
		for _, w := range words {
			if n, _ := strconv.Atoi(w); year.MatchString(w) && (n < y-1 || n > y+1) {
				return false
			}
		}
	}
	if len(words) > 0 && year.MatchString(words[0]) {
		words = words[1:]
	}
	if !series {
		return true
	}
	if slices.ContainsFunc(words, func(w string) bool { return w == "film" || w == "movie" || w == "movies" }) {
		return false
	}
	if len(words) > 1 && season1.MatchString(words[0]) && number.MatchString(words[1]) {
		words = append([]string{words[0] + "e" + strings.TrimPrefix(strings.TrimPrefix(words[1], "ep"), "e")}, words[2:]...)
	} else if len(words) > 1 && words[0] == "episode" {
		words = words[1:]
	}
	if len(words) == 0 {
		return false
	}
	if m := marked.FindStringSubmatch(words[0]); m != nil {
		s, _ := strconv.Atoi(m[1] + m[3])
		e, _ := strconv.Atoi(m[2] + m[4])
		return s == season && e == episode
	}
	if m := number.FindStringSubmatch(words[0]); m != nil {
		n, _ := strconv.Atoi(m[1])
		return n == episode || n == abs
	}
	return false
}

func origin(r *http.Request) string {
	o := r.Header.Get("X-Origin")
	if slices.Contains(origins, o) {
		return o
	}
	return "https://watch.bin"
}

func load() {
	b, err := os.ReadFile(file)
	if err == nil {
		err = json.Unmarshal(b, &tokens)
	}
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		log.Print(err)
	}
}

func save() {
	keep := map[string]*entry{}
	for k, e := range tokens {
		if !e.Seen.IsZero() && time.Since(e.Seen) < 180*24*time.Hour {
			keep[k] = e
		}
	}
	b, err := json.Marshal(keep)
	if err == nil {
		err = os.WriteFile(file+".new", b, 0600)
	}
	if err == nil {
		err = os.Rename(file+".new", file)
	}
	if err != nil {
		log.Print("save: ", err)
	}
}

func resolve(t string, e *entry, fresh bool) (string, error) {
	mu.Lock()
	c, ok := final[t]
	mu.Unlock()
	if ok && !fresh && time.Since(c.at) < 3*time.Hour {
		return c.data.(string), nil
	}
	req, err := http.NewRequest(http.MethodGet, e.URL, nil)
	if err != nil || !allowed(req.URL) {
		return "", errors.New("resolve: bad url")
	}
	req.Header.Set("Range", "bytes=0-0")
	req.Header.Set("User-Agent", "watch")
	req.Header.Set("Accept-Encoding", "identity")
	resp, err := client.Do(req)
	if err != nil {
		var u *url.Error
		if errors.As(err, &u) {
			err = u.Err
		}
		return "", err
	}
	resp.Body.Close()
	if resp.StatusCode >= 400 {
		return "", fmt.Errorf("resolve: %d", resp.StatusCode)
	}
	u := resp.Request.URL.String()
	mu.Lock()
	for k, c := range final {
		if time.Since(c.at) > 3*time.Hour {
			delete(final, k)
		}
	}
	final[t] = cached{time.Now(), u}
	mu.Unlock()
	return u, nil
}

func play(w http.ResponseWriter, r *http.Request) {
	t := r.PathValue("token")
	mu.Lock()
	e := tokens[t]
	if e != nil && r.Method == http.MethodGet && time.Since(e.Seen) > time.Minute {
		e.Seen = time.Now()
		save()
	}
	mu.Unlock()
	if e == nil {
		http.Error(w, "no.", http.StatusNotFound)
		return
	}
	for try := range 2 {
		u, err := resolve(t, e, try > 0)
		if err != nil {
			log.Print(err)
			continue
		}
		req, _ := http.NewRequestWithContext(r.Context(), r.Method, u, nil)
		req.Header.Set("User-Agent", "watch")
		req.Header.Set("Accept-Encoding", "identity")
		for _, h := range []string{"Range", "If-Range"} {
			if v := r.Header.Get(h); v != "" {
				req.Header.Set(h, v)
			}
		}
		resp, err := client.Do(req)
		if err != nil {
			if r.Context().Err() != nil {
				return
			}
			continue
		}
		if resp.StatusCode >= 400 && resp.StatusCode != http.StatusRequestedRangeNotSatisfiable && try == 0 {
			resp.Body.Close()
			continue
		}
		for _, h := range []string{"Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"} {
			if v := resp.Header.Get(h); v != "" {
				w.Header().Set(h, v)
			}
		}
		w.Header().Set("Content-Type", kindOf(e.File))
		w.Header().Set("Content-Security-Policy", "sandbox")
		w.WriteHeader(resp.StatusCode)
		io.Copy(w, resp.Body)
		resp.Body.Close()
		return
	}
	http.Error(w, "no.", http.StatusBadGateway)
}

func kindOf(name string) string {
	switch strings.ToLower(filepath.Ext(name)) {
	case ".mp4", ".m4v":
		return "video/mp4"
	case ".webm":
		return "video/webm"
	}
	return "video/x-matroska"
}

func cover(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	if !picture.MatchString(name) {
		http.Error(w, "no.", http.StatusNotFound)
		return
	}
	p := filepath.Join(posters, name)
	b, err := os.ReadFile(p)
	if err != nil {
		req, _ := http.NewRequest(http.MethodGet, "https://image.tmdb.org/t/p/w342/"+name, nil)
		req.Header.Set("User-Agent", "watch")
		resp, err := client.Do(req)
		if err != nil {
			log.Print("img: ", err)
			http.Error(w, "no.", http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			log.Printf("img %s: %d", name, resp.StatusCode)
			http.Error(w, "no.", http.StatusNotFound)
			return
		}
		if b, err = io.ReadAll(io.LimitReader(resp.Body, 4<<20)); err != nil {
			http.Error(w, "no.", http.StatusBadGateway)
			return
		}
		if os.WriteFile(p+".new", b, 0600) == nil {
			os.Rename(p+".new", p)
		}
	}
	w.Header().Set("Content-Type", http.DetectContentType(b))
	w.Header().Set("Cache-Control", "public, max-age=604800, immutable")
	w.Write(b)
}
