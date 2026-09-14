// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

library HookMiner {
    uint160 internal constant FLAG_MASK = uint160((1 << 14) - 1);
    uint160 internal constant FLAGS = (uint160(1) << 13) | (uint160(1) << 11);

    function computeAddress(address deployer, bytes32 salt, bytes32 initCodeHash) internal pure returns (address) {
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), deployer, salt, initCodeHash)))));
    }

    function find(address deployer, bytes32 initCodeHash) internal pure returns (bytes32 salt, address hook) {
        for (uint256 i = 0; i < 400_000; ++i) {
            salt = bytes32(i);
            hook = computeAddress(deployer, salt, initCodeHash);
            if (uint160(hook) & FLAG_MASK == FLAGS) return (salt, hook);
        }
        revert("HookMiner: salt not found");
    }
}
