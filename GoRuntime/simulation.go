package main

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"math/rand/v2"
	"slices"
	"sort"
	"strings"
)

const presidentialRepublic = "presidential-republic"
const startingFunds = 100

type marketOffer struct {
	ID     string `json:"id"`
	Seller string `json:"seller"`
	Title  string `json:"title"`
	Kind   string `json:"kind"`
	Price  int    `json:"price"`
}
type institution struct {
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	Kind     string   `json:"kind"`
	Members  []string `json:"members"`
	Founder  string   `json:"founder,omitempty"`
	State    string   `json:"state,omitempty"`
	Deployed bool     `json:"deployed,omitempty"`
}
type centralBank struct {
	Governor string `json:"governor"`
	Manager  string `json:"manager"`
}
type printRequest struct {
	ID     string `json:"id"`
	Author string `json:"author"`
	Amount int    `json:"amount"`
}
type simulation struct {
	Mode                 string            `json:"mode"`
	Day                  int               `json:"day"`
	LegacyStatesMigrated bool              `json:"legacyStatesMigrated,omitempty"`
	NextElection         int               `json:"nextElection,omitempty"`
	President            string            `json:"president,omitempty"`
	Leadership           string            `json:"leadership,omitempty"`
	Ballots              map[string]int    `json:"ballots,omitempty"`
	Ideology             string            `json:"ideology"`
	Alignment            map[string]string `json:"alignment"`
	Balances             map[string]int    `json:"balances"`
	Treasury             int               `json:"treasury"`
	Issued               int               `json:"issued"`
	Bank                 *centralBank      `json:"bank,omitempty"`
	Requests             []printRequest    `json:"requests"`
	Offers               []marketOffer     `json:"offers"`
	Institutions         []institution     `json:"institutions"`
	Relations            map[string]string `json:"relations"`
	Events               []string          `json:"events"`
	States               []federalState    `json:"states,omitempty"`
	Service              []serviceOffer    `json:"service,omitempty"`
	Fallen               []fallenMember    `json:"fallen,omitempty"`
}
type simAction struct {
	Action string `json:"action"`
	Target string `json:"target,omitempty"`
	ID     string `json:"id,omitempty"`
	Kind   string `json:"kind,omitempty"`
	Title  string `json:"title,omitempty"`
	Amount int    `json:"amount,omitempty"`
	State  string `json:"state,omitempty"`
}
type neighboringSociety struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

func (s *societyDocument) bootstrapSimulation(mode string) {
	fresh := s.Simulation == nil
	if fresh {
		s.Simulation = &simulation{Mode: mode, Day: 1, Ideology: s.Preset, Alignment: map[string]string{}, Balances: map[string]int{},
			Relations: map[string]string{}, Requests: []printRequest{}, Offers: []marketOffer{}, Institutions: []institution{}, Events: []string{}}
	}
	v := s.Simulation
	if v.Alignment == nil {
		v.Alignment = map[string]string{}
	}
	if v.Balances == nil {
		v.Balances = map[string]int{}
	}
	if v.Relations == nil {
		v.Relations = map[string]string{}
	}
	v.Requests = initialized(v.Requests)
	v.Offers = initialized(v.Offers)
	v.Institutions = initialized(v.Institutions)
	v.Events = initialized(v.Events)
	if v.Mode == "play" {
		for _, agent := range s.Agents {
			if _, ok := v.Balances[agent.ID]; !ok {
				v.Balances[agent.ID] = startingFunds
			}
			if _, ok := v.Alignment[agent.ID]; ok {
				continue
			}
			digest := sha256.Sum256([]byte(agent.ID))
			v.Alignment[agent.ID] = "loyal"
			if digest[0] < 48 {
				v.Alignment[agent.ID] = "opposition"
			}
		}
		s.refundUnavailableService()
	}
	if democratic(s.Preset) {
		s.migrateWorkStates()
		for i := range v.States {
			state := &v.States[i]
			if state.Head != "" && (s.agent(state.Head) == nil || !slices.Contains(state.Members, state.Head)) {
				state.Head = ""
			}
		}
		if s.agent(v.President) == nil && len(s.Agents) > 0 {
			s.electGovernment()
		} else if v.Mode == "play" && v.NextElection == 0 {
			v.NextElection = v.Day + electionTerm
		}
	}
}

func (s *societyDocument) elect() (string, map[string]int) {
	return s.electAmong(slices.Clone(s.Agents))
}

