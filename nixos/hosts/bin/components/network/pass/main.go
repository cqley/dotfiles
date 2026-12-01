package main

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"crypto/sha512"
	"embed"
	"encoding/base32"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"hash"
	"html/template"
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"io/fs"
	"log"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

//go:embed page.html static
var embedded embed.FS

const (
	idle    = 10 * time.Minute
	life    = 12 * time.Hour
	branch  = "refs/heads/main"
	zero    = "0000000000000000000000000000000000000000"
	letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
	symbols = "!#$%&*+-.:=?@_~"
)

var (
	store    = env("PASS_STORE", "/var/lib/pass/store.git")
	pages    = template.Must(template.New("").Funcs(template.FuncMap{"path": escape, "leaf": leaf, "parent": parent}).ParseFS(embedded, "page.html"))
	sessions = map[string]*session{}
	smu      sync.Mutex
	gate     sync.Mutex
	wmu      sync.Mutex
	kmu      sync.Mutex
	key      string
	words    []string
	loginRe  = regexp.MustCompile(`^(?i)(login|user|username|email)\s*:\s?(.*)$`)
	urlRe    = regexp.MustCompile(`^(?i)(url|website|site)\s*:\s?(.*)$`)
	recRe    = regexp.MustCompile(`^(?i)recovery( used)?\s*:\s?(.*)$`)
	b32      = base32.StdEncoding.WithPadding(base32.NoPadding)
	has      = map[string]bool{}
	hmu      sync.Mutex
	dmu      sync.Mutex
	pepper   = make([]byte, 32)
)

type session struct {
	pass       []byte
	ip         string
	seen, made time.Time
	mu         sync.Mutex
	facts      map[string]fact
	busy       map[string]chan struct{}
}

type fact struct {
	otp, dig string
	n        int
}

type code struct {
	Code string
	Used bool
}

type entry struct {
	Name, Password, Login, LoginKey, URL, URLKey, OTP, Notes string
	Recovery                                                 []code
}

type row struct {
	Name, Code, When, Password string
	Left                       int
}

type page struct {
	Open, Locked         bool
	Idle                 int
	Q, New, To, Err, Was string
	Deleted, Code, Link  string
	Left                 int
	All, Short, Broken   []string
	Reused               [][]string
	Rows                 []row
	E                    entry
}

func main() {
	rand.Read(pepper)
	if f := os.Getenv("PASS_WORDS"); f != "" {
		b, err := os.ReadFile(f)
		if err != nil {
			log.Fatal(err)
		}
		words = strings.Fields(string(b))
	}
	static, _ := fs.Sub(embedded, "static")
	m := http.NewServeMux()
	m.Handle("GET /static/", http.StripPrefix("/static/", http.FileServerFS(static)))
	m.HandleFunc("GET /{$}", home)
	m.HandleFunc("POST /setup", setup)
	m.HandleFunc("POST /unlock", unlock)
	m.HandleFunc("POST /lock", lock)
	m.HandleFunc("GET /key", export)
	m.HandleFunc("GET /gen", gen)
	m.HandleFunc("GET /2fa", codes)
	m.HandleFunc("GET /2fa.json", codesJSON)
	m.HandleFunc("GET /check", audit)
	m.HandleFunc("GET /p/{name...}", view)
	m.HandleFunc("GET /h/{name...}", history)
	m.HandleFunc("GET /q/{name...}", picture)
	m.HandleFunc("GET /otp/{name...}", otp)
	m.HandleFunc("GET /e/{name...}", edit)
	m.HandleFunc("POST /e/{name...}", save)
	m.HandleFunc("GET /d/{name...}", ask)
	m.HandleFunc("POST /d/{name...}", remove)
	m.HandleFunc("POST /u/{name...}", restore)
	m.HandleFunc("POST /r/{name...}", mark)
	m.HandleFunc("POST /qr", scan)
	m.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { no(w, r) })
	l, err := net.FileListener(os.NewFile(3, "pass.sock"))
	if err != nil {
		log.Fatal(err)
	}
	c := http.NewCrossOriginProtection()
	for _, o := range strings.Fields(os.Getenv("PASS_ORIGINS")) {
		if err := c.AddTrustedOrigin(o); err != nil {
			log.Fatal(err)
		}
	}
	go sweep()
	log.Fatal(http.Serve(l, c.Handler(headers(m))))
}

func env(k, v string) string {
	if s := os.Getenv(k); s != "" {
		return s
	}
	return v
}

func headers(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; connect-src 'self'; img-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "same-origin")
		w.Header().Set("X-Frame-Options", "DENY")
		if r.Header.Get("X-Forwarded-Proto") == "https" {
			w.Header().Set("Cross-Origin-Opener-Policy", "same-origin")
		}
		w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
		w.Header().Set("Permissions-Policy", "geolocation=(), microphone=(), camera=(), usb=(), payment=()")
		h.ServeHTTP(w, r)
	})
}

