import { expect } from "chai";
import { network } from "hardhat";
import { BSC, FLAG_MASK, FLAGS, ROBINHOOD } from "../scripts/lib/constants.ts";
import { assertFactoryDeployment, mineHookSaltAndDeployFactory } from "../scripts/lib/deployFactory.ts";

const { ethers } = await network.create();

describe("Deploy invariants", function () {
  it("defaults BSC quote to USDT and Robinhood quote to USDG", function () {
    expect(BSC.quoteToken.toLowerCase()).to.equal(
      "0x55d398326f99059ff775485246999027b3197955",
    );
    expect(ROBINHOOD.quoteToken.toLowerCase()).to.equal(
      "0x5fc5360d0400a0fd4f2af552add042d716f1d168",
    );
  });

  it("mines hook flags, sets EOA admin, and does not grant MIGRATOR_ROLE", async function () {
    const [admin] = await ethers.getSigners();
    const usdc = await ethers.deployContract("MockUSDC", ["USD Coin", "USDC", 18]);
    const pm = await ethers.deployContract("MockPoolManager");
    const factory = await mineHookSaltAndDeployFactory(
      ethers,
      admin,
      await usdc.getAddress(),
      await pm.getAddress(),
    );

    const adminAddr = await admin.getAddress();
    const checked = await assertFactoryDeployment(factory, adminAddr, await pm.getAddress());

    expect((BigInt(checked.hook) & FLAG_MASK) === FLAGS).to.equal(true);
    expect(await factory.hasRole(await factory.MIGRATOR_ROLE(), adminAddr)).to.equal(false);
    expect(await factory.hasRole(await factory.DEFAULT_ADMIN_ROLE(), adminAddr)).to.equal(true);
    expect(await factory.hasRole(await factory.PAUSER_ROLE(), adminAddr)).to.equal(true);
    expect(await factory.hasRole(await factory.FEE_SETTER_ROLE(), adminAddr)).to.equal(true);
    expect(await factory.hasRole(await factory.PARAM_SETTER_ROLE(), adminAddr)).to.equal(true);

    const hook = await ethers.getContractAt("MarmotHook", checked.hook);
    expect((await hook.factory()).toLowerCase()).to.equal((await factory.getAddress()).toLowerCase());
  });
});