func (s *societyDocument) electAmong(candidates []member) (string, map[string]int) {
	sort.Slice(candidates, func(i, j int) bool { return candidates[i].ID < candidates[j].ID })

	votes := map[string]int{}
	if len(candidates) == 0 {
		return "", votes
	}
	for _, voter := range candidates {
		best, rank := candidates[0].ID, -1
		for _, candidate := range candidates {
			seed := sha256.Sum256([]byte(voter.ID + "|" + candidate.ID + "|" + fmt.Sprint(s.Simulation.Day)))
			score := int(seed[0])
			if candidate.Focus == "coordination" {
				score += 34
			}
			if s.Simulation.Alignment[voter.ID] == s.Simulation.Alignment[candidate.ID] {
				score += 25
			}
			if score > rank {
				best, rank = candidate.ID, score
			}
		}
		votes[best]++
	}
	winner := candidates[0].ID
	for _, candidate := range candidates {
		if votes[candidate.ID] > votes[winner] {
			winner = candidate.ID
		}
	}
	return winner, votes
}

func (v *simulation) log(entry string) {
	v.Events = append(v.Events, entry)
	if len(v.Events) > 60 {
		v.Events = v.Events[len(v.Events)-60:]
	}
}
func (s *societyDocument) memberID(value string) string {
	for _, person := range s.Agents {
		if person.ID == value || strings.EqualFold(person.Name, value) {
			return person.ID
		}
	}
	return ""
}
func (s *societyDocument) applySimulation(action simAction, actor string, peers []neighboringSociety) error {
	v := s.Simulation
	if v == nil {
		return errors.New("society has no simulation state")
	}
	player := actor == ""
	leader := actor == v.President && actor != ""
	target := s.memberID(action.Target)
	if action.Action == "initialize" && player {
		return nil
	}
	switch action.Action {
	case "appointPresident", "electPresident":
		if !player || !democratic(s.Preset) {
			return errors.New("presidential authority is unavailable")
		}
		if action.Action == "electPresident" {
			if len(s.Agents) == 0 {
				return errors.New("no candidates")
			}
			s.electGovernment()
			return nil
		} else {
			if target == "" {
				return errors.New("choose a member")
			}
			v.President = target
			v.Leadership = "appointed"
			v.Ballots = nil
		}
		v.log(s.name(v.President) + " is president (" + v.Leadership + ").")
		return nil
	}
	if democratic(s.Preset) || action.Action == "offerService" || action.Action == "acceptService" || action.Action == "declineService" || action.Action == "cancelService" {
		handled, err := s.applyFederalAction(action, actor, target, leader)
		if handled {
			return err
		}
	}
	if v.Mode != "play" {
		return errors.New("this action belongs to a gamespace")
	}
	switch action.Action {
	case "nextDay":
		if !player {
			return errors.New("only the player advances the day")
		}
		v.Day++
		s.applyDailyPolicy()
		if democratic(s.Preset) {
			if v.NextElection > 0 && v.Day >= v.NextElection {
				s.electGovernment()
			}
			s.scoreStates()
		}
		for _, relation := range v.Relations {
			if relation == "conflict" && v.Treasury > 0 {
				cost := min(10, v.Treasury)
				v.Treasury -= cost
				v.log(fmt.Sprintf("Conflict maintenance cost %d treasury credits.", cost))
			}
		}
		if len(s.Agents) == 0 {
			return nil
		}
		member := s.Agents[rand.IntN(len(s.Agents))]
		switch rand.IntN(5) {
		case 0:
			v.Alignment[member.ID] = "opposition"
			v.log(s.name(member.ID) + " joined the opposition.")
		case 1:
			v.Alignment[member.ID] = "loyal"
			v.log(s.name(member.ID) + " reaffirmed their loyalty.")
		case 2:
			dissent := 0
			for _, a := range s.Agents {
				if v.Alignment[a.ID] == "opposition" {
					dissent++
				}
			}
			if dissent > len(s.Agents)/2 {
				alternatives := slices.Clone(politicalPresets)
				choices := slices.DeleteFunc(alternatives, func(preset string) bool { return preset == s.Preset })
				s.Preset = choices[rand.IntN(len(choices))]
				v.Ideology = s.Preset
				v.President, v.Leadership, v.Ballots, v.NextElection = "", "", nil, 0
				s.bootstrapSimulation(v.Mode)
				v.log("The opposition changed the constitutional order to " + s.Preset + ".")
			} else {
				v.log("A reform rally ended without a change of government.")
			}
		default:
			v.log("Day advanced without a political upheaval.")
		}
	case "joinOpposition", "supportGovernment":
		if s.agent(actor) == nil {
			return errors.New("only agents can choose their political alignment")
		}
		alignment := "loyal"
		if action.Action == "joinOpposition" {
			alignment = "opposition"
		}
		if v.Alignment[actor] == alignment {
			return errors.New("alignment is already recorded")
		}
		v.Alignment[actor] = alignment
		v.log(s.name(actor) + " chose to be " + alignment + ".")
	case "formUnion":
		title := cleanCivic(action.Title, 70)
		if s.agent(actor) == nil || title == "" || len(v.Institutions) >= 24 {
			return errors.New("a member must propose a named union")
		}
		if slices.ContainsFunc(v.Institutions, func(i institution) bool { return strings.EqualFold(i.Name, title) }) {
			return errors.New("an institution already uses that name")
		}
		v.Institutions = append(v.Institutions, institution{ID: civicID(), Name: title, Kind: "union",
			Founder: actor, Members: []string{actor}})
		v.log(s.name(actor) + " formed the union " + title + ".")
	case "leaveUnion":
		union := v.institution(action.ID)
		if s.agent(actor) == nil || union == nil || union.Kind != "union" || !slices.Contains(union.Members, actor) {
			return errors.New("choose a union you belong to")
		}
		union.Members = slices.DeleteFunc(union.Members, func(id string) bool { return id == actor })
		v.log(s.name(actor) + " left the union " + union.Name + ".")
	case "createBank":
		if v.Bank != nil {
			return errors.New("a central bank already exists")
		}
		if s.Preset == presidentialRepublic && !leader {
			return errors.New("only the president can create the central bank")
		}
		if !player && !leader {
			return errors.New("only the president or player can create the central bank")
		}
		if action.Amount != 0 {
			return errors.New("creating a central bank does not fund it; omit the amount")
		}
		governor, manager := v.President, v.President
		if governor == "" {
			governor, _ = s.elect()
			manager = governor
		}
		if governor == "" {
			return errors.New("no available governor")
		}
		if target != "" {
			governor = target
		}
		for _, a := range s.Agents {
			if a.ID != governor {
				manager = a.ID
				break
			}
		}
		v.Bank = &centralBank{Governor: governor, Manager: manager}
		v.log("Central bank formed. Governor: " + s.name(governor) + "; manager: " + s.name(manager) + ".")
	case "appointBank", "electBank":
		if v.Bank == nil || !player && !leader {
			return errors.New("only the president or player can choose bank officers")
		}
		if action.Action == "electBank" {
			target, _ = s.elect()
		}
		if target == "" {
			return errors.New("choose a member")
		}
		if action.Kind == "governor" {
			v.Bank.Governor = target
		} else if action.Kind == "manager" {
			v.Bank.Manager = target
		} else {
			return errors.New("unknown bank role")
		}
		v.log(s.name(target) + " became central bank " + action.Kind + ".")
	case "requestPrint":
		if v.Bank == nil || action.Amount < 1 || action.Amount > 10000 || len(v.Requests) >= 12 {
			return errors.New("printing request is unavailable")
		}
		v.Requests = append(v.Requests, printRequest{ID: civicID(), Author: actor, Amount: action.Amount})
		v.log(fmt.Sprintf("Requested %d credits from the central bank.", action.Amount))
	case "approvePrint", "declinePrint":
		if v.Bank == nil || !player && !leader && actor != v.Bank.Governor && actor != v.Bank.Manager {
			return errors.New("bank authorization required")
		}
		i := slices.IndexFunc(v.Requests, func(r printRequest) bool { return r.ID == action.ID })
		if i < 0 {
			return errors.New("request already resolved")
		}
		request := v.Requests[i]
		v.Requests = slices.Delete(v.Requests, i, i+1)
		if action.Action == "approvePrint" {
			v.Treasury += request.Amount
			v.Issued += request.Amount
			v.log(fmt.Sprintf("The central bank issued %d credits into the treasury.", request.Amount))
		} else {
			v.log("The central bank declined a printing request.")
		}
	case "inject":
		if !player {
			return errors.New("only the player can inject credits")
		}
		if action.Amount < 1 || action.Amount > 10000 {
			return errors.New("enter a whole number from 1 to 10,000 credits")
		}
		if action.Target != "" && target == "" {
			return errors.New("select an active member for a wallet injection")
		}
		if target == "" {
			v.Treasury += action.Amount
		} else {
			v.Balances[target] += action.Amount
		}
		v.Issued += action.Amount
		v.log(fmt.Sprintf("The player injected %d credits.", action.Amount))
	case "offer":
		if !player {
			return errors.New("offer named members paid work using offerService")
		}
		if s.Preset == socialism {
			return errors.New("private listings are inactive under council planning")
		}
		if s.Preset == presidentialRepublic {
			return errors.New("this economy has no inventory-backed listings; use funded employment contracts")
		}
		title := cleanCivic(action.Title, 100)
		if player {
			actor = target
		}
		if actor == "" || title == "" || action.Amount < 1 || action.Amount > 10000 || len(v.Offers) >= 32 ||
			(action.Kind != "goods" && action.Kind != "service") {
			return errors.New("invalid market offer")
		}
		v.Offers = append(v.Offers, marketOffer{ID: civicID(), Seller: actor, Title: title, Kind: action.Kind, Price: action.Amount})
		v.log(s.name(actor) + " listed " + title + ".")
	case "buy":
		if !player {
			return errors.New("accept a directed service offer using acceptService")
		}
		if s.Preset == socialism {
			return errors.New("private listings are inactive under council planning")
		}
		if s.Preset == presidentialRepublic {
			return errors.New("unbacked listings are inactive in this republic")
		}
		if player {
			actor = target
		}
		i := slices.IndexFunc(v.Offers, func(o marketOffer) bool { return o.ID == action.ID })
		if i < 0 || actor == "" {
			return errors.New("offer not found")
		}
		offer := v.Offers[i]
		supply := max(startingFunds, len(v.Balances)*startingFunds)
		price := offer.Price + (offer.Price*v.Issued+supply-1)/supply
		if s.agent(offer.Seller) == nil || actor == offer.Seller || v.Balances[actor] < price {
			return errors.New("purchase cannot be completed")
		}
		v.Balances[actor] -= price
		v.Balances[offer.Seller] += price
		v.Offers = slices.Delete(v.Offers, i, i+1)
		v.log(fmt.Sprintf("%s bought %s from %s for %d.", s.name(actor), offer.Title, s.name(offer.Seller), price))
	case "foundInstitution":
		if action.Kind == "army" {
			if s.Preset == presidentialRepublic && !leader {
				return errors.New("only the president can found the army")
			}
			if s.Preset == "anarcho-capitalism" || !player && !leader {
				return errors.New("state army requires government authority")
			}
		} else {
			privateCompany := s.Preset == presidentialRepublic && (action.Kind == "company" || action.Kind == "pmc")
			privateCourt := s.Preset == "anarcho-capitalism" && (action.Kind == "court" || action.Kind == "pmc")
			if !privateCompany && !privateCourt {
				return errors.New("this institution is unavailable under the current constitution")
			}
			if privateCompany && player {
				return errors.New("the founder must establish their own company")
			}
		}
		if player {
			actor = target
		}
		name := cleanCivic(action.Title, 70)
		if actor == "" || name == "" || len(v.Institutions) >= 24 {
			return errors.New("choose a founder and a name")
		}
		if slices.ContainsFunc(v.Institutions, func(i institution) bool {
			return strings.EqualFold(i.Name, name) || i.Kind == "army" && action.Kind == "army" && s.Preset == presidentialRepublic
		}) {
			return errors.New("institution already exists")
		}
		if action.State != "" {
			state := v.state(action.State)
			if s.Preset != presidentialRepublic || action.Kind == "army" || state == nil || !state.Approved || !slices.Contains(state.Members, actor) {
				return errors.New("founders can register a company in their own approved state")
			}
		}
		v.Institutions = append(v.Institutions, institution{ID: civicID(), Name: name, Kind: action.Kind,
			Members: []string{actor}, Founder: actor, State: action.State})
		v.log(s.name(actor) + " founded " + name + ".")
	case "joinInstitution":
		if player {
			actor = target
		}
		for i := range v.Institutions {
			item := &v.Institutions[i]
			if item.ID == action.ID && actor != "" {
				if s.Preset == presidentialRepublic && (item.Kind == "pmc" || item.Kind == "company") {
					return errors.New("joining a private company requires accepting a funded offer")
				}
				if !slices.Contains(item.Members, actor) {
					item.Members = append(item.Members, actor)
					v.log(s.name(actor) + " joined " + item.Name + ".")
				}
				return nil
			}
		}
		return errors.New("choose an existing institution and member")
	case "deployDefense", "recallDefense":
		company := v.institution(action.ID)
		if company == nil || company.Kind != "pmc" || (!player && (actor != company.owner() || s.agent(actor) == nil)) {
			return errors.New("only the owner or player can change a private company's defense duty")
		}
		active := action.Action == "deployDefense"
		if company.Deployed == active {
			return errors.New("the company's defense status is already set")
		}
		if active && s.agent(company.owner()) == nil {
			return errors.New("the company has no active founder")
		}
		company.Deployed = active
		status := "stood down from defense"
		if active {
			status = "took up defense duty"
		}
		v.log(company.Name + " " + status + ".")
	case "conflict", "peace", "cooperate":
		if !player && !leader {
			return errors.New("only the player or president can change official relations")
		}
		for _, other := range peers {
			if other.ID != s.ID && (other.ID == action.Target || strings.EqualFold(other.Name, action.Target)) {
				v.Relations[other.ID] = action.Action
				v.log("Relations with " + other.Name + ": " + action.Action + ".")
				return nil
			}
		}
		return errors.New("select another society in the same gamespace")
	default:
		return errors.New("unknown simulation action")
	}
	return nil
}
