# Dying Star Material Library (Blender add-on)

Publishes a Blender material into the shared PBR library of the game:
`assets/_universe/_shared/materials/<material id>/`.

The panel is in **Properties > Material > Dying Star Library**. **Detect Maps**
shows what the export will pick up, and every warning; **Add to Library**
writes the files (**Update in Library** once the material is in the library). Check the *Detected maps* box before exporting: a map that is
not listed there is not published.

## The Dying Star menu

The long actions (Add to Library, the exports, Preview in TurnTable, Send to
Review) run step by step with a progress bar in Blender's status bar, which says
how they ended. The Asset Browser library is rebuilt by another Blender in the
background, and waiting for Godot does not hold Blender; a bake or a glTF export
still does, for its own time, with the bar saying which.

The add-on also puts a **Dying Star** menu in Blender's top bar, after *Help*.
It holds the panel's actions, and what concerns the model rather than one
material:

| Item | What it does |
|---|---|
| **Open in the TurnTable** | Exports the model (see below), then shows it in the *TurnTable* tab of the Godot editor. An editor open on the project takes the request within a second; if none does, one is started. |
| **Export for Dying Star (Godot)** | Exports the model to its place in the game: `3D-Assets/x.blend` on the team's Nextcloud goes to `assets/x.glb`. |
| **Export As… (Blender project preset)** | Opens Blender's glTF export dialog with the project's settings loaded. |
| **DyingStar Visual Settings** | A switch: Blender shows the frame as the game does (AgX tone mapping, the game's exposure, its vertical field of view on the 3D views and the scene camera), lit by the sky and sun of the Asset TurnTable's game lighting (Godot leaves them in `.godot/dyingstar/game_light/` each time that lighting changes, and Blender follows within a second), with a yellow banner at the top of each 3D view while it is on. Switched off, your own settings come back. The numbers are read from the game (`scenes/common/game_look.gd`, `SettingsManager.DEFAULT_FOV` or the player camera); the contrast and saturation the game adds after AgX do not cross over. |
| **Viewport: EEVEE / Cycles** | The engine the 3D views are drawn with while DyingStar Visual Settings is on: EEVEE in Material Preview (quick, close to Godot), or Cycles in the Rendered view (path traced, slower). Kept with the file; the banner names it. |
| **Send to Review…** | Also a right click on a material in the Asset Browser, and a button under *Add to Library*. Prepares a git branch `materials/<name>` from the latest `develop`, holding that material's library folder alone (its manifest, maps, preview, and the `.tres` and `.import` files Godot made of them), without touching your working copy, index or branch. It is then sent to GitHub, and the pull request page opens in the browser, filled in: click *Create pull request*. (Git for Windows signs in to GitHub the first time; an account that cannot write to the repository is told to ask for access on the Discord.) Refused while Godot has not built the material: Preview in TurnTable makes Godot build it. |
| **Preview in TurnTable** | Also a right click on a material in the Asset Browser, and a button under *Send to Review…*. Shows the material in the TurnTable tab of the Godot editor, on the commemorative bust; a material not in the library yet is added to it first, and Godot builds it before showing it. |
| **Make Local** | A right click on a material in the Asset Browser, or the button of a linked material's panel: the material becomes editable in this file (a linked copy made local, the objects using it keep it; otherwise appended from the library). |
| **Library Changes (N)** | The materials of this file changed since they were added to the library or made local from it; a click selects an object using one, to add it again from its panel. The panel says it too: *In the library, unchanged* or *Changed since the library*. (The Asset Browser's tiles show the library, not this file: they cannot.) |
| **Revert to Library** | In the panel of a material changed since the library: puts back the library's version (nodes, maps, metadata) in place of the changed copy, under the same name, for the same objects. |
| **To Send to Review (N)** | The library materials added or changed and not shared with the team yet (their folder differs from the repository's commit); a click sends one to review. *Library Changes* compares this file with the library; this compares the library with what is shared. |
| **Refresh Asset Browser** | Reads the material library again in every open Asset Browser. Add to Library refreshes it on its own once the library is rebuilt. |
| **Export Rules (documentation)** | Opens the export page of the developer documentation. |
| **Open the Asset Browser** | Shows the material library in an Asset Browser: the one open in the window, else a new window. A library not declared yet in *Preferences > File Paths > Asset Libraries* is declared there first, as *DyingStar Materials*. |

No `.blend` is kept in the repository: the models' Blender sources live on the
team's Nextcloud, in `3D-Assets`, which mirrors the game's `assets/`. Name that
folder once in the add-on's preferences (*Model Sources*). Its `_wip/` folder
holds the drafts, and a file whose name ends with `_kit` holds several models
worked on together: neither has a place in the game, neither is exported. A
model of a kit is saved in a file of its own, named after the model.

A file that is not saved at a place of the model sources yet (never saved, saved
elsewhere, or a draft) is not refused: the file browser opens, the file is saved
where you say, and the action goes on. It opens on a guess, named after the
model's main object: where a model of that name already is, else with the models
of its category prefix (`truck_`, `container_`, `furn_`…, the art guide's
naming), else in the folder chosen last, else `3D-Assets/_universe/`. The name
is the game's: lowercase, underscores, a dot only inside a number
(`habitat_12x2.6`), no version suffix; another one is refused with the name to
give.

The export settings are not in the add-on: they are the project's glTF preset,
`tools/blender_scripts/presets/export_scene.gltf/Godot_Export_Dying.py`, read
from the repository and copied into Blender's preset folder when the add-on is
enabled (*Operator Presets > Godot Export Dying* in the export dialog). The one
thing the add-on changes is the images. A library material (`mat_…`) never
carries its textures, even beside the model's own materials: it leaves with its
name only, and Godot assigns the library's own. The model's own materials
(`<model>_…`) keep their images, written as WebP, quality 90 (a fifth of the
PNGs' weight, no visible loss).

The Godot editor that is started is the **Godot Editor** of the add-on's
preferences; left empty, `$GODOT_BIN`, else the newest .NET editor in a `Godot`
folder beside the repository. The request itself is a small file,
`.godot/dyingstar/turntable_request.json`, that the editor's Dying Star plugin
removes when it takes it (`addons/dyingstar/turntable/external_request.gd`).

## How the maps are found

By their **wiring**, not by their file name. The export starts from the
Principled BSDF and follows the links backwards: an image plugged into
*Roughness* is the roughness map, whatever its file is called.

Every map is optional. Only a base colour is required: an albedo image, a plain
colour, or both.

| Map | Wiring the export reads |
|---|---|
| **albedo** | Image > *Base Color*. Also: the image multiplied by a flat colour (Mix, *Multiply*, Factor 1, image in A, colour in B): the colour is published as a tint (`albedo_color`). With nothing plugged in, the colour of *Base Color* is published and no texture is needed. |
| **normal** | Image > *Normal Map* node (Strength 1) > *Normal*. Any other relief is baked into the normal map: see below. |
| **height** | Image > *Height* of a *Bump* node left at its default Strength and Distance > *Normal* (the Normal Map node, if any, goes into the Bump's own *Normal*). |
| **roughness** | Image > *Roughness*. With nothing plugged in, the slider's value is published as a number. |
| **metallic** | Image > *Metallic*. With nothing plugged in, the slider's value is published as a number. |
| **orm** | One image through a *Separate Color* node: **Green > Roughness** and **Blue > Metallic**. It is published as a single `orm` map (occlusion in red, roughness in green, metalness in blue) and replaces `ao`, `roughness` and `metallic`. |
| **ao** | See below. |
| **emissive** | Image > *Emission Color*, directly. |
| **opacity** | Image > *Alpha*, directly (blend) or through a *Math* node set to *Greater Than* (scissor at that threshold). If it is the albedo's own *Alpha* output, nothing more is published. Another image is packed into the alpha channel of the published albedo: there is no opacity file. |

The tile size (how many metres one UV tile covers) is read from the *Mapping*
node: a Scale of 0.5 is a 2 m tile.

### Ambient occlusion (AO)

The Principled BSDF has no AO input, so the export reads the AO map in two
places. Use either one.

1. **The glTF Occlusion socket.** Plug the AO image into the *Occlusion* input
   of the **glTF Material Output** group node (*Shader Editor > Add > Output >
   glTF Material Output*, shown once *Shader Editor Add-ons* is ticked in the
   preferences of Blender's glTF add-on; called *glTF Settings* in old files).
   An image goes straight in. A packed ORM goes through a *Separate Color*
   node: **Red > Occlusion**.
2. **A multiply over the base colour.** A *Mix* node set to *Color* and
   *Multiply*, its *Factor* not linked, its *Result* in *Base Color*, the albedo
   (or a plain colour) in **A** and the AO image in **B**.
   The two may be swapped (AO in A) when the export can tell which is which:
   the AO is the image whose name, file name or node label says `ao`,
   `occlusion` or `ambient occlusion`, or else the one set to *Non-Color* while
   the other is *sRGB*. When nothing tells them apart, A is the colour and B
   the AO.

What is **not** read as an AO map, and is said in a warning:

- An AO image that is not connected, or connected anywhere else: *"AO map
  found but not wired"*. This check goes by the name (`ao`, `occlusion`,
  `ambient occlusion` as a whole word of the file, image or node name).
- An AO image multiplied over something the library cannot describe (a mask
  blending two paints, a Color Ramp, a linked Factor, another blend mode): the
  whole *Base Color* is baked into the albedo, AO included, and no `ao` map is
  published.

A material with an `orm` map cannot also have an `ao` map: the occlusion is the
red channel of the ORM.

### Node work is baked

Anything else in front of *Base Color*, *Roughness* or *Metallic* (two images
blended by a mask, a contrast node, a Color Ramp) exists only in the node tree.
The export bakes the result into a map, for the time of the export; your file
keeps its nodes. A baked result that is the same everywhere is published as a
colour or a number instead of a texture.

Relief is baked the same way, into the **normal map**: a *Bump* node on a
procedural texture or with a Strength or Distance set by hand, a *Normal Map*
node whose Strength is not 1. The published normal map then holds all of it,
and no `height` map is published. What is plugged into the Material Output's
*Displacement* is not carried: put the relief you want to keep on the *Normal*
input.

The maps are baked at the size of the largest image the material reads. A
material with no image at all (all procedural) is baked at 1024 px: choose
another **Bake size** in the panel, which shows up when something is to be
baked. Fine grain needs a large map (a 2 mm grain on a 1 m tile is 2 pixels
wide at 1024), and a procedural texture does not tile: the edges of the baked
map will show where it repeats, unless the pattern is fine enough to hide them.

## What the export writes

In `assets/_universe/_shared/materials/<material id>/`, where the id is the
material's name in lower case with `mat_` in front (`mat_<family>_<descriptor>`,
for example `mat_metal_yellow_rusty`):

- `material.json`: the manifest (name, tags, tile size, author, licence, the
  maps, and the colour, roughness or metallic given as numbers);
- one PNG per map, named `tex_<descriptor>_<map>.png`:
  `tex_metal_yellow_rusty_albedo.png`, `..._normal.png`, `..._orm.png`,
  `..._ao.png`, `..._roughness.png`, `..._metallic.png`, `..._height.png`,
  `..._emissive.png`;
- `preview.jpg`: the picture shown in the pull request.

Your own images are copied, never moved or renamed. A file that is not a PNG is
converted.

In the game, the `ao` map (or the red channel of the `orm`) shades direct light
as well as ambient light, as the multiply over the base colour shows in Blender.
The `height` map is kept in the library but not used by the game yet.

## Testing a change to the add-on

```
blender -b --factory-startup --python tools/blender_scripts/test_material_library_addon.py
```

It prints `ADDON TEST OK`, or the failure.
