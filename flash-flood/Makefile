NAME = flash_flood
include ../common/project.mk

PNG2TMS = python3 ../tools/png2tms.py

# Title screen: 256x192 PNG -> Graphics II tiles (build/gen/title.asm)
GEN += $(BUILD)/gen/title.asm
$(BUILD)/gen/title.asm: assets/gfx/title.png ../tools/png2tms.py | $(BUILD)/gen
	$(PNG2TMS) $< $@ title

# Fred: run frames Fred-1/Fred-1a, standing Fred-2 (right-facing) + mirrored left-facing copies -> 16x16 sprites.
# --map picks the TMS color for each source color (C64 brown, orange, light red, dark gray).
SPRITE2TMS = python3 ../tools/sprite2tms.py
FRED_FRAMES = assets/gfx/Fred-1.png assets/gfx/Fred-1a.png assets/gfx/Fred-2.png
FRED_COLORS = --map 675200=6 --map 99692D=10 --map C18178=9 --map 606060=14

GEN += $(BUILD)/gen/fred.asm
$(BUILD)/gen/fred.asm: $(FRED_FRAMES) ../tools/sprite2tms.py | $(BUILD)/gen
	$(SPRITE2TMS) $@ fred --flip $(FRED_COLORS) --preview $(BUILD)/gen/fred_preview.png $(FRED_FRAMES)

# Drop: 8 vertically shifted background tiles (top + bottom halves)
GEN += $(BUILD)/gen/drop.asm
$(BUILD)/gen/drop.asm: assets/gfx/drop.png ../tools/vshift2tms.py | $(BUILD)/gen
	python3 ../tools/vshift2tms.py $< $@ drop