func show(w http.ResponseWriter, r *http.Request, name string, p page, status int) {
	if current(r) != nil {
		p.Open = true
		p.Idle = int(idle / time.Second)
	}
	var b bytes.Buffer
	if err := pages.ExecuteTemplate(&b, name, p); err != nil {
		log.Print(err)
		http.Error(w, "error", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.WriteHeader(status)
	b.WriteTo(w)
}

func no(w http.ResponseWriter, r *http.Request) {
	show(w, r, "no", page{}, http.StatusNotFound)
}

func oops(w http.ResponseWriter, r *http.Request, err error) {
	log.Print(err)
	show(w, r, "oops", page{Err: err.Error()}, http.StatusInternalServerError)
}

func go303(w http.ResponseWriter, r *http.Request, to string) {
	http.Redirect(w, r, to, http.StatusSeeOther)
}

func escape(name string) string {
	parts := strings.Split(name, "/")
	for i, p := range parts {
		parts[i] = url.PathEscape(p)
	}
	return strings.Join(parts, "/")
}

func leaf(name string) string {
	return name[strings.LastIndex(name, "/")+1:]
}

func parent(name string) string {
	if i := strings.LastIndex(name, "/"); i >= 0 {
		return name[:i]
	}
	return ""
}

func clean(name string) string {
	name = strings.Trim(strings.TrimSpace(name), "/")
	name = strings.TrimSuffix(name, ".gpg")
	if name == "" || len(name) > 200 || !utf8.ValidString(name) {
		return ""
	}
	for _, p := range strings.Split(name, "/") {
		if p == "" || strings.HasPrefix(p, ".") || p != strings.TrimSpace(p) {
			return ""
		}
		for _, c := range p {
			if unicode.IsControl(c) || c == '\\' || unicode.Is(unicode.Cf, c) {
				return ""
			}
		}
	}
	return name
}

func back(to string) string {
	if !strings.HasPrefix(to, "/") || strings.HasPrefix(to, "//") || strings.ContainsRune(to, '\\') || strings.IndexFunc(to, func(c rune) bool { return c <= ' ' || c == 0x7f || unicode.IsControl(c) || unicode.IsSpace(c) }) >= 0 {
		return "/"
	}
	return to
}

func token() string {
	b := make([]byte, 32)
	rand.Read(b)
	return hex.EncodeToString(b)
}

func digest(t string) string {
	h := sha256.Sum256([]byte(t))
	return hex.EncodeToString(h[:])
}

func wipe(b []byte) {
	for i := range b {
		b[i] = 0
	}
}

func ip(r *http.Request) string {
	return r.Header.Get("X-Real-IP")
}

func end(k string) {
	s := sessions[k]
	wipe(s.pass)
	s.mu.Lock()
	s.facts, s.busy = nil, nil
	s.mu.Unlock()
	delete(sessions, k)
}

func alive(s *session) bool {
	smu.Lock()
	defer smu.Unlock()
	for _, x := range sessions {
		if x == s {
			return true
		}
	}
	return false
}

func tree() (map[string]string, error) {
	out := map[string]string{}
	if head() == "" {
		return out, nil
	}
	ls, err := git(nil, nil, "ls-tree", "-r", "-z", branch)
	if err != nil {
		return nil, err
	}
	for _, l := range strings.Split(string(ls), "\x00") {
		meta, path, ok := strings.Cut(l, "\t")
		f := strings.Fields(meta)
		if n, gpg := strings.CutSuffix(path, ".gpg"); ok && gpg && len(f) == 3 && f[1] == "blob" && clean(n) == n {
			out[n] = f[2]
		}
	}
	return out, nil
}

func learn(s *session, sha string) (fact, error) {
	s.mu.Lock()
	if f, ok := s.facts[sha]; ok {
		s.mu.Unlock()
		return f, nil
	}
	if ch, ok := s.busy[sha]; ok {
		s.mu.Unlock()
		<-ch
		s.mu.Lock()
		f, ok := s.facts[sha]
		s.mu.Unlock()
		if ok {
			return f, nil
		}
		return fact{}, errors.New("can not decrypt")
	}
	ch := make(chan struct{})
	if s.busy != nil {
		s.busy[sha] = ch
	}
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.busy, sha)
		s.mu.Unlock()
		close(ch)
	}()
	data, err := git(nil, nil, "cat-file", "blob", sha)
	if err != nil {
		return fact{}, err
	}
	e, err := reveal(s, data)
	if err != nil {
		return fact{}, err
	}
	mac := hmac.New(sha256.New, pepper)
	mac.Write([]byte(e.Password))
	f := fact{otp: e.OTP, dig: hex.EncodeToString(mac.Sum(nil)), n: utf8.RuneCountInString(e.Password)}
	s.mu.Lock()
	if s.facts != nil {
		s.facts[sha] = f
	}
	s.mu.Unlock()
	hmu.Lock()
	has[sha] = e.OTP != ""
	hmu.Unlock()
	return f, nil
}

func warm(s *session) {
	t, err := tree()
	if err != nil {
		return
	}
	var first, rest []string
	hmu.Lock()
	for _, sha := range t {
		if yes, known := has[sha]; known && !yes {
			rest = append(rest, sha)
		} else {
			first = append(first, sha)
		}
	}
	hmu.Unlock()
	for _, sha := range append(first, rest...) {
		if !alive(s) {
			return
		}
		learn(s, sha)
	}
}

func current(r *http.Request) *session {
	c, err := r.Cookie("pass")
	if err != nil {
		return nil
	}
	smu.Lock()
	defer smu.Unlock()
	k := digest(c.Value)
	s := sessions[k]
	if s == nil {
		return nil
	}
	if s.ip != ip(r) {
		return nil
	}
	now := time.Now()
	if now.Sub(s.seen) > idle || now.Sub(s.made) > life {
		end(k)
		return nil
	}
	s.seen = now
	return s
}

func sweep() {
	for range time.Tick(time.Minute) {
		smu.Lock()
		now := time.Now()
		for k, s := range sessions {
			if now.Sub(s.seen) > idle || now.Sub(s.made) > life {
				end(k)
			}
		}
		smu.Unlock()
	}
}

func begin(w http.ResponseWriter, r *http.Request, pass []byte) *session {
	t := token()
	now := time.Now()
	s := &session{pass: pass, ip: ip(r), seen: now, made: now, facts: map[string]fact{}, busy: map[string]chan struct{}{}}
	smu.Lock()
	sessions[digest(t)] = s
	smu.Unlock()
	go warm(s)
	http.SetCookie(w, &http.Cookie{Name: "pass", Value: t, Path: "/", HttpOnly: true, Secure: r.Header.Get("X-Forwarded-Proto") == "https", SameSite: http.SameSiteStrictMode})
	return s
}

