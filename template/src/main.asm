;==============================================================================
; main.asm - ColecoVision "Hello" cartridge (sjasmplus)
;
; Drives the TMS9918A directly (no BIOS calls) in Graphics I mode:
;   pattern table  $0000   name table  $1800   color table $2000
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
        db "PRESENTS DEMO/HELLO COLECO/2026"

;==============================================================================
; Entry point
;==============================================================================
start:
        di
        ld sp, BIOS_STACK
        call psg_mute

        ; clear RAM variables
        xor a
        ld (frame_count), a

        call vdp_init
        call vdp_clear_vram
        call load_font
        call load_colors

        ; hide all sprites ($D0 in the first Y slot ends the sprite list)
        ld hl, SPR_ATTR
        call vdp_set_write
        ld a, $D0
        out (VDP_DATA), a

        ; print the message
        ld hl, NAME_TABLE + 11*32 + 10   ; row 11, column 10
        ld de, msg_hello
        call print_at
        ld hl, NAME_TABLE + 13*32 + 7
        ld de, msg_sub
        call print_at

        ; display on + vblank interrupt on
        ld b, 1
        ld c, VDP_R1_16K | VDP_R1_BLANK | VDP_R1_IE
        call vdp_write_reg

main_loop:
        call wait_vblank
        ; --- per-frame game logic goes here ---
        jr main_loop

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
        db $00                          ; R0: Graphics I, no ext video
        db VDP_R1_16K                   ; R1: 16K, display off, no IRQ (for now)
        db NAME_TABLE / $400            ; R2: name table
        db COLOR_TABLE / $40            ; R3: color table
        db PAT_TABLE / $800             ; R4: pattern table
        db SPR_ATTR / $80               ; R5: sprite attributes
        db SPR_PAT / $800               ; R6: sprite patterns
        db (COL_WHITE << 4) | COL_DK_BLUE ; R7: text color / backdrop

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

; Font glyphs go at pattern index = ASCII code, so text bytes map 1:1.
load_font:
        ld hl, font
        ld de, PAT_TABLE + FONT_FIRST*8
        ld bc, font_end - font
        jp vdp_copy

; 32 color-table entries, one per group of 8 patterns: white on transparent
load_colors:
        ld hl, COLOR_TABLE
        call vdp_set_write
        ld b, 32
        ld a, (COL_WHITE << 4) | COL_TRANSPARENT
.loop:  out (VDP_DATA), a
        nop
        nop
        djnz .loop
        ret

; HL = name-table address, DE = zero-terminated string
print_at:
        call vdp_set_write
.loop:  ld a, (de)
        or a
        ret z
        out (VDP_DATA), a
        inc de
        jr .loop

;==============================================================================
; Data
;==============================================================================
msg_hello:      db "HELLO COLECO!", 0
msg_sub:        db "Z80 + SJASMPLUS 2026", 0

        include "font.asm"

;==============================================================================
; Pad the ROM to a multiple of 8K
;==============================================================================
rom_end:
ROM_SIZE        equ rom_end - CART_START
        ds ((ROM_SIZE + $1FFF) & $E000) - ROM_SIZE, $FF

        ; sanity check: must fit in 32K
        assert rom_end <= $10000
