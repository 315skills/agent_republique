package main

import (
	"encoding/json"
	"path/filepath"
	"testing"
)

func TestWorkspaceHoldsTwoSocietiesAndKeepsLegacySnapshots(t *testing.T) {
	db, err := openLibrary(filepath.Join(t.TempDir(), "library.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	legacy := []byte(`{"id":"legacy","name":"Earlier society","messages":[{"text":"keep this"}]}`)
	if err := saveNew(db, "legacy", legacy, false); err != nil {
		t.Fatal(err)
	}
	workspace := &workspaceDescriptor{ID: "space", Name: "World", Mode: "play"}
	newCommand := func(id string, w *workspaceDescriptor) *databaseCommand {
		data, err := json.Marshal(map[string]string{"id": id, "workspaceID": w.ID})
		if err != nil {
			t.Fatal(err)
		}
		return &databaseCommand{ID: id, Snapshot: data, Workspace: w}
	}
	for _, id := range []string{"first", "second"} {
		if err := addWorkspaceSociety(db, newCommand(id, workspace)); err != nil {
			t.Fatal(err)
		}
	}
	if err := addWorkspaceSociety(db, newCommand("second", &workspaceDescriptor{ID: "orphan", Name: "Invalid", Mode: "work"})); err == nil {
		t.Fatal("duplicate society should roll back workspace creation")
	}
	workspaces := 0
	if err := listWorkspaces(db, func(data []byte) error {
		workspaces++
		var stored workspaceDescriptor
		if err := json.Unmarshal(data, &stored); err != nil {
			return err
		}
		if stored != *workspace {
			t.Fatalf("unexpected workspace: %+v", stored)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if workspaces != 1 {
		t.Fatalf("got %d workspaces", workspaces)
	}
	old, err := readSociety(db, "legacy")
	if err != nil || string(old) != string(legacy) {
		t.Fatalf("legacy changed: %s %v", old, err)
	}
	for _, id := range []string{"first", "second"} {
		data, err := readSociety(db, id)
		if err != nil || string(data) != string(newCommand(id, workspace).Snapshot) {
			t.Fatalf("invalid member: %s %v", data, err)
		}
	}
}

func TestRemoveWorkspaceKeepsOtherSocietiesAndChat(t *testing.T) {
	db, err := openLibrary(filepath.Join(t.TempDir(), "remove.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	w := &workspaceDescriptor{ID: "first", Name: "First", Mode: "work"}
	for _, id := range []string{"a", "b"} {
		data, err := json.Marshal(map[string]string{"id": id, "workspaceID": w.ID})
		if err != nil {
			t.Fatal(err)
		}
		if err = addWorkspaceSociety(db, &databaseCommand{ID: id, Workspace: w, Snapshot: data}); err != nil {
			t.Fatal(err)
		}
	}
	if err = saveNew(db, "legacy", []byte(`{"id":"legacy","name":"Earlier society"}`), false); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"first", "legacy"} {
		if _, err = db.Exec("INSERT INTO workspace_messages(workspace_id,snapshot) VALUES(?,?)", id, []byte(`{"text":"history"}`)); err != nil {
			t.Fatal(err)
		}
	}
	if err = removeWorkspace(db, "first"); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"a", "b"} {
		data, err := readSociety(db, id)
		if err != nil || data != nil {
			t.Fatalf("society %s still exists: %v", id, err)
		}
	}
	if data, err := readSociety(db, "legacy"); err != nil || data == nil {
		t.Fatal("unrelated legacy society was removed")
	}
	var count int
	if err = db.QueryRow("SELECT COUNT(*) FROM workspace_messages WHERE workspace_id='legacy'").Scan(&count); err != nil || count != 1 {
		t.Fatal("unrelated chat was removed")
	}
	if err = db.QueryRow("SELECT COUNT(*) FROM workspace_messages WHERE workspace_id='first'").Scan(&count); err != nil || count != 0 {
		t.Fatal("deleted workspace chat remains")
	}
	if err = db.QueryRow("SELECT COUNT(*) FROM workspaces WHERE id='first'").Scan(&count); err != nil || count != 0 {
		t.Fatal("workspace descriptor remains")
	}
	if err = removeWorkspace(db, "legacy"); err != nil {
		t.Fatal(err)
	}
	if data, err := readSociety(db, "legacy"); err != nil || data != nil {
		t.Fatal("implicit legacy workspace remains")
	}
}

func TestClearWorkspaceChatKeepsSpaceAndOtherHistory(t *testing.T) {
	path := filepath.Join(t.TempDir(), "clear.sqlite")
	db, err := openLibrary(path)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	space := &workspaceDescriptor{ID: "one", Name: "One", Mode: "work"}
	member := []byte(`{"id":"member","workspaceID":"one"}`)
	if err := addWorkspaceSociety(db, &databaseCommand{ID: "member", Snapshot: member, Workspace: space}); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"one", "two", "one"} {
		if _, err := db.Exec("INSERT INTO workspace_messages(workspace_id,snapshot) VALUES(?,?)", id, []byte(`{"text":"history"}`)); err != nil {
			t.Fatal(err)
		}
	}
	cmd := input{Version: protocolVersion, Operation: "workspaceChatClear", Database: &databaseCommand{Path: path, ID: "one"}}
	if _, err := dispatch(cmd, nil); err != nil {
		t.Fatal(err)
	}
	for id, expected := range map[string]int{"one": 0, "two": 1} {
		var count int
		if err := db.QueryRow("SELECT COUNT(*) FROM workspace_messages WHERE workspace_id=?", id).Scan(&count); err != nil || count != expected {
			t.Fatalf("space %s: got %d messages, want %d (%v)", id, count, expected, err)
		}
	}
	var name string
	if err := db.QueryRow("SELECT name FROM workspaces WHERE id=?", space.ID).Scan(&name); err != nil || name != space.Name {
		t.Fatalf("workspace changed: %q, %v", name, err)
	}
	if data, err := readSociety(db, "member"); err != nil || string(data) != string(member) {
		t.Fatalf("society changed: %s, %v", data, err)
	}
}
