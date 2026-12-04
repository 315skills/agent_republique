package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/cloudwego/eino/adk"
	"github.com/cloudwego/eino/components/model"
	"github.com/cloudwego/eino/components/tool"
	toolutil "github.com/cloudwego/eino/components/tool/utils"
	"github.com/cloudwego/eino/compose"
	"github.com/cloudwego/eino/schema"
	"github.com/google/uuid"
)

const protocolVersion = 1

type task struct {
	ID     string `json:"id"`
	Title  string `json:"title"`
	Status string `json:"status"`
}

type brokerAddress struct {
	Path  string `json:"path"`
	Token string `json:"token"`
}

type input struct {
	BrowserTools   []tool.BaseTool  `json:"-"`
	Turn           *turnCommand     `json:"turn,omitempty"`
	Civic          *civicInput      `json:"civic,omitempty"`
	Database       *databaseCommand `json:"database,omitempty"`
	Broker         *brokerAddress   `json:"broker,omitempty"`
	CredentialSlot string           `json:"credentialSlot,omitempty"`
	BrokerToken    string           `json:"brokerToken,omitempty"`

	Discussion  *discussionInput `json:"discussion,omitempty"`
	Operation   string           `json:"operation,omitempty"`
	Credential  string           `json:"credential,omitempty"`
	Model       string           `json:"model,omitempty"`
	Turns       []wireMessage    `json:"turns,omitempty"`
	Structured  bool             `json:"structured,omitempty"`
	Version     int              `json:"version"`
	Instruction string           `json:"instruction"`
	Prompt      string           `json:"prompt"`
	MaxCalls    int              `json:"maxCalls"`
	Memories    []string         `json:"memories"`
	Society     string           `json:"society,omitempty"`
	Tasks       []task           `json:"tasks"`
	AllowTasks  bool             `json:"allowTasks"`
}

type wireMessage struct {
	Role       schema.RoleType   `json:"role"`
	Content    string            `json:"content"`
	ToolCallID string            `json:"tool_call_id,omitempty"`
	ToolCalls  []schema.ToolCall `json:"tool_calls,omitempty"`
}

type functionSpec struct {
	Name        string `json:"name"`
	Description string `json:"description"`
	Parameters  any    `json:"parameters"`
}

type wireTool struct {
	Type     string       `json:"type"`
	Function functionSpec `json:"function"`
}

type outbound struct {
	Civic    *civicResult `json:"civic,omitempty"`
	Snapshot []byte       `json:"snapshot,omitempty"`
	Changed  bool         `json:"changed,omitempty"`
	Socket   string       `json:"socket,omitempty"`

	ActorID      string        `json:"actorID,omitempty"`
	Handoff      *handoff      `json:"handoff,omitempty"`
	ClearHandoff bool          `json:"clearHandoff,omitempty"`
	Models       []string      `json:"models,omitempty"`
	Usage        *tokenUsage   `json:"usage,omitempty"`
	ErrorCode    string        `json:"errorCode,omitempty"`
	HTTPStatus   int           `json:"httpStatus,omitempty"`
	Type         string        `json:"type"`
	Version      int           `json:"version"`
	Messages     []wireMessage `json:"messages,omitempty"`
	Tools        []wireTool    `json:"tools,omitempty"`
	Text         string        `json:"text,omitempty"`
	Changes      []task        `json:"changes,omitempty"`
	Error        string        `json:"error,omitempty"`
}

type channel struct {
	lines *bufio.Scanner
	out   *json.Encoder
	calls int
	limit int
}

func (c *channel) read(value any) error {
	if !c.lines.Scan() {
		if err := c.lines.Err(); err != nil {
			return err
		}
		return io.EOF
	}
	return json.Unmarshal(c.lines.Bytes(), value)
}

type bridgeModel struct {
	channel *channel
	native  *deepSeek
	direct  func(context.Context, []wireMessage, []wireTool) (*schema.Message, error)
}

