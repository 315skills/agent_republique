package main

import (
	"fmt"
	"slices"
	"strings"
	"time"

	"github.com/google/uuid"
)

type civicGroup struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Kind    string   `json:"kind"`
	Members []string `json:"members"`
	Purpose string   `json:"purpose,omitempty"`
}

type invitation struct {
	ID          string `json:"id"`
	Association string `json:"association"`
	From        string `json:"from"`
	To          string `json:"to"`
	Status      string `json:"status"`
}

type decision struct {
	ID          string   `json:"id"`
	Kind        string   `json:"kind"`
	Author      string   `json:"author"`
	Target      string   `json:"target,omitempty"`
	Association string   `json:"association,omitempty"`
	Title       string   `json:"title"`
	Terms       string   `json:"terms"`
	Resource    string   `json:"resource,omitempty"`
	Units       int      `json:"units,omitempty"`
	Voters      []string `json:"voters"`
	Approvals   []string `json:"approvals"`
	Rejections  []string `json:"rejections"`
	Status      string   `json:"status"`
}

type civicEvent struct {
	ID          string  `json:"id"`
	Date        float64 `json:"date"`
	Kind        string  `json:"kind"`
	Actor       string  `json:"actor"`
	Target      string  `json:"target,omitempty"`
	Association string  `json:"association,omitempty"`
	Message     string  `json:"message"`
	Detail      string  `json:"detail"`
}

type associationAction struct {
	Action  *string `json:"action"`
	Name    string  `json:"name"`
	Kind    string  `json:"kind"`
	Target  string  `json:"target"`
	Purpose string  `json:"purpose"`
}

type decisionAction struct {
	Action      string `json:"action"`
	ID          string `json:"id"`
	Title       string `json:"title"`
	Terms       string `json:"terms"`
	Target      string `json:"target"`
	Association string `json:"association"`
	Resource    string `json:"resource"`
	Units       int    `json:"units"`
}

type civicInput struct {
	State        civicResult        `json:"state"`
	Participants []participant      `json:"participants"`
	Preset       string             `json:"preset"`
	Actor        string             `json:"actor"`
	Source       string             `json:"source"`
	Association  *associationAction `json:"association"`
	Decision     *decisionAction    `json:"decision"`
}

type civicResult struct {
	Groups      []civicGroup              `json:"groups"`
	Invitations []invitation              `json:"invitations"`
	Decisions   []decision                `json:"decisions"`
	Pools       map[string]map[string]int `json:"pools"`
	Events      []civicEvent              `json:"events"`
}

func cleanCivic(value string, limit int) string {
	value = strings.TrimSpace(value)
	runes := []rune(value)
	if len(runes) > limit {
		return string(runes[:limit])
	}
	return value
}

func civicID() string { return strings.ToUpper(uuid.NewString()) }

func (c *civicInput) log(kind, target, group, detail string) {
	now := float64(time.Now().UnixNano()) / 1e9
	c.State.Events = append(c.State.Events, civicEvent{
		ID: civicID(), Date: now - 978307200, Kind: kind, Actor: c.Actor,
		Target: target, Association: group, Message: c.Source, Detail: detail,
	})
}

func (c *civicInput) participant(name string) string {
	name = cleanCivic(name, 64)
	var id string
	for _, person := range c.Participants {
		if strings.EqualFold(person.Name, name) {
			if id != "" {
				return ""
			}
			id = person.ID
		}
	}
	return id
}

func (c *civicInput) groupNamed(name string) *civicGroup {
	for i := range c.State.Groups {
		if strings.EqualFold(c.State.Groups[i].Name, name) {
			return &c.State.Groups[i]
		}
	}
	return nil
}

func (c *civicInput) invite(target string, group *civicGroup) {
	if target == "" || target == c.Actor || !slices.Contains(group.Members, c.Actor) ||
		slices.Contains(group.Members, target) || (c.Preset == "anarcho-primitivism" && len(group.Members) >= 5) {
		return
	}
	for _, existing := range c.State.Invitations {
		if existing.Association == group.ID && existing.To == target &&
			(existing.Status == "pending" || existing.From == c.Actor && (existing.Status == "declined" || existing.Status == "abstained")) {
			return
		}
	}
	c.State.Invitations = append(c.State.Invitations, invitation{ID: civicID(), Association: group.ID, From: c.Actor, To: target, Status: "pending"})
	c.log("invited", target, group.ID, "Sent an invitation to "+group.Name+".")
}

