package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type plugins struct {
	Features   []string `json:"features,omitempty"`
	Playwright bool     `json:"playwright"`
	AgentID    string   `json:"agentID,omitempty"`
	Origin     string   `json:"origin,omitempty"`
	Interact   bool     `json:"interact"`
}

func (p plugins) Has(feature string) bool {
	for _, item := range p.Features {
		if item == feature {
			return true
		}
	}
	return false
}

func (p plugins) allowed(agent string) bool {
	return p.Playwright && agent != "" && agent == p.AgentID && p.Origin != ""
}

var httpsLink = regexp.MustCompile(`https://[^\s<>"\x60]+`)

func turnBrowser(s *societyDocument, source message) *browserSession {
	if !s.plugins.Playwright || source.RecipientID != "" {
		return nil
	}
	// These fields are scoped to this run. The stored plugin settings live in s.civic.
	s.plugins.AgentID = ""
	s.plugins.Origin = ""
	fields := strings.Fields(source.Text)
	s.plugins.Interact = len(fields) > 0 && fields[0] == "/browse"
	for _, raw := range httpsLink.FindAllString(source.Text, -1) {
		u, err := url.Parse(strings.TrimRight(raw, ").,;!?]}"))
		if err != nil || u.User != nil {
			continue
		}
		origin, err := browserOrigin("https://" + u.Host)
		if err != nil {
			continue
		}
		s.plugins.Origin = origin
		return &browserSession{origin: origin, remaining: 8}
	}
	return nil
}

const managedMCPVersion = "0.0.86"

func playwrightDirectory() (string, error) {
	if path := os.Getenv("AGENT_REPUBLIQUE_PLAYWRIGHT_DIR"); path != "" {
		return filepath.Abs(path)
	}
	db, err := defaultDatabase()
	if err != nil {
		return "", err
	}
	return filepath.Join(filepath.Dir(db), "Plugins", "Playwright"), nil
}

var publicHostname = regexp.MustCompile(`^[a-z0-9.-]+[a-z]$`)

func browserOrigin(raw string) (string, error) {
	origin, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || origin.Scheme != "https" || origin.Hostname() == "" || origin.User != nil ||
		(origin.Path != "" && origin.Path != "/") || origin.RawQuery != "" || origin.Fragment != "" {
		return "", errors.New("Enter an HTTPS origin like https://example.com.")
	}
	host := strings.ToLower(strings.TrimSuffix(origin.Hostname(), "."))
	if !strings.Contains(host, ".") || !publicHostname.MatchString(host) || net.ParseIP(host) != nil || strings.HasSuffix(host, ".local") ||
		strings.HasSuffix(host, ".localhost") || strings.HasSuffix(host, ".internal") {
		return "", errors.New("Choose a public HTTPS hostname.")
	}
	return "https://" + strings.ToLower(origin.Host), nil
}

type browserSession struct {
	origin    string
	active    *mcp.ClientSession
	remaining int
	audit     func(string) error
}

func (b *browserSession) connect(ctx context.Context) error {
	if b.active != nil {
		return nil
	}
	root, err := playwrightDirectory()
	if err != nil {
		return err
	}
	entry := filepath.Join(root, "client", "node_modules", "@playwright", "mcp", "cli.js")
	marker := filepath.Join(filepath.Dir(entry), "package.json")
	data, err := os.ReadFile(marker)
	var metadata struct {
		Version string `json:"version"`
	}
	if err != nil || json.Unmarshal(data, &metadata) != nil || metadata.Version != managedMCPVersion {
		return errors.New("Playwright MCP " + managedMCPVersion + " is not installed. Run install-playwright.sh from the project.")
	}
	binary := filepath.Join(root, "node", "bin", "node")
	if runtime.GOOS == "windows" {
		binary = filepath.Join(root, "node", "node.exe")
	}
	if _, err = os.Stat(binary); err != nil {
		binary, err = exec.LookPath("node")
		if err != nil {
			return errors.New("Node.js is missing. Run install-playwright.sh from the project.")
		}
	}
	args := []string{entry, "--headless", "--isolated", "--browser", "chromium", "--allowed-origins", b.origin}
	executable := "chrome-headless-shell"
	if runtime.GOOS == "windows" {
		executable += ".exe"
	}
	if candidates, _ := filepath.Glob(filepath.Join(root, "browsers", "chromium_headless_shell-*", "*",
		executable)); len(candidates) == 1 {
		args = append(args, "--executable-path", candidates[0])
	}
	process := exec.Command(binary, args...)
	process.Dir = root
	for _, key := range []string{"HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "PATH", "SYSTEMROOT", "SystemRoot", "TMP", "TEMP", "TMPDIR", "DISPLAY", "XDG_RUNTIME_DIR"} {
		if value, ok := os.LookupEnv(key); ok {
			process.Env = append(process.Env, key+"="+value)
		}
	}
	process.Env = append(process.Env, "PLAYWRIGHT_BROWSERS_PATH="+filepath.Join(root, "browsers"))
	client := mcp.NewClient(&mcp.Implementation{Name: "agent-republique", Version: "1.0.0"}, nil)
	session, err := client.Connect(ctx, &mcp.CommandTransport{Command: process}, nil)
	if err != nil {
		return fmt.Errorf("Playwright MCP could not start: %w", err)
	}
	b.active = session
	return nil
}

