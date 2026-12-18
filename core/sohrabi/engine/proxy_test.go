package engine
import("errors";"testing";"time")
func TestQualityPenalizesJitterAndFailures(t *testing.T){
 var b qualityBook
 b.record("stable",100*time.Millisecond,nil)
 b.record("stable",105*time.Millisecond,nil)
 b.record("unstable",90*time.Millisecond,nil)
 b.record("unstable",500*time.Millisecond,nil)
 if b.score("stable")>=b.score("unstable"){t.Fatal("jitter was not penalized")}
 before:=b.score("stable")
 b.record("stable",0,errors.New("offline"))
 if b.score("stable")<=before{t.Fatal("failure was not penalized")}
}
