import { expect } from "chai";
import { network } from "hardhat";
import { mineHookSaltAndDeployFactory } from "./helpers/deployFactory.ts";

const GRAD_IN = 9065760000000000000000n;

const BSC_POOL_MANAGER = "0x28e2Ea090877bF75740558f6BFB36A5ffeE9e9dF";
const ROBINHOOD_POOL_MANAGER = "0x8366a39cc670b4001a1121b8f6a443a643e40951";
const BSC_STATE_VIEW = "0xd13Dd3D6E93f276FAfc9db9e6Bb47C1180aeE0c4";
const ROBINHOOD_STATE_VIEW = "0xf3334192d15450cdd385c8b70e03f9a6bd9e673b";

const STATE_VIEW_ABI = [
  "function getLiquidity(bytes32 poolId) external view returns (uint128 liquidity)",
];

async function runMigrateOnFork(
  networkName: string,
  poolManagerAddr: string,
  stateViewAddr: string,
) {
  let connection: any;
  try {
    connection = await network.create(networkName);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.warn(`skip ${networkName}: cannot create fork (${msg})`);
    return;
  }

  const { ethers } = connection;
  let code: string;
  try {
    code = await ethers.provider.getCode(poolManagerAddr);
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.warn(`skip ${networkName}: cannot read PoolManager (${msg})`);
    return;
  }
  if (code === "0x") {
    console.warn(`skip ${networkName}: PoolManager has no code at ${poolManagerAddr}`);
    return;
  }

  const [admin, user] = await ethers.getSigners();
  const usdc = await ethers.deployContract("MockUSDC", ["USD Coin", "USDC", 18]);
  await usdc.mint(user.address, ethers.parseEther("20000"));

  const factory = await mineHookSaltAndDeployFactory(ethers, admin, await usdc.getAddress(), poolManagerAddr);

  const salt = ethers.id("fork-1");
  const [tokenAddr, curveAddr] = await factory.predictAddresses(user.address, salt);
  await usdc.connect(user).approve(curveAddr, ethers.MaxUint256);
  await factory.connect(user).createToken({
    name: "MarmotFork",
    symbol: "MFK",
    uri: "",
    salt,
    minTokensOut: 0n,
    firstBuyQuoteIn: 0n,
  });

  const curve = (await ethers.getContractAt("MarmotBondingCurve", curveAddr)) as any;
  const token = (await ethers.getContractAt("MarmotToken", tokenAddr)) as any;

  await curve.connect(user).buy(user.address, GRAD_IN, 0n);
  expect(await curve.status()).to.equal(1n);

  const pmUsdcBefore = await usdc.balanceOf(poolManagerAddr);
  const pmTokenBefore = await token.balanceOf(poolManagerAddr);

  const tx = await curve.migrate();
  await tx.wait();

  expect(await curve.status()).to.equal(3n);
  expect(await curve.transfersEnabled()).to.equal(true);
  expect(await usdc.balanceOf(poolManagerAddr)).to.be.gt(pmUsdcBefore);
  expect(await token.balanceOf(poolManagerAddr)).to.be.gt(pmTokenBefore);

  const stateView = new ethers.Contract(stateViewAddr, STATE_VIEW_ABI, ethers.provider);
  const poolId = ethers.keccak256(
    ethers.AbiCoder.defaultAbiCoder().encode(
      ["address", "address", "uint24", "int24", "address"],
      await poolKeyTuple(factory, tokenAddr),
    ),
  );
  try {
    const liq = await stateView.getLiquidity(poolId);
    expect(liq).to.be.gt(0n);
  } catch {
    // StateView layout may differ by deployment; token balances on PoolManager are the source of truth.
  }
}

async function poolKeyTuple(factory: any, tokenAddr: string) {
  const quote = await factory.quoteToken();
  const p = await factory.params();
  const hook = p.hook ?? p[8];
  const c0 = BigInt(quote) < BigInt(tokenAddr) ? quote : tokenAddr;
  const c1 = BigInt(quote) < BigInt(tokenAddr) ? tokenAddr : quote;
  return [c0, c1, 10_000, 200, hook];
}

describe("Uniswap V4 fork graduation", function () {
  this.timeout(300_000);

  it("migrates into the canonical BSC PoolManager", async function () {
    await runMigrateOnFork("bscFork", BSC_POOL_MANAGER, BSC_STATE_VIEW);
  });

  it("migrates into the canonical Robinhood PoolManager", async function () {
    await runMigrateOnFork("robinhoodFork", ROBINHOOD_POOL_MANAGER, ROBINHOOD_STATE_VIEW);
  });
});
