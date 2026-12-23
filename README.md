# Suwana Helper Hub (Roblox Luau)

![Status](https://img.shields.io/badge/Status-Active-brightgreen) ![Language](https://img.shields.io/badge/Luau-Roblox-blue)

Modular Roblox client UI & utility hub that integrates cleanly into Slot #18 (**`หน้าถัดไป`**) of the 6×3 `MainMenu` (`☰`), uniting **AutoConsume**, **OreESP**, **HorseStamina**, **AutoMiner**, **AutoCultivation**, and **AutoFishing** under a single native `ThaiUI` tabbed window with synchronous kill-old-instance lifecycle on re-run.

---

## Core Features

1. **Native `MainMenu` Integration (`หน้าถัดไป` — Slot #18)**
   - Fits directly into the final visible cell of the 6×3 `MainMenu` grid without overflow.
   - Styled with `ReplicatedStorage.ThaiUI` tokens (`Color`, `Font`, `stroke`) and wired via `LocalPlayer.MenuCommand` + `F6` hotkey.
   - Shows live active-feature count badge (`1 ON` / `2 ON`).
2. **Modular `AutoConsume` (`src/modules/AutoConsume.luau`)**
   - Tracks `LocalPlayer` attributes `Hunger` & `Thirst` (`0–100`) via `GetAttributeChangedSignal`.
   - Automatically triggers `ThaiBag.Remotes.Action:FireServer("hot", 1)` (Food) and `("hot", 2)` (Water) when below configurable thresholds (`-5% / +5%`).
   - Respects `FoodEatReadyAt` dish cooldown, eat/drink animation durations, alive check, and empty-slot backoff.
3. **Modular `OreESP` (`src/modules/OreESP.luau`)**
   - Tracks `MiningOre` models via `CollectionService` (`GetTagged`, `InstanceAdded`, `InstanceRemoved`) with zero `workspace:GetDescendants()` scanning.
   - Reads all 10 ore definitions dynamically from `ReplicatedStorage.MiningSystem.OreConfig`.
   - Uses a **26-Highlight distance-prioritized pool** to stay safely below Roblox's 31-Highlight engine cap while rendering `BillboardGui` labels for all matching ores in range.
   - Supports through-walls toggle (`AlwaysOnTop` / `Occluded`), distance stepper (`50–400m`), quick presets (`All` / `Rare+` / `None`), and per-ore filtering.
4. **Modular `HorseStamina` (`src/modules/HorseStamina.luau`)**
   - Tracks all `RideableHorse` models via `CollectionService` (`GetTagged`, `InstanceAdded`, `InstanceRemoved`).
   - Sets `StaminaMultiplier` up to `10` (`1,000/1,000` cap in `HorseRideClient`) with race-condition guard against server default overwrites and restores original values when toggled off.
5. **Modular `AutoMiner` (`src/modules/AutoMiner.luau`)**
   - Supports both **RedCliff (`ผาแดง`)** and **Main Cave (`ถ้ำหลัก`)** with region filter + automatic `PickaxeConfig` `minPickaxe` level check.
   - Solves walkable **Stand-Points** via 8-way radial floor/headroom raycasts, runs dual-pass `PathfindingService` (`AgentCanJump = false` first to stop random jumping), and uses a 3-strike Stuck Watchdog (raycast sidestep → repath → 30s blacklist).
   - Supports rarity-first priority (`แก้วมณีนาคราช > เหล็กไหล > ไพลินจันท์ > ทับทิมสยาม > เพชร > มรกต > ชาดผาแดง > ทองคำ > เหล็ก > ทองแดง`) with mid-walk preemption if a rarer ore spawns, or toggleable `Nearest` mode.
   - Offers 2 modes: `เดินหาแร่` (Smart Path) and `ขุดใกล้ตัว` (Assist Only).
6. **Modular `AutoCultivation` (`src/modules/AutoCultivation.luau`)**
   - Supports all 4 `PhysicalCultivation` lines: **Strength** (`CultPunchTarget` M1), **Durability** (exact `"ram"` -> `"brace"` timing), **TrackRun** (`Config.TRACK` rounded-rect centerline for Stamina + Agility together), and **FreeRun** (Stamina anywhere).
   - Built-in **Auto-Rest Safety** walks to `CultRestSpot` when fatigue/injury reaches threshold (preventing 180s faint blackout) + optional **Auto-Promote** and 1-click Dojo navigation.
7. **Modular `AutoFishing` (`src/modules/AutoFishing.luau`)**
   - Configurable Hotbar Rod Slot (`1–5`, default Slot `3` for `FishingRod_Naga`), Set Fishing Spot (`CFrame` + water facing), Set Sell Spot (`CFrame`), and configurable Cast Power (`20–100%`).
   - Reads live fishing state via `FishingAnimator.Bridge` (`idle`/`charging`/`waiting`/`bite`/`reel`/`catching`) and runs a 60 FPS PD-controller over `PlayerGui.FishingGui` green catch zone vs fish marker.
   - Monitors `ThaiBag.Remotes.Sync` for exact bag-full detection, walks to Sell Spot, sells all fish via `FishBuyer.Trade ("SellAll")`, and returns to Fishing Spot.
8. **Synchronous Kill-Old-Instance & Clean Lifecycle**
   - Registers `_G.__SUWANA_HELPER_HUB_STOP__` (and `getgenv` if available) so re-running synchronously kills the old instance (releases mouse, restores `WalkSpeed`, stops `MoveTo`, cancels threads, disconnects all events, clears highlights/billboards/GUI) before starting fresh.

---

## Project Structure

```text
suwana-helper-hub/
├── src/
│   ├── init.client.luau          # Entrypoint wiring MenuHub + modules (StarterPlayerScripts)
│   ├── ui/
│   │   └── MenuHub.luau          # Slot #18 tile + pluggable tabbed ThaiUI modal
│   └── modules/
│       ├── AutoConsume.luau      # Hunger/Thirst monitor & hotbar auto-consume module
│       ├── OreESP.luau           # CollectionService Ore ESP with 26-Highlight pool
│       ├── HorseStamina.luau     # CollectionService RideableHorse 1,000 stamina module
│       ├── AutoMiner.luau        # RedCliff & Cave anti-stuck pathfinding + rarity priority
│       ├── AutoCultivation.luau  # PhysicalCultivation 4-line trainer + Auto-Rest safety
│       └── AutoFishing.luau      # Rod slot, Fishing/Sell spots, PD reel minigame & auto-sell
├── dist/
│   └── SuwanaHelperHub.lua       # Single-file standalone bundle (ready to run directly)
├── .gitignore
└── README.md
```

---

## Module API Reference

### `AutoConsume` (`src/modules/AutoConsume.luau`)
| Function | Description |
|---|---|
| `AutoConsume.new(overrides?)` | Create instance with optional config overrides |
| `:readPercent(attrName)` | Read `Hunger` or `Thirst` attribute safely clamped `0–100` |
| `:getStatus()` | Return `{ hunger, thirst, isHungerLow, isThirstLow }` |
| `:isFoodOnCooldown()` | Check `FoodEatReadyAt` against `workspace:GetServerTimeNow()` |
| `:useSlot(slot)` | Fire `ThaiBag.Remotes.Action("hot", slot)` |
| `:tryUseStat(...)` | Check threshold, cooldown, and empty-slot backoff before using |
| `:evaluateAndConsume()` | Prioritize lower stat and consume without animation overlap |
| `:setEnabled(bool)` / `:isEnabled()` | Toggle auto-consume and reset backoff when re-enabled |
| `:mountTab(page, ThaiUI, helpers, onChange)` | Build tab UI inside `MenuHub` and return refresher callback |
| `:start()` / `:destroy()` | Start/stop attribute listeners and polling thread cleanly |

### `OreESP` (`src/modules/OreESP.luau`)
| Function | Description |
|---|---|
| `OreESP.new(parent, ThaiUI, overrides?)` | Initialize 26-Highlight pool and load `OreConfig` |
| `:getOreColor(oreId)` | Resolve brightest cave-visible color (`Tiers` → `light` → `glint` → `vein`) |
| `:isRareOre(oreId)` | Return `true` for non-common or tiered ores |
| `:update()` | Sort nearby `MiningOre` nodes, assign top 26 highlights, update billboards |
| `:clear()` | Disable all highlights and destroy active billboards |
| `:selectPreset("all" \| "rare" \| "none")` | Apply quick ore filter preset |
| `:setEnabled(bool)` / `:isEnabled()` | Toggle ESP state |
| `:mountTab(page, ThaiUI, helpers, onChange)` | Build tab UI inside `MenuHub` and return refresher callback |
| `:start()` / `:destroy()` | Manage `CollectionService` listeners, loop thread, and cleanup |

### `HorseStamina` (`src/modules/HorseStamina.luau`)
| Function | Description |
|---|---|
| `HorseStamina.new(overrides?)` | Create instance (default `TARGET_MULT = 10` → `1,000` stamina) |
| `:enforce(horse)` | Lock `StaminaMultiplier` attribute to target multiplier |
| `:applyAll()` | Apply target multiplier (or restore original values when disabled) |
| `:trackHorse(horse)` / `:untrackHorse(horse)` | Attach/detach `GetAttributeChangedSignal` per `RideableHorse` |
| `:getTrackedCount()` | Return count of active rideable horses in workspace |
| `:setEnabled(bool)` / `:isEnabled()` | Toggle boost ON/OFF cleanly |
| `:mountTab(page, ThaiUI, helpers, onChange)` | Build tab UI inside `MenuHub` and return refresher callback |
| `:start()` / `:destroy()` | Start/stop `CollectionService` listeners and clean up all connections |

### `AutoMiner` (`src/modules/AutoMiner.luau`)
| Function | Description |
|---|---|
| `AutoMiner.new(overrides?)` | Create instance (default region `RedCliff`, Smart Path enabled) |
| `:findStandPoint(node, origin, char)` | 8-way radial floor + headroom raycast solver inside `SwingReach` |
| `:computeSmartPath(fromPos, toPos)` | Dual-pass `PathfindingService` (`AgentCanJump = false` → fallback `true`) |
| `:sidestepUnstuck(char, hum, hrp)` | Raycast-guided lateral/back sidestep to clear rock corners without jumping |
| `:getOrePriority(oreId)` / `:hasRarerTarget(...)` | Rank ores by `tier > rarity > value` and preempt mid-walk if rarer ore spawns |
| `:isNodeMineable(node, pickLv)` | Filter by region, `minPickaxe` level, and 30s unreachable blacklist |
| `:walkToNode(node)` / `:mineNodeInReach(node)` | Anti-stuck navigation + legal `mineTime` `SwingRequest` loop |
| `:mountTab(page, ThaiUI, helpers, onChange)` | Build tab UI inside `MenuHub` and return refresher callback |
| `:start()` / `:destroy()` | Start/stop `CollectionService` tracking and worker thread cleanly |

### `AutoCultivation` (`src/modules/AutoCultivation.luau`)
| Function | Description |
|---|---|
| `AutoCultivation.new(overrides?)` | Initialize cultivation trainer and compute `Config.TRACK` centerline waypoints |
| `:doStrength()` / `:doDurability()` | Punch `CultPunchTarget` (auto-equip fists) / auto-brace on `"ram"` timestamp |
| `:doTrackRun()` / `:doFreeRun()` | Sprint around dojo track (`Stamina` + `Agility`) or run circle anywhere (`Stamina`) |
| `:shouldRest()` / `:doRest()` | Monitor `fatigue`/`injury` and rest at `CultRestSpot` before hitting `FAINT = 100` |
| `:tryAutoPromote()` | Automatically invoke `Request("promote", line)` when requirements are met |
| `:mountTab(page, ThaiUI, helpers, onChange)` | Build tab UI inside `MenuHub` and return refresher callback |
| `:start()` / `:destroy()` | Manage `CultEvent`, `Heartbeat`, and worker thread cleanup |

### `AutoFishing` (`src/modules/AutoFishing.luau`)
| Function | Description |
|---|---|
| `AutoFishing.new(overrides?)` | Initialize fishing loop (default `ROD_SLOT = 3`, `CAST_POWER = 75%`) |
| `:setFishingSpotHere()` / `:setSellSpotHere()` | Save current `CFrame` (position + facing) for fishing & selling |
| `:ensureRodEquipped()` | Equip `FishingRod*` via `ThaiBag` configured Hotbar slot |
| `:findReelElements()` / `:playReelMinigame()` | Locate `FishingGui` green catch zone + fish marker and run 60 FPS PD lock |
| `:isBagFull()` / `:sellAllFishNow()` | Detect bag full via `ThaiBag.Sync`, walk to Sell Spot, and invoke `FishBuyer.Trade("SellAll")` |
| `:mountTab(page, ThaiUI, helpers, onChange, closePanel)` | Build tab UI inside `MenuHub` and return refresher callback |
| `:start()` / `:destroy()` | Manage `BagSync`/`BuyerOpen` listeners, mouse release, and worker thread cleanup |

### `MenuHub` (`src/ui/MenuHub.luau`)
| Function | Description |
|---|---|
| `MenuHub.new(options?)` | Mount Slot #18 tile in `MainMenu` and create `SuwanaHelperGui` |
| `:addTab(id, title, isEnabledProvider?)` | Register a new tab page and auto-rebalance tab bar widths |
| `:getUIHelpers()` | Return shared `ThaiUI` builders (`makeStepperRow`) |
| `:selectTab(id)` / `:setOpen(bool)` | Switch active tab or open/close hub modal |
| `:refresh()` / `:mount(defaultTabId?)` | Sync all module refreshers and active badge count |
| `:destroy()` | Disconnect all signals and run registered module cleanups |

---

## Quick Start

### Option A — Modular (Roblox Studio / Rojo)
1. Place the `src/` folder inside `StarterPlayer/StarterPlayerScripts/SuwanaHelperHub` (with `init.client.luau` as the `LocalScript` and `ui/` + `modules/` as `ModuleScript` children).
2. Press Play → open **`☰` → `หน้าถัดไป`** or press **`F6`**.

### Option B — Single-File Bundle (`dist/SuwanaHelperHub.lua`)
Run [dist/SuwanaHelperHub.lua](dist/SuwanaHelperHub.lua) directly on the client, or load via GitHub Raw URL:
```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/MatTew-png/suwana-helper-hub/main/dist/SuwanaHelperHub.lua?t=" .. os.time()))()
```

---

## Tech Stack
- **Language:** Luau (`--!strict` on modular source files)
- **Services:** `Players`, `ReplicatedStorage`, `CollectionService`, `StarterGui`, `TweenService`, `UserInputService`
- **Design System:** Native `ReplicatedStorage.ThaiUI`
