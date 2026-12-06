package main

import (
	"errors"
	"fmt"
	"slices"
	"strings"
)

type federalState struct {
	Head     string   `json:"head,omitempty"`
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	Founder  string   `json:"founder"`
	Approved bool     `json:"approved"`
	Members  []string `json:"members"`
	Score    int      `json:"score"`
}

type serviceOffer struct {
	ID       string `json:"id"`
	Company  string `json:"company,omitempty"`
	Title    string `json:"title,omitempty"`
	Employer string `json:"employer"`
	Worker   string `json:"worker"`
	Pay      int    `json:"pay"`
}

func (v *simulation) state(id string) *federalState {
	for i := range v.States {
		if v.States[i].ID == id {
			return &v.States[i]
		}
	}
	return nil
}

func (v *simulation) institution(id string) *institution {
	for i := range v.Institutions {
		if v.Institutions[i].ID == id {
			return &v.Institutions[i]
		}
	}
	return nil
}

func (s *societyDocument) applyFederalAction(action simAction, actor, target string, president bool) (bool, error) {
	v := s.Simulation
	switch action.Action {
	case "createState", "assignStateMember", "appointStateHead":
		if actor != "" && !president {
			return true, errors.New("only the user or president can manage state offices")
		}
		if target == "" && !(v.Mode == "work" && actor != "" && action.Action == "createState" && action.Target == "") {
			return true, errors.New("choose a member")
		}
		if action.Action == "createState" {
			name := cleanCivic(action.Title, 70)
			if name == "" || len(v.States) >= 24 {
				return true, errors.New("choose a state name")
			}
			for _, state := range v.States {
				if strings.EqualFold(state.Name, name) {
					return true, errors.New("state name already exists")
				}
			}
			id := civicID()
			founder := target
			if founder == "" {
				founder = actor
			}
			v.States = append(v.States, federalState{ID: id, Name: name, Founder: founder, Approved: true, Head: target})
			v.moveToState(founder, id)
			if target == "" {
				v.log(s.name(founder) + " created the state of " + name + ".")
			} else {
				v.log(s.name(target) + " became the head of " + name + ".")
			}
			return true, nil
		}
		state := v.state(action.ID)
		if state == nil || !state.Approved {
			return true, errors.New("choose an approved state")
		}
		if action.Action == "assignStateMember" {
			v.moveToState(target, state.ID)
			v.log(s.name(target) + " joined " + state.Name + ".")
		} else {
			if !slices.Contains(state.Members, target) {
				return true, errors.New("choose a member of this state")
			}
			state.Head = target
			v.log(s.name(target) + " was appointed head of " + state.Name + ".")
		}
	case "proposeState":
		name := cleanCivic(action.Title, 70)
		if actor == "" || name == "" || len(v.States) >= 24 {
			return true, errors.New("a member must propose a named state")
		}
		for _, state := range v.States {
			if strings.EqualFold(state.Name, name) || (!state.Approved && state.Founder == actor) {
				return true, errors.New("state name or pending proposal already exists")
			}
		}
		v.States = append(v.States, federalState{ID: civicID(), Name: name, Founder: actor, Members: []string{}})
		v.log(s.name(actor) + " proposed the state of " + name + ".")
	case "approveState", "dissolveState":
		index := slices.IndexFunc(v.States, func(state federalState) bool { return state.ID == action.ID })
		if (actor != "" && !president) || index < 0 {
			return true, errors.New("only the president can approve or dissolve a recorded state")
		}
		state := &v.States[index]
		if action.Action == "approveState" {
			if state.Approved {
				return true, errors.New("state already approved")
			}
			state.Approved = true
			if s.agent(state.Founder) != nil {
				v.moveToState(state.Founder, state.ID)
			}
			v.log("The president approved the state of " + state.Name + ".")
		} else {
			for i := range v.Institutions {
				if v.Institutions[i].State == state.ID {
					v.Institutions[i].State = ""
				}
			}
			v.log("The president dissolved the state of " + state.Name + ".")
			v.States = slices.Delete(v.States, index, index+1)
		}
	case "joinState":
		state := v.state(action.ID)
		if actor == "" || state == nil || !state.Approved || slices.Contains(state.Members, actor) {
			return true, errors.New("choose an approved state you have not joined")
		}
		v.moveToState(actor, state.ID)
		v.log(s.name(actor) + " joined the state of " + state.Name + ".")
	case "offerService", "acceptService", "declineService", "cancelService":
		if v.Mode != "play" {
			return true, errors.New("paid agreements are available only in Game")
		}
		if s.agent(actor) == nil {
			return true, errors.New("paid service requires a society member")
		}
		return true, s.applyService(action, actor, target)
	default:
		return false, nil
	}
	return true, nil
}

