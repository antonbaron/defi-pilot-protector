// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';
import { IChainlinkAggregator } from '../../src/interfaces/IChainlinkAggregator.sol';

contract ProtectorV0PerformanceFeesTest is Test {
    ProtectorV1 protector;
    LpToken lpToken;
    IERC20Extended mainToken;

    address PILOT = makeAddr('pilot');
    address PLATFORM = makeAddr('platform');
    address USER1 = makeAddr('user1');
    address USER2 = makeAddr('user2');
    address USER3 = makeAddr('user3');

    // Test constants
    uint256 constant ARBITRUM_CHAIN_ID = 42161;
    uint256 constant ENTER_AMOUNT = 10 ether;
    uint256 constant SMALL_AMOUNT = 0.001 ether;

    // Contract constants
    uint256 constant DISCOUNT_FACTOR_SCALE = 1e27;
    uint256 constant FEE_SCALE = 10000;
    uint256 constant PERFORMANCE_FEE = 1500; // 15%
    uint256 constant FEE_PROPORTION = 5000; // 50% to pilot
    uint256 constant REGULAR_HWM_CHARGING_COOLDOWN_SECONDS = 30 days;

    // Starting balances
    uint256 constant START_BALANCE = 100 ether;

    // Price feed addresses for mocking
    address constant WETH_PRICE_FEED = 0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612;
    address constant USDC_PRICE_FEED = 0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3;

    function _mockChainlinkFeeds() internal {
        // Mock WETH price feed
        vm.mockCall(
            WETH_PRICE_FEED,
            abi.encodeWithSelector(IChainlinkAggregator.latestRoundData.selector),
            abi.encode(uint80(1), int256(2000 * 10 ** 8), block.timestamp, block.timestamp, uint80(1))
        );
        vm.mockCall(WETH_PRICE_FEED, abi.encodeWithSelector(IChainlinkAggregator.decimals.selector), abi.encode(uint8(8)));

        // Mock USDC price feed
        vm.mockCall(
            USDC_PRICE_FEED,
            abi.encodeWithSelector(IChainlinkAggregator.latestRoundData.selector),
            abi.encode(uint80(1), int256(1 * 10 ** 8), block.timestamp, block.timestamp, uint80(1))
        );
        vm.mockCall(USDC_PRICE_FEED, abi.encodeWithSelector(IChainlinkAggregator.decimals.selector), abi.encode(uint8(8)));
    }

    function _updateMockChainlinkFeeds() internal {
        // Update WETH price feed mock with current timestamp
        vm.mockCall(
            WETH_PRICE_FEED,
            abi.encodeWithSelector(IChainlinkAggregator.latestRoundData.selector),
            abi.encode(uint80(1), int256(2000 * 10 ** 8), block.timestamp, block.timestamp, uint80(1))
        );

        // Update USDC price feed mock with current timestamp
        vm.mockCall(
            USDC_PRICE_FEED,
            abi.encodeWithSelector(IChainlinkAggregator.latestRoundData.selector),
            abi.encode(uint80(1), int256(1 * 10 ** 8), block.timestamp, block.timestamp, uint80(1))
        );
    }

    function setUp() external {
        // Set up Arbitrum fork
        vm.createSelectFork('https://arb1.arbitrum.io/rpc');

        // Mock Chainlink feeds to avoid stale data issues
        _mockChainlinkFeeds();

        // Get Arbitrum configuration
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();

        // Override pilot and platform addresses to test addresses
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        // Deploy contract
        protector = _createProtector(config);

        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();

        // Give users tokens for tests
        deal(address(mainToken), USER1, START_BALANCE);
        deal(address(mainToken), USER2, START_BALANCE);
        deal(address(mainToken), USER3, START_BALANCE);
        deal(address(mainToken), PILOT, START_BALANCE);
        deal(address(mainToken), PLATFORM, START_BALANCE);
    }

    // Basic setup verification tests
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

    function testSetupIsCorrect() public view {
        assertEq(protector.pilot_address(), PILOT);
        assertEq(protector.platform_address(), PLATFORM);
        assertEq(address(protector.MAIN_TOKEN()), address(mainToken));
        assertEq(address(protector.LP_TOKEN()), address(lpToken));
        assertEq(protector.PERFORMANCE_FEE(), PERFORMANCE_FEE);
        assertEq(protector.FEE_PROPORTION(), FEE_PROPORTION);
        assertEq(protector.REGULAR_HWM_CHARGING_COOLDOWN_SECONDS(), REGULAR_HWM_CHARGING_COOLDOWN_SECONDS);
    }

    // Tests for failed calculateMonthlyPerformanceFees calls
    function testCalculateMonthlyPerformanceFeesWithEmptyArray() public {
        address[] memory emptyArray = new address[](0);

        // Function should work with empty array without revert
        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(emptyArray);

        // Check that nothing changed
        assertEq(lpToken.balanceOf(PILOT), 0);
        assertEq(lpToken.balanceOf(PLATFORM), 0);
    }

    // Tests for successful calculateMonthlyPerformanceFees calls
    function testCalculateMonthlyPerformanceFeesWithNoProfit() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);
        uint256 userLpBefore = lpToken.balanceOf(USER1);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Nothing should change as NAV <= HWM
        assertEq(lpToken.balanceOf(PILOT), pilotLpBefore);
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBefore);
        assertEq(lpToken.balanceOf(USER1), userLpBefore);
    }

    function testCalculateMonthlyPerformanceFeesWithProfit() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit (increase contract balance 2x)
        uint256 contractBalanceBefore = mainToken.balanceOf(address(protector));
        deal(address(mainToken), address(protector), contractBalanceBefore * 2);
        uint256 contractBalanceAfter = mainToken.balanceOf(address(protector));

        console.log('Contract balance before profit:', contractBalanceBefore);
        console.log('Contract balance after profit:', contractBalanceAfter);

        // Calculate expected values
        uint256 userLpBalance = lpToken.balanceOf(USER1);
        uint256 totalLpSupply = lpToken.totalSupply();
        uint256 currentDiscountFactor = (contractBalanceAfter * DISCOUNT_FACTOR_SCALE) / totalLpSupply;

        console.log('User LP balance:', userLpBalance);
        console.log('Total LP supply:', totalLpSupply);
        console.log('Current discount factor:', currentDiscountFactor);

        // NAV = user_lp_balance * discount_factor / DISCOUNT_FACTOR_SCALE
        uint256 userNav = (userLpBalance * currentDiscountFactor) / DISCOUNT_FACTOR_SCALE;
        uint256 userHwm = ENTER_AMOUNT; // HWM was set to ENTER_AMOUNT on enter
        uint256 profit = userNav - userHwm;

        console.log('User NAV:', userNav);
        console.log('User HWM:', userHwm);
        console.log('Profit:', profit);

        // Performance fee calculation:
        // ((nav - hwm) * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) / (current_discount_factor * FEE_SCALE)
        uint256 expectedPerformanceFee = (profit * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) /
            (currentDiscountFactor * FEE_SCALE);

        console.log('Expected performance fee:', expectedPerformanceFee);

        // Fee distribution
        uint256 expectedPilotFee = (expectedPerformanceFee * FEE_PROPORTION) / FEE_SCALE;
        uint256 expectedPlatformFee = (expectedPerformanceFee * (FEE_SCALE - FEE_PROPORTION)) / FEE_SCALE;

        console.log('Expected pilot fee:', expectedPilotFee);
        console.log('Expected platform fee:', expectedPlatformFee);

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);
        uint256 userLpBefore = lpToken.balanceOf(USER1);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Exact checks
        assertEq(lpToken.balanceOf(PILOT), pilotLpBefore + expectedPilotFee, 'Pilot should receive exact fee amount');
        assertEq(
            lpToken.balanceOf(PLATFORM),
            platformLpBefore + expectedPlatformFee,
            'Platform should receive exact fee amount'
        );
        assertEq(
            lpToken.balanceOf(USER1),
            userLpBefore - expectedPerformanceFee,
            'User LP should decrease by exact fee amount'
        );
    }

    function testCalculateMonthlyPerformanceFeesMultipleUsers() public {
        // Several users enter strategy
        address[] memory users = new address[](2);
        users[0] = USER1;
        users[1] = USER2;

        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        vm.startPrank(USER2);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit (2x increase)
        uint256 contractBalanceBefore = mainToken.balanceOf(address(protector));
        deal(address(mainToken), address(protector), contractBalanceBefore * 2);

        uint256 totalLpSupply = lpToken.totalSupply();
        uint256 currentDiscountFactor = (contractBalanceBefore * 2 * DISCOUNT_FACTOR_SCALE) / totalLpSupply;

        // Each user has ENTER_AMOUNT LP tokens, each with NAV = ENTER_AMOUNT * 2 (due to 2x profit)
        uint256 profitPerUser = ENTER_AMOUNT; // NAV - HWM = 2*ENTER_AMOUNT - ENTER_AMOUNT
        uint256 performanceFeePerUser = (profitPerUser * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) /
            (currentDiscountFactor * FEE_SCALE);

        uint256 totalPerformanceFee = performanceFeePerUser * 2; // For 2 users

        uint256 expectedPilotFee = (totalPerformanceFee * FEE_PROPORTION) / FEE_SCALE;
        uint256 expectedPlatformFee = (totalPerformanceFee * (FEE_SCALE - FEE_PROPORTION)) / FEE_SCALE;

        console.log('Profit per user:', profitPerUser);
        console.log('Performance fee per user:', performanceFeePerUser);
        console.log('Total performance fee:', totalPerformanceFee);
        console.log('Expected pilot fee:', expectedPilotFee);
        console.log('Expected platform fee:', expectedPlatformFee);

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Exact checks
        assertEq(lpToken.balanceOf(PILOT), pilotLpBefore + expectedPilotFee, 'Pilot should receive exact fee amount');
        assertEq(
            lpToken.balanceOf(PLATFORM),
            platformLpBefore + expectedPlatformFee,
            'Platform should receive exact fee amount'
        );
    }

    function testCalculateMonthlyPerformanceFeesFeeDistribution() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit
        deal(address(mainToken), address(protector), mainToken.balanceOf(address(protector)) * 2);

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        uint256 pilotFee = lpToken.balanceOf(PILOT) - pilotLpBefore;
        uint256 platformFee = lpToken.balanceOf(PLATFORM) - platformLpBefore;

        // Check distribution according to FEE_PROPORTION
        uint256 totalFee = pilotFee + platformFee;
        uint256 expectedPilotFee = (totalFee * FEE_PROPORTION) / FEE_SCALE;

        assertEq(pilotFee, expectedPilotFee);
    }

    function testCalculateMonthlyPerformanceFeesHWMUpdate() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit
        deal(address(mainToken), address(protector), mainToken.balanceOf(address(protector)) * 2);

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 currentDiscountFactor = protector.getDiscountFactor();
        uint256 userLpBalance = lpToken.balanceOf(USER1);
        uint256 expectedNewHwm = (userLpBalance * currentDiscountFactor) / DISCOUNT_FACTOR_SCALE;

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Check that HWM updated to current NAV
        (uint256 newHwm, uint256 lastUpdate) = protector.hwm_registry(USER1);
        assertEq(newHwm, expectedNewHwm);
        assertEq(lastUpdate, block.timestamp);
    }

    function testCalculateMonthlyPerformanceFeesTimestampUpdate() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        address[] memory users = new address[](1);
        users[0] = USER1;

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Check that timestamp updated even without fee
        (, uint256 lastUpdate) = protector.hwm_registry(USER1);
        assertEq(lastUpdate, block.timestamp);
    }

    // Edge case tests
    function testCalculateMonthlyPerformanceFeesWithZeroLpBalance() public {
        address[] memory users = new address[](1);
        users[0] = USER1;

        // User never entered strategy (balance = 0)
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Nothing should change
        assertEq(lpToken.balanceOf(PILOT), pilotLpBefore);
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBefore);
    }

    //! known issue
    function testCalculateMonthlyPerformanceFeesWithVerySmallProfit() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Get LP balance before fee calculation
        uint256 userLpBefore = lpToken.balanceOf(USER1);

        // Simulate very small profit (1 wei)
        uint256 currentBalance = mainToken.balanceOf(address(protector));
        deal(address(mainToken), address(protector), currentBalance + 1 wei);

        address[] memory users = new address[](1);
        users[0] = USER1;

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Even with very small profit, timestamp should be updated
        // Fee may be 0 due to integer division rounding
        (, uint256 lastUpdate) = protector.hwm_registry(USER1);
        assertEq(lastUpdate, block.timestamp);

        // LP balance should not change (fee rounded to 0)
        assertEq(lpToken.balanceOf(USER1), userLpBefore);
    }

    function testCalculateMonthlyPerformanceFeesWithLargeProfit() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate large profit (10x)
        uint256 contractBalanceBefore = mainToken.balanceOf(address(protector));
        deal(address(mainToken), address(protector), contractBalanceBefore * 10);
        uint256 contractBalanceAfter = mainToken.balanceOf(address(protector));

        console.log('Contract balance before profit:', contractBalanceBefore);
        console.log('Contract balance after profit:', contractBalanceAfter);

        // Calculate expected values
        uint256 userLpBalance = lpToken.balanceOf(USER1);
        uint256 totalLpSupply = lpToken.totalSupply();
        uint256 currentDiscountFactor = (contractBalanceAfter * DISCOUNT_FACTOR_SCALE) / totalLpSupply;

        console.log('User LP balance:', userLpBalance);
        console.log('Total LP supply:', totalLpSupply);
        console.log('Current discount factor:', currentDiscountFactor);

        // NAV = user_lp_balance * discount_factor / DISCOUNT_FACTOR_SCALE
        uint256 userNav = (userLpBalance * currentDiscountFactor) / DISCOUNT_FACTOR_SCALE;
        uint256 userHwm = ENTER_AMOUNT; // HWM was set to ENTER_AMOUNT on enter
        uint256 profit = userNav - userHwm;

        console.log('User NAV:', userNav);
        console.log('User HWM:', userHwm);
        console.log('Profit:', profit);

        // Performance fee calculation:
        // ((nav - hwm) * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) / (current_discount_factor * FEE_SCALE)
        uint256 expectedPerformanceFee = (profit * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) /
            (currentDiscountFactor * FEE_SCALE);

        console.log('Expected performance fee:', expectedPerformanceFee);

        // Fee distribution
        uint256 expectedPilotFee = (expectedPerformanceFee * FEE_PROPORTION) / FEE_SCALE;
        uint256 expectedPlatformFee = (expectedPerformanceFee * (FEE_SCALE - FEE_PROPORTION)) / FEE_SCALE;

        console.log('Expected pilot fee:', expectedPilotFee);
        console.log('Expected platform fee:', expectedPlatformFee);

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);
        uint256 userLpBefore = lpToken.balanceOf(USER1);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Exact checks
        assertEq(lpToken.balanceOf(PILOT), pilotLpBefore + expectedPilotFee, 'Pilot should receive exact fee amount');
        assertEq(
            lpToken.balanceOf(PLATFORM),
            platformLpBefore + expectedPlatformFee,
            'Platform should receive exact fee amount'
        );
        assertEq(
            lpToken.balanceOf(USER1),
            userLpBefore - expectedPerformanceFee,
            'User LP should decrease by exact fee amount'
        );
    }

    function testCalculateMonthlyPerformanceFeesMaintainsLpTokenSupply() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit
        deal(address(mainToken), address(protector), mainToken.balanceOf(address(protector)) * 2);

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 totalSupplyBefore = lpToken.totalSupply();

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Total supply should remain unchanged (burned tokens from user = minted to pilot + platform)
        assertEq(lpToken.totalSupply(), totalSupplyBefore);
    }

    function testCalculateMonthlyPerformanceFeesWithPilotAndPlatform() public {
        // Pilot and platform enter strategy
        vm.startPrank(PILOT);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        vm.startPrank(PLATFORM);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit
        deal(address(mainToken), address(protector), mainToken.balanceOf(address(protector)) * 2);

        address[] memory users = new address[](2);
        users[0] = PILOT;
        users[1] = PLATFORM;

        uint256 pilotLpBefore = lpToken.balanceOf(PILOT);
        uint256 platformLpBefore = lpToken.balanceOf(PLATFORM);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Pilot and platform should not receive fees since their HWM is always 0
        assertEq(lpToken.balanceOf(PILOT), pilotLpBefore, 'Pilot should not receive fee');
        assertEq(lpToken.balanceOf(PLATFORM), platformLpBefore, 'Platform should not receive fee');
    }

    function testCalculateMonthlyPerformanceFeesWithMixedUsers() public {
        // Different user types: regular and pilot
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        vm.startPrank(PILOT);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Simulate profit
        deal(address(mainToken), address(protector), mainToken.balanceOf(address(protector)) * 2);

        address[] memory users = new address[](2);
        users[0] = USER1;
        users[1] = PILOT;

        uint256 totalSupplyBefore = lpToken.totalSupply();
        uint256 userLpBefore = lpToken.balanceOf(USER1);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        // Calculate expected fee for USER1 (before fee calculation)
        uint256 totalLpSupplyBefore = lpToken.totalSupply(); // Total supply before fees
        uint256 contractBalanceAfter = mainToken.balanceOf(address(protector));
        uint256 currentDiscountFactor = (contractBalanceAfter * DISCOUNT_FACTOR_SCALE) / totalLpSupplyBefore;
        uint256 userNav = (userLpBefore * currentDiscountFactor) / DISCOUNT_FACTOR_SCALE;
        uint256 userHwm = ENTER_AMOUNT;
        uint256 profit = userNav - userHwm;
        uint256 expectedPerformanceFee = (profit * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) /
            (currentDiscountFactor * FEE_SCALE);

        // Check that regular user paid exact fee
        assertEq(lpToken.balanceOf(USER1), userLpBefore - expectedPerformanceFee, 'USER1 should pay exact performance fee');

        // Check that total supply didn't change (burned tokens = minted fees)
        assertEq(lpToken.totalSupply(), totalSupplyBefore);

        // Check that timestamp updated for both users
        (, uint256 user1Timestamp) = protector.hwm_registry(USER1);
        (, uint256 pilotTimestamp) = protector.hwm_registry(PILOT);
        assertEq(user1Timestamp, block.timestamp);
        assertEq(pilotTimestamp, block.timestamp);
    }

    // Test mathematical correctness of fee calculation
    function testCalculateMonthlyPerformanceFeesMathematicalCorrectness() public {
        // User enters strategy
        vm.startPrank(USER1);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        // Minimum interval passes
        vm.warp(block.timestamp + REGULAR_HWM_CHARGING_COOLDOWN_SECONDS + 1);
        _updateMockChainlinkFeeds();

        // Precisely control profit
        uint256 originalBalance = mainToken.balanceOf(address(protector));
        uint256 newBalance = originalBalance * 2; // Double the balance
        deal(address(mainToken), address(protector), newBalance);

        address[] memory users = new address[](1);
        users[0] = USER1;

        uint256 currentDiscountFactor = protector.getDiscountFactor();
        uint256 userLpBalance = lpToken.balanceOf(USER1);
        uint256 hwm = ENTER_AMOUNT; // HWM was set on entry

        // Calculate expected fee manually
        uint256 nav = (userLpBalance * currentDiscountFactor) / DISCOUNT_FACTOR_SCALE;
        uint256 profit = nav - hwm;
        uint256 expectedFee = (profit * PERFORMANCE_FEE * DISCOUNT_FACTOR_SCALE) / currentDiscountFactor / FEE_SCALE;

        uint256 userLpBefore = lpToken.balanceOf(USER1);

        vm.prank(PILOT);
        protector.chargeRegularPerformanceFees(users);

        uint256 actualFee = userLpBefore - lpToken.balanceOf(USER1);

        // Check mathematical correctness
        assertEq(actualFee, expectedFee);
    }
}