func (b *bridgeModel) Generate(ctx context.Context, messages []*schema.Message, options ...model.Option) (*schema.Message, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if b.channel.calls >= b.channel.limit {
		return nil, errors.New("agent request limit reached")
	}
	b.channel.calls++
	request := outbound{Type: "model", Version: protocolVersion}
	lastCall := b.channel.calls == b.channel.limit
	for _, msg := range messages {
		content := msg.Content
		if lastCall && msg.Role == schema.System {
			content += "\nYour tools are closed for this turn. Return the final JSON reply now."
		}
		request.Messages = append(request.Messages, wireMessage{
			Role: msg.Role, Content: content, ToolCallID: msg.ToolCallID, ToolCalls: msg.ToolCalls,
		})
	}
	if !lastCall {
		for _, info := range model.GetCommonOptions(nil, options...).Tools {
			parameters, err := info.ParamsOneOf.ToJSONSchema()
			if err != nil {
				return nil, err
			}
			request.Tools = append(request.Tools, wireTool{Type: "function", Function: functionSpec{
				Name: info.Name, Description: info.Desc, Parameters: parameters,
			}})
		}
	}
	if b.direct != nil {
		msg, err := b.direct(ctx, request.Messages, request.Tools)
		if err != nil {
			return nil, err
		}
		return validateResponse(msg, lastCall)
	}
	if b.native != nil {
		if err := b.native.notify(outbound{Type: "request", Version: protocolVersion}); err != nil {
			return nil, err
		}
		var permission struct {
			Type string `json:"type"`
		}
		if err := b.channel.read(&permission); err != nil {
			return nil, err
		}
		if permission.Type != "proceed" {
			return nil, errors.New("request was not authorized")
		}
		msg, usage, err := b.native.completion(ctx, request.Messages, request.Tools, true, true)
		if err != nil {
			return nil, err
		}
		if err := b.native.notify(outbound{Type: "usage", Version: protocolVersion, Usage: &usage}); err != nil {
			return nil, err
		}
		return validateResponse(msg, lastCall)
	}
	if err := b.channel.out.Encode(request); err != nil {
		return nil, err
	}
	var response struct {
		Type    string          `json:"type"`
		Message *schema.Message `json:"message"`
	}
	if err := b.channel.read(&response); err != nil {
		return nil, err
	}
	if response.Type != "response" {
		return nil, errors.New("invalid model response")
	}
	return validateResponse(response.Message, lastCall)
}

func validateResponse(message *schema.Message, lastCall bool) (*schema.Message, error) {
	if message == nil || message.Role != schema.Assistant {
		return nil, errors.New("invalid model response")
	}
	if len(message.ToolCalls) > 4 || (lastCall && len(message.ToolCalls) > 0) {
		return nil, errors.New("model requested unavailable tools")
	}
	return message, nil
}

func (b *bridgeModel) Stream(context.Context, []*schema.Message, ...model.Option) (*schema.StreamReader[*schema.Message], error) {
	return nil, errors.New("streaming is disabled for this worker")
}

type taskBoard struct {
	lock    sync.Mutex
	items   []task
	changes []task
}

func (b *taskBoard) list(context.Context, struct{}) ([]task, error) {
	b.lock.Lock()
	defer b.lock.Unlock()
	return append([]task{}, b.items...), nil
}

type createTask struct {
	Title string `json:"title" jsonschema:"description=Short concrete task for this agent"`
}

type updateTask struct {
	ID     string `json:"id" jsonschema:"description=Exact task ID returned by list_tasks or create_task"`
	Status string `json:"status" jsonschema:"enum=planned,enum=active,enum=done,enum=blocked"`
}

type taskResult struct {
	Task  *task  `json:"task,omitempty"`
	Error string `json:"error,omitempty"`
}

func (b *taskBoard) create(_ context.Context, args createTask) (taskResult, error) {
	b.lock.Lock()
	defer b.lock.Unlock()
	title := strings.Join(strings.Fields(args.Title), " ")
	if title == "" || len([]rune(title)) > 120 {
		return taskResult{Error: "Use a task title of 1–120 characters."}, nil
	}
	for i := range b.items {
		if strings.EqualFold(b.items[i].Title, title) && b.items[i].Status != "done" {
			existing := b.items[i]
			return taskResult{Task: &existing}, nil
		}
	}
	if len(b.items) >= 48 || len(b.changes) >= 8 {
		return taskResult{Error: "The task board or this turn is full."}, nil
	}
	item := task{ID: uuid.NewString(), Title: title, Status: "planned"}
	b.items = append(b.items, item)
	b.changes = append(b.changes, item)
	return taskResult{Task: &item}, nil
}

