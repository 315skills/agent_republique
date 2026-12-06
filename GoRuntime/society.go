package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"time"
)

type object = map[string]json.RawMessage

type connection struct {
	Provider string `json:"provider"`
	Slot     string `json:"slot"`
}

type member struct {
	WakeReason string `json:"wakeReason"`
	participant
	Model        string          `json:"model"`
	Connection   *connection     `json:"connection"`
	Mascot       json.RawMessage `json:"mascot"`
	Focus        string          `json:"focus"`
	Instructions string          `json:"instructions"`
	Memories     []string        `json:"memories"`
	Traits       []string        `json:"traits"`
	Alarms       []float64       `json:"alarms"`
}

type message struct {
	ArchivedGameText string          `json:"archivedGameText,omitempty"`
	ID               string          `json:"id"`
	Text             string          `json:"text"`
	Date             float64         `json:"date"`
	AgentID          string          `json:"agentID,omitempty"`
	RecipientID      string          `json:"recipientID,omitempty"`
	ThreadID         string          `json:"threadID,omitempty"`
	AddressedAgentID string          `json:"addressedAgentID,omitempty"`
	InReplyTo        string          `json:"inReplyTo,omitempty"`
	SenderName       string          `json:"senderName,omitempty"`
	SenderMascot     json.RawMessage `json:"senderMascot,omitempty"`
	Handoff          *handoff        `json:"discussionHandoff,omitempty"`
}

type insight struct {
	ArchivedGameText string  `json:"archivedGameText,omitempty"`
	ID               string  `json:"id"`
	Agent            string  `json:"agent"`
	Kind             string  `json:"kind"`
	Text             string  `json:"text"`
	Source           string  `json:"source"`
	Private          bool    `json:"privateChat"`
	Date             float64 `json:"date"`
}

type boardTask struct {
	task
	AgentID string  `json:"agentID"`
	Private bool    `json:"privateChat"`
	Source  string  `json:"source"`
	Updated float64 `json:"updated"`
}

type societyDocument struct {
	Simulation  *simulation `json:"simulation,omitempty"`
	plugins     plugins
	ID          string       `json:"id"`
	Name        string       `json:"name"`
	Preset      string       `json:"preset"`
	Model       string       `json:"model"`
	Connection  connection   `json:"connection"`
	Views       []string     `json:"views"`
	Agents      []member     `json:"agents"`
	Messages    []message    `json:"messages"`
	Groups      []civicGroup `json:"associations"`
	root        object
	civic       object
	rawMessages []object
	rawAgents   []object
	insights    []insight
	tasks       []boardTask
	social      civicResult
	events      []json.RawMessage
	dirty       bool
}

func decodeField[T any](into *T, data json.RawMessage) error {
	if len(data) == 0 {
		return nil
	}
	return json.Unmarshal(data, into)
}

func openSociety(data []byte) (*societyDocument, error) {
	var s societyDocument
	if err := json.Unmarshal(data, &s); err != nil {
		return nil, err
	}
	if err := json.Unmarshal(data, &s.root); err != nil {
		return nil, err
	}
	if s.ID == "" || s.Name == "" {
		return nil, fmt.Errorf("invalid society snapshot")
	}
	if err := decodeField(&s.civic, s.root["civicState"]); err != nil {
		return nil, err
	}
	if err := decodeField(&s.plugins, s.civic["plugins"]); err != nil {
		return nil, err
	}
	if s.civic == nil {
		s.civic = make(object)
	}
	for _, field := range []struct {
		dst any
		raw json.RawMessage
	}{
		{&s.rawMessages, s.root["messages"]}, {&s.rawAgents, s.root["agents"]},
		{&s.insights, s.civic["insights"]}, {&s.tasks, s.civic["agentTasks"]},
		{&s.social.Invitations, s.civic["invitations"]}, {&s.social.Decisions, s.civic["decisions"]}, {&s.events, s.civic["events"]},
	} {
		if len(field.raw) != 0 {
			if err := json.Unmarshal(field.raw, field.dst); err != nil {
				return nil, err
			}
		}
	}
	s.social.Groups = s.Groups
	s.social.Pools = make(map[string]map[string]int)
	var pairs []json.RawMessage
	if err := decodeField(&pairs, s.civic["pools"]); err != nil {
		return nil, err
	}
	if len(pairs)%2 != 0 {
		return nil, fmt.Errorf("invalid resource pools")
	}
	for i := 0; i < len(pairs); i += 2 {
		var key string
		var value map[string]int
		if err := json.Unmarshal(pairs[i], &key); err != nil {
			return nil, err
		}
		if err := json.Unmarshal(pairs[i+1], &value); err != nil {
			return nil, err
		}
		s.social.Pools[key] = value
	}
	s.archiveWorkEconomy()
	return &s, nil
}

