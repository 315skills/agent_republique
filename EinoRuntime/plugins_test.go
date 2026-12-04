package main

import (
	"context"
	"strings"
	"testing"

	"github.com/cloudwego/eino/components/tool"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func TestBrowserGrantAndMCPBridge(t *testing.T) {
	ctx := context.Background()
	permission := plugins{Playwright: true, AgentID: "luna", Origin: "https://example.com"}
	if !permission.allowed("luna") || permission.allowed("other") {
		t.Fatal("grant is not scoped to the agent")
	}
	off := false
	permission.Eino = &off
	if permission.allowed("luna") {
		t.Fatal("disabled Eino offered browser tools")
	}

	server := mcp.NewServer(&mcp.Implementation{Name: "fixture", Version: "1"}, nil)
	called := 0
	mcp.AddTool(server, &mcp.Tool{Name: "browser_navigate", Description: "Record navigation"}, func(_ context.Context, _ *mcp.CallToolRequest, in struct {
		URL string `json:"url"`
	}) (*mcp.CallToolResult, any, error) { called++; return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: "- Page URL: " + in.URL + "\nFixture page"}}}, nil, nil })
	left, right := mcp.NewInMemoryTransports()
	host, err := server.Connect(ctx, left, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer host.Close()
	client := mcp.NewClient(&mcp.Implementation{Name: "test-client", Version: "1"}, nil)
	session, err := client.Connect(ctx, right, nil)
	if err != nil {
		t.Fatal(err)
	}
	browser := browserSession{origin: permission.Origin, active: session, remaining: 4}
	defer browser.close()
	tools, err := browser.tools(false)
	if err != nil || len(tools) != 2 {
		t.Fatalf("read-only tools: %v", err)
	}
	interactive, err := browser.tools(true)
	if err != nil || len(interactive) != 4 {
		t.Fatalf("interactive tools: %v", err)
	}
	navigate := tools[0].(tool.InvokableTool)
	output, err := navigate.InvokableRun(ctx, `{"url":"https://other.example.net"}`)
	if err != nil || called != 0 || !strings.Contains(output, "outside") {
		t.Fatalf("cross-origin dispatch: %s %v", output, err)
	}
	output, err = navigate.InvokableRun(ctx, `{"url":"https://example.com/welcome"}`)
	if err != nil || called != 1 || !strings.Contains(output, "Fixture page") {
		t.Fatalf("MCP dispatch: %s %v", output, err)
	}
}