func (b *browserSession) close() {
	if b.active != nil {
		_ = b.active.Close()
	}
}

var observedPage = regexp.MustCompile(`(?m)^- Page URL: (\S+)`)

func (b *browserSession) call(ctx context.Context, name string, args map[string]any) (string, error) {
	if b.remaining <= 0 {
		return "This turn has used its browser action limit.", nil
	}
	ctx, cancel := context.WithTimeout(ctx, 35*time.Second)
	defer cancel()
	if err := b.connect(ctx); err != nil {
		return err.Error(), nil
	}
	b.remaining--
	result, err := b.active.CallTool(ctx, &mcp.CallToolParams{Name: "browser_" + name, Arguments: args})
	if err != nil {
		return "Playwright MCP: " + err.Error(), nil
	}
	if result == nil {
		return "Playwright returned no result.", nil
	}
	var text []string
	for _, content := range result.Content {
		if part, ok := content.(*mcp.TextContent); ok {
			text = append(text, part.Text)
		}
	}
	combined := strings.Join(text, "\n")
	for _, match := range observedPage.FindAllStringSubmatch(combined, -1) {
		location, err := url.Parse(match[1])
		if err != nil || (location.String() != "about:blank" &&
			(location.Scheme != "https" || "https://"+strings.ToLower(location.Host) != b.origin)) {
			b.close()
			b.active = nil
			return "The browser left the approved origin. Its isolated session was closed.", nil
		}
	}
	if !result.IsError && b.audit != nil {
		if err := b.audit(name); err != nil {
			return "", err
		}
	}
	return limitText(combined, 12000), nil
}

type navigateArgs struct {
	URL string `json:"url" jsonschema:"HTTPS address within the allowed origin"`
}
type browserClickArgs struct {
	Ref     string `json:"ref" jsonschema:"Element reference from the latest browser snapshot"`
	Element string `json:"element" jsonschema:"Human-readable element name"`
}
type browserTypeArgs struct {
	Ref     string `json:"ref" jsonschema:"Element reference from the latest browser snapshot"`
	Element string `json:"element" jsonschema:"Human-readable field name"`
	Text    string `json:"text" jsonschema:"Text to type into the field"`
}

func (b *browserSession) tools(interact bool) ([]agentTool, error) {
	var list []agentTool
	if err := infer("browser_navigate", "Open a page on "+b.origin+" in the isolated browser.", func(ctx context.Context, in navigateArgs) (string, error) {
		u, err := url.Parse(in.URL)
		if err != nil || u.User != nil || u.Scheme != "https" || "https://"+strings.ToLower(u.Host) != b.origin {
			return "This URL is outside the allowed origin.", nil
		}
		return b.call(ctx, "navigate", map[string]any{"url": u.String()})
	}, &list); err != nil {
		return nil, err
	}
	if err := infer("browser_snapshot", "Read the isolated browser's page and the references of its accessible elements.", func(ctx context.Context, _ struct{}) (string, error) {
		return b.call(ctx, "snapshot", map[string]any{})
	}, &list); err != nil {
		return nil, err
	}
	if !interact {
		return list, nil
	}
	if err := infer("browser_click", "Click an element from the latest browser snapshot when the user requested the action.", func(ctx context.Context, in browserClickArgs) (string, error) {
		return b.call(ctx, "click", map[string]any{"ref": in.Ref, "element": in.Element})
	}, &list); err != nil {
		return nil, err
	}
	if err := infer("browser_type", "Type text into a field from the latest browser snapshot without submitting it.", func(ctx context.Context, in browserTypeArgs) (string, error) {
		return b.call(ctx, "type", map[string]any{"ref": in.Ref, "element": in.Element, "text": in.Text, "submit": false})
	}, &list); err != nil {
		return nil, err
	}
	return list, nil
}

func probePlaywright(ctx context.Context, origin string) (outbound, error) {
	begin := outbound{Type: "result", Version: protocolVersion}
	origin, err := browserOrigin(origin)
	if err != nil {
		return begin, err
	}
	browser := browserSession{origin: origin, remaining: 1}
	defer browser.close()
	ctx, cancel := context.WithTimeout(ctx, 35*time.Second)
	defer cancel()
	if err := browser.connect(ctx); err != nil {
		return begin, err
	}
	result, err := browser.active.CallTool(ctx, &mcp.CallToolParams{Name: "browser_snapshot", Arguments: map[string]any{}})
	if err != nil {
		return begin, err
	}
	if result == nil || result.IsError {
		if result != nil {
			for _, content := range result.Content {
				if text, ok := content.(*mcp.TextContent); ok {
					return begin, errors.New(limitText(text.Text, 1000))
				}
			}
		}
		return begin, errors.New("Playwright could not open the isolated Chromium session.")
	}
	begin.Text = origin
	return begin, nil
}
