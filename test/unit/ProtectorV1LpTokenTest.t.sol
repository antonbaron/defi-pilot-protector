// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import { Test, console } from 'forge-std/Test.sol';
import { LpToken } from '../../src/LpToken.sol';
import { IERC20 } from '@openzeppelin/contracts/token/ERC20/IERC20.sol';

contract ProtectorV0LpTokenTest is Test {
    LpToken lpToken;

    address OWNER = makeAddr('owner');
    address USER1 = makeAddr('user1');
    address USER2 = makeAddr('user2');
    address USER3 = makeAddr('user3');

    // Test constants
    string constant TOKEN_NAME = 'DefiPilot LP Token';
    string constant TOKEN_SYMBOL = 'DFPLP';
    uint8 constant TOKEN_DECIMALS = 18;
    uint256 constant INITIAL_SUPPLY = 1000000 * 10 ** 18;

    function setUp() external {
        // Deploy LP token with test owner
        lpToken = new LpToken(TOKEN_NAME, TOKEN_SYMBOL, TOKEN_DECIMALS, OWNER);
    }

    // === CONSTRUCTOR AND INITIALIZATION TESTS ===

    function testConstructor_Initialization() public view {
        assertEq(lpToken.name(), TOKEN_NAME);
        assertEq(lpToken.symbol(), TOKEN_SYMBOL);
        assertEq(lpToken.decimals(), TOKEN_DECIMALS);
        assertEq(lpToken.owner(), OWNER);
        assertEq(lpToken.totalSupply(), 0); // Initial supply = 0
    }

    function testConstructor_ZeroAddressOwner() public {
        // In new OpenZeppelin version zero address may be invalid owner
        vm.expectRevert(); // Expect any validation error
        new LpToken('Test', 'TEST', 18, address(0));
    }

    function testConstructor_ZeroDecimals() public {
        // Check operation with 0 decimals
        LpToken zeroDecimalsToken = new LpToken('Test', 'TEST', 0, OWNER);
        assertEq(zeroDecimalsToken.decimals(), 0);
    }

    function testConstructor_MaxDecimals() public {
        // Check operation with maximum decimals
        LpToken maxDecimalsToken = new LpToken('Test', 'TEST', 255, OWNER);
        assertEq(maxDecimalsToken.decimals(), 255);
    }

    // === MINT FUNCTION TESTS ===

    function testMint_ByOwner() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY);
    }

    function testMint_ByOwner_MultipleTimes() public {
        vm.startPrank(OWNER);

        lpToken.mint(USER1, INITIAL_SUPPLY / 2);
        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);

        lpToken.mint(USER1, INITIAL_SUPPLY / 2);
        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY);

        lpToken.mint(USER2, INITIAL_SUPPLY);
        assertEq(lpToken.balanceOf(USER2), INITIAL_SUPPLY);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY * 2);

        vm.stopPrank();
    }

    function testMint_ByOwner_ZeroAmount() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, 0);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), 0);
        assertEq(lpToken.totalSupply(), 0);
    }

    function testMint_ByOwner_MaxUint256() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, type(uint256).max);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), type(uint256).max);
        assertEq(lpToken.totalSupply(), type(uint256).max);
    }

    function testMint_ByNonOwner_Reverts() public {
        vm.startPrank(USER1);
        vm.expectRevert(); // Expect any authorization error
        lpToken.mint(USER2, INITIAL_SUPPLY);
        vm.stopPrank();
    }

    function testMint_ToZeroAddress() public {
        vm.startPrank(OWNER);
        // ERC20 should not allow mint to zero address
        vm.expectRevert(); // Expect any address validation error
        lpToken.mint(address(0), INITIAL_SUPPLY);
        vm.stopPrank();
    }

    // === BURN FUNCTION TESTS ===

    function testBurn_ByOwner() public {
        // First mint tokens
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);

        // Now burn
        lpToken.burnFrom(USER1, INITIAL_SUPPLY / 2);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY / 2);
    }

    function testBurn_ByOwner_MultipleTimes() public {
        vm.startPrank(OWNER);

        // Mint
        lpToken.mint(USER1, INITIAL_SUPPLY);

        // Burn partially multiple times
        lpToken.burnFrom(USER1, INITIAL_SUPPLY / 4);
        assertEq(lpToken.balanceOf(USER1), (INITIAL_SUPPLY * 3) / 4);

        lpToken.burnFrom(USER1, INITIAL_SUPPLY / 4);
        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);

        // Burn all remaining
        lpToken.burnFrom(USER1, INITIAL_SUPPLY / 2);
        assertEq(lpToken.balanceOf(USER1), 0);
        assertEq(lpToken.totalSupply(), 0);

        vm.stopPrank();
    }

    function testBurn_ByOwner_ZeroAmount() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        lpToken.burnFrom(USER1, 0);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY);
    }

    function testBurn_ByNonOwner_Reverts() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(USER2);
        vm.expectRevert(); // Expect any authorization error
        lpToken.burnFrom(USER1, INITIAL_SUPPLY);
        vm.stopPrank();
    }

    function testBurn_MoreThanBalance_Reverts() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);

        vm.expectRevert(); // Expect any insufficient balance error
        lpToken.burnFrom(USER1, INITIAL_SUPPLY + 1);
        vm.stopPrank();
    }

    function testBurn_FromZeroAddress_Reverts() public {
        vm.startPrank(OWNER);
        vm.expectRevert(); // Expect any address validation error
        lpToken.burnFrom(address(0), INITIAL_SUPPLY);
        vm.stopPrank();
    }

    function testBurn_WithoutMintFirst() public {
        vm.startPrank(OWNER);
        vm.expectRevert(); // Expect any insufficient balance error
        lpToken.burnFrom(USER1, 1);
        vm.stopPrank();
    }

    // === DECIMALS TESTS ===

    function testDecimals_CustomValue() public view {
        assertEq(lpToken.decimals(), TOKEN_DECIMALS);
    }

    function testDecimals_OverrideWorks() public {
        // Create token with different decimals
        LpToken customToken = new LpToken('Test', 'TEST', 6, OWNER);
        assertEq(customToken.decimals(), 6);

        LpToken anotherToken = new LpToken('Test2', 'TEST2', 9, OWNER);
        assertEq(anotherToken.decimals(), 9);
    }

    // === TRANSFER TESTS (DISABLED) ===

    function testTransfer_Disabled() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(USER1);
        vm.expectRevert('Transfers are disabled');
        lpToken.transfer(USER2, INITIAL_SUPPLY / 2);
        vm.stopPrank();
    }

    function testTransfer_ByOwner_StillDisabled() public {
        vm.startPrank(OWNER);
        lpToken.mint(OWNER, INITIAL_SUPPLY);

        vm.expectRevert('Transfers are disabled');
        lpToken.transfer(USER1, INITIAL_SUPPLY / 2);
        vm.stopPrank();
    }

    function testTransfer_ZeroAmount_StillDisabled() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(USER1);
        vm.expectRevert('Transfers are disabled');
        lpToken.transfer(USER2, 0);
        vm.stopPrank();
    }

    // === TRANSFERFROM TESTS (OWNER ONLY) ===

    function testTransferFrom_ByOwner() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);

        // First need to approve
        vm.startPrank(USER1);
        lpToken.approve(OWNER, INITIAL_SUPPLY / 2);
        vm.stopPrank();

        // Now owner can transferFrom
        vm.startPrank(OWNER);
        bool success = lpToken.transferFrom(USER1, USER2, INITIAL_SUPPLY / 2);
        vm.stopPrank();

        assertTrue(success);
        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);
        assertEq(lpToken.balanceOf(USER2), INITIAL_SUPPLY / 2);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY);
    }

    function testTransferFrom_ByNonOwner_Reverts() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(USER1);
        lpToken.approve(USER2, INITIAL_SUPPLY / 2);
        vm.stopPrank();

        vm.startPrank(USER2);
        vm.expectRevert(); // Expect any authorization error
        lpToken.transferFrom(USER1, USER3, INITIAL_SUPPLY / 2);
        vm.stopPrank();
    }

    function testTransferFrom_WithoutApproval_Reverts() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(OWNER);
        vm.expectRevert(); // Expect any insufficient allowance error
        lpToken.transferFrom(USER1, USER2, INITIAL_SUPPLY / 2);
        vm.stopPrank();
    }

    function testTransferFrom_InsufficientBalance_Reverts() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY / 2);

        vm.startPrank(USER1);
        lpToken.approve(OWNER, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(OWNER);
        vm.expectRevert(); // Expect any insufficient balance error
        lpToken.transferFrom(USER1, USER2, INITIAL_SUPPLY);
        vm.stopPrank();
    }

    // === APPROVE AND ALLOWANCE TESTS ===

    function testApprove_AndAllowance() public {
        vm.startPrank(USER1);
        bool success = lpToken.approve(USER2, INITIAL_SUPPLY);
        vm.stopPrank();

        assertTrue(success);
        assertEq(lpToken.allowance(USER1, USER2), INITIAL_SUPPLY);
    }

    function testApprove_ZeroAmount() public {
        vm.startPrank(USER1);
        lpToken.approve(USER2, INITIAL_SUPPLY);
        lpToken.approve(USER2, 0);
        vm.stopPrank();

        assertEq(lpToken.allowance(USER1, USER2), 0);
    }

    function testApprove_UpdateAllowance() public {
        vm.startPrank(USER1);

        lpToken.approve(USER2, INITIAL_SUPPLY / 2);
        assertEq(lpToken.allowance(USER1, USER2), INITIAL_SUPPLY / 2);

        lpToken.approve(USER2, INITIAL_SUPPLY);
        assertEq(lpToken.allowance(USER1, USER2), INITIAL_SUPPLY);

        vm.stopPrank();
    }

    // === BALANCEOF AND TOTALSUPPLY TESTS ===

    function testBalanceOf_AndTotalSupply() public {
        assertEq(lpToken.balanceOf(USER1), 0);
        assertEq(lpToken.totalSupply(), 0);

        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY / 2);
        lpToken.mint(USER2, INITIAL_SUPPLY / 2);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);
        assertEq(lpToken.balanceOf(USER2), INITIAL_SUPPLY / 2);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY);

        vm.startPrank(OWNER);
        lpToken.burnFrom(USER1, INITIAL_SUPPLY / 4);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 4);
        assertEq(lpToken.totalSupply(), (INITIAL_SUPPLY * 3) / 4);
    }

    function testBalanceOf_ZeroAddress() public view {
        assertEq(lpToken.balanceOf(address(0)), 0);
    }

    // === ERC20 EVENTS TESTS ===

    function testMint_EmitsTransferEvent() public {
        vm.startPrank(OWNER);

        vm.expectEmit(true, true, false, true, address(lpToken));
        emit Transfer(address(0), USER1, INITIAL_SUPPLY);

        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();
    }

    function testBurn_EmitsTransferEvent() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);

        vm.expectEmit(true, true, false, true, address(lpToken));
        emit Transfer(USER1, address(0), INITIAL_SUPPLY);

        lpToken.burnFrom(USER1, INITIAL_SUPPLY);
        vm.stopPrank();
    }

    function testTransferFrom_EmitsTransferEvent() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);

        vm.startPrank(USER1);
        lpToken.approve(OWNER, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(OWNER);
        vm.expectEmit(true, true, false, true, address(lpToken));
        emit Transfer(USER1, USER2, INITIAL_SUPPLY / 2);

        lpToken.transferFrom(USER1, USER2, INITIAL_SUPPLY / 2);
        vm.stopPrank();
    }

    // === EDGE CASES TESTS ===

    function testMultipleUsers_Interactions() public {
        vm.startPrank(OWNER);

        // Mint to different users
        lpToken.mint(USER1, INITIAL_SUPPLY);
        lpToken.mint(USER2, INITIAL_SUPPLY * 2);
        lpToken.mint(USER3, INITIAL_SUPPLY / 2);

        uint256 expectedTotal = INITIAL_SUPPLY + INITIAL_SUPPLY * 2 + INITIAL_SUPPLY / 2;
        assertEq(lpToken.totalSupply(), expectedTotal);

        // Burn from different users
        lpToken.burnFrom(USER1, INITIAL_SUPPLY / 2);
        lpToken.burnFrom(USER2, INITIAL_SUPPLY);
        lpToken.burnFrom(USER3, INITIAL_SUPPLY / 4);

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);
        assertEq(lpToken.balanceOf(USER2), INITIAL_SUPPLY);
        assertEq(lpToken.balanceOf(USER3), INITIAL_SUPPLY / 4);

        uint256 expectedRemaining = expectedTotal - INITIAL_SUPPLY / 2 - INITIAL_SUPPLY - INITIAL_SUPPLY / 4;
        assertEq(lpToken.totalSupply(), expectedRemaining);

        vm.stopPrank();
    }

    function testOwnerTransferOwnership() public {
        vm.startPrank(OWNER);
        lpToken.transferOwnership(USER1);
        vm.stopPrank();

        assertEq(lpToken.owner(), USER1);

        // Old owner can no longer mint
        vm.startPrank(OWNER);
        vm.expectRevert(); // Expect any authorization error
        lpToken.mint(USER2, INITIAL_SUPPLY);
        vm.stopPrank();

        // New owner can mint
        vm.startPrank(USER1);
        lpToken.mint(USER2, INITIAL_SUPPLY);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER2), INITIAL_SUPPLY);
    }

    function testRenounceOwnership() public {
        vm.startPrank(OWNER);
        lpToken.renounceOwnership();
        vm.stopPrank();

        assertEq(lpToken.owner(), address(0));

        // No one can mint anymore
        vm.startPrank(OWNER);
        vm.expectRevert(); // Expect any authorization error
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        vm.startPrank(USER1);
        vm.expectRevert(); // Expect any authorization error
        lpToken.mint(USER2, INITIAL_SUPPLY);
        vm.stopPrank();
    }

    // === IERC20 COMPATIBILITY TESTS ===

    function testIERC20_InterfaceCompliance() public view {
        // Check that contract implements all necessary IERC20 functions
        require(lpToken.totalSupply() >= 0);
        require(lpToken.balanceOf(OWNER) >= 0);
        require(lpToken.allowance(OWNER, USER1) >= 0);
        require(bytes(lpToken.name()).length > 0);
        require(bytes(lpToken.symbol()).length > 0);
        require(lpToken.decimals() >= 0 && lpToken.decimals() <= 255);
    }

    function testERC20Burnable_InterfaceCompliance() public {
        vm.startPrank(OWNER);
        lpToken.mint(USER1, INITIAL_SUPPLY);
        vm.stopPrank();

        // Check that burn works
        vm.startPrank(USER1);
        lpToken.burn(INITIAL_SUPPLY / 2);
        vm.stopPrank();

        assertEq(lpToken.balanceOf(USER1), INITIAL_SUPPLY / 2);
        assertEq(lpToken.totalSupply(), INITIAL_SUPPLY / 2);
    }

    // === EVENTS ===
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
}
