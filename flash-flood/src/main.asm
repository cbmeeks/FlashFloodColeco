;==============================================================================
; main.asm - Flash Flood (ColecoVision, sjasmplus)
;
; Drives the TMS9918A directly (no BIOS calls) in Graphics II mode:
;   pattern table  $0000 (3 x 2K)   name table  $1800   color table $2000 (3 x 2K)
;   sprite attrs   $1B00   sprite pats $3800
;==============================================================================

        include "coleco.inc"

PAT_TABLE       equ $0000
NAME_TABLE      equ $1800
COLOR_TABLE     equ $2000
SPR_ATTR        equ $1B00
SPR_PAT         equ $3800

;--- RAM variables ($7000-$73B8; keep below BIOS_STACK) ------------------------
; Defined with equ so they emit no bytes into the ROM image.
frame_count     equ RAM_START+0 ; bumped by the NMI every vblank
vdp_status      equ RAM_START+1 ; last VDP status read in the NMI
fred_x          equ RAM_START+2 ; left edge of Fred, FRED_MIN_X..FRED_MAX_X
fred_dir        equ RAM_START+3 ; 0 = running right, 1 = running left
anim_timer      equ RAM_START+4 ; counts down video frames to the next animation frame
anim_frame      equ RAM_START+5 ; 0/1 = running (Fred-1/Fred-1a), FRED_STAND = standing
rng_seed        equ RAM_START+6 ; 2 bytes, xorshift state (never 0)
game_mode       equ RAM_START+8 ; MODE_TITLE, MODE_PLAY or MODE_OVER
joy_now         equ RAM_START+9 ; controller 1 this frame (1 = pressed; JOY_* bits)
joy_prev        equ RAM_START+10        ; ... and last frame (for fire-button edges)
level           equ RAM_START+11        ; current level, BCD
drop_count      equ RAM_START+12        ; drops falling right now
drop_max        equ RAM_START+13        ; most drops allowed at once (per mode)
drop_wait_mask  equ RAM_START+14        ; random pause mask (per mode, 2^n-1)
drop_gap        equ RAM_START+15        ; frames until another drop may start (game)
drop_y          equ RAM_START+$10       ; 32 bytes: drop top y per column, DROP_OFF = none
drop_speed      equ drop_y+32           ; 32 bytes: speed in 1/64 px per frame
drop_wait       equ drop_y+64           ; 32 bytes: frames until the next drop in this column
drop_frac       equ drop_y+96           ; 32 bytes: sub-pixel y (1/64 px)
water           equ drop_y+128          ; lines of water in Fred's bucket, 0..BUCKET_LINES
water_toggle    equ water+1             ;   0/1: next drop adds 2/1 lines
flood           equ water+2             ; lines of water in the basement, 0..FLOOD_LINES
flood_toggle    equ water+3             ;   0/1: next drop adds 2/1 lines
sfx_ptr         equ water+4             ; 2 bytes: next step of the sound effect, 0 = none
score           equ water+6             ; 3 bytes BCD, most significant first (6 digits)
high_score      equ water+9             ; 3 bytes BCD; kept until power-off
drops_left      equ water+12            ; drops still to fall in this level
noise_ctl       equ water+13            ; last noise control byte written (0 = none)
jump_t          equ water+14            ; 0 = on the floor, else frame of the jump (1..)
jump_dx         equ water+15            ; jump's sideways direction: 0, 1 = right, $FF = left
fred_lift       equ water+16            ; pixels Fred's feet are above the floor
music1          equ water+17            ; music channel 1 state: ptr(2), frames left, frames played,
                                        ;   base att, fade shift
music2          equ water+23            ; music channel 2 state (same layout)
level_ptr       equ water+29            ; 2 bytes: this level's row of level_table
missed          equ water+31            ; 1 once a drop reached the floor this level
wait_timer      equ water+32            ; MODE_LEVEL_DONE: frames until the next level
bonus_on        equ water+33            ; 1 while "BONUS 1000" is on screen
scroll_line     equ water+34            ; title credits: line shown (0..SCROLL_LINES-1)
scroll_phase    equ water+35            ;   0 = rising + holding, 1 = sinking
scroll_t        equ water+36            ;   frames into the phase
bg_ptr          equ water+37            ; background tune: 2 bytes, next melody byte
bg_bass_ptr     equ water+39            ;   2 bytes, next bass byte
bg_frames       equ water+41            ;   frames left in this 16th note
bg_beat         equ water+42            ;   16th note within the beat, 0..3
scroll_half     equ water+43            ; credits: half drawn last (0 = left, 1 = right)
scroll_end      equ water+44            ;   column x 2 where that half ends
scroll_buf      equ RAM_START+$100      ; SCROLL_COLS x 16 bytes: the credits' patterns

MODE_TITLE      equ 0
MODE_PLAY       equ 1
MODE_OVER       equ 2           ; basement flooded: "GAME OVER", fire -> title
MODE_LEVEL_END  equ 3           ; all drops done: Fred walks to the center
MODE_LEVEL_DONE equ 4           ; level cleared: ~2 s pause (+ BONUS if all caught), next level
MODE_CELEBRATE  equ 5           ; Fred at the center, jumping until the jingle ends

;--- Fred ---------------------------------------------------------------------
FRED_MIN_X      equ 0
FRED_MAX_X      equ 240 - FRED_WIDTH	; FRED_WIDTH (24) comes from build/gen/fred.asm
FRED_FEET_Y     equ 119         ; screen line of Fred's bottom (feet) row
FRED_SPEED      equ 3           ; pixels per video frame
FRED_ANIM_RATE  equ 8           ; video frames per animation frame
FRED_STAND      equ 2           ; animation frame shown while standing (Fred-2.png)
FRED_CENTER_X   equ 128 - FRED_WIDTH / 2    ; Fred centered on the screen
FRED_JUMP_FRAME equ 0           ; animation frame shown in the air (Fred-1.png)

;--- Bucket (the top of Fred) and its indicator ----------------------------------
BUCKET_TOP      equ FRED_FEET_Y - FRED_HEIGHT + 1   ; Fred's top line (FRED_HEIGHT from fred.asm)
BUCKET_BOTTOM   equ BUCKET_TOP + 19                 ; bucket = Fred's top 20 lines, full width
GAUGE_ROW       equ 21          ; indicator: the black square x 112-151, y 168-191
GAUGE_COL       equ 14          ;   = cells 14-18 of rows 21-23
GAUGE_COLS      equ 5
BUCKET_LINES    equ 24          ; the indicator's height: bucket full
GAUGE_TILE      equ 237         ; tiles 237-239 of third 2: one per indicator row
SINK_X          equ FRED_MAX_X  ; Fred touches the sink at the right end of his run

;--- Basement (floods with the drops that reach the floor) ----------------------
FLOOD_TOP       equ 124         ; basement: x 0-255, y 124-148
FLOOD_BOTTOM    equ 148
FLOOD_LINES     equ FLOOD_BOTTOM - FLOOD_TOP + 1    ; 25: full = game over
BASE1_TILE      equ 239         ; third 1 tile for row 15 (floor line 120-123 + 124-127)
BASE2_TILE      equ 240         ; tiles 240-242 of third 2: rows 16, 17, 18 (144-148 + panel)
FLOOR_COLOR     equ COL_BLACK << 4 | COL_LT_YELLOW  ; the floor line (y 120-123)
PANEL_COLOR     equ COL_BLACK << 4 | COL_GRAY       ; the panel's top (y 149-151)
METER_EMPTY     equ COL_BLACK << 4 | COL_BLACK
METER_FULL      equ COL_BLACK << 4 | DROP_COLOR     ; water: the drop's color

;--- Drops (background tiles, one drop per 8-pixel column) ----------------------
DROP_FLOOR_Y    equ 120         ; a drop disappears when its bottom reaches this line
DROP_END_Y      equ DROP_FLOOR_Y - DROP_HEIGHT + 1  ; top y at which that happens
DROP_TILE       equ 240         ; tiles 240-255 of thirds 0 and 1: shifted drop images
DROP_OFF        equ $FF         ; drop_y value: no drop in this column
DROP_LEFT       equ 1           ; drop.png's visible pixels: columns 1-6 of its cell
DROP_RIGHT      equ 6
DROP_MAX_X      equ 230         ; no drop pixel right of this x
DROP_COLS       equ (DROP_MAX_X - DROP_RIGHT) / 8 + 1   ; columns 0-28 get drops
DROP_ERASE      equ 0           ; cell_put tile value meaning "restore plain sky"
; title screen: lots of fast drops
DROP_TITLE_MAX  equ 32          ; every column may have a drop
DROP_TITLE_WAIT equ 63          ; random pause (frames, 2^n-1) before a column drops again
                                ; speed: 1-3 px per frame
; game: a few slow drops
DROP_GAME_WAIT  equ 255         ; random pause (frames, 2^n-1) before a column drops again
                                ; drops at once, gaps, speeds, points: see level_table
LEVEL_DROPS     equ 50          ; drops per level

;--- Scoring (BCD) ---------------------------------------------------------------
                                ; a drop caught: see level_table (more when jumping)
POINTS_HALF     equ $0020       ; emptying a bucket at least half full
POINTS_FULL     equ $0100       ; emptying a full bucket
SCORE_ROW       equ 22          ; SCORE digits: cells 7-12; HIGH digits: cells 25-30
SCORE_COL       equ 7
HIGH_COL        equ 25
SCORE_TILE      equ 227         ; tiles 227-236 of third 2: digits, black on gray
SCORE_COLOR     equ COL_BLACK << 4 | COL_GRAY

;--- Screen layout --------------------------------------------------------------
LOGO_ROWS       equ 4           ; rows 0-3: "FLASH FLOOD" + "PRESS FIRE BUTTON"
LEVEL_ROW       equ 19          ; the white LEVEL box in the bottom panel
LEVEL_COL       equ 12          ; "LEVEL 01" fills cells 12-19 of the box
FONT_TILE       equ 243         ; tiles 243-255 of third 2: L E V 0-9
TILE_L          equ FONT_TILE
TILE_E          equ FONT_TILE + 1
TILE_V          equ FONT_TILE + 2
DIGIT_TILE      equ FONT_TILE + 3
FONT_COLOR      equ COL_BLACK << 4 | COL_WHITE
OVER_ROW        equ 7           ; "GAME OVER" in the middle of the sky
OVER_COL        equ 11
OVER_TILE       equ 233         ; tiles 233-239 of third 0: G A M E O V R
OVER_COLOR      equ COL_WHITE << 4 | COL_BLACK
BONUS_TILE      equ 226         ; tiles 226-232 of third 0: B O N U S 1 0 (from font.asm)
BONUS_POINTS    equ $1000       ; every drop of the level caught (BCD)
BONUS_COLOR1    equ COL_MED_RED << 4 | COL_BLACK   ; "BONUS 1000" flashes between these
BONUS_COLOR2    equ COL_LT_RED << 4 | COL_BLACK
LEVEL_PAUSE     equ 120         ; frames between the celebration and the next level

