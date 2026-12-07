// SPDX-License-Identifier: LicenseRef-ed3k-public-domain
// Placed in the public domain, see ../LICENSE.
//
// Operator contract of the ed3k credit extension (extensions/credit.md §7.2 names it, doesn't specify it).
// Members vote by two thirds on calls to any target, the ledger's setters included.
//
// NOT AUDITED. DEPLOYED 2026-11-30 on the public network (credit.md §7.1): chain ID 4662,
// address 0xD539A3478235475d69109f6bdac1bc0901F5b514. Copy of ed3k-chainctl contracts/Operators.sol
// as of 2026-11-29. No validator manager logic of its own: it owns the L1's validator manager and
// calls it by vote like any other target; the P-Chain part is done outside, by avalanche-cli.
pragma solidity ^0.8.24;

contract Operators {
    struct Proposal {
        address target;
        bytes data;
        uint64 expires;
        bool done;
    }

    /// a proposal not run by then is dead; propose again
    uint64 public constant VOTE_TIME = 14 days;

    address[] public members;
    mapping(address => bool) public isMember;
    /// credit address of each operator, mature from the start (credit.md §6.3)
    mapping(address => bool) public isRoot;
    mapping(address => address) public rootOf;

    /// removeMember never goes below this; changed by vote
    uint256 public minMembers = 1;

    Proposal[] private _proposals;
    /// term of each member: new on every admission, 0 = no member
    mapping(address => uint64) public termOf;
    uint64 private _lastTerm;
    /// term in which a member approved, 0 = not. Counts only while that term lasts
    mapping(uint256 => mapping(address => uint64)) private _approvedTerm;

    event Proposed(uint256 indexed id, address indexed by, address target, bytes data, uint64 expires);
    event Approved(uint256 indexed id, address indexed by, uint32 approvals);
    event Executed(uint256 indexed id, bytes result);
    /// admitted by vote, member once it accepts: a wrong address never counts for the two thirds
    mapping(address => address) public invited;

    event MemberInvited(address indexed member, address root);
    event MemberAdded(address indexed member, address root);
    event MemberRemoved(address indexed member);
    event MinMembersSet(uint256 minMembers);

    error NotMember();
    error NotSelf();
    error BadProposal();
    error Expired();
    error AlreadyApproved();
    error NotEnough();
    error CallFailed(bytes reason);
    error BadMember();
    error BadMinimum();

    modifier onlyMember() {
        if (!isMember[msg.sender]) revert NotMember();
        _;
    }

    modifier onlySelf() {
        if (msg.sender != address(this)) revert NotSelf();
        _;
    }

    constructor(address[] memory members_, address[] memory roots_) {
        if (members_.length == 0 || members_.length != roots_.length) revert BadMember();
        for (uint256 i = 0; i < members_.length; i++) {
            _addMember(members_[i], roots_[i]);
        }
    }

    /// Proposes a call and approves it. Runs at once when one approval is two thirds.
    function propose(address target, bytes calldata data) external onlyMember returns (uint256 id) {
        // a call to an address without code succeeds and does nothing; precompiles of the chain have code
        if (target.code.length == 0) revert BadProposal();
        id = _proposals.length;
        uint64 expires = uint64(block.timestamp) + VOTE_TIME;
        _proposals.push(Proposal({target: target, data: data, expires: expires, done: false}));
        emit Proposed(id, msg.sender, target, data, expires);
        approve(id);
    }

    function approve(uint256 id) public onlyMember {
        _requireOpen(id);
        if (approved(id, msg.sender)) revert AlreadyApproved();
        _approvedTerm[id][msg.sender] = termOf[msg.sender];
        uint32 n = approvals(id);
        emit Approved(id, msg.sender, n);
        if (_enough(n)) _run(id);
    }

    /// Runs an open proposal that has two thirds since a removal shrank the members.
    function execute(uint256 id) external onlyMember {
        _requireOpen(id);
        if (!_enough(approvals(id))) revert NotEnough();
        _run(id);
    }

    function setMinMembers(uint256 n) external onlySelf {
        if (n == 0 || n > members.length) revert BadMinimum();
        minMembers = n;
        emit MinMembersSet(n);
    }

    /// Invites; root 0 takes an invitation back.
    function addMember(address member, address root) external onlySelf {
        if (member == address(0) || isMember[member] || (root != address(0) && isRoot[root])) revert BadMember();
        invited[member] = root;
        emit MemberInvited(member, root);
    }

    /// By the invited account itself; counts from here on.
    function acceptMembership() external {
        address root = invited[msg.sender];
        delete invited[msg.sender];
        _addMember(msg.sender, root); // refuses root 0
    }

    function removeMember(address member) external onlySelf {
        if (!isMember[member] || members.length <= minMembers) revert BadMember();
        isMember[member] = false;
        delete termOf[member];
        isRoot[rootOf[member]] = false;
        delete rootOf[member];
        for (uint256 i = 0; i < members.length; i++) {
            if (members[i] == member) {
                members[i] = members[members.length - 1];
                members.pop();
                break;
            }
        }
        emit MemberRemoved(member);
    }

    function memberCount() external view returns (uint256) {
        return members.length;
    }

    function proposalCount() external view returns (uint256) {
        return _proposals.length;
    }

    /// `approvals_`: by current members, as of now, also of a done proposal.
    function proposal(uint256 id)
        external
        view
        returns (address target, bytes memory data, uint32 approvals_, bool done, uint64 expires)
    {
        Proposal storage p = _proposals[id];
        return (p.target, p.data, approvals(id), p.done, p.expires);
    }

    /// True while the approval counts: given in the member's current term.
    function approved(uint256 id, address member) public view returns (bool) {
        uint64 term = _approvedTerm[id][member];
        return term != 0 && term == termOf[member];
    }

    /// Approvals by current members.
    function approvals(uint256 id) public view returns (uint32 n) {
        for (uint256 i = 0; i < members.length; i++) {
            if (approved(id, members[i])) n++;
        }
    }

    function _requireOpen(uint256 id) private view {
        if (id >= _proposals.length || _proposals[id].done) revert BadProposal();
        if (block.timestamp > _proposals[id].expires) revert Expired();
    }

    function _enough(uint32 n) private view returns (bool) {
        return uint256(n) * 3 >= members.length * 2;
    }

    function _run(uint256 id) private {
        Proposal storage p = _proposals[id];
        p.done = true;
        (bool ok, bytes memory res) = p.target.call(p.data);
        if (!ok) revert CallFailed(res);
        emit Executed(id, res);
    }

    function _addMember(address member, address root) private {
        if (member == address(0) || root == address(0) || isMember[member] || isRoot[root]) revert BadMember();
        isMember[member] = true;
        termOf[member] = ++_lastTerm;
        isRoot[root] = true;
        rootOf[member] = root;
        members.push(member);
        emit MemberAdded(member, root);
    }
}
