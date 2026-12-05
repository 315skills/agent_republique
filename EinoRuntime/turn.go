package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"sort"
	"strings"
)

type turnCommand struct {
	Snapshot  []byte  `json:"snapshot"`
	Source    message `json:"source"`
	Remaining int     `json:"remaining"`
	Alarm     bool    `json:"alarm,omitempty"`
}

type turnReply struct {
	Text        string             `json:"text"`
	Pass        bool               `json:"pass"`
	Long        bool               `json:"longForm"`
	Continue    bool               `json:"continueDiscussion"`
	Memory      string             `json:"memory"`
	Trait       string             `json:"trait"`
	Wake        int                `json:"wakeMinutes"`
	Association *associationAction `json:"association"`
	Decision    *decisionAction    `json:"decision"`
	Handoff     *struct {
		Agent    string `json:"agent"`
		Question string `json:"question"`
	} `json:"handoff"`
}

type turnTransport func(context.Context, connection, string, []wireMessage, []wireTool, bool) (*wireMessage, error)

type turnRunner struct {
	provider  func(connection, string) (deepSeek, error)
	external  *externalMCP
	browser   *browserSession
	society   *societyDocument
	source    message
	remaining int
	alarm     bool
	http      turnTransport
	progress  func(*societyDocument, message) error
}

func (t *turnRunner) send(ctx context.Context, agent member, messages []wireMessage, tools []wireTool, thinkingDisabled bool) (*wireMessage, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if t.remaining == 0 {
		return nil, requestFailure{code: "budget"}
	}
	conn, model := t.target(agent)
	t.remaining--
	return t.http(ctx, conn, model, messages, tools, thinkingDisabled)
}

func (t *turnRunner) target(agent member) (connection, string) {
	conn := t.society.Connection
	if agent.Connection != nil {
		conn = *agent.Connection
	}
	if conn.Slot == "" {
		conn.Slot = "deepseek.shared"
	}
	model := agent.Model
	if model == "" {
		model = t.society.Model
	}
	return conn, model
}

func (t *turnRunner) structured(ctx context.Context, agent member, instruction, prompt string) (string, error) {
	msg, err := t.send(ctx, agent, []wireMessage{{Role: "system", Content: instruction}, {Role: "user", Content: prompt}}, nil, false)
	if err != nil {
		return "", err
	}
	return msg.Content, nil
}

func (t *turnRunner) run(ctx context.Context) error {
	s, source := t.society, t.source
	collective := source.RecipientID == "" && !t.alarm
	var candidates []member
	var previous *message
	var questions []string
	published := make(map[string]bool)
	exists := false
	for _, agent := range s.Agents {
		if source.RecipientID == "" || agent.ID == source.RecipientID {
			candidates = append(candidates, agent)
		}
	}
	if len(candidates) == 0 {
		return requestFailure{code: "noAgents"}
	}
	for _, entry := range s.Messages {
		if entry.ID == source.ID {
			exists = true
		}
		if entry.AgentID == "" || entry.InReplyTo != source.ID {
			continue
		}
		previous = &entry
		published[strings.ToLower(entry.Text)] = true
		if entry.Handoff != nil {
			questions = append(questions, entry.Handoff.Question)
		}
	}
	if previous != nil && (!collective || previous.Handoff == nil) {
		return nil
	}
	history := s.thread(source, source.ID)
	if !exists && !t.alarm {
		s.appendMessage(source)
	}

	if collective {
		if entry, ok := t.clarify(history); ok {
			if previous != nil {
				s.clearPending(previous.ID)
				return nil
			}
			return t.commit(entry, turnReply{}, nil)
		}
	}

	var ping *member
	if collective {
		name := strings.Trim(source.Text, " \t\r\n!?.,:;@…")
		for i := range candidates {
			if strings.EqualFold(name, candidates[i].Name) {
				if ping != nil {
					ping = nil
					break
				}
				ping = &candidates[i]
			}
		}
		if ping != nil && previous != nil {
			s.clearPending(previous.ID)
			return nil
		}
	}
	for t.remaining > 0 {
		if err := ctx.Err(); err != nil {
			return err
		}
		agent := ping
		if agent == nil {
			var err error
			agent, err = t.selectSpeaker(ctx, candidates, previous)
			var failure requestFailure
			if errors.As(err, &failure) && failure.code == "budget" {
				return nil
			}
			if err != nil {
				return err
			}
			if agent == nil {
				if previous != nil {
					s.clearPending(previous.ID)
				}
				return nil
			}
		}
		reply, changes, err := t.reply(ctx, *agent, previous, collective, ping != nil)
		if err != nil {
			return err
		}
		text := shortText(reply.Text, 40, reply.Long)
		if ping != nil {
			text = shortText(reply.Text, 12, false)
		}
		key := strings.ToLower(text)
		if text == "" && !(previous != nil && reply.Pass) {
			return requestFailure{code: "invalidResponse"}
		}
		if published[key] || previous != nil && reply.Pass {
			if previous != nil {
				s.clearPending(previous.ID)
			}
			return nil
		}
		entry := message{ID: civicID(), Text: text, Date: swiftNow(), AgentID: agent.ID, SenderName: agent.Name,
			SenderMascot: agent.Mascot, ThreadID: source.ThreadID, RecipientID: source.RecipientID}
		if !t.alarm {
			entry.InReplyTo = source.ID
		}
		if previous != nil {
			entry.AddressedAgentID = previous.AgentID
		}
		if collective && ping == nil && reply.Handoff != nil {
			peers := make([]participant, 0, len(candidates))
			for _, candidate := range candidates {
				peers = append(peers, candidate.participant)
			}
			entry.Handoff = nextQuestion(&contribution{Continue: reply.Continue, Target: reply.Handoff.Agent, Question: reply.Handoff.Question}, agent.ID, peers, questions)
			if entry.Handoff != nil {
				questions = append(questions, entry.Handoff.Question)
			}
		}
		if ping != nil {
			reply = turnReply{}
		}
		if err := t.commit(entry, reply, changes); err != nil {
			return err
		}
		if entry.Handoff == nil {
			return nil
		}
		previous = &entry
		published[key] = true
	}
	return nil
}

