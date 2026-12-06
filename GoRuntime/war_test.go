package main

import (
	"encoding/json"
	"path/filepath"
	"testing"
)

func TestWarDayDeploysPMCAndPersistsLoss(t *testing.T) {
	db, err := openLibrary(filepath.Join(t.TempDir(), "war.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	space := &workspaceDescriptor{ID: "map", Name: "Frontier", Mode: "play"}
	create := func(id string) *societyDocument {
		t.Helper()
		data, err := json.Marshal(map[string]any{
			"id": id, "name": id, "workspaceID": space.ID, "preset": "anarcho-capitalism",
			"agents":     []map[string]string{{"id": "guard", "name": "Guard"}, {"id": "resident", "name": "Resident"}},
			"messages":   []map[string]string{{"id": "message", "agentID": "guard", "text": "past report"}, {"id": "draft", "recipientID": "guard", "text": "waiting"}},
			"civicState": map[string]any{"outbox": []map[string]string{{"id": "draft", "status": "queued"}}},
		})
		if err != nil {
			t.Fatal(err)
		}
		if err := addWorkspaceSociety(db, &databaseCommand{ID: id, Snapshot: data, Workspace: space}); err != nil {
			t.Fatal(err)
		}
		raw, err := readSociety(db, id)
		if err != nil {
			t.Fatal(err)
		}
		s, err := openSociety(raw)
		if err != nil {
			t.Fatal(err)
		}
		return s
	}
	north, south := create("north"), create("south")
	if err := north.applySimulation(simAction{Action: "foundInstitution", Kind: "pmc", Title: "Guard Company"}, "guard", nil); err != nil {
		t.Fatal(err)
	}
	unit := north.Simulation.Institutions[0].ID
	if err := north.applySimulation(simAction{Action: "deployDefense", ID: unit}, "resident", nil); err == nil {
		t.Fatal("non-owner deployed company")
	}
	if len(north.defenders()) != 0 {
		t.Fatal("off-duty company contributed strength")
	}
	if err := north.applySimulation(simAction{Action: "deployDefense", ID: unit}, "guard", nil); err != nil || len(north.defenders()) != 1 {
		t.Fatal("active company did not contribute strength", err)
	}

	north.dirty = true
	save := func() {
		t.Helper()
		data, err := north.bytes()
		if err != nil {
			t.Fatal(err)
		}
		if err := saveNew(db, north.ID, data, true); err != nil {
			t.Fatal(err)
		}
	}
	save()
	if _, err := advanceWorkspace(db, space); err != nil {
		t.Fatal(err)
	}
	raw, err := readSociety(db, north.ID)
	if err != nil {
		t.Fatal(err)
	}
	north, err = openSociety(raw)
	if err != nil || len(north.Simulation.Fallen) != 0 {
		t.Fatal("peace produced a loss", err)
	}
	day := north.Simulation.Day + 1
	for rollWarLoss(north, south, north.defenders(), 0, day).member == "" {
		day++
	}
	north.Simulation.Day = day - 1
	north.Simulation.Relations[south.ID] = "conflict"
	north.dirty = true
	save()
	if _, err := advanceWorkspace(db, space); err != nil {
		t.Fatal(err)
	}
	raw, err = readSociety(db, north.ID)
	if err != nil {
		t.Fatal(err)
	}
	north, err = openSociety(raw)
	if err != nil {
		t.Fatal(err)
	}
	losses := north.Simulation.Fallen
	if len(losses) != 1 || losses[0].ID != "guard" || losses[0].Day != day || losses[0].Front != "south" ||
		north.agent("guard") != nil || north.agent("resident") == nil || north.Simulation.Institutions[0].Deployed {
		t.Fatalf("unexpected battle result: %+v", losses)
	}
	if len(north.Messages) != 2 || north.Messages[0].Text != "past report" || north.Messages[0].SenderName != "Guard" {
		t.Fatal("history was lost when the guard died")
	}
	var outbox []struct{ Status string }
	if err := json.Unmarshal(north.civic["outbox"], &outbox); err != nil || len(outbox) != 1 || outbox[0].Status != "failed" {
		t.Fatal("outgoing messages to the dead agent were not stopped", err)
	}
}