;--- Title credits in the basement: rows 16-17, columns 3-28 ----------------------
; Each column has its own 2 tiles (row 16: SCROLL_TILE+2c, row 17: +2c+1), so its
; 16 pattern lines are contiguous and the whole area is one block of VRAM.
SCROLL_ROW      equ 16
SCROLL_COL      equ 3
SCROLL_COLS     equ 26
SCROLL_HALF     equ SCROLL_COLS / 2 ; columns drawn per frame (left half, then right)
SCROLL_TILE     equ 160         ; tiles 160-211 of third 2
SCROLL_LINES    equ 3           ; lines of text, shown one after another
SCROLL_REST     equ 4           ; a risen letter's top line in the 16-line area
SCROLL_HOLD     equ 2*SCROLL_COLS + 2*(16-SCROLL_REST) + 120  ; rise, then ~2 s
SCROLL_SINK     equ 2*SCROLL_COLS + 2*(16-SCROLL_REST) + 20   ; sink, short gap

        assert TITLE_TILES0 <= DROP_TILE && TITLE_TILES1 <= DROP_TILE
        assert TITLE_TILES2 <= FONT_TILE && DIGIT_TILE + 10 == 256
        assert TITLE_TILES2 <= SCORE_TILE && SCORE_TILE + 10 == GAUGE_TILE
        assert TITLE_TILES2 <= GAUGE_TILE && GAUGE_TILE + 3 == BASE2_TILE && BASE2_TILE + 3 == FONT_TILE
        assert TITLE_TILES1 <= BASE1_TILE && BASE1_TILE < DROP_TILE
        assert TITLE_TILES0 <= OVER_TILE && OVER_TILE + 7 <= DROP_TILE
        assert TITLE_TILES0 <= BONUS_TILE && BONUS_TILE + 7 == OVER_TILE
        assert TITLE_TILES2 <= SCROLL_TILE && SCROLL_TILE + 2*SCROLL_COLS <= SCORE_TILE
        assert SCROLL_ROW*8 >= FLOOD_TOP && SCROLL_ROW*8 + 16 <= FLOOD_BOTTOM
        assert scroll_buf > scroll_end && scroll_buf + SCROLL_COLS*16 < BIOS_STACK - 64
        assert SCROLL_HOLD < 256 && FRED_FRAMES == 6
        assert (DROP_COLS-1)*8 + DROP_RIGHT <= DROP_MAX_X && DROP_COLS*8 + DROP_RIGHT > DROP_MAX_X
        assert FLOOD_TOP == 15*8 + 4 && FLOOD_BOTTOM == 18*8 + 4  ; basement_meter's layout
        assert DROP_END_Y <= 15*8 - DROP_HEIGHT + 1 ; drops stay in thirds 0 and 1

;==============================================================================
; Cartridge header
;==============================================================================
        org CART_START

        db $55, $AA             ; $55,$AA = skip BIOS title screen (fast dev)
                                ; $AA,$55 = show the "COLECOVISION" title screen
        dw 0                    ; $8002 sprite name table ptr   (BIOS use only)
        dw 0                    ; $8004 sprite order table ptr  (BIOS use only)
        dw 0                    ; $8006 work buffer ptr         (BIOS use only)
        dw 0                    ; $8008 controller map ptr      (BIOS use only)
        dw start                ; $800A entry point

        jp 0                    ; $800C RST $08
        jp 0                    ; $800F RST $10
        jp 0                    ; $8012 RST $18
        jp 0                    ; $8015 RST $20
        jp 0                    ; $8018 RST $28
        jp 0                    ; $801B RST $30
        jp 0                    ; $801E RST $38 / maskable IRQ (unused)
        jp nmi                  ; $8021 NMI = VDP vblank

        ; Title for the BIOS screen (used only with $AA,$55): "LINE3/LINE2/YEAR"
        db "PRESENTS/FLASH FLOOD/2026"

;==============================================================================
; Entry point
;==============================================================================
start:                          ; power-on: no score, no high score yet
        di
        ld sp, BIOS_STACK
        ld hl, 0
        ld (score), hl
        ld (score+2), hl        ; score + 1st byte of high_score
        ld (high_score+1), hl

restart:                        ; back from GAME OVER: keeps the scores
        di
        ld sp, BIOS_STACK
        call psg_mute

        ; clear RAM variables
        xor a
        ld (frame_count), a
        ld h, a
        ld l, a
        ld (sfx_ptr), hl

        call vdp_init
        call vdp_clear_vram

        ; title screen (generated from assets/gfx/title.png)
        ld hl, title_vram
        call load_screen

        ; Fred's sprite patterns (generated from assets/gfx/Fred-*.png)
        ld hl, fred_patterns
        ld de, SPR_PAT
        ld bc, FRED_PATTERN_BYTES
        call vdp_copy

        ; drop tiles into the pattern + color tables of screen thirds 0 and 1
        ld hl, drop_pat
        ld de, PAT_TABLE + DROP_TILE*8
        ld bc, 128
        call vdp_copy
        ld hl, drop_pat
        ld de, PAT_TABLE + $800 + DROP_TILE*8
        ld bc, 128
        call vdp_copy
        ld hl, drop_col
        ld de, COLOR_TABLE + DROP_TILE*8
        ld bc, 128
        call vdp_copy
        ld hl, drop_col
        ld de, COLOR_TABLE + $800 + DROP_TILE*8
        ld bc, 128
        call vdp_copy

        ; "LEV" + digits into third 2, black on white
        ld hl, panel_font_pat
        ld de, PAT_TABLE + $1000 + FONT_TILE*8
        ld bc, PANEL_FONT_BYTES
        call vdp_copy
        ld hl, COLOR_TABLE + $1000 + FONT_TILE*8
        ld bc, PANEL_FONT_BYTES
        ld a, FONT_COLOR
        call vdp_fill

        ; "GAME OVER" letters into third 0, white on black
        ld hl, over_font_pat
        ld de, PAT_TABLE + OVER_TILE*8
        ld bc, OVER_FONT_BYTES
        call vdp_copy
        ld hl, COLOR_TABLE + OVER_TILE*8
        ld bc, OVER_FONT_BYTES
        ld a, OVER_COLOR
        call vdp_fill

        ; "BONUS 1000" letters into third 0 (colored when shown)
        ld hl, PAT_TABLE + BONUS_TILE*8
        call vdp_set_write
        ld de, bonus_chars
        ld c, 7
.bonus: ld a, (de)
        call glyph_addr
        ld b, 8
