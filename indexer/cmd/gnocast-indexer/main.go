package main

import (
	"context"
	"flag"
	"log"
	"net/http"
	"os/signal"
	"syscall"
	"time"

	"github.com/ltzmaxwell/gnocast/indexer/internal/api"
	"github.com/ltzmaxwell/gnocast/indexer/internal/rpc"
	"github.com/ltzmaxwell/gnocast/indexer/internal/store"
)

func main() {
	addr := flag.String("addr", ":8787", "HTTP listen address")
	rpcURL := flag.String("rpc", "", "Tendermint2 / gnoland-1 RPC URL (e.g. https://rpc.gno.land)")
	chainID := flag.String("chain-id", "gnoland-1", "Gno chain ID")
	dataDir := flag.String("data", "./data", "Directory for persistent WAL")
	marketsPkg := flag.String("markets-pkg", "gno.land/r/ltzmaxwell/gnocast/markets", "Markets realm package path")
	oraclePkg := flag.String("oracle-pkg", "gno.land/r/ltzmaxwell/gnocast/oracle", "Oracle realm package path")
	startHeight := flag.Int64("start-height", 1, "Initial block height to index")
	demo := flag.Bool("demo", false, "Run in interactive demo mode with seeded gnoland-1 markets")
	staticDir := flag.String("static", "", "Optional directory of built web/dist assets to serve")
	receiptToken := flag.String("receipt-token", "", "Optional Bearer token required for POST /api/receipts/{id}")
	flag.Parse()

	mode := "rpc"
	if *demo || *rpcURL == "" {
		mode = "demo"
		*demo = true
	}

	st, err := store.New(*dataDir, mode, *chainID, *marketsPkg, *oraclePkg)
	if err != nil {
		log.Fatalf("init store: %v", err)
	}
	if *demo {
		if err := st.SeedDemo(); err != nil {
			log.Fatalf("seed demo: %v", err)
		}
		log.Printf("[gnocast-indexer] demo mode active (%d markets seeded)", st.Health().MarketCount)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	if *rpcURL != "" {
		poller := rpc.NewPoller(*rpcURL, *marketsPkg, *oraclePkg, st)
		go poller.Run(ctx, *startHeight)
		log.Printf("[gnocast-indexer] polling RPC %s from height %d", *rpcURL, *startHeight)
	}

	srv := &http.Server{
		Addr:              *addr,
		Handler:           api.NewServerWithOptions(st, *demo, *staticDir, *receiptToken),
		ReadHeaderTimeout: 10 * time.Second,
	}

	go func() {
		<-ctx.Done()
		shutCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutCtx)
	}()

	displayAddr := *addr
	if displayAddr != "" && displayAddr[0] == ':' {
		displayAddr = "127.0.0.1" + displayAddr
	}
	log.Printf("[gnocast-indexer] listening on http://%s (mode=%s)", displayAddr, mode)
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatalf("listen: %v", err)
	}
}
