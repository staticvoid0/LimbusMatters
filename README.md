# LimbusMatters 1.2™

**A Limbus progress tracker for Windower 4 (Final Fantasy XI).**

LimbusMatters™ helps you keep track of your progress through **Temenos** and **Apollyon** without having to remember which data you've collected or which chest should come next; With the help of this addon you no longer need to reference the information, it is right in front of you.

## Features

- **Limbus data tracking:** Displays floor data for Temenos and Apollyon, with visual indicators for collected data.
- **Chest rotation tracking:** The silver arrow points to the next chest in the rotation, including after an opening with a Code. Temenos cycles through N4 → W4 → E4 → C3 → N4. Apollyon cycles through NW5 → SW4 → NE5 → SE4 → NW5. The gold arrow tracks the last 5k reward separately.
- **Weekly climb tracking:** Shows progress toward the five weekly climbs for each Limbus area.
- **Code status:** Displays Code acquisition status separately for Temenos and Apollyon.
- **Multi-character synchronization:** Share chest-opening order with your other running Windower characters using a single command.
- **Persistent settings:** Retains tracked progress and chest-order settings between sessions.

## Screenshots

![LimbusMatters Display](screenshots/preview.png)git

## Command

| Command | Description |
| --- | --- |
| `//lm sync` | Sends the chest-opening order from the character issuing the command to all other characters currently running LimbusMatters™. |
| `//lm matters / history` | Displays the full history of matters received each week from both Limbii. |
| `//lm status` | Shows floor progress, missing names and unconfirmed characters. |
| `//lm full` | Lists the complete set count, each character's missing floors and any unconfirmed characters, even in the lobby. |
| `//lm full off` / `//lm full on` | Saves this character's Full Data chat and celebration preference. The HUD, group reporting and floor chimes stay active. Defaults to on. |
| `//lm bars off` / `//lm bars on` | Saves the bar hint preference for this character. Floor and collection confirmations stay active. |
| `//lm floor SE2` | Sets the group display to the specified floor until the next warp. Accepts labels such as `N4` or `N-4` in Temenos. |
| `//lm regroup` | Rebuilds the expected roster after a deliberate party or alliance change. Run on every participating client. |
| `//lm group off` / `//lm group on` | Switches between personal and group alerts for the current session. Group tracking starts enabled. |

### Group floor data

Load the same version on all characters on the same PC. In Temenos and Apollyon, each Windower instance shares its temporary floor data with the others via local IPC. The HUD counts the party or alliance, including characters who already held the data on arrival. A Code never substitutes for floor data. Solo play keeps the personal alert and personal floor colors.

In group mode the floor labels show the whole roster. The current floor still flashes silver.

- **Gray** means the group lacks complete evidence. A single player's item cannot turn the label green.
- **Yellow** means a check is pending. In Temenos and Apollyon, the optional bar advisory can also turn a label yellow when each outstanding player has a matching finish backed by a real Data gain. The count still includes only individual confirmations.
- **Green** means everyone has reported the Data. An active check must also finish before its label turns green.

The bar advisory uses an inferred full-credit model for 1–18 participants. Each kill adds an estimated `21 - participants` points. The calculation includes visible trusts, but only player characters report Data. A change in group size discards the previous bar samples. Load the same version on all clients so the bar reports include the group size.

| Floors | Estimated target | Last readings with 12 | Last readings with 13 |
| --- | ---: | --- | --- |
| Apollyon NW/NE and Temenos North/West/East | 80 | `67 → 78 → 90 → 0` | `70 → 80 → 90 → 0` |
| Apollyon SW/SE | 100 | `81 → 90 → 99 → 0` | `80 → 88 → 96 → 0` |
| Temenos Central | 120 | `82 → 90 → 97 → 0` | `80 → 86 → 93 → 0` |

The model predicts the last three percentages before the reset. Each client must actually observe those values in order, then zero. If credit varies or a sample is missing, the regular inventory checks still work. A brief return to zero on entry cannot trigger the hint. The addon waits half a second to check the reset and accepts the first increment of the next cycle during that interval. A KO seen during the sequence, a missing client or mismatched data from earlier floors prevents a new hint. Use `//lm bars off` to disable the bar advisory or `//lm bars on` to enable them again.

When you warp with partial Data, the group keeps checking that floor even if no bar advisory appeared. Without a matching bar, it stays gray until everyone reports the item. The leader then requests fresh confirmations, even in the lobby or on a later floor in the same area. Its own label turns green and the usual chimes play once. The new floor retains its own count and check icon. A reload clears pending checks. Existing items are rediscovered through group reports.

