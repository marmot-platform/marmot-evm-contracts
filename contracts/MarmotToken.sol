// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC20Upgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import {ERC20PermitUpgradeable} from "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

import {IMarmotBondingCurve} from "./interfaces/IMarmotBondingCurve.sol";
import {TransferRestricted, MetadataTooLong} from "./errors/MarmotErrors.sol";

contract MarmotToken is Initializable, ERC20Upgradeable, ERC20PermitUpgradeable {
    address public factory;
    address public curve;
    string private _uri;

    constructor() {
        _disableInitializers();
    }

    function initialize(
        string calldata name_,
        string calldata symbol_,
        string calldata uri_,
        address curve_,
        uint256 totalSupply_
    ) external initializer {
        if (bytes(uri_).length > 256) revert MetadataTooLong();
        factory = msg.sender;
        curve = curve_;
        _uri = uri_;
        __ERC20_init(name_, symbol_);
        __ERC20Permit_init(name_);
        _mint(curve_, totalSupply_);
    }

    function decimals() public pure override returns (uint8) {
        return 18;
    }

    function tokenURI() external view returns (string memory) {
        return _uri;
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0) && from != curve && to != curve) {
            if (!IMarmotBondingCurve(curve).transfersEnabled()) revert TransferRestricted();
        }
        super._update(from, to, value);
    }
}
