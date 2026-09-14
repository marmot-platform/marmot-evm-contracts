import hre from "hardhat";
import { mineHookSalt } from "./lib/deployFactory.ts";

const factoryAddr = process.env.FACTORY?.trim();
if (!factoryAddr) {
  throw new Error("FACTORY (predicted factory address) is required");
}

const { ethers } = await hre.network.create();
const { salt, hookAddr } = await mineHookSalt(ethers, factoryAddr);
console.log({ factory: factoryAddr, salt, hook: hookAddr });
