package main

import (
	"context"
	"flag"
	"log"
	"os/signal"
	"syscall"
	"time"

	"github.com/ltzmaxwell/gnocast/judge-bot/internal/bot"
	"github.com/ltzmaxwell/gnocast/judge-bot/internal/evidence"
)

func main() {
	indexerURL := flag.String("indexer-url", "http://127.0.0.1:8787", "GnoCast indexer base URL")
	publicReceiptURL := flag.String("public-receipt-url", "", "Public base URL for /api/receipts/{id} stored on-chain (defaults to indexer-url)")
	workerURL := flag.String("worker-url", "http://127.0.0.1:8899", "aion-judge-worker HTTP base URL")
	sourcesPath := flag.String("sources", "./sources.example.json", "JSON map of market_id -> deterministic evidence source")
	receiptToken := flag.String("receipt-token", "", "Bearer token for POST /api/receipts/{id}")
	oraclePkg := flag.String("oracle-pkg", "gno.land/r/ltzmaxwell/gnocast/oracle", "GnoCast oracle realm package path")
	submitMode := flag.String("submit-mode", "dry-run", "Submission mode: dry-run | demo | gnokey")
	proposerAddr := flag.String("proposer-addr", "", "Proposer g1... address (used in demo mode)")
	keyName := flag.String("key-name", "", "gnokey key name (used in gnokey mode)")
	chainID := flag.String("chain-id", "gnoland-1", "Gno chain ID (used in gnokey mode)")
	remoteRPC := flag.String("remote", "https://rpc.gno.land:443", "Gno RPC endpoint (used in gnokey mode)")
	minConf := flag.Int64("min-confidence-bps", 8000, "Minimum AI confidence in bps (0..10000) required to stake bond")
	maxBond := flag.Int64("max-bond-ugnot", 100_000_000, "Maximum single-market bond (ugnot) bot is permitted to stake")
	maxDaily := flag.Int("max-daily", 10, "Maximum automatic proposals per UTC day")
	allowInvalid := flag.Bool("allow-invalid", false, "Allow automatic INVALID proposals")
	once := flag.Bool("once", false, "Run one evaluation pass and exit")
	pollEvery := flag.Duration("poll-interval", 30*time.Second, "Polling interval when running continuously")
	flag.Parse()

	sources, err := evidence.LoadSourcesFile(*sourcesPath)
	if err != nil {
		log.Fatalf("load sources %q: %v", *sourcesPath, err)
	}

	b := bot.New(bot.Config{
		IndexerURL:        *indexerURL,
		PublicReceiptURL:  *publicReceiptURL,
		WorkerURL:         *workerURL,
		ReceiptToken:      *receiptToken,
		OraclePkg:         *oraclePkg,
		SubmitMode:        *submitMode,
		ProposerAddr:      *proposerAddr,
		KeyName:           *keyName,
		ChainID:           *chainID,
		RemoteRPC:         *remoteRPC,
		MinConfidenceBps:  *minConf,
		MaxBondUgnot:      *maxBond,
		MaxDailyProposals: *maxDaily,
		AllowInvalid:      *allowInvalid,
		Sources:           sources,
	})

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	runOnce := func() {
		decisions, err := b.Tick(ctx)
		if err != nil {
			log.Printf("[judge-bot] tick error: %v", err)
			return
		}
		for _, d := range decisions {
			log.Printf("[judge-bot] market=%s action=%s verdict=%s conf=%dbps trace=%s reason=%s",
				d.MarketID, d.Action, d.Verdict, d.Confidence, d.TraceRoot, d.Reason)
		}
	}

	runOnce()
	if *once {
		return
	}

	ticker := time.NewTicker(*pollEvery)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			runOnce()
		}
	}
}
