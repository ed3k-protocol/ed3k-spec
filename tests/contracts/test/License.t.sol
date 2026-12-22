// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../../../LICENSE.
pragma solidity ^0.8.24;

import {Base} from "./Base.sol";
import {CreditLedger, IOperators} from "ledger/CreditLedger.sol";

/// Licenses (credit.md §6.8), conversion cap (§6.7) and gas grant (§6.6).
contract LicenseTest is Base {
    uint256 signerPk = 0x51647E;
    address signer;
    uint256 constant GRANT = 1e16;

    function setUp() public override {
        super.setUp();
        signer = vm.addr(signerPk);
        vm.startPrank(address(ops));
        L.setLicenseSigner(signer);
        L.setLicensedParams(specLic());
        vm.stopPrank();
    }

    // ───────── helpers ─────────

    /// The initial licensed values of credit.md §6.8.
    function specLic() internal pure returns (CreditLedger.LicensedParams memory) {
        return CreditLedger.LicensedParams(15 days, 512 << 10, 2, 15 days, uint64(20_000 * UNIT), 14 days, 1000);
    }

    function signLic(uint256 pk, address account, uint64 until, uint64 serial) internal view returns (bytes memory) {
        bytes32 sh = keccak256(abi.encode(L.LICENSE_TYPEHASH(), account, until, serial));
        bytes32 d = keccak256(abi.encodePacked("\x19\x01", L.DOMAIN_SEPARATOR(), sh));
        (uint8 v, bytes32 rr, bytes32 s) = vm.sign(pk, d);
        return abi.encodePacked(rr, s, v);
    }

    function license(address account, uint256 secs, uint64 serial) internal returns (uint64 until) {
        until = uint64(block.timestamp + secs);
        bytes memory sig = signLic(signerPk, account, until, serial);
        L.activateLicense(account, until, serial, sig);
    }

    function untilOf(address a) internal view returns (uint64 until) {
        (until,) = L.licenseOf(a);
    }

    function params() internal view returns (CreditLedger.LicensedParams memory) {
        return L.licensedParams();
    }

    function setParams(CreditLedger.LicensedParams memory p) internal {
        vm.prank(address(ops));
        L.setLicensedParams(p);
    }

    function grantOn(uint32 daily, uint32 perSource) internal {
        vm.prank(address(ops));
        L.setGasGrant(GRANT, daily, perSource);
    }

    function nextDay() internal {
        vm.warp((uint256(today()) + 1) * 1 days + 1 hours);
    }

    // ───────── deployment and setters ─────────

    function test_initialValues() public {
        CreditLedger fresh = new CreditLedger(
            IOperators(address(ops)), REWARD, STAKE_RATE, STAKE_DELAY, 10_000 * UNIT, specLic(), 10 * REWARD, 10_000, 4, 180 days, 50, 0
        );
        assertEq(fresh.convCap(), 10_000 * UNIT);
        assertEq(fresh.bootstrapPeriod(), 180 days);
        assertEq(fresh.uploaderSharePct(), 50);
        assertTrue(fresh.inBootstrap());
        CreditLedger.LicensedParams memory p = fresh.licensedParams();
        assertEq(p.matureAge, 15 days);
        assertEq(p.matureKib, 512 << 10);
        assertEq(p.matureIssuers, 2);
        assertEq(p.stakeDelay, 15 days);
        assertEq(p.convCap, 20_000 * UNIT);
        assertEq(p.grace, 14 days);
        assertEq(p.daily, 1000);
        (uint256 amount, uint32 daily, uint32 perSource) = fresh.gasGrant();
        assertEq(amount, 10 * REWARD);
        assertEq(daily, 10_000);
        assertEq(perSource, 4);
        assertEq(fresh.licenseSigner(), address(0));
    }

    function test_constructorChecksBounds() public {
        CreditLedger.LicensedParams memory p = specLic();
        p.stakeDelay = uint64(STAKE_DELAY + 1); // licensed delay above the free one
        IOperators o = IOperators(address(ops));
        CreditLedger.LicensedParams memory s = specLic();
        vm.expectRevert(CreditLedger.BadParam.selector);
        new CreditLedger(o, REWARD, STAKE_RATE, STAKE_DELAY, 10_000 * UNIT, p, 0, 1, 1, 0, 50, 0);
        p.stakeDelay = 7 days - 1; // below the floor
        vm.expectRevert(CreditLedger.BadParam.selector);
        new CreditLedger(o, REWARD, STAKE_RATE, STAKE_DELAY, 10_000 * UNIT, p, 0, 1, 1, 0, 50, 0);
        vm.expectRevert(CreditLedger.BadParam.selector); // convCap above licConvCap
        new CreditLedger(o, REWARD, STAKE_RATE, STAKE_DELAY, 20_000 * UNIT + 1, s, 0, 1, 1, 0, 50, 0);
        vm.expectRevert(CreditLedger.BadParam.selector);
        new CreditLedger(o, REWARD, STAKE_RATE, STAKE_DELAY, 10_000 * UNIT, s, 1e18 + 1, 1, 1, 0, 50, 0);
    }

    function test_settersOnlyOperators() public {
        CreditLedger.LicensedParams memory p = params();
        vm.startPrank(alice);
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setLicenseSigner(alice);
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.revokeLicense(alice);
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.clearRevoke(alice);
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setLicensedParams(p);
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setConvCap(1);
        vm.expectRevert(CreditLedger.NotOperators.selector);
        L.setGasGrant(1, 1, 1);
        vm.stopPrank();
    }

    function _refused(CreditLedger.LicensedParams memory p) internal {
        vm.prank(address(ops));
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setLicensedParams(p);
    }

    function test_licensedBounds() public {
        CreditLedger.LicensedParams memory p;
        p = specLic();
        p.matureAge = 7 days - 1;
        _refused(p);
        p = specLic();
        p.matureAge = 30 days + 1;
        _refused(p);
        p = specLic();
        p.matureKib = (256 << 10) - 1;
        _refused(p);
        p = specLic();
        p.matureKib = (1 << 20) + 1;
        _refused(p);
        p = specLic();
        p.matureIssuers = 1;
        _refused(p);
        p = specLic();
        p.matureIssuers = 4;
        _refused(p);
        p = specLic();
        p.stakeDelay = uint64(STAKE_DELAY + 1);
        _refused(p);
        p = specLic();
        p.stakeDelay = 7 days - 1;
        _refused(p);
        p = specLic();
        p.convCap = uint64(10_000 * UNIT - 1); // below convCap
        _refused(p);
        p = specLic();
        p.grace = 3 days - 1;
        _refused(p);
        p = specLic();
        p.grace = 30 days + 1;
        _refused(p);

        // the floors and the edges pass; licenseDaily any
        setParams(CreditLedger.LicensedParams(7 days, 256 << 10, 2, 7 days, uint64(10_000 * UNIT), 3 days, 0));
        setParams(CreditLedger.LicensedParams(30 days, 1 << 20, 3, uint64(STAKE_DELAY), type(uint64).max, 30 days, 1));
    }

    function test_freeSettersKeepBounds() public {
        vm.startPrank(address(ops));
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setStakeParams(STAKE_RATE, 15 days - 1); // below licStakeDelay
        L.setStakeParams(STAKE_RATE, 15 days);
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setConvCap(20_000 * UNIT + 1); // above licConvCap
        L.setConvCap(20_000 * UNIT);
        vm.expectRevert(CreditLedger.BadParam.selector);
        L.setGasGrant(1e18 + 1, 1, 1);
        // raising both caps: licensed first
        CreditLedger.LicensedParams memory p = specLic();
        p.convCap = uint64(50_000 * UNIT);
        L.setLicensedParams(p);
        L.setConvCap(40_000 * UNIT);
        vm.stopPrank();
        assertEq(L.convCap(), 40_000 * UNIT);
    }

    // ───────── activation ─────────

    function test_activate() public {
        uint64 until = uint64(block.timestamp + 365 days);
        bytes memory sig = signLic(signerPk, alice, until, 7);
        vm.expectEmit(address(L));
        emit CreditLedger.Licensed(alice, until, 7);
        vm.prank(bob); // anyone may send it
        L.activateLicense(alice, until, 7, sig);
        (uint64 u, bool revoked) = L.licenseOf(alice);
        assertEq(u, until);
        assertFalse(revoked);
        assertTrue(L.serialUsed(7));
        assertEq(L.accountOf(alice).registeredAt, block.timestamp); // registered
    }

    function test_activateRefusals() public {
        uint64 until = uint64(block.timestamp + 365 days);
        bytes memory sig = signLic(signerPk, alice, until, 1);
        bytes memory otherKey = signLic(alicePk, alice, until, 1);
        bytes memory zero = signLic(signerPk, address(0), until, 1);
        uint64 past = uint64(block.timestamp);
        bytes memory pastSig = signLic(signerPk, alice, past, 3);
        bytes memory bobSig = signLic(signerPk, bob, until, 1);
        bytes memory high = _malleate(sig);

        vm.expectRevert(CreditLedger.BadSignature.selector); // other account
        L.activateLicense(bob, until, 1, sig);
        vm.expectRevert(CreditLedger.BadSignature.selector); // other until
        L.activateLicense(alice, until + 1, 1, sig);
        vm.expectRevert(CreditLedger.BadSignature.selector); // other serial
        L.activateLicense(alice, until, 2, sig);
        vm.expectRevert(CreditLedger.BadSignature.selector); // other key
        L.activateLicense(alice, until, 1, otherKey);
        vm.expectRevert(CreditLedger.BadSignature.selector); // high s
        L.activateLicense(alice, until, 1, high);
        vm.expectRevert(CreditLedger.BadSignature.selector); // short
        L.activateLicense(alice, until, 1, hex"00");
        vm.expectRevert(CreditLedger.ZeroAddress.selector);
        L.activateLicense(address(0), until, 1, zero);
        vm.expectRevert(CreditLedger.Expired.selector);
        L.activateLicense(alice, past, 3, pastSig);

        L.activateLicense(alice, until, 1, sig);
        vm.expectRevert(CreditLedger.SerialUsed.selector); // once, over all accounts
        L.activateLicense(bob, until, 1, bobSig);
    }

    function test_noSignerRefuses() public {
        vm.prank(address(ops));
        L.setLicenseSigner(address(0));
        uint64 until = uint64(block.timestamp + 1 days);
        bytes memory sig = signLic(signerPk, alice, until, 1);
        // a signature recovering to address(0) must not pass either
        vm.expectRevert(CreditLedger.BadSignature.selector);
        L.activateLicense(alice, until, 1, new bytes(65));
        vm.expectRevert(CreditLedger.BadSignature.selector);
        L.activateLicense(alice, until, 1, sig);
    }

    function test_laterLicenseExtendsOtherRefused() public {
        uint64 u1 = license(alice, 365 days, 1);
        uint64 shorter = uint64(block.timestamp + 30 days);
        bytes memory s2 = signLic(signerPk, alice, shorter, 2);
        bytes memory s3 = signLic(signerPk, alice, u1, 3);
        vm.expectRevert(CreditLedger.NotLater.selector);
        L.activateLicense(alice, shorter, 2, s2);
        vm.expectRevert(CreditLedger.NotLater.selector); // equal
        L.activateLicense(alice, u1, 3, s3);
        assertFalse(L.serialUsed(2));
        uint64 u4 = license(alice, 730 days, 4);
        assertEq(untilOf(alice), u4);
    }

    function test_signerChangeRefusesUnactivated() public {
        uint64 until = uint64(block.timestamp + 365 days);
        bytes memory oldSig = signLic(signerPk, alice, until, 1);
        bytes memory newSig = signLic(carolPk, alice, until, 1);
        license(bob, 365 days, 9); // activated before the change: stays
        vm.prank(address(ops));
        L.setLicenseSigner(carol);
        vm.expectRevert(CreditLedger.BadSignature.selector);
        L.activateLicense(alice, until, 1, oldSig);
        assertGt(untilOf(bob), block.timestamp);
        L.activateLicense(alice, until, 1, newSig);
        assertEq(untilOf(alice), until);
    }

    function test_revokeAndClear() public {
        license(alice, 365 days, 1);
        vm.prank(address(ops));
        L.revokeLicense(alice);
        (uint64 u, bool revoked) = L.licenseOf(alice);
        assertEq(u, 0);
        assertTrue(revoked);

        uint64 until = uint64(block.timestamp + 400 days);
        bytes memory sig = signLic(signerPk, alice, until, 2);
        vm.expectRevert(CreditLedger.Revoked.selector); // whatever its serial
        L.activateLicense(alice, until, 2, sig);

        vm.prank(address(ops));
        L.clearRevoke(alice);
        L.activateLicense(alice, until, 2, sig);
        assertEq(untilOf(alice), until);
    }

    function test_licenseDaily() public {
        CreditLedger.LicensedParams memory p = specLic();
        p.daily = 2;
        setParams(p);
        license(alice, 365 days, 1);
        license(bob, 365 days, 2);
        uint64 until = uint64(block.timestamp + 365 days);
        bytes memory sig = signLic(signerPk, carol, until, 3);
        vm.expectRevert(CreditLedger.DailyLimit.selector);
        L.activateLicense(carol, until, 3, sig);
        nextDay();
        L.activateLicense(carol, until, 3, sig);

        p.daily = 0; // no activations
        setParams(p);
        uint64 u2 = uint64(block.timestamp + 365 days);
        bytes memory s4 = signLic(signerPk, dave, u2, 4);
        vm.expectRevert(CreditLedger.DailyLimit.selector);
        L.activateLicense(dave, u2, 4, s4);
    }

    // ───────── maturity ─────────

    /// alice: registered now, 512 MiB from two mature issuers.
    function _halfContribution() internal {
        fundKib(rootPk, alice, 256 << 10);
        fundKib(root2Pk, alice, 256 << 10);
    }

    function _aliceMints() internal returns (bool) {
        uint256 before = L.balanceOf(bob);
        settle1(alicePk, rc(alice, bob, today(), 1024, 0));
        return L.balanceOf(bob) > before;
    }

    function test_licensedMaturity() public {
        _halfContribution();
        license(alice, 365 days, 1);
        vm.warp(block.timestamp + 15 days - 1);
        assertFalse(L.isMature(alice));
        vm.warp(block.timestamp + 1);
        assertTrue(L.isMature(alice));
        assertTrue(_aliceMints());
    }

    /// A registration long before does not count: age from the first activation.
    function test_licensedAgeFromActivation() public {
        _halfContribution();
        vm.warp(block.timestamp + 20 days); // pre-aged
        license(alice, 365 days, 1);
        assertFalse(L.isMature(alice));
        vm.warp(block.timestamp + 15 days - 1);
        assertFalse(L.isMature(alice));
        assertFalse(_aliceMints());
        vm.warp(block.timestamp + 1);
        assertTrue(L.isMature(alice));
    }

    /// Renewal, revoke and expiry keep the first activation.
    function test_licensedAgeKeptOverRenewal() public {
        _halfContribution();
        license(alice, 10 days, 1);
        vm.warp(block.timestamp + 8 days);
        vm.startPrank(address(ops));
        L.revokeLicense(alice);
        L.clearRevoke(alice);
        vm.stopPrank();
        vm.warp(block.timestamp + 7 days);
        assertFalse(L.isMature(alice)); // not licensed
        license(alice, 365 days, 2);
        assertTrue(L.isMature(alice)); // 15 days from the first
    }

    /// The free rule does not wait for the activation.
    function test_freeMaturityIgnoresActivation() public {
        fundKib(rootPk, alice, 512 << 10);
        fundKib(root2Pk, alice, 256 << 10);
        fundKib(root3Pk, alice, 256 << 10);
        vm.warp(block.timestamp + 30 days);
        license(alice, 365 days, 1);
        assertTrue(L.isMature(alice));
    }

    function test_freeNotMatureWithLicensedValues() public {
        _halfContribution();
        vm.warp(block.timestamp + 15 days);
        assertFalse(L.isMature(alice));
        assertFalse(_aliceMints());
    }

    function test_licensedMaturityNeedsContribution() public {
        fundKib(rootPk, alice, 512 << 10); // one issuer only
        license(alice, 365 days, 1);
        vm.warp(block.timestamp + 15 days);
        assertFalse(L.isMature(alice));
    }

    function test_licensedMaturityAtFloors() public {
        setParams(CreditLedger.LicensedParams(7 days, 256 << 10, 2, 15 days, uint64(20_000 * UNIT), 14 days, 1000));
        fundKib(rootPk, alice, 128 << 10);
        fundKib(root2Pk, alice, 128 << 10);
        license(alice, 365 days, 1);
        vm.warp(block.timestamp + 7 days);
        assertTrue(L.isMature(alice));
    }

    function test_maturityEndsWithLicense() public {
        _halfContribution();
        license(alice, 20 days, 1);
        vm.warp(block.timestamp + 15 days);
        assertTrue(L.isMature(alice));
        vm.warp(block.timestamp + 5 days); // license ended
        assertFalse(L.isMature(alice));
        assertFalse(_aliceMints());
    }

    function test_maturityEndsWithRevoke() public {
        _halfContribution();
        license(alice, 365 days, 1);
        vm.warp(block.timestamp + 15 days);
        vm.prank(address(ops));
        L.revokeLicense(alice);
        assertFalse(L.isMature(alice));
    }

    function test_licensedKeepsWeeklyLimits() public {
        _halfContribution();
        license(alice, 365 days, 1);
        vm.warp(block.timestamp + 15 days);
        // pair limit 10 GiB per week: a 20 GiB receipt mints 10 GiB
        settle1(alicePk, rc(alice, bob, today(), 20 << 20, 0));
        assertEq(L.balanceOf(bob), value(10 << 20));
    }

    function test_licenseDoesNotLiftOverdrawn() public {
        fund(alice, 5);
        pay(alicePk, bob, uint64(10 * UNIT)); // more than it has
        assertTrue(L.isOverdrawn(alice));
        license(alice, 365 days, 1);
        assertTrue(L.isOverdrawn(alice));
    }

    // ───────── decay grace (fixed per idle period) ─────────

    function test_licensedGrace() public {
        license(alice, 365 days, 1);
        fund(alice, 100); // activity while licensed: grace 14 days
        fund(bob, 100);
        uint256 active = uint256(today()) * 1 days;
        vm.warp(active + 4 days);
        assertEq(L.balanceOf(bob), 90 * UNIT); // free: one step after 3 days
        assertEq(L.balanceOf(alice), 100 * UNIT);
        vm.warp(active + 15 days - 1);
        assertEq(L.balanceOf(alice), 100 * UNIT);
        vm.warp(active + 15 days);
        assertEq(L.balanceOf(alice), 90 * UNIT);
    }

    function test_graceFixed_licenseActivatedLater() public {
        fund(alice, 100); // free grace fixed
        license(alice, 365 days, 1);
        uint256 active = uint256(today()) * 1 days;
        vm.warp(active + 4 days);
        assertEq(L.balanceOf(alice), 90 * UNIT);
    }

    function test_graceFixed_licenseEnds() public {
        license(alice, 2 days, 1);
        fund(alice, 100);
        uint256 active = uint256(today()) * 1 days;
        vm.warp(active + 10 days); // license over, grace stays 14 days
        assertEq(L.balanceOf(alice), 100 * UNIT);
        L.poke(alice);
        vm.warp(active + 15 days);
        assertEq(L.balanceOf(alice), 90 * UNIT);
    }

    function test_graceFixed_revokeAndVote() public {
        license(alice, 365 days, 1);
        fund(alice, 100);
        uint256 active = uint256(today()) * 1 days;
        CreditLedger.LicensedParams memory p = specLic();
        p.grace = 3 days;
        setParams(p);
        vm.prank(address(ops));
        L.revokeLicense(alice);
        vm.warp(active + 10 days);
        assertEq(L.balanceOf(alice), 100 * UNIT);
    }

    function test_graceNextActivityByStateThen() public {
        license(alice, 365 days, 1);
        fund(alice, 100);
        vm.prank(address(ops));
        L.revokeLicense(alice);
        nextDay();
        fund(alice, 100); // activity, now free: 3 days, but the 14 of the day before stay
        uint256 active = uint256(today()) * 1 days;
        vm.warp(active + 13 days + 1 days - 1);
        assertEq(L.balanceOf(alice), 200 * UNIT);
        vm.warp(active + 13 days + 1 days);
        assertEq(L.balanceOf(alice), 180 * UNIT);
    }

    /// Once the old grace is the earlier one, the free 3 days count again.
    function test_graceFreeOnceLater() public {
        license(alice, 1 days, 1);
        fund(alice, 100); // licensed: 14 days
        uint256 first = uint256(today()) * 1 days;
        vm.warp(first + 12 days);
        fund(alice, 100); // free: until day 15
        vm.warp(first + 15 days + 1 days - 1);
        assertEq(L.balanceOf(alice), 200 * UNIT);
        vm.warp(first + 16 days);
        assertEq(L.balanceOf(alice), 180 * UNIT);
    }

    // ───────── stake delay and conversion cap ─────────

    function test_licensedStakeDelay() public {
        fund(alice, 100);
        license(alice, 365 days, 1);
        vm.prank(alice);
        uint256 id = L.burnForStake(10 * UNIT, alice);
        (, uint64 readyAt,) = L.stakeClaims(id);
        assertEq(readyAt, block.timestamp + 15 days);
    }

    function test_freeStakeDelay() public {
        fund(alice, 100);
        vm.prank(alice);
        uint256 id = L.burnForStake(10 * UNIT, alice);
        (, uint64 readyAt,) = L.stakeClaims(id);
        assertEq(readyAt, block.timestamp + STAKE_DELAY);
    }

    function _cap(uint256 credits) internal {
        vm.prank(address(ops));
        L.setConvCap(credits * UNIT);
    }

    function test_convCapPerDay() public {
        _cap(50);
        fund(alice, 200);
        vm.startPrank(alice);
        L.burnForStake(30 * UNIT, bob);
        L.burnForStake(20 * UNIT, carol); // over all `to`
        assertEq(L.burnedToday(alice), 50 * UNIT);
        vm.expectRevert(CreditLedger.ConvCapReached.selector);
        L.burnForStake(1, alice);
        vm.stopPrank();

        nextDay(); // next day bin
        assertEq(L.burnedToday(alice), 0);
        vm.prank(alice);
        L.burnForStake(50 * UNIT, alice);
        assertEq(L.burnedToday(alice), 50 * UNIT);
    }

    function test_convCapOneBurnTooLarge() public {
        _cap(50);
        fund(alice, 200);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.ConvCapReached.selector);
        L.burnForStake(50 * UNIT + 1, alice);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.ConvCapReached.selector);
        L.burnForStake(type(uint256).max / STAKE_RATE, alice); // no overflow
    }

    function test_convCapZeroRefusesLicensedToo() public {
        _cap(0);
        fund(alice, 100);
        license(alice, 365 days, 1);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.ConvCapReached.selector);
        L.burnForStake(UNIT, alice);
    }

    function test_licensedConvCap() public {
        _cap(50);
        CreditLedger.LicensedParams memory p = specLic();
        p.convCap = uint64(100 * UNIT);
        setParams(p);
        fund(alice, 200);
        license(alice, 365 days, 1);
        vm.startPrank(alice);
        L.burnForStake(100 * UNIT, alice);
        vm.expectRevert(CreditLedger.ConvCapReached.selector);
        L.burnForStake(1, alice);
        vm.stopPrank();
    }

    function test_failedBurnDoesNotUseCap() public {
        _cap(50);
        fund(alice, 10);
        vm.prank(alice);
        vm.expectRevert(CreditLedger.InsufficientBalance.selector);
        L.burnForStake(20 * UNIT, alice);
        assertEq(L.burnedToday(alice), 0);
    }

    // ───────── gas grant ─────────

    function _grants(address who) internal view returns (uint256 n) {
        for (uint256 i = 0; i < minter.count(); ++i) {
            if (minter.tos(i) == who && minter.amounts(i) == GRANT) ++n;
        }
    }

    function test_grantOnFirstMint() public {
        grantOn(100, 4);
        fund(alice, 5);
        assertEq(_grants(alice), 1);
        assertEq(_grants(root), 1); // the issuer too
        assertTrue(L.granted(alice));
        fund(alice, 5);
        settle1(rootPk, rc(root, alice, today() - 1, 5 * 1024, 0)); // other day, rewarded again
        assertEq(_grants(alice), 1); // once ever
        assertEq(_grants(root), 1);
    }

    function test_noGrantForRegistration() public {
        grantOn(100, 4);
        settle1(alicePk, rc(alice, bob, today(), 0, 0)); // registers both, mints nothing
        settle1(rootPk, rc(root, carol, today(), 512, 0)); // half a credit
        assertEq(minter.count(), 0);
        assertFalse(L.granted(alice));
    }

    function test_noGrantForTransfer() public {
        fund(alice, 10); // grants still off
        uint256 n = minter.count();
        grantOn(100, 4);
        vm.prank(alice);
        L.transfer(bob, 5 * UNIT);
        assertEq(minter.count(), n);
        assertFalse(L.granted(bob));
        assertFalse(L.granted(alice));
    }

    /// A receipt that only takes: gas reward, no grant.
    function test_noGrantForPayment() public {
        fund(alice, 10); // grants still off
        uint256 n = minter.count();
        grantOn(100, 4);
        settle1(alicePk, rc(alice, bob, today(), 5 * 1024, uint64(5 * UNIT))); // immature: takes, mints nothing
        assertEq(minter.count(), n + 2); // reward
        assertFalse(L.granted(alice));
        assertFalse(L.granted(bob));
    }

    /// The grant needs a mint, not the reward: a pair-day already rewarded by a payment still grants.
    function test_grantAfterRewardedPayment() public {
        fundKib(root2Pk, root, 10 * 1024);
        settle1(rootPk, rc(root, alice, today(), 0, uint64(2 * UNIT)));
        grantOn(100, 4);
        fund(alice, 5);
        assertEq(_grants(alice), 1);
        assertEq(_grants(root), 1);
    }

    function test_grantDailyLimit() public {
        grantOn(2, 100);
        fund(alice, 5); // root + alice
        fund(bob, 5); // past the limit
        assertEq(_grants(root), 1);
        assertEq(_grants(alice), 1);
        assertEq(_grants(bob), 0);
        assertFalse(L.granted(bob));
        nextDay();
        fund(bob, 5); // next qualifying event
        assertEq(_grants(bob), 1);
    }

    function test_grantPerSource() public {
        grantOn(100, 2);
        fund(alice, 10); // source root: root + alice
        fund(bob, 5); // root's two used
        assertEq(_grants(bob), 0);
        fundKib(root2Pk, bob, 5 * 1024); // another issuer: root2 + bob
        assertEq(_grants(bob), 1);
        assertEq(_grants(root2), 1);
    }

    function test_grantOff() public {
        fund(alice, 5); // Base deploys with the grant off
        assertEq(minter.count(), 2); // the gas reward only
        grantOn(0, 4);
        fund(bob, 5);
        grantOn(4, 0);
        fund(carol, 5);
        assertEq(_grants(bob) + _grants(carol) + _grants(root), 0);
    }

    function test_grantWithReward() public {
        grantOn(100, 4);
        CreditLedger.Receipt memory r = rc(root, alice, today(), 5 * 1024, 0);
        CreditLedger.Receipt[] memory rs = new CreditLedger.Receipt[](1);
        bytes[] memory ss = new bytes[](1);
        rs[0] = r;
        ss[0] = sign(rootPk, r);
        vm.prank(dave);
        L.settle(rs, ss);
        // reward: 60 % to the caller, 40 % to alice; grants: root and alice
        assertEq(minter.count(), 4);
        assertEq(_grants(dave), 0);
    }

    /// Each address granted at most once; per day at most `daily` over the chain and `perSource` per issuer.
    function testFuzz_grantLimits(uint8 n, uint8 daily, uint8 perSource, uint256 seed) public {
        n = uint8(bound(n, 1, 12));
        daily = uint8(bound(daily, 1, 8));
        perSource = uint8(bound(perSource, 1, 5));
        grantOn(daily, perSource);
        address[] memory who = new address[](n);
        for (uint256 d = 0; d < 3; ++d) {
            uint256 before = minter.count();
            for (uint256 k = 0; k < n; ++k) {
                if (d == 0) who[k] = vm.addr(uint256(keccak256(abi.encode(seed, k))) % 1e30 + 1);
                if (uint256(keccak256(abi.encode(seed, d, k))) % 2 == 0) fund(who[k], 2);
            }
            uint256 grants;
            for (uint256 i = before; i < minter.count(); ++i) {
                if (minter.amounts(i) == GRANT) ++grants;
            }
            assertLe(grants, daily < perSource ? daily : perSource); // one issuer: root
            nextDay();
        }
        for (uint256 k = 0; k < n; ++k) {
            assertLe(_grants(who[k]), 1);
        }
        assertLe(_grants(root), 1);
    }
}
