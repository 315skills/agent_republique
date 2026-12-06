package main

import (
	"context"
	"strings"
	"testing"
)

func TestSemanticRouterAndDirectWake(t *testing.T) {
	novi := member{participant: participant{ID: "first", Name: "novi"}, Model: "agent-fixture"}
	veko := member{participant: participant{ID: "second", Name: "veko"}, Model: "agent-fixture"}
	luna := member{participant: participant{ID: "third", Name: "luna"}}
	roster := []member{novi, veko, luna}
	s := &societyDocument{Agents: roster}
	runner := &turnRunner{society: s, source: message{Text: "ну так… делаете?"}, remaining: 5}
	calls := 0
	routerChoice := 2
	runner.http = func(_ context.Context, _ connection, model string, messages []wireMessage, tools []wireTool, noThinking bool) (*wireMessage, error) {
		calls++
		if model != "deepseek-flash" || !noThinking || len(tools) != 0 || !strings.Contains(messages[1].Content, "luna") {
			t.Fatal("wrong routing request")
		}
		response := `{"speaker":2}`
		if routerChoice == 0 {
			response = `{"speaker":0}`
		}
		return &wireMessage{Role: "assistant", Content: response}, nil
	}
	selected, err := runner.selectSpeaker(context.Background(), roster, nil)
	if err != nil || selected == nil || selected.ID != veko.ID || calls != 1 || runner.remaining != 4 {
		t.Fatalf("route: %v %v %d", selected, err, calls)
	}
	for _, text := range []string{"@novi дай готовый код", "novi????", "novi, покажи черновик"} {
		runner.source.Text = text
		selected, err = runner.selectSpeaker(context.Background(), roster, nil)
		if err != nil || selected == nil || selected.ID != novi.ID || calls != 1 {
			t.Fatalf("direct wake %q: %v %v %d", text, selected, err, calls)
		}
	}
	routerChoice = 0
	previous := &message{AgentID: novi.ID, Handoff: &handoff{Question: "Нужен ли ещё чей-то ответ?"}}
	selected, err = runner.selectSpeaker(context.Background(), roster, previous)
	if err != nil || selected != nil || calls != 2 {
		t.Fatalf("abstention route: %v %v %d", selected, err, calls)
	}
	previous.Handoff.AgentID = luna.ID
	selected, err = runner.selectSpeaker(context.Background(), roster, previous)
	if err != nil || selected == nil || selected.ID != luna.ID || calls != 2 {
		t.Fatalf("explicit handoff: %v %v %d", selected, err, calls)
	}
}

func TestAssociationAbstentionIsRecordedWithoutMembership(t *testing.T) {
	roster := []participant{{ID: "first", Name: "novi"}, {ID: "second", Name: "veko"}}
	create, abstain, invite := "create", "abstain", "invite"
	job := civicInput{Participants: roster, Actor: "first", Preset: "collectivist-anarchism",
		Association: &associationAction{Action: &create, Name: "Гильдия", Target: "veko", Kind: "working"}}
	job.State = job.apply()
	job.Actor = "second"
	job.Association = &associationAction{Action: &abstain, Name: "Гильдия"}
	job.State = job.apply()
	if len(job.State.Groups[0].Members) != 1 || job.State.Invitations[0].Status != "abstained" || job.State.Events[0].Kind != "abstained" {
		t.Fatalf("unexpected abstention state: %+v", job.State)
	}
	job.Actor = "first"
	job.Association = &associationAction{Action: &invite, Name: "Гильдия", Target: "veko"}
	job.State = job.apply()
	if len(job.State.Invitations) != 1 {
		t.Fatal("the same sender immediately invited the agent again")
	}
}

