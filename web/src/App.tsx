import { useCallback, useEffect, useState } from 'react';
import {
  CheckCircle2,
  Compass,
  ExternalLink,
  Plus,
  Radio,
  Trophy,
  Wallet,
  Briefcase,
  X,
} from 'lucide-react';
import type { HealthResponse, MarketView, PortfolioResponse, WalletSession } from './lib/types';
import { api } from './lib/api';
import { connectAdena, isAdenaInstalled } from './lib/adena';
import { DEMO_USER_ADDR, gnoscanTxUrl, shortAddr } from './lib/format';
import { ExplorePage } from './pages/ExplorePage';
import { MarketDetailPage } from './pages/MarketDetailPage';
import { PortfolioPage } from './pages/PortfolioPage';
import { LeaderboardPage } from './pages/LeaderboardPage';
import { CreateMarketPage } from './pages/CreateMarketPage';

type Route =
  | { page: 'explore' }
  | { page: 'market'; id: string }
  | { page: 'portfolio' }
  | { page: 'leaderboard' }
  | { page: 'create' };

interface Toast {
  id: number;
  message: string;
  txHash?: string;
}

export function App() {
  const [route, setRoute] = useState<Route>({ page: 'explore' });
  const [health, setHealth] = useState<HealthResponse | null>(null);
  const [markets, setMarkets] = useState<MarketView[]>([]);
  const [portfolio, setPortfolio] = useState<PortfolioResponse | null>(null);
  const [wallet, setWallet] = useState<WalletSession | null>({
    address: DEMO_USER_ADDR,
    kind: 'demo',
    chainId: 'gnoland-1',
  });
  const [walletModalOpen, setWalletModalOpen] = useState(false);
  const [sseLive, setSseLive] = useState(false);
  const [refreshTick, setRefreshTick] = useState(0);
  const [toasts, setToasts] = useState<Toast[]>([]);

  // Explore filters
  const [category, setCategory] = useState('All');
  const [statusFilter, setStatusFilter] = useState('ALL');
  const [sortBy, setSortBy] = useState('volume');
  const [search, setSearch] = useState('');

  const notify = useCallback((message: string, txHash?: string) => {
    const id = Date.now() + Math.random();
    setToasts((prev) => [...prev.slice(-2), { id, message, txHash }]);
    setTimeout(() => {
      setToasts((prev) => prev.filter((t) => t.id !== id));
    }, 5500);
  }, []);

  const loadGlobal = useCallback(async () => {
    try {
      const [h, m] = await Promise.all([
        api.health(),
        api.listMarkets({ category, status: statusFilter, q: search, sort: sortBy }),
      ]);
      setHealth(h);
      setMarkets(m.markets || []);
    } catch {
      // backend may still be starting
    }
  }, [category, statusFilter, search, sortBy]);

  const loadPortfolio = useCallback(async () => {
    if (!wallet) {
      setPortfolio(null);
      return;
    }
    try {
      const pf = await api.portfolio(wallet.address);
      setPortfolio(pf);
    } catch {
      // ignore
    }
  }, [wallet]);

  useEffect(() => {
    loadGlobal();
  }, [loadGlobal, refreshTick]);

  useEffect(() => {
    loadPortfolio();
  }, [loadPortfolio, refreshTick]);

  // Live SSE real-time feed
  useEffect(() => {
    try {
      const unsub = api.subscribeStream(() => {
        setSseLive(true);
        setRefreshTick((t) => t + 1);
      });
      setSseLive(true);
      return unsub;
    } catch {
      setSseLive(false);
    }
  }, []);

  const handleConnectAdena = async () => {
    try {
      const acct = await connectAdena();
      setWallet({ address: acct.address, kind: 'adena', chainId: acct.chainId });
      setWalletModalOpen(false);
      notify(`Connected Adena (${shortAddr(acct.address)}) on ${acct.chainId}`);
    } catch (err: any) {
      notify(err.message || 'Adena connection failed');
    }
  };

  const handleConnectDemo = () => {
    setWallet({ address: DEMO_USER_ADDR, kind: 'demo', chainId: 'gnoland-1' });
    setWalletModalOpen(false);
    notify(`Demo wallet active (${shortAddr(DEMO_USER_ADDR)})`);
  };

  return (
    <div className="min-h-screen flex flex-col bg-[#080B12] text-slate-100">
      {/* Top Navbar */}
      <header className="sticky top-0 z-40 border-b border-slate-800/80 bg-[#080B12]/90 backdrop-blur-md">
        <div className="max-w-7xl mx-auto px-4 sm:px-6 h-16 flex items-center justify-between gap-4">
          <div className="flex items-center gap-6">
            <button
              onClick={() => setRoute({ page: 'explore' })}
              className="flex items-center gap-2.5 cursor-pointer group"
            >
              <div className="w-8 h-8 rounded-xl bg-gradient-to-br from-emerald-400 to-teal-600 flex items-center justify-center font-black text-slate-950 text-sm shadow-lg shadow-emerald-500/20">
                GC
              </div>
              <div className="text-left leading-none">
                <div className="font-extrabold tracking-tight text-white text-base">GnoCast</div>
                <div className="text-[10px] font-mono text-emerald-400/90">gno.land · FPMM</div>
              </div>
            </button>

            <nav className="hidden md:flex items-center gap-1">
              {[
                { id: 'explore', label: 'Markets', icon: Compass },
                { id: 'portfolio', label: 'Portfolio', icon: Briefcase },
                { id: 'leaderboard', label: 'Leaderboard', icon: Trophy },
              ].map((item) => {
                const Icon = item.icon;
                const active = route.page === item.id;
                return (
                  <button
                    key={item.id}
                    onClick={() => setRoute({ page: item.id as any })}
                    className={`px-3.5 py-2 rounded-xl text-xs font-semibold flex items-center gap-1.5 transition cursor-pointer ${
                      active
                        ? 'bg-slate-800/90 text-white'
                        : 'text-slate-400 hover:text-white hover:bg-slate-900'
                    }`}
                  >
                    <Icon className="w-3.5 h-3.5" />
                    {item.label}
                    {item.id === 'portfolio' && (portfolio?.total_claimable || 0) > 0 && (
                      <span className="ml-0.5 w-2 h-2 rounded-full bg-emerald-400" />
                    )}
                  </button>
                );
              })}
            </nav>
          </div>

          <div className="flex items-center gap-2.5">
            {/* Live chain / SSE indicator */}
            <div className="hidden sm:flex items-center gap-1.5 rounded-xl bg-slate-900/90 border border-slate-800 px-2.5 py-1.5 text-[11px] font-mono text-slate-400">
              <Radio className={`w-3 h-3 ${sseLive ? 'text-emerald-400 animate-pulse' : 'text-slate-600'}`} />
              <span>{health?.chain_id || 'gnoland-1'}</span>
              {health?.mode === 'demo' && <span className="text-amber-400">· DEMO</span>}
            </div>

            <button
              onClick={() => setRoute({ page: 'create' })}
              className="px-3 py-2 rounded-xl bg-slate-900 hover:bg-slate-800 border border-slate-700 text-xs font-semibold text-white flex items-center gap-1.5 cursor-pointer transition"
            >
              <Plus className="w-3.5 h-3.5 text-emerald-400" />
              <span className="hidden sm:inline">Create</span>
            </button>

            <button
              onClick={() => setWalletModalOpen(true)}
              className="px-3.5 py-2 rounded-xl bg-emerald-500 hover:bg-emerald-400 text-slate-950 font-bold text-xs flex items-center gap-1.5 cursor-pointer transition shadow-lg shadow-emerald-500/15"
            >
              <Wallet className="w-3.5 h-3.5" />
              {wallet ? shortAddr(wallet.address) : 'Connect'}
            </button>
          </div>
        </div>
      </header>

      {/* Mobile bottom nav */}
      <div className="md:hidden fixed bottom-0 inset-x-0 z-40 border-t border-slate-800 bg-[#080B12]/95 backdrop-blur-md grid grid-cols-4 py-2 text-[11px]">
        {[
          { id: 'explore', label: 'Markets', icon: Compass },
          { id: 'portfolio', label: 'Portfolio', icon: Briefcase },
          { id: 'leaderboard', label: 'Ranks', icon: Trophy },
          { id: 'create', label: 'Create', icon: Plus },
        ].map((item) => {
          const Icon = item.icon;
          const active = route.page === item.id;
          return (
            <button
              key={item.id}
              onClick={() => setRoute({ page: item.id as any })}
              className={`flex flex-col items-center gap-0.5 ${active ? 'text-emerald-400 font-bold' : 'text-slate-400'}`}
            >
              <Icon className="w-4 h-4" />
              {item.label}
            </button>
          );
        })}
      </div>

      {/* Main Content */}
      <main className="flex-1 max-w-7xl w-full mx-auto px-4 sm:px-6 py-6 pb-24 md:pb-12">
        {route.page === 'explore' && (
          <ExplorePage
            markets={markets}
            health={health}
            category={category}
            statusFilter={statusFilter}
            sortBy={sortBy}
            search={search}
            onCategory={setCategory}
            onStatusFilter={setStatusFilter}
            onSortBy={setSortBy}
            onSearch={setSearch}
            onSelectMarket={(id) => setRoute({ page: 'market', id })}
          />
        )}

        {route.page === 'market' && (
          <MarketDetailPage
            marketId={route.id}
            wallet={wallet}
            portfolio={portfolio}
            refreshTick={refreshTick}
            onBack={() => setRoute({ page: 'explore' })}
            onConnectWallet={() => setWalletModalOpen(true)}
            onNotify={(msg, tx) => {
              notify(msg, tx);
              setRefreshTick((t) => t + 1);
            }}
          />
        )}

        {route.page === 'portfolio' && (
          <PortfolioPage
            wallet={wallet}
            portfolio={portfolio}
            onConnectWallet={() => setWalletModalOpen(true)}
            onSelectMarket={(id) => setRoute({ page: 'market', id })}
            onNotify={(msg, tx) => {
              notify(msg, tx);
              setRefreshTick((t) => t + 1);
            }}
          />
        )}

        {route.page === 'leaderboard' && <LeaderboardPage />}

        {route.page === 'create' && (
          <CreateMarketPage
            wallet={wallet}
            onConnectWallet={() => setWalletModalOpen(true)}
            onCreated={(id, tx) => {
              notify('Market created and registered in Optimistic Oracle!', tx);
              setRefreshTick((t) => t + 1);
              if (id) {
                setRoute({ page: 'market', id });
              } else {
                setRoute({ page: 'explore' });
              }
            }}
          />
        )}
      </main>

      {/* Footer */}
      <footer className="border-t border-slate-800/70 py-5 text-xs text-slate-500">
        <div className="max-w-7xl mx-auto px-4 sm:px-6 flex flex-wrap items-center justify-between gap-2">
          <span>
            GnoCast · Built on{' '}
            <a
              href="https://gno.land"
              target="_blank"
              rel="noopener noreferrer"
              className="text-slate-300 underline hover:text-white"
            >
              gno.land
            </a>{' '}
            (<code>r/ltzmaxwell/gnocast</code>)
          </span>
          <span className="font-mono">128-bit Complete-Set FPMM · Optimistic Bond Oracle · 1:1 GNOT Backed</span>
        </div>
      </footer>

      {/* Wallet Modal */}
      {walletModalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 backdrop-blur-sm p-4">
          <div className="w-full max-w-md rounded-2xl border border-slate-800 bg-[#0D121D] p-6 space-y-4 shadow-2xl">
            <div className="flex items-center justify-between">
              <h3 className="text-lg font-bold text-white">Connect Wallet</h3>
              <button onClick={() => setWalletModalOpen(false)} className="text-slate-400 hover:text-white cursor-pointer">
                <X className="w-5 h-5" />
              </button>
            </div>

            <button
              onClick={handleConnectAdena}
              className="w-full rounded-xl border border-emerald-500/40 bg-emerald-500/10 hover:bg-emerald-500/20 p-4 text-left transition cursor-pointer"
            >
              <div className="flex items-center justify-between">
                <span className="font-bold text-white">Adena Wallet (gnoland-1)</span>
                <span className="text-[10px] font-mono px-2 py-0.5 rounded bg-emerald-500/20 text-emerald-300">
                  {isAdenaInstalled() ? 'DETECTED' : 'EXTENSION'}
                </span>
              </div>
              <p className="text-xs text-slate-400 mt-1">
                Sign real on-chain `/vm.m_call` transactions directly on gno.land mainnet or Onyx testnet.
              </p>
            </button>

            <button
              onClick={handleConnectDemo}
              className="w-full rounded-xl border border-slate-800 bg-slate-900 hover:border-slate-700 p-4 text-left transition cursor-pointer"
            >
              <div className="flex items-center justify-between">
                <span className="font-bold text-white">Interactive Demo Wallet</span>
                <span className="text-[10px] font-mono px-2 py-0.5 rounded bg-amber-500/20 text-amber-300">
                  INSTANT
                </span>
              </div>
              <p className="text-xs text-slate-400 mt-1">
                Try live Buy, Sell Early, Create Market, Dispute & Redeem immediately using exact 128-bit FPMM math.
              </p>
            </button>

            {wallet && (
              <button
                onClick={() => {
                  setWallet(null);
                  setWalletModalOpen(false);
                }}
                className="w-full py-2 text-xs text-rose-400 hover:text-rose-300 font-semibold cursor-pointer"
              >
                Disconnect Current Session
              </button>
            )}
          </div>
        </div>
      )}

      {/* Toast Notifications */}
      <div className="fixed bottom-16 md:bottom-5 right-4 z-50 space-y-2 max-w-sm">
        {toasts.map((t) => (
          <div
            key={t.id}
            className="rounded-xl border border-emerald-500/40 bg-[#0D121D] px-4 py-3 shadow-2xl flex items-start gap-2.5 text-xs"
          >
            <CheckCircle2 className="w-4 h-4 text-emerald-400 shrink-0 mt-0.5" />
            <div className="space-y-1">
              <div className="font-semibold text-white">{t.message}</div>
              {t.txHash && !t.txHash.startsWith('0xDEMO') && (
                <a
                  href={gnoscanTxUrl(t.txHash)}
                  target="_blank"
                  rel="noreferrer"
                  className="inline-flex items-center gap-1 text-emerald-400 hover:underline font-mono"
                >
                  View on GnoScan <ExternalLink className="w-3 h-3" />
                </a>
              )}
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}
export default App;
