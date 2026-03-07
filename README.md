# Slot Roguelite

A slot machine roguelite game inspired by CloverPit, built with [LOVE2D](https://love2d.org/).

## Concept

Spin the reels. Build your run. Each spin reveals symbols that trigger effects, combos, and synergies. Survive long enough to reach the boss.

## Running

```
love .
```

Requires LOVE2D 11.4+.

## Structure

```
main.lua          -- entry point
conf.lua          -- window configuration
src/
  states/
    game.lua      -- main game state
  ui/
    slotmachine.lua -- slot machine UI component
```