.bline: ld a, (hl)
        out (VDP_DATA), a
        inc hl
        djnz .bline
        inc de
        dec c
        jr nz, .bonus

        call init_meters
        call init_scroller
        call bg_start           ; title tune from the top

        ; score digits into third 2, black on gray (like the panel's own)
        ld hl, panel_font_pat + 3*8
        ld de, PAT_TABLE + $1000 + SCORE_TILE*8
        ld bc, 10*8
        call vdp_copy
        ld hl, COLOR_TABLE + $1000 + SCORE_TILE*8
        ld bc, 10*8
        ld a, SCORE_COLOR
        call vdp_fill
        call draw_score         ; the last game's score stays up on the title
        call draw_high

        ; title screen mode
        xor a
        ld (game_mode), a
        ld hl, 0                ; no music
        ld (music1), hl
        ld (music2), hl
        ld a, $FF               ; as if every button were held: fire must be pressed anew
        ld (joy_now), a
        ld a, DROP_TITLE_MAX
        ld (drop_max), a
        ld a, DROP_TITLE_WAIT
        ld (drop_wait_mask), a
        call init_drops

        ; Fred starts at the left edge, running right
        ld a, FRED_MIN_X
        ld (fred_x), a
        xor a
        ld (noise_ctl), a
        ld (jump_t), a
        ld (fred_lift), a
        ld (fred_dir), a
        ld (anim_frame), a
        ld a, FRED_ANIM_RATE
        ld (anim_timer), a
        call draw_fred

        ; display on + vblank interrupt on, 16x16 sprites
        ld b, 1
        ld c, VDP_R1_16K | VDP_R1_BLANK | VDP_R1_IE | VDP_R1_SIZE
        call vdp_write_reg

main_loop:
        call wait_vblank
        call draw_fred          ; VDP writes first, while still in vblank
        ld a, (game_mode)
        or a
        call z, scroll_blit     ; title: this frame's credits (fast block copy)
        call update_sound
        call update_music
        ld a, (game_mode)
        or a                    ; MODE_TITLE
        call z, update_bg       ; the bumblebee, only on the title screen
        call read_joy
        ld a, (game_mode)
        cp MODE_OVER
        jr z, .over
        cp MODE_LEVEL_END
        jr z, .end
        cp MODE_CELEBRATE
        jr z, .party
        cp MODE_LEVEL_DONE
        jr z, .done
        or a
        jr nz, .play

        ; title screen: Fred runs by himself until fire is pressed
        call fire_pressed
        jr z, .title
        call start_game
        jr main_loop
.title: call update_drops
        call update_fred
        call update_scroller    ; the credits for the next frame
        jr main_loop

.play:  call update_drops
        ld a, (flood)
        cp FLOOD_LINES
        jr c, .dry
        call game_over          ; the basement is full
        jr main_loop
.over:  call fire_pressed     ; game over: everything stands still until fire
        jr z, main_loop
        ld b, 1                 ; back to the title: display + vblank NMI off
        ld c, VDP_R1_16K        ; (still early in the frame, so no NMI cuts in)
        call vdp_write_reg
        jp restart              ; and start over (the scores stay)

.end:   call walk_to_center     ; level over: Fred walks to the center
        jr main_loop
.party: call celebrate          ; ...and jumps until the jingle is over
        jr main_loop
.done:  call level_pause        ; level cleared: a pause, then the next one
        jr main_loop

.dry:   ld a, (drops_left)      ; all drops fallen and gone: level over
        ld hl, drop_count
        or (hl)
        ld hl, jump_t           ; (once Fred is back on the floor)
        or (hl)
        jr nz, .run
        ld a, MODE_LEVEL_END
        ld (game_mode), a
        ld hl, jingle_melody    ; level complete!
        ld de, jingle_bass
        call play_music
        jp main_loop
.run:   call update_player
        call use_sink
        call catch_drops
        jp main_loop

;==============================================================================
; Game start: clear the logo, show the level, a few slow drops, joystick Fred
;==============================================================================
start_game:
        call stop_music         ; title tune off (channels 1 + 2)
        ld a, 1
        ld (level), a           ; level 01 (BCD)
        ld hl, 0                ; new game: score 0
        ld (score), hl
        ld (score+1), hl
        call draw_score
        call begin_level
        ; logo + "PRESS FIRE BUTTON" -> plain sky
        ld hl, NAME_TABLE
        ld bc, LOGO_ROWS*32
        ld a, TITLE_BLANK0
        call vdp_fill
        ; credits area -> the basement's own tiles again
        ld hl, NAME_TABLE + SCROLL_ROW*32
        ld bc, 32
        ld a, BASE2_TILE
        call vdp_fill
        ld hl, NAME_TABLE + (SCROLL_ROW+1)*32
        ld bc, 32
        ld a, BASE2_TILE+1
        call vdp_fill
        assert SCROLL_ROW == 16         ; = BASE2_TILE's row (see init_meters)
        ; Fred: center of the floor, standing, facing right
        ld a, FRED_CENTER_X
        ld (fred_x), a
        xor a
        ld (fred_dir), a
        ld a, FRED_STAND
        ld (anim_frame), a
        ld a, FRED_ANIM_RATE
        ld (anim_timer), a
        ret

; After the pause that follows a cleared level: the next level (drops 10% faster
; each level). (level was already advanced when the last one was cleared)
next_level:
        ; fall through

; Start the level in (level): drops, LEVEL box, empty bucket + basement
begin_level:
        ld a, MODE_PLAY
        ld (game_mode), a
        ld a, LEVEL_DROPS
        ld (drops_left), a
        xor a
        ld (missed), a          ; no drop on the floor yet
        ld a, (level)           ; this level's settings: level_table row
        or a
        jr z, .max              ; (past 99: BCD wrapped to 00)
        cp $10
        jr c, .lvl
.max:   ld a, 10                ; level 10 and up: the last row
.lvl:   dec a
        ld l, a
        ld h, 0
        ld e, l
        ld d, h
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, de              ; x LV_SIZE (9)
        ld de, level_table
        add hl, de
        ld (level_ptr), hl
        assert LV_SIZE == 9
        ld a, (hl)              ; LV_MAX
        ld (drop_max), a
        ld a, DROP_GAME_WAIT
        ld (drop_wait_mask), a

        ; remove every title drop; the columns restart with game timing
        call clear_drops
        ld hl, (level_ptr)
        ld de, LV_GAP
        add hl, de
        ld a, (hl)
        ld (drop_gap), a
        call draw_level
        jp empty_water

; Empty the bucket and the basement
empty_water:
        xor a
        ld (water), a
        ld (water_toggle), a
        ld (flood), a
        ld (flood_toggle), a
        call draw_bucket
        jp draw_flood

; Level over: Fred runs to the center, faces right; then everything is cleaned up
walk_to_center:
        ld a, (fred_x)
        cp FRED_CENTER_X
        jr z, .there
        jr c, .right
        sub FRED_SPEED          ; left of here: run left
        cp FRED_CENTER_X
        jr nc, .left
        ld a, FRED_CENTER_X
.left:  ld (fred_x), a
        ld a, 1
        ld (fred_dir), a
        jp animate_fred
.right: add a, FRED_SPEED
        cp FRED_CENTER_X
        jr c, .rgt
        ld a, FRED_CENTER_X
.rgt:   ld (fred_x), a
        xor a
        ld (fred_dir), a
        jp animate_fred
.there: xor a                   ; arrived: face right, stand
        ld (fred_dir), a
        ld a, FRED_STAND
        ld (anim_frame), a
        call clear_drops
        call empty_water
        ld hl, flush_sfx
        ld (sfx_ptr), hl
        ld a, (level)           ; level cleared: the counter shows the next one
        add a, 1
        daa
        ld (level), a
        call draw_level
        ld a, MODE_CELEBRATE
        ld (game_mode), a
        ret

; Level-complete jingle: Fred jumps straight up and down (no control) until the
; music ends, then stands facing right for LEVEL_PAUSE frames. If no drop reached
; the floor, "BONUS 1000" flashes meanwhile.
celebrate:
        ld a, (jump_t)
        or a
        jp nz, jump_step        ; mid-jump: carry on
        call music_playing
        jr z, .over
        ld b, 0                 ; on the floor, music still on: jump again
        jp start_jump
.over:  xor a
        ld (fred_dir), a
        ld a, FRED_STAND
        ld (anim_frame), a
        ld a, MODE_LEVEL_DONE
        ld (game_mode), a
        ld a, LEVEL_PAUSE
        ld (wait_timer), a
        ld a, (missed)
        xor 1
        ld (bonus_on), a
        ret z                   ; a drop was missed: no bonus
        ld hl, bonus_text
        jr put_message

; MODE_LEVEL_DONE, every frame: flash the bonus; when the time is up, take the
; bonus away (and score it), then start the next level.
level_pause:
        ld a, (bonus_on)
        or a
        jr z, .tick
        ld a, (wait_timer)
        and 7
        jr nz, .tick            ; recolor every 8 frames
        ld a, (wait_timer)
        and 8
        ld a, BONUS_COLOR1
        jr z, .col
        ld a, BONUS_COLOR2
.col:   ld hl, COLOR_TABLE + BONUS_TILE*8
        ld bc, 7*8
        call vdp_fill
.tick:  ld hl, wait_timer
        dec (hl)
        ret nz
        ld a, (bonus_on)
        or a
        jp z, next_level
        xor a
        ld (bonus_on), a
        ld hl, title_n0 + OVER_ROW*32 + OVER_COL     ; the title's own sky
        call put_message
        ld de, BONUS_POINTS
        call add_score
        jp next_level

; Write MESSAGE_LEN name-table bytes from HL at the message spot in the sky
; (where "GAME OVER" goes too)
MESSAGE_LEN     equ 10
put_message:
        push hl
        ld hl, NAME_TABLE + OVER_ROW*32 + OVER_COL
        call vdp_set_write
        pop hl
        ld b, MESSAGE_LEN
.text:  ld a, (hl)
        out (VDP_DATA), a
        inc hl
        djnz .text
        ret

bonus_chars:                    ; BONUS_TILE + 0..6
        db "BONUS10"
bonus_text:                     ; B O N U S _ 1 0 0 0
        db BONUS_TILE+0, BONUS_TILE+1, BONUS_TILE+2, BONUS_TILE+3, BONUS_TILE+4
        db TITLE_BLANK0, BONUS_TILE+5, BONUS_TILE+6, BONUS_TILE+6, BONUS_TILE+6

;==============================================================================
; Score (6 BCD digits)
;==============================================================================

; Add DE (4 BCD digits) to the score; update the high score if beaten.
add_score:
        ld hl, score+2
        ld a, (hl)
        add a, e
        daa
        ld (hl), a
        dec hl
        ld a, (hl)
        adc a, d
        daa
        ld (hl), a
        dec hl
        ld a, (hl)
        adc a, 0
        daa
        ld (hl), a
        call draw_score
        ld hl, score            ; score > high score?
        ld de, high_score
        ld b, 3
.cmp:   ld a, (de)
        cp (hl)
        jr c, .beat             ; high < score at the first differing byte
        ret nz                  ; high > score
        inc hl
        inc de
        djnz .cmp
        ret                     ; equal
.beat:  ld hl, score
        ld de, high_score
        ld bc, 3
        ldir
        jr draw_high

draw_score:
        ld hl, NAME_TABLE + SCORE_ROW*32 + SCORE_COL
        ld de, score
        jr draw_bcd6
draw_high:
        ld hl, NAME_TABLE + SCORE_ROW*32 + HIGH_COL
        ld de, high_score
        ; fall through

; Write the 3 BCD bytes at DE as 6 digit tiles at VRAM HL
draw_bcd6:
        call vdp_set_write
        ld b, 3
.byte:  ld a, (de)
        rrca
        rrca
        rrca
        rrca
        and $0F
        add a, SCORE_TILE
        out (VDP_DATA), a
        ld a, (de)
        and $0F
        add a, SCORE_TILE
        out (VDP_DATA), a
        inc de
        djnz .byte
        ret

; "LEVEL nn" (level is BCD) in the white box of the bottom panel
draw_level:
        ld hl, NAME_TABLE + LEVEL_ROW*32 + LEVEL_COL
        call vdp_set_write
        ld hl, level_text
        ld b, 5
.text:  ld a, (hl)
        out (VDP_DATA), a
        inc hl
        djnz .text
        ld hl, NAME_TABLE + LEVEL_ROW*32 + LEVEL_COL + 6   ; skip the space
        call vdp_set_write
        ld a, (level)
        rrca
        rrca
        rrca
        rrca
        and $0F
        add a, DIGIT_TILE
        out (VDP_DATA), a
        ld a, (level)
        and $0F
        add a, DIGIT_TILE
        out (VDP_DATA), a
        ret

level_text:
        db TILE_L, TILE_E, TILE_V, TILE_E, TILE_L

;==============================================================================
; Game over: the basement is full. Drops vanish, "GAME OVER", Fred stands.
;==============================================================================
game_over:
        ld a, MODE_OVER
        ld (game_mode), a
        ld hl, defeat_melody
        ld de, defeat_bass
        call play_music
        xor a                   ; Fred drops back to the floor
        ld (jump_t), a
        ld (fred_lift), a
        call clear_drops
        ld hl, NAME_TABLE + OVER_ROW*32 + OVER_COL
        call vdp_set_write
        ld hl, over_text
        ld b, 9
.text:  ld a, (hl)
        out (VDP_DATA), a
        inc hl
        djnz .text
        ld a, FRED_STAND
        ld (anim_frame), a
        ret

over_text:                      ; G A M E _ O V E R (the space: plain sky)
        db OVER_TILE+0, OVER_TILE+1, OVER_TILE+2, OVER_TILE+3, TITLE_BLANK0
        db OVER_TILE+4, OVER_TILE+5, OVER_TILE+3, OVER_TILE+6

;==============================================================================
; Water meters: the bucket indicator and the basement. Each row of 8 lines is
; one dedicated tile (blank pattern); filling = rewriting its color lines.
;==============================================================================

; Point the indicator and basement cells at their tiles, colored like the title
init_meters:
        ld hl, PAT_TABLE + $800 + BASE1_TILE*8          ; blank patterns
        ld bc, 8
        xor a
        call vdp_fill
        ld hl, PAT_TABLE + $1000 + GAUGE_TILE*8
        ld bc, 6*8
        xor a
        call vdp_fill
        ld hl, COLOR_TABLE + $800 + BASE1_TILE*8        ; all black...
        ld bc, 8
        ld a, METER_EMPTY
        call vdp_fill
        ld hl, COLOR_TABLE + $1000 + GAUGE_TILE*8
        ld bc, 6*8
        ld a, METER_EMPTY
        call vdp_fill
        ld hl, COLOR_TABLE + $800 + BASE1_TILE*8        ; ...but the floor line
        ld bc, 4
        ld a, FLOOR_COLOR
        call vdp_fill
        ld hl, COLOR_TABLE + $1000 + (BASE2_TILE+2)*8 + 5       ; ...and the panel top
        ld bc, 3
        ld a, PANEL_COLOR
        call vdp_fill

        ld hl, NAME_TABLE + 15*32       ; basement rows 15-18, full width
        ld bc, 32
        ld a, BASE1_TILE
        call vdp_fill
        ld hl, NAME_TABLE + 16*32
        ld bc, 32
        ld a, BASE2_TILE
        call vdp_fill
        ld hl, NAME_TABLE + 17*32
        ld bc, 32
        ld a, BASE2_TILE+1
        call vdp_fill
        ld hl, NAME_TABLE + 18*32
        ld bc, 32
        ld a, BASE2_TILE+2
        call vdp_fill
        ld hl, NAME_TABLE + GAUGE_ROW*32 + GAUGE_COL    ; indicator rows 21-23
        ld bc, GAUGE_COLS
        ld a, GAUGE_TILE
        call vdp_fill
        ld hl, NAME_TABLE + (GAUGE_ROW+1)*32 + GAUGE_COL
        ld bc, GAUGE_COLS
        ld a, GAUGE_TILE+1
        call vdp_fill
        ld hl, NAME_TABLE + (GAUGE_ROW+2)*32 + GAUGE_COL
        ld bc, GAUGE_COLS
        ld a, GAUGE_TILE+2
        jp vdp_fill

; Add one drop to a meter: HL -> (lines, toggle), B = capacity.
; Drops alternately add 2 and 1 lines (2 first). Returns A = new lines.
add_drop:
        inc hl
        ld a, (hl)
        xor 1
        ld (hl), a              ; toggle 1 -> this drop adds 2, 0 -> adds 1
        dec hl
        inc a
        add a, (hl)
        cp b
        jr c, .ok
        ld a, b                 ; never past full
.ok:    ld (hl), a
        ret

draw_bucket:
        ld a, (water)
        ld hl, bucket_meter
        jr draw_meter

draw_flood:
        ld a, (flood)
        ld hl, basement_meter
        ; fall through

; A = lines of water, HL = meter table. Fills from the bottom up.
; Clobbers A, BC, DE, HL.
draw_meter:
        ld c, a                 ; C = lines still to show
.tile:  ld e, (hl)
        inc hl
        ld d, (hl)              ; DE = color-table address of the tile's top meter line
        inc hl
        ld a, d
        or e
        ret z
        ld b, (hl)              ; B = meter lines in this tile
        inc hl
        push hl
        ex de, hl
        call vdp_set_write
        ld a, c
        cp b
        jr c, .part
        ld a, b
.part:  ld d, a                 ; D = water lines in this tile
        ld a, c
        sub d
        ld c, a
        ld a, b
        sub d                   ; dry lines (above the water)
        jr z, .wet
        ld b, a
.dry:   ld a, METER_EMPTY
        out (VDP_DATA), a
        djnz .dry
.wet:   ld a, d
        or a
        jr z, .done
        ld b, d
.water: ld a, METER_FULL
        out (VDP_DATA), a
        djnz .water
.done:  pop hl
        jr .tile

; Meter tables: per tile, bottom tile first: color address of its top meter line, lines
bucket_meter:
        dw COLOR_TABLE + $1000 + (GAUGE_TILE+2)*8 : db 8      ; y 184-191
        dw COLOR_TABLE + $1000 + (GAUGE_TILE+1)*8 : db 8      ; y 176-183
        dw COLOR_TABLE + $1000 + (GAUGE_TILE+0)*8 : db 8      ; y 168-175
        dw 0
basement_meter:
        dw COLOR_TABLE + $1000 + (BASE2_TILE+2)*8 : db 5      ; y 144-148
        dw COLOR_TABLE + $1000 + (BASE2_TILE+1)*8 : db 8      ; y 136-143
        dw COLOR_TABLE + $1000 + (BASE2_TILE+0)*8 : db 8      ; y 128-135
        dw COLOR_TABLE + $800 + BASE1_TILE*8 + 4  : db 4      ; y 124-127
        dw 0

;==============================================================================
; Controller 1 (joystick mode). JOY_* bits in joy_now, 1 = pressed.
;==============================================================================
; NZ if fire was pressed this frame (up -> down)
fire_pressed:
        ld a, (joy_prev)
        cpl
        ld b, a
        ld a, (joy_now)
        and b                   ; buttons pressed this frame
        bit JOY_FIRE, a
        ret

read_joy:
        out (CTRL_JOY), a       ; select joystick + left button
        ld a, (joy_now)
        ld (joy_prev), a
        in a, (CTRL_PORT1)
        cpl                     ; the hardware is active low
        and 1<<JOY_UP | 1<<JOY_RIGHT | 1<<JOY_DOWN | 1<<JOY_LEFT | 1<<JOY_FIRE
        ld (joy_now), a
        ret

;==============================================================================
; Fred
;==============================================================================

; Joystick left/right runs Fred; centered, he stands still (FRED_STAND).
; Fire jumps, like Mario in Donkey Kong: a fixed arc, and the direction held at
; takeoff (or none: straight up) is kept until he lands - no steering in the air.
update_player:
        ld a, (jump_t)
        or a
        jr nz, .air
        call fire_pressed
        jr z, .ground
        ld a, (joy_now)         ; take off
        ld b, 0                 ; B = jump_dx
        bit JOY_LEFT, a
        jr nz, .jleft
        bit JOY_RIGHT, a
        jr z, start_jump
        inc b                   ; right
        xor a
        ld (fred_dir), a
        jr start_jump
.jleft: dec b                   ; left
        ld a, 1
        ld (fred_dir), a
        jr start_jump
.air:   jr jump_step

.ground:
        ld a, (joy_now)
        bit JOY_LEFT, a
        jr nz, .left
        bit JOY_RIGHT, a
        jr nz, .right
        ld a, FRED_STAND        ; no input: stand
        ld (anim_frame), a
        ld a, 1                 ; take the next running step at once
        ld (anim_timer), a
        ret
.right: xor a
        ld (fred_dir), a
        call move_right
        jp animate_fred
.left:  ld a, 1
        ld (fred_dir), a
        call move_left
        jp animate_fred

; Take off: B = sideways direction (0, 1 = right, $FF = left), kept to the end
start_jump:
        ld a, b
        ld (jump_dx), a
        ld a, 1
        ld (jump_t), a
        ld a, FRED_JUMP_FRAME
        ld (anim_frame), a
        ; fall through: the first frame of the jump

; One frame of the jump: height from jump_arc, sideways by jump_dx
jump_step:
        ld a, (jump_t)          ; height for this frame of the arc
        ld e, a
        ld d, 0
        ld hl, jump_arc - 1
        add hl, de
        ld a, (hl)
        ld (fred_lift), a
        ld a, e
        inc a
        cp JUMP_FRAMES + 1
        jr c, .up
        xor a                   ; landed
.up:    ld (jump_t), a
        ld a, (jump_dx)
        or a
        ret z
        jp p, move_right
        jr move_left

; Fred FRED_SPEED pixels right / left, stopping at the edges
move_right:
        ld a, (fred_x)
        add a, FRED_SPEED
        cp FRED_MAX_X + 1
        jr c, .store
        ld a, FRED_MAX_X
.store: ld (fred_x), a
        ret
move_left:
        ld a, (fred_x)
        sub FRED_SPEED
        jr c, .min              ; went below 0
        cp FRED_MIN_X
        jr nc, .store
.min:   ld a, FRED_MIN_X
.store: ld (fred_x), a
        ret

; Jump arc: Fred's height above the floor for each frame (~0.5 s, 20 px high)
JUMP_FRAMES     equ 32
jump_arc:
        db  2,  5,  7,  9, 11, 12, 14, 15, 16, 17, 18, 19, 19, 20, 20, 20
        db 20, 20, 19, 19, 18, 17, 16, 15, 14, 12, 11,  9,  7,  5,  2,  0

; Title screen: Fred runs by himself and turns around at FRED_MIN_X / FRED_MAX_X.
update_fred:
        ld a, (fred_dir)
        or a
        jr nz, .left
        ld a, (fred_x)          ; running right
        add a, FRED_SPEED
        cp FRED_MAX_X
        jr c, .store
        ld a, 1                 ; hit the right edge: face left
        ld (fred_dir), a
        ld a, FRED_MAX_X
        jr .store
.left:  ld a, (fred_x)          ; running left
        sub FRED_SPEED
        jr c, .turn             ; went below 0
        cp FRED_MIN_X + 1
        jr nc, .store
.turn:  xor a                   ; hit the left edge: face right
        ld (fred_dir), a
        ld a, FRED_MIN_X
.store: ld (fred_x), a

; Advance the run animation: 0 -> 1 -> 0 ... (from standing, 0 first)
animate_fred:
        ld hl, anim_timer
        dec (hl)
        ret nz
        ld (hl), FRED_ANIM_RATE
        ld a, (anim_frame)
        or a
        ld a, 0
        jr nz, .set
        inc a
.set:   ld (anim_frame), a
        ret

; Write Fred's sprites to the sprite attribute table.
; Frame index = dir*3 + anim_frame: 0-2 = facing right, 3-5 = mirrored (left).
draw_fred:
        ld a, (fred_dir)
        ld b, a
        add a, a
        add a, b
        ld b, a
        ld a, (anim_frame)
        add a, b
        add a, a                ; word index into fred_frames
        ld e, a
        ld d, 0
        ld hl, fred_frames
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a                 ; HL = frame: count, then (dy, dx, pattern, color)
        push hl
        ld hl, SPR_ATTR
        call vdp_set_write
        pop hl
        ld a, (fred_lift)
        ld c, a                 ; C = jump height
        ld b, (hl)
        inc hl
.loop:  ld a, (hl)              ; dy: sprite top relative to the feet row
        add a, FRED_FEET_Y - 1  ; the VDP draws a sprite one line below its Y
        sub c                   ; minus the jump height
        out (VDP_DATA), a
        inc hl
        ld a, (fred_x)
        add a, (hl)             ; dx
        out (VDP_DATA), a
        inc hl
        ld a, (hl)              ; pattern number
        out (VDP_DATA), a
        inc hl
        ld a, (hl)              ; color
        out (VDP_DATA), a
        inc hl
        djnz .loop
        ld a, $D0               ; end of sprite list
        out (VDP_DATA), a
        ret

;==============================================================================
; Drops: each of the 32 columns holds at most one drop, drawn with background
; tiles. Only plain-sky cells are drawn on; text and objects stay in front.
;==============================================================================

; Erase every falling drop; each column waits a new random time.
clear_drops:
        ld ix, drop_y
        ld c, 0
.loop:  ld a, (ix+0)
        cp DROP_OFF
        jr z, .empty
        call erase_drop
        ld (ix+0), DROP_OFF
.empty: call new_wait
        inc ix
        inc c
        ld a, c
        cp DROP_COLS
        jr nz, .loop
        xor a
        ld (drop_count), a
        ret

init_drops:
        ld hl, $ACE1
        ld (rng_seed), hl
        xor a
        ld (drop_count), a
        ld (drop_gap), a
        ld ix, drop_y
        ld b, 32
.loop:  ld (ix+0), DROP_OFF
        call rand
        and 127                 ; stagger the first drops over ~2 seconds
        inc a
        ld (ix+64), a
        inc ix
        djnz .loop
        ret

update_drops:
        ld hl, drop_gap
        ld a, (hl)
        or a
        jr z, .gap0
        dec (hl)
.gap0:  ld ix, drop_y
        ld c, 0                 ; C = column (kept across calls)
.loop:  ld a, (ix+0)
        cp DROP_OFF
        jr nz, .active
        dec (ix+64)             ; empty column: wait, then start a new drop at the top
        jp nz, .next
        ld a, (drop_gap)
        or a
        jr nz, .later           ; a drop started too recently
        ld a, (game_mode)
        or a
        jr z, .any
        ld a, (drops_left)      ; game: only LEVEL_DROPS per level
        or a
        jr z, .later
.any:   ld a, (drop_max)
        ld b, a
        ld a, (drop_count)
        cp b
        jr c, .start
.later: call new_wait           ; not now: try again later
        jp .next
.start: inc a
        ld (drop_count), a
        ld a, (game_mode)
        or a
        jr z, .nogap
        ld hl, drops_left
        dec (hl)
        call rand               ; (rand clobbers HL)
        ld hl, (level_ptr)
        ld de, LV_GAP_VAR
        add hl, de
        and (hl)                ; LV_GAP_VAR
        dec hl
        add a, (hl)             ; + LV_GAP
        ld (drop_gap), a
.nogap:
        call drop_new_speed
        ld (ix+32), a
        xor a
        ld (ix+96), a
        ld (ix+0), a
        call draw_drop
        jr .next
.active:
        ld b, a                 ; B = old y
        ld a, (ix+96)
        add a, (ix+32)          ; sub-pixel y + speed (1/64 px)
        ld e, a
        and $3F
        ld (ix+96), a
        ld a, e
        rlca
        rlca
        and 3                   ; whole pixels to move this frame
        jr z, .next             ; none: nothing to redraw
        add a, b                ; A = new y
        cp DROP_END_Y
        jr nc, .landed
        ld (ix+0), a
        xor b
        and $F8                 ; did the top move into the next cell row?
        jr z, .same
        ld a, b
        rrca
        rrca
        rrca
        and $1F                 ; old top row: now empty
        ld b, DROP_ERASE
        call cell_put
.same:  ld a, (ix+0)
        call draw_drop
        jr .next
.landed:
        ld a, b                 ; reached the floor: erase and pause this column
        call erase_drop
        ld (ix+0), DROP_OFF
        ld hl, drop_count
        dec (hl)
        call new_wait
        ld a, (game_mode)
        cp MODE_PLAY
        jr nz, .next
        ld a, 1
        ld (missed), a          ; no bonus this level
        ld hl, floor_sfx        ; warning: water in the basement
        ld (sfx_ptr), hl
        ld hl, flood            ; in the game, the water floods the basement
        ld b, FLOOD_LINES
        call add_drop
        push bc
        call draw_flood
        pop bc
.next:  inc ix
        inc c
        ld a, c
        cp DROP_COLS
        jp nz, .loop
        ret

; A drop touching the bucket disappears into it, unless the bucket is full:
; then drops fall past Fred to the floor.
catch_drops:
        ld a, (water)
        cp BUCKET_LINES
        ret nc
        ld ix, drop_y
        ld c, 0                 ; C = column
.loop:  ld a, (ix+0)
        cp DROP_OFF
        jr z, .next
        ld b, a
        ld a, (fred_lift)       ; drop y + jump height = drop y relative to the
        add a, b                ;   bucket of a Fred standing on the floor
        cp BUCKET_BOTTOM + 1    ; drop top below the bucket?
        jr nc, .next
        add a, DROP_HEIGHT - 1
        cp BUCKET_TOP           ; drop bottom above the bucket?
        jr c, .next
        ld a, c
        add a, a
        add a, a
        add a, a
        ld b, a                 ; B = column's left x
        add a, DROP_RIGHT
        ld hl, fred_x
        cp (hl)                 ; drop's right edge left of Fred?
        jr c, .next
        ld a, (hl)
        add a, FRED_WIDTH - 1
        ld e, a                 ; E = Fred's right edge
        ld a, b
        add a, DROP_LEFT
        cp e
        jr z, .hit
        jr nc, .next            ; drop's left edge right of Fred
.hit:   ld a, (ix+0)
        call erase_drop
        ld (ix+0), DROP_OFF
        ld hl, drop_count
        dec (hl)
        call new_wait
        ld hl, drip_sfx
        ld (sfx_ptr), hl
        push bc
        ld hl, (level_ptr)
        ld de, LV_POINTS
        add hl, de
        ld a, (fred_lift)
        or a
        jr z, .floor
        inc hl                  ; caught in the air: LV_POINTS_JUMP
.floor: ld e, (hl)
        ld d, 0
        call add_score
        pop bc
        ld hl, water
        ld b, BUCKET_LINES
        call add_drop
        push bc
        call draw_bucket
        pop bc
        ld a, (water)
        cp BUCKET_LINES
        ret nc                  ; just filled up
.next:  inc ix
        inc c
        ld a, c
        cp DROP_COLS
        jr nz, .loop
        ret

; At the sink (right end of the run), Fred empties his bucket
use_sink:
        ld a, (fred_x)
        cp SINK_X
        ret c
        ld a, (water)
        or a
        ret z
        ld de, POINTS_FULL
        cp BUCKET_LINES
        jr nc, .score
        ld de, POINTS_HALF
        cp BUCKET_LINES / 2
        jr nc, .score
        ld de, 0                ; less than half: no points
.score: call add_score
        ld hl, flush_sfx
        ld (sfx_ptr), hl
        xor a
        ld (water), a
        ld (water_toggle), a
        jp draw_bucket

; Pause the column at IX for a random 1..drop_wait_mask+1 frames
new_wait:
        call rand
        ld hl, drop_wait_mask
        and (hl)
        inc a
        ld (ix+64), a
        ret

; A = a new drop's speed in 1/64 px per frame, by mode and level
drop_new_speed:
        ld a, (game_mode)
        or a
        jr nz, .game
        call rand               ; title: 1-3 px (1 twice as likely)
        and 3
        jr nz, .px
        inc a
.px:    rrca                    ; x 64
        rrca
        ret
.game:  call rand               ; 1 drop in 4 gets the level's fast speed
        and 3
        ld e, a
        ld d, 0
        ld hl, (level_ptr)
        add hl, de
        ld de, LV_SPEEDS
        add hl, de
        ld a, (hl)
        ret

; Settings per level (level 10 and up use the last row):
;   LV_MAX         drops falling at once (level 1: 3, one more per level)
;   LV_GAP/_VAR    frames between new drops: GAP + random 0..VAR (2^n-1); the
;                  gaps shrink as LV_MAX grows, so that many drops can be falling
;   LV_POINTS      points (BCD) for a caught drop; LV_POINTS_JUMP: caught in the air
;                  (levels 1-3: 10/15, 4-6: 20/25, 7-9: 30/35, 10+: 40/45)
;   LV_SPEEDS      4 speeds (1/64 px per frame), picked at random: 3 x the base,
;                  1 x base + 10%. The base grows 10% of level 1's per level.
LV_MAX          equ 0
LV_GAP          equ 1
LV_GAP_VAR      equ 2
LV_POINTS       equ 3
LV_POINTS_JUMP  equ 4
LV_SPEEDS       equ 5
LV_SIZE         equ 9
level_table:    ; max, gap, var, points, jump, speeds x4
        db  3, 60, 63, $10, $15,  42,  42,  42,  46   ; level  1: 0.66 px/frame (+10% for 1 drop in 4)
        db  4, 45, 31, $10, $15,  46,  46,  46,  51   ; level  2: 0.72 px/frame (+10% for 1 drop in 4)
        db  5, 36, 31, $10, $15,  50,  50,  50,  55   ; level  3: 0.78 px/frame (+10% for 1 drop in 4)
        db  6, 30, 31, $20, $25,  55,  55,  55,  61   ; level  4: 0.86 px/frame (+10% for 1 drop in 4)
        db  7, 26, 15, $20, $25,  59,  59,  59,  65   ; level  5: 0.92 px/frame (+10% for 1 drop in 4)
        db  8, 22, 15, $20, $25,  63,  63,  63,  69   ; level  6: 0.98 px/frame (+10% for 1 drop in 4)
        db  9, 20, 15, $30, $35,  67,  67,  67,  74   ; level  7: 1.05 px/frame (+10% for 1 drop in 4)
        db 10, 18, 15, $30, $35,  71,  71,  71,  78   ; level  8: 1.11 px/frame (+10% for 1 drop in 4)
        db 11, 16, 15, $30, $35,  76,  76,  76,  84   ; level  9: 1.19 px/frame (+10% for 1 drop in 4)
        db 12, 15, 15, $40, $45,  80,  80,  80,  88   ; level 10: 1.25 px/frame (+10% for 1 drop in 4)


; A = drop top y, C = column. Top cell gets tile "top<offset>", and the cell
; below gets "bottom<offset>" unless the drop is exactly cell-aligned.
draw_drop:
        call drop_cells
        push de
        ld a, e
        add a, DROP_TILE
        ld b, a
        ld a, d
        call cell_put
        pop de
        ld a, e
        or a
        ret z
        add a, DROP_TILE + 8
        ld b, a
        ld a, d
        inc a
        jp cell_put

; A = drop top y, C = column: restore the sky under the drop
erase_drop:
        call drop_cells
        push de
        ld b, DROP_ERASE
        ld a, d
        call cell_put
        pop de
        ld a, e
        or a
        ret z
        ld b, DROP_ERASE
        ld a, d
        inc a
        jp cell_put

; A = y  ->  D = cell row (y/8), E = offset in the cell (y%8)
drop_cells:
        ld e, a
        rrca
        rrca
        rrca
        and $1F
        ld d, a
        ld a, e
        and 7
        ld e, a
        ret

; Write tile B (or the plain sky tile if B = DROP_ERASE) at cell row A, column C,
; but only if the screen has plain sky there: the title's own tile, except that
; the logo rows are all sky once the game has started. Rows 0-15 only.
; Clobbers A, B, DE, HL.
cell_put:
        ld d, a                 ; D = row
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl
        add hl, hl              ; row * 32
        ld a, l
        or c
        ld l, a                 ; HL = row*32 + column
        push hl
        ld a, d
        cp LOGO_ROWS
        jr nc, .title
        ld a, (game_mode)
        or a
        jr z, .title
        pop hl                  ; logo row in the game: always sky
        ld a, TITLE_BLANK0
        jr .sky
.title: ld a, d
        cp 8
        jr nc, .third1
        ld de, title_n0
        ld a, TITLE_BLANK0
        jr .look
.third1:
        ld de, title_n1 - 256
        ld a, TITLE_BLANK1
.look:  add hl, de              ; HL -> the title's own tile for this cell
        cp (hl)
        pop hl
        ret nz                  ; not plain sky: leave it alone
.sky:   ld e, a
        ld a, b
        cp DROP_ERASE
        jr nz, .write
        ld b, e                 ; erase = the third's plain sky tile
.write: ld de, NAME_TABLE
        add hl, de
        call vdp_set_write
        ld a, b
        out (VDP_DATA), a
        ret

; 16-bit xorshift. Returns a pseudo-random byte in A. Clobbers HL.
rand:
        ld hl, (rng_seed)
        ld a, h
        rra
        ld a, l
        rra
        xor h
        ld h, a
        ld a, l
        rra
        ld a, h
        rra
        xor l
        ld l, a
        xor h
        ld h, a
        ld (rng_seed), hl
        ret

;==============================================================================
; NMI (vblank). Keep it short: reading the status reg acks the interrupt.
; NOTE: the NMI can fire in the middle of main-loop VDP access, so either do all
; VDP writes inside the NMI, or only touch the VDP right after wait_vblank.
;==============================================================================
nmi:
        push af
        in a, (VDP_CTRL)
        ld (vdp_status), a
        ld a, (frame_count)
        inc a
        ld (frame_count), a
        pop af
        retn

wait_vblank:
        ld a, (frame_count)
        ld b, a
.wait:  ld a, (frame_count)
        cp b
        jr z, .wait
        ret

;==============================================================================
; Sound
;==============================================================================
; Sound effect player, once per frame. Steps: db tone attenuation (0 = loudest,
; 15 = off), dw tone divider (freq = 3579545 / 32 / divider), db noise
; byte (bits 0-3 attenuation, bits 4-5 rate: 0 = N/512 hiss ... 2 = N/2048
; rumble); db $FF = end. Plays on tone channel 0 + the noise channel.
SFX_NOISE       equ $E4         ; noise control: white noise; OR the rate in
update_sound:
        ld hl, (sfx_ptr)
        ld a, h
        or l
        ret z
        ld a, (hl)
        cp $FF
        jr z, .end
        or $90                  ; channel 0 volume
        out (PSG_PORT), a
        inc hl
        ld a, (hl)              ; divider low
        and $0F
        or $80                  ; channel 0 tone, low 4 bits
        out (PSG_PORT), a
        ld a, (hl)
        inc hl
        ld e, (hl)              ; E:A = divider; high 6 bits = divider >> 4
        rrca
        rrca
        rrca
        rrca
        and $0F
        ld d, a
        ld a, e
        add a, a
        add a, a
        add a, a
        add a, a
        or d
        and $3F
        out (PSG_PORT), a
        inc hl
        ld b, (hl)              ; noise rate + attenuation
        inc hl
        ld (sfx_ptr), hl
        ld a, b
        and $0F
        cp 15
        jr nc, .quiet
        or $F0                  ; noise volume
        out (PSG_PORT), a
        ld a, b
        rrca
        rrca
        rrca
        rrca
        and 3
        or SFX_NOISE            ; noise rate
        ld hl, noise_ctl        ; write it only when it changes: every write
        cp (hl)                 ; restarts the noise generator (a buzz at 60 Hz)
        ret z
        ld (hl), a
        out (PSG_PORT), a
        ret
.quiet: ld a, $FF               ; noise off
        out (PSG_PORT), a
        ret
.end:   ld a, $9F               ; channel 0 off
        out (PSG_PORT), a
        ld a, $FF               ; noise off
        out (PSG_PORT), a
        ld hl, 0
        ld (sfx_ptr), hl
        xor a
        ld (noise_ctl), a
        ret

; "Drip": water hitting wood (~0.1 s). A short noise tap for the knock on the
; wood, under a low, quickly rising "plop".
drip_sfx:       ; tone att, divider (Hz)   noise (rate<<4 | att)
        db 2 : dw 800 : db 3    ; 140 Hz   + tap
        db 0 : dw 560 : db 8    ; 200 Hz
        db 1 : dw 420 : db 15   ; 266 Hz
        db 4 : dw 350 : db 15   ; 320 Hz
        db 8 : dw 320 : db 15   ; 350 Hz
        db 12 : dw 310 : db 15  ; 361 Hz
        db $FF

; Drop hits the floor: a low, falling two-note "bloop... bloop" - a warning
floor_sfx:      ; tone att, divider, noise (rate<<4 | att)
        db  0 : dw  508 : db $28    ;  220 Hz  noise att 8, rate 2
        db  0 : dw  621 : db $2A    ;  180 Hz  noise att 10, rate 2
        db  0 : dw  746 : db $0F    ;  150 Hz  noise off
        db  1 : dw  895 : db $0F    ;  125 Hz  noise off
        db  3 : dw 1017 : db $0F    ;  110 Hz  noise off
        db 15 : dw 1017 : db $0F    ;  110 Hz  noise off
        db 15 : dw 1017 : db $0F    ;  110 Hz  noise off
        db  1 : dw  559 : db $0F    ;  200 Hz  noise off
        db  1 : dw  699 : db $0F    ;  160 Hz  noise off
        db  2 : dw  860 : db $0F    ;  130 Hz  noise off
        db  4 : dw  999 : db $0F    ;  112 Hz  noise off
        db  6 : dw 1023 : db $0F    ;  109 Hz  noise off
        db  9 : dw 1023 : db $0F    ;  109 Hz  noise off
        db 12 : dw 1023 : db $0F    ;  109 Hz  noise off
        db $FF

; Emptying the bucket: a soft hiss that swells and fades out (~0.5 s).
; Fastest white noise only (rate 0), no tone.
flush_sfx:      ; tone att, divider, noise (rate<<4 | att)
        db 15 : dw    0 : db $0B      ; hiss, att 11
        db 15 : dw    0 : db $09      ; hiss, att 9
        db 15 : dw    0 : db $07      ; hiss, att 7
        db 15 : dw    0 : db $06      ; hiss, att 6
        db 15 : dw    0 : db $05      ; hiss, att 5
        db 15 : dw    0 : db $04      ; hiss, att 4
        db 15 : dw    0 : db $04      ; hiss, att 4
        db 15 : dw    0 : db $03      ; hiss, att 3
        db 15 : dw    0 : db $03      ; hiss, att 3
        db 15 : dw    0 : db $03      ; hiss, att 3
        db 15 : dw    0 : db $03      ; hiss, att 3
        db 15 : dw    0 : db $03      ; hiss, att 3
        db 15 : dw    0 : db $03      ; hiss, att 3
        db 15 : dw    0 : db $04      ; hiss, att 4
        db 15 : dw    0 : db $04      ; hiss, att 4
        db 15 : dw    0 : db $04      ; hiss, att 4
        db 15 : dw    0 : db $05      ; hiss, att 5
        db 15 : dw    0 : db $05      ; hiss, att 5
        db 15 : dw    0 : db $06      ; hiss, att 6
        db 15 : dw    0 : db $06      ; hiss, att 6
        db 15 : dw    0 : db $07      ; hiss, att 7
        db 15 : dw    0 : db $07      ; hiss, att 7
        db 15 : dw    0 : db $08      ; hiss, att 8
        db 15 : dw    0 : db $09      ; hiss, att 9
        db 15 : dw    0 : db $0A      ; hiss, att 10
        db 15 : dw    0 : db $0B      ; hiss, att 11
        db 15 : dw    0 : db $0C      ; hiss, att 12
        db 15 : dw    0 : db $0D      ; hiss, att 13
        db 15 : dw    0 : db $0E      ; hiss, att 14
        db $FF

; Music player: tone channels 1 and 2 (sound effects use channel 0 + noise).
; A tune per channel: db base attenuation, db fade shift, then notes: dw divider,
; db frames; db 0 (frames) ends it. Each note starts at the base volume and fades
; (attenuation +1 every 2^shift frames, down to 13): shift 2 = plucked, 3+ = slower.
play_music:                     ; HL = channel 1 tune, DE = channel 2 tune
        ld ix, music1
        call .start
        ex de, hl
        ld ix, music2
.start: ld a, (hl)
        inc hl
        ld (ix+4), a            ; base attenuation
        ld a, (hl)
        inc hl
        ld (ix+5), a            ; fade shift
        ld (ix+0), l
        ld (ix+1), h
        ld (ix+2), 0            ; no frames left: next frame loads the first note
        ret

; NZ while either channel still plays
music_playing:
        ld a, (music1+1)
        ld hl, music2+1
        or (hl)
        ret

stop_music:
        ld hl, 0
        ld (music1), hl
        ld (music2), hl
        ld a, $BF               ; channels 1 and 2 off
        out (PSG_PORT), a
        ld a, $DF
        out (PSG_PORT), a
        ret

update_music:
        ld ix, music1
        ld c, $A0               ; channel 1 latch
        call .chan
        ld ix, music2
        ld c, $C0               ; channel 2 latch
.chan:  ld l, (ix+0)
        ld h, (ix+1)
        ld a, h
        or l
        ret z                   ; not playing
        ld a, (ix+2)
        or a
        jr nz, .vol
        ld e, (hl)              ; next note: DE = divider
        inc hl
        ld d, (hl)
        inc hl
        ld a, (hl)              ; frames
        inc hl
        or a
        jr z, .stop
        ld (ix+2), a
        ld (ix+3), 0
        ld (ix+0), l
        ld (ix+1), h
        call psg_tone
.vol:   ld a, (ix+3)            ; frames played >> shift, + base
        ld b, (ix+5)
        inc b
        jr .shift
.srl:   srl a
.shift: djnz .srl
        add a, (ix+4)
        cp 14
        jr c, .att
        ld a, 13
.att:   or c
        or $10                  ; volume register
        out (PSG_PORT), a
        inc (ix+3)
        dec (ix+2)
        ret
.stop:  ld (ix+0), a            ; A = 0
        ld (ix+1), a
        ld a, c
        or $1F                  ; channel off
        out (PSG_PORT), a
        ret

; DE = tone divider -> channel latched by C ($80/$A0/$C0). Clobbers A, E.
psg_tone:
        ld a, e
        and $0F
        or c                    ; tone, low 4 bits
        out (PSG_PORT), a
        ld a, e
        rrca
        rrca
        rrca
        rrca
        and $0F
        ld e, a
        ld a, d
        add a, a
        add a, a
        add a, a
        add a, a
        or e
        and $3F                 ; tone, high 6 bits
        out (PSG_PORT), a
        ret

;------------------------------------------------------------------------------
; Title tune (MODE_TITLE only): channel 1 melody, channel 2 bass, quiet. A new
; 16th note every BG_STEP frames; the note gets softer on its last frame so
; repeated notes stay apart. Loops until fire starts the game (stop_music).
BG_STEP         equ 4           ; frames per 16th note (4 = ~15 notes a second)
BG_ATT          equ 10          ; melody attenuation (0 = loudest, 15 = off)
BG_BASS_ATT     equ 12          ; bass attenuation
bg_start:
        ld hl, bg_melody
        ld (bg_ptr), hl
        ld hl, bg_bass
        ld (bg_bass_ptr), hl
        ld a, 1                 ; first note on the next update
        ld (bg_frames), a
        xor a
        ld (bg_beat), a
        ret

update_bg:
        ld hl, bg_frames
        dec (hl)
        jr z, .step
        ld a, (hl)
        dec a
        ret nz
        ld a, $B0 | (BG_ATT + 3)        ; last frame of the note: softer
        out (PSG_PORT), a
        ret
.step:  ld (hl), BG_STEP
        ld hl, (bg_ptr)
        ld a, (hl)
        cp $FF
        jr nz, .note
        call bg_start           ; end of the tune: from the top
        ld a, BG_STEP
        ld (bg_frames), a
        ld hl, bg_melody
        ld a, (hl)
.note:  inc hl
        ld (bg_ptr), hl
        call bg_divider
        ld c, $A0               ; channel 1
        call psg_tone
        ld a, $B0 | BG_ATT
        out (PSG_PORT), a
        ld hl, bg_beat
        ld a, (hl)
        ld b, a
        inc a
        and 3
        ld (hl), a
        ld a, b
        or a
        jr z, .bass             ; on the beat: a bass note
        cp 2
        ret nz
        ld a, $DF               ; half a beat later: bass off
        out (PSG_PORT), a
        ret
.bass:  ld hl, (bg_bass_ptr)
        ld a, (hl)
        inc hl
        ld (bg_bass_ptr), hl
        call bg_divider
        ex de, hl
        add hl, hl              ; x4: two octaves down
        add hl, hl
        ex de, hl
        ld c, $C0               ; channel 2
        call psg_tone
        ld a, $D0 | BG_BASS_ATT
        out (PSG_PORT), a
        ret

; A = note index -> DE = its divider from bg_notes. Clobbers HL.
bg_divider:
        ld l, a
        ld h, 0
        add hl, hl
        ld de, bg_notes
        add hl, de
        ld e, (hl)
        inc hl
        ld d, (hl)
        ret

; Background tune during play: the hectic part of "Flight of the Bumblebee"
; (Rimsky-Korsakov, 1900). 1 byte per 16th note: an index into bg_notes; $FF = loop.
; Bass: 1 byte per beat (4 sixteenths), played two octaves below its bg_notes entry.
bg_notes:       ; tone dividers, F4 .. E6
        dw 320, 302, 285, 269, 254, 240, 226, 214, 202, 190, 180, 170   ; F4 .. E5
        dw 160, 151, 143, 135, 127, 120, 113, 107, 101, 95, 90, 85   ; F5 .. E6
bg_melody:
        db 23, 22, 21, 20, 21, 20, 19, 18   ; E6 D#6 D6 C#6 D6 C#6 C6 B5
        db 19, 18, 17, 16, 15, 14, 13, 12   ; C6 B5 A#5 A5 G#5 G5 F#5 F5
        db 11, 10,  9,  8,  9,  8,  7,  6   ; E5 D#5 D5 C#5 D5 C#5 C5 B4
        db  7,  6,  5,  4,  3,  2,  1,  0   ; C5 B4 A#4 A4 G#4 G4 F#4 F4
        db 11, 10,  9,  8,  7, 12, 11, 10   ; E5 D#5 D5 C#5 C5 F5 E5 D#5
        db 11, 10,  9,  8,  7,  8,  9, 10   ; E5 D#5 D5 C#5 C5 C#5 D5 D#5
        db 11, 10,  9,  8,  7, 12, 11, 10   ; E5 D#5 D5 C#5 C5 F5 E5 D#5
        db 11, 10,  9,  8,  7,  8,  9, 10   ; E5 D#5 D5 C#5 C5 C#5 D5 D#5
        db 11, 10,  9,  8,  9,  8,  7,  6   ; E5 D#5 D5 C#5 D5 C#5 C5 B4
        db  7,  8,  9, 10, 11, 12, 11, 10   ; C5 C#5 D5 D#5 E5 F5 E5 D#5
        db 11, 10,  9,  8,  9,  8,  7,  6   ; E5 D#5 D5 C#5 D5 C#5 C5 B4
        db  7,  8,  9, 10, 11, 12, 11, 10   ; C5 C#5 D5 D#5 E5 F5 E5 D#5
        db 16, 15, 14, 13, 12, 17, 16, 15   ; A5 G#5 G5 F#5 F5 A#5 A5 G#5
        db 16, 15, 14, 13, 12, 13, 14, 15   ; A5 G#5 G5 F#5 F5 F#5 G5 G#5
        db 16, 15, 14, 13, 12, 17, 16, 15   ; A5 G#5 G5 F#5 F5 A#5 A5 G#5
        db 16, 15, 14, 13, 12, 13, 14, 15   ; A5 G#5 G5 F#5 F5 F#5 G5 G#5
        db 16, 15, 14, 13, 14, 13, 12, 11   ; A5 G#5 G5 F#5 G5 F#5 F5 E5
        db 12, 13, 14, 15, 16, 17, 16, 15   ; F5 F#5 G5 G#5 A5 A#5 A5 G#5
        db 16, 15, 14, 13, 14, 13, 12, 11   ; A5 G#5 G5 F#5 G5 F#5 F5 E5
        db 12, 13, 14, 15, 16, 18, 19, 21   ; F5 F#5 G5 G#5 A5 B5 C6 D6
        db $FF
bg_bass:         ; A3/E3 under the E theme, D3/A3 under the A theme
        db 16, 11, 16, 11, 16, 11, 16, 11
        db 16, 11, 16, 11, 16, 11, 16, 11
        db 16, 11, 16, 11, 16, 11, 16, 11
        db 9, 16, 9, 16, 9, 16, 9, 16
        db 9, 16, 9, 16, 9, 16, 9, 16
        assert $ - bg_bass == (bg_bass - bg_melody - 1) / 4

; Level complete: a bright C major fanfare, C - F - G - C (~2.4 s)
jingle_melody:
        db 1, 2                 ; loud, plucked
        dw  214 : db  8     ; C5
        dw  170 : db  8     ; E5
        dw  143 : db  8     ; G5
        dw  107 : db 16     ; C6
        dw  127 : db  8     ; A5
        dw  160 : db  8     ; F5
        dw  127 : db  8     ; A5
        dw  107 : db 16     ; C6
        dw  113 : db  8     ; B5
        dw  143 : db  8     ; G5
        dw  113 : db  8     ; B5
        dw   95 : db  8     ; D6
        dw  107 : db 40     ; C6
        dw 0 : db 0
jingle_bass:
        db 4, 2                 ; a little softer
        dw  855 : db 40     ; C3
        dw  641 : db 40     ; F3
        dw  571 : db 32     ; G3
        dw  428 : db 40     ; C4
        dw 0 : db 0

; Game over: the classic "wah, wah, wah, wahhh" - two voices sliding down a
; half step at a time, the last note held and fading (~3.5 s)
defeat_melody:
        db 1, 3                 ; loud, slow fade
        dw  285 : db  28    ; G4
        dw  302 : db  28    ; F#4
        dw  320 : db  28    ; F4
        dw  339 : db 126    ; E4
        dw 0 : db 0
defeat_bass:
        db 3, 3
        dw  855 : db  28    ; C3
        dw  906 : db  28    ; B2
        dw  960 : db  28    ; A#2
        dw 1017 : db 126    ; A2
        dw 0 : db 0

psg_mute:
        ld a, $9F               ; channel 0 volume off
        out (PSG_PORT), a
        ld a, $BF               ; channel 1
        out (PSG_PORT), a
        ld a, $DF               ; channel 2
        out (PSG_PORT), a
        ld a, $FF               ; noise
        out (PSG_PORT), a
        ret

;==============================================================================
; VDP helpers
;==============================================================================

; B = register, C = value
vdp_write_reg:
        ld a, c
        out (VDP_CTRL), a
        ld a, b
        or $80
        out (VDP_CTRL), a
        ret

; HL = VRAM address to start writing at
vdp_set_write:
        ld a, l
        out (VDP_CTRL), a
        ld a, h
        and $3F
        or $40
        out (VDP_CTRL), a
        ret

vdp_init:
        in a, (VDP_CTRL)        ; reset the control-port latch
        ld hl, vdp_regs
        ld b, 0
.loop:  ld c, (hl)
        call vdp_write_reg
        inc hl
        inc b
        ld a, b
        cp 8
        jr nz, .loop
        ret

vdp_regs:
        db $02                          ; R0: Graphics II (M2), no ext video
        db VDP_R1_16K                   ; R1: 16K, display off, no IRQ (for now)
        db NAME_TABLE / $400            ; R2: name table
        db $FF                          ; R3: color table $2000, full 6K (Graphics II)
        db $03                          ; R4: pattern table $0000, full 6K (Graphics II)
        db SPR_ATTR / $80               ; R5: sprite attributes
        db SPR_PAT / $800               ; R6: sprite patterns
        db COL_BLACK                    ; R7: backdrop / border

; Fill all 16K of VRAM with 0
vdp_clear_vram:
        ld hl, 0
        call vdp_set_write
        ld de, $4000
        xor a
.loop:  out (VDP_DATA), a
        dec de
        ld a, d
        or e
        ld a, 0
        jr nz, .loop
        ret

; HL = VRAM dest, BC = count, A = value
vdp_fill:
        ld e, a
        call vdp_set_write
.loop:  ld a, e
        out (VDP_DATA), a
        dec bc
        ld a, b
        or c
        jr nz, .loop
        ret

; HL = source, DE = VRAM dest, BC = count
vdp_copy:
        ex de, hl
        call vdp_set_write
        ex de, hl
.loop:  ld a, (hl)
        out (VDP_DATA), a
        inc hl
        dec bc
        ld a, b
        or c
        jr nz, .loop
        ret

; HL = list of (source, VRAM dest, length) words, ending with dw 0
; (the format png2tms.py generates)
load_screen:
        ld e, (hl)
        inc hl
        ld d, (hl)              ; DE = source
        inc hl
        ld a, d
        or e
        ret z                   ; dw 0 = end of list
        push de
        ld e, (hl)
        inc hl
        ld d, (hl)              ; DE = VRAM dest
        inc hl
        ld c, (hl)
        inc hl
        ld b, (hl)              ; BC = length
        inc hl
        ex (sp), hl             ; HL = source, list pointer saved on the stack
        call vdp_copy
        pop hl
        jr load_screen

;==============================================================================
; Title credits: each line rises out of the basement water letter by letter
; (left to right), ripples on a sine wave for ~2 s, sinks, and the next follows.
; update_scroller draws the next frame into scroll_buf (RAM); scroll_blit copies
; it into the pattern table at the start of vblank.
;==============================================================================

; Credits area: name table cells -> the column tiles, colors, first frame
init_scroller:
        ld hl, NAME_TABLE + SCROLL_ROW*32 + SCROLL_COL
        ld a, SCROLL_TILE
        call .row
        ld hl, NAME_TABLE + (SCROLL_ROW+1)*32 + SCROLL_COL
        ld a, SCROLL_TILE+1
        call .row
        ld hl, COLOR_TABLE + $1000 + SCROLL_TILE*8      ; every column: the gradient
        call vdp_set_write
        ld c, SCROLL_COLS
.cols:  ld hl, scroll_colors
        ld b, 16
.color: ld a, (hl)
        out (VDP_DATA), a
        inc hl
        djnz .color
        dec c
        jr nz, .cols
        xor a
        ld (scroll_line), a
        ld (scroll_phase), a
        ld (scroll_t), a
        call update_scroller.draw       ; both halves, so the first blits show
        jr update_scroller.draw         ; something sane
.row:   push af
        call vdp_set_write
        pop af
        ld b, SCROLL_COLS
.cell:  out (VDP_DATA), a
        add a, 2
        djnz .cell
        ret

; The credits half drawn last -> VRAM (in vblank: OTIR is too fast for active
; display). Drawing and copying half the columns per frame keeps the title loop
; (with its many drops) inside one frame.
scroll_blit:
        ld hl, PAT_TABLE + $1000 + SCROLL_TILE*8
        ld de, scroll_buf
        ld a, (scroll_half)
        or a
        jr z, .left
        ld bc, SCROLL_HALF*16
        add hl, bc
        ex de, hl
        add hl, bc
        ex de, hl
.left:  call vdp_set_write
        ex de, hl
        ld c, VDP_DATA
        ld b, SCROLL_HALF*16
        otir
        ret
        assert SCROLL_HALF*16 < 256 && SCROLL_COLS == 2*SCROLL_HALF

; Next frame of the credits: one half of the columns, alternating
update_scroller:
        ld hl, scroll_t
        inc (hl)
        ld a, (scroll_phase)
        or a
        ld a, (hl)
        jr nz, .sinking
        cp SCROLL_HOLD
        jr c, .draw
        ld (hl), 0              ; risen and held: start sinking
        ld a, 1
        ld (scroll_phase), a
        jr .draw
.sinking:
        cp SCROLL_SINK
        jr c, .draw
        ld (hl), 0              ; gone: the next line rises
        xor a
        ld (scroll_phase), a
        ld a, (scroll_line)
        inc a
        cp SCROLL_LINES
        jr c, .line
        xor a
.line:  ld (scroll_line), a
.draw:  ld a, (scroll_line)     ; IX = this line's text
        add a, a
        ld e, a
        ld d, 0
        ld hl, scroll_lines
        add hl, de
        ld a, (hl)
        inc hl
        ld h, (hl)
        ld l, a
        push hl
        pop ix
        ld de, scroll_buf
        ld c, 0                 ; C = column x 2
        ld a, 2*SCROLL_HALF
        ld hl, scroll_half
        inc (hl)
        bit 0, (hl)
        jr z, .half             ; left half
        ld bc, SCROLL_HALF      ; right half: skip the left half's text + buffer
        add ix, bc
        ld de, scroll_buf + SCROLL_HALF*16
        ld c, 2*SCROLL_HALF
        ld a, 2*SCROLL_COLS
.half:  ld (scroll_end), a
.col:   push bc
        ; k = how far this column has moved: (t - 2*column) / 2, 0..16-SCROLL_REST
        ld a, (scroll_t)
        sub c
        jr nc, .u
        xor a                   ; not started yet
.u:     srl a
        cp 16 - SCROLL_REST
        jr c, .k
        ld a, 16 - SCROLL_REST
.k:     ld b, a
        ld a, (scroll_phase)
        or a
        jr nz, .down
        ld a, 16                ; rising: 16 (under the water) -> SCROLL_REST
        sub b
        jr .base
.down:  ld a, SCROLL_REST       ; sinking: SCROLL_REST -> 16
        add a, b
.base:  cp 16
        jr z, .top              ; under the water: nothing to show
        ld b, a
        ld a, (frame_count)     ; + the ripple
        add a, c
        and 31
        ld hl, scroll_sine
        add a, l
        ld l, a
        adc a, h
        sub l
        ld h, a
        ld a, (hl)
        add a, b
        cp 16
        jr c, .top
        ld a, 16                ; rippled back under the water
.top:   ld b, a                 ; B = the letter's top line, 1..16
        ld a, (ix+0)
        inc ix
        call glyph_addr
        ld a, b
        call scroll_column
        pop bc
        inc c
        inc c
        ld a, (scroll_end)
        cp c
        jr nz, .col
        ld hl, scroll_half      ; keep it 0/1 for scroll_blit
        ld a, (hl)
        and 1
        ld (hl), a
        ret

; One column's 16 lines at DE (DE advances by 16): A blank lines (A = 1..16, never
; more: that would overrun scroll_buf), then the glyph at HL, cut off at the
; bottom of the area. Clobbers A, BC, HL.
scroll_column:
        ld c, a
        ld b, a
        inc b
        xor a
        jr .above
