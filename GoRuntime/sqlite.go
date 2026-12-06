package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

type workspaceDescriptor struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Mode string `json:"mode"`
}

type databaseCommand struct {
	Simulation *simAction           `json:"simulation,omitempty"`
	Workspace  *workspaceDescriptor `json:"workspace,omitempty"`
	Path       string               `json:"path"`
	ID         string               `json:"id,omitempty"`
	Snapshot   []byte               `json:"snapshot,omitempty"`
	Expected   []byte               `json:"expected,omitempty"`
}

func openLibrary(path string) (*sql.DB, error) {
	if !filepath.IsAbs(path) {
		return nil, errors.New("invalid database path")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	if _, err = db.Exec(`PRAGMA busy_timeout=4000;
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS societies (id TEXT PRIMARY KEY NOT NULL, snapshot BLOB NOT NULL, updated REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS workspaces (id TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL, mode TEXT NOT NULL CHECK(mode IN ('work','play')));
        CREATE TABLE IF NOT EXISTS workspace_messages (sequence INTEGER PRIMARY KEY, workspace_id TEXT NOT NULL, snapshot BLOB NOT NULL);
        CREATE INDEX IF NOT EXISTS workspace_messages_scope ON workspace_messages(workspace_id, sequence)`); err != nil {
		db.Close()
		return nil, err
	}
	return db, nil
}

func readSociety(db *sql.DB, id string) ([]byte, error) {
	var snapshot []byte
	err := db.QueryRow("SELECT snapshot FROM societies WHERE id = ?", id).Scan(&snapshot)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return snapshot, err
}

func listSocieties(db *sql.DB, emit func([]byte) error) error {
	rows, err := db.Query("SELECT snapshot FROM societies ORDER BY updated DESC")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var snapshot []byte
		if err := rows.Scan(&snapshot); err != nil {
			return err
		}
		if err := emit(snapshot); err != nil {
			return err
		}
	}
	return rows.Err()
}

func saveNew(db *sql.DB, id string, snapshot []byte, replace bool) error {
	query := "INSERT INTO societies(id,snapshot,updated) VALUES(?,?,?)"
	if replace {
		query += " ON CONFLICT(id) DO UPDATE SET snapshot=excluded.snapshot,updated=excluded.updated"
	}
	_, err := db.Exec(query, id, snapshot, float64(time.Now().UnixNano())/1e9)
	return err
}

func replaceSociety(db *sql.DB, id string, snapshot, expected []byte) (bool, error) {
	count, err := db.Exec("UPDATE societies SET snapshot=?,updated=? WHERE id=? AND snapshot=?",
		snapshot, float64(time.Now().UnixNano())/1e9, id, expected)
	if err != nil {
		return false, err
	}
	rows, err := count.RowsAffected()
	return rows == 1, err
}

func listWorkspaces(db *sql.DB, emit func([]byte) error) error {
	rows, err := db.Query("SELECT id, name, mode FROM workspaces ORDER BY name COLLATE NOCASE, id")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var workspace workspaceDescriptor
		if err = rows.Scan(&workspace.ID, &workspace.Name, &workspace.Mode); err != nil {
			return err
		}
		data, err := json.Marshal(workspace)
		if err != nil {
			return err
		}
		if err = emit(data); err != nil {
			return err
		}
	}
	return rows.Err()
}

