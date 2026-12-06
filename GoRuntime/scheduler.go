package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"os"
	"time"
)

// Run at most one scheduled turn per call. The same scheduler serves macOS and the CLI.
func wakeSociety(ctx context.Context, db *sql.DB, original []byte, start input) (outbound, error) {
	out := outbound{Type: "result", Version: protocolVersion}
	doc, err := openSociety(original)
	if err != nil {
		return out, err
	}
	now := swiftNow()
	var actor string
	var earliest float64
	for _, member := range doc.Agents {
		for _, alarm := range member.Alarms {
			if alarm <= now && (actor == "" || alarm < earliest) {
				actor, earliest = member.ID, alarm
			}
		}
	}
	if actor == "" {
		return out, nil
	}

	source := message{ID: civicID(), RecipientID: actor, Date: now,
		Text: "Your scheduled follow-up is due. Continue the work you intended to do. Pass if there is no useful update."}
	for i, member := range doc.Agents {
		if member.ID != actor {
			continue
		}
		if member.WakeReason != "" {
			source.Text += "\nYour saved reason for waking: " + member.WakeReason
		}
		future := make([]float64, 0, len(member.Alarms))
		consumed := false
		for _, alarm := range member.Alarms {
			if alarm == earliest && !consumed {
				consumed = true
				continue
			}
			future = append(future, alarm)
		}
		putJSON(doc.rawAgents[i], "alarms", future)
		delete(doc.rawAgents[i], "wakeReason")
		break
	}
	doc.dirty = true
	snapshot, err := doc.bytes()
	if err != nil {
		return out, err
	}
	start.Turn = &turnCommand{Snapshot: snapshot, Source: source, Remaining: 4, Alarm: true}
	result, err := runTurnCommand(ctx, start, func(any) error { return nil })
	if err != nil {
		return out, err
	}
	out.Changed, err = replaceSociety(db, doc.ID, result.Snapshot, original)
	if err == nil && out.Changed {
		out.Snapshot = result.Snapshot
	}
	return out, err
}

func scheduledOperation(ctx context.Context, start input) (outbound, error) {
	if start.Database == nil {
		return outbound{}, errors.New("missing database command")
	}
	db, err := openLibrary(start.Database.Path)
	if err != nil {
		return outbound{}, err
	}
	defer db.Close()
	original, err := readSociety(db, start.Database.ID)
	if err != nil || len(original) == 0 {
		return outbound{Type: "result", Version: protocolVersion}, err
	}
	return wakeSociety(ctx, db, original, start)
}

func cliWatch(ctx context.Context, db *sql.DB, id, key string, repeat bool) error {
	ticker := time.NewTicker(25 * time.Second)
	defer ticker.Stop()
	for {
		original, err := readSociety(db, id)
		if err != nil {
			return err
		}
		if len(original) == 0 {
			return errors.New("society no longer exists")
		}
		out, err := wakeSociety(ctx, db, original, input{Credential: key})
		if err != nil {
			if !repeat {
				return err
			}
			if ctx.Err() != nil {
				return nil
			}
			fmt.Fprintln(os.Stderr, "Check-in failed:", humanError(err))
		}
		if out.Changed {
			fmt.Println("Scheduled check-in saved. Use history to read new messages.")
		}
		if !repeat {
			return nil
		}
		select {
		case <-ctx.Done():
			return nil
		case <-ticker.C:
		}
	}
}

// An agent can keep one planned follow-up. Earlier snapshots may contain
// several alarms; keep those until they have run.
func (s *societyDocument) scheduleWake(actor string, reply turnReply) {
	reason := cleanCivic(reply.WakeReason, 300)
	if reply.Wake < 1 || reply.Wake > 43200 || reason == "" {
		return
	}
	for i, member := range s.Agents {
		if member.ID != actor || len(member.Alarms) != 0 {
			continue
		}
		s.Agents[i].Alarms = []float64{swiftNow() + float64(reply.Wake*60)}
		s.Agents[i].WakeReason = reason
		putJSON(s.rawAgents[i], "alarms", s.Agents[i].Alarms)
		putJSON(s.rawAgents[i], "wakeReason", reason)
		s.dirty = true
		return
	}
}
