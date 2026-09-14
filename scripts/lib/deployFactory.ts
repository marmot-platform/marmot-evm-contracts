import type { AddressLike, Signer } from "ethers";
import { FLAG_MASK, FLAGS } from "./constants.ts";

export async function mineHookSalt(
  ethers: any,
  factoryAddr: string,
): Promise<{ salt: string; hookAddr: string }> {
  const Hook = await ethers.getContractFactory("MarmotHook");
  const encodedArgs = Hook.interface.encodeDeploy([factoryAddr]);
  const initCode = ethers.concat([Hook.bytecode, encodedArgs]);
  const initCodeHash = ethers.keccak256(initCode);

  for (let i = 0; i < 400_000; i++) {
    const salt = ethers.zeroPadValue(ethers.toBeHex(i), 32);
    const hookAddr = ethers.getCreate2Address(factoryAddr, salt, initCodeHash);
    if ((BigInt(hookAddr) & FLAG_MASK) === FLAGS) {
      return { salt, hookAddr };
    }
  }
  throw new Error("hook salt not found");
}

export async function mineHookSaltAndDeployFactory(
  ethers: any,
  admin: Signer,
  quoteToken: AddressLike,
  poolManager: AddressLike,
  overrides: Record<string, unknown> = {},
) {
  const adminAddr = await admin.getAddress();
  const nonce = await ethers.provider.getTransactionCount(adminAddr, "pending");
  const factoryAddr = ethers.getCreateAddress({ from: adminAddr, nonce });
  const { salt, hookAddr } = await mineHookSalt(ethers, factoryAddr);

  const factory = await ethers.deployContract(
    "MarmotFactory",
    [adminAddr, quoteToken, poolManager, salt],
    { signer: admin, gasLimit: 12_000_000n, ...overrides },
  );
  await factory.waitForDeployment();
  const deployTx = factory.deploymentTransaction();
  if (deployTx) {
    const rec = await deployTx.wait();
    if (rec && rec.status !== 1) {
      throw new Error(`factory deploy failed: ${deployTx.hash}`);
    }
  }
  const deployed = await factory.getAddress();
  if (deployed.toLowerCase() !== factoryAddr.toLowerCase()) {
    throw new Error(`factory address mismatch: predicted ${factoryAddr} got ${deployed}`);
  }
  const params = await factory.params();
  const hook = params.hook ?? params[8];
  if (String(hook).toLowerCase() !== hookAddr.toLowerCase()) {
    throw new Error(`hook address mismatch: predicted ${hookAddr} got ${hook}`);
  }
  return factory;
}

export async function assertFactoryDeployment(factory: any, adminAddr: string, poolManager: string) {
  const params = await factory.params();
  const hook = params.hook ?? params[8];
  const pm = params.poolManager ?? params[7];
  const quote = await factory.quoteToken();

  if (String(pm).toLowerCase() !== String(poolManager).toLowerCase()) {
    throw new Error(`poolManager mismatch: ${pm}`);
  }
  if ((BigInt(hook) & FLAG_MASK) !== FLAGS) {
    throw new Error(`hook flags invalid: ${hook}`);
  }

  const migrator = await factory.MIGRATOR_ROLE();
  const adminRole = await factory.DEFAULT_ADMIN_ROLE();
  if (await factory.hasRole(migrator, adminAddr)) {
    throw new Error("MIGRATOR_ROLE must not be granted on deploy");
  }
  if (!(await factory.hasRole(adminRole, adminAddr))) {
    throw new Error("DEFAULT_ADMIN_ROLE not granted to admin");
  }

  const feeBps = params.feeBps ?? params[3];
  if (Number(feeBps) !== 200) {
    throw new Error(`unexpected feeBps ${feeBps}`);
  }

  return { quote, hook, pm, feeBps };
}
