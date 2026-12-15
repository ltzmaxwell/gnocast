package markets

import (
	"encoding/base64"
	"strings"

	"gno.land/p/nt/avl/pager/v0"
	"gno.land/p/nt/avl/rotree/v0"
	"gno.land/p/nt/markdown/sanitize/v0"
	"gno.land/p/nt/ufmt/v0"
	"gno.land/r/ltzmaxwell/gnocast/oracle"
)

// Render provides transparent, markdown-sanitized gnoweb pages for all GnoCast markets
// alongside live solvency verification data, an SVG odds bar, and prefilled $help actions.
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

func oddsBarSVG(yesBps, noBps int64) string {
	const width = 440
	yesW := (yesBps * width) / 10_000
	if yesW < 0 {
		yesW = 0
	}
	if yesW > width {
		yesW = width
	}
	noW := width - yesW
	svg := ufmt.Sprintf(
		`<svg xmlns="http://www.w3.org/2000/svg" width="440" height="44" viewBox="0 0 440 44">`+
			`<rect x="0" y="0" width="440" height="44" rx="8" fill="#0f172a"/>`+
			`<rect x="0" y="22" width="%d" height="22" rx="4" fill="#10b981"/>`+
			`<rect x="%d" y="22" width="%d" height="22" rx="4" fill="#f43f5e"/>`+
			`<text x="10" y="15" fill="#10b981" font-family="monospace" font-size="12" font-weight="bold">YES %s</text>`+
			`<text x="430" y="15" text-anchor="end" fill="#f43f5e" font-family="monospace" font-size="12" font-weight="bold">NO %s</text>`+
			`</svg>`,
		yesW, yesW, noW, fmtPct(yesBps), fmtPct(noBps),
	)
	return "![YES/NO Odds](data:image/svg+xml;base64," + base64.StdEncoding.EncodeToString([]byte(svg)) + ")"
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
			sanitize.TableCell(m.ID), sanitize.URL(m.ID), sanitize.TableCell(m.Category),
			fmtPct(m.Pool.YesPriceBps()), fmtGnot(m.Pool.TotalVolume),
			fmtGnot(m.Pool.Collateral), statusStr, sanitize.TableCell(m.Question)))
	}
	if picker := page.Picker(rawPath); picker != "" {
		b.WriteString("\n" + picker + "\n")
	}
	return b.String()
}

func renderMarket(id string) string {
	v := marketMap.Get(id)
	if v == nil {
		return "# Market Not Found: " + sanitize.InlineCode(id) + "\n"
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
	yesBps := m.Pool.YesPriceBps()
	noBps := m.Pool.NoPriceBps()
	safeID := sanitize.URL(m.ID)

	var b strings.Builder
	b.WriteString(ufmt.Sprintf("# %s\n\n", sanitize.InlineText(m.Question)))
	b.WriteString(ufmt.Sprintf("**Market %s** · Category: %s · Status: **`%s`**\n\n",
		sanitize.InlineCode(m.ID), sanitize.InlineCode(m.Category), statusStr))

	b.WriteString("## Live Odds & Liquidity\n\n")
	b.WriteString(oddsBarSVG(yesBps, noBps) + "\n\n")
	b.WriteString(ufmt.Sprintf("- **YES:** **%s** | **NO:** **%s**\n", fmtPct(yesBps), fmtPct(noBps)))
	b.WriteString(ufmt.Sprintf("- **Pool Reserves:** YES=`%d` · NO=`%d` | **Total LP:** `%d`\n", m.Pool.YesReserve, m.Pool.NoReserve, m.Pool.TotalLP))
	b.WriteString(ufmt.Sprintf("- **Volume:** %s (%d trades) | **LP Fee:** %s (`%d bps`)\n", fmtGnot(m.Pool.TotalVolume), m.TradeCount, fmtGnot(m.Pool.TotalFees), m.Pool.FeeBps))
	b.WriteString(ufmt.Sprintf("- **Vault Solvency Check:** `%s` (`collateral=%d`, `totalYES=%d`, `totalNO=%d`)\n\n", solvencyBadge, col, totY, totN))

	b.WriteString("## Actions (Direct gnoweb / Adena)\n\n")
	if m.Status == MarketOpen && !paused {
		b.WriteString(ufmt.Sprintf("- [Buy YES (1 GNOT)](/r/ltzmaxwell/gnocast/markets$help&func=Buy&marketID=%s&sideStr=YES&minSharesOut=1&.send=1000000ugnot) · ", safeID))
		b.WriteString(ufmt.Sprintf("[Buy NO (1 GNOT)](/r/ltzmaxwell/gnocast/markets$help&func=Buy&marketID=%s&sideStr=NO&minSharesOut=1&.send=1000000ugnot) · ", safeID))
		b.WriteString(ufmt.Sprintf("[Add Liquidity (10 GNOT)](/r/ltzmaxwell/gnocast/markets$help&func=AddLiquidity&marketID=%s&minLPMinted=1&.send=10000000ugnot)\n\n", safeID))
	} else {
		b.WriteString(ufmt.Sprintf("- [Sync Resolution](/r/ltzmaxwell/gnocast/markets$help&func=SyncResolution&marketID=%s) · ", safeID))
		b.WriteString(ufmt.Sprintf("[Redeem Winning Shares](/r/ltzmaxwell/gnocast/markets$help&func=Redeem&marketID=%s) · ", safeID))
		b.WriteString(ufmt.Sprintf("[Claim LP Fees](/r/ltzmaxwell/gnocast/markets$help&func=ClaimFees&marketID=%s)\n\n", safeID))
	}

	b.WriteString("## Resolution Rules\n\n")
	b.WriteString(sanitize.Block(m.Rubric) + "\n\n")
	b.WriteString(ufmt.Sprintf("- **Close Time (Unix):** `%d`\n", m.CloseTime))
	b.WriteString(ufmt.Sprintf("- **Oracle Case:** [`/r/ltzmaxwell/gnocast/oracle:case/%s`](/r/ltzmaxwell/gnocast/oracle:case/%s)\n", sanitize.InlineText(m.ID), safeID))
	b.WriteString(ufmt.Sprintf("- **Bond:** %s | **Challenge Window:** `%ds`\n\n", fmtGnot(m.BondAmount), m.ChallengeWindow))

	b.WriteString("[Back to All Markets](/r/ltzmaxwell/gnocast/markets)\n")
	return b.String()
}
