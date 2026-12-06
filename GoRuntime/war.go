package main

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"slices"
)

type fallenMember struct {
	ID     string          `json:"id"`
	Name   string          `json:"name"`
	Mascot json.RawMessage `json:"mascot,omitempty"`
	Day    int             `json:"day"`
	Front  string          `json:"front"`
}

type warLoss struct {
	member string
	front  string
}

func (s *societyDocument) defenders() []string {
	var ids []string
	for _, unit := range s.Simulation.Institutions {
		active := unit.Kind == "army" || unit.Kind == "pmc" && unit.Deployed && s.agent(unit.owner()) != nil
		if !active {
			continue
		}
		for _, id := range unit.Members {
			if s.agent(id) != nil && !slices.Contains(ids, id) {
				ids = append(ids, id)
			}
		}
	}
	slices.Sort(ids)
	return ids
}

func resolveWarDay(societies []*societyDocument, day int) {
	losses := make(map[string]warLoss)
	for i, first := range societies {
		for _, second := range societies[i+1:] {
			if first.Simulation.Relations[second.ID] != "conflict" && second.Simulation.Relations[first.ID] != "conflict" {
				continue
			}
			if len(first.Agents) == 0 || len(second.Agents) == 0 {
				continue
			}
			firstDefense, secondDefense := first.defenders(), second.defenders()
			if losses[first.ID].member == "" {
				losses[first.ID] = rollWarLoss(first, second, firstDefense, len(secondDefense), day)
			}
			if losses[second.ID].member == "" {
				losses[second.ID] = rollWarLoss(second, first, secondDefense, len(firstDefense), day)
			}
		}
	}
	for _, society := range societies {
		if loss := losses[society.ID]; loss.member != "" {
			society.recordWarLoss(loss, day)
		}
	}
}

func rollWarLoss(s, opponent *societyDocument, defense []string, opposingStrength, day int) warLoss {
	// A day can cost at most one member on either side. Strength changes risk
	// without making any participant invulnerable.
	risk := max(12, min(70, 32+10*(opposingStrength-len(defense))))
	seed := sha256.Sum256([]byte(fmt.Sprintf("%d:%s:%s", day, s.ID, opponent.ID)))
	if int(binary.BigEndian.Uint32(seed[:4])%100) >= risk {
		return warLoss{}
	}
	candidates := defense
	if len(candidates) == 0 {
		for _, agent := range s.Agents {
			candidates = append(candidates, agent.ID)
		}
		slices.Sort(candidates)
	}
	index := int(binary.BigEndian.Uint32(seed[4:8]) % uint32(len(candidates)))
	return warLoss{member: candidates[index], front: opponent.Name}
}

func (s *societyDocument) recordWarLoss(loss warLoss, day int) {
	id := loss.member
	index := slices.IndexFunc(s.Agents, func(agent member) bool { return agent.ID == id })
	if index < 0 {
		return
	}
	agent := s.Agents[index]
	v := s.Simulation
	v.Fallen = append(v.Fallen, fallenMember{ID: id, Name: agent.Name, Mascot: agent.Mascot, Day: day, Front: loss.front})
	v.log(fmt.Sprintf("Day %d: %s died in the conflict with %s.", day, agent.Name, loss.front))
	s.Agents = slices.Delete(s.Agents, index, index+1)
	s.rawAgents = slices.Delete(s.rawAgents, index, index+1)

	for i := range v.Institutions {
		unit := &v.Institutions[i]
		owner := unit.owner()
		unit.Members = withoutMember(unit.Members, id)
		if unit.Kind == "pmc" && owner == id {
			unit.Founder = id
			unit.Deployed = false
		}
	}
	for i := range v.States {
		v.States[i].Members = withoutMember(v.States[i].Members, id)
	}
	v.Offers = slices.DeleteFunc(v.Offers, func(offer marketOffer) bool { return offer.Seller == id })
	s.refundUnavailableService()

	if v.President == id {
		v.President, v.Leadership, v.Ballots = "", "", nil
		s.bootstrapSimulation(v.Mode)
	}
	if v.Bank != nil && len(s.Agents) > 0 {
		successor := v.President
		if successor == "" {
			successor = s.Agents[0].ID
		}
		if v.Bank.Governor == id {
			v.Bank.Governor = successor
		}
		if v.Bank.Manager == id {
			v.Bank.Manager = successor
		}
	}
	s.archiveLostMember(id, agent)
	s.dirty = true
}

func withoutMember(ids []string, removed string) []string {
	return slices.DeleteFunc(ids, func(id string) bool { return id == removed })
}

func (s *societyDocument) archiveLostMember(id string, agent member) {
	privateMessages := make(map[string]bool)
	for i := range s.Messages {
		entry, raw := &s.Messages[i], s.rawMessages[i]
		if entry.AgentID == id {
			if entry.SenderName == "" {
				entry.SenderName = agent.Name
				putJSON(raw, "senderName", agent.Name)
			}
			if len(entry.SenderMascot) == 0 && len(agent.Mascot) != 0 {
				entry.SenderMascot = agent.Mascot
				putJSON(raw, "senderMascot", agent.Mascot)
			}
		}
		if entry.Handoff != nil && entry.Handoff.AgentID == id {
			entry.Handoff = nil
			delete(raw, "discussionHandoff")
		}
		if entry.RecipientID == id {
			privateMessages[entry.ID] = true
		}
	}
	var outbox []object
	if json.Unmarshal(s.civic["outbox"], &outbox) == nil {
		for _, turn := range outbox {
			var messageID, status string
			_ = decodeField(&messageID, turn["id"])
			_ = decodeField(&status, turn["status"])
			if privateMessages[messageID] && (status == "queued" || status == "running" || status == "stopped") {
				putJSON(turn, "status", "failed")
				putJSON(turn, "error", "The recipient died in the conflict.")
			}
		}
		putJSON(s.civic, "outbox", initialized(outbox))
	}

	activeGroups := make(map[string]bool)
	for i := range s.social.Groups {
		group := &s.social.Groups[i]
		group.Members = withoutMember(group.Members, id)
		activeGroups[group.ID] = len(group.Members) != 0
	}
	s.social.Groups = slices.DeleteFunc(s.social.Groups, func(group civicGroup) bool { return !activeGroups[group.ID] })
	for i := range s.social.Invitations {
		invite := &s.social.Invitations[i]
		if invite.Status == "pending" && (invite.To == id || invite.From == id || !activeGroups[invite.Association]) {
			invite.Status = "closed"
		}
	}
	for i := range s.social.Decisions {
		vote := &s.social.Decisions[i]
		if vote.Status == "pending" && (vote.Author == id || vote.Target == id || slices.Contains(vote.Voters, id) ||
			vote.Association != "" && !activeGroups[vote.Association]) {
			vote.Status = "unavailable"
		}
	}
}
