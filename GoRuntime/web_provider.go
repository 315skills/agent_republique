package main

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

func jinaEnabled() bool {
	return strings.EqualFold(strings.TrimSpace(os.Getenv("AGENT_REPUBLIQUE_WEB_PROVIDER")), "jina")
}

func jinaWeb(ctx context.Context, endpoint string) (string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return "", err
	}
	if token := os.Getenv("AGENT_REPUBLIQUE_JINA_API_KEY"); token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	client := &http.Client{Timeout: 45 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	}}
	res, err := client.Do(req)
	if err != nil {
		return "", requestFailure{code: "network"}
	}
	defer res.Body.Close()
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return "", requestFailure{code: "http", status: res.StatusCode}
	}
	raw, err := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if err != nil {
		return "", err
	}
	if strings.TrimSpace(string(raw)) == "" {
		return "", errors.New("web provider returned no text")
	}
	return limitText(string(raw), 16000), nil
}

func jinaSearch(ctx context.Context, query string) (string, error) {
	return jinaWeb(ctx, "https://s.jina.ai/"+url.PathEscape(query))
}

func jinaFetch(ctx context.Context, address string) (string, error) {
	return jinaWeb(ctx, "https://r.jina.ai/"+address)
}

func toolCredential() string {
	return strings.TrimSpace(os.Getenv("AGENT_REPUBLIQUE_DEEPSEEK_TOOL_KEY"))
}

func (t *turnRunner) deepSeekTool(conn connection, model string) (deepSeek, error) {
	if key := toolCredential(); key != "" {
		return newDeepSeek(input{Credential: key, Model: model}, nil), nil
	}
	return t.provider(conn, model)
}

func (t *turnRunner) sendAttachment(ctx context.Context, agent member, messages []wireMessage) (*wireMessage, error) {
	if toolCredential() == "" {
		return t.send(ctx, agent, messages, nil, true)
	}
	conn, model := t.target(agent)
	provider, err := t.deepSeekTool(conn, model)
	if err != nil {
		return nil, err
	}
	t.remaining--
	return t.completeWith(ctx, provider, messages, nil, true)
}
