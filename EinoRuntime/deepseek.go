package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"sort"
	"strings"
	"time"

	"github.com/cloudwego/eino/schema"
)

type deepSeek struct {
	client     *http.Client
	base       string
	credential string
	model      string
	notify     func(any) error
}

type tokenUsage struct {
	Input  *int `json:"prompt_tokens"`
	Output *int `json:"completion_tokens"`
}

type requestFailure struct {
	code   string
	status int
}

func (e requestFailure) Error() string { return e.code }

func newDeepSeek(in input, c *channel) deepSeek {
	provider := deepSeek{
		client: &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }},
		base:   "https://api.deepseek.com", credential: in.Credential, model: in.Model,
	}
	if c != nil && c.out != nil {
		provider.notify = c.out.Encode
	}
	return provider
}

func (d deepSeek) request(ctx context.Context, path string, body any, dst any) error {
	method, timeout := http.MethodGet, 16*time.Second
	var content io.Reader
	if body != nil {
		payload, err := json.Marshal(body)
		if err != nil {
			return requestFailure{code: "invalidResponse"}
		}
		method, timeout = http.MethodPost, 90*time.Second
		content = bytes.NewReader(payload)
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, method, d.base+path, content)
	if err != nil {
		return requestFailure{code: "invalidResponse"}
	}
	req.Header.Set("Authorization", "Bearer "+d.credential)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	res, err := d.client.Do(req)
	if err != nil {
		var badCert *tls.CertificateVerificationError
		var unknownAuthority x509.UnknownAuthorityError
		var handshake tls.RecordHeaderError
		var network net.Error
		switch {
		case errors.As(err, &badCert), errors.As(err, &unknownAuthority):
			return requestFailure{code: "certificate"}
		case errors.As(err, &handshake), strings.Contains(err.Error(), "tls:"):
			return requestFailure{code: "tls"}
		case errors.As(err, &network) && network.Timeout():
			return requestFailure{code: "timeout"}
		default:
			return requestFailure{code: "network"}
		}
	}
	defer res.Body.Close()
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return requestFailure{code: "http", status: res.StatusCode}
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 2*1024*1024)).Decode(dst); err != nil {
		return requestFailure{code: "invalidResponse"}
	}
	return nil
}

func (d deepSeek) models(ctx context.Context) ([]string, error) {
	var catalogue struct {
		Data []struct{ ID string } `json:"data"`
	}
	if err := d.request(ctx, "/models", nil, &catalogue); err != nil {
		var failed requestFailure
		if !errors.As(err, &failed) || (failed.code != "timeout" && failed.code != "network" && failed.code != "tls") {
			return nil, err
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(350 * time.Millisecond):
		}
		if err := d.request(ctx, "/models", nil, &catalogue); err != nil {
			return nil, err
		}
	}
	names := make(map[string]bool)
	for _, model := range catalogue.Data {
		if model.ID != "" {
			names[model.ID] = true
		}
	}
	if len(names) == 0 {
		return nil, requestFailure{code: "invalidResponse"}
	}
	ids := make([]string, 0, len(names))
	for name := range names {
		ids = append(ids, name)
	}
	sort.Strings(ids)
	return ids, nil
}

func (d deepSeek) completion(ctx context.Context, messages []wireMessage, tools []wireTool, structured, disableThinking bool) (*schema.Message, tokenUsage, error) {
	var response struct {
		Choices []struct {
			Message *schema.Message `json:"message"`
		} `json:"choices"`
		Usage tokenUsage `json:"usage"`
	}
	payload := map[string]any{"model": d.model, "messages": messages, "max_tokens": 2048}
	if structured {
		payload["response_format"] = map[string]string{"type": "json_object"}
	}
	if disableThinking {
		payload["thinking"] = map[string]string{"type": "disabled"}
	}
	if len(tools) > 0 {
		payload["tools"] = tools
		payload["tool_choice"] = "auto"
	}
	err := d.request(ctx, "/chat/completions", payload, &response)
	if err != nil {
		return nil, tokenUsage{}, err
	}
	if len(response.Choices) == 0 || response.Choices[0].Message == nil {
		return nil, response.Usage, requestFailure{code: "invalidResponse"}
	}
	return response.Choices[0].Message, response.Usage, nil
}
