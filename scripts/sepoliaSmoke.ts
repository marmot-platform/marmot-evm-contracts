import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import hre from "hardhat";
import { SEPOLIA } from "./lib/constants.ts";
import { assertFactoryDeployment, mineHookSaltAndDeployFactory } from "./lib/deployFactory.ts";

const GRAD_IN = 9065760000000000000000n;
const SMALL_BUY = 10n ** 18n;
const STATE_VIEW = "0xe1dd9c3fa50edb962e442f60dfbc432e24537e4c";
const STATE_VIEW_ABI = ["function getLiquidity(bytes32 poolId) external view returns (uint128 liquidity)"];

const { ethers } = await hre.network.create();
const [deployer] = await ethers.getSigners();
const network = await ethers.provider.getNetwork();
const chainId = Number(network.chainId);
if (chainId !== SEPOLIA.chainId) {
  throw new Error(`expected Sepolia ${SEPOLIA.chainId}, got ${chainId}`);
}

const admin = await deployer.getAddress();
const eth = await ethers.provider.getBalance(admin);
console.log("deployer", { admin, eth: ethers.formatEther(eth) });
if (eth < ethers.parseEther("0.05")) {
  throw new Error(`need >= 0.05 Sepolia ETH, have ${ethers.formatEther(eth)}`);
}

const pmCode = await ethers.provider.getCode(SEPOLIA.poolManager);
if (pmCode === "0x") {
  throw new Error(`PoolManager has no code: ${SEPOLIA.poolManager}`);
}

async function fees() {
  const f = await ethers.provider.getFeeData();
  const prio = f.maxPriorityFeePerGas && f.maxPriorityFeePerGas > 10n ** 8n ? f.maxPriorityFeePerGas : 2n * 10n ** 8n;
  const max = f.maxFeePerGas && f.maxFeePerGas > 3n * 10n ** 9n ? (f.maxFeePerGas * 2n) : 8n * 10n ** 9n;
  return {
    maxPriorityFeePerGas: prio,
    maxFeePerGas: max > prio * 2n ? max : prio * 2n,
  };
}

async function waitTx(tx: { hash: string; wait: () => Promise<any> }, label: string) {
  console.log(`sent ${label}`, tx.hash);
  const rec = await tx.wait();
  if (!rec || rec.status !== 1) {
    throw new Error(`${label} failed: ${tx.hash}`);
  }
  return rec;
}

const minted = 100_000n * 10n ** 18n;
const existingQuote = "0xDCC001430ffb0abB00ddcEB624faB1aBdadC8448";
let usdc: any;
if ((await ethers.provider.getCode(existingQuote)) !== "0x") {
  usdc = await ethers.getContractAt("MockUSDC", existingQuote);
  console.log("reusing MockUSDC", existingQuote);
} else {
  usdc = await ethers.deployContract("MockUSDC", ["Marmot Test USD", "mUSD", 18], await fees());
  await usdc.waitForDeployment();
  const dtx = usdc.deploymentTransaction();
  if (dtx) await waitTx(dtx, "MockUSDC deploy");
}
const quoteToken = await usdc.getAddress();
if ((await usdc.balanceOf(admin)) < minted) {
  await waitTx(await usdc.mint(admin, minted, await fees()), "mint quote");
}
console.log("quote", { quoteToken, balance: (await usdc.balanceOf(admin)).toString() });

const factory = await mineHookSaltAndDeployFactory(
  ethers,
  deployer,
  quoteToken,
  SEPOLIA.poolManager,
  await fees(),
);
const factoryAddr = await factory.getAddress();
const checked = await assertFactoryDeployment(factory, admin, SEPOLIA.poolManager);
console.log("factory", { factory: factoryAddr, hook: checked.hook });

const salt = ethers.id(`sepolia-smoke-${Date.now()}`);
const [tokenAddr, curveAddr] = await factory.predictAddresses(admin, salt);
await waitTx(await usdc.approve(curveAddr, ethers.MaxUint256, await fees()), "approve curve");

const createReceipt = await waitTx(
  await factory.createToken(
    {
      name: "Marmot Sepolia",
      symbol: "MSEPOL",
      uri: "https://marmot.test/sepolia",
      salt,
      minTokensOut: 0n,
      firstBuyQuoteIn: 0n,
    },
    await fees(),
  ),
  "createToken",
);
console.log("created", { tx: createReceipt?.hash, token: tokenAddr, curve: curveAddr });

const curve = await ethers.getContractAt("MarmotBondingCurve", curveAddr);
const token = await ethers.getContractAt("MarmotToken", tokenAddr);

const q1 = await curve.quoteBuy(SMALL_BUY);
console.log("quoteBuy 1 mUSD", {
  curveIn: q1.curveIn.toString(),
  fee: q1.fee.toString(),
  tokensOut: q1.tokensOut_.toString(),
  graduates: q1.graduates,
});
if (q1.graduates) throw new Error("1 mUSD must not graduate");