.blank: ld (de), a
        inc de
.above: djnz .blank
        ld a, 16
        sub c
        ret z                   ; all blank
        ld c, a                 ; C = lines left
        cp 8
        jr c, .rows
        ld a, 8
.rows:  ld b, a
        ld a, c
        sub b
        ld c, a                 ; C = blank lines under the glyph
.glyph: ld a, (hl)
        ld (de), a
        inc hl
        inc de
        djnz .glyph
        ld b, c
        inc b
        xor a
        jr .below
.blank2:
        ld (de), a
        inc de
.below: djnz .blank2
        ret

; A = ASCII character ($20-$5F) -> HL = its 8 lines in font. Clobbers A.
glyph_addr:
        push de
        sub FONT_FIRST
        ld l, a
        ld h, 0
        add hl, hl
        add hl, hl
        add hl, hl
        ld de, font
        add hl, de
        pop de
        ret

; Ripple: the letter's top line moves -3..+3 (32 steps per wave)
scroll_sine:
        db 0, 1, 1, 2, 2, 2, 3, 3, 3, 3, 3, 2, 2, 2, 1, 1
        db 0, -1, -1, -2, -2, -2, -3, -3, -3, -3, -3, -2, -2, -2, -1, -1

; Per line of the area (top tile, then bottom tile): bright above, deep blue below
scroll_colors:
        db $F1, $F1, $F1, $F1, $F1, $F1, $71, $71
        db $71, $71, $51, $51, $51, $41, $41, $41

