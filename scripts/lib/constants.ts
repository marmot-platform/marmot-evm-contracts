export const FLAGS = (1n << 13n) | (1n << 11n);
export const FLAG_MASK = (1n << 14n) - 1n;

/** Binance-Peg BSC-USD (USDT), 18 decimals. */
export const BSC = {
  chainId: 56,
  quoteToken: "0x55d398326f99059fF775485246999027B3197955",
  poolManager: "0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF",
} as const;

/** Official Robinhood USDG, 6 decimals. No official USDT on this chain. */
export const ROBINHOOD = {
  chainId: 4663,
  quoteToken: "0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168",
  poolManager: "0x8366a39cc670b4001a1121b8f6a443a643e40951",
} as const;

/** Official Uniswap V4 on Ethereum Sepolia. Quote defaults to a minted MockUSDC. */
export const SEPOLIA = {
  chainId: 11155111,
  poolManager: "0xE03A1074c86CFeDd5C142C4F04F1a1536e203543",
  circleUsdc: "0x1c7D4B196Cb0C7B01d743Fbc6116a50249A5547E",
} as const;
