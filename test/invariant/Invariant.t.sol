// SPDX-License-Identifier: MIT
pragma solidity ^0.8.30;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { StdInvariant } from 'forge-std/StdInvariant.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';
import { Handler } from './Handler.t.sol';

struct UserHighWaterMark {
    /// @notice Highest recorded portfolio value of a user in main token
    uint256 highest_water_mark;
    /// @notice Timestamp of the last HWM update
    uint256 last_update_timestamp;
}

contract Invariant is StdInvariant, Test {
    ProtectorV1 invariantTestingContract;
    LpToken lpToken;
    IERC20Extended mainToken;
    Handler handler;
    address PILOT = makeAddr('pilot');
    address PLATFORM = makeAddr('platform');
    address USER = makeAddr('user');
    address ANOTHER_USER = makeAddr('anotherUser');

    // Test constants
    uint256 constant ARBITRUM_CHAIN_ID = 42161;
    uint256 constant ENTER_AMOUNT = 1 ether;
    uint256 constant SMALL_AMOUNT = 0.001 ether;
    uint256 constant LARGE_AMOUNT = 100 ether;
    uint256 constant START_BALANCE = 10 ether;

    // Constants from the contract
    uint256 constant DISCOUNT_FACTOR_SCALE = 1e27;

    function setUp() public {
        // Set up Arbitrum fork
        vm.createSelectFork('https://arb1.arbitrum.io/rpc');

        // Get network config for Arbitrum
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();

        // Override pilot and platform addresses with test addresses
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        // Deploy contract under test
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

        invariantTestingContract = new ProtectorV1(protectorConfig);

        lpToken = invariantTestingContract.LP_TOKEN();
        mainToken = invariantTestingContract.MAIN_TOKEN();

        // Provide users with tokens for testing
        deal(address(mainToken), USER, START_BALANCE);
        deal(address(mainToken), ANOTHER_USER, START_BALANCE);
        deal(address(mainToken), PILOT, START_BALANCE);
        deal(address(mainToken), PLATFORM, START_BALANCE);

        // Approve the contract to spend tokens
        vm.prank(USER);
        mainToken.approve(address(invariantTestingContract), type(uint256).max);
        vm.prank(ANOTHER_USER);
        mainToken.approve(address(invariantTestingContract), type(uint256).max);
        vm.prank(PILOT);
        mainToken.approve(address(invariantTestingContract), type(uint256).max);
        vm.prank(PLATFORM);
        mainToken.approve(address(invariantTestingContract), type(uint256).max);

        handler = new Handler(invariantTestingContract);

        // Fuzz enter via this invariant wrapper with bound argument
        bytes4[] memory selectors = new bytes4[](1);
        selectors[0] = handler.enterStrategy.selector;
        // selectors[1] = handler.requestStrategyExit.selector;
        targetSelector(FuzzSelector({ addr: address(handler), selectors: selectors }));
        targetContract(address(handler));

        // Restrict fuzzing to allowed senders
        targetSender(PILOT);
        targetSender(PLATFORM);
        targetSender(USER);
        targetSender(ANOTHER_USER);
    }

    function statefulFuzz_enterStrategy() public {
        assertEq(handler.actualLpTokensAmount(), handler.expectedLpTokensAmount());
    }
}
