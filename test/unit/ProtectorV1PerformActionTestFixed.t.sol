// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { ProtectorV1, Config, ProtocolConfig, TokenAllowance, ProtocolAction } from '../../src/ProtectorV1.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { IAaveDataProvider } from '../../src/interfaces/IAaveDataProvider.sol';
import { INonfungiblePositionManager } from '../../src/external/interfaces/uniswap/INonfungiblePositionManager.sol';
import { DeploymentConfig } from '../../script/deploys/DeploymentConfig.sol';

contract ProtectorV1PerformActionTestFixed is Test {
    ProtectorV1 protector;
    LpToken lpToken;
    IERC20Extended mainToken;

    address PILOT = makeAddr('pilot');
    address PLATFORM = makeAddr('platform');
    address USER = makeAddr('user');

    uint256 constant START_BALANCE = 100 ether;

    // Token addresses from Arbitrum configuration
    address constant WETH = 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
    address constant USDC = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;
    address constant AAVE_DATA_PROVIDER_ADDRESS = 0x14496b405D62c24F91f04Cda1c69Dc526D56fDE5;

    // Protocol addresses (from DeploymentConfig)
    address NFPM; // NonfungiblePositionManager
    address AAVE_POOL; // Aave Pool
    address UNISWAP_V3_SWAP_ROUTER; // Uniswap V3 Swap Router
    IAaveDataProvider AAVE_DATA_PROVIDER; // Aave Data Provider

    function setUp() external {
        // Используем локальную сеть вместо форка для избежания EVM ошибок
        vm.createSelectFork('https://arb-mainnet.g.alchemy.com/v2/IOE9rhtVM99qpxvZkbl321s23Z1OvAhu');

        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getArbitrumMainnetConfig();
        config.pilot_address = PILOT;
        config.platform_address = PLATFORM;

        protector = _createProtector(config);

        lpToken = protector.LP_TOKEN();
        mainToken = protector.MAIN_TOKEN();

        // Get protocol addresses
        ProtocolConfig memory nfpmConfig = protector.getProtocol(0); // Uniswap V3 NFPM
        NFPM = nfpmConfig.protocol_address;

        ProtocolConfig memory aaveConfig = protector.getProtocol(1); // Aave Pool
        AAVE_POOL = aaveConfig.protocol_address;

        ProtocolConfig memory uniswapConfig = protector.getProtocol(2); // Uniswap V3 Swap Router
        UNISWAP_V3_SWAP_ROUTER = uniswapConfig.protocol_address;
        AAVE_DATA_PROVIDER = IAaveDataProvider(AAVE_DATA_PROVIDER_ADDRESS);

        deal(address(mainToken), USER, START_BALANCE);
        deal(address(mainToken), PILOT, START_BALANCE);
        deal(address(mainToken), PLATFORM, START_BALANCE);

        // Give tokens to contract for tests
        deal(WETH, address(protector), 10 ether);
        deal(USDC, address(protector), 10000 * 1e6); // 10k USDC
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

    function testSetupIsCorrect() public view {
        assertEq(protector.pilot_address(), PILOT);
        assertEq(protector.platform_address(), PLATFORM);
        assertEq(address(protector.MAIN_TOKEN()), address(mainToken));
        assertEq(address(protector.LP_TOKEN()), address(lpToken));
        assertTrue(NFPM != address(0));
        assertTrue(AAVE_POOL != address(0));
        assertTrue(UNISWAP_V3_SWAP_ROUTER != address(0));
    }

    // === HELPER FUNCTIONS ===

    /// @notice Helper function to call performMultipleActions with single action
    function _performAction(uint8 tokenIndex, uint8 protocolIndex, uint256 amount, bytes memory data) internal {
        // Создаем правильный формат данных для performMultipleActions
        // Первый байт - количество approve операций
        // Затем для каждой approve: 1 байт token index, 1 байт protocol index, 32 байта amount
        // Затем количество protocol операций и их calldata

        TokenAllowance[] memory tas = new TokenAllowance[](1);
        tas[0] = TokenAllowance(tokenIndex, protocolIndex, amount);
        ProtocolAction[] memory pas = new ProtocolAction[](1);
        pas[0] = ProtocolAction(1, data);

        protector.performMultipleActions(tas, pas);
    }

    /// @notice Get aToken, stableDebtToken, and variableDebtToken addresses for a given asset
    function getAaveTokenAddresses(
        address asset
    ) internal view returns (address aToken, address stableDebtToken, address variableDebtToken) {
        return AAVE_DATA_PROVIDER.getReserveTokensAddresses(asset);
    }

    // === BASIC performAction TESTS ===

    function testPerformAction_InvalidAddress() public {
        bytes memory data = abi.encodeWithSignature('someFunction()');

        vm.expectRevert();
        vm.prank(PILOT);
        _performAction(0, uint8(255), 0, data);
    }

    function testPerformAction_InvalidCallData() public {
        bytes memory emptyData = '';

        vm.expectRevert();
        vm.prank(PILOT);
        _performAction(0, 0, 0, emptyData);
    }

    function testPerformAction_UnauthorizedCaller() public {
        bytes memory data = abi.encodeWithSignature('someFunction()');

        vm.expectRevert('Prohibited');
        vm.prank(USER);
        _performAction(0, 0, 0, data);
    }

    // === AAVE OPERATIONS TESTS ===

    function testPerformAction_AaveSupply() public {
        uint256 amount = 0.1 ether;

        // у стратегии должен быть WETH и апрув на пул Aave до вызова performMultipleActions
        deal(WETH, address(protector), amount);

        bytes memory supplyData = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            WETH,
            amount,
            address(protector),
            uint16(0)
        );

        TokenAllowance[] memory tas = new TokenAllowance[](1);
        tas[0] = TokenAllowance(0, 1, amount);
        ProtocolAction[] memory pas = new ProtocolAction[](1);
        pas[0] = ProtocolAction(1, supplyData);

        vm.prank(PILOT);
        protector.performMultipleActions(tas, pas);
    }

    function testPerformMultipleActions_AaveSupply() public {
        uint256 amount1 = 0.1 ether;
        uint256 amount2 = 1000000;

        // у стратегии должен быть WETH и апрув на пул Aave до вызова performMultipleActions
        deal(WETH, address(protector), amount1);
        deal(USDC, address(protector), amount2);

        bytes memory supplyData1 = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            WETH,
            amount1,
            address(protector),
            uint16(0)
        );

        bytes memory supplyData2 = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            USDC,
            amount2,
            address(protector),
            uint16(0)
        );

        // Создаем правильный формат данных для performMultipleActions
        TokenAllowance[] memory tas = new TokenAllowance[](2);
        tas[0] = TokenAllowance(0, 1, amount1);
        tas[1] = TokenAllowance(1, 1, amount2);
        ProtocolAction[] memory pas = new ProtocolAction[](2);
        pas[0] = ProtocolAction(1, supplyData1);
        pas[1] = ProtocolAction(1, supplyData2);

        vm.prank(PILOT);
        protector.performMultipleActions(tas, pas);
    }

    function testPerformAction_AaveBorrow() public {
        uint256 amount1 = 0.1 ether;
        uint256 amount2 = 10000;

        // у стратегии должен быть WETH и апрув на пул Aave до вызова performMultipleActions
        deal(WETH, address(protector), amount1);
        deal(USDC, address(protector), amount2);

        bytes memory supplyData = abi.encodeWithSignature(
            'supply(address,uint256,address,uint16)',
            WETH,
            amount1,
            address(protector),
            uint16(0)
        );

        bytes memory borrowData = abi.encodeWithSignature(
            'borrow(address,uint256,uint256,uint16,address)',
            USDC,
            amount2,
            2, // interestRateMode: 2 = variable rate
            0, // referralCode: 0 = no referral
            address(protector) // onBehalfOf: borrow on behalf of protector
        );

        TokenAllowance[] memory tas = new TokenAllowance[](2);
        tas[0] = TokenAllowance(0, 1, amount1);
        tas[1] = TokenAllowance(1, 1, amount2);
        ProtocolAction[] memory pas = new ProtocolAction[](2);
        pas[0] = ProtocolAction(1, supplyData);
        pas[1] = ProtocolAction(1, borrowData);

        vm.prank(PILOT);
        protector.performMultipleActions(tas, pas);
    }
}
