package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"unicode"
)

type turnCommand struct {
	Peers     []neighboringSociety `json:"peers,omitempty"`
	Snapshot  []byte               `json:"snapshot"`
	Source    message              `json:"source"`
	Remaining int                  `json:"remaining"`
	Alarm     bool                 `json:"alarm,omitempty"`
}

type turnReply struct {
	WakeReason  string             `json:"wakeReason"`
	Simulation  *simAction         `json:"simulation,omitempty"`
	Text        string             `json:"text"`
	Pass        bool               `json:"pass"`
	Long        bool               `json:"longForm"`
	Continue    bool               `json:"continueDiscussion"`
	Memory      string             `json:"memory"`
	Trait       string             `json:"trait"`
	Wake        int                `json:"wakeMinutes"`
	Association *associationAction `json:"association"`
	Decision    *decisionAction    `json:"decision"`
	Handoff     *turnHandoff       `json:"handoff"`
}

type turnHandoff struct {
	Agent    string `json:"agent"`
	Question string `json:"question"`
}

type turnTransport func(context.Context, connection, string, []wireMessage, []wireTool, bool) (*wireMessage, error)

type turnRunner struct {
	completeWith func(context.Context, deepSeek, []wireMessage, []wireTool, bool) (*wireMessage, error)

	peers     []neighboringSociety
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

func decodeTurnReply(content string, allowPass bool) (turnReply, bool) {
	content = strings.TrimSpace(content)
	if rest, ok := strings.CutPrefix(content, "```"); ok && strings.HasSuffix(content, "```") {
		language, body, newline := strings.Cut(rest, "\n")
		if newline && (strings.TrimSpace(language) == "" || strings.EqualFold(strings.TrimSpace(language), "json")) {
			content = strings.TrimSuffix(body, "```")
		}
	}
	var fields map[string]json.RawMessage
	if json.Unmarshal([]byte(content), &fields) != nil || fields == nil {
		return turnReply{}, false
	}

	var reply turnReply
	reply.Text = optionalReplyField[string](fields["text"])
	reply.Pass = optionalReplyField[bool](fields["pass"])
	if strings.TrimSpace(reply.Text) == "" && !(allowPass && reply.Pass) {
		return turnReply{}, false
	}
	reply.Long = optionalReplyField[bool](fields["longForm"])
	reply.Continue = optionalReplyField[bool](fields["continueDiscussion"])
	reply.Memory = optionalReplyField[string](fields["memory"])
	reply.Trait = optionalReplyField[string](fields["trait"])
	reply.Wake = optionalReplyField[int](fields["wakeMinutes"])
	reply.WakeReason = optionalReplyField[string](fields["wakeReason"])
	reply.Association = optionalReplyField[*associationAction](fields["association"])
	reply.Decision = optionalReplyField[*decisionAction](fields["decision"])
	reply.Simulation = optionalReplyField[*simAction](fields["simulation"])
	reply.Handoff = optionalReplyField[*turnHandoff](fields["handoff"])
	return reply, true
}

func optionalReplyField[T any](value json.RawMessage) T {
	var decoded T
	if json.Unmarshal(value, &decoded) != nil {
		var zero T
		return zero
	}
	return decoded
}

// These are protocol verbs with no place in ordinary society dialogue.
var privateActionVerb = regexp.MustCompile(`(?i)\b(?:proposeState|createState|approveState|dissolveState|joinState|assignStateMember|appointStateHead|offerService|acceptService|declineService|cancelService|requestPrint|approvePrint|declinePrint|formUnion|leaveUnion|joinOpposition|supportGovernment)\b`)
var fictionalCredits = regexp.MustCompile(`(?i)\b[0-9]+(?:[.,][0-9]+)?[[:space:]]*cr\b`)
var recordUUID = regexp.MustCompile(`(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b`)

func (t *turnRunner) readReply(raw string, allowPass bool) (turnReply, bool) {
	reply, ok := decodeTurnReply(raw, allowPass)
	if !ok {
		return reply, false
	}
	if t.society.Simulation == nil || t.society.Simulation.Mode != "play" {
		for _, field := range []string{reply.Text, reply.Memory, reply.Trait, reply.WakeReason} {
			if fictionalCredits.MatchString(field) {
				return turnReply{}, false
			}
		}
		if reply.Handoff != nil && fictionalCredits.MatchString(reply.Handoff.Question) {
			return turnReply{}, false
		}
	}
	userText := strings.ToLower(t.source.Text)
	for _, verb := range privateActionVerb.FindAllString(reply.Text, -1) {
		// If the user names a verb, they may be asking about the code.
		if !strings.Contains(userText, strings.ToLower(verb)) {
			return turnReply{}, false
		}
	}
	refs := recordUUID.FindAllString(strings.ToUpper(reply.Text), -1)
	if len(refs) == 0 {
		return reply, true
	}
	visible := make(map[string]bool, len(refs))
	for _, ref := range refs {
		visible[ref] = true
	}
	matches := func(id string) bool { return visible[strings.ToUpper(id)] }
	s := t.society
	if matches(s.ID) {
		return turnReply{}, false
	}
	for _, agent := range s.Agents {
		if matches(agent.ID) {
			return turnReply{}, false
		}
	}
	for _, group := range s.social.Groups {
		if matches(group.ID) {
			return turnReply{}, false
		}
	}
	for _, decision := range s.social.Decisions {
		if matches(decision.ID) {
			return turnReply{}, false
		}
	}
	for _, task := range s.tasks {
		if matches(task.ID) {
			return turnReply{}, false
		}
	}
	if v := s.Simulation; v != nil {
		for _, state := range v.States {
			if matches(state.ID) {
				return turnReply{}, false
			}
		}
		for _, offer := range v.Service {
			if matches(offer.ID) {
				return turnReply{}, false
			}
		}
		for _, item := range v.Institutions {
			if matches(item.ID) {
				return turnReply{}, false
			}
		}
		for _, request := range v.Requests {
			if matches(request.ID) {
				return turnReply{}, false
			}
		}
	}
	return reply, true
}

func (t *turnRunner) generateReply(ctx context.Context, agent member, messages []wireMessage, tools []wireTool, allowPass bool) (*wireMessage, error) {
	answer, err := t.send(ctx, agent, messages, tools, !t.alarm)
	var failure requestFailure
	if err != nil && (!errors.As(err, &failure) || failure.code != "invalidResponse") {
		return nil, err
	}
	if err == nil && answer != nil && answer.Role == "assistant" {
		if len(answer.ToolCalls) == 0 {
			if _, ok := t.readReply(answer.Content, allowPass); ok {
				return answer, nil
			}
		} else if len(tools) > 0 {
			return answer, nil
		}
	}

	if t.remaining > 0 {
		repair := append([]wireMessage(nil), messages...)
		repair[0].Content += "\nRewrite the previous answer. Return a single JSON object. Put only natural conversation in text, in the latest user's language. Use names and descriptions in text. Keep any requested operation and its exact ID in the appropriate structured field, such as simulation. Do not quote the action name or ID in text, and don't claim an action ran. In Work, omit fictional operations, balances, and prices, even if an earlier reply invented them. Use tool results already present; tools are closed for this revision."
		if answer != nil && answer.Role == "assistant" && len(answer.ToolCalls) == 0 && strings.TrimSpace(answer.Content) != "" {
			repair = append(repair, *answer, wireMessage{Role: "user", Content: "Revise the answer following the system's response format. Preserve the original user's request and language."})
		}
		answer, err = t.send(ctx, agent, repair, nil, true)
		if err != nil {
			return nil, err
		}
		if answer != nil && answer.Role == "assistant" && len(answer.ToolCalls) == 0 {
			if _, ok := t.readReply(answer.Content, allowPass); ok {
				return answer, nil
			}
		}
	}
	return nil, requestFailure{code: "invalidResponse"}
}

func (t *turnRunner) run(ctx context.Context) error {
	s, source := t.society, t.source
	collective := source.RecipientID == "" && !t.alarm
	casual := collective && casualReaction(source.Text)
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
			return t.commit(&entry, turnReply{}, nil)
		}
	}

	if casual && previous != nil {
		s.clearPending(previous.ID)
		return nil
	}

	for t.remaining > 0 {
		if err := ctx.Err(); err != nil {
			return err
		}
		agent, err := t.selectSpeaker(ctx, candidates, previous)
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
		wake := collective && previous == nil && namePing(source.Text, agent.Name)
		reply, changes, err := t.reply(ctx, *agent, previous, collective, wake, casual)
		if err != nil {
			return err
		}
		text := shortText(reply.Text, 40, reply.Long)
		key := strings.ToLower(text)
		if text == "" && !(reply.Pass && (previous != nil || t.alarm)) {
			return requestFailure{code: "invalidResponse"}
		}
		if published[key] || reply.Pass {
			if reply.Pass && previous != nil && reply.Association == nil && reply.Decision == nil && reply.Simulation == nil {
				// Anchor a quiet note to the peer message that prompted it.
				s.recordTurnInsights(agent.ID, reply, *previous)
			}
			if t.alarm && reply.Pass {
				s.scheduleWake(agent.ID, reply)
			}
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
		if collective && !casual {
			entry.Handoff = peerHandoff(reply, text, agent.ID, candidates, questions)
		}
		if err := t.commit(&entry, reply, changes); err != nil {
			return err
		}
		if entry.Handoff == nil {
			return nil
		}
		questions = append(questions, entry.Handoff.Question)
		previous = &entry
		published[key] = true
	}
	return nil
}

