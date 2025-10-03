// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';
import { IChainlinkAggregator } from '../../src/interfaces/IChainlinkAggregator.sol';

contract ProtectorV1ExitStrategyAfterWaitingTest is Test {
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
    uint256 constant MIN_AMOUNT_FOR_ENTER_OR_EXIT = 0.001 ether; // From DeploymentConfig

    // Constants from contract
    uint256 constant DISCOUNT_FACTOR_SCALE = 1e27;
    uint256 constant FEE_SCALE = 100000;
    uint256 constant WITHDRAW_AFTER_WAITING_TIME = 1 days; // Updated to match contract

    // Fees from Arbitrum configuration (from DeploymentConfig)
    uint256 constant PERFORMANCE_FEE = 15000; // 15%
    uint256 constant EXIT_FEE = 10000; // 10%
    uint256 constant FEE_PROPORTION = 50000; // 50% to pilot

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
        vm.createSelectFork('https://arb1.arbitrum.io/rpc');
        _mockChainlinkFeeds();

        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        protector = _createProtector(config);

        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();

        deal(address(mainToken), USER, START_BALANCE);
        deal(address(mainToken), ANOTHER_USER, START_BALANCE);
        deal(address(mainToken), PILOT, START_BALANCE);
        deal(address(mainToken), PLATFORM, START_BALANCE);
    }

    modifier enteredStrategy(address user, uint256 amount) {
        vm.startPrank(user);
        mainToken.approve(address(protector), amount);
        protector.enterStrategy(amount);
        vm.stopPrank();
        _;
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
