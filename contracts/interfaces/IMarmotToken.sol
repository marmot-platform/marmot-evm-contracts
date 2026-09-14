// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IMarmotToken {
    function initialize(
        string calldata name_,
        string calldata symbol_,
        string calldata uri_,
        address curve_,
        uint256 totalSupply_
    ) external;

    function tokenURI() external view returns (string memory);

    function curve() external view returns (address);

    function factory() external view returns (address);
}
