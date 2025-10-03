// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Script, console } from 'forge-std/Script.sol';
import { StrategyFollower } from '../../src/calcContract.sol';

contract DeployTestCalc is Script {
    function run() external {
        uint256 deployer_private_key = vm.envUint('PRIVATE_KEY');

        // Get Aave Data Provider address from environment or use default
        address aave_data_provider = 0x794a61358D6845594F94dc1DB02A252b5b4814aD;
        address weth = 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
        address usdc = 0xaf88d065e77c8cC2239327C5EDb3A432268e5831;
        address wbtc = 0x2f2a2543B76A4166549F7aaB2e75Bef0aefC5B0f;

        vm.startBroadcast(deployer_private_key);

        // Deploy StrategyFollower contract
        StrategyFollower strategy_follower = new StrategyFollower(aave_data_provider, weth, usdc, wbtc);

        console.log('\n=== DEPLOYMENT RESULTS ===');
        console.log('StrategyFollower deployed to:', address(strategy_follower));

        vm.stopBroadcast();

        // Verify deployment success
        _verifyDeployment(strategy_follower);

        // Save address to file
        _saveDeploymentInfo(strategy_follower, block.chainid);
    }

    function _verifyDeployment(StrategyFollower strategy_follower) internal view {
        require(address(strategy_follower) != address(0), 'StrategyFollower deployment failed');
        require(address(strategy_follower.AAVE_DATA_PROVIDER()) != address(0), 'Aave Data Provider not set');

        console.log('SUCCESS: Deployment verification passed');
    }

    function _saveDeploymentInfo(StrategyFollower strategy_follower, uint256 chainId) internal {
        string memory network_name = _getNetworkName(chainId);

        string memory deployment_info = string(
            abi.encodePacked(
                'Network: ',
                network_name,
                '\n',
                'StrategyFollower: ',
                vm.toString(address(strategy_follower)),
                '\n'
            )
        );

        string memory filename = string(abi.encodePacked('deployments/', network_name, '-StrategyFollower.txt'));
        vm.writeFile(filename, deployment_info);

        console.log('SUCCESS: Deployment info saved to:', filename);
    }

    function _getNetworkName(uint256 chainId) internal pure returns (string memory) {
        if (chainId == 8453) {
            return 'Base-Mainnet';
        } else if (chainId == 84532) {
            return 'Base-Sepolia';
        } else if (chainId == 42161) {
            return 'Arbitrum-Mainnet';
        } else if (chainId == 31337) {
            return 'Local-Anvil';
        } else {
            return 'Unknown';
        }
    }
}
