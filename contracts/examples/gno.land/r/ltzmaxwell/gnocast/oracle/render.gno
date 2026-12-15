package oracle

import (
	"strings"

	"gno.land/p/nt/avl/pager/v0"
	"gno.land/p/nt/avl/rotree/v0"
	"gno.land/p/nt/markdown/sanitize/v0"
	"gno.land/p/nt/ufmt/v0"
)

// Render serves human-readable, markdown-sanitized gnoweb pages for the oracle dashboard and individual cases.
func Render(path string) string {
	path = strings.TrimSpace(path)
	if path == "" || strings.HasPrefix(path, "?") {
		return renderIndex(path)
	}
	if strings.HasPrefix(path, "case/") {
		id := strings.TrimPrefix(path, "case/")
		return renderCase(id)
	}
	if cases.Has(path) {
		return renderCase(path)
	}
	return "# 404 — Oracle Case Not Found\n\nReturn to [GnoCast Oracle](/r/ltzmaxwell/gnocast/oracle)."
}

func renderIndex(rawPath string) string {
	var b strings.Builder
	b.WriteString("# GnoCast Optimistic Oracle (`/r/ltzmaxwell/gnocast/oracle`)\n\n")
	b.WriteString("UMA-style optimistic bond resolver with multi-sig Arbiter Council dispute escalation and a 7-day permissionless liveness failsafe.\n\n")

	b.WriteString("## Vault & Council Status\n\n")
	b.WriteString(ufmt.Sprintf("- **Registered Cases:** %d\n", cases.Size()))
	b.WriteString(ufmt.Sprintf("- **Active Locked Bonds:** %d ugnot\n", activeBonds))
	b.WriteString(ufmt.Sprintf("- **Accrued Slash Fees:** %d ugnot\n", feePool))
	b.WriteString(ufmt.Sprintf("- **Arbiter Council:** %d members (quorum: %d)\n", arbiters.Size(), arbiterQuorum))
	b.WriteString(ufmt.Sprintf("- **Authorized Markets Realm:** %s\n\n", sanitize.InlineCode(marketsPkgPath)))

	b.WriteString("## Cases\n\n")
	if cases.Size() == 0 {
		b.WriteString("_No markets registered yet._\n")
		return b.String()
	}

	ro := rotree.Wrap(cases, nil)
	p := pager.NewPager(ro, 20, true)
	page := p.MustGetPageByPath(rawPath)

	b.WriteString("| Market | Status | Proposed | Final | Bond (ugnot) | Question |\n")
	b.WriteString("| :--- | :--- | :--- | :--- | ---: | :--- |\n")
	for _, item := range page.Items {
		c := item.Value.(*Case)
		safeID := sanitize.TableCell(c.MarketID)
		b.WriteString(ufmt.Sprintf("| [%s](/r/ltzmaxwell/gnocast/oracle:case/%s) | `%s` | **%s** | **%s** | %d | %s |\n",
			safeID, sanitize.URL(c.MarketID), StatusName(c.Status),
			OutcomeName(c.ProposedOutcome), OutcomeName(c.FinalOutcome),
			c.BondAmount, sanitize.TableCell(c.Question)))
	}
	if picker := page.Picker(rawPath); picker != "" {
		b.WriteString("\n" + picker + "\n")
	}
	return b.String()
}

func renderCase(marketID string) string {
	v := cases.Get(marketID)
	if v == nil {
		return "# Case Not Found: " + sanitize.InlineCode(marketID) + "\n"
	}
	c := v.(*Case)
	var b strings.Builder
	b.WriteString(ufmt.Sprintf("# Oracle Case %s — `%s`\n\n", sanitize.InlineCode(c.MarketID), StatusName(c.Status)))
	b.WriteString(ufmt.Sprintf("- **Question:** %s\n", sanitize.InlineText(c.Question)))
	b.WriteString(ufmt.Sprintf("- **Close Time (Unix):** `%d`\n", c.CloseTime))
	b.WriteString(ufmt.Sprintf("- **Bond Required:** `%d ugnot` | **Challenge Window:** `%ds`\n\n", c.BondAmount, c.ChallengeWindow))

	b.WriteString("## Resolution Rubric\n\n")
	b.WriteString(sanitize.Block(c.Rubric) + "\n\n")

	if c.Status >= StatusProposed {
		b.WriteString("## Proposal\n\n")
		b.WriteString(ufmt.Sprintf("- **Proposer:** `%s`\n", c.Proposer))
		b.WriteString(ufmt.Sprintf("- **Proposed Outcome:** **%s**\n", OutcomeName(c.ProposedOutcome)))
		b.WriteString(ufmt.Sprintf("- **Evidence:** %s (%s)\n", sanitize.InlineText(c.EvidenceURL), sanitize.InlineCode(c.EvidenceHash)))
		b.WriteString(ufmt.Sprintf("- **Challenge Deadline (Unix):** `%d`\n\n", c.ChallengeDeadline))
	}
	if c.Challenger != "" {
		b.WriteString("## Dispute\n\n")
		b.WriteString(ufmt.Sprintf("- **Challenger:** `%s`\n", c.Challenger))
		b.WriteString(ufmt.Sprintf("- **Counter Outcome:** **%s**\n", OutcomeName(c.CounterOutcome)))
		b.WriteString(ufmt.Sprintf("- **Counter Evidence:** %s (%s)\n", sanitize.InlineText(c.CounterEvidence), sanitize.InlineCode(c.CounterHash)))
		b.WriteString(ufmt.Sprintf("- **Arbiter Tally:** YES=%d / NO=%d / INVALID=%d (quorum=%d)\n", c.YesVotes, c.NoVotes, c.InvalidVotes, arbiterQuorum))
		b.WriteString(ufmt.Sprintf("- **Liveness Timeout (Unix):** `%d`\n\n", c.DisputeDeadline))
	}
	if c.Status == StatusResolved {
		b.WriteString("## Final Resolution\n\n")
		b.WriteString(ufmt.Sprintf("- **Final Outcome:** **%s**\n", OutcomeName(c.FinalOutcome)))
		b.WriteString(ufmt.Sprintf("- **Resolved At (Unix):** `%d`\n", c.ResolvedAt))
		if c.SlashedParty != "" {
			b.WriteString(ufmt.Sprintf("- **Slashed Party:** `%s`\n", c.SlashedParty))
		}
		if c.RulingNote != "" {
			b.WriteString(ufmt.Sprintf("- **Ruling Note:** %s\n", sanitize.InlineText(c.RulingNote)))
		}
	}
	b.WriteString("\n[Back to Oracle](/r/ltzmaxwell/gnocast/oracle) · [View Market](/r/ltzmaxwell/gnocast/markets:" + sanitize.URL(c.MarketID) + ")\n")
	return b.String()
}
