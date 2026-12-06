package main

import (
	"slices"
	"testing"
)

func TestFederalStateAndFundedService(t *testing.T) {
	s, err := openSociety([]byte(`{"id":"test","name":"Federal test","preset":"presidential-republic","agents":[{"id":"p","name":"President"},{"id":"f","name":"Founder"},{"id":"w","name":"Worker"}]}`))
	if err != nil {
		t.Fatal(err)
	}
	s.bootstrapSimulation("play")
	v := s.Simulation
	v.President = "p"
	ok := func(actor string, action simAction) {
		t.Helper()
		if err := s.applySimulation(action, actor, nil); err != nil {
			t.Fatalf("%s: %v", action.Action, err)
		}
	}
	reject := func(actor string, action simAction) {
		t.Helper()
		if err := s.applySimulation(action, actor, nil); err == nil {
			t.Fatalf("%s unexpectedly accepted", action.Action)
		}
	}
	reject("f", simAction{Action: "offer", Kind: "service", Title: "made up", Amount: 20})
	ok("f", simAction{Action: "proposeState", Title: "North"})
	north := v.States[0].ID
	if v.States[0].Approved || len(v.States[0].Members) != 0 {
		t.Fatal("proposal acted as an approved state")
	}
	reject("f", simAction{Action: "approveState", ID: north})
	ok("p", simAction{Action: "approveState", ID: north})
	ok("p", simAction{Action: "proposeState", Title: "South"})
	south := v.States[1].ID
	ok("p", simAction{Action: "approveState", ID: south})
	reject("f", simAction{Action: "foundInstitution", Kind: "pmc", Title: "Guard", State: south})
	ok("f", simAction{Action: "foundInstitution", Kind: "pmc", Title: "Guard", State: north})
	ok("f", simAction{Action: "foundInstitution", Kind: "company", Title: "Workshop", State: north})
	company := v.Institutions[0].ID
	reject("w", simAction{Action: "joinInstitution", ID: company})
	reject("w", simAction{Action: "offerService", ID: company, Target: "p", Amount: 20})
	reject("f", simAction{Action: "offerService", ID: company, Target: "w", Amount: 101})
	ok("f", simAction{Action: "offerService", ID: company, Target: "w", Amount: 45})
	offer := v.Service[0].ID
	if v.Balances["f"] != 55 || v.Balances["w"] != 100 || len(v.Institutions[0].Members) != 1 {
		t.Fatal("wage was not reserved until acceptance")
	}
	reject("p", simAction{Action: "acceptService", ID: offer})
	ok("w", simAction{Action: "acceptService", ID: offer})
	reject("w", simAction{Action: "acceptService", ID: offer})
	if v.Balances["f"] != 55 || v.Balances["w"] != 145 || !slices.Contains(v.Institutions[0].Members, "w") {
		t.Fatal("service acceptance did not pay or update membership")
	}
	ok("f", simAction{Action: "offerService", ID: company, Target: "p", Amount: 10})
	ok("p", simAction{Action: "declineService", ID: v.Service[0].ID})
	ok("f", simAction{Action: "offerService", ID: company, Target: "p", Amount: 10})
	ok("f", simAction{Action: "cancelService", ID: v.Service[0].ID})
	if v.Balances["f"] != 55 || len(v.Service) != 0 {
		t.Fatal("reserved funds were not refunded")
	}
	ok("w", simAction{Action: "joinState", ID: north})
	for _, member := range []string{"p", "f", "w"} {
		v.Alignment[member] = "loyal"
	}
	ok("", simAction{Action: "nextDay"})
	if v.States[0].Score != 3 || v.States[1].Score != 1 {
		t.Fatalf("unexpected state competition results: %+v", v.States)
	}
	reject("f", simAction{Action: "dissolveState", ID: north})
	ok("p", simAction{Action: "dissolveState", ID: north})
	if v.state(north) != nil || len(v.Institutions) != 2 || v.Institutions[0].State != "" {
		t.Fatal("dissolution failed to preserve and detach private companies")
	}
	association := "create"
	civic := civicInput{Preset: presidentialRepublic, Actor: "f", Participants: []participant{{ID: "f"}},
		Association: &associationAction{Action: &association, Name: "old-style association"}}
	if state := civic.apply(); len(state.Groups) != 0 {
		t.Fatal("republic still creates associations")
	}
	s.dirty = true
	data, err := s.bytes()
	if err != nil {
		t.Fatal(err)
	}
	reopened, err := openSociety(data)
	if err != nil || reopened.Simulation.Balances["w"] != 145 {
		t.Fatal("balances were not persisted", err)
	}
}
