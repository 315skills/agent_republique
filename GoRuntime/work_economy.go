package main

import (
	"database/sql"
	"encoding/json"
	"strings"
	"unicode"
)

var gameEconomyFields = []string{"balances", "treasury", "issued", "offers", "service", "bank", "requests"}

func (v simulation) MarshalJSON() ([]byte, error) {
	type fields simulation
	raw, err := json.Marshal(fields(v))
	if err != nil || v.Mode != "work" {
		return raw, err
	}
	var work object
	if err := json.Unmarshal(raw, &work); err != nil {
		return nil, err
	}
	for _, key := range gameEconomyFields {
		delete(work, key)
	}
	return json.Marshal(work)
}

// Clean up older Work snapshots that were produced before the separation of modes.
func (s *societyDocument) archiveWorkEconomy() {
	v := s.Simulation
	if v == nil || v.Mode != "work" {
		return
	}
	var old object
	if json.Unmarshal(s.root["simulation"], &old) == nil {
		for _, key := range gameEconomyFields {
			if _, found := old[key]; found {
				s.dirty = true
			}
		}
	}
	v.Balances, v.Offers, v.Service = nil, nil, nil
	v.Treasury, v.Issued, v.Bank, v.Requests = 0, 0, nil, nil

	for i, entry := range s.Messages {
		if entry.AgentID == "" || entry.ArchivedGameText != "" || !fictionalCredits.MatchString(entry.Text) {
			continue
		}
		s.Messages[i].ArchivedGameText = entry.Text
		s.Messages[i].Text = "An old simulated credit calculation is hidden in Work."
		for _, r := range entry.Text {
			if unicode.In(r, unicode.Cyrillic) {
				s.Messages[i].Text = "Старый игровой расчёт скрыт в Work."
				break
			}
		}
		s.Messages[i].Handoff = nil
		putJSON(s.rawMessages[i], "archivedGameText", entry.Text)
		putJSON(s.rawMessages[i], "text", s.Messages[i].Text)
		delete(s.rawMessages[i], "discussionHandoff")
		s.dirty = true
	}

	for i := range s.insights {
		note := &s.insights[i]
		if note.ArchivedGameText == "" && fictionalCredits.MatchString(note.Text) {
			note.ArchivedGameText, note.Text = note.Text, ""
			s.dirty = true
		}
	}
	for i, agent := range s.Agents {
		if fictionalCredits.MatchString(agent.WakeReason) {
			putJSON(s.rawAgents[i], "archivedGameWakeReason", agent.WakeReason)
			delete(s.rawAgents[i], "wakeReason")
			putJSON(s.rawAgents[i], "alarms", []float64{})
			s.Agents[i].WakeReason, s.Agents[i].Alarms = "", nil
			s.dirty = true
		}
	}
}

func migrateWorkEconomies(db *sql.DB) error {
	var candidates [][]byte
	if err := listSocieties(db, func(snapshot []byte) error {
		if strings.Contains(string(snapshot), `"simulation"`) {
			candidates = append(candidates, snapshot)
		}
		return nil
	}); err != nil {
		return err
	}
	for _, previous := range candidates {
		doc, err := openSociety(previous)
		if err != nil || !doc.dirty {
			continue
		}
		updated, err := doc.bytes()
		if err != nil {
			return err
		}
		if _, err := replaceSociety(db, doc.ID, updated, previous); err != nil {
			return err
		}
	}
	return nil
}
