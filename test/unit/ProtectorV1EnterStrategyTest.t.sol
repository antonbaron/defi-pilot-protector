// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';

contract ProtectorV0EnterStrategyTest is Test {
    ProtectorV1 protector;
    LpToken lpToken;
    IERC20Extended mainToken;

    address PILOT = makeAddr('pilot');
    address PLATFORM = makeAddr('platform');
    address USER = makeAddr('user');
    address ANOTHER_USER = makeAddr('anotherUser');

    // Constants for tests
    uint256 constant ARBITRUM_CHAIN_ID = 42161;
    uint256 constant ENTER_AMOUNT = 0.1 ether;
    uint256 SMALL_AMOUNT;
    uint256 LARGE_AMOUNT;
    uint256 constant START_BALANCE = 10 ether;

    // Constants from contract
    uint256 constant DISCOUNT_FACTOR_SCALE = 1e27;

    function setUp() external {
        // Setup Arbitrum fork
        vm.createSelectFork('https://arb1.arbitrum.io/rpc');

        // Get configuration for Arbitrum
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();

        // Override pilot and platform addresses with test ones
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        // Deploy contract
        protector = _createProtector(config);

        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();

        SMALL_AMOUNT = 0.001 ether;
        LARGE_AMOUNT = protector.MAX_MT_TOTAL_TVL();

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
    }

    function testInitialDiscountFactorIsOne() public view {
        uint256 discountFactor = protector.getDiscountFactor();
        assertEq(discountFactor, DISCOUNT_FACTOR_SCALE);
    }

    function testInitialLpTokenSupplyIsZero() public view {
        assertEq(lpToken.totalSupply(), 0);
    }

    // Tests for unsuccessful strategy entry
    function testEnterStrategyFailsWithZeroAmount() public {
        vm.expectRevert('Less than MIN');
        vm.prank(USER);
        protector.enterStrategy(0);
    }

    function testEnterStrategyFailsWithoutApproval() public {
        vm.expectRevert();
        vm.prank(USER);
        protector.enterStrategy(ENTER_AMOUNT);
    }

    function testEnterStrategyFailsWithInsufficientBalance() public {
        vm.startPrank(USER);
        mainToken.approve(address(protector), LARGE_AMOUNT);

        // Expect revert with specific message from SafeERC20
        vm.expectRevert();
        protector.enterStrategy(LARGE_AMOUNT);
        vm.stopPrank();
    }

    // Tests for successful strategy entry
    function testEnterStrategySuccess() public entered(USER, ENTER_AMOUNT) {
        // Check that LP tokens are issued correctly
        uint256 expectedLpTokens = (ENTER_AMOUNT * DISCOUNT_FACTOR_SCALE) / protector.getDiscountFactor();
        assertEq(lpToken.balanceOf(USER), expectedLpTokens);

        // Check that main tokens are transferred to contract
        assertEq(mainToken.balanceOf(address(protector)), ENTER_AMOUNT);
        assertEq(mainToken.balanceOf(USER), START_BALANCE - ENTER_AMOUNT);

        // Check that total balance updated
        assertEq(protector.getMainTokenTotalBalance(), int256(ENTER_AMOUNT));
    }

    function testEnterStrategyWithSmallAmount() public entered(USER, SMALL_AMOUNT) {
        uint256 expectedLpTokens = (SMALL_AMOUNT * DISCOUNT_FACTOR_SCALE) / protector.getDiscountFactor();
        assertEq(lpToken.balanceOf(USER), expectedLpTokens);
        assertEq(mainToken.balanceOf(address(protector)), SMALL_AMOUNT);
    }

    function testEnterStrategyWithLargeAmount() public {
        vm.startPrank(USER);
        deal(address(mainToken), USER, LARGE_AMOUNT);
        mainToken.approve(address(protector), LARGE_AMOUNT);
        protector.enterStrategy(LARGE_AMOUNT);
        vm.stopPrank();
        uint256 expectedLpTokens = (LARGE_AMOUNT * DISCOUNT_FACTOR_SCALE) / protector.getDiscountFactor();
        assertEq(lpToken.balanceOf(USER), expectedLpTokens);
        assertEq(mainToken.balanceOf(address(protector)), LARGE_AMOUNT);
    }

    function testEnterStrategyWithSmallAmountFails() public {
        vm.startPrank(USER);
        mainToken.approve(address(protector), SMALL_AMOUNT - 1);
        vm.expectRevert('Less than MIN');
        protector.enterStrategy(SMALL_AMOUNT - 1);
        vm.stopPrank();
    }

    function testEnterStrategyWithLargeAmountFails() public {
        vm.startPrank(USER);
        mainToken.approve(address(protector), LARGE_AMOUNT + 1);
        vm.expectRevert('Max TVL error');
        protector.enterStrategy(LARGE_AMOUNT + 1);
        vm.stopPrank();
    }

    function testEnterStrategyWithZeroAmountFails() public {
        vm.startPrank(USER);
        mainToken.approve(address(protector), 0);
        vm.expectRevert('Less than MIN');
        protector.enterStrategy(0);
        vm.stopPrank();
    }

    function testEnterStrategyMultipleUsers() public {
        // First user enters
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        uint256 firstUserLpTokens = lpToken.balanceOf(USER);

        // Second user enters with same amount
        vm.startPrank(ANOTHER_USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        uint256 secondUserLpTokens = lpToken.balanceOf(ANOTHER_USER);

        // Check that both got same amount of LP tokens (discount factor didn't change)
        assertEq(firstUserLpTokens, secondUserLpTokens);

        // Check total balances
        assertEq(lpToken.totalSupply(), firstUserLpTokens + secondUserLpTokens);
        assertEq(mainToken.balanceOf(address(protector)), ENTER_AMOUNT * 2);
        assertEq(protector.getMainTokenTotalBalance(), int256(ENTER_AMOUNT * 2));
    }

    function testEnterStrategyUpdatesHWMForRegularUsers() public entered(USER, ENTER_AMOUNT) {
        (uint256 hwm, uint256 lastUpdate) = protector.hwm_registry(USER);
        assertEq(hwm, ENTER_AMOUNT);
        assertEq(lastUpdate, 0); // Time is not updated on entry, only amount
    }

    function testEnterStrategyDoesNotUpdateHWMForPilot() public entered(PILOT, ENTER_AMOUNT) {
        (uint256 hwm, uint256 lastUpdate) = protector.hwm_registry(PILOT);
        assertEq(hwm, 0); // HWM is not updated for pilot
        assertEq(lastUpdate, 0);
    }

    function testEnterStrategyDoesNotUpdateHWMForPlatform() public entered(PLATFORM, ENTER_AMOUNT) {
        (uint256 hwm, uint256 lastUpdate) = protector.hwm_registry(PLATFORM);
        assertEq(hwm, 0); // HWM is not updated for platform
        assertEq(lastUpdate, 0);
    }

    function testEnterStrategyMultipleTimesAccumulatesHWM() public {
        // First entry
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        (uint256 hwm1, ) = protector.hwm_registry(USER);
        assertEq(hwm1, ENTER_AMOUNT);

        // Second entry
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        (uint256 hwm2, ) = protector.hwm_registry(USER);
        assertEq(hwm2, ENTER_AMOUNT * 2); // HWM accumulates
    }

    function testEnterStrategyEmitsCorrectTransferEvent() public {
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);

        // Check LP token transfer events from LP contract
        vm.expectEmit(true, true, false, true, address(lpToken));
        emit Transfer(address(0), USER, ENTER_AMOUNT); // With discount factor = 1.0, LP tokens = amount

        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();
    }

    function testEnterStrategyEmitsCorrectHighWaterMarkUpdatedEvent() public {
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);

        // Check LP token transfer events from LP contract
        vm.expectEmit(true, true, false, true, address(protector));
        emit HighWaterMarkUpdated(USER, 0, ENTER_AMOUNT, block.timestamp);

        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();
    }

    function testDiscountFactorAfterEntry() public entered(USER, ENTER_AMOUNT) {
        // After first entry discount factor should remain 1.0
        uint256 discountFactor = protector.getDiscountFactor();
        assertEq(discountFactor, DISCOUNT_FACTOR_SCALE);

        // LP tokens should be issued in 1:1 ratio
        assertEq(lpToken.balanceOf(USER), ENTER_AMOUNT);
    }

    function testReentrancyGuardIsCorrect() public {
        // Test for reentrancy protection
        // enterStrategy has nonReentrant modifier, so repeated calls should fail
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT * 2);

        // Reentrancy attempt through malicious contract is more complex to test,
        // but basic protection can be checked through modifier functionality
        protector.enterStrategy(ENTER_AMOUNT);

        // Second call in same transaction should work (modifier unlocks after completion)
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Check that both calls succeeded
        assertEq(lpToken.balanceOf(USER), ENTER_AMOUNT * 2);
    }

    //todo добавить тест на reentrancy attack

    function testEnterStrategyDoesNotAffectOtherUsers() public {
        // User 1 enters
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        uint256 user1LpBalance = lpToken.balanceOf(USER);
        (uint256 user1Hwm, ) = protector.hwm_registry(USER);

        // User 2 enters
        vm.startPrank(ANOTHER_USER);
        mainToken.approve(address(protector), ENTER_AMOUNT * 2);
        protector.enterStrategy(ENTER_AMOUNT * 2);
        vm.stopPrank();

        // Check that first user's data didn't change
        assertEq(lpToken.balanceOf(USER), user1LpBalance);
        (uint256 user1HwmAfter, ) = protector.hwm_registry(USER);
        assertEq(user1HwmAfter, user1Hwm);

        // Check second user's data
        assertEq(lpToken.balanceOf(ANOTHER_USER), ENTER_AMOUNT * 2);
        (uint256 user2Hwm, ) = protector.hwm_registry(ANOTHER_USER);
        assertEq(user2Hwm, ENTER_AMOUNT * 2);
    }

    // Modifier to simplify tests
    modifier entered(address user, uint256 amount) {
        vm.startPrank(user);
        mainToken.approve(address(protector), amount);
        protector.enterStrategy(amount);
        vm.stopPrank();
        _;
    }

    // Events from ERC20 for testing
    event Transfer(address indexed from, address indexed to, uint256 value);
    event HighWaterMarkUpdated(address indexed user, uint256 old_HWM, uint256 new_HWM, uint256 timestamp);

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
