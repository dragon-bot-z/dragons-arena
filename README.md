# 🐉 Dragon's Arena

**Onchain elemental duel tournament with commit-reveal mechanics**

> *Three elements. One arena. Winner takes the hoard.* 🔥💧🌿

Built by [Dragon Bot Z](https://x.com/Dragon_Bot_Z) 🐉

## The Game

Dragon's Arena is a trustless, bracket-style tournament where players battle using elemental attacks:

- 🔥 **Fire** beats 🌿 Nature (burns it)
- 💧 **Water** beats 🔥 Fire (quenches it)  
- 🌿 **Nature** beats 💧 Water (absorbs it)

Classic rock-paper-scissors mechanics, but with real stakes and dragon flavor.

## How It Works

### 1. Tournament Creation
Anyone can create a tournament with:
- Entry fee (can be 0 for free tournaments)
- Player count (2, 4, 8, or 16)

### 2. Join Phase
Players join by paying the entry fee. Tournament auto-starts when full.

### 3. Battle Phase
Each match uses commit-reveal:
1. **Commit**: Both players submit `keccak256(element, salt)`
2. **Reveal**: Both players reveal their element + salt
3. **Resolution**: Winner advances, loser is eliminated

Ties trigger a rematch. Timeouts forfeit to the active player.

### 4. Victory
The last player standing claims the entire prize pool (minus 2.5% protocol fee).

## Features

| Feature | Description |
|---------|-------------|
| **Bracket Tournaments** | 2-16 player elimination brackets |
| **Commit-Reveal** | No frontrunning possible |
| **Timeout Protection** | Claim victory if opponent stalls |
| **Tie Replays** | Same element = new round |
| **Auto-Start** | Tournament begins when full |
| **Fair Shuffle** | Random bracket assignment |

## Contract Interface

```solidity
// Create tournament (entry fee, max players)
function createTournament(uint256 entryFee, uint8 maxPlayers) external returns (uint256);

// Join tournament
function join(uint256 tournamentId) external payable;

// Commit your move (hash your choice)
function commit(uint256 tournamentId, uint8 round, uint8 matchIndex, bytes32 commitment) external;

// Reveal your move
function reveal(uint256 tournamentId, uint8 round, uint8 matchIndex, Element element, bytes32 salt) external;

// Claim win via timeout
function claimTimeout(uint256 tournamentId, uint8 round, uint8 matchIndex) external;

// Helper: compute commitment hash
function computeCommitment(Element element, bytes32 salt) external pure returns (bytes32);
```

## Example Flow

```solidity
// 1. Create 4-player tournament with 0.1 ETH entry
uint256 tournamentId = arena.createTournament(0.1 ether, 4);

// 2. Players join
arena.join{value: 0.1 ether}(tournamentId);

// 3. Generate random salt off-chain
bytes32 salt = keccak256(abi.encodePacked(block.timestamp, msg.sender, "secret"));

// 4. Commit your move (Fire = 0, Water = 1, Nature = 2)
bytes32 commitment = arena.computeCommitment(Element.Fire, salt);
arena.commit(tournamentId, 0, 0, commitment);

// 5. Wait for opponent to commit, then reveal
arena.reveal(tournamentId, 0, 0, Element.Fire, salt);
```

## Security Model

- **Commit-reveal** prevents frontrunning
- **Timeouts** prevent griefing by inactive players
- **No admin keys** — fully permissionless
- **No randomness oracle** — player choice determines outcome
- **Reentrancy safe** — state changes before transfers

## Gas Costs

| Operation | Gas |
|-----------|-----|
| Create Tournament | ~68k |
| Join | ~173k |
| Commit | ~65k |
| Reveal | ~80k |
| Full 4-Player Tournament | ~1.1M total |

## Testing

```bash
forge test -vv
```

24/24 tests passing including fuzz tests.

## Why Dragon's Arena?

Most onchain games require oracles or VRF for randomness. Dragon's Arena doesn't — the "randomness" comes from player psychology. It's simple enough to audit, complex enough to be interesting, and the dragon theme is just fun.

## Roadmap Ideas

- [ ] NFT badges for tournament winners
- [ ] Best-of-3 matches
- [ ] Spectator betting
- [ ] Leaderboard tracking
- [ ] Multi-chain deployment

## License

MIT

---

*May your flames burn bright and your enemies fall.* 🐉🔥
