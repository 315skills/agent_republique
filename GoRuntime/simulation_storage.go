package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"sort"
)

func (s *societyDocument) workspaceID() string {
	var id string
	if decodeField(&id, s.root["workspaceID"]) != nil || id == "" {
		return s.ID
	}
	return id
}

func simulationChange(db *sql.DB, d *databaseCommand) ([]byte, error) {
	if d.Workspace == nil || d.Simulation == nil {
		return nil, errors.New("missing simulation command")
	}
	for range 8 {
		original, err := readSociety(db, d.ID)
		if err != nil {
			return nil, err
		}
		s, err := openSociety(original)
		if err != nil {
			return nil, err
		}
		id := s.workspaceID()
		if id != d.Workspace.ID {
			return nil, errors.New("society outside selected workspace")
		}
		mode := d.Workspace.Mode
		if err = db.QueryRow("SELECT mode FROM workspaces WHERE id = ?", id).Scan(&mode); err != nil {
			if !errors.Is(err, sql.ErrNoRows) || mode != "work" && mode != "play" {
				return nil, err
			}
		}
		var peers []neighboringSociety
		if err = listSocieties(db, func(data []byte) error {
			var scope struct {
				ID          string `json:"id"`
				Name        string `json:"name"`
				WorkspaceID string `json:"workspaceID"`
			}
			if err := json.Unmarshal(data, &scope); err != nil {
				return err
			}
			if scope.WorkspaceID == "" {
				scope.WorkspaceID = scope.ID
			}
			if scope.WorkspaceID == id {
				peers = append(peers, neighboringSociety{ID: scope.ID, Name: scope.Name})
			}
			return nil
		}); err != nil {
			return nil, err
		}
		s.bootstrapSimulation(mode)
		if err = s.applySimulation(*d.Simulation, "", peers); err != nil {
			return nil, err
		}
		s.dirty = true
		var revision int
		if err = decodeField(&revision, s.civic["revision"]); err != nil {
			return nil, err
		}
		putJSON(s.civic, "revision", revision+1)
		updated, err := s.bytes()
		if err != nil {
			return nil, err
		}
		ok, err := replaceSociety(db, s.ID, updated, original)
		if err != nil {
			return nil, err
		}
		if ok {
			return updated, nil
		}
	}
	return nil, errors.New("society changed while applying simulation action")
}

func advanceWorkspace(db *sql.DB, w *workspaceDescriptor) ([][]byte, error) {
	if w == nil || w.ID == "" {
		return nil, errors.New("missing gamespace")
	}
	tx, err := db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	mode := w.Mode
	if err = tx.QueryRow("SELECT mode FROM workspaces WHERE id = ?", w.ID).Scan(&mode); err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	if mode != "play" {
		return nil, errors.New("only a gamespace can advance the day")
	}
	rows, err := tx.Query("SELECT snapshot FROM societies WHERE COALESCE(json_extract(CAST(snapshot AS TEXT), '$.workspaceID'), id) = ?", w.ID)
	if err != nil {
		return nil, err
	}
	var members []*societyDocument
	day := 1
	for rows.Next() {
		var snapshot []byte
		if err = rows.Scan(&snapshot); err != nil {
			rows.Close()
			return nil, err
		}
		society, err := openSociety(snapshot)
		if err != nil {
			rows.Close()
			return nil, err
		}
		society.bootstrapSimulation(mode)
		day = max(day, society.Simulation.Day)
		members = append(members, society)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	// Resolve every front against the same roster before applying any losses.
	sort.Slice(members, func(i, j int) bool { return members[i].ID < members[j].ID })
	resolveWarDay(members, day+1)
	var results [][]byte
	for _, society := range members {
		society.Simulation.Day = day
		if err = society.applySimulation(simAction{Action: "nextDay"}, "", nil); err != nil {
			return nil, err
		}
		var revision int
		if err = decodeField(&revision, society.civic["revision"]); err != nil {
			return nil, err
		}
		putJSON(society.civic, "revision", revision+1)
		society.dirty = true
		updated, err := society.bytes()
		if err != nil {
			return nil, err
		}
		if _, err = tx.Exec("UPDATE societies SET snapshot=? WHERE id=?", []byte(updated), society.ID); err != nil {
			return nil, err
		}
		results = append(results, updated)
	}
	if err = tx.Commit(); err != nil {
		return nil, err
	}
	return results, nil
}
