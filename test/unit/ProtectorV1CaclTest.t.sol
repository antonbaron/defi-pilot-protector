// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config, TokenAllowance, ProtocolAction, TokenConfig } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';
import { StrategyFollower } from '../../src/calcContract.sol';
import { IStrategyFollowingContract } from '../../src/interfaces/IStrategyFollowingContract.sol';
import { IChainlinkAggregator } from '../../src/interfaces/IChainlinkAggregator.sol';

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

    address constant WETH = 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
    address constant USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;
    address constant WBTC = 0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f;
    address constant CALC_CONTRACT = 0x7f8eD0869Bc0a099fc46713F893f17E8369B66F9;
    address constant CALC_CONTRACT_BROKEN = 0x3D87313801BB97b1EdCd0fc8945AC53Ba01eeA64;

    function setUp() external {
        // Setup Arbitrum fork
        vm.createSelectFork('https://arb-mainnet.g.alchemy.com/v2/IOE9rhtVM99qpxvZkbl321s23Z1OvAhu');

        // Get configuration for Arbitrum
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();

        // Override pilot and platform addresses with test ones
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        config.token_config_array = new TokenConfig[](3);

        // WBTC
        config.token_config_array[0] = TokenConfig({
            token: IERC20Extended(0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f),
            token_decimals: IERC20Extended(0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f).decimals(),
            is_balance_holding_allowed: true,
            price_feed: IChainlinkAggregator(0xd0C7101eACbB49F3deCcCc166d238410D6D46d57), // ETH/USD on Arbitrum
            heartbeat_interval_minutes: 1 days / 60,
            feed_decimals: IChainlinkAggregator(0xd0C7101eACbB49F3deCcCc166d238410D6D46d57).decimals(),
            is_usd_denominated: true
        });

        // WETH
        config.token_config_array[1] = TokenConfig({
            token: IERC20Extended(0x82aF49447D8a07e3bd95BD0d56f35241523fBab1),
            token_decimals: IERC20Extended(0x82aF49447D8a07e3bd95BD0d56f35241523fBab1).decimals(),
            is_balance_holding_allowed: true,
            price_feed: IChainlinkAggregator(0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612), // WETH/USD on Arbitrum
            heartbeat_interval_minutes: 1 days / 60,
            feed_decimals: IChainlinkAggregator(0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612).decimals(),
            is_usd_denominated: true
        });

        // USDC
        config.token_config_array[2] = TokenConfig({
            token: IERC20Extended(0xaf88d065e77c8cC2239327C5EDb3A432268e5831),
            token_decimals: IERC20Extended(0xaf88d065e77c8cC2239327C5EDb3A432268e5831).decimals(),
            is_balance_holding_allowed: true,
            price_feed: IChainlinkAggregator(0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3), // USDC/USD on Arbitrum
            heartbeat_interval_minutes: 1 days / 60,
            feed_decimals: IChainlinkAggregator(0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3).decimals(),
            is_usd_denominated: true
        });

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

    function testPerformMultipleActions_WithCalcContract() public {
        uint256 amountToSupply = 0.1 ether;
        uint256 amountToTest = 1e6;
        uint256 amountToBorrow = 1e6 * 300;

        console.log('wethBalanceOfProtector', mainToken.balanceOf(address(protector)));

        // у стратегии должен быть WETH и апрув на пул Aave до вызова performMultipleActions
        deal(WETH, address(protector), amountToSupply);

        console.log('wethBalanceOfProtector after deal', mainToken.balanceOf(address(protector)));

        bytes memory supplyData = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            WETH,
            amountToSupply,
            address(protector),
            uint16(0)
        );

        TokenAllowance[] memory tas = new TokenAllowance[](1);
        tas[0] = TokenAllowance(1, 1, amountToSupply);
        ProtocolAction[] memory pas = new ProtocolAction[](1);
        pas[0] = ProtocolAction(1, supplyData);

        vm.prank(PILOT);
        protector.performMultipleActions(tas, pas);

        console.log('wethBalanceOfProtector after performMultipleActions', mainToken.balanceOf(address(protector)));

        bytes memory borrowData = abi.encodeWithSignature(
            'borrow(address,uint256,uint256,uint16,address)',
            USDC,
            amountToBorrow,
            2, // interestRateMode: 2 = variable rate
            0, // referralCode: 0 = no referral
            address(protector) // onBehalfOf: borrow on behalf of protector
        );

        tas = new TokenAllowance[](0);
        pas = new ProtocolAction[](1);
        vm.prank(PILOT);
        pas[0] = ProtocolAction(1, borrowData);

        protector.performMultipleActions(tas, pas);

        console.log(
            'wethBalanceOfProtector after performMultipleActions 2',
            IERC20Extended(USDC).balanceOf(address(protector))
        );

        deal(WBTC, address(protector), amountToTest);

        uint256 gasStart = gasleft();
        vm.prank(PILOT);
        protector.updateStrategyDataAndFollowingContract(
            IStrategyFollowingContract(CALC_CONTRACT),
            address(0),
            bytes(''),
            amountToTest
        );
        uint256 gasUsed = gasStart - gasleft();
        console.log('Gas used:', gasUsed);

        uint256 balanceOfWETH = mainToken.balanceOf(address(protector));
        console.log('balanceOfWETH', balanceOfWETH);

        uint256 balanceOfUSDC = IERC20Extended(USDC).balanceOf(address(protector));
        console.log('balanceOfUSDC', balanceOfUSDC);
    }

    function testPerformMultipleActions_WithCaclAttack() public {
        uint256 amountToSupply = 0.1 ether;
        uint256 amountToTest = 1e6;
        uint256 amountToBorrow = 1e6 * 300;

        deal(WETH, address(protector), amountToSupply);

        console.log('wethBalanceOfProtector', mainToken.balanceOf(address(protector)));

        // у стратегии должен быть WETH и апрув на пул Aave до вызова performMultipleActions

        console.log('wethBalanceOfProtector after deal', mainToken.balanceOf(address(protector)));

        bytes memory supplyData = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            WETH,
            amountToSupply,
            address(protector),
            uint16(0)
        );

        TokenAllowance[] memory tas = new TokenAllowance[](1);
        tas[0] = TokenAllowance(1, 1, amountToSupply);
        ProtocolAction[] memory pas = new ProtocolAction[](1);
        pas[0] = ProtocolAction(1, supplyData);

        vm.prank(PILOT);
        protector.performMultipleActions(tas, pas);

        console.log('wethBalanceOfProtector after performMultipleActions', mainToken.balanceOf(address(protector)));

        bytes memory borrowData = abi.encodeWithSignature(
            'borrow(address,uint256,uint256,uint16,address)',
            USDC,
            amountToBorrow,
            2, // interestRateMode: 2 = variable rate
            0, // referralCode: 0 = no referral
            address(protector) // onBehalfOf: borrow on behalf of protector
        );

        tas = new TokenAllowance[](0);
        pas = new ProtocolAction[](1);
        vm.prank(PILOT);
        pas[0] = ProtocolAction(1, borrowData);

        protector.performMultipleActions(tas, pas);

        console.log(
            'wethBalanceOfProtector after performMultipleActions 2',
            IERC20Extended(USDC).balanceOf(address(protector))
        );

        deal(WBTC, address(protector), amountToTest);

        uint256 BTCBalanceBefore = IERC20Extended(WBTC).balanceOf(address(protector));
        uint256 WETHBalanceBefore = IERC20Extended(WETH).balanceOf(address(protector));
        uint256 USDCBalanceBefore = IERC20Extended(USDC).balanceOf(address(protector));

        uint256 gasStart = gasleft();
        vm.prank(PILOT);
        vm.expectRevert();
        protector.updateStrategyDataAndFollowingContract(
            IStrategyFollowingContract(CALC_CONTRACT_BROKEN),
            address(0),
            bytes(''),
            amountToTest
        );
        uint256 gasUsed = gasStart - gasleft();
        console.log('Gas used:', gasUsed);

        uint256 BTCBalanceAfter = IERC20Extended(WBTC).balanceOf(address(protector));
        uint256 WETHBalanceAfter = IERC20Extended(WETH).balanceOf(address(protector));
        uint256 USDCBalanceAfter = IERC20Extended(USDC).balanceOf(address(protector));

        vm.assertEq(BTCBalanceAfter, BTCBalanceBefore);
        vm.assertEq(WETHBalanceAfter, WETHBalanceBefore);
        vm.assertEq(USDCBalanceAfter, USDCBalanceBefore);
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
