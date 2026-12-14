;==============================================================================
; coleco.inc - ColecoVision hardware definitions (sjasmplus syntax)
;==============================================================================

;--- Memory map ---------------------------------------------------------------
BIOS_START      equ $0000       ; 8K OS7 BIOS $0000-$1FFF
RAM_START       equ $7000       ; 1K RAM $7000-$73FF (mirrored up to $7FFF)
RAM_END         equ $7400
BIOS_STACK      equ $73B9       ; stack top used by OS7; BIOS vars live above it
CART_START      equ $8000       ; cartridge ROM $8000-$FFFF (32K)

;--- I/O ports ----------------------------------------------------------------
VDP_DATA        equ $BE         ; TMS9918A VRAM data (read/write)
VDP_CTRL        equ $BF         ; TMS9918A control (write) / status (read)
PSG_PORT        equ $FF         ; SN76489A sound chip (write only)
CTRL_PORT1      equ $FC         ; controller 1 read
CTRL_PORT2      equ $FF         ; controller 2 read
CTRL_KEYPAD     equ $80         ; write: select keypad / right button mode
CTRL_JOY        equ $C0         ; write: select joystick / left button mode

;--- Joystick bits (active LOW after reading in joystick mode) -----------------
JOY_UP          equ 0
JOY_RIGHT       equ 1
JOY_DOWN        equ 2
JOY_LEFT        equ 3
JOY_FIRE        equ 6           ; left fire button

;--- VDP register values ------------------------------------------------------
VDP_R1_16K      equ $80         ; 16K VRAM
VDP_R1_BLANK    equ $40         ; 1 = display on
VDP_R1_IE       equ $20         ; 1 = vblank interrupt (NMI on Coleco)
VDP_R1_M1       equ $10         ; text mode
VDP_R1_M3       equ $08         ; multicolor mode
VDP_R1_SIZE     equ $02         ; 16x16 sprites
VDP_R1_MAG      equ $01         ; magnified sprites

;--- TMS9918A colors ----------------------------------------------------------
COL_TRANSPARENT equ 0
COL_BLACK       equ 1
COL_MED_GREEN   equ 2
COL_LT_GREEN    equ 3
COL_DK_BLUE     equ 4
COL_LT_BLUE     equ 5
COL_DK_RED      equ 6
COL_CYAN        equ 7
COL_MED_RED     equ 8
COL_LT_RED      equ 9
COL_DK_YELLOW   equ 10
COL_LT_YELLOW   equ 11
COL_DK_GREEN    equ 12
COL_MAGENTA     equ 13
COL_GRAY        equ 14
COL_WHITE       equ 15

;--- OS7 BIOS entry points (optional; you can drive the hardware directly) -----
PLAY_SONGS      equ $1F61
ACTIVATEP       equ $1F64
PUTOBJP         equ $1F6A
LOAD_ASCII      equ $1F7F       ; copy BIOS font into the pattern table
FILL_VRAM       equ $1F82       ; HL=VRAM addr, DE=count, A=value
MODE_1          equ $1F85
UPDATE_SPINNER  equ $1F88
INIT_TABLEP     equ $1F8B
GET_VRAMP       equ $1F8E
PUT_VRAMP       equ $1F91
INIT_SPR_ORDERP equ $1F94
WR_SPR_NM_TBLP  equ $1F97
INIT_TIMERP     equ $1F9A
FREE_SIGNALP    equ $1F9D
REQUEST_SIGNALP equ $1FA0
TEST_SIGNALP    equ $1FA3
WRITE_REGISTERP equ $1FA6
WRITE_VRAMP     equ $1FA9
READ_VRAMP      equ $1FAC
INIT_WRITERP    equ $1FAF
SOUND_INITP     equ $1FB2
PLAY_ITP        equ $1FB5
INIT_TABLE      equ $1FB8       ; A=table code, HL=VRAM addr
GET_VRAM        equ $1FBB
PUT_VRAM        equ $1FBE
INIT_SPR_ORDER  equ $1FC1
WR_SPR_NM_TBL   equ $1FC4
INIT_TIMER      equ $1FC7
FREE_SIGNAL     equ $1FCA
REQUEST_SIGNAL  equ $1FCD
TEST_SIGNAL     equ $1FD0
TIME_MGR        equ $1FD3
TURN_OFF_SOUND  equ $1FD6
WRITE_REGISTER  equ $1FD9       ; B=register, C=value
READ_REGISTER   equ $1FDC
WRITE_VRAM      equ $1FDF       ; HL=source, DE=VRAM addr, BC=count
READ_VRAM       equ $1FE2
INIT_WRITER     equ $1FE5
WRITER          equ $1FE8
POLLER          equ $1FEB
SOUND_INIT      equ $1FEE
PLAY_IT         equ $1FF1
SOUND_MAN       equ $1FF4
ACTIVATE        equ $1FF7
PUTOBJ          equ $1FFA
RAND_GEN        equ $1FFD
