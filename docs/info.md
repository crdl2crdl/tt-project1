*The only winning move is the one nobody else makes.*

## How it works

Race Conditional is a sealed-bid collision game for 2 to 5 players, inspired by how
network collisions work: if two devices transmit at once, nobody gets through.

Each round, every player secretly decides to **ASK** or **PASS**. A random
entity may also ask, and **the entity has priority over everyone**.

At the start of every round, the entity's chance of asking is re-rolled:
25%, 50% or 75%. With "show odds" on, the odds are shown as bars that
alternate with the player number during every turn, so each decision is a
gamble with known odds:

| Bars | Segments lit | Entity's chance this round |
|---|---|---|
| 1 | bottom | 25% |
| 2 | bottom + middle | 50% |
| 3 | bottom + middle + top | 75% |

Results:

| Result on display | Meaning |
|---|---|
| `E` alternating with a player number | The entity asked and blocked every asker. Exactly one player passed: **that player scores a point** |
| `E` alone | The entity asked and blocked every asker. Two or more players passed: the passers collide, nobody scores |
| Player number (1-5) | No entity, and exactly one player asked: they beat the odds and score **1, 2 or 3 points** (see below). Their new score then flashes with the dot. |
| `C` | No entity, and two or more players asked: collision, nobody scores |
| `0` | No entity, and nobody asked |

Passers collide just like askers: whichever way you bid, you only score if
you are the only one who bid that way. So even when the entity is very likely
to ask, passing is not a safe bet, because everyone else may pass too.

Asking is riskier the more likely the entity is to ask, so a lone asker who
beats the odds is paid by the risk they took:

| Entity's chance | Points for a lone asker |
|---|---|
| 25% (1 bar) | 1 |
| 50% (2 bars) | 2 |
| 75% (3 bars) | 3 |

A lone passer always scores 1 point. In practice mode (entity off) a lone
asker always scores 1, since there is no risk. With the odds hidden, the
points still follow the odds, so a lone asker finds out how big the risk was
when their new score flashes.

The first player to reach the winning score wins. With more players it is
harder to be the only one bidding one way, so the target is lower, which
keeps every game at roughly 20-30 rounds:

| Players | Winning score |
|---|---|
| 2 | 9 |
| 3 | 6 |
| 4 | 4 |
| 5 | 3 |

Scores stop at the winning score. Only one player can score each round, so
there is always a single champion: the game-over screen shows their number
with the dot lit until RESET.

### Every way to score a point

There are exactly two ways to score, and both need you to be **alone** in
your choice:

| # | You... | Everyone else... | The entity... | You score | Display |
|---|---|---|---|---|---|
| 1 | **ask** | passes | stays quiet | **1 / 2 / 3** at 25 / 50 / 75% odds (1 with the entity off) | Your number, then your new score with the dot |
| 2 | **pass** | asks | asks | **1** | `E`, alternating with your number |

Every other round scores nothing for anyone:

| Round | Why nobody scores | Display |
|---|---|---|
| Two or more ask, the entity stays quiet | The askers collide | `C` |
| Nobody asks, the entity stays quiet | Nobody tried | `0` |
| Two or more pass, the entity asks (including everyone passing) | The passers collide, and every asker is blocked | `E` alone |
| Everyone asks, the entity asks | Every asker is blocked, and there is no passer | `E` alone |

Example with 3 players, where only player 2 asks:

- The entity stays quiet: player 2 is the lone asker and scores 1, 2 or 3 points.
- The entity asks: player 2 is blocked, and players 1 and 3 both passed, so they collide. Nobody scores.

So whatever you choose, you are betting on two things at once: what the
entity will do, and what everyone else will do.

The random entity uses an 8-bit LFSR that runs every clock cycle. It is only
read when the last player finishes their turn, so human timing makes it
unpredictable.

## How to test

Set the project clock to **1 kHz** in the Tiny Tapeout commander, then press RESET.

1. Set switches 3-4 for the number of players, switch 5 to turn the entity on,
   and switch 6 to show the odds. Don't change the number of players during
   a game: it also sets the winning score. Press RESET to start over instead.
2. The display shows `-`: make sure ASK (switch 1) and CONFIRM (switch 2) are off.
3. The display shows `1` (alternating with the odds bars, if shown): player 1 sets ASK (on = ask, off = pass), then flips CONFIRM on.
   Other players look away.
4. The display shows `-`: player 1 turns both switches off again, so nobody can see their bid.
5. Repeat for each player. After the last player turns both switches off, the
   round's result appears (see the Results table above). If someone reached
   the winning score, the game-over screen shows the champion instead.
6. Flip CONFIRM on and off to start the next round.

Turn on switch 7 at any time to see the scores: the display cycles through
each player number, then their score with the dot lit. Switch 8 pauses the cycle.
The game is frozen while the score view is on.

| Switch | Function |
|---|---|
| 1 (`ui_in[0]`) | ASK |
| 2 (`ui_in[1]`) | CONFIRM |
| 3-4 (`ui_in[3:2]`) | Players: 00=2, 01=3, 10=4, 11=5 |
| 5 (`ui_in[4]`) | Entity on (off = practice mode, the entity never asks) |
| 6 (`ui_in[5]`) | Show the odds (off = odds are still random each round, but hidden) |
| 7 (`ui_in[6]`) | Score view |
| 8 (`ui_in[7]`) | Pause score view |

## External hardware
Tried to keep within the demoboard so it just uses the demoboard's DIP switches and 7-segment display.
