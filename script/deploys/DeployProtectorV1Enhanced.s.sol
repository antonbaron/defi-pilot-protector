// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Script, console } from 'forge-std/Script.sol';
import { ProtectorV1, Config } from '../../src/ProtectorV1.sol';
import { IERC20Extended } from '../../src/interfaces/IERC20Extended.sol';
import { IProtocolReader } from '../../src/interfaces/IProtocolReader.sol';
import { DeploymentConfig } from './DeploymentConfig.sol';

contract DeployProtectorV1Enhanced is Script {
    function run() external {
        uint256 deployer_private_key = vm.envUint('PRIVATE_KEY');

        // Get configuration for current network
        DeploymentConfig.NetworkConfig memory config = DeploymentConfig.getConfigByChainId(block.chainid);

        // Override addresses from environment variables if they are set
        address pilot_address = vm.envOr('PILOT_ADDRESS', config.pilot_address);
        address platform_address = vm.envOr('PLATFORM_ADDRESS', config.platform_address);

        // Check that addresses are set
        require(pilot_address != address(0), 'PILOT_ADDRESS must be set');
        require(platform_address != address(0), 'PLATFORM_ADDRESS must be set');
        require(config.main_token != IERC20Extended(address(0)), 'Main token address not configured');

        console.log('Deploying to network:', config.network_name);
        console.log('Chain ID:', block.chainid);
        console.log('Pilot Address:', pilot_address);
        console.log('Platform Address:', platform_address);
        console.log('Main Token:', address(config.main_token));
        console.log('Deployer:', vm.addr(deployer_private_key));

        vm.startBroadcast(deployer_private_key);

        // Deploy ProtectorV1 contract using new Config structure
        Config memory protectorConfig = Config({
            pilot_address: pilot_address,
            platform_address: platform_address,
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

        ProtectorV1 protector = new ProtectorV1(protectorConfig);

        console.log('\n=== DEPLOYMENT RESULTS ===');
        console.log('ProtectorV1 deployed to:', address(protector));
        console.log('LP Token deployed to:', address(protector.LP_TOKEN()));
        console.log('Main Token:', address(protector.MAIN_TOKEN()));
        console.log('Pilot Address:', protector.pilot_address());
        console.log('Platform Address:', protector.platform_address());

        // Output token information
        console.log('\n=== TOKEN INFO ===');
        for (uint256 i = 0; i < config.token_config_array.length; i++) {
            console.log('Token', i, ':', address(config.token_config_array[i].token));
            console.log('  Price Feed:', address(config.token_config_array[i].price_feed));
            console.log('  Is USD Feed:', config.token_config_array[i].is_usd_denominated);
        }

        vm.stopBroadcast();

        // Verify deployment success
        _verifyDeployment(protector);

        // Save addresses to file
        _saveDeploymentInfo(protector, config.network_name);
    }

    function _verifyDeployment(ProtectorV1 protector) internal view {
        require(address(protector) != address(0), 'ProtectorV1 deployment failed');
        require(address(protector.LP_TOKEN()) != address(0), 'LP Token deployment failed');
        require(address(protector.MAIN_TOKEN()) != address(0), 'Main token not set');
        require(protector.pilot_address() != address(0), 'Pilot address not set');
        require(protector.platform_address() != address(0), 'Platform address not set');

        console.log('SUCCESS: Deployment verification passed');
    }

    function _saveDeploymentInfo(ProtectorV1 protector, string memory networkName) internal {
        string memory deploymentInfo = string(
            abi.encodePacked(
                'Network: ',
                networkName,
                '\n',
                'ProtectorV1: ',
                vm.toString(address(protector)),
                '\n',
                'LP Token: ',
                vm.toString(address(protector.LP_TOKEN())),
                '\n',
                'Main Token: ',
                vm.toString(address(protector.MAIN_TOKEN())),
                '\n',
                'Pilot Address: ',
                vm.toString(protector.pilot_address()),
                '\n',
                'Platform Address: ',
                vm.toString(protector.platform_address()),
                '\n'
            )
        );

        string memory filename = string(abi.encodePacked('deployments/', networkName, '.txt'));
        vm.writeFile(filename, deploymentInfo);

        console.log('SUCCESS: Deployment info saved to:', filename);
    }
}
