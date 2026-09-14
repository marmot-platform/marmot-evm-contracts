import { expect } from "chai";
import { network } from "hardhat";
import { mineHookSaltAndDeployFactory } from "./helpers/deployFactory.ts";

const { ethers } = await network.create();

const GRAD_IN = 9065760000000000000000n;

async function deployMarket() {
  const [admin, user] = await ethers.getSigners();
  const usdc = await ethers.deployContract("MockUSDC", ["USD Coin", "USDC", 18]);
  const pm = await ethers.deployContract("MockPoolManager");
  const factory = await mineHookSaltAndDeployFactory(
    ethers,
    admin,
    await usdc.getAddress(),
    await pm.getAddress(),
  );
  await usdc.mint(user.address, ethers.parseEther("20000"));
  return {
    admin,
    user,
    usdc: usdc as unknown as MockUSDC,
    pm,
    factory: factory as unknown as MarmotFactory,
  };
}

type MockUSDC = {
  getAddress(): Promise<string>;
  mint(to: string, amount: bigint): Promise<unknown>;
  connect(signer: unknown): { approve(spender: string, amount: bigint): Promise<unknown> };
};

type MarmotFactory = {
  getAddress(): Promise<string>;
  predictAddresses(creator: string, salt: string): Promise<[string, string]>;
  connect(signer: unknown): {
    createToken(p: {
      name: string;
      symbol: string;
      uri: string;
      salt: string;
      minTokensOut: bigint;
      firstBuyQuoteIn: bigint;
    }): Promise<unknown>;
  };
};

describe("MarmotFactory", function () {
  it("creates a token and charges first-buy fee", async function () {
    const { user, usdc, factory } = await deployMarket();
    const salt = ethers.id("t1");
    const [tokenAddr, curveAddr] = await factory.predictAddresses(user.address, salt);
    await usdc.connect(user).approve(curveAddr, ethers.MaxUint256);

    await expect(
      factory.connect(user).createToken({
        name: "Marmot",
        symbol: "MAR",
        uri: "https://marmot.example/m",
        salt,
        minTokensOut: 0n,
        firstBuyQuoteIn: ethers.parseEther("1"),
      }),
    ).to.emit(factory, "TokenCreated");

    const token = (await ethers.getContractAt("MarmotToken", tokenAddr)) as any;
    expect(await token.balanceOf(user.address)).to.be.gt(0n);
    expect(await token.decimals()).to.equal(18);
  });

  it("graduates on 9065.76 USDC and migrates to the mock pool", async function () {
    const { user, usdc, factory } = await deployMarket();
    const salt = ethers.id("t2");
    const [, curveAddr] = await factory.predictAddresses(user.address, salt);
    await usdc.connect(user).approve(curveAddr, ethers.MaxUint256);
    await factory.connect(user).createToken({
      name: "Marmot",
      symbol: "MAR",
      uri: "",
      salt,
      minTokensOut: 0n,
      firstBuyQuoteIn: 0n,
    });
    const curve = (await ethers.getContractAt("MarmotBondingCurve", curveAddr)) as any;
    await curve.connect(user).buy(user.address, GRAD_IN, 0n);
    expect(await curve.status()).to.equal(1n);
    await curve.migrate();
    expect(await curve.status()).to.equal(3n);
    expect(await curve.transfersEnabled()).to.equal(true);
  });
});
