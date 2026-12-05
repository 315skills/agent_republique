package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"

	"github.com/google/uuid"
)

var pluginNames = []string{"files", "vision", "ocr", "search", "fetch", "mcp", "playwright"}

const help = `Agent Republic CLI

Usage: republic [-db PATH] [-budget N] [-thread UUID] COMMAND

  list                              List societies
  show SOCIETY                      Show roster, groups, tasks and pending replies
  history SOCIETY [AGENT]            Read the public or a private chat
  new NAME [PRESET] [MODEL]          Create a society with three agents
  rename SOCIETY NAME                Rename a society
  add-agent SOCIETY NAME             Add a member
  chat SOCIETY "MESSAGE"             Talk to the society
  tell SOCIETY AGENT "MESSAGE"       Talk to one member privately
  continue SOCIETY MESSAGE_ID        Continue a pending discussion
  wake-due SOCIETY                    Run due agent check-ins
  export SOCIETY FILE                Export a society snapshot
  import FILE                       Import a society without replacing an existing one
  plugins SOCIETY                   List plugin switches
  plugin SOCIETY NAME on|off        Toggle a plugin for this society
  attach files|vision|ocr PATH      Prepare a file for a chat message
  models                            List available DeepSeek models

SOCIETY and AGENT accept their exact name or UUID.
Presets: anarcho-capitalism, collectivist-anarchism, anarcho-primitivism.
The model-using commands read DEEPSEEK_API_KEY from the environment.
`

func main() {
	if len(os.Args) == 1 {
		if info, err := os.Stdin.Stat(); err == nil && info.Mode()&os.ModeCharDevice != 0 {
			fmt.Print(help)
			return
		}
		mainIPC()
		return
	}
	if os.Args[1] == "ipc" {
		mainIPC()
		return
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if err := cli(ctx, os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "republic:", humanError(err))
		os.Exit(1)
	}
}

func defaultDatabase() (string, error) {
	if path := os.Getenv("AGENT_REPUBLIC_DB"); path != "" {
		return filepath.Abs(path)
	}
	if runtime.GOOS == "darwin" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, "Library", "Application Support", "Agent Republic", "societies.sqlite"), nil
	}
	var dir string
	if runtime.GOOS == "linux" {
		dir = os.Getenv("XDG_DATA_HOME")
		if dir == "" {
			home, err := os.UserHomeDir()
			if err != nil {
				return "", err
			}
			dir = filepath.Join(home, ".local", "share")
		}
	} else {
		var err error
		dir, err = os.UserConfigDir()
		if err != nil {
			return "", err
		}
	}
	return filepath.Abs(filepath.Join(dir, "Agent Republic", "societies.sqlite"))
}