- **Missing** lists players who reported that they lack the data. A KO does not remove anyone from the count.
- **Unknown** includes players who have not reported in six seconds, have left the roster, or cannot report over local IPC. This includes players on other PCs. Large lists collapse to a count. Use `//lm status` for names.
- **Confirming...** means the leader has requested fresh reports. For a definite answer, especially after a KO or disconnect, wait for **ALL READY!**. Each client with sound enabled plays its chime once when the group is ready. Only the leader prints the floor completion notice. If leader information is unavailable, the first name alphabetically coordinates the check.

Each client can report its own data as soon as the original English acquisition message matches the active floor. Temporary item events and inventory checks still work when the message is missing, filtered or in another language. For the active floor, a client also accepts an original temporary inventory assignment or a zone receipt with its own player ID and the exact item. The zone message must match the installed dialog table. A gauge, another player's receipt or an injected packet cannot grant credit through this path. Receipts and item events take precedence until the bag catches up. Removal, a confirmed new climb or leaving the area clears pending gains. Changing floors in the same area preserves them. The leader requests fresh confirmation as soon as everyone reports the data. Lost messages can be retried.

The leader chimes immediately on confirmation. The other clients use uneven pauses of 270 to 640 ms between chimes, about five seconds in total for 13 characters. The HUD and chat notice do not wait for the sounds. Reload this version on all clients together.

The expected roster grows automatically. A disconnect cannot shrink it. After intentionally removing someone, run `//lm regroup` on the remaining clients or re-enter the zone. For a mixed group with remote players, use `//lm group off` on all local clients to restore individual alerts.

After a mid-floor reload the addon can recover the floor from other clients that observed the warp. If everyone reloaded, specify the current floor once with `//lm floor SE2` (substitute the actual floor) or wait for the next warp. Group state lives in memory. Reloading every client clears prior sound acknowledgements. Chest order, Codes and weekly climb counts remain separate.

To test offline, run `lua tests/gauge_spec.lua`, `lua tests/floors_spec.lua` and `lua tests/addon_spec.lua` from the addon directory with Lua 5.1 or 5.2. In game, verify a floor with one player still missing data. Check for a single group of chimes when the last player catches up. Temporarily unloading one client should leave it marked **Unknown** until it reports again.

### Full Data

The extra HUD line counts characters with all 15 Temenos or all 18 Apollyon data items for the current area. A Code is tracked separately. A floor can show **ALL READY!** while **Full Data** still shows 12/13. If one character is short, the HUD shows the name and first missing floor, plus a count of any other gaps. Use `//lm full` for the complete list or `//lm status` for a summary alongside floor progress.

When the last gap closes, each client confirms its own inventory through local IPC. The HUD turns green and each enabled window prints **ALL DATA COMPLETE!** with the chest indicated by that character's silver arrow. This is a recommendation only. Weekly limits and chest order are unchanged. One sound-enabled client plays the short celebration for the group. The usual staggered floor chimes are independent.

The check works across floor warps and leader changes. Loading with full sets restores the HUD silently. A missing heartbeat counts as unknown and blocks completion. The next alert requires a known gap in the collection. Reload the same version on every participating client.

### Synchronizing chest order

If you're running multiple characters, enter the following command on the character whose chest-opening order you want to use:

```text
//lm sync
```

That character's chest order is used as the source and replicated to the other running characters. **Run the command on the character with the correct order**, since it is the one being shared.

### Displaying Matter history.

Enter this command to show the number of Matters you have gotten each week and the total you possess :

```text
//lm matters
```

## How it works

LimbusMatters™ detects whether you're in **Temenos** or **Apollyon** and displays the corresponding data and progress. It tracks temporary floor-data items, records chest-opening order, and shows your weekly climb count and Code status.

The display uses visual indicators to make it easier to see what you've collected and what remains. The silver arrow recommends the next chest in the rotation. The gold arrow marks the last 5k reward and initially uses the most recent chest in the saved order.

## Installation

1. Copy the entire `LimbusMatters` folder to your Windower `addons` directory. Include the new Lua modules and `data/full.wav`. Keep your existing settings files.
2. Load the addon in Windower:

   ```text
   //lua load LimbusMatters
   ```

3. To load it automatically on startup, add the following line to your Windower startup script:

   ```text
   lua load LimbusMatters
   ```

## Requirements

- Final Fantasy XI
- Windower 4

## Author

**Staticvoid**

---

*LimbusMatters™ is a third-party Windower addon for Final Fantasy XI and is not affiliated with Square Enix.*
