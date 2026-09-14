# Marmot EVM deployment

Use Hardhat scripts, not Ignition. The hook must be CREATE2-mined from the **predicted Factory address**, which Ignition cannot do in one module.

## Networks

| Network | chainId | Quote token | Uniswap V4 PoolManager |
| --- | --- | --- | --- |
| BSC | 56 | Binance-Peg USDT `0x55d398326f99059fF775485246999027B3197955` (18 dp) | `0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF` |
| Robinhood | 4663 | USDG `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168` (6 dp) | `0x8366a39cc670b4001a1121b8f6a443a643e40951` |
| Sepolia | 11155111 | deploys mintable `MockUSDC` unless `QUOTE_TOKEN` is set | `0xE03A1074c86CFeDd5C142C4F04F1a1536e203543` |
| local simulated | 31337 | deploys `MockUSDC` + `MockPoolManager` | mock |

Constructor admin is the deploying EOA. `MIGRATOR_ROLE` is **not** granted.

## Env

See `.env.example`. Hardhat config variables: `BSC_RPC_URL`, `ROBINHOOD_RPC_URL`, `SEPOLIA_RPC_URL`, `PRIVATE_KEY`.

Optional:

- `QUOTE_TOKEN` — override quote ERC-20 (both chains)
- `POOL_MANAGER` — override V4 PoolManager
- `CREATION_FEE` — quote-token raw; if set, calls `setFeeParams(200, fee)` after deploy
- `ROBINHOOD_USDG` — optional Robinhood quote override (defaults to USDG)
- `ROBINHOOD_USDC` — legacy alias for the Robinhood quote override

## Commands

```bash
# local (mocks)
npx hardhat run scripts/deploy.ts

# BSC
npx hardhat run scripts/deploy.ts --network bsc

# Robinhood (default USDG)
npx hardhat run scripts/deploy.ts --network robinhood

# Sepolia (official Uniswap V4 + minted MockUSDC)
npx hardhat run scripts/deploy.ts --network sepolia
```

Writes `deployments/<name>-<chainId>.json`.

Create a token (after `FACTORY` is deployed):

```bash
FACTORY=0x... TOKEN_NAME=Foo TOKEN_SYMBOL=FOO TOKEN_URI=https://... FIRST_BUY_QUOTE=0 \
  npx hardhat run scripts/createToken.ts --network bsc
```

`FIRST_BUY_QUOTE` is quote-token raw inclusive of the 2% fee (USDT on BSC, USDG on Robinhood). To graduate from an empty pool send `9065760000000000000000` (18 dp) or `9065760000` (6 dp). Sending exactly 8888 quote units does **not** graduate.
