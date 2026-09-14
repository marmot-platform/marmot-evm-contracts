import { existsSync } from "node:fs";
import hardhatToolboxMochaEthersPlugin from "@nomicfoundation/hardhat-toolbox-mocha-ethers";
import { configVariable, defineConfig } from "hardhat/config";

if (existsSync(".env")) {
  process.loadEnvFile(".env");
}

const optimizer = {
  enabled: true,
  runs: 200,
} as const;

const solcSettings = {
  evmVersion: "cancun" as const,
  optimizer,
  viaIR: true,
};

export default defineConfig({
  plugins: [hardhatToolboxMochaEthersPlugin],
  solidity: {
    profiles: {
      default: {
        version: "0.8.28",
        settings: solcSettings,
      },
      production: {
        version: "0.8.28",
        settings: solcSettings,
      },
    },
  },
  networks: {
    hardhatMainnet: {
      type: "edr-simulated",
      chainType: "l1",
    },
    bscFork: {
      type: "edr-simulated",
      chainType: "generic",
      chainId: 56,
      hardfork: "cancun",
      forking: {
        url: process.env.BSC_RPC_URL ?? "https://bsc-dataseed.binance.org",
      },
    },
    robinhoodFork: {
      type: "edr-simulated",
      chainType: "generic",
      chainId: 4663,
      hardfork: "cancun",
      forking: {
        url: process.env.ROBINHOOD_RPC_URL ?? "https://rpc.mainnet.chain.robinhood.com",
      },
    },
    bsc: {
      type: "http",
      chainType: "l1",
      chainId: 56,
      url: configVariable("BSC_RPC_URL"),
      accounts: [configVariable("PRIVATE_KEY")],
    },
    bscTestnet: {
      type: "http",
      chainType: "l1",
      url: configVariable("BSC_TESTNET_RPC_URL"),
      accounts: [configVariable("PRIVATE_KEY")],
    },
    robinhood: {
      type: "http",
      chainType: "l1",
      chainId: 4663,
      url: configVariable("ROBINHOOD_RPC_URL"),
      accounts: [configVariable("PRIVATE_KEY")],
    },
    robinhoodTestnet: {
      type: "http",
      chainType: "l1",
      url: configVariable("ROBINHOOD_TESTNET_RPC_URL"),
      accounts: [configVariable("PRIVATE_KEY")],
    },
    sepolia: {
      type: "http",
      chainType: "l1",
      chainId: 11155111,
      url: configVariable("SEPOLIA_RPC_URL", {
        default: "https://ethereum-sepolia-rpc.publicnode.com",
      }),
      accounts: [configVariable("PRIVATE_KEY")],
    },
  },
});
