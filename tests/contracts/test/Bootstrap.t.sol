// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../../../LICENSE.
pragma solidity ^0.8.24;

import {Base} from "./Base.sol";
import {CreditLedger, IOperators} from "ledger/CreditLedger.sol";

/// Bootstrap period (credit.md §6.3) and uploader share (§6.2), with the values of the spec.
contract BootstrapTest is Base {
    function setUp() public override {
        super.setUp();
        L = new CreditLedger(ops, REWARD, STAKE_RATE, STAKE_DELAY, 10_000 * UNIT, licInit(), 0, 10_000, 4, 180 days, 50, 0);
    }

    function test_everybodyMaturesFromDayOne() public {
        assertTrue(L.inBootstrap());
        assertTrue(L.isMature(alice));
        settle1(alicePk, rc(alice, bob, today(), 1024, 0));
        assertEq(L.balanceOf(bob), UNIT);
        // one root is enough, and none is needed
        ops.set(root, false);
        settle1(alicePk, rc(alice, carol, today(), 2048, 0));
        assertEq(L.balanceOf(carol), 2 * UNIT);
    }

    function test_endsAfterThePeriod() public {
        vm.warp(T0 + 180 days - 1);
        assertTrue(L.isMature(alice));
        vm.warp(T0 + 180 days);
        assertFalse(L.inBootstrap());
        assertFalse(L.isMature(alice));
        assertTrue(L.isMature(root));
        settle1(alicePk, rc(alice, bob, today(), 1024, 0));
        assertEq(L.balanceOf(bob), 0);
    }

    function test_weeklyLimitsStay() public {
        settle1(alicePk, rc(alice, bob, today(), 20 << 20, 0));
        assertEq(L.balanceOf(bob), 10 * 1024 * UNIT);
    }

    function test_contributionCounts() public {
        fundKib(alicePk, dave, 1 << 20);
        fundKib(bobPk, dave, 1 << 20);
        fundKib(carolPk, dave, 1 << 20);
        vm.warp(T0 + 180 days);
        assertTrue(L.isMature(dave));
        assertFalse(L.isMature(alice));
    }

    function test_operatorsChangeThePeriod() public {
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setBootstrapPeriod(0);
        vm.prank(address(ops));
        L.setBootstrapPeriod(0);
        assertFalse(L.isMature(alice));
        vm.warp(T0 + 200 days);
        vm.prank(address(ops));
        L.setBootstrapPeriod(365 days);
        assertTrue(L.isMature(alice));
        vm.prank(address(ops));
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setBootstrapPeriod(3650 days + 1);
    }

    function test_shareIsHalf() public {
        fund(alice, 100);
        pay(alicePk, bob, uint64(10 * UNIT));
        assertEq(L.balanceOf(bob), 5 * UNIT);
        assertEq(L.balanceOf(alice), 90 * UNIT);
        assertEq(L.totalSupply(), 95 * UNIT);
    }

    function test_operatorsChangeTheShare() public {
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setUploaderShare(0);
        vm.startPrank(address(ops));
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setUploaderShare(91);
        L.setUploaderShare(90);
        vm.stopPrank();
        fund(alice, 100);
        pay(alicePk, bob, uint64(10 * UNIT));
        assertEq(L.balanceOf(bob), 9 * UNIT);
        vm.prank(address(ops));
        L.setUploaderShare(0);
        pay(alicePk, carol, uint64(10 * UNIT));
        assertEq(L.balanceOf(carol), 0);
    }

    function test_burnForStakeBlockedDuringBootstrap() public {
        fund(alice, 100);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.StakeOff.selector);
        L.burnForStake(10 * UNIT, alice);
        vm.warp(T0 + 180 days);
        // was: 10 * UNIT; decay leaves 9.85 of the 100 by now
        vm.prank(alice);
        uint256 id = L.burnForStake(5 * UNIT, alice);
        assertEq(id, 1);
    }
}