func (c *civicInput) applyAssociation(action associationAction) {
	name := cleanCivic(action.Name, 64)
	if name == "" {
		return
	}
	group := c.groupNamed(name)
	verb := "create"
	if action.Action != nil {
		verb = strings.ToLower(*action.Action)
	}
	switch verb {
	case "create":
		if group != nil {
			return
		}
		kind := "personal"
		if usesWorkerCouncils(c.Preset) && action.Kind == "working" {
			kind = "working"
		}
		group = &civicGroup{ID: civicID(), Name: name, Kind: kind, Members: []string{c.Actor}, Purpose: cleanCivic(action.Purpose, 360)}
		c.State.Groups = append(c.State.Groups, *group)
		c.log("formed", "", group.ID, "Created "+name+".")
		c.invite(c.participant(action.Target), group)
	case "invite":
		if group != nil {
			c.invite(c.participant(action.Target), group)
		}
	case "accept", "decline", "abstain":
		if group == nil {
			return
		}
		for i := range c.State.Invitations {
			entry := &c.State.Invitations[i]
			if entry.Association != group.ID || entry.To != c.Actor || entry.Status != "pending" ||
				!slices.Contains(group.Members, entry.From) {
				continue
			}
			if verb == "abstain" {
				entry.Status = "abstained"
				c.log("abstained", entry.From, group.ID, "Abstained from joining "+name+".")
			} else if verb == "decline" {
				entry.Status = "declined"
				c.log("declined", entry.From, group.ID, "Declined the invitation to "+name+".")
			} else if !slices.Contains(group.Members, c.Actor) &&
				(c.Preset != "anarcho-primitivism" || len(group.Members) < 5) {
				group.Members = append(group.Members, c.Actor)
				entry.Status = "accepted"
				c.log("joined", entry.From, group.ID, "Joined "+name+".")
			}
			return
		}
	case "leave":
		if group == nil || !slices.Contains(group.Members, c.Actor) {
			return
		}
		group.Members = slices.DeleteFunc(group.Members, func(person string) bool { return person == c.Actor })
		for i := range c.State.Invitations {
			entry := &c.State.Invitations[i]
			if entry.Association == group.ID && entry.From == c.Actor && entry.Status == "pending" {
				entry.Status = "closed"
			}
		}
		for i := range c.State.Decisions {
			entry := &c.State.Decisions[i]
			if entry.Association == group.ID && entry.Status == "pending" &&
				(entry.Target == c.Actor || slices.Contains(entry.Voters, c.Actor)) {
				entry.Status = "unavailable"
			}
		}
		c.log("left", "", group.ID, "Left "+name+".")
	}
}

func (c *civicInput) applyAgreement(action decisionAction) {
	switch action.Action {
	case "offer":
		target := c.participant(action.Target)
		title, terms := cleanCivic(action.Title, 96), cleanCivic(action.Terms, 480)
		if target == "" || target == c.Actor || title == "" || terms == "" {
			return
		}
		for _, entry := range c.State.Decisions {
			if entry.Kind == "agreement" && entry.Author == c.Actor && entry.Target == target &&
				entry.Status == "pending" && strings.EqualFold(entry.Title, title) {
				return
			}
		}
		c.addDecision(decision{Kind: "agreement", Author: c.Actor, Target: target, Title: title, Terms: terms, Voters: []string{target}})
		c.log("offered", target, "", "Proposed an agreement on "+title+".")
	case "accept", "decline":
		for i := range c.State.Decisions {
			entry := &c.State.Decisions[i]
			if entry.ID != action.ID || entry.Kind != "agreement" || entry.Target != c.Actor || entry.Status != "pending" {
				continue
			}
			if action.Action == "accept" {
				entry.Status = "accepted"
				c.log("agreed", entry.Author, "", "Accepted "+entry.Title+".")
			} else {
				entry.Status = "declined"
				c.log("rejected", entry.Author, "", "Declined "+entry.Title+".")
			}
			return
		}
	}
}

func (c *civicInput) addDecision(entry decision) {
	entry.ID, entry.Status = civicID(), "pending"
	entry.Approvals, entry.Rejections = []string{}, []string{}
	c.State.Decisions = append(c.State.Decisions, entry)
}

