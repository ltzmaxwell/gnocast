package markets

import (
	"strings"

	"gno.land/p/nt/avl/pager/v0"
	"gno.land/p/nt/avl/rotree/v0"
	"gno.land/p/nt/ufmt/v0"
	"gno.land/r/ltzmaxwell/gnocast/oracle"
)

// Render provides transparent, human-readable gnoweb pages for all GnoCast markets
// alongside live solvency verification data.
func Render(path string) string {
	path = strings.TrimSpace(path)
	if path == "" || strings.HasPrefix(path, "?") {
		return renderHome(path)
	}
	if strings.HasPrefix(path, "m/") {
		return renderMarket(strings.TrimPrefix(path, "m/"))
	}
	if marketMap.Has(path) {
		return renderMarket(path)
	}
	return "# 404 — Market Not Found\n\nReturn to [GnoCast Markets](/r/ltzmaxwell/gnocast/markets)."
}

func fmtGnot(ugnot int64) string {
	whole := ugnot / 1_000_000
	rem := ugnot % 1_000_000
	if rem < 0 {
		rem = -rem
	}
	hundredths := rem / 10_000
	if hundredths < 10 {
		return ufmt.Sprintf("%d.0%d GNOT", whole, hundredths)
	}
	return ufmt.Sprintf("%d.%d GNOT", whole, hundredths)
}

func fmtPct(bps int64) string {
	whole := bps / 100
	frac := bps % 100
	if frac < 10 {
		return ufmt.Sprintf("%d.0%d%%", whole, frac)
	}
	return ufmt.Sprintf("%d.%d%%", whole, frac)
}

func renderHome(rawPath string) string {
	var b strings.Builder
	b.WriteString("# GnoCast — Prediction Markets on gno.land\n\n")
	b.WriteString("Complete-set FPMM binary prediction markets backed 1:1 by native `ugnot`, settled via [GnoCast Optimistic Oracle](/r/ltzmaxwell/gnocast/oracle).\n\n")

	if paused {
		b.WriteString("> [!WARNING]\n> New trades and market creation are currently paused. LP withdrawal, Merge, ClaimFees, and Redeem remain open.\n\n")
	}

	b.WriteString("## Protocol Vault\n\n")
	b.WriteString(ufmt.Sprintf("- **Markets:** %d\n", marketMap.Size()))
	b.WriteString(ufmt.Sprintf("- **Locked Collateral:** %s (`%d ugnot`)\n", fmtGnot(totalCollateral), totalCollateral))
	b.WriteString(ufmt.Sprintf("- **Accrued LP Fees:** %s (`%d ugnot`)\n\n", fmtGnot(totalLPFees), totalLPFees))

	b.WriteString("## Markets\n\n")
	if marketMap.Size() == 0 {
		b.WriteString("_No markets created yet._\n")
		return b.String()
	}

	ro := rotree.Wrap(marketMap, nil)
	p := pager.NewPager(ro, 20, true)
	page := p.MustGetPageByPath(rawPath)

	b.WriteString("| ID | Category | YES Odds | Volume | Collateral | Status | Question |\n")
	b.WriteString("| :--- | :--- | ---: | ---: | ---: | :--- | :--- |\n")
	for _, item := range page.Items {
		m := item.Value.(*Market)
		statusStr := "OPEN"
		if m.Status == MarketResolved {
			statusStr = "RESOLVED: " + oracle.OutcomeName(m.FinalOutcome)
		}
		b.WriteString(ufmt.Sprintf("| [%s](/r/ltzmaxwell/gnocast/markets:%s) | %s | **%s** | %s | %s | `%s` | %s |\n",
			m.ID, m.ID, m.Category, fmtPct(m.Pool.YesPriceBps()),
			fmtGnot(m.Pool.TotalVolume), fmtGnot(m.Pool.Collateral), statusStr, m.Question))
	}
	if picker := page.Picker(rawPath); picker != "" {
		b.WriteString("\n" + picker + "\n")
	}
	return b.String()
}

func renderMarket(id string) string {
	v := marketMap.Get(id)
	if v == nil {
		return "# Market Not Found: `" + id + "`\n"
	}
	m := v.(*Market)
	ok, col, totY, totN := CheckSolvency(m.ID)
	solvencyBadge := "PASS"
	if !ok {
		solvencyBadge = "FAIL"
	}
	statusStr := "OPEN"
	if m.Status == MarketResolved {
		statusStr = "RESOLVED (" + oracle.OutcomeName(m.FinalOutcome) + ")"
	}

	var b strings.Builder
	b.WriteString(ufmt.Sprintf("# %s\n\n", m.Question))
	b.WriteString(ufmt.Sprintf("**Market `%s`** · Category: `%s` · Status: **`%s`**\n\n", m.ID, m.Category, statusStr))

	b.WriteString("## Live Odds & Liquidity\n\n")
	b.WriteString(ufmt.Sprintf("- **YES:** **%s** | **NO:** **%s**\n", fmtPct(m.Pool.YesPriceBps()), fmtPct(m.Pool.NoPriceBps())))
	b.WriteString(ufmt.Sprintf("- **Pool Reserves:** YES=`%d` · NO=`%d` | **Total LP:** `%d`\n", m.Pool.YesReserve, m.Pool.NoReserve, m.Pool.TotalLP))
	b.WriteString(ufmt.Sprintf("- **Volume:** %s (%d trades) | **LP Fee:** %s (`%d bps`)\n", fmtGnot(m.Pool.TotalVolume), m.TradeCount, fmtGnot(m.Pool.TotalFees), m.Pool.FeeBps))
	b.WriteString(ufmt.Sprintf("- **Vault Solvency Check:** `%s` (`collateral=%d`, `totalYES=%d`, `totalNO=%d`)\n\n", solvencyBadge, col, totY, totN))

	b.WriteString("## Resolution Rules\n\n")
	b.WriteString(m.Rubric + "\n\n")
	b.WriteString(ufmt.Sprintf("- **Close Time (Unix):** `%d`\n", m.CloseTime))
	b.WriteString(ufmt.Sprintf("- **Oracle Case:** [`/r/ltzmaxwell/gnocast/oracle:case/%s`](/r/ltzmaxwell/gnocast/oracle:case/%s)\n", m.ID, m.ID))
	b.WriteString(ufmt.Sprintf("- **Bond:** %s | **Challenge Window:** `%ds`\n\n", fmtGnot(m.BondAmount), m.ChallengeWindow))

	b.WriteString("[Back to All Markets](/r/ltzmaxwell/gnocast/markets)\n")
	return b.String()
}