func (t *turnRunner) commit(entry message, r turnReply, changes []task) error {
	s := t.society
	s.appendMessage(entry)
	s.recordInsight(entry.AgentID, "memory", r.Memory, entry)
	s.recordInsight(entry.AgentID, "trait", r.Trait, entry)
	s.recordTasks(changes, entry.AgentID, entry)
	if !t.alarm && r.Wake >= 1 && r.Wake <= 43200 {
		for i, agent := range s.Agents {
			if agent.ID == entry.AgentID && len(agent.Alarms) == 0 {
				s.Agents[i].Alarms = []float64{swiftNow() + float64(r.Wake*60)}
				putJSON(s.rawAgents[i], "alarms", s.Agents[i].Alarms)
				break
			}
		}
	}
	if entry.RecipientID == "" && (r.Association != nil || r.Decision != nil) {
		action := civicInput{State: s.social, Preset: s.Preset, Actor: entry.AgentID, Source: entry.ID, Association: r.Association, Decision: r.Decision}
		for _, agent := range s.Agents {
			action.Participants = append(action.Participants, agent.participant)
		}
		s.social = action.apply()
		for _, event := range s.social.Events {
			data, _ := json.Marshal(event)
			s.events = append(s.events, data)
		}
	}
	if t.progress != nil {
		return t.progress(s, entry)
	}
	return nil
}

func (t *turnRunner) selectSpeaker(ctx context.Context, eligible []member, previous *message) (*member, error) {
	var candidates []member
	for _, agent := range eligible {
		if previous != nil && agent.ID == previous.AgentID {
			continue
		}
		if previous != nil && previous.Handoff != nil && agent.ID == previous.Handoff.AgentID {
			return &agent, nil
		}
		candidates = append(candidates, agent)
	}
	if len(candidates) == 0 {
		return nil, nil
	}
	if len(candidates) == 1 || t.alarm || t.source.RecipientID != "" {
		return &candidates[0], nil
	}
	if previous != nil && t.remaining == 1 {
		return nil, requestFailure{code: "budget"}
	}
	s := t.society
	history := s.thread(t.source, t.source.ID)
	recent := make(map[string]int)
	for i, entry := range history {
		recent[entry.AgentID] = i + 1
	}
	named := func(person member) bool {
		return previous == nil && regexp.MustCompile(`(?i)(^|[^\pL\pN_])`+regexp.QuoteMeta(person.Name)+`($|[^\pL\pN_])`).MatchString(t.source.Text)
	}
	sort.SliceStable(candidates, func(i, j int) bool {
		left, right := named(candidates[i]), named(candidates[j])
		if left != right {
			return left
		}
		return recent[candidates[i].ID] < recent[candidates[j].ID]
	})
	if t.remaining == 1 {
		return &candidates[0], nil
	}
	count := min(4, t.remaining-1, len(candidates))
	bestRank, successful := 0, 0
	var best *member
	var firstError error
	for _, agent := range candidates[:count] {
		topic := "Current user message: " + t.source.Text
		instruction := "Volunteer if you can answer. Return JSON {\"ready\":true,\"fit\":3}. Fit is 1 general, 2 relevant, 3 strongly suited. Use false if you have nothing to add."
		if previous != nil {
			topic = "Original user message (background only): " + t.source.Text + "\nPeer message: " + limitText(previous.Text, 1500)
			if previous.Handoff != nil {
				topic += "\nOpen question: " + previous.Handoff.Question
			}
			instruction += " This is an optional peer turn. Volunteer only with a distinct contribution that resolves the peer's point."
		}
		answer, err := t.structured(ctx, agent, instruction, fmt.Sprintf("Agent: %s\nPerspective: %s\nInstructions: %s\nRecent conversation:\n%s\n%s",
			agent.Name, focus(agent), agent.Instructions, t.context(history, 8), topic))
		if err != nil {
			if firstError == nil {
				firstError = err
			}
			continue
		}
		var fit struct {
			Ready bool
			Fit   *int
		}
		if err = json.Unmarshal([]byte(answer), &fit); err != nil {
			if firstError == nil {
				firstError = err
			}
			continue
		}
		successful++
		score := 2
		if fit.Fit != nil {
			score = min(3, max(1, *fit.Fit))
		}
		if !fit.Ready || previous != nil && score < 2 {
			continue
		}
		if named(agent) {
			score += 3
		}
		if score > bestRank {
			bestRank, best = score, &agent
		}
	}
	if successful == 0 && firstError != nil {
		return nil, firstError
	}
	return best, nil
}

