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
| `/mm show` | Opens a window of the gear you have on and in your bags, showing which specs use each piece. The settings panel has a button for it too. |
| `/mm config` | Opens the settings panel (also under Options > AddOns > MikeMod). |
| `/mm help` | Lists the commands and the spec names for your class. |

A spec can be typed as its name, the start of its name (`prot`), or its number (`2`). Druids can use `cat` and `bear` for the two Feral scales, and rogues can use `combat`.

## The bank

The game only lets addons see the bank while it's open, so MikeMod remembers what was in it the last time you opened it. Open the bank once on each character to get started.

- Sets, tooltips and `/mm unused` all count bank gear. `/mm` and `/mm unused` mark it `(in bank)`.
- `/mm equip` at the bank equips from the bank too. Away from the bank it equips the best of what's on you, and tells you if the bank has something better.
- Only your character's own bank is read, not an account-wide one.

## Set bonuses

A set bonus that is plain stats, like "+40 Attack Power", is scored with the spec's Pawn weights and counts when gear is chosen. MikeMod wears the pieces for a bonus when the bonus is worth more than the score those pieces give up, and picks the cheapest pieces when you own more than the bonus needs. `/mm` lists the bonuses it counted, and an upgrade's gain on a tooltip includes them.

A bonus that isn't stats, like a proc or "Improves your Taunt", can't be scored. For those MikeMod warns you instead:

```
Breaks set bonus: Battlegear of Might (3, 5)
Passes up set bonus: Battlegear of Might (5), -11.0 to wear
MikeMod: Arms: breaks Battlegear of Might (5)
```

The number in brackets is the pieces the bonus needs. "To wear" is the score the set would lose by wearing that many pieces, so you can judge whether the bonus is worth it. Passed-up bonuses that can be scored are listed too. Their value is already counted, so the number is how far short they fall.

When the best set isn't what you have on, `/mm` also shows the score of what you're wearing for that spec, set bonuses included.

A bonus you're already wearing doesn't show how many pieces it needs, so MikeMod learns that the first time it sees the bonus on a set you aren't wearing enough of. Until then the bonus isn't scored, and a change "may" break it. The warnings can be turned off in the settings panel.

## The gear window

`/mm show` opens a window with an **All** tab and a tab for each spec.

A spec's tab shows its best set, the same one `/mm <spec>` prints, with an **Equip** button. As with `/mm equip`, gear in the bank is only equipped while the bank is open.

The All tab lists the gear you have on and in your bags, with the specs whose best set uses it. The list is grouped by slot, with what you're wearing first in each group, so you can see what an unused piece is losing to. Gear in the bank is listed only when a spec uses it.

Every spec of your class counts, not just the one your talents are in. The checkboxes along the top choose which specs you care about, and are saved per character. Gear that only an unticked spec would use shows as unused. The choice also applies to `/mm unused` and to item tooltips. `/mm <spec>` still works for every spec.

If your character knows Disenchant, unused gear in your bags that can be disenchanted gets a button. One click disenchants one item, straight away and with no confirmation. **It can't be undone.**

While a vendor is open, unused gear in your bags also gets a **Sell** button. You can undo a sale from the vendor's buyback tab.

Some unused gear might still be worth keeping, so its buttons only work while you hold Shift, and the window says why:

- it needs a higher level than yours
- it's part of a set
- it's a trinket, a ranged weapon or an off-hand weapon that Pawn doesn't score
- it's epic

Profession gear never gets either button. The window closes when combat starts.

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

- Only warriors and druids have been tested in the game so far.
- Only set bonuses that are plain stats are scored. The rest are warned about, and the best set can still break one.
- It checks an item's level requirement, and that plate (warriors and paladins) and mail (hunters and shamans) can't be worn before level 40. It doesn't check whether you've trained that weapon or armor type. The game refuses anything you can't use.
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
