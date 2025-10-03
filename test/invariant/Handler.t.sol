// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import { Test } from 'forge-std/Test.sol';
import { ProtectorV1 } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';

contract Handler is Test {
    ProtectorV1 public protector;
    LpToken lpToken;
    IERC20Extended mainToken;
    uint256 constant DISCOUNT_FACTOR_SCALE = 1e27;

    // caps to prevent extreme states during fuzzing
    uint256 constant MAX_MAIN_BALANCE = 1_000_000 ether; // cap for main token balance
    uint256 constant MAX_LP_BALANCE = 1_000_000 ether; // cap for lp token balance (assumed 18 decimals)
    uint256 constant MAX_INPUT_AMOUNT = 100_000 ether; // cap for single tx input amount

    address USER = makeAddr('user');

    // ghost variables
    int256 public expectedLpTokensAmount;
    int256 public expectedMainTokensAmount;
    int256 public actualLpTokensAmount;
    int256 public actualMainTokensAmount;
    int256 public startingMainTokensAmount;
    int256 public startingLpTokensAmount;

    constructor(ProtectorV1 _protector) {
        protector = _protector;
        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();
    }

    // enterStrategy, requestStrategyExit
    function enterStrategy(uint256 mainTokenAmount) public {
        uint256 minAmount = 0.001 ether;
        uint256 maxTvl = protector.MAX_MT_TOTAL_TVL();
        uint256 currentTvl = uint256(protector.getMainTokenTotalBalance());
        uint256 maxSafeAmount = type(uint256).max / uint256(DISCOUNT_FACTOR_SCALE);

        if (minAmount >= maxSafeAmount) {
            return;
        }

        // Check TVL limit
        if (currentTvl >= maxTvl) {
            return; // Can't enter if TVL is already at max
        }

        // Cap user's balances to avoid unbounded growth across fuzz sequences
        uint256 currentMainBal = mainToken.balanceOf(USER);
        if (currentMainBal > MAX_MAIN_BALANCE) {
            deal(address(mainToken), USER, MAX_MAIN_BALANCE);
        }
        uint256 currentLpBal = lpToken.balanceOf(USER);
        if (currentLpBal > MAX_LP_BALANCE) {
            deal(address(lpToken), USER, MAX_LP_BALANCE);
        }

        // Strictly greater than min to satisfy contract's require(amount > min)
        uint256 upperCap = MAX_INPUT_AMOUNT < maxSafeAmount ? MAX_INPUT_AMOUNT : maxSafeAmount;
        // Also respect TVL limit
        uint256 maxAllowedByTvl = maxTvl - currentTvl;
        if (maxAllowedByTvl < upperCap) {
            upperCap = maxAllowedByTvl;
        }

        if (minAmount >= upperCap) {
            return;
        }
        mainTokenAmount = bound(mainTokenAmount, minAmount + 1, upperCap);

        startingMainTokensAmount = int256(mainTokenAmount);
        startingLpTokensAmount = int256(lpToken.balanceOf(USER));
        expectedLpTokensAmount = int256((mainTokenAmount * DISCOUNT_FACTOR_SCALE) / protector.getDiscountFactor());
        expectedMainTokensAmount = 0;

        // enterStrategy
        vm.startPrank(USER);
        deal(address(mainToken), USER, uint256(startingMainTokensAmount));
        mainToken.approve(address(protector), uint256(startingMainTokensAmount));
        lpToken.approve(address(protector), uint256(expectedLpTokensAmount));
        // Catch out-of-range and other dynamic-condition reverts to keep the handler resilient
        try protector.enterStrategy(mainTokenAmount) {
            // success
        } catch {
            vm.stopPrank();
            return;
        }
        vm.stopPrank();

        // result
        uint256 endingLpTokensAmount = lpToken.balanceOf(USER);
        actualLpTokensAmount = int256(endingLpTokensAmount) - int256(startingLpTokensAmount);
    }

    function requestStrategyExit(uint256 lpTokenAmount) public {}
}