func (s *societyDocument) recordTurnInsights(actor string, reply turnReply, source message) {
	s.recordInsight(actor, "memory", reply.Memory, source)
	s.recordInsight(actor, "trait", reply.Trait, source)
}

func (t *turnRunner) commit(entry *message, r turnReply, changes []task) error {
	s := t.society
	recordFollowUp := true
	if entry.RecipientID == "" && (r.Association != nil || r.Decision != nil) {
		action := civicInput{State: s.social, Preset: s.Preset, Actor: entry.AgentID, Source: entry.ID, Association: r.Association, Decision: r.Decision}
		for _, agent := range s.Agents {
			action.Participants = append(action.Participants, agent.participant)
		}
		previousInvitations := len(s.social.Invitations)
		s.social = action.apply()
		// Deliver an actual new invitation to its recipient. A rejected or repeated
		// action does not wake another agent.
		if len(s.social.Invitations) > previousInvitations {
			invitation := s.social.Invitations[previousInvitations]
			for _, group := range s.social.Groups {
				if group.ID != invitation.Association {
					continue
				}
				followUp := ""
				if entry.Handoff != nil && entry.Handoff.AgentID == invitation.To {
					followUp = "\nOpen question for you: " + entry.Handoff.Question
				}
				entry.Handoff = &handoff{AgentID: invitation.To,
					Question: "Decide whether to accept, decline, or abstain from your new invitation to " + group.Name + ". Participation is voluntary." + followUp}
				break
			}
		}
		for _, event := range s.social.Events {
			data, _ := json.Marshal(event)
			s.events = append(s.events, data)
		}
	}
	if !t.alarm && entry.RecipientID == "" && s.Simulation != nil && r.Simulation != nil {
		if err := s.applySimulation(*r.Simulation, entry.AgentID, t.peers); err != nil {
			if s.Simulation.Mode == "play" {
				entry.Text += "\n[Action rejected by the game: " + err.Error() + ".]"
			} else {
				entry.Text = "Couldn't apply that change: " + err.Error() + "."
				for _, c := range t.source.Text {
					if unicode.In(c, unicode.Cyrillic) {
						entry.Text = "Изменение не сохранено. Проверь статус и участников в разделе «Штаты»."
						break
					}
				}
			}
			entry.Handoff = nil
			recordFollowUp = false
		} else if r.Simulation.Action == "requestPrint" && s.Simulation.Bank != nil &&
			s.Simulation.Bank.Governor != entry.AgentID && s.agent(s.Simulation.Bank.Governor) != nil {
			request := s.Simulation.Requests[len(s.Simulation.Requests)-1]
			entry.Handoff = &handoff{AgentID: s.Simulation.Bank.Governor,
				Question: fmt.Sprintf("Decide whether to approve or decline central bank request %s for %d credits.", request.ID, request.Amount)}
		} else {
			if approval := s.federalHandoff(*r.Simulation, entry.AgentID); approval != nil {
				entry.Handoff = approval
			}
		}
	}
	if recordFollowUp {
		s.recordTurnInsights(entry.AgentID, r, *entry)
		s.recordTasks(changes, entry.AgentID, *entry)
		s.scheduleWake(entry.AgentID, r)
	}
	s.appendMessage(*entry)
	if t.progress != nil {
		return t.progress(s, *entry)
	}
	return nil
}