func need(w http.ResponseWriter, r *http.Request) *session {
	s := current(r)
	if s == nil {
		go303(w, r, "/?to="+url.QueryEscape(r.URL.RequestURI()))
	}
	return s
}

func run(name string, in []byte, extra []string, pass []byte, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, name, args...)
	cmd.Env = append(os.Environ(), extra...)
	cmd.Stdin = bytes.NewReader(in)
	var out, errb bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &errb
	if pass != nil {
		pr, pw, err := os.Pipe()
		if err != nil {
			return nil, err
		}
		pw.Write(pass)
		pw.Write([]byte("\n"))
		pw.Close()
		defer pr.Close()
		cmd.ExtraFiles = []*os.File{pr}
	}
	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(errb.String())
		if msg == "" {
			msg = err.Error()
		}
		return nil, fmt.Errorf("%s: %s", name, msg)
	}
	return out.Bytes(), nil
}

func gpg(pass []byte, in []byte, args ...string) ([]byte, error) {
	a := []string{"--batch", "--quiet", "--no-tty", "--no-greeting", "--no-auto-key-retrieve"}
	if pass != nil {
		a = append(a, "--pinentry-mode", "loopback", "--passphrase-fd", "3")
	}
	return run("gpg", in, nil, pass, append(a, args...)...)
}