func swiftNow() float64 { return float64(time.Now().UnixNano())/1e9 - 978307200 }

func putJSON(fields object, key string, value any) {
	data, err := json.Marshal(value)
	if err != nil {
		panic(err)
	} // Callers supply only validated state types and decoded raw JSON.
	fields[key] = data
}

func (s *societyDocument) appendMessage(entry message) {
	var fields object
	data, _ := json.Marshal(entry)
	_ = json.Unmarshal(data, &fields)
	s.Messages = append(s.Messages, entry)
	s.rawMessages = append(s.rawMessages, fields)
	s.dirty = true
}

func (s *societyDocument) clearPending(id string) {
	for i, v := range s.Messages {
		if v.ID == id && v.Handoff != nil {
			s.Messages[i].Handoff = nil
			delete(s.rawMessages[i], "discussionHandoff")
			s.dirty = true
			return
		}
	}
}

func initialized[T any](items []T) []T {
	if items == nil {
		return []T{}
	}
	return items
}

func (s *societyDocument) bytes() (json.RawMessage, error) {
	if s.dirty {
		putJSON(s.root, "preset", s.Preset)
		if s.Simulation != nil {
			putJSON(s.root, "simulation", s.Simulation)
		}
		putJSON(s.root, "agents", initialized(s.rawAgents))
		putJSON(s.root, "messages", initialized(s.rawMessages))
		putJSON(s.root, "associations", initialized(s.social.Groups))
		putJSON(s.civic, "invitations", initialized(s.social.Invitations))
		putJSON(s.civic, "decisions", initialized(s.social.Decisions))
		putJSON(s.civic, "insights", initialized(s.insights))
		putJSON(s.civic, "agentTasks", initialized(s.tasks))
		putJSON(s.civic, "events", initialized(s.events))
		poolIDs := make([]string, 0, len(s.social.Pools))
		for id := range s.social.Pools {
			poolIDs = append(poolIDs, id)
		}
		sort.Strings(poolIDs)
		pools := make([]any, 0, len(poolIDs)*2)
		for _, id := range poolIDs {
			pools = append(pools, id, s.social.Pools[id])
		}
		putJSON(s.civic, "pools", pools)
		for _, field := range []struct {
			key   string
			value any
		}{
			{"requestLimit", 12}, {"revision", 0}, {"outbox", []any{}},
		} {
			if _, exists := s.civic[field.key]; !exists {
				putJSON(s.civic, field.key, field.value)
			}
		}
		putJSON(s.root, "civicState", s.civic)
	}
	return json.Marshal(s.root)
}

func (s *societyDocument) agent(id string) *member {
	for i := range s.Agents {
		if s.Agents[i].ID == id {
			return &s.Agents[i]
		}
	}
	return nil
}

func (s *societyDocument) name(id string) string {
	if agent := s.agent(id); agent != nil {
		return agent.Name
	}
	if id == "" {
		return "You"
	}
	if s.Simulation != nil {
		for _, casualty := range s.Simulation.Fallen {
			if casualty.ID == id {
				return casualty.Name
			}
		}
	}
	return "former member"
}

