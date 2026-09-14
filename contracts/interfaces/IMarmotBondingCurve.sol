// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IMarmotBondingCurve {
    struct CurveInit {
        address token;
        address creator;
        address quoteToken;
        address poolManager;
        address hook;
        uint256 graduationQuote;
        uint256 maxSellAmount;
        uint16 feeBps;
        uint8 quoteDecimals;
    }

    function initialize(CurveInit calldata i) external;

    function buy(address recipient, uint256 quoteIn, uint256 minTokensOut) external returns (uint256 tokensOut);

    function buyFor(address payer, address recipient, uint256 quoteIn, uint256 minTokensOut)
        external
        returns (uint256 tokensOut);

    function sell(uint256 tokenAmount, uint256 minQuoteOut, address recipient) external returns (uint256 quoteNet);

    function quoteBuy(uint256 quoteIn)
        external
        view
        returns (uint256 curveIn, uint256 fee, uint256 tokensOut, bool graduates, uint256 refund);

    function quoteSell(uint256 tokenIn) external view returns (uint256 quoteGross, uint256 fee, uint256 quoteNet);

    function migrate() external returns (bytes32 poolId, uint128 liquidity);

    function collectFees() external returns (uint256 amount);

    function collectDust() external;

    function collectForMigration(address to) external;

    function rescueFromFactory(address to) external;

    function unlockCallback(bytes calldata data) external returns (bytes memory);

    function transfersEnabled() external view returns (bool);

    function status() external view returns (uint8);

    function token() external view returns (address);
}