func git(in []byte, extra []string, args ...string) ([]byte, error) {
	e := append([]string{"GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null", "GIT_LITERAL_PATHSPECS=1", "GIT_AUTHOR_NAME=pass", "GIT_AUTHOR_EMAIL=pass@bin", "GIT_COMMITTER_NAME=pass", "GIT_COMMITTER_EMAIL=pass@bin"}, extra...)
	a := []string{"-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "commit.gpgSign=false", "-c", "log.showSignature=false", "-c", "gpg.program=false", "-c", "core.bare=true", "--git-dir", store}
	return run("git", in, e, nil, append(a, args...)...)
}

func fingerprint() string {
	kmu.Lock()
	defer kmu.Unlock()
	if key != "" {
		return key
	}
	out, err := gpg(nil, nil, "--with-colons", "--list-secret-keys")
	if err != nil {
		return ""
	}
	sec := false
	for _, l := range strings.Split(string(out), "\n") {
		f := strings.Split(l, ":")
		if f[0] == "sec" {
			sec = true
		}
		if f[0] == "fpr" && sec && len(f) > 9 {
			key = f[9]
			break
		}
	}
	return key
}

func check(pass []byte) bool {
	k := fingerprint()
	if k == "" {
		return false
	}
	_, err := gpg(pass, []byte("pass"), "--local-user", k, "--sign", "--output", "-")
	return err == nil
}

func try(r *http.Request, pass []byte) bool {
	gate.Lock()
	defer gate.Unlock()
	if check(pass) {
		return true
	}
	log.Printf("wrong passphrase from %s", ip(r))
	time.Sleep(2 * time.Second)
	return false
}

func head() string {
	out, err := git(nil, nil, "rev-parse", "-q", "--verify", branch+"^{commit}")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func list() ([]string, error) {
	if head() == "" {
		return nil, nil
	}
	out, err := git(nil, nil, "ls-tree", "-r", "-z", "--name-only", branch)
	if err != nil {
		return nil, err
	}
	var all []string
	for _, p := range strings.Split(string(out), "\x00") {
		if n, ok := strings.CutSuffix(p, ".gpg"); ok && clean(n) == n {
			all = append(all, n)
		}
	}
	slices.SortFunc(all, func(a, b string) int { return strings.Compare(strings.ToLower(a), strings.ToLower(b)) })
	return all, nil
}

func blobAt(rev, path string) ([]byte, error) {
	out, err := git(nil, nil, "ls-tree", "-z", rev, "--", path)
	if err != nil {
		return nil, err
	}
	f := strings.Fields(strings.SplitN(string(out), "\t", 2)[0])
	if len(f) != 3 || f[1] != "blob" {
		return nil, fs.ErrNotExist
	}
	return git(nil, nil, "cat-file", "blob", f[2])
}

func blob(path string) ([]byte, error) {
	if head() == "" {
		return nil, fs.ErrNotExist
	}
	return blobAt(branch, path)
}

func recipients(name string) ([]string, error) {
	dir := parent(name)
	for {
		p := ".gpg-id"
		if dir != "" {
			p = dir + "/.gpg-id"
		}
		b, err := blob(p)
		if err == nil {
			var ids []string
			for _, l := range strings.Split(string(b), "\n") {
				if l = strings.TrimSpace(l); l != "" && !strings.HasPrefix(l, "#") {
					ids = append(ids, l)
				}
			}
			if len(ids) > 0 {
				return ids, nil
			}
		}
		if dir == "" {
			if k := fingerprint(); k != "" {
				return []string{k}, nil
			}
			return nil, errors.New("no key")
		}
		dir = parent(dir)
	}
}

func reveal(s *session, data []byte) (entry, error) {
	out, err := gpg(s.pass, data, "--decrypt")
	if err != nil {
		return entry{}, err
	}
	e := parse(string(out))
	wipe(out)
	return e, nil
}

func decrypt(s *session, name string) (entry, error) {
	b, err := blob(name + ".gpg")
	if err != nil {
		return entry{}, err
	}
	e, err := reveal(s, b)
	e.Name = name
	return e, err
}

func encrypt(name string, text string) ([]byte, error) {
	ids, err := recipients(name)
	if err != nil {
		return nil, err
	}
	a := []string{"--encrypt", "--trust-model", "always", "--no-encrypt-to", "--compress-algo", "none", "--output", "-"}
	for _, id := range ids {
		a = append(a, "--recipient", id)
	}
	return gpg(nil, []byte(text), a...)
}

var stale = errors.New("the store changed, try again")

func commit(msg string, put map[string][]byte, drop []string) error {
	wmu.Lock()
	defer wmu.Unlock()
	for range 3 {
		if err := once(msg, put, drop); err != stale {
			return err
		}
	}
	return stale
}

func once(msg string, put map[string][]byte, drop []string) error {
	old := head()
	f, err := os.CreateTemp("", "index")
	if err != nil {
		return err
	}
	f.Close()
	os.Remove(f.Name())
	defer os.Remove(f.Name())
	idx := []string{"GIT_INDEX_FILE=" + f.Name()}
	if old != "" {
		_, err = git(nil, idx, "read-tree", old)
	} else {
		_, err = git(nil, idx, "read-tree", "--empty")
	}
	if err != nil {
		return err
	}
	var info bytes.Buffer
	for _, p := range drop {
		fmt.Fprintf(&info, "0 %s\t%s\x00", zero, p)
	}
	for p, b := range put {
		sha, err := git(b, nil, "hash-object", "-w", "--stdin")
		if err != nil {
			return err
		}
		fmt.Fprintf(&info, "100644 %s\t%s\x00", strings.TrimSpace(string(sha)), p)
	}
	if _, err := git(info.Bytes(), idx, "update-index", "-z", "--index-info"); err != nil {
		return err
	}
	tree, err := git(nil, idx, "write-tree")
	if err != nil {
		return err
	}
	a := []string{"commit-tree", strings.TrimSpace(string(tree)), "-m", msg}
	if old != "" {
		a = append(a, "-p", old)
	}
	sha, err := git(nil, nil, a...)
	if err != nil {
		return err
	}
	was := old
	if was == "" {
		was = zero
	}
	if _, err := git(nil, nil, "update-ref", "-m", msg, branch, strings.TrimSpace(string(sha)), was); err != nil {
		return stale
	}
	return nil
}

func write(name, msg string, e entry) error {
	data, err := encrypt(name, e.text())
	if err != nil {
		return err
	}
	put := map[string][]byte{name + ".gpg": data}
	if _, err := blob(".gpg-id"); errors.Is(err, fs.ErrNotExist) {
		put[".gpg-id"] = []byte(fingerprint() + "\n")
	}
	return commit(msg, put, nil)
}

func parse(s string) entry {
	s = strings.ReplaceAll(s, "\r\n", "\n")
	lines := strings.Split(strings.TrimRight(s, "\n"), "\n")
	e := entry{Password: lines[0]}
	var notes []string
	for _, l := range lines[1:] {
		if m := loginRe.FindStringSubmatch(l); m != nil && e.LoginKey == "" {
			e.LoginKey, e.Login = m[1], m[2]
		} else if m := urlRe.FindStringSubmatch(l); m != nil && e.URLKey == "" {
			e.URLKey, e.URL = m[1], m[2]
		} else if strings.HasPrefix(l, "otpauth://") && e.OTP == "" {
			e.OTP = l
		} else if m := recRe.FindStringSubmatch(l); m != nil && strings.TrimSpace(m[2]) != "" {
			e.Recovery = append(e.Recovery, code{Code: strings.TrimSpace(m[2]), Used: m[1] != ""})
		} else {
			notes = append(notes, l)
		}
	}
	e.Notes = strings.Trim(strings.Join(notes, "\n"), "\n")
	return e
}

func (e entry) text() string {
	var b strings.Builder
	b.WriteString(e.Password + "\n")
	if e.Login != "" {
		b.WriteString(or(e.LoginKey, "login") + ": " + e.Login + "\n")
	}
	if e.URL != "" {
		b.WriteString(or(e.URLKey, "url") + ": " + e.URL + "\n")
	}
	if e.OTP != "" {
		b.WriteString(e.OTP + "\n")
	}
	for _, c := range e.Recovery {
		if c.Used {
			b.WriteString("recovery used: " + c.Code + "\n")
		} else {
			b.WriteString("recovery: " + c.Code + "\n")
		}
	}
	if e.Notes != "" {
		b.WriteString(e.Notes + "\n")
	}
	return b.String()
}

func (e entry) RecoveryText() string {
	var b strings.Builder
	for _, c := range e.Recovery {
		if c.Used {
			b.WriteString("used: ")
		}
		b.WriteString(c.Code + "\n")
	}
	return b.String()
}

func (e entry) Unused() int {
	n := 0
	for _, c := range e.Recovery {
		if !c.Used {
			n++
		}
	}
	return n
}

func readCodes(s string) []code {
	var cs []code
	for _, l := range strings.Split(strings.ReplaceAll(s, ",", "\n"), "\n") {
		l = strings.TrimSpace(l)
		used := false
		if rest, ok := strings.CutPrefix(l, "used:"); ok {
			l, used = strings.TrimSpace(rest), true
		}
		if l != "" {
			cs = append(cs, code{Code: l, Used: used})
		}
	}
	return cs
}

func or(a, b string) string {
	if a != "" {
		return a
	}
	return b
}

func totp(uri string, t time.Time) (string, int, int, error) {
	u, err := url.Parse(uri)
	if err != nil || u.Scheme != "otpauth" {
		return "", 0, 0, errors.New("not a 2fa link")
	}
	if u.Host != "totp" {
		return "", 0, 0, errors.New("only time based codes")
	}
	q := u.Query()
	secret, err := b32.DecodeString(strings.TrimRight(strings.ToUpper(strings.ReplaceAll(q.Get("secret"), " ", "")), "="))
	if err != nil || len(secret) == 0 {
		return "", 0, 0, errors.New("bad secret")
	}
	digits, period := 6, 30
	if d := q.Get("digits"); d != "" {
		if digits, err = strconv.Atoi(d); err != nil || digits < 6 || digits > 10 {
			return "", 0, 0, errors.New("bad digits")
		}
	}
	if p := q.Get("period"); p != "" {
		if period, err = strconv.Atoi(p); err != nil || period < 1 || period > 3600 {
			return "", 0, 0, errors.New("bad period")
		}
	}
	var h func() hash.Hash
	switch strings.ToUpper(or(q.Get("algorithm"), "SHA1")) {
	case "SHA1":
		h = sha1.New
	case "SHA256":
		h = sha256.New
	case "SHA512":
		h = sha512.New
	default:
		return "", 0, 0, errors.New("bad algorithm")
	}
	now := t.Unix()
	var msg [8]byte
	binary.BigEndian.PutUint64(msg[:], uint64(now/int64(period)))
	mac := hmac.New(h, secret)
	mac.Write(msg[:])
	sum := mac.Sum(nil)
	o := sum[len(sum)-1] & 15
	n := uint64(binary.BigEndian.Uint32(sum[o:o+4]) & 0x7fffffff)
	mod := uint64(1)
	for range digits {
		mod *= 10
	}
	return fmt.Sprintf("%0*d", digits, n%mod), period - int(now%int64(period)), period, nil
}

func otpLink(name, in string) (string, error) {
	in = strings.TrimSpace(in)
	if in == "" {
		return "", nil
	}
	if !strings.HasPrefix(in, "otpauth://") {
		s := strings.ToUpper(strings.Join(strings.Fields(in), ""))
		in = "otpauth://totp/" + url.PathEscape(leaf(name)) + "?secret=" + url.QueryEscape(strings.TrimRight(s, "="))
	}
	if strings.ContainsAny(in, "\r\n") {
		return "", errors.New("2fa: bad link")
	}
	if _, _, _, err := totp(in, time.Now()); err != nil {
		return "", fmt.Errorf("2fa: %v", err)
	}
	return in, nil
}

func pick(n int) int {
	v, _ := rand.Int(rand.Reader, big.NewInt(int64(n)))
	return int(v.Int64())
}

func random(n int, sym bool) string {
	set := letters
	if sym {
		set += symbols
	}
	for {
		b := make([]byte, n)
		for i := range b {
			b[i] = set[pick(len(set))]
		}
		s := string(b)
		if strings.ContainsAny(s, "abcdefghijklmnopqrstuvwxyz") && strings.ContainsAny(s, "ABCDEFGHIJKLMNOPQRSTUVWXYZ") && strings.ContainsAny(s, "0123456789") && (!sym || strings.ContainsAny(s, symbols)) {
			return s
		}
	}
}

func phrase(n int) string {
	w := make([]string, n)
	for i := range w {
		w[i] = words[pick(len(words))]
	}
	return strings.Join(w, "-")
}

func decode(f io.Reader) (string, error) {
	dmu.Lock()
	defer dmu.Unlock()
	data, err := io.ReadAll(io.LimitReader(f, 12<<20))
	if err != nil {
		return "", err
	}
	cfg, _, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return "", errors.New("qr: not a png, jpeg or gif")
	}
	if cfg.Width <= 0 || cfg.Height <= 0 || cfg.Width*cfg.Height > 25_000_000 {
		return "", errors.New("qr: image too large")
	}
	img, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		return "", errors.New("qr: can not read the image")
	}
	b := img.Bounds()
	var pgm bytes.Buffer
	fmt.Fprintf(&pgm, "P5\n%d %d\n255\n", b.Dx(), b.Dy())
	for y := b.Min.Y; y < b.Max.Y; y++ {
		for x := b.Min.X; x < b.Max.X; x++ {
			r, g, bl, _ := img.At(x, y).RGBA()
			pgm.WriteByte(byte((19595*r + 38470*g + 7471*bl + 1<<15) >> 24))
		}
	}
	tmp, err := os.CreateTemp("", "qr")
	if err != nil {
		return "", err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(pgm.Bytes())
	tmp.Close()
	if err != nil {
		return "", err
	}
	out, err := run("zbarimg", nil, nil, nil, "-q", "--raw", "-Sdisable", "-Sqrcode.enable", "pgm:"+tmp.Name())
	if err != nil {
		return "", errors.New("qr: no code found")
	}
	for _, l := range strings.Split(string(out), "\n") {
		if strings.HasPrefix(l, "otpauth://") {
			return strings.TrimSpace(l), nil
		}
		if strings.HasPrefix(l, "otpauth-migration://") {
			return "", errors.New("qr: export one account at a time")
		}
	}
	return "", errors.New("qr: not a 2fa code")
}

func home(w http.ResponseWriter, r *http.Request) {
	if fingerprint() == "" {
		show(w, r, "setup", page{}, http.StatusOK)
		return
	}
	if current(r) == nil {
		show(w, r, "unlock", page{To: back(r.URL.Query().Get("to"))}, http.StatusOK)
		return
	}
	all, err := list()
	if err != nil {
		oops(w, r, err)
		return
	}
	p := page{All: all, Q: strings.TrimSpace(r.URL.Query().Get("q"))}
	if d := clean(r.URL.Query().Get("deleted")); d != "" && !slices.Contains(all, d) {
		p.Deleted = d
	}
	if p.Q != "" {
		var hit []string
		lq := strings.ToLower(p.Q)
		for _, n := range all {
			if strings.Contains(strings.ToLower(n), lq) {
				hit = append(hit, n)
			}
		}
		p.All = hit
		if n := clean(p.Q); n != "" && !slices.Contains(all, n) {
			p.New = n
		}
	}
	show(w, r, "home", p, http.StatusOK)
}

func setup(w http.ResponseWriter, r *http.Request) {
	gate.Lock()
	defer gate.Unlock()
	if fingerprint() != "" {
		go303(w, r, "/")
		return
	}
	pass, again := r.PostFormValue("passphrase"), r.PostFormValue("again")
	fail := func(msg string) { show(w, r, "setup", page{Err: msg}, http.StatusBadRequest) }
	switch {
	case utf8.RuneCountInString(pass) < 12:
		fail("at least 12 characters")
		return
	case pass != again:
		fail("they differ")
		return
	case strings.ContainsAny(pass, "\r\n"):
		fail("one line only")
		return
	}
	if _, err := gpg([]byte(pass), nil, "--quick-generate-key", "pass", "ed25519", "cert", "never"); err != nil {
		oops(w, r, err)
		return
	}
	kmu.Lock()
	key = ""
	kmu.Unlock()
	k := fingerprint()
	for _, sub := range [][]string{{"ed25519", "sign"}, {"cv25519", "encr"}} {
		if _, err := gpg([]byte(pass), nil, "--quick-add-key", k, sub[0], sub[1], "never"); err != nil {
			oops(w, r, err)
			return
		}
	}
	if _, err := blob(".gpg-id"); err != nil {
		if err := commit("init", map[string][]byte{".gpg-id": []byte(k + "\n")}, nil); err != nil {
			oops(w, r, err)
			return
		}
	}
	log.Printf("made key %s from %s", k, ip(r))
	begin(w, r, []byte(pass))
	go303(w, r, "/")
}

func unlock(w http.ResponseWriter, r *http.Request) {
	to := back(r.PostFormValue("to"))
	pass := []byte(r.PostFormValue("passphrase"))
	if len(pass) == 0 || bytes.ContainsAny(pass, "\r\n") || !try(r, pass) {
		show(w, r, "unlock", page{To: to, Err: "wrong"}, http.StatusForbidden)
		return
	}
	begin(w, r, pass)
	go303(w, r, to)
}

func lock(w http.ResponseWriter, r *http.Request) {
	if c, err := r.Cookie("pass"); err == nil {
		smu.Lock()
		if sessions[digest(c.Value)] != nil {
			end(digest(c.Value))
		}
		smu.Unlock()
	}
	http.SetCookie(w, &http.Cookie{Name: "pass", Value: "", Path: "/", MaxAge: -1, HttpOnly: true, SameSite: http.SameSiteStrictMode})
	go303(w, r, "/")
}

func export(w http.ResponseWriter, r *http.Request) {
	s := need(w, r)
	if s == nil {
		return
	}
	out, err := gpg(s.pass, nil, "--armor", "--export-secret-keys", fingerprint())
	if err != nil {
		oops(w, r, err)
		return
	}
	w.Header().Set("Content-Type", "application/pgp-keys")
	w.Header().Set("Content-Disposition", `attachment; filename="pass.asc"`)
	w.Write(out)
}

func gen(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	if current(r) == nil {
		http.Error(w, "locked", http.StatusUnauthorized)
		return
	}
	q := r.URL.Query()
	n, _ := strconv.Atoi(q.Get("n"))
	if q.Get("kind") == "words" && len(words) > 0 {
		io.WriteString(w, phrase(min(max(n, 3), 12)))
		return
	}
	io.WriteString(w, random(min(max(n, 8), 128), q.Get("sym") == "1"))
}

func named(w http.ResponseWriter, r *http.Request) string {
	n := clean(r.PathValue("name"))
	if n == "" {
		no(w, r)
	}
	return n
}

func load(w http.ResponseWriter, r *http.Request) (*session, entry, bool) {
	s := need(w, r)
	if s == nil {
		return nil, entry{}, false
	}
	n := named(w, r)
	if n == "" {
		return nil, entry{}, false
	}
	e, err := decrypt(s, n)
	if errors.Is(err, fs.ErrNotExist) {
		no(w, r)
		return nil, entry{}, false
	}
	if err != nil {
		oops(w, r, err)
		return nil, entry{}, false
	}
	return s, e, true
}

func view(w http.ResponseWriter, r *http.Request) {
	_, e, ok := load(w, r)
	if !ok {
		return
	}
	p := page{E: e}
	if e.URL != "" {
		p.Link = e.URL
		if !strings.Contains(e.URL, "://") {
			p.Link = "https://" + e.URL
		}
		if u, err := url.Parse(p.Link); err != nil || (u.Scheme != "http" && u.Scheme != "https") {
			p.Link = ""
		}
	}
	if e.OTP != "" {
		c, left, _, err := totp(e.OTP, time.Now())
		if err != nil {
			p.Err = err.Error()
		}
		p.Code, p.Left = c, left
	}
	show(w, r, "view", p, http.StatusOK)
}

func versions(path string) [][2]string {
	var out [][2]string
	rev := branch
	for len(out) < 30 {
		lines, err := git(nil, nil, "log", "--format=%H %ct", "-n", strconv.Itoa(30-len(out)), rev, "--", path)
		if err != nil {
			break
		}
		var last string
		for _, l := range strings.Split(strings.TrimSpace(string(lines)), "\n") {
			if f := strings.Fields(l); len(f) == 2 {
				out = append(out, [2]string{f[0] + " " + f[1], path})
				last = f[0]
			}
		}
		if last == "" {
			break
		}
		diff, err := git(nil, nil, "diff-tree", "-r", "-z", "--root", "--no-commit-id", "--no-renames", "--name-status", last)
		if err != nil {
			break
		}
		parts := strings.Split(strings.TrimRight(string(diff), "\x00"), "\x00")
		added, gone := false, []string{}
		for i := 0; i+1 < len(parts); i += 2 {
			switch {
			case parts[i] == "A" && parts[i+1] == path:
				added = true
			case parts[i] == "D" && strings.HasSuffix(parts[i+1], ".gpg"):
				gone = append(gone, parts[i+1])
			}
		}
		if !added || len(gone) != 1 {
			break
		}
		path, rev = gone[0], last+"^"
	}
	return out
}

func history(w http.ResponseWriter, r *http.Request) {
	s, e, ok := load(w, r)
	if !ok {
		return
	}
	var rows []row
	for _, v := range versions(e.Name + ".gpg") {
		f := strings.Fields(v[0])
		data, err := blobAt(f[0], v[1])
		if err != nil {
			continue
		}
		old, err := reveal(s, data)
		if err != nil {
			rows = append(rows, row{When: when(f[1]), Name: "can not decrypt"})
			continue
		}
		if len(rows) > 0 && rows[len(rows)-1].Password == old.Password {
			rows[len(rows)-1].When = when(f[1])
			continue
		}
		rows = append(rows, row{When: when(f[1]), Password: old.Password})
	}
	show(w, r, "history", page{E: entry{Name: e.Name}, Rows: rows}, http.StatusOK)
}

func when(unix string) string {
	n, _ := strconv.ParseInt(unix, 10, 64)
	return time.Unix(n, 0).Format("2006-01-02 15:04")
}

func picture(w http.ResponseWriter, r *http.Request) {
	s := current(r)
	n := clean(r.PathValue("name"))
	if s == nil || n == "" {
		http.Error(w, "no.", http.StatusNotFound)
		return
	}
	e, err := decrypt(s, n)
	if err != nil || e.OTP == "" {
		http.Error(w, "no.", http.StatusNotFound)
		return
	}
	out, err := run("qrencode", []byte(e.OTP), nil, nil, "-t", "SVG", "--svg-path", "-m", "2", "-o", "-")
	if err != nil {
		oops(w, r, err)
		return
	}
	w.Header().Set("Content-Type", "image/svg+xml")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; sandbox")
	w.Write(out)
}

func otp(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	s := current(r)
	if s == nil {
		w.WriteHeader(http.StatusUnauthorized)
		w.Write([]byte("{}"))
		return
	}
	n := clean(r.PathValue("name"))
	e, err := decrypt(s, n)
	if n == "" || err != nil || e.OTP == "" {
		w.WriteHeader(http.StatusNotFound)
		w.Write([]byte("{}"))
		return
	}
	c, left, _, err := totp(e.OTP, time.Now())
	if err != nil {
		w.WriteHeader(http.StatusNotFound)
		w.Write([]byte("{}"))
		return
	}
	json.NewEncoder(w).Encode(map[string]any{"code": c, "left": left})
}

func twofa(s *session) ([]row, error) {
	all, err := list()
	if err != nil {
		return nil, err
	}
	t, err := tree()
	if err != nil {
		return nil, err
	}
	var rows []row
	now := time.Now()
	for _, name := range all {
		hmu.Lock()
		yes, known := has[t[name]]
		hmu.Unlock()
		if known && !yes {
			continue
		}
		f, err := learn(s, t[name])
		if err != nil || f.otp == "" {
			continue
		}
		if c, left, _, err := totp(f.otp, now); err == nil {
			rows = append(rows, row{Name: name, Code: c, Left: left})
		}
	}
	return rows, nil
}

func codes(w http.ResponseWriter, r *http.Request) {
	s := need(w, r)
	if s == nil {
		return
	}
	rows, err := twofa(s)
	if err != nil {
		oops(w, r, err)
		return
	}
	show(w, r, "codes", page{Rows: rows}, http.StatusOK)
}

func codesJSON(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	s := current(r)
	if s == nil {
		w.WriteHeader(http.StatusUnauthorized)
		w.Write([]byte("[]"))
		return
	}
	rows, err := twofa(s)
	if err != nil {
		w.WriteHeader(http.StatusInternalServerError)
		w.Write([]byte("[]"))
		return
	}
	out := make([]map[string]any, len(rows))
	for i, x := range rows {
		out[i] = map[string]any{"name": x.Name, "code": x.Code, "left": x.Left}
	}
	json.NewEncoder(w).Encode(out)
}

func audit(w http.ResponseWriter, r *http.Request) {
	s := need(w, r)
	if s == nil {
		return
	}
	all, err := list()
	if err != nil {
		oops(w, r, err)
		return
	}
	t, err := tree()
	if err != nil {
		oops(w, r, err)
		return
	}
	p := page{}
	same := map[string][]string{}
	var order []string
	for _, name := range all {
		f, err := learn(s, t[name])
		if err != nil {
			p.Broken = append(p.Broken, name)
			continue
		}
		if f.n == 0 {
			continue
		}
		if f.n < 12 {
			p.Short = append(p.Short, name)
		}
		if same[f.dig] == nil {
			order = append(order, f.dig)
		}
		same[f.dig] = append(same[f.dig], name)
	}
	for _, k := range order {
		if len(same[k]) > 1 {
			p.Reused = append(p.Reused, same[k])
		}
	}
	p.Left = len(all)
	show(w, r, "check", p, http.StatusOK)
}

func edit(w http.ResponseWriter, r *http.Request) {
	if r.PathValue("name") == "" {
		if need(w, r) != nil {
			show(w, r, "edit", page{}, http.StatusOK)
		}
		return
	}
	s := need(w, r)
	if s == nil {
		return
	}
	n := named(w, r)
	if n == "" {
		return
	}
	e, err := decrypt(s, n)
	if errors.Is(err, fs.ErrNotExist) {
		show(w, r, "edit", page{E: entry{Name: n}}, http.StatusOK)
		return
	}
	if err != nil {
		oops(w, r, err)
		return
	}
	show(w, r, "edit", page{E: e, Was: n}, http.StatusOK)
}

func save(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 13<<20)
	if err := r.ParseMultipartForm(1 << 20); err != nil && !errors.Is(err, http.ErrNotMultipart) {
		show(w, r, "edit", page{Err: "too large"}, http.StatusRequestEntityTooLarge)
		return
	}
	was := ""
	if r.PathValue("name") != "" {
		if was = named(w, r); was == "" {
			return
		}
	}
	f := r.PostFormValue
	e := entry{Name: strings.TrimSpace(f("name")), Password: f("password"), Login: strings.TrimSpace(f("login")), LoginKey: f("lk"), URL: strings.TrimSpace(f("url")), URLKey: f("uk"), Notes: strings.Trim(strings.ReplaceAll(f("notes"), "\r\n", "\n"), "\n"), Recovery: readCodes(f("recovery"))}
	if !loginRe.MatchString(e.LoginKey + ":") {
		e.LoginKey = ""
	}
	if !urlRe.MatchString(e.URLKey + ":") {
		e.URLKey = ""
	}
	p := page{E: e, Was: was}
	p.E.OTP = f("otp")
	fail := func(msg string) {
		p.Err = msg
		show(w, r, "edit", p, http.StatusBadRequest)
	}
	s := current(r)
	if s == nil {
		pass := []byte(f("passphrase"))
		if len(pass) == 0 || !try(r, pass) {
			p.Locked = true
			if len(pass) > 0 {
				fail("wrong")
				return
			}
			show(w, r, "edit", p, http.StatusForbidden)
			return
		}
		s = begin(w, r, pass)
	}
	name := clean(e.Name)
	if name == "" {
		fail("bad name")
		return
	}
	e.Name = name
	if strings.ContainsAny(e.Password+e.Login+e.URL, "\r\n") {
		fail("one line only")
		return
	}
	if file, _, err := r.FormFile("qr"); err == nil {
		link, err := decode(file)
		file.Close()
		if err != nil {
			fail(err.Error())
			return
		}
		p.E.OTP = link
	}
	link, err := otpLink(name, p.E.OTP)
	if err != nil {
		fail(err.Error())
		return
	}
	e.OTP = link
	if e.Password == "" {
		e.Password = random(24, false)
	}
	all, err := list()
	if err != nil {
		oops(w, r, err)
		return
	}
	if name != was && slices.Contains(all, name) {
		fail("name taken")
		return
	}
	if was != "" && name == was {
		if old, err := decrypt(s, was); err == nil && old.text() == e.text() {
			go303(w, r, "/p/"+escape(name))
			return
		}
	}
	data, err := encrypt(name, e.text())
	if err != nil {
		oops(w, r, err)
		return
	}
	put := map[string][]byte{name + ".gpg": data}
	if _, err := blob(".gpg-id"); errors.Is(err, fs.ErrNotExist) {
		put[".gpg-id"] = []byte(fingerprint() + "\n")
	}
	var drop []string
	msg := "edit " + name
	switch {
	case was == "":
		msg = "add " + name
	case was != name:
		msg = "rename " + was + " to " + name
		drop = append(drop, was+".gpg")
	}
	if err := commit(msg, put, drop); err != nil {
		fail(err.Error())
		return
	}
	go303(w, r, "/p/"+escape(name))
}