var reactionOpener = regexp.MustCompile(`(?i)^(?:нифига (?:себе )?ты|ого|лол|ахаха+|lmao|lol|wow)(?:$|\s)`)

func casualReaction(text string) bool {
	reaction := strings.Trim(strings.TrimSpace(text), "!.…")
	if len(strings.Fields(reaction)) > 10 || strings.ContainsAny(reaction, "?\n@:;") {
		return false
	}
	switch strings.ToLower(reaction) {
	case "привет", "спасибо", "спасибо большое", "круто", "класс", "hi", "hey", "thanks", "thank you", "nice":
		return true
	}
	if !reactionOpener.MatchString(reaction) {
		return false
	}
	for _, word := range strings.FieldsFunc(reaction, func(r rune) bool { return !unicode.IsLetter(r) }) {
		switch strings.ToLower(word) {
		case "давай", "давайте", "нужно", "надо", "хочу", "прошу", "теперь", "назначь", "организуй", "продолжи", "собери", "need", "want", "let":
			return false
		}
		if assignmentStart.MatchString(word) {
			return false
		}
	}
	return true
}

func namePing(text, name string) bool {
	return strings.EqualFold(strings.Trim(text, " \t\r\n!?.,:;@…"), name)
}

func explicitlyAddressed(text string, candidates []member) *member {
	// An opening address identifies the lead even if the task names teammates.
	var lead *member
	for i, agent := range candidates {
		if strings.TrimSpace(agent.Name) == "" {
			continue
		}
		pattern := `(?i)^\s*@?` + regexp.QuoteMeta(agent.Name) + `\s*[,!:]`
		if regexp.MustCompile(pattern).MatchString(text) {
			if lead != nil {
				return nil
			}
			lead = &candidates[i]
		}
	}
	if lead != nil {
		return lead
	}
	var matched *member
	for i, agent := range candidates {
		if strings.TrimSpace(agent.Name) == "" {
			continue
		}
		name := regexp.QuoteMeta(agent.Name)
		mention := `(?i)(^|[^\pL\pN_./])@` + name + `($|[^\pL\pN_])`
		if !namePing(text, agent.Name) && !regexp.MustCompile(mention).MatchString(text) {
			continue
		}
		if matched != nil {
			return nil
		}
		matched = &candidates[i]
	}
	return matched
}

