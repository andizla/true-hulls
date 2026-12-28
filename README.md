# True Hulls

Boats that ride like boats, for Grand Theft Auto VI. A Luau script for [VISE](https://github.com/letilav0/VISE).

The bow comes up when you floor it, the boat works its way over its own bow wave, and then it settles and planes. Let go of the throttle and it carries its speed for a while before it drops back into the water.

It works on all 32 boats in the game. 21 of them have values of their own, 20 of those tuned by hand in the game, and you can change every value for every kind of boat.

## What you need

- VISE with its menu (`vise-menu.asi`). Made and played on VISE 0.9.10. The settings page has been tried against the VISE 1.1.0 libraries outside the game, but the mod has not been played on 1.0 or 1.1 yet.
- A runner that VISE supports. Made and played on VODKA 0.9 with game version 1.0.2.1. Other runners are not tested.

## Install

1. Unpack the zip into the folder with your runner's `.exe`, so that `true_hulls.luau` ends up in `scripts`.
2. Start the game and get in a boat.

To update, copy the new file over the old one. Your settings stay.

To remove it, delete `scripts\true_hulls.luau`. Your settings are in `scripts\.data\true_hulls.json`, which you can delete too. The mod changes no game files and no save games.

## The first run in a boat

The extra top speed is a share of what the boat does by itself, so the mod measures that once for every kind of boat. Hold full throttle in a straight line on open water until the page no longer says "measuring its top speed". Everything else works from the start.

## Settings

**F3**, or **LB + D-pad right**, opens the boat page while you play. The throttle stays yours, so you can change a value at full speed and feel it. If you have set VISE's own menu to LB + D-pad right, choose another combination there, or use F3.

In a boat you change the values for every boat of that kind. On foot you change the common ones, for the boats that have none of their own.

| Setting | What it does |
|---|---|
| Extra top speed | Added to the boat's own top speed |
| Bow rise from a standstill | The push up under the bow when you floor it |
| Bow up, stern down | The bow comes up and the stern digs in before the boat planes, and again when it slows down |
| Slower to get planing | The boat works harder to get up on the water. It always gets there |
| Lift | A push up ahead of the middle, as a fast hull gets from the water |
| Lift starts at | The speed where the lift starts, as a share of the boat's own top speed |
| Bow height | How far ahead the lift pushes at speed. Below 0 the bow goes down |
| Steadier bow | Works against the bow bobbing up and down |
| Glide when you let go | How long a planing boat runs on without throttle |
| Sits lower | A small push down when the boat is nearly still |
| Lift point when slow | Where the lift pushes at low speed |

The page also shows the boat's speed and bow angle, switches the mod off and on, puts values back to default, and has a list that spawns any of the 32 boats ahead of you.

The same settings are in the VISE menu under Extensions & Custom Menus, with plus and minus instead of sliders.

## How it works

The mod changes no boat data. The top speed is the game's own call for it (`MODIFY_VEHICLE_TOP_SPEED`), and everything else is a small force on the hull each tick, only while you are at the wheel, in the water and with the engine running.

When the bow rises, how far, and where the lift acts come from a table for a real 35 ft centre console. It was worked out with Savitsky's planing formulas and checked against published measurements of real boats. It is scaled by the length of each boat (the Froude number), so a small boat gets over the hump at a lower speed than a big one. Jet skis and boats that never plane, such as the pontoon, are left out of the parts that do not suit them.

## Known limits

- Bow angles and forces are tuned by feel on top of the game's own water. This is not a simulation.
- Another mod that changes boat top speed or handling will pull against this one.
- For offline play. It has not been tried with any multiplayer mod.

If something is wrong, open an issue with the lines that start with `true hulls:` from `vise.log`.

## Tests

`python test/test_pure.py` runs the mod's calculations against worked values, without the game. It needs Python 3 and nothing else.

## Credits

- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script extender, its menu and the page kit the settings are drawn with. None of its code is included here.
- [OpenPlaning](https://github.com/elcf/python-openplaning) by elcf: the constants in Savitsky's formulas were read from it. None of its code is included here.
- Measurements the table was checked against: a [15 ft Glastron](https://arxiv.org/pdf/1808.03313), two tank model studies ([1](https://www.mdpi.com/2077-1312/9/5/481), [2](https://www.mdpi.com/2077-1312/13/3/438)) and boat tests on [BoatTEST](https://boattest.com).

## License

[GNU AGPL 3.0](LICENSE) or later. You may use, change and share it. If you share a changed version, or run one on a server that others play on, you have to offer them its source under the same license.

True Hulls is a fan-made mod. It is not made or endorsed by Rockstar Games or Take-Two Interactive.
