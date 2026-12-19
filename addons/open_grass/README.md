# OpenGrass

Free (MIT) interactive 3D grass for Godot 4, from the makers of [Open Ground](https://openground.intrane.fr/).


**Status: M0 spike.** The API will change.

## Use

Copy `addons/open_grass/` into your project, enable the plugin, add an **OpenGrass3D** node and pick a **preset** and a **quality**.
Add an **OpenGrassBody3D** under anything that should part the grass. For hills, give it a heightmap (red channel), the world rectangle it
covers and a height scale. From code: `grass.apply_preset("meadow")`, `grass.apply_quality("medium")`.

## Ten grasses

steppe, feather grass, prairie, meadow, wildflowers, lawn, fescue tussock, rye, reeds, winter stubble (left to right, top to bottom).


## Keep grass off roads

Give the node a **mask** (red channel: 0 none, 1 full) and the world rectangle it covers (**mask_rect**). Change the texture at run time
and the grass follows.

## Trails

Anything with an **OpenGrassBody3D** leaves flattened grass behind, which stands up again after **trail_recovery** seconds (0: never).

```gdscript
grass.flatten_at(point, 4.0)   # a blast, a landing
grass.flattened_at(point)      # 0..1, for tracking, sound, AI
grass.clear_trails()
```

Trails are remembered in a window of **trail_size** metres (128) round the camera; what leaves it is forgotten. Trampled and blasted:


## Features

- Blades that follow the camera in world-snapped tiles, thinned with distance
- Wind with rolling gusts, bands of light and shade, tussocks, dry patches
- Arching blades; plume, feather, ear, flower and cattail heads; sun shining through
- Up to 16 bodies parting the grass; any number leaving trails; density mask; heightmap terrain
- Horizon culling (`horizon_culling`, on by default): tiles hidden behind hills of the heightmap are not drawn. Measured about 10% faster with steep hills (221 of 481 tiles hidden, Intel iGPU), nothing on flat ground. It knows the heightmap only, not buildings or props. Give a correct `heightmap`, `terrain_rect` and `height_scale`, and re-assign `heightmap` after editing it at run time. A per-blade shader test exists (`blade_horizon_culling`, off, experimental): it measured slower. Notes for integrators and agents: [docs/HORIZON.md](https://github.com/javimosch/opengrass/blob/main/docs/HORIZON.md)
- Four quality levels, from 1 ms (low) to about 12 ms (ultra) a frame on a Radeon RX 6600 at 1080p: [benchmark](https://github.com/javimosch/opengrass/blob/main/docs/BENCHMARK.md)
- Plain shader, no compute: runs on Forward+ and Compatibility (measured on Windows)

## Demo

Open the project and run it. Pick the grass and quality, move the time of day, wind strength and direction, or let the clock run.
WASD / QE fly, Shift fast, right mouse looks, left click blasts, C clears the trails, H hides the panel.

Tests: `godot --headless --path . -s tests/test_trails.gd`
