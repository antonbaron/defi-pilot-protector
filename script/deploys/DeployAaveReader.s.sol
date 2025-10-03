// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Script, console } from 'forge-std/Script.sol';
import { AaveReader } from '../../src/protocolReaders/aaveReader.sol';

contract DeployAaveReader is Script {
    function run() external {
        uint256 deployer_private_key = vm.envUint('PRIVATE_KEY');

        // Get Aave Data Provider address from environment or use default
        address aave_data_provider = vm.envOr('AAVE_DATA_PROVIDER', address(0));

        // Set default addresses based on chain ID
        if (aave_data_provider == address(0)) {
            if (block.chainid == 8453) {
                // Base Mainnet
                aave_data_provider = 0xC4Fcf9893072d61Cc2899C0054877Cb752587981;
            } else if (block.chainid == 42161) {
                // Arbitrum Mainnet
                aave_data_provider = 0x14496b405D62c24F91f04Cda1c69Dc526D56fDE5;
            } else {
                revert('Unsupported chain ID for Aave Data Provider');
            }
        }

        console.log('Deploying AaveReader...');
        console.log('Chain ID:', block.chainid);
        console.log('Aave Data Provider:', aave_data_provider);
        console.log('Deployer:', vm.addr(deployer_private_key));

        vm.startBroadcast(deployer_private_key);

        // Deploy AaveReader contract
        AaveReader aave_reader = new AaveReader(aave_data_provider);

        console.log('\n=== DEPLOYMENT RESULTS ===');
        console.log('AaveReader deployed to:', address(aave_reader));
        console.log('Aave Data Provider:', address(aave_reader.AAVE_DATA_PROVIDER()));

        vm.stopBroadcast();

        // Verify deployment success
        _verifyDeployment(aave_reader);

        // Save address to file
        _saveDeploymentInfo(aave_reader, block.chainid);
    }

    function _verifyDeployment(AaveReader aave_reader) internal view {
        require(address(aave_reader) != address(0), 'AaveReader deployment failed');
        require(address(aave_reader.AAVE_DATA_PROVIDER()) != address(0), 'Aave Data Provider not set');

        console.log('SUCCESS: Deployment verification passed');
    }

    function _saveDeploymentInfo(AaveReader aave_reader, uint256 chainId) internal {
        string memory network_name = _getNetworkName(chainId);

        string memory deployment_info = string(
            abi.encodePacked(
                'Network: ',
                network_name,
                '\n',
                'AaveReader: ',
                vm.toString(address(aave_reader)),
                '\n',
                'Aave Data Provider: ',
                vm.toString(address(aave_reader.AAVE_DATA_PROVIDER())),
                '\n'
            )
        );

        string memory filename = string(abi.encodePacked('deployments/', network_name, '-AaveReader.txt'));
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