// Keep legacy associations and their civic history, while giving workspaces
// editable state seats for members who do not already belong to a state.
func (s *societyDocument) migrateWorkStates() {
	v := s.Simulation
	if v.Mode != "work" || v.LegacyStatesMigrated {
		return
	}
	v.LegacyStatesMigrated = true
	for _, group := range s.Groups {
		if len(v.States) >= 24 {
			break
		}
		if slices.ContainsFunc(v.States, func(state federalState) bool {
			return state.ID == group.ID || strings.EqualFold(state.Name, group.Name)
		}) {
			continue
		}
		var members []string
		for _, id := range group.Members {
			if s.agent(id) == nil || slices.ContainsFunc(v.States, func(state federalState) bool {
				return state.Approved && slices.Contains(state.Members, id)
			}) {
				continue
			}
			members = append(members, id)
		}
		if len(members) == 0 {
			continue
		}
		v.States = append(v.States, federalState{ID: group.ID, Name: group.Name, Founder: members[0], Head: members[0],
			Members: members, Approved: true})
	}
}

func (v *simulation) moveToState(member, destination string) {
	for i := range v.States {
		state := &v.States[i]
		if state.ID == destination {
			if !slices.Contains(state.Members, member) {
				state.Members = append(state.Members, member)
			}
			continue
		}
		state.Members = slices.DeleteFunc(state.Members, func(id string) bool { return id == member })
		if state.Head == member {
			state.Head = ""
		}
	}
}

func (s *societyDocument) scoreStates() {
	v := s.Simulation
	for i := range v.States {
		state := &v.States[i]
		if !state.Approved {
			continue
		}
		for _, member := range state.Members {
			if s.agent(member) != nil {
				state.Score++
			}
		}
		for _, company := range v.Institutions {
			if company.Kind == "company" && company.State == state.ID && s.agent(company.Founder) != nil {
				state.Score++
			}
		}
	}
}

