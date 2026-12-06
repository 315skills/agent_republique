package main

import (
	"fmt"
	"strings"
)

const (
	socialDemocracy  = "social-democracy"
	socialism        = "socialism"
	ultranationalism = "ultranationalism"
)

var politicalPresets = []string{
	"anarcho-capitalism", "collectivist-anarchism", "anarcho-primitivism",
	presidentialRepublic, socialDemocracy, socialism, ultranationalism,
}

const electionTerm = 7

func democratic(preset string) bool {
	return preset == presidentialRepublic || preset == socialDemocracy
}

func (s *societyDocument) electGovernment() {
	v := s.Simulation
	v.President, v.Ballots = s.elect()
	if v.President == "" {
		return
	}
	v.Leadership = "elected"
	v.log(s.name(v.President) + " won the presidential election.")
	if v.Mode == "play" {
		v.NextElection = v.Day + electionTerm
		for i := range v.States {
			state := &v.States[i]
			if !state.Approved {
				continue
			}
			var nominees []member
			for _, id := range state.Members {
				if agent := s.agent(id); agent != nil {
					nominees = append(nominees, *agent)
				}
			}
			state.Head, _ = s.electAmong(nominees)
			if state.Head != "" {
				v.log(s.name(state.Head) + " was elected head of " + state.Name + ".")
			}
		}
	}
}

func usesWorkerCouncils(preset string) bool {
	return preset == "collectivist-anarchism" || preset == socialism
}

func (s *societyDocument) applyDailyPolicy() {
	v := s.Simulation
	switch s.Preset {
	case socialDemocracy:
		tax, benefits := 0, 0
		for _, member := range s.Agents {
			contribution := max(0, v.Balances[member.ID]-100) / 5
			v.Balances[member.ID] -= contribution
			v.Treasury += contribution
			tax += contribution
		}
		// Divide available funds evenly before paying individual shortfalls.
		eligible := 0
		for _, member := range s.Agents {
			if v.Balances[member.ID] < 60 {
				eligible++
			}
		}
		if eligible > 0 {
			share := v.Treasury / eligible
			for _, member := range s.Agents {
				if balance := v.Balances[member.ID]; balance < 60 {
					benefit := min(60-balance, share)
					v.Balances[member.ID] += benefit
					v.Treasury -= benefit
					benefits += benefit
				}
			}
		}
		v.log(fmt.Sprintf("Public accounts: %d credits collected, %d paid in benefits.", tax, benefits))
	case socialism:
		if len(s.Agents) == 0 {
			return
		}
		dividend := min(10, v.Treasury/len(s.Agents))
		for _, member := range s.Agents {
			v.Balances[member.ID] += dividend
			v.Treasury -= dividend
		}
		v.log(fmt.Sprintf("The common treasury paid every member a dividend of %d credits.", dividend))
	case ultranationalism:
		levy, loyal := 0, 0
		for _, member := range s.Agents {
			amount := min(5, v.Balances[member.ID])
			v.Balances[member.ID] -= amount
			v.Treasury += amount
			levy += amount
			if v.Alignment[member.ID] == "loyal" {
				loyal++
			}
		}
		stipend := 0
		if loyal > 0 {
			stipend = min(3, v.Treasury/loyal)
			for _, member := range s.Agents {
				if v.Alignment[member.ID] == "loyal" {
					v.Balances[member.ID] += stipend
					v.Treasury -= stipend
				}
			}
		}
		v.log(fmt.Sprintf("The administration collected %d credits and paid loyal members %d each.", levy, stipend))
	}
}

func presetChoices() string { return strings.Join(politicalPresets, ", ") }