func cli(ctx context.Context, args []string) error {
	options := flag.NewFlagSet("republic", flag.ContinueOnError)
	options.Usage = func() { fmt.Print(help) }
	dbFlag := options.String("db", "", "database path")
	budget := options.Int("budget", 0, "model request limit for this turn")
	thread := options.String("thread", "", "existing conversation UUID")
	if err := options.Parse(args); errors.Is(err, flag.ErrHelp) {
		return nil
	} else if err != nil {
		return err
	}
	if *thread != "" {
		id, err := uuid.Parse(*thread)
		if err != nil {
			return errors.New("invalid conversation UUID")
		}
		*thread = strings.ToUpper(id.String())
	}
	rest := options.Args()
	if len(rest) == 0 || rest[0] == "help" {
		fmt.Print(help)
		return nil
	}
	command, words := rest[0], rest[1:]
	minMax := map[string][2]int{"list": {0, 0}, "show": {1, 1}, "history": {1, 2}, "new": {1, 3}, "rename": {2, 2},
		"add-agent": {2, 2}, "chat": {2, 2}, "tell": {3, 3}, "continue": {2, 2}, "wake-due": {1, 1}, "export": {2, 2}, "import": {1, 1}, "models": {0, 0}, "plugins": {1, 1}, "plugin": {3, 3}, "attach": {2, 2}}
	count, known := minMax[command]
	if !known || len(words) < count[0] || len(words) > count[1] {
		return errors.New("invalid arguments; run republic help")
	}
	if command == "attach" {
		key, err := cliKey()
		if err != nil {
			return err
		}
		text, err := newDeepSeek(input{Credential: key}, nil).attach(ctx, words[1], words[0])
		if err != nil {
			return err
		}
		fmt.Println(text)
		return nil
	}
	if command == "models" {
		key, err := cliKey()
		if err != nil {
			return err
		}
		ids, err := newDeepSeek(input{Credential: key}, nil).models(ctx)
		if err != nil {
			return err
		}
		for _, id := range ids {
			fmt.Println(id)
		}
		return nil
	}
	path, err := defaultDatabase()
	if err != nil {
		return err
	}
	if *dbFlag != "" {
		path, err = filepath.Abs(*dbFlag)
		if err != nil {
			return err
		}
	}
	db, err := openLibrary(path)
	if err != nil {
		return err
	}
	defer db.Close()
	switch command {
	case "list":
		return listSocieties(db, func(data []byte) error {
			doc, err := openSociety(data)
			if err != nil {
				return err
			}
			fmt.Printf("%s\t%s\t%d agents\t%s\n", doc.ID, doc.Name, len(doc.Agents), doc.Preset)
			return nil
		})
	case "new":
		return cliNew(ctx, db, words)
	case "import":
		file, err := os.Open(words[0])
		if err != nil {
			return err
		}
		defer file.Close()
		var raw json.RawMessage
		if err := json.NewDecoder(file).Decode(&raw); err != nil {
			return err
		}
		doc, err := openSociety(raw)
		if err != nil {
			return err
		}
		if err := saveNew(db, strings.ToUpper(doc.ID), raw, false); err != nil {
			return fmt.Errorf("could not import %s: %w", doc.Name, err)
		}
		fmt.Println(doc.ID, doc.Name)
		return nil
	}
	doc, original, err := lookupSociety(db, words[0])
	if err != nil {
		return err
	}
	switch command {
	case "show":
		fmt.Printf("%s (%s)\n%s · %s\n", doc.Name, doc.ID, doc.Preset, doc.Model)
		for _, agent := range doc.Agents {
			fmt.Printf("  %s\t%s\n", agent.Name, agent.ID)
		}
		for _, group := range doc.social.Groups {
			fmt.Printf("  group: %s (%d members)\n", group.Name, len(group.Members))
		}
		for _, item := range doc.tasks {
			if !item.Private {
				fmt.Printf("  task: %s (%s, %s)\n", item.Title, item.Status, doc.name(item.AgentID))
			}
		}
		threads := make(map[string]bool)
		for _, entry := range doc.Messages {
			if entry.ThreadID != "" && entry.RecipientID == "" && entry.AgentID == "" && !threads[entry.ThreadID] {
				fmt.Printf("  thread %s: %s\n", entry.ThreadID, limitText(entry.Text, 72))
				threads[entry.ThreadID] = true
			}
		}
		for _, entry := range doc.Messages {
			if entry.Handoff != nil && entry.InReplyTo != "" && pendingReply(doc, entry.InReplyTo) == entry.ID {
				fmt.Printf("  continue %s: %s\n", entry.InReplyTo, entry.Handoff.Question)
			}
		}
		return nil
	case "history":
		entry := message{ThreadID: *thread}
		if len(words) == 2 {
			agent, err := lookupMember(doc, words[1])
			if err != nil {
				return err
			}
			entry.RecipientID = agent.ID
		}
		for _, msg := range doc.thread(entry) {
			fmt.Printf("%s [%s]: %s\n", doc.name(msg.AgentID), msg.ID, msg.Text)
		}
		return nil
	case "plugins":
		for _, name := range pluginNames {
			enabled := doc.plugins.Has(name) || name == "playwright" && doc.plugins.Playwright
			fmt.Printf("%s\t%t\n", name, enabled)
		}
		return nil
	case "plugin":
		name, mode := words[1], words[2]
		if !slices.Contains(pluginNames, name) || mode != "on" && mode != "off" {
			return errors.New("choose a plugin listed by republic plugins and set it to on or off")
		}
		if name == "playwright" {
			doc.plugins.Playwright = mode == "on"
		} else {
			doc.plugins.Features = slices.DeleteFunc(doc.plugins.Features, func(feature string) bool { return feature == name })
			if mode == "on" {
				doc.plugins.Features = append(doc.plugins.Features, name)
			}
		}
		putJSON(doc.civic, "plugins", doc.plugins)
		putJSON(doc.root, "civicState", doc.civic)
		return commitCLI(db, doc, original)
	case "rename":
		name := strings.TrimSpace(words[1])
		if name == "" {
			return errors.New("empty society name")
		}
		putJSON(doc.root, "name", name)
		return commitCLI(db, doc, original)
	case "add-agent":
		name := strings.TrimSpace(words[1])
		if name == "" {
			return errors.New("empty agent name")
		}
		for _, agent := range doc.Agents {
			if strings.EqualFold(name, agent.Name) {
				return errors.New("agent name already exists")
			}
		}
		putJSON(doc.root, "agents", append(doc.rawAgents, randomMember(name, len(doc.Agents))))
		return commitCLI(db, doc, original)
	case "export":
		file, err := os.OpenFile(words[1], os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
		if err != nil {
			return err
		}
		_, err = file.Write(original)
		if closeErr := file.Close(); err == nil {
			err = closeErr
		}
		return err
	case "chat", "tell", "continue":
		return cliChat(ctx, db, doc, original, command, words, *thread, *budget)
	case "wake-due":
		return cliWake(ctx, db, doc, original)
	}
	return nil
}

func cliKey() (string, error) {
	key := strings.TrimSpace(os.Getenv("DEEPSEEK_API_KEY"))
	if key == "" {
		return "", errors.New("set DEEPSEEK_API_KEY in this terminal")
	}
	return key, nil
}

func cliNew(ctx context.Context, db *sql.DB, words []string) error {
	name := strings.TrimSpace(words[0])
	if name == "" {
		return errors.New("empty society name")
	}
	preset, model := "anarcho-capitalism", ""
	if len(words) > 1 {
		preset = words[1]
	}
	if preset != "anarcho-capitalism" && preset != "collectivist-anarchism" && preset != "anarcho-primitivism" {
		return errors.New("unknown preset")
	}
	if len(words) > 2 {
		model = words[2]
	}
	if model == "" {
		key, err := cliKey()
		if err != nil {
			return errors.New("specify MODEL explicitly or set DEEPSEEK_API_KEY so the CLI can list models")
		}
		ids, err := newDeepSeek(input{Credential: key}, nil).models(ctx)
		if err != nil {
			return err
		}
		model = ids[0]
	}
	id := civicID()
	raw, err := json.Marshal(map[string]any{"id": id, "name": name, "preset": preset, "model": model,
		"agents":   []object{randomMember("luna", 0), randomMember("veko", 1), randomMember("nova", 2)},
		"messages": []any{}, "associations": []any{}, "views": []string{}, "connection": map[string]string{"provider": "DeepSeek", "kind": "apiKey", "slot": "deepseek.shared"}})
	if err != nil {
		return err
	}
	if err = saveNew(db, id, raw, false); err != nil {
		return err
	}
	fmt.Println(id, name)
	return nil
}

func randomMember(name string, index int) object {
	shapes := []string{"circle", "bloom", "spark", "triangle", "square", "burst", "cloud", "hexagon", "heart", "flame"}
	colors := []string{"blue", "green", "gold", "pink", "lilac", "sky", "mint"}
	result := make(object)
	fields := map[string]any{"id": civicID(), "name": name,
		"mascot":       map[string]string{"shape": shapes[index%len(shapes)], "tint": colors[index%len(colors)]},
		"instructions": "", "userNote": "", "memories": []string{}, "traits": []string{}, "alarms": []float64{}}
	for key, value := range fields {
		putJSON(result, key, value)
	}
	return result
}

func lookupSociety(db *sql.DB, identifier string) (*societyDocument, []byte, error) {
	var selected *societyDocument
	var raw []byte
	err := listSocieties(db, func(data []byte) error {
		doc, err := openSociety(data)
		if err != nil {
			return err
		}
		if strings.EqualFold(doc.ID, identifier) || strings.EqualFold(doc.Name, identifier) {
			if selected != nil {
				return errors.New("ambiguous society name; use its ID")
			}
			selected, raw = doc, data
		}
		return nil
	})
	if err == nil && selected == nil {
		err = errors.New("society not found")
	}
	return selected, raw, err
}

func lookupMember(s *societyDocument, value string) (member, error) {
	var found *member
	for i, agent := range s.Agents {
		if strings.EqualFold(agent.Name, value) || strings.EqualFold(agent.ID, value) {
			if found != nil {
				return member{}, errors.New("ambiguous agent name; use its ID")
			}
			found = &s.Agents[i]
		}
	}
	if found == nil {
		return member{}, errors.New("agent not found")
	}
	return *found, nil
}

func commitCLI(db *sql.DB, doc *societyDocument, previous []byte) error {
	snapshot, err := doc.bytes()
	if err != nil {
		return err
	}
	updated, err := replaceSociety(db, doc.ID, snapshot, previous)
	if err == nil && !updated {
		err = errors.New("society changed in another process; changes were not applied")
	}
	return err
}

func pendingReply(s *societyDocument, root string) string {
	for i := len(s.Messages) - 1; i >= 0; i-- {
		entry := s.Messages[i]
		if entry.InReplyTo == root && entry.AgentID != "" {
			if entry.Handoff != nil {
				return entry.ID
			}
			return ""
		}
	}
	return ""
}

func cliChat(ctx context.Context, db *sql.DB, doc *societyDocument, raw []byte, command string, words []string, thread string, budget int) error {
	key, err := cliKey()
	if err != nil {
		return err
	}
	if budget == 0 {
		_ = json.Unmarshal(doc.civic["requestLimit"], &budget)
		if budget == 0 {
			budget = 12
		}
	}
	if budget < 1 || budget > 24 {
		return errors.New("budget must be between 1 and 24")
	}
	source := message{ID: civicID(), ThreadID: thread, Text: strings.TrimSpace(words[len(words)-1]), Date: swiftNow()}
	if source.Text == "" {
		return errors.New("empty message")
	}
	if command == "tell" {
		agent, err := lookupMember(doc, words[1])
		if err != nil {
			return err
		}
		source.RecipientID = agent.ID
	}
	if command == "continue" {
		id := strings.ToUpper(words[1])
		if pendingReply(doc, id) == "" {
			return errors.New("that message has no pending handoff")
		}
		found := false
		for _, entry := range doc.Messages {
			if entry.ID == id && entry.AgentID == "" {
				source = entry
				found = true
				break
			}
		}
		if !found {
			return errors.New("message not found")
		}
	} else {
		doc.appendMessage(source)
		if err := commitCLI(db, doc, raw); err != nil {
			return err
		}
		raw, err = doc.bytes()
		if err != nil {
			return err
		}
	}
	latest := raw
	shown := len(doc.Messages)
	result, err := runTurnCommand(ctx, input{Operation: "turn", Credential: key, Turn: &turnCommand{Snapshot: raw, Source: source, Remaining: budget}},
		func(data any) error {
			event := data.(outbound)
			if event.Type != "progress" {
				return nil
			}
			changed, err := replaceSociety(db, doc.ID, event.Snapshot, latest)
			if err != nil {
				return err
			}
			if !changed {
				return errors.New("society changed in another process; discussion paused")
			}
			latest = event.Snapshot
			version, err := openSociety(latest)
			if err != nil {
				return err
			}
			for _, msg := range version.Messages[shown:] {
				fmt.Printf("%s: %s\n", version.name(msg.AgentID), msg.Text)
			}
			shown = len(version.Messages)
			return nil
		})
	if err != nil {
		return err
	}
	if !bytes.Equal(result.Snapshot, latest) {
		changed, err := replaceSociety(db, doc.ID, result.Snapshot, latest)
		if err != nil {
			return err
		}
		if !changed {
			return errors.New("society changed in another process; discussion paused")
		}
	}
	actual, err := openSociety(result.Snapshot)
	if err != nil {
		return err
	}
	if pendingReply(actual, source.ID) != "" {
		fmt.Println("Pending handoff. Continue with:", source.ID)
	}
	return nil
}

func cliWake(ctx context.Context, db *sql.DB, doc *societyDocument, original []byte) error {
	var due []string
	now := swiftNow()
	for _, agent := range doc.Agents {
		for _, scheduled := range agent.Alarms {
			if scheduled <= now {
				due = append(due, agent.ID)
				break
			}
		}
	}
	if len(due) == 0 {
		return nil
	}
	key, err := cliKey()
	if err != nil {
		return err
	}
	for _, id := range due {
		source := message{ID: civicID(), RecipientID: id, Text: "Scheduled check-in. Report any unfinished work or new information briefly.", Date: swiftNow()}
		result, err := runTurnCommand(ctx, input{Operation: "turn", Credential: key, Turn: &turnCommand{Snapshot: original, Source: source, Remaining: 4, Alarm: true}},
			func(any) error { return nil })
		if err != nil {
			return err
		}
		updated, err := openSociety(result.Snapshot)
		if err != nil {
			return err
		}
		if len(updated.Messages) <= len(doc.Messages) {
			continue
		}
		for i, agent := range updated.Agents {
			if agent.ID != id {
				continue
			}
			var future []float64
			for _, scheduled := range agent.Alarms {
				if scheduled > now {
					future = append(future, scheduled)
				}
			}
			putJSON(updated.rawAgents[i], "alarms", initialized(future))
			updated.dirty = true
			break
		}
		next, err := updated.bytes()
		if err != nil {
			return err
		}
		changed, err := replaceSociety(db, updated.ID, next, original)
		if err != nil {
			return err
		}
		if !changed {
			return errors.New("society changed in another process; check-in was not saved")
		}
		reply := updated.Messages[len(updated.Messages)-1]
		fmt.Printf("%s: %s\n", updated.name(reply.AgentID), reply.Text)
		original, doc = next, updated
	}
	return nil
}

func humanError(err error) string {
	var problem requestFailure
	if !errors.As(err, &problem) {
		return err.Error()
	}
	if problem.status != 0 {
		return "DeepSeek returned HTTP " + strconv.Itoa(problem.status)
	}
	switch problem.code {
	case "credential":
		return "model credentials are unavailable"
	case "timeout":
		return "DeepSeek timed out"
	case "network", "certificate", "tls":
		return "could not connect to DeepSeek securely"
	case "noAgents":
		return "add an agent first"
	}
	return problem.code
}
