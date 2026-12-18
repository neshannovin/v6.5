package engine

import (
	"testing"
	"time"

	"sohrabi-core/sohrabi/profile"
)

func TestLeanRaceKeepsOnlyAProvenLeader(t *testing.T) {
	m := &Manager{}
	a := profile.Profile{ID: "a"}
	b := profile.Profile{ID: "b"}
	if got := m.leanRace([]profile.Profile{a, b}); len(got) != 2 {
		t.Fatalf("unmeasured leader must keep a 2-way race, got %d", len(got))
	}
	m.quality.record("a", 200*time.Millisecond, nil)
	got := m.leanRace([]profile.Profile{a, b})
	if len(got) != 1 || got[0].ID != "a" {
		t.Fatalf("proven leader must race alone, got %+v", got)
	}
}

func TestSuggestionIsReportedButNeverApplied(t *testing.T) {
	m := New(Options{DataDir: t.TempDir(), Platform: "test"})
	if m.hasSuggestion() {
		t.Fatal("fresh manager must have no suggestion")
	}
	m.setSuggestion(&Suggestion{ID: "x", Name: "X", DelayMs: 200, CurrentMs: 1500, Reason: "slow"})
	st := m.Status()
	if st.Suggest == nil || st.Suggest.ID != "x" {
		t.Fatalf("status must expose the suggestion, got %+v", st.Suggest)
	}
	if st.Profile != "" {
		t.Fatalf("a suggestion must not change the active profile, got %q", st.Profile)
	}
}