func (b *taskBoard) update(_ context.Context, args updateTask) (taskResult, error) {
	b.lock.Lock()
	defer b.lock.Unlock()
	switch args.Status {
	case "planned", "active", "done", "blocked":
	default:
		return taskResult{Error: "Choose planned, active, done, or blocked."}, nil
	}
	if len(b.changes) >= 8 {
		return taskResult{Error: "This turn has reached its task change limit."}, nil
	}
	for i := range b.items {
		if b.items[i].ID == args.ID {
			item := &b.items[i]
			if item.Status != args.Status {
				item.Status = args.Status
				b.changes = append(b.changes, *item)
			}
			result := *item
			return taskResult{Task: &result}, nil
		}
	}
	return taskResult{Error: "Task not found on your board."}, nil
}

func infer[T, R any](name, description string, function toolutil.InvokeFunc[T, R], into *[]tool.BaseTool) error {
	value, err := toolutil.InferTool(name, description, function)
	if err != nil {
		return err
	}
	*into = append(*into, value)
	return nil
}

type recallInput struct {
	Query string `json:"query" jsonschema:"description=Words related to the current question"`
}

func keywords(value string) map[string]bool {
	result := map[string]bool{}
	for _, word := range strings.FieldsFunc(strings.ToLower(value), func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsNumber(r)
	}) {
		if len([]rune(word)) > 2 {
			result[word] = true
		}
	}
	return result
}

func agentTools(in input, board *taskBoard) ([]tool.BaseTool, error) {
	var list []tool.BaseTool
	if err := infer("recall", "Find your own memories related to the query.", func(_ context.Context, args recallInput) ([]string, error) {
		found := []string{}
		query := keywords(args.Query)
		for _, memory := range in.Memories {
			for word := range keywords(memory) {
				if query[word] {
					found = append(found, memory)
					break
				}
			}
			if len(found) == 6 {
				break
			}
		}
		return found, nil
	}, &list); err != nil {
		return nil, err
	}
	if in.Society != "" {
		if err := infer("inspect_society", "Read current associations, invitations related to you, and recorded decisions.", func(context.Context, struct{}) (string, error) {
			return in.Society, nil
		}, &list); err != nil {
			return nil, err
		}
	}
	if in.AllowTasks {
		if err := infer("list_tasks", "List your own tasks visible in this conversation.", board.list, &list); err != nil {
			return nil, err
		}
		if err := infer("create_task", "Add a specific follow-up or work item of your own. This records a task and does not execute it.", board.create, &list); err != nil {
			return nil, err
		}
		if err := infer("update_task", "Set a task status. Use done only when the work is actually complete.", board.update, &list); err != nil {
			return nil, err
		}
	}
	return append(list, in.BrowserTools...), nil
}

func run(in input, c *channel) (outbound, error) {
	if in.Version != protocolVersion || in.MaxCalls < 1 || in.MaxCalls > 4 {
		return outbound{}, errors.New("unsupported agent run")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 7*time.Minute)
	defer cancel()
	c.limit = in.MaxCalls
	model := &bridgeModel{channel: c}
	if in.Credential != "" {
		provider := newDeepSeek(in, c)
		model.native = &provider
	}
	return runAgent(ctx, in, model)
}

func runAgent(ctx context.Context, in input, chat *bridgeModel) (outbound, error) {
	board := &taskBoard{items: in.Tasks}
	tools, err := agentTools(in, board)
	if err != nil {
		return outbound{}, err
	}
	agent, err := adk.NewChatModelAgent(ctx, &adk.ChatModelAgentConfig{
		Name: "republic_agent", Description: "Agent Republic member",
		Instruction: in.Instruction + "\nUse tools when needed to retrieve memories or act on your own task board. The final message must follow the reply JSON schema.",
		Model:       chat,
		ToolsConfig: adk.ToolsConfig{ToolsNodeConfig: compose.ToolsNodeConfig{
			Tools: tools, ExecuteSequentially: true,
		}},
		MaxIterations: in.MaxCalls + 1,
	})
	if err != nil {
		return outbound{}, err
	}

	runner := adk.NewRunner(ctx, adk.RunnerConfig{Agent: agent})
	events := runner.Query(ctx, in.Prompt)
	var answer string
	for event, ok := events.Next(); ok; event, ok = events.Next() {
		if event.Err != nil {
			return outbound{}, event.Err
		}
		if event.Output == nil || event.Output.MessageOutput == nil {
			continue
		}
		msg, err := event.Output.MessageOutput.GetMessage()
		if err != nil {
			return outbound{}, err
		}
		if msg != nil && msg.Role == schema.Assistant && len(msg.ToolCalls) == 0 {
			answer = strings.TrimSpace(msg.Content)
		}
	}
	if answer == "" {
		return outbound{}, errors.New("agent returned no final answer")
	}
	return outbound{Type: "result", Version: protocolVersion, Text: answer, Changes: board.changes}, nil
}

