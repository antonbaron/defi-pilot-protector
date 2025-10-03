// SPDX-License-Identifier: MIT
pragma solidity ^0.8.17;

import { IERC20 } from '@openzeppelin/contracts/token/ERC20/IERC20.sol';
import { IStrategyFollowingContract } from './interfaces/IStrategyFollowingContract.sol';
import { ProtectorV1, TokenConfig, TokenAllowance, ProtocolAction } from './ProtectorV1.sol';
import { IAaveDataProvider } from './interfaces/IAaveDataProvider.sol';
import { IERC20Extended } from './interfaces/IERC20Extended.sol';
import { IChainlinkAggregator } from './interfaces/IChainlinkAggregator.sol';
import { console } from 'forge-std/console.sol';

contract StrategyFollower is IStrategyFollowingContract {
    IAaveDataProvider public immutable AAVE_DATA_PROVIDER;
    address public immutable WETH;
    address public immutable USDC;
    address public immutable BTC;
    uint256 public immutable LTV;
    uint256 public immutable LTV_SCALE;
    uint256 public immutable HF_SCALE;

    constructor(address _aaveDataProvider, address _weth, address _usdc, address _btc) {
        require(_aaveDataProvider != address(0), 'aaveDataProvider required');
        AAVE_DATA_PROVIDER = IAaveDataProvider(_aaveDataProvider);
        WETH = _weth;
        USDC = _usdc;
        BTC = _btc;
        LTV = 8300;
        LTV_SCALE = 10000;
        HF_SCALE = 1e18;
    }

    function changeLiquidity(address _protector, int256 _mainTokenAmount) external {
        require(_protector != address(0), 'protector required');
        require(_mainTokenAmount != 0, 'amount required');
        ProtectorV1 protector = ProtectorV1(_protector);

        if (_mainTokenAmount > 0) {
            _increaseLiquidity(uint256(_mainTokenAmount), protector);
        } else {
            _decreaseLiquidity(uint256(-_mainTokenAmount), protector);
        }
    }

    function _increaseLiquidity(uint256 amount, ProtectorV1 protector) internal {
        uint256 usdcBalanceBefore = IERC20Extended(USDC).balanceOf(address(protector));

        bytes memory swapData1 = abi.encodeWithSignature(
            'exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))',
            BTC, // tokenIn
            USDC, // tokenOut
            uint24(500), // fee (0.05%)
            address(protector), // recipient
            amount, // amountIn
            0, // amountOutMinimum
            0 // sqrtPriceLimitX96
        );

        TokenAllowance[] memory tasSwap = new TokenAllowance[](1);
        ProtocolAction[] memory pasSwap = new ProtocolAction[](1);
        tasSwap[0] = TokenAllowance(0, 2, amount);
        pasSwap[0] = ProtocolAction(2, swapData1);

        protector.performMultipleActions(tasSwap, pasSwap);

        uint256 usdcBalanceAfter = IERC20Extended(USDC).balanceOf(address(protector));

        bytes memory swapData2 = abi.encodeWithSignature(
            'exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))',
            USDC, // tokenIn
            WETH, // tokenOut
            uint24(500), // fee (0.05%)
            address(protector), // recipient
            usdcBalanceAfter - usdcBalanceBefore, // amountIn
            0, // amountOutMinimum
            0 // sqrtPriceLimitX96
        );

        tasSwap[0] = TokenAllowance(2, 2, usdcBalanceAfter - usdcBalanceBefore);
        pasSwap[0] = ProtocolAction(2, swapData2);

        protector.performMultipleActions(tasSwap, pasSwap);

        (
            bool hasAccountData,
            uint256 totalCollateralBase,
            uint256 totalDebtBase,
            uint256 healthFactor
        ) = _tryGetAaveAccountData(address(protector));

        uint256 wethPrice = getTokenPriceByToken(IERC20Extended(WETH), protector);
        uint256 usdcPrice = getTokenPriceByToken(IERC20Extended(USDC), protector);
        uint256 wethAmount = (IERC20Extended(WETH).balanceOf(address(protector)) * wethPrice) / 1e18;

        uint256 usdcAmountToDebt;
        if (hasAccountData && healthFactor > 0 && usdcPrice > 0) {
            uint256 targetDebtBase = ((totalCollateralBase + wethAmount) * LTV * HF_SCALE) / (LTV_SCALE * healthFactor);

            if (targetDebtBase > totalDebtBase) {
                uint256 additionalDebt = targetDebtBase - totalDebtBase;
                usdcAmountToDebt = (additionalDebt * 1e6) / usdcPrice;
            }
        }

        bytes memory supplyData = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            WETH,
            IERC20Extended(WETH).balanceOf(address(protector)),
            address(protector),
            uint16(0)
        );

        TokenAllowance[] memory tasSupply = new TokenAllowance[](1);
        tasSupply[0] = TokenAllowance(1, 1, IERC20Extended(WETH).balanceOf(address(protector)));
        ProtocolAction[] memory pasSupply = new ProtocolAction[](1);
        pasSupply[0] = ProtocolAction(1, supplyData);

        protector.performMultipleActions(tasSupply, pasSupply);

        if (usdcAmountToDebt > 0) {
            bytes memory borrowData = abi.encodeWithSignature(
                'borrow(address,uint256,uint256,uint16,address)',
                USDC,
                usdcAmountToDebt,
                2, // interestRateMode: 2 = variable rate
                0, // referralCode: 0 = no referral
                address(protector) // onBehalfOf: borrow on behalf of protector
            );

            TokenAllowance[] memory tasBorrow = new TokenAllowance[](0);
            ProtocolAction[] memory pasBorrow = new ProtocolAction[](1);
            pasBorrow[0] = ProtocolAction(1, borrowData);

            protector.performMultipleActions(tasBorrow, pasBorrow);
        }
    }

    function _decreaseLiquidity(uint256 amount, ProtectorV1 protector) internal {}

    function _tryGetAaveAccountData(
        address _user
    ) internal view returns (bool success, uint256 totalCollateralBase, uint256 totalDebtBase, uint256 healthFactor) {
        if (address(AAVE_DATA_PROVIDER) == address(0)) return (false, 0, 0, 0);

        try AAVE_DATA_PROVIDER.getUserAccountData(_user) returns (
            uint256 totalCollateral,
            uint256 totalDebt,
            uint256,
            uint256,
            uint256,
            uint256 hf
        ) {
            return (true, totalCollateral, totalDebt, hf);
        } catch {
            return (false, 0, 0, 0);
        }
    }

    function getTokenPriceByToken(IERC20Extended _token, ProtectorV1 _protector) public view returns (uint256) {
        TokenConfig memory token1Config = _protector.getToken(_protector.getTokenIndex(_token));
        TokenConfig memory wethConfig = _protector.getToken(_protector.WETH_INDEX());

        uint256 base = uint256(
            _getPriceFromCache(
                _protector.getTokenIndex(_token),
                token1Config.price_feed,
                token1Config.heartbeat_interval_minutes,
                new int256[](_protector.TOKEN_COUNT())
            )
        );

        int256 exponent;

        if (!token1Config.is_usd_denominated) {
            base *= uint256(
                _getPriceFromCache(
                    _protector.WETH_INDEX(),
                    wethConfig.price_feed,
                    wethConfig.heartbeat_interval_minutes,
                    new int256[](_protector.TOKEN_COUNT())
                )
            );
            exponent -= (int256(uint256(wethConfig.feed_decimals)) +
                int256(uint256(token1Config.token_decimals)) -
                int256(uint256(8)));
        }

        uint256 _amount_in_usd;

        if (exponent >= 0) {
            _amount_in_usd = (base * (10 ** uint256(int256(exponent)))) / 1;
        } else {
            _amount_in_usd = (base * 1) / (10 ** uint256(int256(-exponent)));
        }
        return _amount_in_usd;
    }

    function _getPriceFromCache(
        uint8 _token_index,
        IChainlinkAggregator _price_feed,
        uint16 _heartbeat_interval_minutes,
        int256[] memory _price_data_cache
    ) internal view returns (int256 cached_price) {
        cached_price = _price_data_cache[_token_index];
        // if token is not in cache, fill it out
        if (cached_price == 0) {
            (, int256 price, , uint256 updated_at, ) = _price_feed.latestRoundData();

            require(block.timestamp < updated_at + uint256(_heartbeat_interval_minutes) * 60, 'Oracle down');

            _price_data_cache[_token_index] = price == 0 ? type(int256).max : price;

            cached_price = price;
        } else if (cached_price == type(int256).max) {
            // storing 0 as maxint
            return 0;
        }
    }
}