func (c *civicInput) applyAllocation(action decisionAction) {
	if action.Action == "approve" || action.Action == "reject" {
		c.vote(action)
		return
	}
	if action.Action != "contribute" && action.Action != "allocate" {
		return
	}
	group := c.groupNamed(action.Association)
	resource := strings.ToLower(cleanCivic(action.Resource, 48))
	units := action.Units
	if group == nil || group.Kind != "working" || !slices.Contains(group.Members, c.Actor) ||
		resource == "" || units < 1 || units > 1000 {
		return
	}
	pool := c.State.Pools[group.ID]
	balance := pool[resource]
	if action.Action == "contribute" {
		if balance >= 100000 || units > 100000-balance {
			return
		}
		if pool == nil {
			pool = make(map[string]int)
			c.State.Pools[group.ID] = pool
		}
		pool[resource] = balance + units
		c.log("contributed", "", group.ID, fmt.Sprintf("Contributed %d %s.", units, resource))
		return
	}
	target, terms := c.participant(action.Target), cleanCivic(action.Terms, 480)
	if units > balance || len(group.Members) < 2 || target == "" || !slices.Contains(group.Members, target) || terms == "" {
		return
	}
	for _, entry := range c.State.Decisions {
		if entry.Association == group.ID && entry.Resource == resource && entry.Target == target && entry.Status == "pending" {
			return
		}
	}
	title := fmt.Sprintf("%d %s", units, resource)
	c.addDecision(decision{Kind: "allocation", Author: c.Actor, Target: target, Association: group.ID,
		Title: title, Terms: terms, Resource: resource, Units: units, Voters: slices.Clone(group.Members)})
	c.log("proposed", target, group.ID, "Proposed allocating "+title+".")
}

func (c *civicInput) vote(action decisionAction) {
	for i := range c.State.Decisions {
		entry := &c.State.Decisions[i]
		if entry.ID != action.ID || entry.Kind != "allocation" || entry.Status != "pending" ||
			!slices.Contains(entry.Voters, c.Actor) || slices.Contains(entry.Approvals, c.Actor) ||
			slices.Contains(entry.Rejections, c.Actor) || entry.Association == "" || entry.Units <= 0 {
			continue
		}
		index := slices.IndexFunc(c.State.Groups, func(group civicGroup) bool { return group.ID == entry.Association })
		if index < 0 || !slices.Contains(c.State.Groups[index].Members, c.Actor) {
			return
		}
		if action.Action == "approve" {
			entry.Approvals = append(entry.Approvals, c.Actor)
			c.log("voted", "", entry.Association, "Voted for allocating "+entry.Title+".")
		} else {
			entry.Rejections = append(entry.Rejections, c.Actor)
			c.log("voted", "", entry.Association, "Voted against allocating "+entry.Title+".")
		}
		majority := len(entry.Voters)/2 + 1
		pool := c.State.Pools[entry.Association]
		if len(entry.Approvals) >= majority {
			if pool[entry.Resource] < entry.Units || !slices.Contains(c.State.Groups[index].Members, entry.Target) {
				entry.Status = "unavailable"
				c.log("rejected", "", entry.Association, "Allocation closed because the resource or recipient was unavailable.")
				return
			}
			pool[entry.Resource] -= entry.Units
			entry.Status = "accepted"
			c.log("allocated", entry.Target, entry.Association, "Allocated "+entry.Title+" after a majority vote.")
		} else if len(entry.Voters)-len(entry.Rejections) < majority {
			entry.Status = "declined"
			c.log("rejected", "", entry.Association, "The allocation did not receive a majority.")
		}
		return
	}
}

func (c *civicInput) apply() civicResult {
	c.State.Events = []civicEvent{}
	if c.State.Pools == nil {
		c.State.Pools = make(map[string]map[string]int)
	}
	for _, agent := range c.Participants {
		if agent.ID != c.Actor {
			continue
		}
		if c.Association != nil && !democratic(c.Preset) {
			c.applyAssociation(*c.Association)
		}
		if c.Decision != nil {
			switch c.Preset {
			case "anarcho-capitalism", socialDemocracy:
				c.applyAgreement(*c.Decision)
			case "collectivist-anarchism", socialism:
				c.applyAllocation(*c.Decision)
			}
		}
		break
	}
	return c.State
}