func (s *societyDocument) applyService(action simAction, actor, target string) error {
	v := s.Simulation
	if action.Action == "offerService" {
		if action.ID == "" {
			title := cleanCivic(action.Title, 120)
			if title == "" || target == "" || target == actor || action.Amount < 1 || action.Amount > 10000 || len(v.Service) >= 48 {
				return errors.New("choose another member, a concrete service and a price from 1 to 10,000 credits")
			}
			for _, offer := range v.Service {
				if offer.Company == "" && offer.Worker == actor && offer.Employer == target && strings.EqualFold(offer.Title, title) {
					return errors.New("this service offer is already pending")
				}
			}
			v.Service = append(v.Service, serviceOffer{ID: civicID(), Worker: actor, Employer: target, Title: title, Pay: action.Amount})
			v.log(fmt.Sprintf("%s offered %s to %s for %d credits.", s.name(actor), title, s.name(target), action.Amount))
			return nil
		}
		company := v.institution(action.ID)
		if company == nil || (company.Kind != "pmc" && company.Kind != "company") || company.owner() != actor ||
			target == "" || slices.Contains(company.Members, target) || action.Amount < 1 ||
			action.Amount > 10000 || v.Balances[actor] < action.Amount || len(v.Service) >= 48 {
			return errors.New("only a founder can fund a service offer to a nonmember, using their own balance")
		}
		if slices.ContainsFunc(v.Service, func(offer serviceOffer) bool { return offer.Company == company.ID && offer.Worker == target }) {
			return errors.New("a service offer for this member is already pending")
		}
		v.Balances[actor] -= action.Amount
		v.Service = append(v.Service, serviceOffer{ID: civicID(), Company: company.ID, Employer: actor, Worker: target, Pay: action.Amount})
		v.log(fmt.Sprintf("%s reserved %d credits to offer %s a place in %s.", s.name(actor), action.Amount, s.name(target), company.Name))
		return nil
	}

	index := slices.IndexFunc(v.Service, func(offer serviceOffer) bool { return offer.ID == action.ID })
	if index < 0 {
		return errors.New("service offer already resolved or unavailable")
	}
	offer := v.Service[index]
	if offer.Company == "" {
		if action.Action == "cancelService" && actor != offer.Worker || action.Action != "cancelService" && actor != offer.Employer {
			return errors.New("only the customer can accept or decline; only the provider can cancel")
		}
		if action.Action == "acceptService" {
			if s.agent(offer.Worker) == nil || v.Balances[actor] < offer.Pay {
				return errors.New("the provider is unavailable or the customer has insufficient credits")
			}
			v.Balances[actor] -= offer.Pay
			v.Balances[offer.Worker] += offer.Pay
			v.log(fmt.Sprintf("%s accepted %s from %s and paid %d credits.", s.name(actor), offer.Title, s.name(offer.Worker), offer.Pay))
		} else {
			v.log(s.name(actor) + " closed the offer for " + offer.Title + ".")
		}
		v.Service = slices.Delete(v.Service, index, index+1)
		return nil
	}
	if action.Action == "cancelService" && actor != offer.Employer || action.Action != "cancelService" && actor != offer.Worker {
		return errors.New("only the recipient can accept or decline; only the employer can cancel")
	}
	if action.Action == "acceptService" {
		company := v.institution(offer.Company)
		if company == nil || s.agent(offer.Employer) == nil || slices.Contains(company.Members, actor) {
			return errors.New("the service placement is no longer available")
		}
		v.Balances[actor] += offer.Pay
		company.Members = append(company.Members, actor)
		v.log(fmt.Sprintf("%s joined %s and received %d credits.", s.name(actor), company.Name, offer.Pay))
	} else {
		v.Balances[offer.Employer] += offer.Pay
		v.log(fmt.Sprintf("%s ended the service offer. %d credits returned to the employer.", s.name(actor), offer.Pay))
	}
	v.Service = slices.Delete(v.Service, index, index+1)
	return nil
}

func (i institution) owner() string {
	if i.Founder != "" || len(i.Members) == 0 {
		return i.Founder
	}
	return i.Members[0]
}

func (s *societyDocument) federalHandoff(action simAction, actor string) *handoff {
	v := s.Simulation
	switch action.Action {
	case "proposeState":
		if v.President != "" && v.President != actor {
			state := v.States[len(v.States)-1]
			return &handoff{AgentID: v.President, Question: fmt.Sprintf(
				"Review the proposed state %s (id %s). Use approveState if you approve; declines can use dissolveState.", state.Name, state.ID)}
		}
	case "offerService":
		offer := v.Service[len(v.Service)-1]
		if offer.Company == "" {
			return &handoff{AgentID: offer.Employer, Question: fmt.Sprintf(
				"%s offered %s for %d credits. You may use acceptService or declineService with offer ID %s. Accepting pays immediately.",
				s.name(offer.Worker), offer.Title, offer.Pay, offer.ID)}
		}
		company := v.institution(offer.Company)
		if company == nil {
			return nil
		}
		return &handoff{AgentID: offer.Worker, Question: fmt.Sprintf(
			"%s offered you voluntary service with %s for %d credits reserved up front. Accept or decline using offer id %s.",
			s.name(offer.Employer), company.Name, offer.Pay, offer.ID)}
	}
	return nil
}

func (s *societyDocument) refundUnavailableService() {
	v := s.Simulation
	v.Service = slices.DeleteFunc(v.Service, func(offer serviceOffer) bool {
		if s.agent(offer.Worker) != nil && s.agent(offer.Employer) != nil && (offer.Company == "" || v.institution(offer.Company) != nil) {
			return false
		}
		if offer.Company == "" {
			return true
		}
		v.Balances[offer.Employer] += offer.Pay
		v.log(fmt.Sprintf("Unavailable service offer closed. %d credits returned to the employer's balance.", offer.Pay))
		return true
	})
}
