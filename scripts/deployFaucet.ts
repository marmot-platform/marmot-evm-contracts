import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import hre from "hardhat";
import { SEPOLIA } from "./lib/constants.ts";

function requiredEnv(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) throw new Error(`${name} is required`);
  return value;
}

const { ethers } = await hre.network.create();
const network = await ethers.provider.getNetwork();
const chainId = Number(network.chainId);
if (chainId !== SEPOLIA.chainId) {
  throw new Error(`MarmotTestnetFaucet may only be deployed to Sepolia, got chain ${chainId}`);
}

const [deployer] = await ethers.getSigners();
const owner = await deployer.getAddress();
const operator = requiredEnv("FAUCET_OPERATOR");
if (!ethers.isAddress(operator) || operator === ethers.ZeroAddress) {
  throw new Error("FAUCET_OPERATOR must be a non-zero address");
}

const quoteToken = process.env.QUOTE_TOKEN?.trim() || "0xDCC001430ffb0abB00ddcEB624faB1aBdadC8448";
const funding = ethers.parseEther(process.env.FAUCET_FUNDING_ETH?.trim() || "0.5");
const faucet = await ethers.deployContract(
  "MarmotTestnetFaucet",
  [quoteToken, owner, operator],
  { value: funding },
);
await faucet.waitForDeployment();

const artifact = {
  network: "sepolia",
  chainId,
  faucet: await faucet.getAddress(),
  quoteToken,
  owner,
  operator,
  tokenAmount: (await faucet.TOKEN_AMOUNT()).toString(),
  ethAmount: (await faucet.ETH_AMOUNT()).toString(),
  fundedEth: ethers.formatEther(funding),
  timestamp: new Date().toISOString(),
};

await mkdir("deployments", { recursive: true });
const outFile = path.join("deployments", `sepolia-faucet-${chainId}.json`);
await writeFile(outFile, JSON.stringify(artifact, null, 2));
console.log("MarmotTestnetFaucet deployed", artifact);
console.log(`wrote ${outFile}`);
