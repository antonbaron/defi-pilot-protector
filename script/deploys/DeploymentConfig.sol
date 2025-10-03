// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { TokenConfig, ProtocolConfig } from '../../src/ProtectorV1.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { IProtocolReader } from '../../src/interfaces/IProtocolReader.sol';
import { IChainlinkAggregator } from '../../src/interfaces/IChainlinkAggregator.sol';

library DeploymentConfig {
    struct NetworkConfig {
        address pilot_address;
        address platform_address;
        IERC20Extended main_token;
        uint256 min_amount_for_enter_or_partial_exit;
        uint40 accumulated_decrease_expiry_seconds;
        uint256 accumulated_decrease_limit;
        uint256 max_decrease_limit_for_allowed_with_decrease_limit;
        uint256 max_decrease_limit_for_allowed_with_rounding;
        uint256 max_mt_total_tvl;
        uint256 fee_proportion;
        uint256 performance_fee;
        uint256 exit_fee;
        uint256 entry_fee;
        uint40 regular_hwm_charging_cooldown_seconds;
        TokenConfig[] token_config_array;
        ProtocolConfig[] protocol_config_array;
        IERC20Extended weth;
        IChainlinkAggregator sequencer_feed_address;
        string network_name;
    }

    // Configuration for Arbitrum Mainnet
    function getArbitrumMainnetConfig() internal view returns (NetworkConfig memory config) {
        config.network_name = 'Arbitrum Mainnet';

        // These addresses should be set via environment variables in deployment script
        config.pilot_address = 0xF238b357F0d97048866B0569b9cd101dF341c827; // Will be set in script
        config.platform_address = 0xF238b357F0d97048866B0569b9cd101dF341c827; // Will be set in script
        config.main_token = IERC20Extended(0x82aF49447D8a07e3bd95BD0d56f35241523fBab1); // WETH on Arbitrum

        // Инициализируем массив напрямую в storage
        config.token_config_array = new TokenConfig[](2);

        // // WBTC
        // config.token_config_array[0] = TokenConfig({
        //     token: IERC20Extended(0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f),
        //     token_decimals: IERC20Extended(0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f).decimals(),
        //     is_balance_holding_allowed: true,
        //     price_feed: IChainlinkAggregator(0xd0C7101eACbB49F3deCcCc166d238410D6D46d57), // ETH/USD on Arbitrum
        //     heartbeat_interval_minutes: 1 days / 60,
        //     feed_decimals: IChainlinkAggregator(0xd0C7101eACbB49F3deCcCc166d238410D6D46d57).decimals(),
        //     is_usd_denominated: true
        // });

        // WETH
        config.token_config_array[0] = TokenConfig({
            token: IERC20Extended(0x82aF49447D8a07e3bd95BD0d56f35241523fBab1),
            token_decimals: IERC20Extended(0x82aF49447D8a07e3bd95BD0d56f35241523fBab1).decimals(),
            is_balance_holding_allowed: true,
            price_feed: IChainlinkAggregator(0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612), // WETH/USD on Arbitrum
            heartbeat_interval_minutes: 1 days / 60,
            feed_decimals: IChainlinkAggregator(0x639Fe6ab55C921f74e7fac1ee960C0B6293ba612).decimals(),
            is_usd_denominated: true
        });

        // USDC
        config.token_config_array[1] = TokenConfig({
            token: IERC20Extended(0xaf88d065e77c8cC2239327C5EDb3A432268e5831),
            token_decimals: IERC20Extended(0xaf88d065e77c8cC2239327C5EDb3A432268e5831).decimals(),
            is_balance_holding_allowed: true,
            price_feed: IChainlinkAggregator(0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3), // USDC/USD on Arbitrum
            heartbeat_interval_minutes: 1 days / 60,
            feed_decimals: IChainlinkAggregator(0x50834F3163758fcC1Df9973b6e91f0F0F0434aD3).decimals(),
            is_usd_denominated: true
        });

        config.weth = IERC20Extended(0x82aF49447D8a07e3bd95BD0d56f35241523fBab1); // WETH on Arbitrum
        config.sequencer_feed_address = IChainlinkAggregator(0xFdB631F5EE196F0ed6FAa767959853A9F217697D);

        config.protocol_config_array = new ProtocolConfig[](3);
        config.protocol_config_array[0] = ProtocolConfig({
            protocol_address: 0xC36442b4a4522E871399CD717aBDD847Ab11FE88, // NonfungiblePositionManager on Arbitrum
            reader: IProtocolReader(0x5E101d7e2F76e2f69223AFbadaB91ffc3f4e4c63),
            is_balance_holding_allowed: true
        });
        config.protocol_config_array[1] = ProtocolConfig({
            protocol_address: 0x794a61358D6845594F94dc1DB02A252b5b4814aD, // Aave Pool
            reader: IProtocolReader(0xe9f9031Af0b8BE45a3B496F67227A327d9d34624),
            is_balance_holding_allowed: true
        });
        config.protocol_config_array[2] = ProtocolConfig({
            protocol_address: 0x68b3465833fb72A70ecDF485E0e4C7bD8665Fc45, // uniswapv3 swap router
            reader: IProtocolReader(0x3e60a3c503D0ede92Ff0afcedd7a998242B070C8),
            is_balance_holding_allowed: false
        });

        config.min_amount_for_enter_or_partial_exit = 0.001 ether; // 0.001 ETH

        config.accumulated_decrease_expiry_seconds = 1 days;
        config.accumulated_decrease_limit = 500; // 5%

        config.fee_proportion = 5000; // 50%
        config.performance_fee = 1500; // 15%
        config.exit_fee = 1000; // 10%
        config.max_decrease_limit_for_allowed_with_decrease_limit = 200; // 2%
        config.max_decrease_limit_for_allowed_with_rounding = 10; // 0.1%
        config.max_mt_total_tvl = 100000 ether; // 100000 ETH
        config.regular_hwm_charging_cooldown_seconds = 30 days;
    }

    // Automatic configuration determination by chain ID
    function getConfigByChainId(uint256 chainId) internal view returns (NetworkConfig memory) {
        if (chainId == 42161) {
            return getArbitrumMainnetConfig();
        } else {
            revert('Unsupported chain ID');
        }
    }
}
