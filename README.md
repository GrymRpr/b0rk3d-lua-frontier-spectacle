# Frontier Spectacle

Fireworks, mood lighting and some sky/photo toys for free roam.

A Lua script for the **b0rk3d** RDR2 Online mod menu. It shows up in the menu as **Spectacle**.

![Frontier Spectacle menu in b0rk3d](images/frontier_spectacle_menu.png)

## Fireworks

a ring of colour-shifting shells around you. the whole session sees them.

- **volleys** - set shells per volley, distance in front, show width and burst height, then hit **Launch volley**. tick **Surround me instead** for a ring at that distance.
- **shapes** - Spread, Ring, Heart, Star, Diamond, Spiral, Flower, Infinity or Sunburst, drawn as a billboard facing you.
- **Grand finale** - a volley every 6 s until you turn it off.
- **Concussion mode** - real detonations: boom, flash and shake, networked. boom size and boom shake are sliders.
- **Da.Show Example** - a ~40 s canned show. overture, rainbow fans, ring, pillars, spiral, comet sweep, diamond, an accelerando, star, flower, a rainbow curtain, infinity, a scatter barrage, sunburst, a finale wall, ten rapid rising booms, and a heart to close it out.

how it fires: nothing goes off immediately. every shell is queued with a fire time and gets popped when its time comes. that scheduler is what lets the big show be one long, readable setlist instead of a tangle of timers.

## Aura

living light that follows you around.

- **Rainbow halo** and **Lantern carousel** (3 orbiting lights), with halo range and colour speed sliders.
- **Firefly swarm** - a looped firefly effect parented to you. if the game drops it, the script starts it again.

## Sky

local weather and clock. in a session the server may set them back.

- **Hour of day** and **Freeze clock**.
- **Weather** - Sunny, High pressure, Fog, Misty, Thunderstorm, Snow light, Sandstorm, Blizzard, or back to normal.
- **Golden hour preset**.

## Lens

photo-mode film stocks (1-10, 0 = off) and a dreamlike colour grade (**Dreamscape**) with a strength slider. **Clear all screen effects** wipes the lot.

## Lab

version info, **Where am I?**, a running count of fireworks launched, **Reset settings to defaults**, and **Reset everything**.

## who sees what

the firework bursts, the firefly swarm and the Concussion-mode booms are networked, so the whole session sees them. the aura lights, Lens grades and weather are client-side only - there's no network API for those.

## install

1. drop `frontier_spectacle.lua` into b0rk3d's `scripts` folder.
2. load it from the LUA Loader tab. it shows up as **Spectacle**.

works with b0rk3d 2.8 and V3.

## saved settings

on b0rk3d builds with the storage library your settings are kept in `scripts/config/frontier_spectacle_saves.json`: shells, distance, width, height, surround, shape, boom size and shake, halo range, colour speed and dreamscape strength. they load before the menu is built, so every control opens where you left it.

the switches that start something right away - Grand finale, Concussion, halo, carousel, fireflies, clock, film stock, Dreamscape - aren't saved, so nothing turns itself on when the script loads.

on an older build without storage the script just uses its defaults every time.

## housekeeping

hit **Reset everything** in the Lab before you unload, or weather, screen effects and fireflies can linger.

## credit

MIT licensed. if you use or build on this, please credit **GrymRpr / b0rk3d**.

- b0rk3d: https://github.com/GrymRpr/b0rk3d-V2
- YouTube: https://www.youtube.com/@Grym-b0rk3d
