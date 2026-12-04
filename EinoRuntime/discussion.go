package main

import (
	"errors"
	"strings"
	"unicode"
)

type participant struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type handoff struct {
	AgentID  string `json:"agentID,omitempty"`
	Question string `json:"question"`
}

type discussionInput struct {
	Participants []participant `json:"participants"`
	PreviousID   string        `json:"previousID,omitempty"`
	Handoff      *handoff      `json:"handoff,omitempty"`
	Published    []string      `json:"published"`
	Questions    []string      `json:"questions"`
	Remaining    *int          `json:"remaining,omitempty"`
}

type contribution struct {
	Text     string `json:"text"`
	Pass     bool   `json:"pass"`
	Continue bool   `json:"continueDiscussion"`
	Target   string `json:"target,omitempty"`
	Question string `json:"question,omitempty"`
}

type discussionCommand struct {
	Type      string        `json:"type"`
	ActorID   string        `json:"actorID,omitempty"`
	Remaining *int          `json:"remaining,omitempty"`
	Reply     *contribution `json:"reply,omitempty"`
}

func discuss(start discussionInput, c *channel) (outbound, error) {
	result := outbound{Type: "result", Version: protocolVersion}
	previous, next, remaining := start.PreviousID, start.Handoff, start.Remaining
	seen := make(map[string]bool)
	for _, text := range start.Published {
		seen[strings.ToLower(text)] = true
	}

	send := func(event outbound, expected string) (discussionCommand, error) {
		event.Version = protocolVersion
		if err := c.out.Encode(event); err != nil {
			return discussionCommand{}, err
		}
		var response discussionCommand
		if err := c.read(&response); err != nil {
			return response, err
		}
		if response.Type != expected {
			return response, errors.New("invalid discussion response")
		}
		return response, nil
	}

	for remaining == nil || *remaining > 0 {
		candidates := make(map[string]participant)
		var actorID string
		for _, peer := range start.Participants {
			if peer.ID == previous {
				continue
			}
			candidates[peer.ID] = peer
			if next != nil && next.AgentID == peer.ID {
				actorID = peer.ID
			}
		}
		if len(candidates) == 0 {
			result.ClearHandoff = true
			return result, nil
		}
		if actorID == "" && len(candidates) == 1 {
			for id := range candidates {
				actorID = id
			}
		}
		if actorID == "" {
			if previous != "" && remaining != nil && *remaining == 1 {
				return result, nil
			}
			selection, err := send(outbound{Type: "select"}, "selection")
			if err != nil {
				return outbound{}, err
			}
			if selection.ActorID == "" {
				result.ClearHandoff = true
				return result, nil
			}
			if _, valid := candidates[selection.ActorID]; !valid {
				return outbound{}, errors.New("discussion selected an unavailable speaker")
			}
			actorID = selection.ActorID
		}
		response, err := send(outbound{Type: "speak", ActorID: actorID}, "speech")
		if err != nil {
			return outbound{}, err
		}
		reply := response.Reply
		if reply == nil {
			return outbound{}, errors.New("discussion received no reply")
		}
		canonical := strings.ToLower(reply.Text)
		if previous != "" && reply.Pass || reply.Text == "" || seen[canonical] {
			result.ClearHandoff = true
			return result, nil
		}
		seen[canonical] = true
		next = nextQuestion(reply, actorID, start.Participants, start.Questions)
		if next != nil {
			start.Questions = append(start.Questions, next.Question)
		}
		committed, err := send(outbound{Type: "commit", ActorID: actorID, Handoff: next}, "committed")
		if err != nil {
			return outbound{}, err
		}
		if next == nil {
			return result, nil
		}
		previous, remaining = actorID, committed.Remaining
	}
	return result, nil
}

func nextQuestion(reply *contribution, speaker string, participants []participant, asked []string) *handoff {
	question := strings.TrimSpace(reply.Question)
	if !reply.Continue || question == "" {
		return nil
	}
	var target string
	var hasPeer bool
	for _, peer := range participants {
		if peer.ID == speaker {
			continue
		}
		hasPeer = true
		if strings.EqualFold(peer.Name, strings.TrimSpace(reply.Target)) {
			target = peer.ID
			break
		}
	}
	if !hasPeer || reply.Target != "" && target == "" {
		return nil
	}
	for _, earlier := range asked {
		if sameQuestion(earlier, question) {
			return nil
		}
	}
	runes := []rune(question)
	if len(runes) > 500 {
		question = string(runes[:500])
	}
	return &handoff{AgentID: target, Question: question}
}

func sameQuestion(first, second string) bool {
	words := func(text string) map[string]bool {
		result := make(map[string]bool)
		for _, word := range strings.FieldsFunc(strings.ToLower(text), func(r rune) bool {
			return !unicode.IsLetter(r) && !unicode.IsNumber(r)
		}) {
			result[word] = true
		}
		return result
	}
	a, b := words(first), words(second)
	common := 0
	for word := range a {
		if b[word] {
			common++
		}
	}
	return len(a) == common && len(b) == common ||
		len(a) >= 5 && len(b) >= 5 && common*4 >= (len(a)+len(b)-common)*3
}
