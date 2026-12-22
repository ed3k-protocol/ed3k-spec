// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../../../LICENSE.
pragma solidity ^0.8.24;

import {Base} from "./Base.sol";
import {CreditLedger} from "ledger/CreditLedger.sol";

/// A successor takes over the state of its predecessor (credit.md §6.10).
contract ImportTest is Base {
    CreditLedger N;
    uint256[5][] accounts;
    uint256[2][] counted;
    uint256[2][] stakes;
    uint256[3][] claims;

    function slots(address who) internal view returns (uint256[5] memory w) {
        w[0] = uint160(who);
        uint256 s = uint256(keccak256(abi.encode(who, uint256(0))));
        for (uint256 k = 0; k < 4; ++k) w[k + 1] = uint256(vm.load(address(L), bytes32(s + k)));
    }

    function args(bytes32 next, bool second) internal view returns (bytes memory) {
        uint256[5][] memory a = new uint256[5][](second ? 1 : accounts.length - 1);
        for (uint256 i = 0; i < a.length; ++i) a[i] = accounts[second ? accounts.length - 1 : i];
        return second
            ? abi.encode(next, a, counted, stakes, claims)
            : abi.encode(next, a, new uint256[2][](0), new uint256[2][](0), new uint256[3][](0));
    }

    function send(bytes memory a) internal returns (bool ok) {
        (ok,) = address(N).call(abi.encodePacked(CreditLedger.importState.selector, a));
    }

    function successor(bytes32 imports) internal returns (CreditLedger) {
        return new CreditLedger(ops, REWARD, STAKE_RATE, STAKE_DELAY, 10_000 * UNIT, licInit(), 0, 10_000, 4, 0, 10, imports);
    }

    /// alice earned and burned, bob was paid, carol is overdrawn, dave holds a claim
    function fill() internal {
        fund(alice, 500);
        fundKib(root2Pk, alice, 100 << 10);
        pay(alicePk, bob, uint64(50 * UNIT));
        fund(carol, 20);
        pay(carolPk, bob, uint64(30 * UNIT));
        vm.prank(alice);
        L.burnForStake(5 * UNIT, alice);
        vm.prank(alice);
        L.burnForStake(7 * UNIT, dave);
        vm.warp(block.timestamp + STAKE_DELAY);
        L.claimStake(1);

        address[5] memory who = [root, root2, alice, bob, carol];
        for (uint256 i = 0; i < 5; ++i) accounts.push(slots(who[i]));
        counted.push([uint256(uint160(alice)), uint160(root)]);
        counted.push([uint256(uint160(alice)), uint160(root2)]);
        counted.push([uint256(uint160(carol)), uint160(root)]);
        stakes.push([uint256(uint160(alice)), L.stakeToken().balanceOf(alice)]);
        (address to, uint64 at, uint256 amount) = L.stakeClaims(2);
        claims.push([uint256(2), uint160(to) | uint256(at) << 160, amount]);
    }

    function test_takesOverEverything() public {
        fill();
        bytes memory b2 = args(0, true);
        bytes memory b1 = args(keccak256(b2), false);
        N = successor(keccak256(b1));
        assertFalse(send(b2)); // out of order
        assertTrue(send(b1));
        assertFalse(send(b1)); // twice
        assertTrue(send(b2));
        assertEq(N.pendingImport(), 0);
        assertFalse(send(b2)); // open: never again

        address[5] memory who = [root, root2, alice, bob, carol];
        uint256 sum;
        for (uint256 i = 0; i < 5; ++i) {
            assertEq(abi.encode(N.accountOf(who[i])), abi.encode(L.accountOf(who[i])));
            sum += uint128(accounts[i][1]) + (accounts[i][1] >> 128);
        }
        assertGt(N.balanceOf(alice), 0);
        assertTrue(N.isOverdrawn(carol));
        assertEq(N.totalSupply(), L.totalSupply());
        assertEq(N.totalSupply(), sum);
        assertEq(N.stakeToken().balanceOf(alice), 5e18);
        assertEq(N.stakeToken().totalSupply(), L.stakeToken().totalSupply());
        assertEq(N.nextClaimId(), 3);
        N.claimStake(2); // its id and time stay
        assertEq(N.stakeToken().balanceOf(dave), 7e18);
    }

    function test_countedIssuersStayCounted() public {
        fill();
        bytes memory b2 = args(0, true);
        bytes memory b1 = args(keccak256(b2), false);
        N = successor(keccak256(b1));
        send(b1);
        send(b2);
        L = N;
        fund(alice, 1);
        assertEq(L.accountOf(alice).issuers, 2);
        fundKib(root3Pk, alice, 1024);
        assertEq(L.accountOf(alice).issuers, 3);
    }

    function test_closedUntilTheLastBatch() public {
        fill();
        bytes memory b2 = args(0, true);
        bytes memory b1 = args(keccak256(b2), false);
        N = successor(keccak256(b1));
        send(b1);
        L = N;
        CreditLedger.Receipt memory r = rc(root, bob, today(), 1024, 0);
        bytes memory s = sign(rootPk, r);
        vm.expectRevert(CreditLedger.NotReady.selector);
        this.settleOut(r, s);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.NotReady.selector);
        L.transfer(bob, UNIT);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.NotReady.selector);
        L.burnForStake(UNIT, alice);
        send(b2);
        this.settleOut(r, s);
        assertGt(L.balanceOf(bob), 0);
    }

    /// A ready claim waits too: between two batches it would differ from what is imported.
    function test_claimWaitsForTheLastBatch() public {
        fill();
        uint256[5][] memory none = new uint256[5][](0);
        bytes memory b2 = abi.encode(bytes32(0), accounts, counted, stakes, new uint256[3][](0));
        bytes memory b1 = abi.encode(keccak256(b2), none, new uint256[2][](0), new uint256[2][](0), claims);
        N = successor(keccak256(b1));
        assertTrue(send(b1));
        vm.expectRevert(CreditLedger.NotReady.selector);
        N.claimStake(2);
        assertTrue(send(b2));
        N.claimStake(2);
        assertEq(N.stakeToken().balanceOf(dave), 7e18);
    }

    /// Nobody can add to what was fixed at deployment, the operators included.
    function test_refusesOtherContent(uint256 amount) public {
        fill();
        bytes memory b2 = args(0, true);
        N = successor(keccak256(b2));
        stakes[0][1] = amount;
        bytes memory other = args(0, true);
        vm.assume(keccak256(other) != keccak256(b2));
        vm.prank(address(ops));
        assertFalse(send(other));
        assertFalse(send(abi.encodePacked(b2, uint8(0))));
        assertTrue(send(b2));
    }

    function test_noImportWithoutAHash() public {
        N = successor(0);
        assertFalse(send(args0()));
    }

    /// 60 accounts fit a block of 15M gas with room to spare.
    function test_gasPerAccount() public {
        fill();
        uint256[5][] memory a = new uint256[5][](60);
        for (uint256 i = 0; i < 60; ++i) {
            a[i] = accounts[2];
            a[i][0] = 0x1000 + i;
        }
        bytes memory b = abi.encode(bytes32(0), a, new uint256[2][](0), new uint256[2][](0), new uint256[3][](0));
        N = successor(keccak256(b));
        uint256 g = gasleft();
        assertTrue(send(b));
        assertLt(g - gasleft(), 8_000_000);
    }

    function settleOut(CreditLedger.Receipt memory r, bytes memory s) external {
        settleRaw(r, s);
    }

    function args0() internal pure returns (bytes memory) {
        return abi.encode(bytes32(0), new uint256[5][](0), new uint256[2][](0), new uint256[2][](0), new uint256[3][](0));
    }
}
