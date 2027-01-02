# NPN plugin for Lightroom Classic (test)

How the photograph reaches the form is in the main README, under "Photographs from
Lightroom". Adobe allows plugins like this in Lightroom Classic only.

## Install

1. Put the `npn.lrplugin` folder somewhere it can stay, such as Documents.
2. In Lightroom Classic, choose File > Plug-in Manager, press Add, and pick it.

Both commands are under File > Plug-in Extras.

- **Send to NPN** sends one photograph: JPEG, sRGB, 2000 pixels on the long edge,
  quality 70, without its location.
- **Save the camera's own version (test)** takes the JPEG that the camera put in
  the raw file and saves it on the desktop. It reads the raw file and changes
  nothing in Lightroom. The JPEG has the camera's own picture style, so it doesn't
  look exactly like the raw file in Lightroom with no edits. It refuses DNGs,
  because Lightroom can write the edits into the JPEG inside them.

## Tests

`lua5.1 lightroom/test/run.lua` runs the plugin with stand-ins for Lightroom's own
modules. Only Lightroom itself can show that the export settings and menus work.