func (s *societyDocument) thread(source message, skip ...string) []message {
	messages := []message{}
	for _, entry := range s.Messages {
		if entry.RecipientID != source.RecipientID || entry.ThreadID != source.ThreadID || entry.ArchivedGameText != "" {
			continue
		}
		omit := false
		for _, id := range skip {
			if entry.ID == id {
				omit = true
				break
			}
		}
		if !omit {
			messages = append(messages, entry)
		}
	}
	return messages
}

func (s *societyDocument) memories(agent member, kind, topic string, collective bool, limit int) []string {
	terms := keywords(topic)
	type scored struct {
		entry insight
		rank  int
	}
	var visible []scored
	tracked := make(map[string]bool)
	for _, entry := range s.insights {
		if entry.Agent != agent.ID || entry.Kind != kind || entry.ArchivedGameText != "" {
			continue
		}
		tracked[entry.Text] = true
		if collective && entry.Private {
			continue
		}
		rank := 0
		for term := range keywords(entry.Text) {
			if terms[term] {
				rank++
			}
		}
		visible = append(visible, scored{entry, rank})
	}
	sort.SliceStable(visible, func(i, j int) bool {
		if visible[i].rank == visible[j].rank {
			return visible[i].entry.Date > visible[j].entry.Date
		}
		return visible[i].rank > visible[j].rank
	})
	var result []string
	for _, value := range visible {
		result = append(result, value.entry.Text)
	}
	if !collective {
		previous := agent.Memories
		if kind == "trait" {
			previous = agent.Traits
		}
		for i := len(previous) - 1; i >= 0; i-- {
			if !tracked[previous[i]] {
				result = append(result, previous[i])
			}
		}
	}
	return result[:min(limit, len(result))]
}

func (s *societyDocument) recordInsight(actor, kind, text string, entry message) {
	length := 120
	if kind == "memory" {
		length = 600
	}
	text = cleanCivic(text, length)
	private := entry.RecipientID != ""
	if text == "" {
		return
	}
	for _, existing := range s.insights {
		if existing.Agent == actor && existing.Kind == kind && existing.Private == private && strings.EqualFold(existing.Text, text) {
			return
		}
	}
	s.insights = append(s.insights, insight{ID: civicID(), Agent: actor, Kind: kind, Text: text, Source: entry.ID, Private: private, Date: entry.Date})
	s.dirty = true
	if !private {
		detail := "Recorded a memory."
		if kind == "trait" {
			detail = "Developed a trait."
		}
		s.log("observed", actor, entry.ID, detail)
	}
}

func (s *societyDocument) log(kind, actor, source, detail string) {
	data, _ := json.Marshal(civicEvent{ID: civicID(), Date: swiftNow(), Kind: kind, Actor: actor, Message: source, Detail: detail})
	s.events = append(s.events, data)
}

func (s *societyDocument) recordTasks(changes []task, actor string, entry message) {
	private := entry.RecipientID != ""
	for _, change := range changes[:min(8, len(changes))] {
		count, index := 0, -1
		for i, item := range s.tasks {
			if item.ID == change.ID {
				index = i
				break
			}
			if item.AgentID == actor && item.Private == private {
				count++
			}
		}
		if index >= 0 {
			old := &s.tasks[index]
			if old.AgentID != actor || old.Private != private || old.Status == change.Status {
				continue
			}
			old.Status, old.Source, old.Updated = change.Status, entry.ID, entry.Date
			if !private {
				s.log("taskChanged", actor, entry.ID, old.Title+" → "+old.Status+".")
			}
			continue
		}
		title := cleanCivic(change.Title, 120)
		if count >= 48 || title == "" {
			continue
		}
		change.Title = title
		s.tasks = append(s.tasks, boardTask{change, actor, private, entry.ID, entry.Date})
		if !private {
			s.log("taskChanged", actor, entry.ID, "Added task: "+title+".")
		}
	}
}