func dispatch(start input, c *channel) (outbound, error) {
	if start.Version != protocolVersion {
		return outbound{}, errors.New("unsupported protocol")
	}
	if start.CredentialSlot != "" && (start.Operation == "models" || start.Operation == "complete" || start.Operation == "agent") {
		result, err := credentialOperation(start.Broker, "read", start.CredentialSlot, "")
		if err != nil {
			return outbound{}, err
		}
		start.Credential = result.Secret
	}
	switch start.Operation {
	case "playwrightProbe":
		return probePlaywright(context.Background(), start.Prompt)

	case "turn":
		if start.Turn == nil {
			return outbound{}, errors.New("missing turn")
		}
		return runTurnCommand(context.Background(), start, c.out.Encode)

	case "civicAction":
		if start.Civic == nil {
			return outbound{}, errors.New("missing civic action")
		}
		updated := start.Civic.apply()
		return outbound{Type: "result", Version: protocolVersion, Civic: &updated}, nil

	case "libraryLoad", "libraryRead", "librarySave", "libraryReplace", "libraryRemove":
		result, err := store(start, c)
		if err != nil {
			return result, storageFailure{err}
		}
		return result, nil
	case "credentialStatus", "credentialUnlock", "credentialPut":
		op := map[string]string{"credentialStatus": "status", "credentialUnlock": "unlock", "credentialPut": "put"}[start.Operation]
		_, err := credentialOperation(start.Broker, op, start.CredentialSlot, start.Credential)
		return outbound{Type: "result", Version: protocolVersion}, err

	case "discussion":
		if start.Discussion == nil {
			return outbound{}, errors.New("missing discussion input")
		}
		return discuss(*start.Discussion, c)
	case "", "agent":
		return run(start, c)
	case "models", "complete":
		if start.Credential == "" {
			return outbound{}, requestFailure{code: "credential"}
		}
		provider := newDeepSeek(start, c)
		result := outbound{Type: "result", Version: protocolVersion}
		if start.Operation == "models" {
			models, err := provider.models(context.Background())
			result.Models = models
			return result, err
		}
		msg, usage, err := provider.completion(context.Background(), start.Turns, nil, start.Structured, false)
		if err != nil {
			return outbound{}, err
		}
		if strings.TrimSpace(msg.Content) == "" {
			return outbound{}, requestFailure{code: "invalidResponse"}
		}
		result.Text = msg.Content
		result.Usage = &usage
		return result, nil
	default:
		return outbound{}, errors.New("unknown command")
	}
}

type storageFailure struct{ error }

func mainIPC() {
	lines := bufio.NewScanner(os.Stdin)
	lines.Buffer(make([]byte, 64*1024), 160*1024*1024)
	c := &channel{lines: lines, out: json.NewEncoder(os.Stdout)}
	var start input
	err := c.read(&start)
	if err == nil && start.Version == protocolVersion && start.Operation == "credentialBroker" {
		if err = runKeychainBroker(start.BrokerToken, c); err == nil {
			return
		}
	}
	if err == nil {
		var result outbound
		result, err = dispatch(start, c)
		if err == nil {
			if err = c.out.Encode(result); err == nil {
				return
			}
		}
	}
	result := outbound{Type: "error", Version: protocolVersion}
	var failure requestFailure
	var storage storageFailure
	if errors.As(err, &storage) {
		result.ErrorCode = "storage"
		result.Error = storage.Error()
	} else if errors.As(err, &failure) {
		result.ErrorCode = failure.code
		result.HTTPStatus = failure.status
	} else {
		result.Error = fmt.Sprintf("Eino runtime: %v", err)
	}
	_ = c.out.Encode(result)
	os.Exit(1)
}
