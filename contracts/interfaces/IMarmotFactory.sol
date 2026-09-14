// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IMarmotFactory {
    struct CreateParams {
        string name;
        string symbol;
        string uri;
        bytes32 salt;
        uint256 minTokensOut;
        uint256 firstBuyQuoteIn;
    }

    struct Params {
        uint256 graduationQuote;
        uint256 totalSupply;
        uint256 maxSellAmount;
        uint16 feeBps;
        uint256 creationFee;
        address feeRecipient;
        address quoteToken;
        address poolManager;
        address hook;
        uint8 quoteDecimals;
    }

    function createToken(CreateParams calldata p) external returns (address token, address curve);

    function predictAddresses(address creator, bytes32 salt) external view returns (address token, address curve);

    function isCurve(address curve) external view returns (bool);

    function getCurve(address token) external view returns (address);

    function quoteToken() external view returns (address);

    function feeRecipient() external view returns (address);

    function params() external view returns (Params memory);

    function paused() external view returns (bool);

    function MIGRATOR_ROLE() external view returns (bytes32);
}