func (t *turnRunner) context(messages []message, limit int) string {
	lines := []string{}
	for _, entry := range messages[max(0, len(messages)-limit):] {
		name := t.society.name(entry.AgentID)
		if entry.SenderName != "" && name == "former member" {
			name = entry.SenderName
		}
		if entry.AddressedAgentID != "" {
			name += " to " + t.society.name(entry.AddressedAgentID)
		}
		lines = append(lines, name+": "+limitText(entry.Text, 1500))
	}
	return strings.Join(lines, "\n")
}

func limitText(text string, length int) string {
	runes := []rune(text)
	return string(runes[:min(length, len(runes))])
}

func shortText(text string, limit int, long bool) string {
	text = strings.TrimSpace(text)
	words := strings.Fields(text)
	if long || len(words) <= limit {
		return limitText(text, 8000)
	}
	for index := limit - 1; index >= 0; index-- {
		if strings.ContainsAny(words[index][len(words[index])-1:], ".!?") {
			return strings.Join(words[:index+1], " ")
		}
	}
	return strings.Join(words[:limit], " ") + "…"
}

func focus(agent member) string {
	keys := []string{"analysis", "experimentation", "design", "coordination", "review", "resources"}
	labels := []string{"Look for evidence and clear success criteria.", "Try a small inexpensive experiment.",
		"Explore alternatives and how they will be experienced.", "Notice dependencies and what people need to agree on.",
		"Notice weak assumptions and missing evidence.", "Consider cost, tools and shared resources."}
	for i, key := range keys {
		if agent.Focus == key {
			return labels[i]
		}
	}
	var hash uint64
	for _, character := range []byte(agent.ID) {
		hash = hash*31 + uint64(character)
	}
	return labels[hash%uint64(len(labels))]
}

func (t *turnRunner) clarify(history []message) (message, bool) {
	prompt := strings.ToLower(strings.Trim(t.source.Text, " \n\t!?.,"))
	russian := false
	switch prompt {
	case "у меня спрашиваете", "у меня спрашиваешь", "это ко мне", "это мне", "вы мне", "ты мне", "вопрос ко мне", "это вопрос ко мне", "это вы у меня спрашиваете", "это ты мне", "это вы мне":
		russian = true
	case "are you asking me", "are you talking to me", "is that for me", "was that for me", "do you mean me", "is that question for me":
	default:
		return message{}, false
	}
	for i := len(history) - 1; i >= 0; i-- {
		last := history[i]
		if last.AgentID == "" {
			continue
		}
		target := last.AddressedAgentID
		if last.Handoff != nil && last.Handoff.AgentID != "" {
			target = last.Handoff.AgentID
		}
		text := "there wasn’t a named addressee."
		if russian {
			text = "адресат вопроса не указан."
		}
		if target != "" {
			text = "that was for " + t.society.name(target) + "."
			if russian {
				text = "это к " + t.society.name(target) + "."
			}
		}
		if agent := t.society.agent(last.AgentID); agent != nil {
			last.SenderName, last.SenderMascot = agent.Name, agent.Mascot
		}
		return message{ID: civicID(), AgentID: last.AgentID, Text: text, Date: swiftNow(), ThreadID: t.source.ThreadID,
			SenderName: last.SenderName, SenderMascot: last.SenderMascot, InReplyTo: t.source.ID}, true
	}
	return message{}, false
}