const buy1 = await waitTx(await curve.buy(admin, SMALL_BUY, 0n, await fees()), "buy 1 mUSD");
const tokensAfterBuy = await token.balanceOf(admin);
console.log("buy 1 mUSD", {
  tx: buy1?.hash,
  tokens: tokensAfterBuy.toString(),
  reserveQuote: (await curve.reserveQuote()).toString(),
  status: Number(await curve.status()),
});
if (Number(await curve.status()) !== 0) throw new Error("still Active after small buy");
if (tokensAfterBuy === 0n) throw new Error("small buy minted 0 tokens");

const sellAmt = tokensAfterBuy / 2n;
await waitTx(await token.approve(curveAddr, sellAmt, await fees()), "approve token");
const sellTx = await waitTx(await curve.sell(sellAmt, 0n, admin, await fees()), "sell half");
console.log("sell half", {
  tx: sellTx?.hash,
  tokensLeft: (await token.balanceOf(admin)).toString(),
  reserveQuote: (await curve.reserveQuote()).toString(),
  usdc: (await usdc.balanceOf(admin)).toString(),
});

const qG = await curve.quoteBuy(GRAD_IN);
console.log("quoteBuy graduate-in", {
  curveIn: qG.curveIn.toString(),
  fee: qG.fee.toString(),
  refund: qG.refund.toString(),
  graduates: qG.graduates,
});
if (!qG.graduates) throw new Error("9065.76 mUSD from near-empty must graduate");

const buyG = await waitTx(await curve.buy(admin, GRAD_IN, 0n, await fees()), "buy graduate");
const statusAfter = Number(await curve.status());
console.log("buy graduate", {
  tx: buyG?.hash,
  status: statusAfter,
  reserveQuote: (await curve.reserveQuote()).toString(),
  reserveToken: (await curve.reserveToken()).toString(),
});
if (statusAfter !== 1) throw new Error(`expected Graduated=1, got ${statusAfter}`);

const pmQuoteBefore = await usdc.balanceOf(SEPOLIA.poolManager);
const pmTokenBefore = await token.balanceOf(SEPOLIA.poolManager);
const migrateTx = await waitTx(await curve.migrate(await fees()), "migrate");
const statusMigrated = Number(await curve.status());
const transfersOn = await curve.transfersEnabled();
const pmQuoteAfter = await usdc.balanceOf(SEPOLIA.poolManager);
const pmTokenAfter = await token.balanceOf(SEPOLIA.poolManager);
console.log("migrate", {
  tx: migrateTx?.hash,
  status: statusMigrated,
  transfersEnabled: transfersOn,
  pmQuoteDelta: (pmQuoteAfter - pmQuoteBefore).toString(),
  pmTokenDelta: (pmTokenAfter - pmTokenBefore).toString(),
});
if (statusMigrated !== 3) throw new Error(`expected Migrated=3, got ${statusMigrated}`);
if (!transfersOn) throw new Error("transfersEnabled false after migrate");
if (pmQuoteAfter <= pmQuoteBefore) throw new Error("PoolManager received no quote");
if (pmTokenAfter <= pmTokenBefore) throw new Error("PoolManager received no token");

const params = await factory.params();
const hook = params.hook ?? params[8];
const c0 = BigInt(quoteToken) < BigInt(tokenAddr) ? quoteToken : tokenAddr;
const c1 = BigInt(quoteToken) < BigInt(tokenAddr) ? tokenAddr : quoteToken;
const poolId = ethers.keccak256(
  ethers.AbiCoder.defaultAbiCoder().encode(
    ["address", "address", "uint24", "int24", "address"],
    [c0, c1, 10_000, 200, hook],
  ),
);
let liquidity = 0n;
try {
  const stateView = new ethers.Contract(STATE_VIEW, STATE_VIEW_ABI, ethers.provider);
  liquidity = await stateView.getLiquidity(poolId);
  console.log("v4 liquidity", liquidity.toString());
} catch (err) {
  console.warn("StateView getLiquidity skipped", err instanceof Error ? err.message : err);
}

const ethLeft = await ethers.provider.getBalance(admin);
const artifact = {
  network: "sepolia",
  chainId,
  deployer: admin,
  factory: factoryAddr,
  hook,
  quoteToken,
  quoteDecimals: 18,
  poolManager: SEPOLIA.poolManager,
  token: tokenAddr,
  curve: curveAddr,
  poolId,
  liquidity: liquidity.toString(),
  txs: {
    create: createReceipt?.hash,
    buySmall: buy1?.hash,
    sell: sellTx?.hash,
    buyGraduate: buyG?.hash,
    migrate: migrateTx?.hash,
  },
  status: statusMigrated,
  transfersEnabled: transfersOn,
  pmQuoteDelta: (pmQuoteAfter - pmQuoteBefore).toString(),
  pmTokenDelta: (pmTokenAfter - pmTokenBefore).toString(),
  ethLeft: ethers.formatEther(ethLeft),
  timestamp: new Date().toISOString(),
};

const outDir = path.join("deployments");
await mkdir(outDir, { recursive: true });
const outFile = path.join(outDir, "sepolia-11155111.json");
await writeFile(outFile, JSON.stringify(artifact, null, 2));
console.log("SMOKE_OK", artifact);
console.log(`wrote ${outFile}`);
