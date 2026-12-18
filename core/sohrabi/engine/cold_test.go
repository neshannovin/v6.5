package engine

import "testing"

func TestRaceSkippedSentinelIsDistinct(t *testing.T) {
	if errRaceSkipped == nil || errRaceSkipped.Error() == "" {
		t.Fatal("sentinel must exist")
	}
}