func TestInlinePresidentialAssignmentDeliversPeerTurn(t *testing.T) {
	s, err := openSociety([]byte(`{"id":"test","name":"Test","preset":"presidential-republic","model":"fixture","agents":[{"id":"president","name":"theo"},{"id":"delegate","name":"halo"},{"id":"observer","name":"viro"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	s.bootstrapSimulation("play")
	s.Simulation.President = "president"
	user := message{ID: civicID(), Text: "привет, кто нибудь возглавит общество?", Date: swiftNow()}
	runner := turnRunner{society: s, source: user, remaining: 12}
	calls := 0
	runner.http = func(_ context.Context, _ connection, _ string, messages []wireMessage, _ []wireTool, _ bool) (*wireMessage, error) {
		calls++
		switch calls {
		case 1:
			if !strings.Contains(messages[0].Content, "You are theo") {
				t.Fatal("expected the president to respond first")
			}
			return &wireMessage{Role: "assistant", Content: `{"text":"я президент и уже веду — а вот рабочий блок нужен: halo, возьми на себя свод правил и приоритетов на первые сессии, чтобы у нас были общие ориентиры. как соберёте первых участников, viro проверит, что правила не противоречат нашим решениям."}`}, nil
		case 2:
			if !strings.Contains(messages[0].Content, "You are halo") ||
				!strings.Contains(messages[1].Content, "Task or question passed to you: возьми на себя свод правил") {
				t.Fatal("expected the concrete assignment to reach halo directly")
			}
			return &wireMessage{Role: "assistant", Content: `{"text":"возьму. первый приоритет — записать правила принятия решений."}`}, nil
		default:
			t.Fatal("unexpected extra request")
			return nil, nil
		}
	}
	if err := runner.run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if calls != 2 || len(s.Messages) != 3 || s.Messages[1].Handoff == nil ||
		s.Messages[1].Handoff.AgentID != "delegate" || s.Messages[2].AgentID != "delegate" ||
		s.Messages[2].AddressedAgentID != "president" || s.Messages[2].Handoff != nil {
		t.Fatalf("assignment did not finish in one reply from each agent: %+v", s.Messages)
	}
}

func TestPeerHandoffDistinguishesAssignmentsFromMentions(t *testing.T) {
	candidates := []member{
		{participant: participant{ID: "one", Name: "theo"}},
		{participant: participant{ID: "two", Name: "halo"}},
		{participant: participant{ID: "three", Name: "viro"}},
	}
	for _, test := range []struct {
		name, text string
		reply      turnReply
		asked      []string
		want       string
	}{
		{name: "explicit question", text: "один вопрос: Halo, когда закончим?", want: "two"},
		{name: "structured without flag", reply: turnReply{Handoff: &turnHandoff{Agent: "halo", Question: "draft the rules"}}, want: "two"},
		{name: "descriptive mention", text: "halo возьмёт правила, viro проверит результат."},
		{name: "thanks", text: "спасибо за работу. halo, отличная идея."},
		{name: "ambiguous", text: "halo, подготовь правила. viro, напиши план."},
		{name: "repeated", text: "halo, напиши план.", asked: []string{"напиши план"}},
	} {
		t.Run(test.name, func(t *testing.T) {
			got := ""
			if next := peerHandoff(test.reply, test.text, "one", candidates, test.asked); next != nil {
				got = next.AgentID
			}
			if got != test.want {
				t.Fatalf("target = %q, want %q", got, test.want)
			}
		})
	}
}

func TestPresidentialReactionCannotStartDelegationOrChangeGameState(t *testing.T) {
	s, err := openSociety([]byte(`{"id":"test","name":"Test","preset":"presidential-republic","model":"fixture","agents":[{"id":"president","name":"theo"},{"id":"delegate","name":"viro"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	s.bootstrapSimulation("play")
	s.Simulation.President = "president"
	user := message{ID: civicID(), Text: "нифига ты деловой вензель", Date: swiftNow()}
	runner := turnRunner{society: s, source: user, remaining: 12}
	calls := 0
	runner.http = func(_ context.Context, _ connection, _ string, messages []wireMessage, tools []wireTool, _ bool) (*wireMessage, error) {
		calls++
		if calls != 1 || len(tools) != 0 || !strings.Contains(messages[0].Content, "greeting, joke or reaction") {
			t.Fatal("expected a single conversational reply with tools closed")
		}
		return &wireMessage{Role: "assistant", Content: `{"text":"вензель при мне. viro, подготовь запись.","simulation":{"action":"createBank"},"handoff":{"agent":"viro","question":"подготовь запись"},"wakeMinutes":1}`}, nil
	}
	if err := runner.run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if calls != 1 || len(s.Messages) != 2 || s.Messages[1].Handoff != nil ||
		s.Simulation.Bank != nil || len(s.Agents[0].Alarms) != 0 {
		t.Fatal("a reaction became a task or changed state")
	}
	for _, request := range []string{"привет, кто нибудь возглавит общество?", "ого, создай банк", "лол, давай выборы", "ого, назначь вице-президента", "спасибо, @theo продолжи"} {
		if casualReaction(request) {
			t.Errorf("a request was mistaken for a reaction: %q", request)
		}
	}
}

func TestRejectedBankActionStopsDependentHandoff(t *testing.T) {
	s, err := openSociety([]byte(`{"id":"test","name":"Test","preset":"presidential-republic","model":"fixture","agents":[{"id":"president","name":"theo"},{"id":"delegate","name":"viro"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	s.bootstrapSimulation("play")
	s.Simulation.President = "president"
	user := message{ID: civicID(), Text: "@viro создай центральный банк", Date: swiftNow()}
	runner := turnRunner{society: s, source: user, remaining: 12}
	calls := 0
	runner.http = func(_ context.Context, _ connection, _ string, messages []wireMessage, _ []wireTool, _ bool) (*wireMessage, error) {
		calls++
		if calls != 1 || !strings.Contains(messages[0].Content, `"Bank":null`) {
			t.Fatal("expected a single turn grounded in the actual game state")
		}
		return &wireMessage{Role: "assistant", Content: `{"text":"пытаюсь создать банк с капиталом 100 кредитов.","simulation":{"action":"createBank","amount":100},"handoff":{"agent":"theo","question":"подтверди запись и открой рынок"}}`}, nil
	}
	if err := runner.run(context.Background()); err != nil {
		t.Fatal(err)
	}
	if calls != 1 || len(s.Messages) != 2 || s.Messages[1].Handoff != nil || s.Simulation.Bank != nil ||
		!strings.Contains(s.Messages[1].Text, "only the president can create") {
		t.Fatal("rejected action was treated as successful or handed off")
	}
	if err := s.applySimulation(simAction{Action: "createBank", Amount: 100}, "president", nil); err == nil || s.Simulation.Bank != nil {
		t.Fatal("bank creation accepted an unsupported starting capital")
	}
	if err := s.applySimulation(simAction{Action: "createBank"}, "president", nil); err != nil || s.Simulation.Bank == nil {
		t.Fatal("authorized bank creation stopped working", err)
	}
}
