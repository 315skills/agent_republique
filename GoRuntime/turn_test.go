package main

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func TestPortableTurnResumesWithGoAndPreservesLegacyState(t *testing.T) {
	fixture := []byte(`{"id":"49528356-A5F6-4E3A-978E-7DECA62CEBFB","name":"Existing Workshop","model":"fixture","preset":"collectivist-anarchism",
       "connection":{"provider":"DeepSeek","kind":"apiKey","slot":"deepseek.shared"},"messages":[],"associations":[],"views":[],
       "futureSetting":{"keep":[1,2,3]},"agents":[{"id":"763E68DA-CBD2-44C7-B863-028EB10B6297","name":"luna","mascot":{"shape":"circle","tint":"blue"},"userNote":"preserve me"},
       {"id":"D5730E0A-4820-4E69-AC99-33114565B011","name":"veko","mascot":{"shape":"heart","tint":"pink"}}]}`)
	s, err := openSociety(fixture)
	if err != nil {
		t.Fatal(err)
	}
	user := message{ID: civicID(), Text: "luna, plan a workshop", Date: swiftNow()}
	selected := 0
	runner := turnRunner{society: s, source: user, remaining: 1}
	runner.http = func(_ context.Context, _ connection, _ string, messages []wireMessage, _ []wireTool, noThinking bool) (*wireMessage, error) {
		content := `{"ready":true,"fit":3}`
		if noThinking {
			selected++
			switch selected {
			case 1:
				if !strings.Contains(messages[0].Content, "You are luna") {
					t.Error("wrong opener")
				}
				content = `{"text":"veko, would you help?","continueDiscussion":true,"handoff":{"agent":"veko","question":"would you help?"},"association":{"action":"create","name":"Workshop","kind":"working","target":"veko"}}`
			case 2:
				prompt := messages[len(messages)-1].Content
				if strings.Contains(prompt, "Current user message:") || !strings.Contains(prompt, "Latest peer message from luna") {
					t.Error("the peer turn did not receive the previous speaker's context")
				}
				content = `{"text":"yes, i'm in.","association":{"action":"accept","name":"Workshop"},"continueDiscussion":false}`
			}
		}
		return &wireMessage{Role: "assistant", Content: content}, nil
	}
	if err := runner.run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(s.Messages) != 2 || s.Messages[1].Handoff == nil {
		t.Fatalf("expected a pending handoff: %#v", s.Messages)
	}
	snapshot, err := s.bytes()
	if err != nil {
		t.Fatal(err)
	}
	reloaded, err := openSociety(snapshot)
	if err != nil {
		t.Fatal(err)
	}
	runner.society = reloaded
	runner.remaining = 3
	if err := runner.run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if len(reloaded.Messages) != 3 || reloaded.Messages[2].AgentID != reloaded.Agents[1].ID ||
		len(reloaded.social.Groups) != 1 || len(reloaded.social.Groups[0].Members) != 2 || reloaded.Messages[2].Handoff != nil {
		t.Fatalf("unexpected resumed result: %+v / %+v", reloaded.Messages, reloaded.social.Groups)
	}
	snapshot, err = reloaded.bytes()
	if err != nil {
		t.Fatal(err)
	}
	var saved object
	if err = json.Unmarshal(snapshot, &saved); err != nil {
		t.Fatal(err)
	}
	if string(saved["futureSetting"]) != "{\"keep\":[1,2,3]}" || !strings.Contains(string(saved["agents"]), "preserve me") {
		t.Fatal("unknown data or user note was replaced")
	}
}

func TestPresidentialTurnRecoversInvalidFinalReplyWithoutRepeatingTool(t *testing.T) {
	s, err := openSociety([]byte(`{"id":"test","name":"Test","preset":"presidential-republic","model":"deepseek-flash","agents":[{"id":"president","name":"luna"},{"id":"peer","name":"veko"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	s.bootstrapSimulation("play")
	s.Simulation.President = "president"
	user := message{ID: civicID(), Text: "привет, кто нибудь возглавит общество?", Date: swiftNow()}
	runner := turnRunner{society: s, source: user, remaining: 3}
	calls := 0
	runner.http = func(_ context.Context, _ connection, _ string, history []wireMessage, tools []wireTool, _ bool) (*wireMessage, error) {
		calls++
		if !strings.Contains(history[0].Content, "You are the president.") {
			t.Fatal("expected the president to respond")
		}
		answer := &wireMessage{Role: "assistant"}
		switch calls {
		case 1:
			if err := json.Unmarshal([]byte(`{"tool_calls":[{"id":"task","type":"function","function":{"name":"create_task","arguments":"{\"title\":\"план встречи\"}"}}]}`), answer); err != nil {
				t.Fatal(err)
			}
		case 2:
			answer.Content = `{"text":`
		case 3:
			if len(tools) != 0 || !strings.Contains(history[0].Content, "could not be read") ||
				history[len(history)-1].Role != "tool" {
				t.Fatal("repair must keep the original tool result and close tools")
			}
			answer.Content = "```json\n" + `{"text":"да, я возглавлю общество.","simulation":{"amount":"100"},"wakeMinutes":"soon"}` + "\n```"
		default:
			t.Fatal("unexpected extra request")
		}
		return answer, nil
	}
	if err := runner.run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if calls != 3 || len(s.Messages) != 2 || s.Messages[1].Text != "да, я возглавлю общество." || len(s.tasks) != 1 {
		t.Fatalf("want one reply and one task after repair, got %d calls, %d messages and %d tasks", calls, len(s.Messages), len(s.tasks))
	}
}
