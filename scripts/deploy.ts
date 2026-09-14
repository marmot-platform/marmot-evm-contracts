import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import hre from "hardhat";
import { BSC, ROBINHOOD, SEPOLIA } from "./lib/constants.ts";
import { assertFactoryDeployment, mineHookSaltAndDeployFactory } from "./lib/deployFactory.ts";

const LOCAL_CHAIN_IDS = new Set([31337, 1337]);

function requiredEnv(name: string): string {
  const v = process.env[name]?.trim();
  if (!v) {
    throw new Error(`${name} is required`);
  }
  return v;
}

function optionalEnv(name: string): string | undefined {
  const v = process.env[name]?.trim();
  return v === undefined || v === "" ? undefined : v;
}

async function resolveTargets(ethers: any, chainId: number) {
  const quoteOverride = optionalEnv("QUOTE_TOKEN");
  const pmOverride = optionalEnv("POOL_MANAGER");

  if (LOCAL_CHAIN_IDS.has(chainId)) {
    const usdc = await ethers.deployContract("MockUSDC", ["USD Coin", "USDC", 18]);
    const poolManager = await ethers.deployContract("MockPoolManager");
    console.log("local mocks", {
      usdc: await usdc.getAddress(),
      poolManager: await poolManager.getAddress(),
    });
    return {
      name: "local",
      quoteToken: await usdc.getAddress(),
      poolManager: await poolManager.getAddress(),
      usdc,
    };
  }

  if (chainId === BSC.chainId) {
    return {
      name: "bsc",
      quoteToken: quoteOverride ?? BSC.quoteToken,
      poolManager: pmOverride ?? BSC.poolManager,
    };
  }

  if (chainId === ROBINHOOD.chainId) {
    return {
      name: "robinhood",
      quoteToken:
        quoteOverride ??
        optionalEnv("ROBINHOOD_USDG") ??
        optionalEnv("ROBINHOOD_USDC") ??
        ROBINHOOD.quoteToken,
      poolManager: pmOverride ?? ROBINHOOD.poolManager,
    };
  }

  if (chainId === SEPOLIA.chainId) {
    let quoteToken = quoteOverride;
    if (!quoteToken) {
      const [deployer] = await ethers.getSigners();
      const usdc = await ethers.deployContract("MockUSDC", ["Marmot Test USD", "mUSD", 18]);
      quoteToken = await usdc.getAddress();
      const minted = 100_000n * 10n ** 18n;
      await (await usdc.mint(await deployer.getAddress(), minted)).wait();
      console.log("sepolia MockUSDC", { quoteToken, minted: minted.toString() });
    }
    return {
      name: "sepolia",
      quoteToken,
      poolManager: pmOverride ?? SEPOLIA.poolManager,
    };
  }

  if (!quoteOverride || !pmOverride) {
    throw new Error(
      `Unsupported chain ${chainId}. Set QUOTE_TOKEN and POOL_MANAGER, or use --network bsc|robinhood.`,
    );
  }
  return { name: `chain-${chainId}`, quoteToken: quoteOverride, poolManager: pmOverride };
}

const { ethers } = await hre.network.create();
const [deployer] = await ethers.getSigners();
const network = await ethers.provider.getNetwork();
const chainId = Number(network.chainId);
const targets = await resolveTargets(ethers, chainId);

const adminAddr = await deployer.getAddress();

const quoteCode = await ethers.provider.getCode(targets.quoteToken);
const pmCode = await ethers.provider.getCode(targets.poolManager);
if (quoteCode === "0x") {
  throw new Error(`quote token has no code: ${targets.quoteToken}`);
}
if (pmCode === "0x") {
  throw new Error(`PoolManager has no code: ${targets.poolManager}`);
}

const erc20 = await ethers.getContractAt("MockUSDC", targets.quoteToken);
const decimals = Number(await erc20.decimals());
if (decimals !== 6 && decimals !== 18) {
  throw new Error(`quote decimals must be 6 or 18, got ${decimals}`);
}

const factory = await mineHookSaltAndDeployFactory(
  ethers,
  deployer,
  targets.quoteToken,
  targets.poolManager,
);

const factoryAddr = await factory.getAddress();
const checked = await assertFactoryDeployment(factory, adminAddr, targets.poolManager);

const creationFee = optionalEnv("CREATION_FEE");
if (creationFee !== undefined) {
  const tx = await factory.setFeeParams(200, BigInt(creationFee));
  await tx.wait();
  console.log("set creationFee", creationFee);
}

const artifact = {
  network: targets.name,
  chainId,
  deployer: await deployer.getAddress(),
  admin: adminAddr,
  factory: factoryAddr,
  hook: checked.hook,
  quoteToken: checked.quote,
  quoteDecimals: decimals,
  poolManager: checked.pm,
  tokenImplementation: await factory.tokenImplementation(),
  curveImplementation: await factory.curveImplementation(),
  feeBps: Number(checked.feeBps),
  creationFee: creationFee ?? "0",
  migratorRoleGranted: false,
  timestamp: new Date().toISOString(),
};

const outDir = path.join("deployments");
await mkdir(outDir, { recursive: true });
const outFile = path.join(outDir, `${targets.name}-${chainId}.json`);
await writeFile(outFile, JSON.stringify(artifact, null, 2));

console.log("MarmotFactory deployed");
console.log(artifact);
console.log(`wrote ${outFile}`);
