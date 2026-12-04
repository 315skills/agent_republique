package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/cloudwego/eino/schema"
)

func TestDeepSeekTransport(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer fixture" {
			t.Error("authorization missing")
			w.WriteHeader(401)
			return
		}
		switch r.URL.Path {
		case "/models":
			io.WriteString(w, `{"data":[{"id":"z"},{"id":"a"},{"id":"z"}]}`)
		case "/chat/completions":
			var body map[string]any
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Error(err)
			}
			if body["model"] != "fixture-model" || body["tool_choice"] != "auto" ||
				body["thinking"].(map[string]any)["type"] != "disabled" {
				t.Error("incomplete tool request")
			}
			io.WriteString(w, `{"choices":[{"message":{"role":"assistant","content":null,"tool_calls":[{"id":"tool-1","type":"function","function":{"name":"recall","arguments":"{}"}}]}}],"usage":{"prompt_tokens":12,"completion_tokens":3,"prompt_tokens_details":{"cached_tokens":2}}}`)
		default:
			w.WriteHeader(402)
		}
	}))
	defer server.Close()
	d := deepSeek{client: server.Client(), base: server.URL, credential: "fixture", model: "fixture-model"}
	ids, err := d.models(context.Background())
	if err != nil || strings.Join(ids, ",") != "a,z" {
		t.Fatalf("models: %v, %v", ids, err)
	}
	msg, usage, err := d.completion(context.Background(), []wireMessage{{Role: schema.User, Content: "search"}},
		[]wireTool{{Type: "function", Function: functionSpec{Name: "recall"}}}, true, true)
	if err != nil || msg == nil || len(msg.ToolCalls) != 1 || usage.Input == nil || *usage.Input != 12 {
		t.Fatalf("completion: %v, %v, %v", msg, usage, err)
	}
	var result struct{}
	var failure requestFailure
	err = d.request(context.Background(), "/other", nil, &result)
	if !errors.As(err, &failure) || failure.status != 402 {
		t.Fatalf("bad HTTP mapping: %v", err)
	}
}

func TestNativeModelWaitsForRequestBudget(t *testing.T) {
	var events bytes.Buffer
	pipe := &channel{
		out: json.NewEncoder(&events), limit: 1,
		lines: bufio.NewScanner(strings.NewReader(`{"type":"denied"}`)),
	}
	provider := deepSeek{notify: pipe.out.Encode}
	model := &bridgeModel{channel: pipe, native: &provider}
	_, err := model.Generate(context.Background(), []*schema.Message{schema.UserMessage("fixture")})
	if err == nil || !strings.Contains(err.Error(), "not authorized") {
		t.Fatalf("request should stop at the budget boundary: %v", err)
	}
	if !strings.Contains(events.String(), `"type":"request"`) || strings.Contains(events.String(), `"type":"usage"`) {
		t.Fatalf("unexpected worker events: %s", events.String())
	}
}
