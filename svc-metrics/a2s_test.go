package main

import (
	"encoding/hex"
	"testing"
)

// A2S_INFO reply captured from a Squad 44 dedicated server (app 746200, build
// 21989442) on its query port, 0 of 50 players.
const squad44A2SInfo = "ffffffff49114269704f7073204a5553542d333220746573740056656768656c204f6666656e736976652052616e646f6d20303100706f7374736372697074756d00706f7374736372697074756d000000003200646c000064657600b16b1e00a455ebcecf40014255494c4449443a302c4f574e494e4749443a39303330303438303136353838303833322c4f574e494e474e414d453a4269704f7073204a5553542d333220746573742c53455353494f4e464c4147533a3137312c4d6174636854696d656f75745f663a3132302e3030303030302c5075626c696351756575655f693a3000dc3b0b0000000000"

func TestParseA2SInfoSquad44(t *testing.T) {
	t.Parallel()
	data, err := hex.DecodeString(squad44A2SInfo)
	if err != nil {
		t.Fatal(err)
	}
	n, err := parseA2SInfo(data)
	if err != nil {
		t.Fatal(err)
	}
	if n != 0 {
		t.Errorf("players = %d, want 0", n)
	}
}

func TestA2SPortFallback(t *testing.T) {
	t.Setenv("SQ44_QUERY_PORT", "")
	st, err := newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{QueryPortEnv: "SQ44_QUERY_PORT", Port: 27165}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*a2sStrategy).port; p != 27165 {
		t.Errorf("port = %d, want 27165 from a2s.port", p)
	}

	st, err = newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*a2sStrategy).port; p != 27015 {
		t.Errorf("port = %d, want default 27015", p)
	}

	t.Setenv("SQ44_QUERY_PORT", "30000")
	st, err = newStrategy(&MetricsConfig{Strategy: "a2s", A2S: &A2SConfig{QueryPortEnv: "SQ44_QUERY_PORT", Port: 27165}})
	if err != nil {
		t.Fatal(err)
	}
	if p := st.(*a2sStrategy).port; p != 30000 {
		t.Errorf("port = %d, want 30000 from env", p)
	}
}
