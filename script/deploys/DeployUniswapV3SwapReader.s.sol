// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Script, console } from 'forge-std/Script.sol';
import { UniswapV3SwapReader } from '../../src/protocolReaders/uniswapV3SwapReader.sol';

contract DeployUniswapV3SwapReader is Script {
    function run() external {
        uint256 deployer_private_key = vm.envUint('PRIVATE_KEY');

        console.log('Deploying UniswapV3SwapReader...');
        console.log('Chain ID:', block.chainid);
        console.log('Deployer:', vm.addr(deployer_private_key));

        vm.startBroadcast(deployer_private_key);

        // Deploy UniswapV3SwapReader contract
        UniswapV3SwapReader swap_reader = new UniswapV3SwapReader();

        console.log('\n=== DEPLOYMENT RESULTS ===');
        console.log('UniswapV3SwapReader deployed to:', address(swap_reader));

        vm.stopBroadcast();

        // Verify deployment success
        _verifyDeployment(swap_reader);

        // Save address to file
        _saveDeploymentInfo(swap_reader, block.chainid);
    }

    function _verifyDeployment(UniswapV3SwapReader swap_reader) internal pure {
        require(address(swap_reader) != address(0), 'UniswapV3SwapReader deployment failed');

        console.log('SUCCESS: Deployment verification passed');
    }

    function _saveDeploymentInfo(UniswapV3SwapReader swap_reader, uint256 chainId) internal {
        string memory network_name = _getNetworkName(chainId);

        string memory deployment_info = string(
            abi.encodePacked(
                'Network: ',
                network_name,
                '\n',
                'UniswapV3SwapReader: ',
                vm.toString(address(swap_reader)),
                '\n'
            )
        );

        string memory filename = string(abi.encodePacked('deployments/', network_name, '-UniswapV3SwapReader.txt'));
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
