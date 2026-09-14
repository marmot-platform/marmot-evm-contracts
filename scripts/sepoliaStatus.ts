import { existsSync } from "node:fs";
import { JsonRpcProvider, Wallet, formatEther } from "ethers";
import { SEPOLIA } from "./lib/constants.ts";

if (existsSync(".env")) {
  process.loadEnvFile(".env");
}

const rpc = process.env.SEPOLIA_RPC_URL?.trim() || "https://ethereum-sepolia-rpc.publicnode.com";
const key = process.env.PRIVATE_KEY?.trim();
if (!key) {
  throw new Error("PRIVATE_KEY missing in .env");
}

const provider = new JsonRpcProvider(rpc, SEPOLIA.chainId);
const wallet = new Wallet(key, provider);
const [network, balance, pmCode] = await Promise.all([
  provider.getNetwork(),
  provider.getBalance(wallet.address),
  provider.getCode(SEPOLIA.poolManager),
]);

console.log({
  network: network.name,
  chainId: Number(network.chainId),
  address: wallet.address,
  eth: formatEther(balance),
  v4PoolManager: SEPOLIA.poolManager,
  v4PoolManagerHasCode: pmCode !== "0x" && pmCode.length > 2,
});

if (balance === 0n) {
  console.log("waiting for Sepolia ETH. send to", wallet.address);
  process.exit(2);
}