func peerHandoff(reply turnReply, visible, speaker string, candidates []member, asked []string) *handoff {
	peers := make([]participant, 0, len(candidates))
	for _, candidate := range candidates {
		peers = append(peers, candidate.participant)
	}
	if next := reply.Handoff; next != nil && strings.TrimSpace(next.Agent) != "" {
		// A named assignment already expresses intent to continue, even when the flag is omitted.
		return nextQuestion(&contribution{Continue: true, Target: strings.TrimSpace(next.Agent), Question: next.Question},
			speaker, peers, asked)
	}
	if assignment := addressedAssignment(visible, speaker, peers); assignment != nil {
		return nextQuestion(assignment, speaker, peers, asked)
	}
	if next := reply.Handoff; next != nil {
		return nextQuestion(&contribution{Continue: reply.Continue, Question: next.Question}, speaker, peers, asked)
	}
	return nil
}

var assignmentStart = regexp.MustCompile(`(?i)^(?:please|can you|could you|would you|take|draft|prepare|check|review|write|send|create|run|build|update|join|choose|decide|tell|show|verify|invite|пожалуйста|можешь|сможешь|возьми|займись|подготовь|составь|проверь|напиши|пришли|создай|сделай|запусти|собери|обнови|выбери|реши|скажи|покажи|позови|пригласи)(?:$|[^\pL\pN_])`)

