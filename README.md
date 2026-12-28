# Quarry

## Setup

### Requirements

- A server with the http API enabled (for the bootstrap installer)
- Master computer: an Advanced Computer with a Wireless Modem

- Worker turtles: Mining Turtles each with a Wireless Modem (normal or advanced)

- GPS: at least 4 GPS host computers running the standard CC GPS host
    recall edit -   startup.lua.
                -   shell.run("gps", "host", x, y, z)

  
- Storage: Near to the master's staging area, filled with coal and enough space for quarry output

### Install

1. On the master computer, run:
   
   wget run https://raw.githubusercontent.com/LeCafeBug/Quarry/main/bootstrap.lua

2. On each turtle, run the same command:
   
   wget run https://raw.githubusercontent.com/LeCafeBug/Quarry/main/bootstrap.lua

The bootstrap auto-detects master vs worker. Each computer reboots when done.

### Configure on the master

3. On the master, open the Setup tab in the GUI (or type `new` in the
    text UI if you are running master.lua directly / on reg comp).

4. Fill in:
   - Quarry bounds: min X/Y/Z and max X/Y/Z.
   - Worker count: number of turtles you will deploy.
   - Fuel reserve: safety margin in blocks.
   - Inventory return threshold: percent full before a turtle returns to unload.
   - Unload point: coordinates of the air block directly above the
     storage chest, plus direction "down" (the turtle drops into the
     chest below it).
   - Liquid policy: STOP_AT_LIQUID, BLOCK_LIQUID, or ALLOW_LIQUID.
   - Cleanup pass: optional.

5. Click Save, then Validate, then Partition. 
            Partition shows each slot's bounding box and its starting position.

### Set home for each turtle

6. Place each turtle on its chosen home block. The block should be
   open air, near the mine but not at the storage chest, with a clear
   path to the unload chest.

7. Insert coal into the turtle's inventory (any slot).

8. On the master, open the Homes tab. Click the turtle's row, pick
   its return-facing direction, then click Set Home.

9. The turtle reads its GPS, stores its home coordinates, and refuels
   from whatever it just sucked in. You can check its fuel level on
   the Status tab.

### Deploy and start

10. Open the Deploy tab, click Deploy, then click Start.
    Deploy sends each worker its assigned partition and its home
    coordinates. Start sends START to each worker one at a time with
    a delay between them, so only one turtle is at the unload chest
    at any moment.

11. Each turtle does the following after START:
    - Travels to the unload chest and tops up fuel.
    - Travels to its starting position within its partition.
    - Mines through the partition.
    - Returns to the unload chest to drop inventory when full.
    - Returns to the unload chest to refuel when low.
    - When the partition is complete, returns to the unload chest for
      a final unload, then travels home.

### Monitor

12. Status tab shows live progress, fuel, and inventory percent for
    every worker. Click a row to see position, last error, and home
    coordinates.

13. Use Pause / Resume / Cancel / ESTOP to control the job. Cancel
    permanently ends the job; ESTOP halts everything and requires a
    brand new job to resume.

### Notes

- The ignoredBlocks list in the Setup form protects blocks from being
  broken during travel and mining. 
  Entries are matched by exact name OR by substring. 
  For example, "computercraft:" matches every
  CC:Tweaked block, and "chest" matches minecraft:chest and
  minecraft:trapped_chest.
- The depotPoint field on the Depot tab is uneeded ignore
- Switching between the GUI and the text UI is safe. Both read and write the same master_state file.

meow hi how you doing today im unc yet not 1 bit sleepy even tho I been at this since 7pm currently 4:24pm 9ish hours into this coding
grrrrrrrrr this shit toooooo goood but its 8:50 of just getiing up to eat. i think its ggs