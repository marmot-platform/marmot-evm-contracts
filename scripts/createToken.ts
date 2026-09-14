import hre from "hardhat";

function requiredEnv(name: string): string {
  const v = process.env[name]?.trim();
  if (!v) throw new Error(`${name} is required`);
  return v;
}

const { ethers } = await hre.network.create();
const [signer] = await ethers.getSigners();

const factoryAddr = requiredEnv("FACTORY");
const name = requiredEnv("TOKEN_NAME");
const symbol = requiredEnv("TOKEN_SYMBOL");
const uri = process.env.TOKEN_URI?.trim() ?? "";
const firstBuy = BigInt(process.env.FIRST_BUY_QUOTE ?? "0");
const minOut = BigInt(process.env.MIN_TOKENS_OUT ?? "0");
const salt = process.env.TOKEN_SALT?.trim() || ethers.id(`${name}-${Date.now()}`);

const factory = await ethers.getContractAt("MarmotFactory", factoryAddr);
const quote = await factory.quoteToken();
const usdc = await ethers.getContractAt("MockUSDC", quote);
const [tokenPredicted, curvePredicted] = await factory.predictAddresses(await signer.getAddress(), salt);

if (firstBuy > 0n) {
  const allowance = await usdc.allowance(await signer.getAddress(), curvePredicted);
  if (allowance < firstBuy) {
    const tx = await usdc.approve(curvePredicted, ethers.MaxUint256);
    await tx.wait();
  }
}

const params = await factory.params();
const creationFee = BigInt(params.creationFee ?? params[4] ?? 0);
if (creationFee > 0n) {
  const tx = await usdc.approve(factoryAddr, creationFee);
  await tx.wait();
}

const createTx = await factory.createToken({
  name,
  symbol,
  uri,
  salt,
  minTokensOut: minOut,
  firstBuyQuoteIn: firstBuy,
});
const receipt = await createTx.wait();
console.log({
  tx: receipt?.hash,
  token: tokenPredicted,
  curve: curvePredicted,
  salt,
});
