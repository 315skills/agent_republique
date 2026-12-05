package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNativeToolLoop(t *testing.T) {
	calls := 0
	model := &bridgeModel{channel: &channel{limit: 2}, direct: func(_ context.Context, history []wireMessage, tools []wireTool) (*wireMessage, error) {
		calls++
		if calls == 1 {
			if len(tools) == 0 {
				t.Fatal("native tool definitions missing")
			}
			var answer wireMessage
			err := json.Unmarshal([]byte(`{"role":"assistant","tool_calls":[{"id":"task","type":"function","function":{"name":"create_task","arguments":"{\"title\":\"Review draft\"}"}}]}`), &answer)
			return &answer, err
		}
		if len(tools) != 0 || history[len(history)-1].ToolCallID != "task" || !strings.Contains(history[len(history)-1].Content, "Review draft") {
			t.Fatalf("tool result or final request missing: %+v", history)
		}
		return &wireMessage{Role: "assistant", Content: `{"text":"added"}`}, nil
	}}
	result, err := runAgent(context.Background(), input{Instruction: "Reply in JSON", Prompt: "Create a task", AllowTasks: true, MaxCalls: 2}, model)
	if err != nil || len(result.Changes) != 1 || result.Changes[0].Title != "Review draft" {
		t.Fatalf("%+v %v", result, err)
	}
}

func TestDeepSeekAttachmentAndToolRequests(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer fixture" {
			t.Error("missing provider credential")
		}
		switch r.URL.Path {
		case "/files", "/v1/tools/ocr":
			if err := r.ParseMultipartForm(1024 * 1024); err != nil {
				t.Error(err)
				w.WriteHeader(400)
				return
			}
			file, header, err := r.FormFile("file")
			if err != nil {
				t.Error(err)
				w.WriteHeader(400)
				return
			}
			data, _ := io.ReadAll(file)
			_ = file.Close()
			if header.Filename != "test.pdf" || string(data) != "fixture" || r.FormValue("purpose") == "" {
				t.Error("incorrect multipart payload")
			}
			if r.URL.Path == "/files" {
				fmt.Fprint(w, `{"id":"file-api-fixture"}`)
			} else {
				fmt.Fprint(w, `{"pages":[{"text":"one"},{"text":"two"}]}`)
			}
		case "/v1/tools/search":
			var request searchInput
			if err := json.NewDecoder(r.Body).Decode(&request); err != nil || request.Query != "fixture" {
				t.Error("incorrect search request")
			}
			fmt.Fprint(w, `{"results":[]}`)
		case "/v1/tools/fetch":
			var request fetchInput
			if err := json.NewDecoder(r.Body).Decode(&request); err != nil || request.URL != "https://example.com/a" {
				t.Error("incorrect fetch request")
			}
			fmt.Fprint(w, `{"title":"fixture","content":"# Fixture"}`)
		default:
			w.WriteHeader(404)
		}
	}))
	defer server.Close()
	provider := deepSeek{client: server.Client(), base: server.URL, credential: "fixture"}
	path := filepath.Join(t.TempDir(), "test.pdf")
	if err := os.WriteFile(path, []byte("fixture"), 0600); err != nil {
		t.Fatal(err)
	}
	for mode, want := range map[string]string{"files": "file-api-fixture", "ocr": "one\n\ntwo"} {
		got, err := provider.attach(context.Background(), path, mode)
		if err != nil || got != want {
			t.Fatalf("%s: %q %v", mode, got, err)
		}
	}
	tRunner := turnRunner{society: &societyDocument{}, provider: func(connection, string) (deepSeek, error) { return provider, nil }}
	tRunner.society.plugins.Features = []string{"search", "fetch", "vision", "files"}
	tools, err := tRunner.providerTools(member{}, "read file-api-fixture")
	if err != nil || len(tools) != 4 {
		t.Fatalf("%v %v", tools, err)
	}
	if _, err := tools[0].invoke(context.Background(), `{"query":"fixture"}`); err != nil {
		t.Fatal(err)
	}
	if _, err := tools[1].invoke(context.Background(), `{"url":"https://example.com/a"}`); err != nil {
		t.Fatal(err)
	}
	if _, err := tools[2].invoke(context.Background(), `{"reference":"file-api-other","question":"read"}`); err == nil {
		t.Fatal("tool accepted a file ID absent from the message")
	}
	msg, err := json.Marshal(wireMessage{Role: "user", Parts: []map[string]any{{"type": "file", "file_id": "file-api-fixture"}}})
	if err != nil || !strings.Contains(string(msg), `"content":[{`) {
		t.Fatalf("%s %v", msg, err)
	}
}

func TestBrowserGrantFromMessage(t *testing.T) {
	document := &societyDocument{plugins: plugins{Playwright: true, Origin: "https://old.example.com", Interact: true}}
	if result := turnBrowser(document, message{Text: "check https://example.com/a"}); result == nil || result.origin != "https://example.com" || document.plugins.Interact {
		t.Fatal("ordinary browsing must get a fresh read-only grant")
	}
	if result := turnBrowser(document, message{Text: "/browse https://example.com/a"}); result == nil || !document.plugins.Interact {
		t.Fatal("explicit interaction was not enabled")
	}
	for _, source := range []message{{Text: "https://127.0.0.1"}, {Text: "https://localhost"}, {Text: "https://user@example.com"}, {RecipientID: "private", Text: "https://example.com"}} {
		if result := turnBrowser(document, source); result != nil {
			t.Fatalf("unexpected browser grant for %+v", source)
		}
	}
}
