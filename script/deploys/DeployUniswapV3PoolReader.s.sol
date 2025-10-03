// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Script, console } from 'forge-std/Script.sol';
import { UniswapV3PoolReader } from '../../src/protocolReaders/uniswapV3PoolReader.sol';

contract DeployUniswapReader is Script {
    function run() external {
        uint256 deployer_private_key = vm.envUint('PRIVATE_KEY');

        // Get Uniswap addresses from environment or use defaults
        address nonfungible_position_manager = vm.envOr('NONFUNGIBLE_POSITION_MANAGER', address(0));
        address uniswap_v3_factory = vm.envOr('UNISWAP_V3_FACTORY', address(0));

        // Set default addresses based on chain ID
        if (nonfungible_position_manager == address(0) || uniswap_v3_factory == address(0)) {
            if (block.chainid == 8453) {
                // Base Mainnet
                nonfungible_position_manager = 0x4f225937EDc33EFD6109c4ceF7b560B2D6401009;
                uniswap_v3_factory = 0x33128a8fC17869897dcE68Ed026d694621f6FDfD;
            } else if (block.chainid == 42161) {
                // Arbitrum Mainnet
                nonfungible_position_manager = 0xC36442b4a4522E871399CD717aBDD847Ab11FE88;
                uniswap_v3_factory = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
            } else {
                revert('Unsupported chain ID for Uniswap V3');
            }
        }

        console.log('Deploying UniswapReader...');
        console.log('Chain ID:', block.chainid);
        console.log('Nonfungible Position Manager:', nonfungible_position_manager);
        console.log('Uniswap V3 Factory:', uniswap_v3_factory);
        console.log('Deployer:', vm.addr(deployer_private_key));

        vm.startBroadcast(deployer_private_key);

        // Deploy UniswapReader contract
        UniswapV3PoolReader uniswap_reader = new UniswapV3PoolReader(nonfungible_position_manager, uniswap_v3_factory);

        console.log('\n=== DEPLOYMENT RESULTS ===');
        console.log('UniswapReader deployed to:', address(uniswap_reader));
        console.log('Nonfungible Position Manager:', address(uniswap_reader.NONFUNGIBLE_POSITION_MANAGER()));
        console.log('Uniswap V3 Factory:', address(uniswap_reader.UNISWAP_V3_FACTORY()));

        vm.stopBroadcast();

        // Verify deployment success
        _verifyDeployment(uniswap_reader);

        // Save address to file
        _saveDeploymentInfo(uniswap_reader, block.chainid);
    }

    function _verifyDeployment(UniswapV3PoolReader uniswap_reader) internal view {
        require(address(uniswap_reader) != address(0), 'UniswapReader deployment failed');
        require(
            address(uniswap_reader.NONFUNGIBLE_POSITION_MANAGER()) != address(0),
            'Nonfungible Position Manager not set'
        );
        require(address(uniswap_reader.UNISWAP_V3_FACTORY()) != address(0), 'Uniswap V3 Factory not set');

        console.log('SUCCESS: Deployment verification passed');
    }

    function _saveDeploymentInfo(UniswapV3PoolReader uniswap_reader, uint256 chainId) internal {
        string memory network_name = _getNetworkName(chainId);

        string memory deployment_info = string(
            abi.encodePacked(
                'Network: ',
                network_name,
                '\n',
                'UniswapV3PoolReader: ',
                vm.toString(address(uniswap_reader)),
                '\n',
                'Nonfungible Position Manager: ',
                vm.toString(address(uniswap_reader.NONFUNGIBLE_POSITION_MANAGER())),
                '\n',
                'Uniswap V3 Factory: ',
                vm.toString(address(uniswap_reader.UNISWAP_V3_FACTORY())),
                '\n'
            )
        );

        string memory filename = string(abi.encodePacked('deployments/', network_name, '-UniswapReader.txt'));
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
