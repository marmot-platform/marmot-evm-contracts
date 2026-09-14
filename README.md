# Marmot EVM Contracts

Solidity contracts for Marmot, a USD-stablecoin bonding-curve token launchpad with permissionless token creation and Uniswap V4 graduation.

## Protocol overview

- Tokens trade against an ERC-20 quote asset: BSC USDT or Robinhood USDG.
- Inner-market trades charge a fixed 2% fee.
- A curve graduates after its net quote reserve reaches 8,888 quote units.
- Graduation seeds a full-range Uniswap V4 position controlled by the curve.
- Token transfers remain locked until migration is complete.

## Repository layout

```text
contracts/          Solidity contracts, interfaces, libraries, mocks and Solidity tests
scripts/            Hardhat deployment and interaction scripts
test/               Mocha/ethers integration and fork tests
docs/               Protocol design and deployment notes
hardhat.config.ts   Hardhat 3 network and compiler configuration
```

## Development

Requirements: Node.js 22 or newer and npm.

```bash
npm install
npx hardhat compile
npx hardhat test
```

Copy `.env.example` to `.env` before using live networks. Never commit private keys.

```bash
npx hardhat run scripts/deploy.ts --network sepolia
npx hardhat run scripts/deploy.ts --network bsc
npx hardhat run scripts/deploy.ts --network robinhood
```

See [deployment documentation](docs/deployment.md) and the [protocol design](docs/MARMOT_EVM_MIGRATION.md) for details.

## Sepolia deployment

| Contract | Address |
| --- | --- |
| Factory | [`0x56d6E4AEdfb6cB7569769F4A9A1d5D8A2f6af73C`](https://sourcify.dev/server/repo-ui/11155111/0x56d6E4AEdfb6cB7569769F4A9A1d5D8A2f6af73C) |
| Marmot Hook | [`0x72c965FB5c9F9DE1eD78A826fE772aC92807E800`](https://sourcify.dev/server/repo-ui/11155111/0x72c965FB5c9F9DE1eD78A826fE772aC92807E800) |
| Test quote token (mUSD) | [`0xDCC001430ffb0abB00ddcEB624faB1aBdadC8448`](https://sourcify.dev/server/repo-ui/11155111/0xDCC001430ffb0abB00ddcEB624faB1aBdadC8448) |
| Testnet faucet | [`0x02bc5146272869120db068387afC62d79C088a8F`](https://sourcify.dev/server/repo-ui/11155111/0x02bc5146272869120db068387afC62d79C088a8F) |

These contracts are source-verified on Sourcify. Testnet assets have no monetary value.

## Security

This code is under active development and has not completed an external audit. Do not use it in production without an independent security review.

## License

[MIT](LICENSE)
