import { MARKETS_PKG, ORACLE_PKG } from './format';

interface AdenaResponse<T = any> {
  code: number;
  status: string;
  type: string;
  message: string;
  data: T;
}

interface AdenaAccount {
  address: string;
  coins: string;
  chainId: string;
  status: string;
}

interface AdenaProvider {
  AddEstablish: (name: string) => Promise<AdenaResponse>;
  GetAccount: () => Promise<AdenaResponse<AdenaAccount>>;
  DoContract: (params: {
    messages: Array<{
      type: '/vm.m_call';
      value: {
        caller: string;
        send: string;
        pkg_path: string;
        func: string;
        args: string[];
      };
    }>;
    gasFee: number;
    gasWanted: number;
    memo?: string;
  }) => Promise<AdenaResponse<{ hash?: string }>>;
}

declare global {
  interface Window {
    adena?: AdenaProvider;
  }
}

export function isAdenaInstalled(): boolean {
  return typeof window !== 'undefined' && typeof window.adena !== 'undefined';
}

export async function connectAdena(): Promise<{ address: string; chainId: string }> {
  if (!window.adena) {
    throw new Error('Adena wallet extension not detected. Install Adena or switch to Demo Mode.');
  }
  const est = await window.adena.AddEstablish('GnoCast');
  if (est.code !== 0 && est.code !== 4001) {
    throw new Error(est.message || 'Failed to establish Adena connection');
  }
  const acct = await window.adena.GetAccount();
  if (acct.code !== 0 || !acct.data?.address) {
    throw new Error(acct.message || 'Failed to fetch Adena account');
  }
  return {
    address: acct.data.address,
    chainId: acct.data.chainId || 'gnoland-1',
  };
}

async function execCall(
  caller: string,
  pkgPath: string,
  func: string,
  args: string[],
  sendUgnot = 0,
  gasWanted = 5_000_000,
): Promise<string> {
  if (!window.adena) {
    throw new Error('Adena wallet is not connected');
  }
  const res = await window.adena.DoContract({
    messages: [
      {
        type: '/vm.m_call',
        value: {
          caller,
          send: sendUgnot > 0 ? `${sendUgnot}ugnot` : '',
          pkg_path: pkgPath,
          func,
          args,
        },
      },
    ],
    gasFee: 1_000_000, // 1 GNOT max fee cap (actual fee billed by chain)
    gasWanted,
    memo: `GnoCast:${func}`,
  });
  if (res.code !== 0) {
    throw new Error(res.message || `Transaction rejected (code ${res.code})`);
  }
  return res.data?.hash || 'broadcasted';
}

export const adenaTx = {
  buy: (caller: string, marketId: string, side: 'YES' | 'NO', grossUgnot: number, minSharesOut: number) =>
    execCall(caller, MARKETS_PKG, 'Buy', [marketId, side, String(minSharesOut)], grossUgnot),

  sell: (caller: string, marketId: string, side: 'YES' | 'NO', sharesIn: number, minCollateralOut: number) =>
    execCall(caller, MARKETS_PKG, 'Sell', [marketId, side, String(sharesIn), String(minCollateralOut)]),

  addLiquidity: (caller: string, marketId: string, collateralUgnot: number, minLPMinted: number) =>
    execCall(caller, MARKETS_PKG, 'AddLiquidity', [marketId, String(minLPMinted)], collateralUgnot),

  removeLiquidity: (caller: string, marketId: string, lpShares: number) =>
    execCall(caller, MARKETS_PKG, 'RemoveLiquidity', [marketId, String(lpShares)]),

  claimFees: (caller: string, marketId: string) =>
    execCall(caller, MARKETS_PKG, 'ClaimFees', [marketId]),

  redeem: (caller: string, marketId: string) =>
    execCall(caller, MARKETS_PKG, 'Redeem', [marketId]),

  createMarket: (
    caller: string,
    params: {
      question: string;
      rubric: string;
      category: string;
      closeTime: number;
      initYesBps: number;
      feeBps: number;
      bondAmount: number;
      challengeWindow: number;
      seedUgnot: number;
    },
  ) =>
    execCall(
      caller,
      MARKETS_PKG,
      'CreateMarket',
      [
        params.question,
        params.rubric,
        params.category,
        String(params.closeTime),
        String(params.initYesBps),
        String(params.feeBps),
        String(params.bondAmount),
        String(params.challengeWindow),
      ],
      params.seedUgnot,
      8_000_000,
    ),

  proposeOutcome: (
    caller: string,
    marketId: string,
    outcome: 'YES' | 'NO' | 'INVALID',
    evidenceUrl: string,
    evidenceHash: string,
    bondUgnot: number,
  ) =>
    execCall(
      caller,
      ORACLE_PKG,
      'ProposeOutcome',
      [marketId, outcome, evidenceUrl, evidenceHash],
      bondUgnot,
    ),

  disputeOutcome: (
    caller: string,
    marketId: string,
    counterOutcome: 'YES' | 'NO' | 'INVALID',
    counterEvidence: string,
    counterHash: string,
    bondUgnot: number,
  ) =>
    execCall(
      caller,
      ORACLE_PKG,
      'DisputeOutcome',
      [marketId, counterOutcome, counterEvidence, counterHash],
      bondUgnot,
    ),

  finalizeOracle: (caller: string, marketId: string) =>
    execCall(caller, ORACLE_PKG, 'Finalize', [marketId]),
};
