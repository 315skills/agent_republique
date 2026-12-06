package main

import (
	"context"
	"encoding/json"
	"path/filepath"
	"testing"
)

func TestGamespaceState(t *testing.T) {
	db, err := openLibrary(filepath.Join(t.TempDir(), "sim.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	w := &workspaceDescriptor{ID: "map", Name: "World", Mode: "play"}
	makeSociety := func(id, preset string) {
		t.Helper()
		value := map[string]any{"id": id, "workspaceID": w.ID, "name": id, "preset": preset, "agents": []map[string]string{{"id": "first", "name": "ari"}, {"id": "second", "name": "bea", "focus": "coordination"}}}
		data, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		if err = addWorkspaceSociety(db, &databaseCommand{ID: id, Workspace: w, Snapshot: data}); err != nil {
			t.Fatal(err)
		}
	}
	makeSociety("north", presidentialRepublic)
	makeSociety("south", "anarcho-capitalism")
	apply := func(id string, action simAction) *societyDocument {
		t.Helper()
		data, err := simulationChange(db, &databaseCommand{ID: id, Workspace: w, Simulation: &action})
		if err != nil {
			t.Fatal(err)
		}
		s, err := openSociety(data)
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	north := apply("north", simAction{Action: "initialize"})
	if north.Simulation.President == "" || north.Simulation.Leadership != "elected" || north.Simulation.Balances["first"] != 100 {
		t.Fatal("missing initial election or balances")
	}
	north = apply("north", simAction{Action: "appointPresident", Target: "first"})
	runner := turnRunner{society: north, source: message{Text: "organize the team"}, remaining: 3}
	selected, err := runner.selectSpeaker(context.Background(), north.Agents, nil)
	if err != nil || selected == nil || selected.ID != "first" {
		t.Fatal("president was not selected")
	}
	for _, action := range []simAction{{Action: "createBank"}, {Action: "foundInstitution", Kind: "army", Title: "Northern defense", Target: "first"}} {
		if _, err := simulationChange(db, &databaseCommand{ID: "north", Workspace: w, Simulation: &action}); err == nil {
			t.Fatal("player bypassed presidential authority")
		}
		if err := north.applySimulation(action, "first", nil); err != nil {
			t.Fatal(err)
		}
	}
	north.dirty = true
	data, err := north.bytes()
	if err != nil {
		t.Fatal(err)
	}
	if err := saveNew(db, "north", data, true); err != nil {
		t.Fatal(err)
	}
	north = apply("north", simAction{Action: "requestPrint", Amount: 100})
	north = apply("north", simAction{Action: "approvePrint", ID: north.Simulation.Requests[0].ID})
	if north.Simulation.Issued != 100 || north.Simulation.Treasury != 100 {
		t.Fatal("money was not issued")
	}
	south := apply("south", simAction{Action: "inject", Amount: 100})
	south = apply("south", simAction{Action: "offer", Kind: "service", Title: "Surveying", Amount: 20, Target: "first"})
	south = apply("south", simAction{Action: "buy", ID: south.Simulation.Offers[0].ID, Target: "second"})
	if south.Simulation.Balances["first"] != 130 || south.Simulation.Balances["second"] != 70 {
		t.Fatal("inflation-adjusted market transfer failed")
	}
	south = apply("south", simAction{Action: "foundInstitution", Kind: "pmc", Title: "Private guard", Target: "first"})
	apply("south", simAction{Action: "joinInstitution", ID: south.Simulation.Institutions[0].ID, Target: "second"})
	apply("south", simAction{Action: "foundInstitution", Kind: "court", Title: "Commercial court", Target: "second"})
	north = apply("north", simAction{Action: "conflict", Target: "south"})
	if north.Simulation.Relations["south"] != "conflict" {
		t.Fatal("missing conflict state")
	}
	snapshots, err := advanceWorkspace(db, w)
	if err != nil || len(snapshots) != 2 {
		t.Fatalf("advance: %d %v", len(snapshots), err)
	}
	for _, data := range snapshots {
		s, err := openSociety(data)
		if err != nil || s.Simulation.Day != 2 {
			t.Fatal("day did not advance consistently")
		}
		if s.ID == "north" && s.Simulation.Treasury != 90 {
			t.Fatal("conflict treasury cost was not applied")
		}
	}
	if _, err = simulationChange(db, &databaseCommand{ID: "north", Workspace: w, Simulation: &simAction{Action: "conflict", Target: "outside"}}); err == nil {
		t.Fatal("cross-workspace conflict was accepted")
	}
}

func TestCreditInjectionValidatesAmountAndWallet(t *testing.T) {
	s, err := openSociety([]byte(`{"id":"test","name":"Treasury","preset":"anarcho-capitalism","agents":[{"id":"member","name":"First"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	s.bootstrapSimulation("play")
	for _, action := range []simAction{{Action: "inject", Amount: 0}, {Action: "inject", Amount: 10001}, {Action: "inject", Amount: 100, Target: "missing"}} {
		if err := s.applySimulation(action, "", nil); err == nil {
			t.Fatalf("invalid injection accepted: %+v", action)
		}
	}
	if s.Simulation.Issued != 0 || s.Simulation.Treasury != 0 || s.Simulation.Balances["member"] != 100 {
		t.Fatal("invalid injection changed balances")
	}
	if err := s.applySimulation(simAction{Action: "inject", Amount: 10000}, "", nil); err != nil {
		t.Fatal(err)
	}
	if err := s.applySimulation(simAction{Action: "inject", Amount: 1, Target: "member"}, "", nil); err != nil {
		t.Fatal(err)
	}
	if s.Simulation.Issued != 10001 || s.Simulation.Treasury != 10000 || s.Simulation.Balances["member"] != 101 {
		t.Fatal("credits did not reach the requested destinations")
	}
}