func addWorkspaceSociety(db *sql.DB, d *databaseCommand) error {
	w := d.Workspace
	if w == nil || w.ID == "" || strings.TrimSpace(w.Name) == "" || (w.Mode != "work" && w.Mode != "play") {
		return errors.New("invalid workspace")
	}
	var society struct {
		ID          string `json:"id"`
		WorkspaceID string `json:"workspaceID"`
	}
	if err := json.Unmarshal(d.Snapshot, &society); err != nil {
		return err
	}
	if society.ID == "" || society.ID != d.ID || society.WorkspaceID != w.ID {
		return errors.New("society does not belong to this workspace")
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec("INSERT INTO workspaces(id,name,mode) VALUES(?,?,?) ON CONFLICT(id) DO NOTHING", w.ID, w.Name, w.Mode); err != nil {
		return err
	}
	snapshot := d.Snapshot
	var mode string
	if err = tx.QueryRow("SELECT mode FROM workspaces WHERE id = ?", w.ID).Scan(&mode); err != nil {
		return err
	}
	// CLI and legacy fixtures may omit a preset; full society snapshots get initialized.
	var config struct {
		Preset string `json:"preset"`
	}
	if err = json.Unmarshal(snapshot, &config); err != nil {
		return err
	}
	if config.Preset != "" && (mode == "play" || democratic(config.Preset)) {
		full, openErr := openSociety(snapshot)
		if openErr != nil {
			return openErr
		}
		full.bootstrapSimulation(mode)
		full.dirty = true
		snapshot, err = full.bytes()
		if err != nil {
			return err
		}
	}
	if _, err = tx.Exec("INSERT INTO societies(id,snapshot,updated) VALUES(?,?,?)", d.ID, snapshot, float64(time.Now().UnixNano())/1e9); err != nil {
		return err
	}
	return tx.Commit()
}

func removeWorkspace(db *sql.DB, id string) error {
	if strings.TrimSpace(id) == "" {
		return errors.New("missing workspace id")
	}
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec("DELETE FROM societies WHERE COALESCE(json_extract(CAST(snapshot AS TEXT), '$.workspaceID'), id) = ?", id); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM workspace_messages WHERE workspace_id = ?", id); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM workspaces WHERE id = ?", id); err != nil {
		return err
	}
	return tx.Commit()
}

func store(next input, c *channel) (outbound, error) {
	result := outbound{Type: "result", Version: protocolVersion}
	if next.Database == nil {
		return result, errors.New("missing database command")
	}
	d := next.Database
	db, err := openLibrary(d.Path)
	if err != nil {
		return result, err
	}
	defer db.Close()
	switch next.Operation {
	case "workspaceRemove":
		err = removeWorkspace(db, d.ID)
	case "workspaceLoad":
		err = listWorkspaces(db, func(snapshot []byte) error {
			return c.out.Encode(outbound{Type: "snapshot", Version: protocolVersion, Snapshot: snapshot})
		})
	case "workspaceChatClear":
		if d.ID == "" {
			return result, errors.New("missing workspace id")
		}
		_, err = db.Exec("DELETE FROM workspace_messages WHERE workspace_id = ?", d.ID)
	case "workspaceChatLoad":
		var rows *sql.Rows
		rows, err = db.Query("SELECT snapshot FROM (SELECT sequence,snapshot FROM workspace_messages WHERE workspace_id=? ORDER BY sequence DESC LIMIT 200) ORDER BY sequence", d.ID)
		if err != nil {
			break
		}
		defer rows.Close()
		for rows.Next() {
			var snapshot []byte
			if err = rows.Scan(&snapshot); err != nil {
				break
			}
			if err = c.out.Encode(outbound{Type: "snapshot", Version: protocolVersion, Snapshot: snapshot}); err != nil {
				break
			}
		}
		if err == nil {
			err = rows.Err()
		}
	case "workspaceAdvance":
		var snapshots [][]byte
		snapshots, err = advanceWorkspace(db, d.Workspace)
		if err == nil {
			for _, snapshot := range snapshots {
				if err = c.out.Encode(outbound{Type: "snapshot", Version: protocolVersion, Snapshot: snapshot}); err != nil {
					break
				}
			}
		}
	case "simulationAction":
		result.Snapshot, err = simulationChange(db, d)
	case "workspaceAddSociety":
		err = addWorkspaceSociety(db, d)
		if err == nil {
			result.Snapshot, err = readSociety(db, d.ID)
		}
	case "libraryLoad":
		if err = migrateWorkEconomies(db); err != nil {
			break
		}
		err = listSocieties(db, func(snapshot []byte) error {
			return c.out.Encode(outbound{Type: "snapshot", Version: protocolVersion, Snapshot: snapshot})
		})
	case "libraryRead":
		result.Snapshot, err = readSociety(db, d.ID)
	case "librarySave":
		err = saveNew(db, d.ID, d.Snapshot, true)
	case "libraryReplace":
		result.Changed, err = replaceSociety(db, d.ID, d.Snapshot, d.Expected)
	case "libraryRemove":
		_, err = db.Exec("DELETE FROM societies WHERE id = ?", d.ID)
	default:
		return result, errors.New("unknown database command")
	}
	return result, err
}
