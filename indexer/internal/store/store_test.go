package store

import (
	"testing"
)

func TestDemoSeedAndWALReplay(t *testing.T) {
	dir := t.TempDir()
	s1, err := New(dir, "demo", "gnoland-1", "gno.land/r/ltzmaxwell/gnocast/markets", "gno.land/r/ltzmaxwell/gnocast/oracle")
	if err != nil {
		t.Fatal(err)
	}
	if err := s1.SeedDemo(); err != nil {
		t.Fatal(err)
	}
	h1 := s1.Health()
	if h1.MarketCount < 8 {
		t.Fatalf("expected >=8 seeded markets, got %d", h1.MarketCount)
	}
	for _, m := range s1.ListMarkets("", "", "", "volume") {
		if !m.SolvencyOK {
			t.Fatalf("market %s failed solvency check: col=%d totY=%d totN=%d",
				m.ID, m.Collateral, m.YesReserve+m.TotalUserYes, m.NoReserve+m.TotalUserNo)
		}
	}

	// Reload from WAL into a brand-new Store instance -> must reproduce identical state!
	s2, err := New(dir, "demo", "gnoland-1", "gno.land/r/ltzmaxwell/gnocast/markets", "gno.land/r/ltzmaxwell/gnocast/oracle")
	if err != nil {
		t.Fatal(err)
	}
	h2 := s2.Health()
	if h1.MarketCount != h2.MarketCount || h1.TotalVolume != h2.TotalVolume || h1.TotalTVL != h2.TotalTVL || h1.TotalTrades != h2.TotalTrades {
		t.Fatalf("WAL replay mismatch: before=%+v after=%+v", h1, h2)
	}
}
