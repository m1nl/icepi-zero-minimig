### IcePi RTG display registers

The IcePi core reports `$4903` at `$B8010E`. Use Picasso96
`minimig.card` 1.18 with this core. Earlier drivers program
vertical bounds in different units.

The driver chooses one HDMI raster for all RTG screens. Bit 1 of
`$B80110` selects 1024×768 (0) or 1280×720 (1). Write it with bit 0
on every display switch. Only bit 0, the RTG enable, reads back.
Both rasters use the same pixel clock, 66 MHz on IcePi Zero and XL or
54 MHz on FleaFPGA Ohm. The switch changes timing totals at runtime.

Viewport bounds are inclusive at the start and exclusive at the stop.
The driver must provide valid geometry. DMA and scanout use the same
bounds when the next frame is prepared.

| Address | Write value |
| --- | --- |
| `$B80112` | First secondary framebuffer line in output coordinates, or `$7FF` to disable |
| `$B80114` | Horizontal and vertical repeats minus one in bits 1–0 and 3–2 |
| `$B80116` | Source pitch in 16-byte bursts |
| `$B80118`, `$B8011A` | Horizontal start and stop in 16-pixel units |
| `$B8011C`, `$B8011E` | Vertical start and stop in single output lines, bits 9–0 |
| `$B80120` | Visible source row length in 16-byte bursts |

For 800×600 at 1×, program horizontal bounds 7 and 57 and vertical bounds
84 and 684 on 1024×768. For 1280×720 use 15 and 65, then 60 and 660.
Each row takes 50 bursts in CLUT8 or 100 in RGB555 and RGB565.
