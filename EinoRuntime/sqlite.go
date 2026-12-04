package main

import (
	"database/sql"
	"errors"
	"os"
	"path/filepath"
	"time"

	_ "modernc.org/sqlite"
)

type databaseCommand struct {
	Path     string `json:"path"`
	ID       string `json:"id,omitempty"`
	Snapshot []byte `json:"snapshot,omitempty"`
	Expected []byte `json:"expected,omitempty"`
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
        CREATE TABLE IF NOT EXISTS societies (id TEXT PRIMARY KEY NOT NULL, snapshot BLOB NOT NULL, updated REAL NOT NULL)`); err != nil {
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
	case "libraryLoad":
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
