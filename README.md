# True Hulls

Boats that handle like boats, for Grand Theft Auto VI. True Hulls is a Luau script and a small plugin for [VISE](https://github.com/letilav0/VISE).

Floor it and the bow rises, the boat climbs over its own bow wave, then levels out and planes. Let go of the throttle and it keeps gliding for a while before it settles back into the water.

All 29 boats in the game that have an engine are supported. 21 have their own values, 20 of them tuned by hand in the game. You can change every value for every type of boat.

The splashes are bigger too. The bow spray is 60% bigger and the propeller spray 20%. On the fastest boats the bow spray keeps growing up to 126 km/h. The foam trail behind the boat is bigger as well.

## Requirements

- **VISE with its menu** (`vise-menu.asi`). Developed and played on VISE 0.9.10. The settings page has been tested outside the game against the VISE 1.1.0 libraries, but the mod has not been played on 1.0 or 1.1 yet.
- **A runner that VISE supports.** Developed and played on VODKA 0.9 with game version 1.0.2.1. Other runners are untested.
- **Game version 1.0.2.1 for the splashes.** On any other version they stay as the game has them.

## Installation

1. Extract the zip into the folder that contains your runner's `.exe`. `true_hulls.luau` should end up in `scripts` and `true_hulls_splash.asi` in `plugins`.
2. Start the game and get in a boat.

**Update:** replace the old files with the new ones. Your settings are kept.

**Uninstall:** delete `scripts\true_hulls.luau` and `plugins\true_hulls_splash.asi`. Delete only the second one if you want the game's own splashes back. To remove your settings as well, delete `scripts\.data\true_hulls.json`. The mod doesn't change any game files or saves.

## First run

Extra top speed is a percentage of the boat's own top speed, so the mod has to measure that once for each type of boat. Hold full throttle in a straight line on open water until the page stops saying "measuring its top speed". Everything else works right away.

## Settings

Press **F3** or **LB + D-pad right** to open the boat page while you play. You keep control of the throttle, so you can change a value at full speed and feel the difference immediately. If VISE's own menu is already set to LB + D-pad right, give it another combination or use F3.

In a boat, your changes apply to every boat of that type. On foot, you edit the shared values, which are used by boats without values of their own.

| Setting | What it does |
|---|---|
| Extra top speed | Adds to the boat's own top speed |
| Bow rise from a standstill | How hard the bow is pushed up when you floor it |
| Bow up, stern down | Raises the bow and digs in the stern before the boat planes, and again as it slows down |
| Slower to get planing | Makes the boat work harder to get on plane. It always gets there |
| Lift | Upward push ahead of the boat's middle, like the lift a fast hull gets from the water |
| Lift starts at | The speed where lift begins, as a percentage of the boat's own top speed |
| Bow height | How far forward the lift acts at speed. Values below 0 lower the bow |
| Steadier bow | Reduces bobbing at the bow |
| Glide when you let go | How long a planing boat keeps running without throttle |
| Sits lower | Pushes the boat down slightly when it is almost still |
| Lift point when slow | Where the lift acts at low speed |

The page also lets you:

- see the boat's speed and bow angle
- turn the mod on or off
- reset values to default
- spawn any of the game's 32 boats ahead of you (the mod does nothing for the three without an engine: the kayak, the flamingo and the towring)

The same settings are in the VISE menu under **Extensions & Custom Menus**, with plus and minus buttons instead of sliders.

## How it works

The script doesn't edit any boat data. Top speed is set with the game's own function, `MODIFY_VEHICLE_TOP_SPEED`. Everything else is a small force applied to the hull each tick, and only while you are at the wheel, in the water and with the engine running.

A table for a real 35 ft centre console decides when the bow rises, how far it rises and where the lift acts. The table was calculated with Savitsky's planing formulas and checked against published measurements of real boats. It is scaled to each boat's length using the Froude number, so a small boat gets on plane at a lower speed than a big one.

The splashes are done by the plugin in `splash`. Once the game has loaded its spray sizes, the plugin changes those numbers in memory, and only if they are the game's own. No file is changed, so the next start without the plugin has the game's splashes again. Seaplanes and submarines use the same numbers, so their spray is bigger too.

Jet skis, and boats that never plane, such as the pontoon, skip the effects that don't suit them.

## Known limitations

- This is not a simulation. Bow angles and forces are tuned by feel on top of the game's own water.
- Other mods that change boat top speed or handling will conflict with this one. If another mod has already changed the splashes, they are left alone.
- The mod is made for offline play and has not been tested with any multiplayer mod.

Found a problem? Open an issue and include the lines from `vise.log` that start with `true hulls`.

## Tests

```
python test/test_pure.py
```

This checks the mod's calculations against worked values, without the game. It only needs Python 3.

The plugin is written in Rust and has no dependencies. In the `splash` folder, `cargo test` runs its tests and `cargo build --release` makes `true_hulls_splash.dll`, which is installed as `true_hulls_splash.asi`.

## Credits

- [VISE](https://github.com/letilav0/VISE) by letilav0 (MIT): the script extender, its menu, its plugin interface and the page kit used to draw the settings. None of its code is included here.
- [OpenPlaning](https://github.com/elcf/python-openplaning) by elcf: the source for the constants in Savitsky's formulas. None of its code is included here.
- Measurements used to check the table: a [15 ft Glastron](https://arxiv.org/pdf/1808.03313), two tank model studies ([1](https://www.mdpi.com/2077-1312/9/5/481), [2](https://www.mdpi.com/2077-1312/13/3/438)) and boat tests from [BoatTEST](https://boattest.com).

## License

[GNU AGPL 3.0](LICENSE) or later. You may use, change and share this mod. If you share a modified version, or run one on a server that others play on, you must offer them its source code under the same license.

True Hulls is a fan-made mod. It is not made or endorsed by Rockstar Games or Take-Two Interactive.
