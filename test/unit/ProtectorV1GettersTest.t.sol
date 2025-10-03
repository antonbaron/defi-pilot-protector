// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';

contract ProtectorV0GettersTest is Test {
    ProtectorV1 protector;
    LpToken lpToken;
    IERC20Extended mainToken;
    uint256 ENTER_AMOUNT = 10 ether;

    address PILOT = makeAddr('pilot');
    address PLATFORM = makeAddr('platform');
    address USER = makeAddr('user');

    uint256 constant START_BALANCE = 100 ether;

    // Token addresses from Arbitrum configuration
    address constant WETH = 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
    address constant USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;

    function setUp() external {
        vm.createSelectFork('https://arb1.arbitrum.io/rpc');

        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        protector = _createProtector(config);

        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();

        deal(address(mainToken), USER, START_BALANCE);
        deal(address(mainToken), PILOT, START_BALANCE);
        deal(address(mainToken), PLATFORM, START_BALANCE);
    }

    // === BASIC GETTERS TESTS ===

    function testGetter_LpToken() public view {
        LpToken returnedLpToken = protector.LP_TOKEN();
        assertEq(address(returnedLpToken), address(lpToken));
        assertTrue(address(returnedLpToken) != address(0));
    }

    function testGetter_MainToken() public view {
        IERC20Extended returnedMainToken = protector.MAIN_TOKEN();
        assertEq(address(returnedMainToken), address(mainToken));
        assertTrue(address(returnedMainToken) != address(0));
    }

    function testGetter_PlatformAddress() public view {
        address returnedPlatform = protector.platform_address();
        assertEq(returnedPlatform, PLATFORM);
        assertTrue(returnedPlatform != address(0));
    }

    function testGetter_PilotAddress() public view {
        address returnedPilot = protector.pilot_address();
        assertEq(returnedPilot, PILOT);
        assertTrue(returnedPilot != address(0));
    }

    // === IMMUTABLE VARIABLES TESTS ===

    function testImmutable_ExitFee() public view {
        uint256 fee = protector.EXIT_FEE();
        assertTrue(fee >= 0 && fee <= 10000); // Should be within 0-100%
        console.log('EXIT_FEE:', fee);
    }

    function testImmutable_MinPerformanceInterval() public view {
        uint256 interval = protector.REGULAR_HWM_CHARGING_COOLDOWN_SECONDS();
        assertTrue(interval > 0);
        console.log('REGULAR_HWM_CHARGING_COOLDOWN_SECONDS:', interval);
    }

    // === VIEW FUNCTIONS TESTS ===

    function testView_GetMainTokenTotalBalance() public {
        uint256 balance = uint256(protector.getMainTokenTotalBalance());
        assertTrue(balance >= 0);
        console.log('Initial total balance:', balance);

        // Add tokens and check that balance changed
        deal(address(mainToken), address(protector), 1 * 1e18);
        uint256 newBalance = uint256(protector.getMainTokenTotalBalance());
        assertEq(newBalance, balance + 1 * 1e18);
        console.log('Balance with main token:', newBalance);
    }

    function testView_GetDiscountFactor() public {
        uint256 discountFactor = protector.getDiscountFactor();
        assertEq(discountFactor, 1e27);
        console.log('Initial discount factor:', discountFactor);

        // After deposit discount factor should change
        vm.startPrank(USER);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        uint256 newDiscountFactor = protector.getDiscountFactor();
        assertEq(newDiscountFactor, 1e27);
        console.log('Discount factor after deposit:', newDiscountFactor);
    }

    function testView_GetDiscountFactor_ZeroSupply() public {
        // For new contract without LP tokens discount factor should be = DISCOUNT_FACTOR_SCALE
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();
        ProtectorV1 freshProtector = _createProtector(config);

        uint256 discountFactor = freshProtector.getDiscountFactor();
        assertEq(discountFactor, 1e27); // DISCOUNT_FACTOR_SCALE
        console.log('Fresh contract discount factor:', discountFactor);
    }

    // === MAPPINGS TESTS ===

    function testMapping_HwmRegistry() public {
        address user = USER;

        // Initially HWM should be 0
        (uint256 hwm, uint256 lastUpdate) = protector.hwm_registry(user);
        assertEq(hwm, 0);
        assertEq(lastUpdate, 0);

        // After deposit HWM should update
        vm.startPrank(user);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        (uint256 newHwm, uint256 newLastUpdate) = protector.hwm_registry(user);
        console.log('User HWM after deposit:', newHwm);
        console.log('User HWM last update:', newLastUpdate);

        assertEq(newHwm, ENTER_AMOUNT); // HWM should be set
        assertEq(newLastUpdate, 0); // On enterStrategy lastUpdate is not set
    }

    function testMapping_HwmRegistry_PilotPlatform() public {
        // For pilot and platform HWM should remain 0
        vm.startPrank(PILOT);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        vm.startPrank(PLATFORM);
        mainToken.approve(address(protector), ENTER_AMOUNT);
        protector.enterStrategy(ENTER_AMOUNT);
        vm.stopPrank();

        (uint256 pilotHwm, ) = protector.hwm_registry(PILOT);
        (uint256 platformHwm, ) = protector.hwm_registry(PLATFORM);

        console.log('Pilot HWM:', pilotHwm);
        console.log('Platform HWM:', platformHwm);

        // HWM for pilot and platform should remain 0
        assertEq(pilotHwm, 0);
        assertEq(platformHwm, 0);
    }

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
