# Shared build rules for every Coleco project.
# A project's Makefile sets NAME, then: include ../common/project.mk
#
# Assets: originals live in assets/ (searched by include/incbin).
# Converted data goes in build/gen/ (also searched). To convert, list the outputs
# in GEN and add a rule in the project's Makefile; they are built before assembling:
#   GEN += $(BUILD)/gen/tiles.bin
#   $(BUILD)/gen/tiles.bin: assets/gfx/tiles.png | $(BUILD)/gen
#   	some-converter $< $@

COMMON := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

ASM   ?= /data/gdrive/bin/sjasmplus/sjasmplus
EMU   ?= /data/gdrive/bin/gearcoleco/gearcoleco
MAME  ?= mame

NAME  ?= game
SRC   ?= src/main.asm
BUILD  = build
ROM    = $(BUILD)/$(NAME).col
SYM    = $(BUILD)/$(NAME).sym
LST    = $(BUILD)/$(NAME).lst

GEN   ?=

# Any change in src/, assets/ or common/ triggers a rebuild (subfolders included).
SOURCES = $(shell find src assets $(COMMON) -type f 2>/dev/null)

.PHONY: all run mame clean dist

all: $(ROM)

# $$(GEN) is expanded late, so GEN += lines after the include still count.
.SECONDEXPANSION:
$(ROM): $(SOURCES) $$(GEN) | $(BUILD)
	$(ASM) --nologo --fullpath=on -I$(COMMON) -Isrc -Iassets -I$(BUILD)/gen \
		--raw=$(ROM) --sym=$(SYM) --lst=$(LST) $(SRC)
	@ls -l $(ROM)

$(BUILD) $(BUILD)/gen:
	mkdir -p $@

# Release copy of the ROM for others to download and play: dist/<NAME>.col.
# Unlike build/, dist/ is committed to git; run "make dist" when releasing.
DIST = dist
dist: $(ROM)
	@mkdir -p $(DIST)
	cp $(ROM) $(DIST)/$(NAME).col
	@ls -l $(DIST)/$(NAME).col

# Launch through the user's systemd session, so the emulator is not tied to the
# VSCode task terminal (which closes, and would kill it, when make returns).
LAUNCH = systemd-run --user --collect --quiet \
	-E DISPLAY -E WAYLAND_DISPLAY -E XDG_RUNTIME_DIR -E XDG_SESSION_TYPE \
	-E PULSE_SERVER -E XAUTHORITY --working-directory=$(CURDIR)

# Close the previous emulator window, then launch the new build.
run: $(ROM)
	-@pkill -x gearcoleco 2>/dev/null; true
	@$(LAUNCH) --unit=coleco-gearcoleco-$$$$ $(EMU) $(abspath $(ROM)) $(abspath $(SYM))
	@echo "Launched Gearcoleco: $(ROM)"

mame: $(ROM)
	-@pkill -x mame 2>/dev/null; true
	@$(LAUNCH) --unit=coleco-mame-$$$$ $(MAME) coleco -cart $(abspath $(ROM)) -window -skip_gameinfo
	@echo "Launched MAME: $(ROM)"

clean:
	rm -rf $(BUILD)