func addressedAssignment(text, speaker string, peers []participant) *contribution {
	var assigned *contribution
	for _, peer := range peers {
		if peer.ID == speaker || strings.TrimSpace(peer.Name) == "" {
			continue
		}
		// Only a vocative at a clause boundary qualifies. Mentions in ordinary prose do not.
		address := regexp.MustCompile(`(?i)(?:^|[.!?:;—–\n])\s*@?` + regexp.QuoteMeta(peer.Name) + `\s*[,：:]\s*([^.!?;\n]*[.!?]?)`)
		for _, match := range address.FindAllStringSubmatch(text, -1) {
			task := strings.TrimSpace(match[1])
			if !strings.HasSuffix(task, "?") && !assignmentStart.MatchString(task) {
				continue
			}
			if assigned != nil && assigned.Target != peer.Name {
				return nil
			}
			if assigned == nil {
				assigned = &contribution{Continue: true, Target: peer.Name, Question: task}
			}
		}
	}
	return assigned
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
	if previous != nil && t.remaining == 1 {
		return nil, requestFailure{code: "budget"}
	}
	if previous == nil {
		if agent := explicitlyAddressed(t.source.Text, candidates); agent != nil {
			return agent, nil
		}
		if t.society.Simulation != nil {
			for i, agent := range candidates {
				if agent.ID == t.society.Simulation.President {
					return &candidates[i], nil
				}
			}
		}
	}
	if len(candidates) == 1 || t.alarm || t.source.RecipientID != "" {
		return &candidates[0], nil
	}

	recent := t.society.thread(t.source, t.source.ID)
	fallback := &candidates[0]
	for i := len(recent) - 1; i >= 0; i-- {
		found := false
		for j := range candidates {
			if recent[i].AgentID == candidates[j].ID {
				fallback = &candidates[j]
				found = true
				break
			}
		}
		if found {
			break
		}
	}
	if t.remaining == 1 {
		return fallback, nil
	}

	roster := make([]string, 0, len(candidates))
	for i, agent := range candidates {
		roster = append(roster, fmt.Sprintf("%d. %s — %s %s", i+1, agent.Name, focus(agent), limitText(agent.Instructions, 100)))
	}
	context := "Candidates:\n" + strings.Join(roster, "\n") + "\nRecent context:\n" + limitText(t.context(recent, 3), 950)
	context += "\nCurrent user message: " + limitText(t.source.Text, 700)
	instruction := "Route a society chat. Return JSON with an integer speaker from the numbered roster. Respond to a user message by choosing the person who owns the current task, was asked, or can advance it. For a peer follow-up, choose 0 if no one can add something concrete, the group is repeating itself, or only the user can unblock it. Do not write to the user."
	if previous != nil && previous.Handoff != nil {
		context += "\nOpen peer question: " + limitText(previous.Handoff.Question, 350)
	}
	router := member{Model: "deepseek-flash"}
	result, err := t.send(ctx, router, []wireMessage{{Role: "system", Content: instruction}, {Role: "user", Content: context}}, nil, true)
	if err != nil && ctx.Err() != nil {
		return nil, ctx.Err()
	}
	var route struct {
		Speaker int `json:"speaker"`
	}
	if err == nil && json.Unmarshal([]byte(result.Content), &route) == nil && route.Speaker > 0 && route.Speaker <= len(candidates) {
		return &candidates[route.Speaker-1], nil
	}
	if previous != nil {
		return nil, nil
	}
	return fallback, nil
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
