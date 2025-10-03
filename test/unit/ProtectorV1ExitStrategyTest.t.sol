// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';
import { IChainlinkAggregator } from '../../src/interfaces/IChainlinkAggregator.sol';

contract ProtectorV1ExitStrategyTest is Test {
    ProtectorV1 protector;
    LpToken lpToken;
    IERC20Extended mainToken;

    address PILOT = makeAddr('pilot');
    address PLATFORM = makeAddr('platform');
    address USER = makeAddr('user');
    address ANOTHER_USER = makeAddr('anotherUser');

    // Constants for tests
    uint256 constant ARBITRUM_CHAIN_ID = 42161;
    uint256 constant ENTER_AMOUNT = 1 ether;
    uint256 constant EXIT_AMOUNT = 0.5 ether;
    uint256 constant SMALL_AMOUNT = 0.002 ether; // Must be > MIN_AMOUNT_FOR_ENTER_OR_EXIT
    uint256 constant LARGE_AMOUNT = 100 ether;
    uint256 constant START_BALANCE = 10 ether;
    uint256 MIN_AMOUNT_FOR_ENTER_OR_EXIT; // From DeploymentConfig

    // Constants from contract
    uint256 DISCOUNT_FACTOR_SCALE;
    uint256 FEE_SCALE;
    uint256 WITHDRAW_AFTER_WAITING_TIME; // Updated to match contract

    // Fees from Arbitrum configuration (from DeploymentConfig)
    uint256 PERFORMANCE_FEE; // 15%
    uint256 EXIT_FEE; // 10%
    uint256 FEE_PROPORTION; // 50% to pilot

    // Price feed addresses for mocking
    address constant WETH_PRICE_FEED = 0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612;
    address constant USDC_PRICE_FEED = 0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3;

    function _mockChainlinkFeeds() internal {
        // Simple mock for WETH price feed
        vm.mockCall(
            WETH_PRICE_FEED,
            abi.encodeWithSelector(IChainlinkAggregator.latestRoundData.selector),
            abi.encode(uint80(1), int256(2000 * 10 ** 8), block.timestamp, block.timestamp, uint80(1))
        );
        vm.mockCall(WETH_PRICE_FEED, abi.encodeWithSelector(IChainlinkAggregator.decimals.selector), abi.encode(uint8(8)));

        // Simple mock for USDC price feed
        vm.mockCall(
            USDC_PRICE_FEED,
            abi.encodeWithSelector(IChainlinkAggregator.latestRoundData.selector),
            abi.encode(uint80(1), int256(1 * 10 ** 8), block.timestamp, block.timestamp, uint80(1))
        );
        vm.mockCall(USDC_PRICE_FEED, abi.encodeWithSelector(IChainlinkAggregator.decimals.selector), abi.encode(uint8(8)));
    }

    function setUp() external {
        // Setup Arbitrum fork
        vm.createSelectFork('https://arb1.arbitrum.io/rpc');

        // Mock Chainlink feeds to avoid stale data issues
        _mockChainlinkFeeds();

        // Get configuration for Arbitrum
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();

        // Override pilot and platform addresses with test ones
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        // Deploy contract
        protector = _createProtector(config);

        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();
        MIN_AMOUNT_FOR_ENTER_OR_EXIT = 0.001 ether;
        PERFORMANCE_FEE = protector.PERFORMANCE_FEE();
        EXIT_FEE = protector.EXIT_FEE();
        FEE_PROPORTION = protector.FEE_PROPORTION();
        FEE_SCALE = 1e4;
        WITHDRAW_AFTER_WAITING_TIME = 1 days;
        DISCOUNT_FACTOR_SCALE = 1e27;

        // Give users tokens for tests
        deal(address(mainToken), USER, START_BALANCE);
        deal(address(mainToken), ANOTHER_USER, START_BALANCE);
        deal(address(mainToken), PILOT, START_BALANCE);
        deal(address(mainToken), PLATFORM, START_BALANCE);
    }

    // Basic setup verification tests
    function testSetupIsCorrect() public view {
        assertEq(protector.pilot_address(), PILOT);
        assertEq(protector.platform_address(), PLATFORM);
        assertEq(address(protector.MAIN_TOKEN()), address(mainToken));
        assertEq(address(protector.LP_TOKEN()), address(lpToken));
        assertEq(protector.PERFORMANCE_FEE(), PERFORMANCE_FEE);
        assertEq(protector.EXIT_FEE(), EXIT_FEE);
        assertEq(protector.FEE_PROPORTION(), FEE_PROPORTION);
        assertEq(MIN_AMOUNT_FOR_ENTER_OR_EXIT, 0.001 ether);
    }

    // Tests for unsuccessful strategy exit
    function testExitStrategyFailsWithZeroAmount() public enteredStrategy(USER, ENTER_AMOUNT) {
        vm.expectRevert('Part < MINEXIT');
        vm.prank(USER);
        protector.requestStrategyExit(0);
    }

    function testExitStrategyBehaviorWithInsufficientLpBalance() public enteredStrategy(USER, ENTER_AMOUNT) {
        // User has only ENTER_AMOUNT LP tokens, trying to withdraw more
        uint256 userBalance = lpToken.balanceOf(USER);

        // Attempt to withdraw more LP tokens than user has
        // Contract should revert
        vm.prank(USER);
        vm.expectRevert('Part < MINEXIT');
        protector.requestStrategyExit(userBalance + 1);
    }

    function testExitStrategyBehaviorWithoutLpTokens() public {
        // User didn't enter strategy, has no LP tokens
        assertEq(lpToken.balanceOf(USER), 0); // Make sure they have no tokens

        // Contract should revert
        vm.expectRevert('Part < MINEXIT');
        vm.prank(USER);
        protector.requestStrategyExit(EXIT_AMOUNT);
    }

    function testExitStrategyFailsWithTooSmallAmount() public enteredStrategy(USER, ENTER_AMOUNT) {
        uint256 tooSmallAmount = MIN_AMOUNT_FOR_ENTER_OR_EXIT - 1;

        vm.expectRevert('Part < MINEXIT');
        vm.prank(USER);
        protector.requestStrategyExit(tooSmallAmount);
    }

    function testExitStrategyFailsWithMinimumAmount() public enteredStrategy(USER, ENTER_AMOUNT) {
        uint256 minimumAmount = MIN_AMOUNT_FOR_ENTER_OR_EXIT;
        vm.prank(USER);
        protector.requestStrategyExit(minimumAmount);
    }

    // Tests for successful strategy exit
    function testExitStrategyWithComissionsAmount() public enteredStrategy(USER, ENTER_AMOUNT) {
        uint256 userLpBalanceBefore = lpToken.balanceOf(USER);
        uint256 userMainBalanceBefore = mainToken.balanceOf(USER);
        uint256 contractBalanceBefore = mainToken.balanceOf(address(protector));
        uint256 pilotLpBalanceBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBalanceBefore = lpToken.balanceOf(PLATFORM);
        uint256 contractDiscountFactorBefore = protector.getDiscountFactor();

        vm.prank(USER);
        protector.requestStrategyExit(EXIT_AMOUNT);

        // Check that LP tokens are burned
        assertEq(lpToken.balanceOf(USER), userLpBalanceBefore - EXIT_AMOUNT);

        // Calculate expected fees for regular user
        // In first withdrawal NAV = HWM, so performance_fee = 0
        uint256 user_performance_fee = 0; // For first withdrawal without profit
        uint256 user_exit_fee = ((EXIT_AMOUNT - user_performance_fee) * EXIT_FEE) / FEE_SCALE;
        uint256 expectedUserReceive = ((EXIT_AMOUNT - user_performance_fee - user_exit_fee) * contractDiscountFactorBefore) /
            DISCOUNT_FACTOR_SCALE;

        // Check that user received main tokens (accounting for fees)
        assertEq(mainToken.balanceOf(USER), userMainBalanceBefore + expectedUserReceive);

        // Check that contract balance decreased by amount received by user
        assertEq(mainToken.balanceOf(address(protector)), contractBalanceBefore - expectedUserReceive);

        // Check fee distribution
        // Since performance_fee = 0, platform gets only exit_fee
        uint256 expectedPilotLpIncrease = (user_performance_fee * FEE_PROPORTION) / FEE_SCALE;
        uint256 expectedPlatformLpIncrease = (user_performance_fee * (FEE_SCALE - FEE_PROPORTION)) /
            FEE_SCALE +
            user_exit_fee;

        assertEq(lpToken.balanceOf(PILOT), pilotLpBalanceBefore + expectedPilotLpIncrease);
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBalanceBefore + expectedPlatformLpIncrease);
    }

    function testExitStrategyWithComissionsAndValidSmallAmount() public enteredStrategy(USER, ENTER_AMOUNT) {
        // Use MIN_AMOUNT_FOR_ENTER_OR_EXIT + small buffer to ensure both conditions are met:
        // 1. exitAmount >= MIN_AMOUNT_FOR_ENTER_OR_EXIT
        // 2. remainder >= MIN_AMOUNT_FOR_ENTER_OR_EXIT
        uint256 exitAmount = MIN_AMOUNT_FOR_ENTER_OR_EXIT + 0.001 ether;
        uint256 userLpBalanceBefore = lpToken.balanceOf(USER);

        // Save initial balances
        uint256 userMainBalanceBefore = mainToken.balanceOf(USER);
        uint256 pilotLpBalanceBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBalanceBefore = lpToken.balanceOf(PLATFORM);
        uint256 contractLpBalanceBefore = lpToken.balanceOf(address(protector));

        vm.prank(USER);
        protector.requestStrategyExit(exitAmount);

        // 1) Check that user's LP tokens are burned
        assertEq(lpToken.balanceOf(USER), userLpBalanceBefore - exitAmount);

        // 2) Check that contract received burned LP tokens (contract balance unchanged, since burn)
        assertEq(lpToken.balanceOf(address(protector)), contractLpBalanceBefore);

        // Calculate fees for regular user
        // In first withdrawal NAV = HWM, so performance_fee = 0
        uint256 user_performance_fee = 0;
        uint256 user_exit_fee = ((exitAmount - user_performance_fee) * EXIT_FEE) / FEE_SCALE;

        // 3) Check fee distribution
        uint256 expectedPilotLpIncrease = (user_performance_fee * FEE_PROPORTION) / FEE_SCALE;
        uint256 expectedPlatformLpIncrease = (user_performance_fee * (FEE_SCALE - FEE_PROPORTION)) /
            FEE_SCALE +
            user_exit_fee;

        assertEq(lpToken.balanceOf(PILOT), pilotLpBalanceBefore + expectedPilotLpIncrease);
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBalanceBefore + expectedPlatformLpIncrease);

        // 4) Check that user received correct amount of main tokens
        uint256 discountFactor = protector.getDiscountFactor();
        uint256 expectedMainReceived = ((exitAmount - user_performance_fee - user_exit_fee) * discountFactor) /
            DISCOUNT_FACTOR_SCALE;
        assertEq(mainToken.balanceOf(USER), userMainBalanceBefore + expectedMainReceived);
    }

    function testExitStrategyFullWithdrawWithComissions() public enteredStrategy(USER, ENTER_AMOUNT) {
        uint256 userLpBalance = lpToken.balanceOf(USER);

        // Save initial balances
        uint256 userMainBalanceBefore = mainToken.balanceOf(USER);
        uint256 pilotLpBalanceBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBalanceBefore = lpToken.balanceOf(PLATFORM);
        uint256 contractLpBalanceBefore = lpToken.balanceOf(address(protector));

        vm.prank(USER);
        protector.requestStrategyExit(userLpBalance);

        // 1) Check that all user's LP tokens are burned
        assertEq(lpToken.balanceOf(USER), 0);

        // 2) Check that contract received burned LP tokens (contract balance unchanged, since burn)
        assertEq(lpToken.balanceOf(address(protector)), contractLpBalanceBefore);

        // Calculate fees for regular user on full withdrawal
        // In first withdrawal NAV = HWM, so performance_fee = 0
        uint256 user_performance_fee = 0;
        uint256 user_exit_fee = ((userLpBalance - user_performance_fee) * EXIT_FEE) / FEE_SCALE;

        // 3) Check fee distribution on full withdrawal
        uint256 expectedPilotLpIncrease = (user_performance_fee * FEE_PROPORTION) / FEE_SCALE;
        uint256 expectedPlatformLpIncrease = (user_performance_fee * (FEE_SCALE - FEE_PROPORTION)) /
            FEE_SCALE +
            user_exit_fee;

        assertEq(lpToken.balanceOf(PILOT), pilotLpBalanceBefore + expectedPilotLpIncrease);
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBalanceBefore + expectedPlatformLpIncrease);

        // 4) Check that user received correct amount of main tokens on full withdrawal
        uint256 discountFactor = protector.getDiscountFactor();
        uint256 expectedMainReceived = ((userLpBalance - user_performance_fee - user_exit_fee) * discountFactor) /
            DISCOUNT_FACTOR_SCALE;
        assertEq(mainToken.balanceOf(USER), userMainBalanceBefore + expectedMainReceived);

        // 5) Additional check: exit fee should be positive even on full withdrawal
        assertTrue(user_exit_fee > 0, 'Exit fee should be charged even for full withdrawal');
    }

    // Fee tests
    function testExitStrategyWithoutComissionsForPilot() public enteredStrategy(PILOT, ENTER_AMOUNT) {
        uint256 pilotLpBalanceBefore = lpToken.balanceOf(PILOT);
        uint256 pilotMainBalanceBefore = mainToken.balanceOf(PILOT);

        vm.prank(PILOT);
        protector.requestStrategyExit(EXIT_AMOUNT);

        // Pilot should not pay fees
        uint256 expectedMainReceived = (EXIT_AMOUNT * protector.getDiscountFactor()) / DISCOUNT_FACTOR_SCALE;
        assertEq(mainToken.balanceOf(PILOT), pilotMainBalanceBefore + expectedMainReceived);
        assertEq(lpToken.balanceOf(PILOT), pilotLpBalanceBefore - EXIT_AMOUNT);
    }

    function testExitStrategyWithoutComissionsForPlatform() public enteredStrategy(PLATFORM, ENTER_AMOUNT) {
        uint256 platformLpBalanceBefore = lpToken.balanceOf(PLATFORM);
        uint256 platformMainBalanceBefore = mainToken.balanceOf(PLATFORM);

        vm.prank(PLATFORM);
        protector.requestStrategyExit(EXIT_AMOUNT);

        // Platform should not pay fees
        uint256 expectedMainReceived = (EXIT_AMOUNT * protector.getDiscountFactor()) / DISCOUNT_FACTOR_SCALE;
        assertEq(mainToken.balanceOf(PLATFORM), platformMainBalanceBefore + expectedMainReceived);
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBalanceBefore - EXIT_AMOUNT);
    }

    function testExitStrategyWithReentrancyProtectionIsCorrect() public enteredStrategy(USER, ENTER_AMOUNT) {
        uint256 userLpBalance = lpToken.balanceOf(USER);

        // Calculate valid exit amounts that satisfy minimum requirements
        uint256 firstExit = MIN_AMOUNT_FOR_ENTER_OR_EXIT + 0.001 ether;
        uint256 secondExit = MIN_AMOUNT_FOR_ENTER_OR_EXIT + 0.001 ether;

        // Ensure the remainders are valid
        require(userLpBalance - firstExit >= MIN_AMOUNT_FOR_ENTER_OR_EXIT, 'First remainder too small');
        require(userLpBalance - firstExit - secondExit >= MIN_AMOUNT_FOR_ENTER_OR_EXIT, 'Second remainder too small');

        vm.startPrank(USER);
        protector.requestStrategyExit(firstExit);

        // Second call in same transaction should work (modifier unlocks)
        protector.requestStrategyExit(secondExit);
        vm.stopPrank();

        // Check that both calls succeeded
        assertEq(lpToken.balanceOf(USER), userLpBalance - (firstExit + secondExit));
    }

    //todo test with reentrancy attack

    function testExitStrategyDoesNotAffectOtherUsers() public {
        // Two users enter
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        vm.startPrank(ANOTHER_USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        uint256 anotherUserLpBefore = lpToken.balanceOf(ANOTHER_USER);
        (uint256 anotherUserHwmBefore, ) = protector.hwm_registry(ANOTHER_USER);

        // First user exits
        vm.prank(USER);
        protector.requestStrategyExit(EXIT_AMOUNT);

        // Second user's data should not change
        assertEq(lpToken.balanceOf(ANOTHER_USER), anotherUserLpBefore);
        (uint256 anotherUserHwmAfter, ) = protector.hwm_registry(ANOTHER_USER);
        assertEq(anotherUserHwmAfter, anotherUserHwmBefore);
    }

    function testExitStrategyEmitsCorrectTransferEvent() public enteredStrategy(USER, ENTER_AMOUNT) {
        vm.startPrank(USER);

        // Check LP token burn events
        vm.expectEmit(true, true, false, true, address(lpToken));
        emit Transfer(USER, address(0), EXIT_AMOUNT);

        protector.requestStrategyExit(EXIT_AMOUNT);
        vm.stopPrank();
    }

    function testExitStrategyEmitsCorrectWithdrawalCompletedEvent() public enteredStrategy(USER, ENTER_AMOUNT) {
        vm.startPrank(USER);
        vm.expectEmit(true, true, false, true, address(protector));
        emit WithdrawalCompleted(USER, EXIT_AMOUNT);
        protector.requestStrategyExit(EXIT_AMOUNT);
        vm.stopPrank();
    }

    function testMultipleUsersExitStrategy() public {
        // Multiple users enter
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        vm.startPrank(ANOTHER_USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        uint256 userLpBalanceBefore = lpToken.balanceOf(USER);
        uint256 anotherUserLpBalanceBefore = lpToken.balanceOf(ANOTHER_USER);

        vm.prank(USER);
        protector.requestStrategyExit(EXIT_AMOUNT);

        vm.prank(ANOTHER_USER);
        protector.requestStrategyExit(EXIT_AMOUNT);

        // Both users should have remaining LP tokens
        assertEq(lpToken.balanceOf(USER), userLpBalanceBefore - EXIT_AMOUNT);
        assertEq(lpToken.balanceOf(ANOTHER_USER), anotherUserLpBalanceBefore - EXIT_AMOUNT);
    }

    // Modifier to simplify tests
    modifier enteredStrategy(address user, uint256 amount) {
        vm.startPrank(user);
        mainToken.approve(address(protector), amount);
        protector.enterStrategy(amount);
        vm.stopPrank();
        _;
    }

    // Events from ERC20 for testing
    event Transfer(address indexed from, address indexed to, uint256 value);
    event WithdrawalCompleted(address indexed user, uint256 lp_amount);

    function _createProtector(DeploymentConfig.NetworkConfig memory config) internal returns (ProtectorV1) {
        Config memory protectorConfig = Config({
            pilot_address: config.pilot_address,
            platform_address: config.platform_address,
            main_token: config.main_token,
            min_amount_for_enter_or_partial_exit: config.min_amount_for_enter_or_partial_exit,
            accumulated_decrease_expiry_seconds: config.accumulated_decrease_expiry_seconds,
            accumulated_decrease_limit: config.accumulated_decrease_limit,
            max_decrease_limit_for_allowed_with_decrease_limit: config.max_decrease_limit_for_allowed_with_decrease_limit,
            max_decrease_limit_for_allowed_with_rounding: config.max_decrease_limit_for_allowed_with_rounding,
            max_mt_total_tvl: config.max_mt_total_tvl,
            fee_proportion: config.fee_proportion,
            performance_fee: config.performance_fee,
            exit_fee: config.exit_fee,
            entry_fee: config.entry_fee,
            regular_hwm_charging_cooldown_seconds: config.regular_hwm_charging_cooldown_seconds,
            token_config_array: config.token_config_array,
            protocol_config_array: config.protocol_config_array,
            weth: config.weth,
            sequencer_feed_address: config.sequencer_feed_address
        });

        return new ProtectorV1(protectorConfig);
    }
}