scroll_lines:
        dw scroll_text0, scroll_text1, scroll_text2
scroll_text0:
        db " CODED BY CBMEEKS AND AI  "
scroll_text1:
        db " ORIGINAL C64 VERSION BY: "
scroll_text2:
        db "TONY BRANTNER - AHOY! 1987"
        assert $ - scroll_text2 == SCROLL_COLS && scroll_text2 - scroll_text1 == SCROLL_COLS
        assert scroll_text1 - scroll_text0 == SCROLL_COLS

;==============================================================================
; Data
;==============================================================================
        include "title.asm"     ; build/gen/title.asm (from assets/gfx/title.png)
        include "fred.asm"      ; build/gen/fred.asm  (from assets/gfx/Fred-*.png)
        include "drop.asm"      ; build/gen/drop.asm  (from assets/gfx/drop.png)
        include "digits.asm"    ; src/digits.asm
        include "font.asm"      ; common/font.asm: credits + "BONUS 1000"

;==============================================================================
; Pad the ROM to the next 8K step (8K, 16K, 24K or 32K)
;==============================================================================
rom_end:
ROM_SIZE        equ rom_end - CART_START
        ds ((ROM_SIZE + $1FFF) & $E000) - ROM_SIZE, $FF

        ; sanity check: must fit in 32K
        assert rom_end <= $10000
