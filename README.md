# MikeMod

A World of Warcraft: Forever addon that finds the best gear you own for your spec and puts it on, using [Pawn](https://www.curseforge.com/wow/addons/pawn) scores.

It looks at what you're wearing, what's in your bags and what's in your bank.

## Requirements

- World of Warcraft: Forever
- Pawn 2.14.3 or later (for its Forever class scales)
- An English game client, for the fishing and profession checks

## Commands

`/mm` and `/mikemod` are the same command.

| Command | What it does |
| --- | --- |
| `/mm` | Shows the best set for your current spec: the talent tree you've put the most points in. |
| `/mm equip` | Equips that set. |
| `/mm <spec>` | Shows the best item for each slot for a spec you name, with its Pawn score and what it would replace. For example `/mm fury` or `/mm holy`. |
| `/mm equip <spec>` | Equips that set. |
| `/mm fishing` | Shows your best fishing pole and any gear with a Fishing bonus. |
| `/mm equip fishing` | Equips the fishing gear. |
| `/mm unused` | Lists gear that isn't in the best set for any spec of your class. |
| `/mm config` | Opens the settings panel (also under Options > AddOns > MikeMod). |
| `/mm help` | Lists the commands and the spec names for your class. |

A spec can be typed as its name, the start of its name (`prot`), or its number (`2`). Druids can use `cat` and `bear` for the two Feral scales, and rogues can use `combat`.

## The bank

The game only lets addons see the bank while it's open, so MikeMod remembers what was in it the last time you opened it. Open the bank once on each character to get started.

- Sets, tooltips and `/mm unused` all count bank gear. `/mm` and `/mm unused` mark it `(in bank)`.
- `/mm equip` at the bank equips from the bank too. Away from the bank it equips the best of what's on you, and tells you if the bank has something better.
- Only your character's own bank is read, not an account-wide one.

## Set bonuses

Pawn scores stats only, so set bonuses don't count when gear is chosen. MikeMod warns you instead:

- `/mm` says when the set it shows would break a bonus you have now, when it completes one, and when you own enough pieces for a bonus it passes up.
- An upgrade on a tooltip gets an extra line if the swap would break or complete a bonus.

A bonus you're already wearing doesn't show how many pieces it needs, so MikeMod learns that the first time it sees the bonus on a set you aren't wearing enough of. Until then it says a change "may" break the bonus. The warnings can be turned off in the settings panel.

## Upgrades on tooltips

Item tooltips get a line for each of your specs that could use the item, saying how much it would raise or lower that spec's set and what it would replace:

```
MikeMod: Protection upgrade, +12.4, replaces Old Shield
MikeMod: Fury -31.0, worse than Bonescraper
```

An item counts as an upgrade for a spec if adding it to everything you own changes that spec's best set and raises the set's total score. Because whole sets are compared, a shield is judged against the shield in your bags even while you're holding a two-hander.

- A negative number is how much the spec's set total would drop if the set used the item anyway.
- Gear you already own shows which specs' best sets use it.
- Items above your level show the level they become an upgrade at.
- Nothing is added during combat.

The settings panel can turn the tooltip lines off, or list every spec, including the ones that can't use the item.

## How it chooses

- **Scores** come from Pawn's built-in scales for each spec of your class.
- **Your spec** is the talent tree with the most points. A Feral druid gets the damage (cat) set; ask for `bear` to get the tank set.
- **Rings and trinkets:** the two highest-scoring items.
- **Weapons** follow a style per spec:
  - Arms, Retribution and Enhancement take the best two-hander, unless a one-hander outscores it on its own.
  - Protection (warrior and paladin), Holy paladins and rogues take a main hand and an off hand whenever you have a main-hand weapon. The two Protection specs only take a shield in the off hand, never a weapon.
  - Other specs take whichever totals higher: the two-hander, or main hand plus off hand.
  - A weapon in the off hand counts at half its score, since it hits for about half damage.
- **Ranged weapons, wands and relics** go in the ranged slot by score, for classes whose scales score them.
- **Ties** go to what you're already wearing, so nothing is swapped without a gain.
- **Fishing** takes the pole with the highest Fishing bonus, then the highest bonus in each other slot. Slots with no fishing gear are left alone.
- **Unused** leaves out profession tools (mining picks, skinning knives, blacksmith hammers and so on), fishing poles, and gear with a Fishing, Skinning, Mining or Herbalism bonus. Items above your level are listed with a note, since they may be upgrades later.

## Limits

- Only warriors have been tested in the game so far.
- Set bonuses are warned about, not scored. The best set can still break one.
- It checks an item's level requirement, but not whether you've trained that weapon or armor type. The game refuses anything you can't use.
- Warriors' ranged slot is left alone, because Pawn's warrior scales don't score ranged weapons.
- Rogue off-hand-only weapons are skipped, because Pawn scores those with a separate off-hand scale.
- It won't swap gear in combat.
- Equipping a bind-on-equip item binds it. The game asks you to confirm first.

## Install

Clone or copy this folder into your AddOns folder, named `MikeMod`:

```
git clone https://github.com/mpattee/mikemod.git "<WoW folder>/_forever_/Interface/AddOns/MikeMod"
```

## Credits

- Scoring is done by [Pawn](https://www.curseforge.com/wow/addons/pawn).
- The list of profession tool item IDs comes from the tool data in the OneForAll addon.

## License

MIT. See [LICENSE](LICENSE).