func ask(w http.ResponseWriter, r *http.Request) {
	_, e, ok := load(w, r)
	if !ok {
		return
	}
	show(w, r, "ask", page{E: entry{Name: e.Name}}, http.StatusOK)
}

func remove(w http.ResponseWriter, r *http.Request) {
	if need(w, r) == nil {
		return
	}
	n := named(w, r)
	if n == "" {
		return
	}
	all, err := list()
	if err != nil {
		oops(w, r, err)
		return
	}
	if !slices.Contains(all, n) {
		no(w, r)
		return
	}
	if err := commit("remove "+n, nil, []string{n + ".gpg"}); err != nil {
		oops(w, r, err)
		return
	}
	go303(w, r, "/?deleted="+url.QueryEscape(n))
}

func restore(w http.ResponseWriter, r *http.Request) {
	if need(w, r) == nil {
		return
	}
	n := named(w, r)
	if n == "" {
		return
	}
	all, err := list()
	if err != nil {
		oops(w, r, err)
		return
	}
	if slices.Contains(all, n) {
		go303(w, r, "/p/"+escape(n))
		return
	}
	out, err := git(nil, nil, "log", "-1", "--format=%H", branch, "--", n+".gpg")
	gone := strings.TrimSpace(string(out))
	if err != nil || gone == "" {
		no(w, r)
		return
	}
	data, err := blobAt(gone+"^", n+".gpg")
	if err != nil {
		no(w, r)
		return
	}
	if err := commit("restore "+n, map[string][]byte{n + ".gpg": data}, nil); err != nil {
		oops(w, r, err)
		return
	}
	go303(w, r, "/p/"+escape(n))
}

func mark(w http.ResponseWriter, r *http.Request) {
	_, e, ok := load(w, r)
	if !ok {
		return
	}
	at, c, _ := strings.Cut(r.PostFormValue("i"), ":")
	i, err := strconv.Atoi(at)
	if err != nil || i < 0 || i >= len(e.Recovery) || e.Recovery[i].Code != c {
		go303(w, r, "/p/"+escape(e.Name))
		return
	}
	e.Recovery[i].Used = !e.Recovery[i].Used
	msg := "use a recovery code of " + e.Name
	if !e.Recovery[i].Used {
		msg = "unuse a recovery code of " + e.Name
	}
	if err := write(e.Name, msg, e); err != nil {
		oops(w, r, err)
		return
	}
	go303(w, r, "/p/"+escape(e.Name)+"#recovery")
}

func scan(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	if current(r) == nil {
		http.Error(w, "locked", http.StatusUnauthorized)
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 13<<20)
	link, err := decode(r.Body)
	if err != nil {
		http.Error(w, err.Error(), http.StatusUnprocessableEntity)
		return
	}
	io.WriteString(w, link)
}
