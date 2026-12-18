package engine

import (
	"testing"

	"sohrabi-core/sohrabi/profile"
)

func TestColdStartRaceIsBoundedToWinnerAndStandby(t *testing.T) {
	for _, p := range []profile.Profile{
		{},
		{Network: "metered"},
		{Advanced: map[string]any{"batterySaver": true}},
	} {
		if got := raceWidth(p); got != 2 {
			t.Fatalf("raceWidth(%q) = %d, want 2", p.Network, got)
		}
	}
}
