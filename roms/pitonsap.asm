.project pitonsap.rom
.tape v06c-rom
        .org 0100h

; ============================================================
; ПИТОН-САПЁР для Вектора-06Ц
; Этап 5: музыка и звуки (клавиши M и N)
; ============================================================
; Экран 256x256, 16 цветов. Адрес байта = плоскость + столбец*256 + Y,
; где столбец = x/8, а Y = 255 - строка (верхняя строка = 0FFh).
; Биты номера цвета: E000h=бит0, C000h=бит1, A000h=бит2, 8000h=бит3.
;
; Основной цикл ничего не рисует во время игры: он кладёт задания
; в очередь, а RST 7 выводит их сразу после начала кадра.

C_WHITE     EQU 1
C_YELLOW    EQU 2
C_RED       EQU 4
C_LINE      EQU 11
C_LGREEN    EQU 15
IMG_ROWS    EQU 184             ; верх меню хранится картинкой
DIGIT_Y     EQU 88
DIGIT_COL   EQU 14

GRID        EQU 06000h          ; поле 32x29: 0, APPLE или SNAKE+направление
QUEUE       EQU 06400h          ; 64 задания по 4 байта (ровно страница)
FIELD_H     EQU 29
APPLE       EQU 1
SNAKE       EQU 080h            ; + сколько звеньев в клетке (дух пересекает себя)
T_EMPTY     EQU 0
T_APPLE     EQU 1
T_HEAD      EQU 2
T_TAIL      EQU 6
T_BODY      EQU 10
T_STONE     EQU 42              ; серый камень 0..8
T_RED       EQU 51              ; красный (мина) 0..8
T_DIM       EQU 60              ; след съеденного фантома 0..8
T_BOOM      EQU 109             ; след мины, съеденной со щитом
T_FATAL     EQU 110             ; жёлтый: та самая мина 0..8
BAG_N       EQU 10
T_HEADN     EQU 119             ; голова без языка, +4 со щитом
MIN_SHOW    EQU 75              ; сообщение держится не меньше 1,5 с
LINEBUF     EQU 07D00h          ; нижняя строка: 32 кода букв
LINECOL     EQU 07D20h          ; и 32 цвета
VARIANT     EQU 67              ; +67: голова со щитом, тело духа
DIRQ        EQU 07900h          ; 1024 направления от хвоста к голове
STONES      EQU 06800h          ; камни: 80h есть, 40h мина, 20h съеден, 0..7 цифра
GRPID       EQU 06C00h          ; номер группы в клетке
GROUPS      EQU 07000h          ; 64 группы по 32 байта: n, фантомы, n адресов
POPTAB      EQU 07800h          ; таблица "сколько единиц в байте"
MAX_GROUPS  EQU 64
WIN_W       EQU 26              ; мест для окна 5x3 по горизонтали
WIN_H       EQU 25              ; и по вертикали
PLACES      EQU 650             ; WIN_W*WIN_H
MSG_FRAMES  EQU 250
APPLE_EVERY EQU 700             ; кадров между яблоками (14 с)
APPLE_MAX   EQU 5
PER_FRAME   EQU 8               ; заданий за одно прерывание

ST_MENU     EQU 0
ST_PLAY     EQU 1
ST_PAUSE    EQU 2
ST_OVER     EQU 3

; биты в pressed
K_UP        EQU 001h
K_RIGHT     EQU 002h
K_DOWN      EQU 004h
K_LEFT      EQU 008h
K_VK        EQU 010h
K_AR2       EQU 020h
K_SPACE     EQU 040h
K_US        EQU 080h            ; УС
K_UNPAUSE   EQU 0CFh            ; пробел, стрелки, УС

start:
        di
        xra a
        out 10h                 ; отключить квазидиск
        lxi sp, 08000h
        mvi a, 0C9h             ; пока прерывание пустое
        sta 0038h
        call sound_init
        call clrscr
        call init_pop
        call set_palette
        mvi a, 0C3h             ; JMP irq
        sta 0038h
        lxi h, irq
        shld 0039h
        call show_menu

; ============================================================
; Главный цикл: раз в кадр
; ============================================================
main:
        ei
        hlt
        lda state
        cpi ST_PLAY
        jz do_play
        cpi ST_PAUSE
        jz do_pause
        cpi ST_OVER
        jz do_over

; --- меню: 1..5 начинают игру ---
        call tongue_menu
        call take_digit
        ora a
        jz main
        sta speed
        call new_game
        jmp main

; --- конец игры ---
do_over:
        call take_digit
        ora a
        jz ov_keys
        sta speed
        call new_game
        jmp main
ov_keys:
        call take_keys
        mov b, a
        ani K_VK
        jz ov_menu
        call new_game
        jmp main
ov_menu:
        mov a, b
        ani K_AR2
        jz main
        call show_menu
        jmp main

; --- пауза ---
do_pause:                               ; стрелки и УС сразу действуют
        call elapsed            ; пауза в счёт хода не идёт
        call take_keys
        mov b, a
        ani K_UNPAUSE
        jz main
        push b
        call msg_clear          ; вернуть длину
        mvi a, ST_PLAY
        sta state
        pop b
        mov a, b
        ani K_SPACE
        jnz main
        jmp dp_turns

; --- игра ---
do_play:
        call tongue_game
        call take_keys
        mov b, a
        ani K_SPACE
        jz dp_turns
        mvi a, ST_PAUSE
        sta state
        lda pauses
        cpi 99
        jnc dp_pmax
        inr a
        sta pauses
dp_pmax:
        call msg_clear
        lxi h, str_pause
        call line_show
        jmp main
dp_turns:
        mov a, b
        ani K_US
        jz dp_keys
        push b
        call hint
        pop b
dp_keys:
        mov a, b
        rrc
        mvi c, 0                ; вверх
        cc want_turn
        mov a, b
        ani K_RIGHT
        mvi c, 1
        cnz want_turn
        mov a, b
        ani K_DOWN
        mvi c, 2
        cnz want_turn
        mov a, b
        ani K_LEFT
        mvi c, 3
        cnz want_turn

        call msg_timer
        call apple_timer
        ; считаем настоящие кадры: долгий расчёт (новая группа камней)
        ; укладывается внутрь хода и не растягивает его
        call elapsed            ; B = кадров с прошлого прохода
        lda step_left
        sub b
        jz dp_step
        jc dp_step
        sta step_left
        jmp main
dp_step:
        mov b, a                ; 0 или опоздание со знаком минус
        call step_time
        add b
        jz dp_late
        jm dp_late
        jmp dp_set
dp_late:
        mvi a, 1
dp_set: sta step_left
        call do_step
        jmp main

; ------------------------------------------------------------
; Запомнить поворот C. В очереди поворотов до двух.
; Нельзя повторить направление или развернуться назад.
want_turn:
        lda turns
        cpi 2
        rnc
        ora a
        lda dir
        jz wt_cmp
        lda turn1
wt_cmp: cmp c
        rz
        xri 2
        cmp c
        rz
        lxi h, turns
        mov a, m
        inr m
        ora a
        lxi h, turn1
        jz wt_put
        inx h
wt_put: mov m, c
        ret

; B = кадров с прошлого вызова
elapsed:
        lda frame_no
        mov e, a
        lxi h, last_frame
        sub m
        mov m, e
        mov b, a
        ret

; кадров на один ход для текущей скорости
step_time:
        lda speed
        dcr a
        mov e, a
        mvi d, 0
        lxi h, frames_tab
        dad d
        mov a, m
        ret
frames_tab: db 14, 11, 8, 6, 5

; ============================================================
; Один ход
; ============================================================
do_step:
        lda dir
        sta old_dir
        lxi h, turns
        mov a, m
        ora a
        jz st_move
        dcr m
        lda turn1
        sta dir
        lda turn2
        sta turn1
st_move:
        lhld head_x             ; L = x, H = y
        lda dir
        call move
        shld new_x

        ; сначала убрать хвост (голова может идти на его место)
        xra a
        sta grew
        lda grow
        ora a
        jz st_tail
        dcr a
        sta grow
        mvi a, 1
        sta grew
        jmp st_check
st_tail:
        call tail_remove

st_check:
        lhld new_x
        call cell_addr
        ldax d
        ora a
        jp st_free
        lda ghost               ; там тело
        ora a
        jz die_self
        dcr a
        sta ghost
        mvi a, 1
        sta redraw
        sta hud_dirty
        lxi h, str_ghost
        call msg_show
        mvi a, S_BONUS
        call sfx
        push h
        lxi h, sh_ghost
        shld shake_ptr
        pop h
        lhld new_x
        call cell_addr
        xra a
st_free:
        sta hit
        lxi h, STONES-GRID
        dad d
        mov a, m
        sta stone_here
        ani 0E0h
        cpi 0C0h                ; есть, мина, не съеден
        jnz st_safe
        lda ins
        ora a
        jz die_mine
        dcr a                   ; щит спас
        sta ins
        mvi a, 1
        sta hud_dirty
        mov a, m
        ori 020h
        mov m, a
        lxi h, str_save
        call msg_show
        mvi a, S_SAVE
        call sfx
        push h
        lxi h, sh_save
        shld shake_ptr
        pop h
st_safe:

        ; запомнить шаг для хвоста
        call dq_push
        lda grew
        ora a
        jz st_old
        lhld snake_len          ; хвост остался на месте - питон длиннее
        inx h
        shld snake_len
        call len_record
        lda msg_time            ; строку занимает сообщение?
        lxi h, msg_time+1
        ora m
        cz len_numbers
st_old:
        ; старая голова становится телом: вход old_dir, выход dir
        lhld head_x
        lda tail_x              ; если это уже хвост, его рисует хвост
        cmp l
        jnz st_body
        lda tail_y
        cmp h
        jnz st_body
        lda dir
        adi T_TAIL
        jmp st_put
st_body:
        lda parity
        xri 1
        sta parity
        mov c, a
        lda old_dir
        add a
        add a
        mov b, a
        lda dir
        add b
        add a
        add c
        adi T_BODY
st_put:
        lhld head_x
        call q_tile

        ; новая голова
        lhld new_x
        shld head_x
        call cell_addr
        ldax d
        ora a
        jm hd_inc
        mvi a, SNAKE
hd_inc: inr a
        stax d
        lda dir
        adi T_HEAD
        lhld head_x
        call q_tile

        lda stone_here
        ani 0E0h
        cpi 080h                ; целый фантом
        cz eat_phantom
        lda hit
        cpi APPLE
        jnz st_end

; --- съел яблоко ---
        mvi a, S_APPLE
        call sfx
        lxi h, apples_on
        dcr m
        lda grow
        adi 2
        jnc ea_g
        mvi a, 0FFh
ea_g:   sta grow
        lhld apples
        inx h
        shld apples
        lda speed
        mov c, a
        lxi h, 0
        lxi d, 10
ea_add: dad d
        dcr c
        jnz ea_add
        xchg
        call add_score
        ; каждые 10 яблок - ещё маяк
        lhld apples
        lxi d, -10
ea_mod: dad d
        jc ea_mod
        mov a, l
        cpi 0F6h                ; остаток был 0
        jnz ea_no10
        call add_hint
        mvi a, S_BONUS
        call sfx
        lxi h, str_ten
        call msg_show
ea_no10:
        lda apples_on
        ora a
        cz place_apple
        call place_group
st_end:
        lda redraw
        ora a
        jz st_hud
        xra a
        sta redraw
        call redraw_snake
st_hud:
        lda hud_dirty
        ora a
        rz
        xra a
        sta hud_dirty
        jmp draw_values

; DE = прибавить к очкам
add_score:
        mvi a, 1
        sta hud_dirty
        lhld score
        dad d
        shld score
        xchg                    ; DE = очки
        lhld record
        mov a, l
        sub e
        mov a, h
        sbb d
        rnc
        xchg
        shld record
        ret

; ------------------------------------------------------------
; Убрать одно звено с хвоста
tail_remove:
        lhld tail_x
        call cell_addr          ; DE = клетка
        ldax d
        dcr a
        cpi SNAKE
        jz tr_free
        stax d                  ; здесь остаётся другое звено
        jmp tr_next
tr_free:
        xra a
        stax d
        call under_tile
        lhld tail_x
        call q_tile
tr_next:
        call dq_pop             ; A = куда ушёл хвост
        lhld tail_x
        call move
        shld tail_x
        call cell_addr
        ldax d
        cpi SNAKE+1
        rnz                     ; поверх хвоста лежит звено новее
        call dq_peek
        adi T_TAIL
        lhld tail_x
        jmp q_tile

; очередь направлений
dq_push:
        lhld dq_in
        push h
        inx h
        mov a, h
        ani 3
        mov h, a
        shld dq_in
        pop h
        lxi d, DIRQ
        dad d
        lda dir
        mov m, a
        ret
dq_pop:
        lhld dq_out
        push h
        inx h
        mov a, h
        ani 3
        mov h, a
        shld dq_out
        pop h
        lxi d, DIRQ
        dad d
        mov a, m
        ret
dq_peek:
        lhld dq_out
        lxi d, DIRQ
        dad d
        mov a, m
        ret

; Перерисовать всего питона от хвоста к голове (сменился дух)
redraw_snake:
        lhld dq_out
        shld rd_ptr
        lda snake_len           ; чётность первого звена тела
        lxi h, parity
        add m
        inr a
        ani 1
        sta rd_par
        lhld snake_len
        dcx h
        dcx h
        shld rd_left            ; звеньев тела
        lhld tail_x
        shld rd_pos
        call rd_dir
        sta rd_in
        adi T_TAIL
        lhld rd_pos
        call q_tile
rd_body:
        lda rd_in
        lhld rd_pos
        call move
        shld rd_pos
        lhld rd_left
        mov a, h
        ora l
        jz rd_head
        dcx h
        shld rd_left
        call rd_dir
        mov e, a                ; выход
        lda rd_in
        add a
        add a
        add e
        add a
        lxi h, rd_par
        add m
        adi T_BODY
        push psw
        mov a, e
        sta rd_in
        mov a, m
        xri 1
        mov m, a
        pop psw
        lhld rd_pos
        call q_tile
        jmp rd_body
rd_head:
        lda dir
        adi T_HEAD
        lhld rd_pos
        jmp q_tile
rd_dir:                         ; A = очередное направление
        lhld rd_ptr
        push h
        inx h
        mov a, h
        ani 3
        mov h, a
        shld rd_ptr
        pop h
        lxi d, DIRQ
        dad d
        mov a, m
        ret

; ------------------------------------------------------------
; Бонусы
add_hint:
        lxi h, hints
        mov a, m
        cpi 99
        rnc
        inr m
        mvi a, 1
        sta hud_dirty
        ret

; с шансом 1/4, но не реже каждого 6-го фантома
bonus:
        call random
        ani 3
        jz bn_yes
        lxi h, dry
        inr m
        mov a, m
        cpi 6
        rc
bn_yes:
        mvi a, S_BONUS
        call sfx
        xra a
        sta dry
        mvi a, 1
        sta hud_dirty
; мешок из 10 бонусов: 3 маяка, 3 укорочения, 3 щита, 1 дух.
; Тянем без возврата - в каждых десяти будет ровно такой набор.
        lda bag_left
        ora a
        jnz bn_draw
        mvi a, BAG_N
        sta bag_left
bn_draw:
        mov b, a                ; сколько осталось
bn_rnd: call random
        ani 15
        cmp b
        jnc bn_rnd
        mov e, a
        mvi d, 0
        lxi h, bag
        dad d                   ; HL -> вынутый
        dcr b
        mov e, b
        xchg                    ; DE -> вынутый, L = последний
        mov l, e
        lxi h, bag
        mov c, b
        mvi b, 0
        dad b                   ; HL -> последний в мешке
        mov c, m
        ldax d
        mov m, a                ; вынутый - в конец
        mov b, a
        mov a, c
        stax d                  ; последний - на его место
        lxi h, bag_left
        dcr m
        mov a, b                ; 0 маяк, 1 пополам, 2 щит, 3 дух
        ora a
        jz bn_hint
        dcr a
        jz bn_half
        dcr a
        jz bn_shield
        lda ghost
        ora a
        jnz bn_half             ; дух не копится
        inr a
        sta ghost
        sta redraw
        lxi h, str_bghost
        jmp msg_show
bn_hint:
        call add_hint
        lxi h, str_bhint
        jmp msg_show
bn_shield:
        lxi h, ins
        mov a, m
        cpi 99
        jnc bn_sh1
        inr m
bn_sh1: lda dir                 ; голова сразу голубеет
        adi T_HEAD
        lhld head_x
        call q_tile
        lxi h, str_bshield
        jmp msg_show
bn_half:
        xra a
        sta grow
        lhld snake_len
        mov a, h
        ora a
        rar
        mov h, a
        mov a, l
        rar
        mov l, a                ; HL = длина/2
        mov a, h
        ora a
        jnz bn_hw
        mov a, l
        cpi 3
        jnc bn_hw
        mvi l, 3
bn_hw:  shld rd_left            ; какой станет
bn_cut: lhld snake_len
        xchg
        lhld rd_left
        mov a, l
        sub e
        mov a, h
        sbb d
        jnc bn_done
        call tail_remove
        lhld snake_len
        dcx h
        shld snake_len
        jmp bn_cut
bn_done:
        lxi h, str_bhalf
        jmp msg_show

; ------------------------------------------------------------
; Маяк: пометить красным ближайшую к голове мину
hint:
        lda hints
        ora a
        jnz hn_go
        lxi h, str_nohint
        jmp msg_show
hn_go:  mvi a, 0FFh
        sta hn_best
        lxi h, STONES
        lxi d, 0                ; D = y, E = x
hn_loop:
        mov a, m
        ani 0F0h
        cpi 0C0h                ; мина, не съедена и не помечена
        jnz hn_next
        lda head_x
        sub e
        jnc hn_dx
        cma
        inr a
hn_dx:  mov b, a
        lda head_y
        sub d
        jnc hn_dy
        cma
        inr a
hn_dy:  add b
        mov b, a
        lda hn_best
        cmp b
        jc hn_next
        jz hn_next
        mov a, b
        sta hn_best
        shld hn_ptr
        xchg
        shld hn_xy              ; L = x, H = y
        xchg
hn_next:
        inx h
        inr e
        mov a, e
        cpi 32
        jc hn_loop
        mvi e, 0
        inr d
        mov a, d
        cpi FIELD_H
        jc hn_loop
        lda hn_best
        cpi 0FFh
        jnz hn_found
        lxi h, str_noshow
        jmp msg_show
hn_found:
        mvi a, S_HINT
        call sfx
        lxi h, hints
        dcr m
        lhld hn_ptr
        mov a, m
        ori 010h
        mov m, a
        ani 00Fh
        adi T_RED
        lhld hn_xy
        call q_tile
        call draw_values
        lxi h, str_hinted
        jmp msg_show

; что осталось в клетке DE после питона -> A = тайл
under_tile:
        lxi h, STONES-GRID
        dad d
        mov a, m
        ani 020h
        rz                      ; T_EMPTY = 0
        mov a, m
        ani 040h
        mvi a, T_BOOM
        rnz
        mov a, m
        ani 00Fh
        adi T_DIM
        ret

; HL = (x в L, y в H), A = направление -> HL соседней клетки
move:
        ora a
        jz mv_up
        dcr a
        jz mv_right
        dcr a
        jz mv_down
        mov a, l                ; влево
        dcr a
        ani 31
        mov l, a
        ret
mv_right:
        mov a, l
        inr a
        ani 31
        mov l, a
        ret
mv_up:
        mov a, h
        dcr a
        jp mv_u1
        mvi a, FIELD_H-1
mv_u1:  mov h, a
        ret
mv_down:
        mov a, h
        inr a
        cpi FIELD_H
        jc mv_d1
        xra a
mv_d1:  mov h, a
        ret

; HL = (x, y) -> DE = GRID + y*32 + x, HL сохраняется
cell_addr:
        push h
        mov e, l
        mov l, h
        mvi h, 0
        dad h
        dad h
        dad h
        dad h
        dad h
        mvi d, 0
        dad d
        lxi d, GRID
        dad d
        xchg
        pop h
        ret

; ============================================================
; Яблоки
; ============================================================
apple_timer:
        lhld apple_time
        dcx h
        shld apple_time
        mov a, h
        ora l
        rnz
        lxi h, APPLE_EVERY
        shld apple_time
        lda apples_on
        cpi APPLE_MAX
        rnc
place_apple:
        mvi b, 200              ; попыток
pa_try: dcr b
        rz
        call random
        ani 31
        jz pa_try
        cpi 31
        jz pa_try
        mov l, a
        call random
        ani 31
        jz pa_try
        cpi FIELD_H-1
        jnc pa_try
        mov h, a
        call cell_addr
        push h
        push d                  ; area_free портит DE
        mov h, d
        mov l, e
        call area_free
        pop d
        pop h
        jc pa_try
        mvi a, APPLE
        stax d
        push h
        lxi h, apples_on
        inr m
        pop h
        mvi a, T_APPLE
        jmp q_tile

; случайный байт в A (сдвиговый регистр, 8 шагов). Портит C.
random:
        push h
        lhld seed
        mvi c, 8
rn1:    dad h
        jnc rn2
        mov a, l
        xri 02Dh
        mov l, a
rn2:    dcr c
        jnz rn1
        shld seed
        mov a, l
        pop h
        ret

; ============================================================
; КАМНИ
; ============================================================
zero:   mvi m, 0                ; обнулить BC байт с HL
        inx h
        dcx b
        mov a, b
        ora c
        jnz zero
        ret

init_pop:
        lxi h, POPTAB
ip1:    mov a, l
        mvi b, 0
        mvi c, 8
ip2:    rrc
        jnc ip3
        inr b
ip3:    dcr c
        jnz ip2
        mov m, b
        inr l
        jnz ip1
        ret

; --- съеден фантом (голова уже на нём) ---
eat_phantom:
        mvi a, S_PHANTOM
        call sfx
        lhld head_x
        call cell_addr          ; DE = клетка в GRID
        lxi h, STONES-GRID
        dad d
        mov a, m
        ori 020h
        mov m, a
        lxi h, GRPID-GRID
        dad d
        mov a, m
        call group_addr         ; HL -> запись группы
        inx h
        dcr m                   ; фантомов осталось
        push psw
        push h
        lxi d, 5
        call add_score
        call bonus
        pop h
        pop psw
        rnz
        dcx h

; --- группа разгадана: камни рассыпаются ---
collapse:
        mov b, m                ; камней
        mvi m, 0
        inx h
        inx h
cp1:    mov e, m
        inx h
        mov d, m
        inx h
        push h
        push b
        lxi h, STONES
        dad d
        mvi m, 0
        lxi h, GRID
        dad d
        mov a, m
        ora a
        jnz cp2                 ; под питоном не рисуем
        call off_xy
        mvi a, T_EMPTY
        call q_tile
cp2:    pop b
        pop h
        dcr b
        jnz cp1
        lxi d, 50
        call add_score
        mvi a, S_CRUMBLE
        call sfx
        lxi h, str_solved
        jmp msg_show

; DE = смещение клетки -> HL = (x, y)
off_xy: mov a, e
        ani 31
        mov l, a
        mov a, e
        ani 0E0h
        ora d                   ; y = смещение / 32
        rlc
        rlc
        rlc
        mov h, a
        ret

; A = номер группы -> HL = GROUPS + A*32
group_addr:
        mov l, a
        mvi h, 0
        dad h
        dad h
        dad h
        dad h
        dad h
        lxi d, GROUPS
        dad d
        ret

; показать мины всех групп
reveal: mvi c, 0
rv1:    mov a, c
        call group_addr
        mov b, m
        mov a, b
        ora a
        jz rv3
        inx h
        inx h
rv2:    mov e, m
        inx h
        mov d, m
        inx h
        push h
        push b
        lxi h, STONES
        dad d
        mov a, m
        ani 060h
        cpi 040h                ; мина, не съедена
        jnz rv4
        mov a, m
        ani 00Fh
        adi T_RED
        push psw
        call off_xy
        pop psw
        call q_tile
rv4:    pop b
        pop h
        dcr b
        jnz rv2
rv3:    inr c
        mov a, c
        cpi MAX_GROUPS
        jc rv1
        ret

; --- сообщения в нижней строке ---
; Строка живёт в буфере, RST 7 рисует из него по букве в свободное
; от очереди время - игра не ждёт. Новое сообщение не затирает
; прежнее раньше чем через MIN_SHOW кадров, а становится в очередь.
msg_show:                       ; HL -> столбец, Y, цвет, коды, 0FFh
        lda msg_count
        ora a
        jnz ms_queue
        call msg_young
        jc ms_queue
ms_now: call line_show
        lxi h, MSG_FRAMES
        shld msg_time
        ret
ms_queue:
        lda msg_count
        cpi 3
        rnc
        inr a
        sta msg_count
        xchg                    ; DE = строка
        lxi h, msg_q-2
        add a
        add l
        mov l, a
        mov a, h
        aci 0
        mov h, a
        mov m, e
        inx h
        mov m, d
        ret
; CY=1, если на экране сообщение моложе MIN_SHOW
msg_young:
        push h
        lhld msg_time
        mov a, h
        ora l
        jz my_no
        mov a, h
        ora a
        jnz my_yes
        mov a, l
        cpi MSG_FRAMES-MIN_SHOW+1
        jc my_no
my_yes: pop h
        stc
        ret
my_no:  pop h
        ora a
        ret

msg_clear:
        lxi h, 0
        shld msg_time
        xra a
        sta msg_count
; нижняя строка без сообщения: длина и рекорд длины
line_length:
        lxi h, str_len
        call line_show
        lxi h, str_len2
        call line_add
len_numbers:
        lhld snake_len
        call num5
        lxi d, LINEBUF+8
        call ln_num
        lhld best_len
        call num5
        lxi d, LINEBUF+29
        call ln_num
        xra a
        sta line_pos
        ret
ln_num:                         ; три младших знака в буфер DE
        lxi h, num_buf+2
        mvi c, 3
ln_n1:  mov a, m
        stax d
        push h
        lxi h, LINECOL-LINEBUF
        dad d
        mvi m, C_WHITE
        pop h
        inx h
        inx d
        dcr c
        jnz ln_n1
        ret

line_show:                      ; очистить буфер и положить строку HL
        mvi a, 32
        sta line_pos            ; пока не рисовать
        push h
        lxi h, LINEBUF
        lxi b, 64
        call zero
        pop h
line_add:
        mov e, m                ; столбец
        inx h
        inx h                   ; Y всегда 248
        mov c, m                ; цвет
        inx h
        mvi d, LINEBUF>>8
        mov a, e
        adi LINEBUF&0FFh
        mov e, a
la_ch:  mov a, m
        inx h
        cpi 0FFh
        jz la_end
        stax d
        mov a, e
        adi 32
        mov e, a
        mov a, c
        stax d
        mov a, e
        sui 31
        mov e, a
        jmp la_ch
la_end: xra a
        sta line_pos
        ret

; best_len = max(best_len, snake_len)
len_record:
        lhld snake_len
        xchg
        lhld best_len
        mov a, l
        sub e
        mov a, h
        sbb d
        rnc
        xchg
        shld best_len
        ret
msg_timer:
        lda msg_count
        ora a
        jz mt_dec
        call msg_young
        jc mt_dec
        lxi h, msg_count        ; следующее из очереди
        dcr m
        lhld msg_q
        push h
        lhld msg_q+2
        shld msg_q
        lhld msg_q+4
        shld msg_q+2
        pop h
        jmp ms_now
mt_dec: lhld msg_time
        mov a, h
        ora l
        rz
        dcx h
        shld msg_time
        mov a, h
        ora l
        rnz
        jmp line_length

; --- свободно ли место: HL = клетка GRID ---
; CY=1, если клетка занята или рядом (3x3) камень или яблоко
area_free:
        mov a, m
        ora a
        jnz af_no
        lxi d, -33
        dad d
        mov d, h
        mov e, l
        mov a, d
        adi (STONES-GRID)>>8
        mov d, a                ; DE -> та же клетка в STONES
        mvi c, 3
af_row: mvi b, 3
af_cell:
        mov a, m
        cpi APPLE
        jz af_no
        ldax d
        ora a
        jnz af_no
        inx h
        inx d
        dcr b
        jnz af_cell
        mov a, l
        adi 29
        mov l, a
        mov a, h
        aci 0
        mov h, a
        mov a, e
        adi 29
        mov e, a
        mov a, d
        aci 0
        mov d, a
        dcr c
        jnz af_row
        ora a                   ; CY=0
        ret
af_no:  stc
        ret

; ============================================================
; Новая группа камней
; ============================================================
place_group:
        call make_group
        rc
        ; свободная запись
        mvi c, 0
pg_slot:
        mov a, c
        call group_addr
        mov a, m
        ora a
        jz pg_found
        inr c
        mov a, c
        cpi MAX_GROUPS
        jc pg_slot
        jmp avalanche
pg_found:
        mvi a, S_STONES
        call sfx
        mov a, c
        sta g_id
        shld g_rec
        ; случайное начальное место окна
pg_rnd: call random
        mov l, a
        call random
        ani 3
        mov h, a                ; HL = 0..1023
        mov a, l
        sui PLACES&0FFh
        mov a, h
        sbi PLACES>>8
        jnc pg_rnd
        ; x = HL mod 26 + 1, y = HL / 26 + 1
        mvi b, 0
        lxi d, -WIN_W
pg_div: mov a, l
        dad d
        jnc pg_divd
        inr b
        jmp pg_div
pg_divd:
        inr a
        sta win_x
        mov a, b
        inr a
        sta win_y
        lxi h, PLACES
        shld pg_left
pg_try: call try_window
        jnc pg_put
        lxi h, win_x
        inr m
        mov a, m
        cpi WIN_W+1
        jc pg_next
        mvi m, 1
        lxi h, win_y
        inr m
        mov a, m
        cpi WIN_H+1
        jc pg_next
        mvi m, 1
pg_next:
        lhld pg_left
        dcx h
        shld pg_left
        mov a, h
        ora l
        jnz pg_try

; камнепад в брюхо: негде появиться
avalanche:
        mvi a, S_CRUMBLE
        call sfx
        lda g_n
        lxi h, grow
        add m
        jnc av1
        mvi a, 0FFh
av1:    mov m, a
        lhld score
        lxi d, -100
        dad d
        jc av2
        lxi h, 0
av2:    shld score
        mvi a, 1
        sta hud_dirty
        lxi h, str_fall
        jmp msg_show

; CY=0, если все камни окна (win_x, win_y) помещаются
try_window:
        lda win_y
        mov h, a
        lda win_x
        mov l, a
        call cell_addr
        xchg
        lxi d, -GRID            ; HL = смещение окна
        dad d
        shld win_off
        mvi c, 0
tw1:    call cell_off           ; DE = смещение камня C
        call off_xy
        lda head_x              ; не ближе 7 клеток от головы
        sub l
        jnc tw2
        cma
        inr a
tw2:    mov b, a
        lda head_y
        sub h
        jnc tw3
        cma
        inr a
tw3:    add b
        cpi 7
        rc
        lxi h, GRID
        dad d
        push b
        call area_free
        pop b
        rc
        inr c
        lda g_n
        cmp c
        jnz tw1
        ora a
        ret

; C = номер камня -> DE = смещение его клетки
cell_off:
        mvi b, 0
        lxi h, g_off
        dad b
        mov e, m
        mvi d, 0
        lhld win_off
        dad d
        xchg
        ret

pg_put: lhld g_rec
        lda g_n
        mov m, a
        inx h
        mov b, a                ; фантомов = n - мин
        lda g_mask
        mov e, a
        mvi d, POPTAB>>8
        ldax d
        mov c, a
        mov a, b
        sub c
        mov m, a
        inx h
        shld g_ptr
        xra a
        sta g_i
pp1:    lda g_i
        mov c, a
        call cell_off
        lhld g_ptr
        mov m, e
        inx h
        mov m, d
        inx h
        shld g_ptr
        lxi h, GRPID
        dad d
        lda g_id
        mov m, a
        lda g_i
        add a
        mov c, a
        mvi b, 0
        lxi h, nbnum+1
        dad b
        mov b, m                ; цифра камня
        lda g_i
        call bit_a
        lxi h, g_mask
        ana m
        mov a, b
        jz pp2
        ori 040h                ; это мина
pp2:    ori 080h
        lxi h, STONES
        dad d
        mov m, a
        mov a, b
        adi T_STONE
        push psw
        call off_xy
        pop psw
        call q_tile
        lxi h, g_i
        inr m
        lda g_n
        cmp m
        jnz pp1
        ret

; A = 0..7 -> A = 1 << A
bit_a:  push b
        mov b, a
        inr b
        mvi a, 080h
ba1:    rlc
        dcr b
        jnz ba1
        pop b
        ret

; ============================================================
; Генератор: фигура в окне 5x3 и расстановка мин.
; Мины - биты g_mask, соседи камня i - биты nbnum[2*i].
; CY=1, если подобрать не удалось.
; ============================================================
make_group:
        ; камней: 3 + сколько порогов пройдено
        lhld apples
        mov a, h
        ora a
        mvi a, 0FFh
        jnz mg_ap
        mov a, l
mg_ap:  mov e, a                ; E = яблоки (не больше 255)
        lxi h, thresholds
        mvi b, 3
mg_th:  mov a, e
        cmp m
        jc mg_th_end
        inr b
        inx h
        mov a, b
        cpi 8
        jc mg_th
mg_th_end:
        mov a, b
        sta g_n
        ; все камни: (1<<n)-1
        mvi a, 1
mg_fl:  add a
        dcr b
        jnz mg_fl
        dcr a
        sta g_full
        ; мин не больше половины до 32 яблок, потом n-1
        lda g_n
        inr a
        ora a
        rar
        mov b, a
        mov a, e
        cpi 32
        jc mg_mm
        lda g_n
        dcr a
        mov b, a
mg_mm:  mov a, b
        sta g_maxm
        ; до 16 яблок без сравнения камней
        mov a, e
        cpi 16
        mvi a, 1
        jc mg_bs
        xra a
mg_bs:  sta g_basic
        ; лотерея: после 30 яблок примерно каждая десятая
        mov a, e
        cpi 31
        jc mg_retry
        call random
        cpi 26
        jnc mg_retry
        ; лотерея берётся готовой из таблицы: искать её на ходу долго
        lda g_n
        cpi 6
        jc mg_retry
        sui 6
        add a
        add a
        add a
        add a
        mov b, a                ; (n-6)*16
        call random
        ani 15
        add b                   ; номер записи
        mov l, a
        mvi h, 0
        dad h                   ; *2
        mov d, h
        mov e, l
        dad h
        dad h                   ; *8
        dad d                   ; *10
        lxi d, lotteries
        dad d                   ; байт маски, байт запас, 8 клеток y*8+x
        mov a, m
        sta g_mask
        inx h
        inx h
        mvi c, 0
lt1:    mov a, m
        inx h
        push h
        mov e, a
        mvi b, 0
        lxi h, g_cx
        dad b
        ani 7
        mov m, a
        mov a, e
        rrc
        rrc
        rrc
        ani 7
        lxi h, g_cy
        dad b
        mov m, a
        pop h
        inr c
        lda g_n
        cmp c
        jnz lt1
        call ms_masks
        call fill_nums
        ora a
        ret
mg_retry:
        lxi h, 600
        shld g_tries
mg_loop:
        lhld g_tries
        dcx h
        shld g_tries
        mov a, h
        ora l
        jz mg_giveup
        call make_shape
        call random
        lxi h, g_full
        ana m
        jz mg_loop              ; ни одной мины
        cmp m
        jz mg_loop              ; одни мины
        sta g_mask
        mov e, a
        mvi d, POPTAB>>8
        ldax d
        mov b, a
        lda g_maxm
        cmp b
        jc mg_loop
        call fair
        jc mg_loop
        call fill_nums
        call solutions          ; A = число решений (не больше 3)
        cpi 1
        jnz mg_loop
        call easy
        jc mg_loop
        ret
mg_giveup:
        stc
        ret
thresholds: db 8, 16, 24, 40, 64

; случайная связная фигура из g_n клеток в окне 5x3
make_shape:
        lxi h, occ
        lxi b, 15
        call zero
        mvi a, 2                ; начинаем из центра
        sta g_cx
        mvi a, 1
        sta g_cy
        sta occ+7
        sta g_cnt
ms1:    lxi h, g_cnt
        lda g_n
        cmp m
        jz ms_masks
ms_pick:
        call random
        ani 7
        cmp m                   ; номер клетки < сколько уже есть
        jnc ms_pick
        mov c, a
        mvi b, 0
        lxi h, g_cx
        dad b
        mov d, m                ; D = x
        lxi h, g_cy
        dad b
        mov e, m                ; E = y
        call random
        ani 3
        jz ms_up
        dcr a
        jz ms_right
        dcr a
        jz ms_down
        dcr d
        jm ms1
        jmp ms_add
ms_up:  dcr e
        jm ms1
        jmp ms_add
ms_down:
        inr e
        mov a, e
        cpi 3
        jnc ms1
        jmp ms_add
ms_right:
        inr d
        mov a, d
        cpi 5
        jnc ms1
ms_add: mov a, e                ; occ[y*5+x]
        add a
        add a
        add e
        add d
        mov c, a
        mvi b, 0
        lxi h, occ
        dad b
        mov a, m
        ora a
        jnz ms1
        mvi m, 1
        lda g_cnt
        mov c, a
        lxi h, g_cx
        dad b
        mov m, d
        lxi h, g_cy
        dad b
        mov m, e
        lxi h, g_cnt
        inr m
        jmp ms1
ms_masks:                       ; соседи и смещения клеток
        mvi c, 0                ; i
ms_i:   mvi b, 0
        lxi h, g_cx
        dad b
        mov a, m
        sta cur_cx
        lxi h, g_cy
        dad b
        mov a, m
        sta cur_cy
        mov b, a                ; смещение = y*32 + x
        add a
        add a
        add a
        add a
        add a
        mov b, a
        lda cur_cx
        add b
        push psw
        mvi b, 0
        lxi h, g_off
        dad b
        pop psw
        mov m, a
        lxi h, 0
        shld g_acc              ; L = соседи, H = соседи по сторонам
        mvi e, 0                ; j
        mvi d, 1                ; бит j
ms_j:   mov a, e
        cmp c
        jz ms_jn
        mvi b, 0
        lxi h, g_cx
        push d
        mov d, b
        dad d
        pop d
        lda cur_cx
        sub m
        jnc ms_dx
        cma
        inr a
ms_dx:  cpi 2
        jnc ms_jn
        mov b, a                ; |dx|
        lxi h, g_cy
        push d
        mvi d, 0
        dad d
        pop d
        lda cur_cy
        sub m
        jnc ms_dy
        cma
        inr a
ms_dy:  cpi 2
        jnc ms_jn
        add b
        mov b, a                ; |dx|+|dy|
        lxi h, g_acc
        mov a, m
        ora d
        mov m, a
        mov a, b
        cpi 1
        jnz ms_jn
        inx h
        mov a, m
        ora d
        mov m, a
ms_jn:  mov a, d
        add a
        mov d, a
        inr e
        lda g_n
        cmp e
        jnz ms_j
        mvi b, 0
        lxi h, nbnum
        dad b
        dad b
        lda g_acc
        mov m, a
        lxi h, g_orth
        dad b
        lda g_acc+1
        mov m, a
        inr c
        lda g_n
        cmp c
        jnz ms_i
        ret

; у каждого фантома минимум два прохода: мин по сторонам не больше 2
fair:   mvi c, 0
        mvi d, POPTAB>>8
fr1:    mov a, c
        call bit_a
        lxi h, g_mask
        ana m
        jnz fr2                 ; это мина
        mvi b, 0
        lxi h, g_orth
        dad b
        mov a, m
        lxi h, g_mask
        ana m
        mov e, a
        ldax d
        cpi 3
        cmc
        rc                      ; CY=1 - плохо
fr2:    inr c
        lda g_n
        cmp c
        jnz fr1
        ora a
        ret

; цифры камней по настоящим минам
fill_nums:
        lxi h, nbnum
        lda g_n
        mov b, a
        lda g_mask
        mov c, a
        mvi d, POPTAB>>8
fn1:    mov a, c
        ana m
        inx h
        mov e, a
        ldax d
        mov m, a
        inx h
        dcr b
        jnz fn1
        ret

; сколько расстановок мин дают те же цифры (перебор, не больше 3)
solutions:
        xra a
        sta g_count
        mov c, a                ; C = проверяемая расстановка
        mvi d, POPTAB>>8
sl_mask:
        lxi h, nbnum
        lda g_n
        mov b, a
sl_cell:
        mov a, c
        ana m
        inx h
        mov e, a
        ldax d
        cmp m
        jnz sl_no
        inx h
        dcr b
        jnz sl_cell
        lxi h, g_count
        inr m
        mov a, m
        cpi 3
        rnc
sl_no:  lda g_full
        cmp c
        jz sl_end
        inr c
        jmp sl_mask
sl_end: lda g_count
        ret

; решается ли простыми шагами. CY=0 - да
easy:   xra a
        sta g_km                ; известные мины
        sta g_ks                ; известные пустые
ez_pass:
        xra a
        sta g_changed
        mvi c, 0
ez_one: call unk                ; A = неизвестные соседи, B = мин среди них
        jz ez_onext
        mov e, a
        mov a, b
        ora a
        jz ez_safe
        mvi d, POPTAB>>8
        ldax d
        cmp b
        jnz ez_onext
        call add_mines
        jmp ez_onext
ez_safe:
        call add_safe
ez_onext:
        inr c
        lda g_n
        cmp c
        jnz ez_one
        lda g_basic
        ora a
        jnz ez_check
        xra a                   ; сравнение пар: соседи a внутри соседей b
        sta g_a
ez_a:   xra a
        sta g_b
ez_b:   lda g_a
        mov c, a
        call unk
        jz ez_an
        sta g_ua
        mov a, b
        sta g_ra
        lda g_b
        mov c, a
        call unk
        mov e, a                ; ub
        cma
        lxi h, g_ua
        ana m
        jnz ez_bn               ; не подмножество
        mov a, m
        cma
        ana e
        jz ez_bn
        mov e, a                ; rest
        lda g_ra
        mov d, a
        mov a, b
        sub d                   ; rb - ra
        jz ez_psafe
        mov b, a
        mvi d, POPTAB>>8
        ldax d
        cmp b
        jnz ez_bn
        call add_mines
        jmp ez_bn
ez_psafe:
        call add_safe
ez_bn:  lxi h, g_b
        inr m
        lda g_n
        cmp m
        jnz ez_b
ez_an:  lxi h, g_a
        inr m
        lda g_n
        cmp m
        jnz ez_a
ez_check:
        lda g_changed
        ora a
        jnz ez_pass
        lda g_km
        lxi h, g_ks
        ora m
        lxi h, g_full
        cmp m
        rz                      ; CY=0
        stc
        ret
add_mines:
        lxi h, g_km
        jmp add_bits
add_safe:
        lxi h, g_ks
add_bits:
        mov a, m
        ora e
        mov m, a
        mvi a, 1
        sta g_changed
        ret

; камень C: A = неизвестные соседи (флаг Z), B = мин среди них
unk:    mov l, c
        mvi h, 0
        dad h
        lxi d, nbnum
        dad d
        mov b, m                ; соседи
        inx h
        lda g_km
        ana b
        mov e, a
        mvi d, POPTAB>>8
        ldax d
        mov e, a
        mov a, m
        sub e
        mov e, a                ; сколько мин осталось
        lda g_km
        lxi h, g_ks
        ora m
        cma
        ana b
        mov b, e
        ret

; ============================================================
; Очередь вывода
; ============================================================
; A = тайл, HL = (x, y) клетки поля. Сохраняет HL.
q_tile:
        cpi T_HEAD              ; щит красит голову, дух - тело
        jc qt_put
        cpi T_TAIL
        jc qt_head
        cpi T_STONE
        jnc qt_put
        mov d, a
        lda ghost
        jmp qt_var
qt_head:
        mov d, a
        lda ins
qt_var: ora a
        mov a, d
        jz qt_put
        adi VARIANT
qt_put:
        mov d, a
        mvi a, 0FFh
        mov b, l
        mov c, h
; A = цвет или 0FFh (тайл), B = столбец, C = строка, D = код
q_put:
        push h
        mov e, a
qp_wait:
        lda q_tail
        adi 4
        mov l, a
        lda q_head
        cmp l
        jnz qp_free
        ei
        hlt                     ; очередь полна - ждём кадр
        jmp qp_wait
qp_free:
        lda q_tail
        mov l, a
        mvi h, QUEUE>>8
        mov m, e
        inr l
        mov m, b
        inr l
        mov m, c
        inr l
        mov m, d
        inr l
        mov a, l
        sta q_tail
        pop h
        ret

; строка из таблицы: столбец, строка Y, цвет, коды, 0FFh
q_string:
        mov b, m
        inx h
        mov c, m
        inx h
        mov e, m
        inx h
qs1:    mov a, m
        inx h
        cpi 0FFh
        rz
        mov d, a
        mov a, e
        push d
        call q_put
        pop d
        inr b
        jmp qs1

; подождать, пока всё выведено (перед прямым рисованием)
q_flush:
        ei
        hlt
        lda q_head
        lxi h, q_tail
        cmp m
        jnz q_flush
        lda line_pos
        cpi 32
        jc q_flush
        ret

; ============================================================
; RST 7: вывод графики из очереди, потом клавиатура
; ============================================================
irq:
        push psw
        push b
        push d
        push h
        ; порт 03 - и строки клавиатуры, и прокрутка: трогать его
        ; можно только сразу после прерывания, пока экран не рисуется
        call shake_tick
        call scan_keys
        mvi a, PER_FRAME
        sta irq_count
irq_next:
        lda q_head
        mov l, a
        lda q_tail
        cmp l
        jz irq_line
        mvi h, QUEUE>>8
        mov a, m                ; тип/цвет
        inr l
        mov b, m                ; столбец
        inr l
        mov c, m                ; строка
        inr l
        mov d, m                ; код
        inr l
        push h
        cpi 0FFh
        jz irq_tile
        sta cur_color
        mov a, b
        sta cur_col
        mov a, c
        sta cur_y
        mov a, d
        call put_char
        jmp irq_drawn
irq_tile:
        call draw_tile
irq_drawn:
        pop h
        mov a, l
        sta q_head
        lxi h, irq_count
        dcr m
        jnz irq_next
        jmp irq_keys
irq_line:
        lda line_pos
        cpi 32
        jnc irq_keys
        sta cur_col
        mov e, a
        inr a
        sta line_pos
        mvi d, LINEBUF>>8
        mov a, e
        adi LINECOL&0FFh
        mov l, a
        mov h, d
        mov a, m
        sta cur_color
        mov a, e
        adi LINEBUF&0FFh
        mov e, a
        mvi a, 248
        sta cur_y
        ldax d
        call put_char
        lxi h, irq_count
        dcr m
        jnz irq_line
irq_keys:
        call sound_tick
        lhld frame_no
        inx h
        shld frame_no
        lxi h, seed             ; "шевелить" случайные числа
        inr m
        mov a, m
        ora a
        jnz irq_end
        inr m
irq_end:
        pop h
        pop d
        pop b
        pop psw
        ei
        ret

; B = x клетки, C = y клетки, D = номер тайла (32 байта: 4 плоскости по 8)
draw_tile:
        mov l, d
        mvi h, 0
        dad h
        dad h
        dad h
        dad h
        dad h
        lxi d, tiles
        dad d
        mov a, c                ; Y экрана = 239 - y*8
        add a
        add a
        add a
        cma
        adi 240
        mov c, a
        mov a, b
        adi 0E0h
        mov d, a
dt_plane:
        mov e, c
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h\ dcr e
        mov a, m\ stax d\ inx h
        mov a, d
        sui 020h
        mov d, a
        cpi 080h
        jnc dt_plane
        ret

; Матрица: строку выбирает порт 03 (ноль), читаем порт 02
scan_keys:
        mvi a, 08Ah
        out 00h
        mvi a, 0FEh             ; строка 0: ВК и стрелки
        out 03h
        in 02h
        cma
        mov b, a
        mvi a, 0FDh             ; строка 1: АР2
        out 03h
        in 02h
        cma
        mov c, a
        mvi a, 0FBh             ; строка 2: цифры
        out 03h
        in 02h
        cma
        mov d, a
        mvi a, 07Fh             ; строка 7: пробел
        out 03h
        in 02h
        cma
        mov e, a
        mvi a, 0DFh             ; строка 5: H..O
        out 03h
        in 02h
        cma
        ani 060h                ; M и N
        mov l, a
        lda held_mn
        cma
        ana l                   ; только что нажатые
        mov h, a
        mov a, l
        sta held_mn
        mov a, h
        ani 020h
        jz sk_nom
        lda mus_on
        xri 1
        sta mus_on
        cz music_silence
sk_nom: mov a, h
        ani 040h
        jz sk_non
        lda snd_on
        xri 1
        sta snd_on
        jnz sk_non
        sta sfx_left
        sta sfx_pend
        call mute2
sk_non: mvi a, 088h
        out 00h
        xra a
        out 02h                 ; бордюр
        lda scroll
        out 03h                 ; прокрутка

        mvi h, 0                ; собрать биты K_*
        mov a, b
        ani 020h                ; вверх
        jz sk1
        mvi h, K_UP
sk1:    mov a, b
        ani 040h
        jz sk2
        mov a, h
        ori K_RIGHT
        mov h, a
sk2:    mov a, b
        ani 080h
        jz sk3
        mov a, h
        ori K_DOWN
        mov h, a
sk3:    mov a, b
        ani 010h
        jz sk4
        mov a, h
        ori K_LEFT
        mov h, a
sk4:    mov a, b
        ani 004h
        jz sk5
        mov a, h
        ori K_VK
        mov h, a
sk5:    mov a, c
        ani 004h
        jz sk6
        mov a, h
        ori K_AR2
        mov h, a
sk6:    mov a, e
        ani 080h
        jz sk7
        mov a, h
        ori K_SPACE
        mov h, a
sk7:    in 01h                  ; УС - бит 6 порта C, 0 = нажата
        ani 040h
        jnz sk8
        mov a, h
        ori K_US
        mov h, a
sk8:    lda held                ; новые нажатия = сейчас и не было
        cma
        ana h
        cnz stir                ; момент нажатия подмешиваем в случайные
        mov b, a
        lda pressed
        ora b
        sta pressed
        mov a, h
        sta held
        lda held_dig
        cma
        ana d
        mov b, a
        lda pressed_dig
        ora b
        sta pressed_dig
        mov a, d
        sta held_dig
        ret

; --- тряска экрана: прокрутка по таблице, по байту на кадр ---
shake_tick:
        lhld shake_ptr
        mov a, h
        ora l
        rz
        mov a, m
        cpi 080h
        jz sh_end
        inx h
        shld shake_ptr
        adi 0FFh                ; 0FFh - обычное положение
        sta scroll
        ret
sh_end: lxi h, 0
        shld shake_ptr
        mvi a, 0FFh
        sta scroll
        ret
sh_die:     db 6, 6, -6, -6, 5, 5, -5, -5, 4, -4, 3, -3, 2, -2, 1, -1, 0, 080h
sh_save:    db 4, 4, -4, -4, 3, -3, 2, -2, 0, 080h
sh_ghost:   db 2, 2, 3, 3, 2, 2, 0, -2, -2, -3, -3, -2, -2, 0, 080h

; --- язык: полсекунды высунут - полсекунды нет ---
; Z=1, если фаза не сменилась; иначе A = 0 или 16
tongue_phase:
        lda frame_no
        ani 010h
        lxi h, tng_last
        cmp m
        rz
        mov m, a                ; флаги от cmp: Z=0, фаза сменилась
        ret
tongue_menu:
        call tongue_phase
        rz
        lxi h, TONGUE_ADR
        mvi b, 4                ; 4 строки картинки
        ora a
        jz tm_off
tm_on:  mov a, m
        ori 003h
        mov m, a
        dcr l
        dcr b
        jnz tm_on
        ret
tm_off: mov a, m
        ani 0FCh
        mov m, a
        dcr l
        dcr b
        jnz tm_off
        ret
tongue_game:
        call tongue_phase
        rz
        ora a
        lda dir
        jz tg_hid
        adi T_HEAD              ; щит учтёт q_tile
        jmp tg_put
tg_hid: adi T_HEADN
        mov e, a
        lda ins
        ora a
        mov a, e
        jz tg_put
        adi 4
tg_put: lhld head_x
        jmp q_tile

; подмешать номер кадра в генератор. Сохраняет A, DE, HL.
stir:   push psw
        push d
        push h
        lhld frame_no
        xchg
        lhld seed
        dad h
        dad d
        mov a, h
        ora l
        jnz st_ok
        inx h                   ; ноль генератору нельзя
st_ok:  shld seed
        pop h
        pop d
        pop psw
        ret

; A = нажатые с прошлого раза клавиши K_*
take_keys:
        di
        lxi h, pressed
        mov a, m
        mvi m, 0
        ei
        ret

; A = 1..5, если нажата цифра, иначе 0
take_digit:
        di
        lxi h, pressed_dig
        mov a, m
        mvi m, 0
        ei
        rrc                     ; бит 0 - клавиша "0"
        mvi b, 1
td1:    rrc
        jc td_yes
        inr b
        mov c, a
        mov a, b
        cpi 6
        mov a, c
        jc td1
        xra a
        ret
td_yes: mov a, b
        ret

; ============================================================
; Экраны (рисуются напрямую, очередь пуста)
; ============================================================
show_menu:
        lxi h, 0
        shld shake_ptr
        mvi a, 0FFh
        sta scroll
        mvi a, 0FFh
        sta tng_last
        call music_reset
        xra a
        sta y_off
        sta msg_count
        lxi h, 0
        shld msg_time
        call q_flush
        mvi a, ST_MENU
        sta state
        call clrscr
        call draw_image
        lxi h, menu_text
        call put_list
        call draw_copy
        jmp draw_speed

; мелкий серый копирайт (цвет 12 - плоскости A000 и 8000)
draw_copy:
        lxi h, copy_bits
        lxi d, 0A000h+COPY_ADR
        mvi c, 7
dc_row: mvi b, COPY_W
        push d
dc_byte:
        mov a, m
        inx h
        stax d
        push d
        mov a, d
        sui 020h                ; та же клетка в плоскости 8000
        mov d, a
        dcx h
        mov a, m
        inx h
        stax d
        pop d
        inr d
        dcr b
        jnz dc_byte
        pop d
        dcr e                   ; строкой ниже
        dcr c
        jnz dc_row
        ret

new_game:
        lxi h, 0
        shld shake_ptr
        mvi a, 0FFh
        sta scroll
        call music_reset
        xra a
        sta y_off
        call q_flush
        call clrscr
        lxi h, GRID             ; очистить поле, камни и группы
        lxi b, 0400h
        call zero
        lxi h, STONES
        lxi b, 0400h
        call zero
        lxi h, GROUPS
        lxi b, 0800h
        call zero
        lxi h, 0
        shld msg_time
        xra a
        sta hud_dirty
        lxi h, 0
        shld score
        shld apples
        xra a
        sta turns
        sta grow
        sta apples_on
        sta parity
        sta ins
        sta ghost
        sta dry
        sta redraw
        sta pauses
        inr a
        sta hints
        mvi a, 1
        sta dir                 ; вправо
        lxi h, APPLE_EVERY
        shld apple_time
        call step_time
        sta step_left
        lxi h, hud_text
        call put_list
        lxi h, 3
        shld snake_len
        call len_record
        mvi a, 15               ; черта под табло
        mvi c, C_LINE
        mvi b, 32
        mvi d, 0
        call hline
        call msg_clear          ; строка "длина"
        ; питон из трёх клеток: (14..16, 15)
        lxi h, 0F0Eh
        shld tail_x
        lxi h, 0F10h
        shld head_x
        lxi h, GRID+15*32+14
        mvi a, SNAKE+1
        mov m, a
        inx h
        mov m, a
        inx h
        mov m, a
        lxi h, 2                ; два шага вправо уже "сделаны"
        shld dq_in
        lxi h, 0
        shld dq_out
        lxi h, 0101h
        shld DIRQ
        lxi h, 0F0Eh
        mvi a, T_TAIL+1
        call q_tile
        lxi h, 0F0Fh
        mvi a, T_BODY+(1*4+1)*2
        call q_tile
        lxi h, 0F10h
        mvi a, T_HEAD+1
        call q_tile
        call place_apple
        call draw_values
        di
        xra a
        sta pressed
        sta pressed_dig
        call elapsed            ; время на подготовку поля не считается
        ei
        mvi a, ST_PLAY
        sta state
        ret

die_self:
        lxi h, str_self
        xra a
        sta fatal
        sta y_off
        jmp game_over
die_mine:                       ; рамка - в другой половине от мины
        mvi a, 1
        sta fatal
        lda new_x+1
        cpi 15
        mvi a, 0
        jc dm_low
        mvi a, 144
dm_low: sta y_off
        lxi h, str_mine
game_over:
        push h
        mvi a, ST_OVER
        sta state
        mvi a, S_DIE
        call sfx
        push h
        lxi h, sh_die
        shld shake_ptr
        pop h
        call msg_clear
        call reveal             ; показать все мины красным
        lda fatal
        ora a
        cnz show_fatal
        call q_flush
        call draw_box
        pop h
        call put_list
        lxi h, over_text
        call put_list
        ; точки над Ё в слове "ЕЩЁ"
        mvi a, C_LGREEN
        sta cur_color
        mvi a, YO_Y-2
        call shift_y
        mvi a, YO_COL
        sta cur_col
        mvi a, 028h
        call put_row
        lda pauses
        mov l, a
        mvi h, 0
        call num5
        mvi a, 196
        call shift_y
        mvi a, 24
        sta cur_col
        mvi a, C_WHITE
        sta cur_color
        lxi h, num_buf+3
        call nb1
        lhld score
        mvi a, 196              ; строка Y
        call shift_y
        mvi a, 12
        sta cur_col
        mvi a, C_WHITE
        sta cur_color
        call num5
        lxi h, num_buf
nb1:    mov a, m
        cpi 0FFh
        jz nb_end
        push h
        call put_char
        lxi h, cur_col
        inr m
        pop h
        inx h
        jmp nb1
nb_end: ret

; cur_y = A - y_off
shift_y:
        push h
        lxi h, y_off
        sub m
        sta cur_y
        pop h
        ret

; группу с роковой миной нарисовать поверх питона, саму мину - жёлтой
show_fatal:
        lhld new_x
        call cell_addr
        lxi h, -GRID
        dad d
        shld fatal_off
        lxi d, GRPID
        dad d
        mov a, m
        call group_addr
        mov b, m
        inx h
        inx h
sf1:    mov e, m
        inx h
        mov d, m
        inx h
        push h
        push b
        lxi h, STONES
        dad d
        mov c, m
        lhld fatal_off
        mov a, l
        cmp e
        jnz sf_norm
        mov a, h
        cmp d
        jnz sf_norm
        mvi b, T_FATAL
        jmp sf_put
sf_norm:
        mov a, c
        ani 060h
        mvi b, T_STONE
        jz sf_put
        mvi b, T_DIM
        cpi 020h
        jz sf_put
        mvi b, T_RED
        cpi 040h
        jz sf_put
        mvi b, T_BOOM
        mvi c, 0
sf_put: mov a, c
        ani 00Fh
        add b
        push psw
        call off_xy
        pop psw
        call q_tile
        pop b
        pop h
        dcr b
        jnz sf1
        ret

; рамка конца игры: x 8..247, y 172..243
BOX_Y       EQU 172
BOX_H       EQU 72
draw_box:
        lda y_off
        mov e, a
        mvi a, BOX_Y
        sub e
        sta box_row
        sta box_top
        adi BOX_H-1
        sta box_bot
db_row: lda box_row
        mvi b, 30
        mvi d, 1
        mvi c, 0                ; очистить строку
        call hline
        lda box_row
        lxi h, box_top
        cmp m
        jz db_edge
        inx h
        cmp m
        jz db_edge
        ; боковые стороны: по одному пикселю
        mvi a, C_YELLOW
        sta cur_color
        lda box_row
        sta cur_y
        mvi a, 1
        sta cur_col
        mvi a, 080h
        call put_row
        mvi a, 30
        sta cur_col
        mvi a, 001h
        call put_row
        jmp db_next
db_edge:
        lda box_row
        mvi b, 30
        mvi d, 1
        mvi c, C_YELLOW
        call hline
db_next:
        lxi h, box_row
        inr m
        mov a, m
        lxi h, box_bot
        cmp m
        jc db_row
        jz db_row
        ret

; горизонталь: A = строка, D = первый столбец, B = сколько, C = цвет
hline:
        sta cur_y
        mov a, c
        sta cur_color
        mov a, d
        sta cur_col
hl1:    push b
        mvi a, 0FFh
        call put_row
        lxi h, cur_col
        inr m
        pop b
        dcr b
        jnz hl1
        ret

; 8 пикселей A цветом cur_color в (cur_col, cur_y)
put_row:
        mov b, a
        lda cur_y
        cma
        mov e, a
        lda cur_color
        mov c, a
        lda cur_col
        adi 0E0h
        mov d, a
pr1:    mov a, c
        rrc
        mov c, a
        sbb a
        ana b
        stax d
        mov a, d
        sui 020h
        mov d, a
        cpi 080h
        jnc pr1
        ret

; ------------------------------------------------------------
; Числа табло (через очередь)
draw_values:
        lhld score
        call num5
        lxi b, 0600h            ; столбец 6, строка 0
        mvi e, C_WHITE
        call q_number
        lhld record
        call num5
        lxi b, 1300h            ; столбец 19
        mvi e, C_WHITE
        call q_number
        lhld apples
        call num5
        lxi h, num_buf+2        ; три младших знака
        lxi b, 1D00h            ; столбец 29
        mvi e, C_WHITE
        call qn_from
        lda hints
        lxi b, 0908h            ; столбец 9, строка Y=8
        call q_byte
        lda ins
        lxi b, 1608h
        call q_byte
        lda ghost
        lxi b, 1E08h
q_byte: mov l, a
        mvi h, 0
        push b
        call num5
        pop b
        lxi h, num_buf+3
        mvi e, C_WHITE
        jmp qn_from
q_number:
        lxi h, num_buf
qn_from:
        mov a, m
        inx h
        cpi 0FFh
        rz
        mov d, a
        mov a, e
        push d
        call q_put
        pop d
        inr b
        jmp qn_from

; HL -> num_buf: 5 кодов букв с пробелами вместо ведущих нулей
num5:
        lxi d, num_buf
        lxi b, -10000
        call digit
        lxi b, -1000
        call digit
        lxi b, -100
        call digit
        lxi b, -10
        call digit
        mov a, l
        adi GLYPH_0
        stax d
        inx d
        mvi a, 0FFh
        stax d
        ; ведущие нули -> пробелы
        lxi h, num_buf
        mvi b, 4
n5z:    mov a, m
        cpi GLYPH_0
        rnz
        mvi m, 0                ; код пробела
        inx h
        dcr b
        jnz n5z
        ret
digit:
        mvi a, GLYPH_0-1
dg1:    inr a
        dad b
        jc dg1
        push psw                ; отыграть лишнее вычитание
        mov a, l
        sub c
        mov l, a
        mov a, h
        sbb b
        mov h, a
        pop psw
        stax d
        inx d
        ret

; ------------------------------------------------------------
; Очистить экран 8000h-FFFFh (через стек)
clrscr:
        di
        lxi h, 0
        dad sp
        shld saved_sp
        lxi sp, 0
        lxi b, 0
        lxi d, 0800h            ; 2048 * 16 байт
cls1:   push b\ push b\ push b\ push b
        push b\ push b\ push b\ push b
        dcx d
        mov a, d
        ora e
        jnz cls1
        lhld saved_sp
        sphl
        ei
        ret

; Палитра: порт 02 - номер цвета, порт 0Ch - значение BBGGGRRR
set_palette:
        ei
        hlt
        mvi a, 088h
        out 00h
        mvi a, 0FFh
        out 03h                 ; прокрутка
        lxi h, palette+15
        mvi c, 15
pal1:   mov a, c
        out 02h
        mov a, m
        out 0Ch
        push psw                ; задержки: номер цвета
        pop psw                 ; доходит до видеосхемы не сразу
        push psw
        pop psw
        out 0Ch
        push psw
        pop psw
        out 0Ch
        dcx h
        dcr c
        out 0Ch
        jp pal1
        xra a
        out 02h
        ret

; ------------------------------------------------------------
; Распаковать картинку: 4 плоскости по 32 столбца x IMG_ROWS строк.
; Поток: n (1..127), байт      - повторить байт n раз
;        128+n, n байт         - взять n байт как есть
;        0                     - конец плоскости
draw_image:
        lxi h, image
        mvi d, 080h             ; первая плоскость
img_plane:
        mov a, d
        sta img_base
        mvi e, 0FFh
        mvi b, IMG_ROWS         ; осталось строк в столбце
img_cmd:
        mov a, m
        inx h
        ora a
        jz img_next
        jm img_lit
        mov c, a                ; повтор
img_run:
        mov a, m
        call img_put
        dcr c
        jnz img_run
        inx h
        jmp img_cmd
img_lit:
        ani 07Fh
        mov c, a
img_copy:
        mov a, m
        inx h
        call img_put
        dcr c
        jnz img_copy
        jmp img_cmd
img_next:
        lda img_base
        adi 020h                ; A000h, C000h, E000h, затем 0
        mov d, a
        jnz img_plane
        ret
img_put:                        ; A -> (DE), вниз по столбцу
        stax d
        dcr e
        dcr b
        rnz
        mvi b, IMG_ROWS
        mvi e, 0FFh
        inr d
        ret

; ------------------------------------------------------------
; Список строк: столбец, строка, цвет, коды букв, 0FFh.
; Конец списка - столбец 0FFh.
put_list:
        mov a, m
        cpi 0FFh
        rz
        sta cur_col
        inx h
        mov a, m
        call shift_y
        inx h
        mov a, m
        sta cur_color
        inx h
pl_char:
        mov a, m
        inx h
        cpi 0FFh
        jz put_list
        push h
        call put_char
        lxi h, cur_col
        inr m
        pop h
        jmp pl_char

; Вывести букву A в (cur_col, cur_y) цветом cur_color.
; Фон буквы чёрный, 7 строк.
put_char:
        mov l, a                ; HL = font + A*7
        mvi h, 0
        mov e, l
        mov d, h
        dad h
        dad h
        dad h                   ; A*8
        mov a, l
        sub e
        mov l, a
        mov a, h
        sbb d
        mov h, a                ; A*7
        lxi d, font
        dad d
        shld glyph_ptr
        lda cur_color
        sta col_bits
        lda cur_y
        cma                     ; 255 - строка
        sta scr_lo
        mvi a, 0E0h             ; плоскость бита 0
pc_plane:
        mov d, a
        lda cur_col
        add d
        mov d, a
        lda scr_lo
        mov e, a
        lda col_bits
        rrc
        sta col_bits
        sbb a                   ; маска: 0FFh, если бит цвета есть
        mov c, a
        lhld glyph_ptr
        mvi b, 7
pc_row:
        mov a, m
        ana c
        stax d
        inx h
        dcr e
        dcr b
        jnz pc_row
        lda cur_col
        mov e, a
        mov a, d
        sub e                   ; снова старший байт плоскости
        sui 020h
        cpi 080h
        jnc pc_plane            ; E0, C0, A0, 80
        ret

; ------------------------------------------------------------
; Цифры 1..5: выбранная жёлтая, остальные белые
draw_speed:
        mvi a, DIGIT_Y
        sta cur_y
        mvi a, DIGIT_COL
        sta cur_col
        mvi b, 1
ds1:    lda speed
        cmp b
        mvi a, C_YELLOW
        jz ds2
        mvi a, C_WHITE
ds2:    sta cur_color
        push b
        mov a, b
        adi GLYPH_0
        call put_char
        lxi h, cur_col
        inr m
        inr m
        inr m
        pop b
        inr b
        mov a, b
        cpi 6
        jc ds1
        ret

; ------------------------------------------------------------
state:      db 0
stone_here: db 0
hud_dirty:  db 0
g_id:       db 0
win_x:      db 0
win_y:      db 0
g_i:        db 0
g_n:        db 0
g_full:     db 0
g_maxm:     db 0
g_basic:    db 0
g_mask:     db 0
g_cnt:      db 0
cur_cx:     db 0
cur_cy:     db 0
g_count:    db 0
g_km:       db 0
g_ks:       db 0
g_changed:  db 0
g_a:        db 0
g_b:        db 0
g_ua:       db 0
g_ra:       db 0
msg_time:   dw 0
g_rec:      dw 0
pg_left:    dw 0
win_off:    dw 0
g_ptr:      dw 0
g_tries:    dw 0
g_acc:      dw 0
g_cx:       ds 8
g_cy:       ds 8
g_off:      ds 8
g_orth:     ds 8
nbnum:      ds 16
occ:        ds 15
speed:      db 3
dir:        db 1
old_dir:    db 1
turns:      db 0
turn1:      db 0
turn2:      db 0
step_left:  db 1
grow:       db 0
parity:     db 0
hit:        db 0
apples_on:  db 0
apple_time: dw 0
head_x:     db 0
head_y:     db 0
tail_x:     db 0
tail_y:     db 0
new_x:      dw 0
score:      dw 0
apples:     dw 0
record:     dw 0
snake_len:  dw 0
best_len:   dw 0
hints:      db 0
ins:        db 0
ghost:      db 0
dry:        db 0
pauses:     db 0
redraw:     db 0
fatal:      db 0
fatal_off:  dw 0
y_off:      db 0
box_top:    db 0
box_bot:    db 0        ; идёт сразу за box_top
line_pos:   db 32
msg_count:  db 0
msg_q:      ds 6
grew:       db 0
dq_in:      dw 0
dq_out:     dw 0
rd_ptr:     dw 0
rd_pos:     dw 0
rd_left:    dw 0
rd_in:      db 0
rd_par:     db 0
hn_best:    db 0
hn_ptr:     dw 0
hn_xy:      dw 0
seed:       dw 0ACE1h
frame_no:   dw 0
tng_last:   db 0FFh
last_frame: db 0
shake_ptr:  dw 0
scroll:     db 0FFh
bag_left:   db 0
bag:        db 0,0,0,1,1,1,2,2,2,3
q_head:     db 0
q_tail:     db 0
irq_count:  db 0
held:       db 0
pressed:    db 0
held_dig:   db 0
pressed_dig: db 0
box_row:    db 0
saved_sp:   dw 0
num_buf:    ds 6
cur_col:    db 0
cur_y:      db 0
cur_color:  db 0
col_bits:   db 0
scr_lo:     db 0
img_base:   db 0
glyph_ptr:  dw 0

; ============================================================
; ЗВУК: ВИ53, вызывается из RST 7 раз в кадр
; ============================================================
; Канал 0 (порт 0Bh) - мелодия, канал 1 (0Ah) - перебор или бас,
; канал 2 (09h) - бас в меню и эффекты в игре.
VI_CTRL     EQU 008h
VI_CH0      EQU 00Bh
VI_CH1      EQU 00Ah
VI_CH2      EQU 009h
E_MENU      EQU 15              ; кадров на восьмую в меню (100 уд/мин)

; эффекты; чем больше номер, тем важнее
S_STONES    EQU 1
S_PHANTOM   EQU 2
S_APPLE     EQU 3
S_HINT      EQU 4
S_BONUS     EQU 5
S_CRUMBLE   EQU 6
S_SAVE      EQU 7
S_DIE       EQU 8

; Управляющее слово глушит канал (режим 3, счётчик не задан). Оно
; пишется только когда канал и правда звучал, а делитель - только
; когда нота меняется: на каждом шаге канал не перенастраивается.
sound_init:
        mvi a, 036h
        out VI_CTRL
        mvi a, 076h
        out VI_CTRL
        mvi a, 0B6h
        out VI_CTRL
        lxi h, 0
        shld cur0
        shld cur1
        shld cur2
        ret
mute0:  push h
        lhld cur0
        mov a, h
        ora l
        jz mt0              ; уже молчит - канал не трогаем
        lxi h, 0
        shld cur0
        mvi a, 036h
        out VI_CTRL
mt0:    pop h
        ret
mute1:  push h
        lhld cur1
        mov a, h
        ora l
        jz mt1              ; уже молчит - канал не трогаем
        lxi h, 0
        shld cur1
        mvi a, 076h
        out VI_CTRL
mt1:    pop h
        ret
mute2:  push h
        lhld cur2
        mov a, h
        ora l
        jz mt2              ; уже молчит - канал не трогаем
        lxi h, 0
        shld cur2
        mvi a, 0B6h
        out VI_CTRL
mt2:    pop h
        ret
; HL = делитель
play0:  push d
        xchg                    ; DE = новый делитель
        lhld cur0
        mov a, l
        cmp e
        jnz pl0
        mov a, h
        cmp d
        jz pl0e             ; та же нота уже звучит
pl0:    xchg
        shld cur0
        mov a, l
        out VI_CH0
        mov a, h
        out VI_CH0
pl0e:   pop d
        ret
play1:  push d
        xchg                    ; DE = новый делитель
        lhld cur1
        mov a, l
        cmp e
        jnz pl1
        mov a, h
        cmp d
        jz pl1e             ; та же нота уже звучит
pl1:    xchg
        shld cur1
        mov a, l
        out VI_CH1
        mov a, h
        out VI_CH1
pl1e:   pop d
        ret
play2:  push d
        xchg                    ; DE = новый делитель
        lhld cur2
        mov a, l
        cmp e
        jnz pl2
        mov a, h
        cmp d
        jz pl2e             ; та же нота уже звучит
pl2:    xchg
        shld cur2
        mov a, l
        out VI_CH2
        mov a, h
        out VI_CH2
pl2e:   pop d
        ret
; A = нота MIDI (от NOTE_LOW) -> HL = делитель
note_div:
        sui NOTE_LOW
        add a
        mov e, a
        mvi d, 0
        lxi h, notes
        dad d
        mov a, m
        inx h
        mov h, m
        mov l, a
        ret

music_silence:                  ; канал 2 не трогаем, если там эффект
        call mute0
        call mute1
        lda sfx_left
        ora a
        rnz
        jmp mute2

; начать обе мелодии сначала и оборвать эффект (из основного цикла)
music_reset:
        di
        xra a
        sta ms_step
        sta ms_cnt
        sta ms_arp
        sta ms_bass
        sta ms_kick
        sta ms_lead
        sta gm_pos
        sta gm_part
        sta gm_boff
        sta sfx_left
        sta sfx_pend
        dcr a
        sta gm_beat             ; первая восьмая будет нулевой
        mvi a, 1
        sta gm_left
        lxi h, 16
        shld gm_tick
        call music_silence
        ei
        ret

; A = эффект. Сохраняет все регистры.
sfx:    push psw
        push d
        push h
        mov e, a
        lda snd_on
        ora a
        jz sx_end
        di
        mov a, e
        cpi S_DIE
        jz sx_start
        lda sfx_left
        ora a
        jz sx_start
        lda sfx_pend            ; играет другой - этот следующим
        cmp e
        jnc sx_ei
        mov a, e
        sta sfx_pend
        jmp sx_ei
sx_start:
        xra a
        sta sfx_pend
        mov a, e
        call sfx_load
sx_ei:  ei
sx_end: pop h
        pop d
        pop psw
        ret
; A = номер -> первый шаг взять на следующем кадре
sfx_load:
        dcr a
        add a
        mov e, a
        mvi d, 0
        lxi h, sfx_tab
        dad d
        mov e, m
        inx h
        mov d, m
        xchg
        shld sfx_ptr
        mvi a, 1
        sta sfx_left
        sta sfx_new
        ret

sfx_tick:
        lda sfx_left
        ora a
        rz
        lda sfx_new
        ora a
        jnz sf_step
        lxi h, sfx_left
        dcr m
        rnz
sf_step:
        xra a
        sta sfx_new
        lhld sfx_ptr
        mov e, m
        inx h
        mov d, m
        inx h
        mov a, d
        ora e
        jz sf_done
        mov a, m
        inx h
        shld sfx_ptr
        sta sfx_left
        xchg
        jmp play2
sf_done:
        sta sfx_left            ; A = 0
        call mute2
        lda sfx_pend
        ora a
        rz
        mov b, a
        xra a
        sta sfx_pend
        mov a, b
        jmp sfx_load

; --- раз в кадр ---
sound_tick:
        lda state
        lxi h, snd_state
        cmp m
        jz sn_same
        mov m, a
        call music_silence
sn_same:
        call sfx_tick
        lda mus_on
        ora a
        rz
        lda state
        cpi ST_MENU
        jz menu_tick
        cpi ST_PLAY
        rnz

; --- в игре: "В пещере горного короля" ---
game_tick:
        lda gm_boff
        ora a
        jz gt_tick
        dcr a
        sta gm_boff
        cz mute1
gt_tick:
        lhld gm_tick
        lxi d, -16
        dad d
        shld gm_tick
        mov a, h
        ora a
        jm gt_eighth
        ora l
        jz gt_eighth
        ; в конце ноты короткая пауза, чтобы ноты не слипались
        lda gm_left
        cpi 1
        rnz
        mov a, h
        ora a
        rnz
        mov a, l
        cpi 49
        rnc
        jmp mute0
gt_eighth:
        ; длина восьмой в 1/16 кадра: быстрее со скоростью и яблоками
        lda speed
        dcr a
        mov b, a
        add a
        add b
        add a
        add b
        add a                   ; (speed-1)*14
        mov b, a
        lda apples+1
        ora a
        mvi c, 30
        jnz gt_ap
        lda apples
        cpi 30
        jnc gt_ap
        mov c, a
gt_ap:  mov a, c
        add a
        add b
        mov b, a
        mvi a, 184
        sub b
        cpi 88
        jnc gt_tmp
        mvi a, 88
gt_tmp: mov e, a
        mvi d, 0
        dad d
        shld gm_tick
        lxi h, gm_beat
        inr m
        lxi h, gm_left
        dcr m
        jnz gt_bass
        ; следующая нота; круг кончился - сначала сменить часть
        lda gm_pos
        cpi THEME_N
        jc gt_note
        lxi h, gm_part
        inr m
        xra a
        sta gm_pos
gt_note:
        add a
        mov e, a
        mvi d, 0
        lxi h, theme
        dad d
        mov b, m                ; нота
        inx h
        mov a, m
        sta gm_left
        lxi h, gm_pos
        inr m
        call gm_transpose
        add b
        sui 12                  ; на октаву ниже - не так резко
        call note_div
        call play0
gt_bass:
        lda gm_beat
        ani 1
        rnz
        call gm_transpose
        mov b, a
        lda gm_beat
        ani 2
        mvi a, 35
        jz gt_bn
        mvi a, 42
gt_bn:  add b
        call note_div
        call play1
        lhld gm_tick            ; бас звучит 0.7 восьмой
        dad h
        dad h
        dad h
        dad h                   ; H = кадров в восьмой
        mov a, h
        cpi 3
        jc gt_bl
        dcr a
        dcr a
gt_bl:  ora a
        jnz gt_bs
        inr a
gt_bs:  sta gm_boff
        ret
gm_transpose:                   ; A = +7 во второй половине круга
        lda gm_part
        ani 2
        rz
        mvi a, 7
        ret

; --- в меню: три голоса ---
menu_tick:
        lda ms_cnt
        ora a
        jnz mn_fx
        mvi a, E_MENU
        sta ms_cnt
        lda ms_step
        mov c, a
        mvi b, 0
        lxi h, lead
        dad b
        mov a, m                ; 0 тянуть, 1 пауза, иначе нота
        ora a
        jz mn_arp
        cpi 1
        jnz mn_lead
        xra a
        sta ms_lead
        call mute0
        jmp mn_arp
mn_lead:
        call note_div
        shld ms_div
        push b
        call play0
        pop b
        mvi a, 1
        sta ms_lead
        xra a
        sta ms_age
mn_arp: mov a, c
        ani 7
        jnz mn_arpn
        mvi a, 5                ; бочка на долю: 4 кадра на канале перебора,
        sta ms_kick             ; нота перебора - следом за ней
        xra a
        sta ms_arp
        jmp mn_arpd
mn_arpn:
        lxi h, arp
        dad b
        mov a, m
        call note_div
        call play1
        mvi a, 6
        sta ms_arp
mn_arpd:
        mov a, c
        ani 1
        jnz mn_next
        mov a, c                ; бас: по половине такта, через октаву
        rrc
        rrc
        ani 15
        mov e, a
        mvi d, 0
        lxi h, bass
        dad d
        mov b, m
        mov a, c
        ani 3
        mvi a, 22
        jz mn_blen
        mov a, b
        adi 12
        mov b, a
        mvi a, 9
mn_blen:
        sta ms_bass
        mov a, b
        call note_div
        lda sfx_left
        ora a
        cz play2
mn_next:
        lda ms_step
        inr a
        ani 63
        sta ms_step

mn_fx:  ; вибрато на долгих нотах
        lda ms_lead
        ora a
        jz mn_art
        lda ms_age
        cpi 200
        jnc mn_vib
        inr a
        sta ms_age
mn_vib: cpi 12
        jc mn_art
        ani 7
        mov e, a
        mvi d, 0
        lxi h, vib
        dad d
        mov b, m                ; -2..2
        lhld ms_div
        mov e, h                ; шаг вибрато = делитель/256
        mvi d, 0
        mov a, b
        ora a
        jz mn_vput
        jp mn_vadd
        mov a, e
        cma
        mov e, a
        mvi d, 0FFh
        inx d
        mov a, b
        cma
        inr a
        mov b, a
mn_vadd:
        dad d
        dcr b
        jnz mn_vadd
mn_vput:
        call play0
mn_art: lda ms_cnt              ; перед новой нотой мелодии - щелочка
        cpi 2
        jnz mn_offs
        lda ms_step
        mov e, a
        mvi d, 0
        lxi h, lead
        dad d
        mov a, m
        ora a
        jz mn_offs
        xra a
        sta ms_lead
        call mute0
mn_offs:
        ; дробь: второй удар через полдоли, в каждом втором такте третий
        lda ms_cnt              ; шаг уже следующий
        cpi 8
        jnz mn_k3
        lda ms_step
        ani 7
        cpi 1
        jz mn_hit
mn_k3:  lda ms_cnt
        cpi E_MENU
        jnz mn_kick
        lda ms_step
        ani 15
        cpi 10
        jnz mn_kick
mn_hit: mvi a, 5
        sta ms_kick
mn_kick:
        lda ms_kick
        ora a
        jz mn_arpoff
        dcr a
        sta ms_kick
        jz mn_kend
        add a
        mov e, a
        mvi d, 0
        lxi h, kick-2           ; счётчик 4..1
        dad d
        mov a, m
        inx h
        mov h, m
        mov l, a
        call play1
        jmp mn_arpoff
mn_kend:
        lda ms_cnt              ; после второго удара перебор уже отзвучал
        cpi 9
        jnc mn_back
        call mute1
        jmp mn_arpoff_next
mn_back:
        lda ms_step             ; шаг уже следующий
        dcr a
        ani 63
        mov e, a
        mvi d, 0
        lxi h, arp
        dad d
        mov a, m
        call note_div
        call play1
        mvi a, 6
        sta ms_arp
        jmp mn_arpoff_next
mn_arpoff:
        lda ms_arp
        ora a
        jz mn_boff
        dcr a
        sta ms_arp
        cz mute1
mn_arpoff_next:
mn_boff:
        lda ms_bass
        ora a
        jz mn_end
        dcr a
        sta ms_bass
        jnz mn_end
        lda sfx_left
        ora a
        cz mute2
mn_end: lxi h, ms_cnt
        dcr m
        ret
vib:    db 0, 1, 2, 1, 0, 0FFh, 0FEh, 0FFh

mus_on:     db 1
snd_on:     db 1
held_mn:    db 0
snd_state:  db 0FFh
sfx_ptr:    dw 0
sfx_left:   db 0
sfx_new:    db 0
sfx_pend:   db 0
ms_step:    db 0
ms_cnt:     db 0
ms_arp:     db 0
ms_bass:    db 0
ms_kick:    db 0
ms_lead:    db 0
ms_age:     db 0
ms_div:     dw 0
cur0:       dw 0
cur1:       dw 0
cur2:       dw 0
gm_pos:     db 0
gm_left:    db 1
gm_beat:    db 0FFh
gm_part:    db 0
gm_boff:    db 0
gm_tick:    dw 16

; ноты: делитель = 1500000 / частота, с MIDI 35
NOTE_LOW    EQU 35
notes:
        dw 24297, 22934, 21646, 20431, 19285, 18202, 17181, 16216
        dw 15306, 14447, 13636, 12871, 12149, 11467, 10823, 10216
        dw 9642, 9101, 8590, 8108, 7653, 7224, 6818, 6436
        dw 6074, 5733, 5412, 5108, 4821, 4551, 4295, 4054
        dw 3827, 3612, 3409, 3218, 3037, 2867, 2706, 2554
        dw 2411, 2275, 2148, 2027, 1913, 1806, 1705, 1609
        dw 1519, 1433, 1353, 1277, 1205, 1138, 1074, 1014
        dw 957, 903, 852, 804, 759, 717
; меню: мелодия (0 тянуть, 1 пауза), перебор, бас
lead:
        db 04Fh,000h,000h,04Ch,04Ah,000h,048h,04Ah
        db 04Ch,000h,000h,000h,047h,000h,04Ah,000h
        db 048h,000h,045h,048h,04Ch,000h,04Dh,000h
        db 04Fh,000h,000h,000h,04Ah,000h,001h,001h
        db 051h,000h,04Fh,04Ch,04Ah,000h,04Ch,000h
        db 04Dh,000h,04Ch,048h,04Ah,000h,000h,000h
        db 04Ch,000h,04Ah,048h,047h,000h,04Ah,000h
        db 048h,000h,000h,000h,001h,001h,001h,001h
arp:
        db 03Ch,040h,043h,047h,03Ch,040h,043h,047h
        db 03Bh,040h,043h,047h,03Bh,040h,043h,047h
        db 039h,03Ch,041h,045h,039h,03Ch,041h,045h
        db 03Bh,03Eh,043h,047h,03Bh,03Eh,043h,047h
        db 03Ch,040h,045h,048h,03Ch,040h,045h,048h
        db 039h,03Ch,041h,045h,039h,03Ch,041h,045h
        db 037h,03Ch,040h,043h,037h,03Bh,03Eh,043h
        db 03Ch,040h,043h,048h,043h,040h,03Ch,03Bh
bass:
        db 030h,030h,034h,034h,035h,035h,037h,037h
        db 039h,039h,035h,035h,037h,037h,030h,02Bh
; бочка задом наперёд: счётчик идёт вниз
kick:
        dw 30000, 18000, 10000, 6000
; тема в игре: нота, длина в восьмых
THEME_N     EQU 26
theme:
        db 03Bh,001h,03Dh,001h,03Eh,001h,040h,001h
        db 042h,001h,03Eh,001h,042h,002h,041h,001h
        db 03Dh,001h,041h,002h,040h,001h,03Ch,001h
        db 040h,002h,03Bh,001h,03Dh,001h,03Eh,001h
        db 040h,001h,042h,001h,03Eh,001h,042h,001h
        db 047h,001h,045h,001h,042h,001h,03Eh,001h
        db 042h,001h,045h,004h
sfx_tab:
        dw sfx_stones, sfx_phantom, sfx_apple, sfx_hint, sfx_bonus, sfx_crumble, sfx_save, sfx_die
sfx_stones:
        dw 10714
        db 2
        dw 13636
        db 2
        dw 16667
        db 4
        dw 0
sfx_phantom:
        dw 1250
        db 2
        dw 938
        db 2
        dw 0
sfx_apple:
        dw 2273
        db 2
        dw 1515
        db 4
        dw 0
sfx_hint:
        dw 1705
        db 4
        dw 1136
        db 6
        dw 0
sfx_bonus:
        dw 2868
        db 4
        dw 2276
        db 4
        dw 1913
        db 4
        dw 1434
        db 7
        dw 0
sfx_crumble:
        dw 3750
        db 2
        dw 5000
        db 2
        dw 7500
        db 2
        dw 3000
        db 5
        dw 0
sfx_save:
        dw 7500
        db 5
        dw 2500
        db 8
        dw 0
sfx_die:
        dw 5000
        db 8
        dw 6818
        db 8
        dw 9375
        db 8
        dw 15000
        db 20
        dw 0

; ============================================================
; ДАННЫЕ
; ============================================================
palette:
        db 000h,0FFh,077h,01Ch,00Fh,069h,058h,075h,0EBh,0B2h,0ADh,09Bh,0A4h,0E6h,067h,072h

; тексты под картинкой
menu_text:
        ; СТРЕЛКИ
        db 001h,0B8h,001h,027h,028h,026h,01Ch,021h,020h,01Fh,0FFh
        ; ХОД
        db 009h,0B8h,00Eh,02Bh,024h,01Bh,0FFh
        ; М
        db 013h,0B8h,001h,022h,0FFh
        ; МУЗЫКА
        db 017h,0B8h,00Dh,022h,029h,01Eh,031h,020h,017h,0FFh
        ; УС
        db 001h,0C4h,001h,029h,027h,0FFh
        ; МАЯК
        db 009h,0C4h,00Eh,022h,017h,035h,020h,0FFh
        ; N
        db 013h,0C4h,001h,036h,0FFh
        ; ЗВУКИ
        db 017h,0C4h,00Dh,01Eh,019h,029h,020h,01Fh,0FFh
        ; ПРОБЕЛ
        db 001h,0D0h,001h,025h,026h,024h,018h,01Ch,021h,0FFh
        ; ПАУЗА
        db 009h,0D0h,00Eh,025h,017h,029h,01Eh,017h,0FFh
        ; МАЯК ЗА
        db 008h,0DEh,00Ch,022h,017h,035h,020h,000h,01Eh,017h,0FFh
        ; 10
        db 010h,0DEh,001h,002h,001h,0FFh
        ; ЯБЛОК
        db 013h,0DEh,00Ch,035h,018h,021h,024h,020h,0FFh
        ; СТЕНЫ СКВОЗНЫЕ
        db 009h,0E9h,00Ch,027h,028h,01Ch,023h,031h,000h,027h,020h,019h,024h,01Eh,023h,031h,01Ch,0FFh
        db 0FFh

; шрифт 7x7, по 7 байт на символ
GLYPH_0     EQU 1
font:
        db 000h,000h,000h,000h,000h,000h,000h    ;
        db 07Ch,0E6h,0E6h,0E6h,0E6h,0E6h,07Ch    ; 0
        db 038h,078h,038h,038h,038h,038h,07Ch    ; 1
        db 0FCh,00Eh,00Eh,07Ch,0E0h,0E0h,0FEh    ; 2
        db 0FCh,00Eh,00Eh,03Ch,00Eh,00Eh,0FCh    ; 3
        db 0E6h,0E6h,0E6h,0FEh,00Eh,00Eh,00Eh    ; 4
        db 0FEh,0E0h,0FCh,00Eh,00Eh,00Eh,0FCh    ; 5
        db 07Ch,0E0h,0E0h,0FCh,0E6h,0E6h,07Ch    ; 6
        db 0FEh,00Eh,00Eh,01Ch,038h,038h,038h    ; 7
        db 07Ch,0E6h,0E6h,07Ch,0E6h,0E6h,07Ch    ; 8
        db 07Ch,0E6h,0E6h,07Eh,00Eh,00Eh,07Ch    ; 9
        db 07Eh,0E0h,0E0h,0EEh,0E6h,0E6h,07Eh    ; G
        db 0FCh,0E6h,0E6h,0FCh,0F0h,0ECh,0E6h    ; R
        db 0E6h,0E6h,06Ch,038h,038h,038h,038h    ; Y
        db 07Ch,038h,038h,038h,038h,038h,07Ch    ; I
        db 0E0h,0E0h,0E0h,0E0h,0E0h,0E0h,0FEh    ; L
        db 0E6h,0E6h,0E6h,0E6h,0E6h,0E6h,07Ch    ; U
        db 0F8h,0ECh,0E6h,0E6h,0E6h,0ECh,0F8h    ; D
        db 07Ch,0E6h,0E6h,0FEh,0E6h,0E6h,0E6h    ; A
        db 07Eh,0E0h,0E0h,0E0h,0E0h,0E0h,07Eh    ; C
        db 07Eh,0E0h,0E0h,0FCh,0E0h,0E0h,07Eh    ; E
        db 0E6h,0E6h,0E6h,0FEh,0E6h,0E6h,0E6h    ; H
        db 07Ch,082h,09Ah,0A2h,09Ah,082h,07Ch    ; ©
        db 07Ch,0E6h,0E6h,0FEh,0E6h,0E6h,0E6h    ; А
        db 0FEh,0E0h,0E0h,0FCh,0E6h,0E6h,0FCh    ; Б
        db 0FCh,0E6h,0E6h,0FCh,0E6h,0E6h,0FCh    ; В
        db 0FEh,0FEh,0E0h,0E0h,0E0h,0E0h,0E0h    ; Г
        db 03Ch,06Ch,06Ch,06Ch,06Ch,0FEh,0C6h    ; Д
        db 07Eh,0E0h,0E0h,0FCh,0E0h,0E0h,07Eh    ; Е
        db 0D6h,0D6h,07Ch,038h,07Ch,0D6h,0D6h    ; Ж
        db 0FCh,00Eh,00Eh,03Ch,00Eh,00Eh,0FCh    ; З
        db 0E6h,0EEh,0EEh,0FEh,0F6h,0E6h,0E6h    ; И
        db 0E6h,0ECh,0F8h,0F0h,0F8h,0ECh,0E6h    ; К
        db 03Eh,076h,066h,066h,066h,066h,0E6h    ; Л
        db 0C6h,0EEh,0FEh,0D6h,0C6h,0C6h,0C6h    ; М
        db 0E6h,0E6h,0E6h,0FEh,0E6h,0E6h,0E6h    ; Н
        db 07Ch,0E6h,0E6h,0E6h,0E6h,0E6h,07Ch    ; О
        db 0FEh,0FEh,0E6h,0E6h,0E6h,0E6h,0E6h    ; П
        db 0FCh,0E6h,0E6h,0FCh,0E0h,0E0h,0E0h    ; Р
        db 07Eh,0E0h,0E0h,0E0h,0E0h,0E0h,07Eh    ; С
        db 0FEh,0FEh,038h,038h,038h,038h,038h    ; Т
        db 0E6h,0E6h,0E6h,07Eh,006h,006h,0FCh    ; У
        db 038h,0FEh,0D6h,0D6h,0D6h,0FEh,038h    ; Ф
        db 0E6h,0E6h,078h,038h,07Ch,0E6h,0E6h    ; Х
        db 0CCh,0CCh,0CCh,0CCh,0CCh,0FEh,006h    ; Ц
        db 0E6h,0E6h,0E6h,07Eh,00Eh,00Eh,00Eh    ; Ч
        db 0D6h,0D6h,0D6h,0D6h,0D6h,0D6h,0FEh    ; Ш
        db 0D4h,0D4h,0D4h,0D4h,0D4h,0FEh,002h    ; Щ
        db 0E0h,060h,060h,07Ch,066h,066h,07Ch    ; Ъ
        db 0C6h,0C6h,0C6h,0F6h,0D6h,0D6h,0F6h    ; Ы
        db 0E0h,0E0h,0E0h,0FCh,0E6h,0E6h,0FCh    ; Ь
        db 0FCh,00Eh,00Eh,07Eh,00Eh,00Eh,0FCh    ; Э
        db 0CCh,0D6h,0D6h,0F6h,0D6h,0D6h,0CCh    ; Ю
        db 07Eh,0E6h,0E6h,07Eh,066h,0E6h,0E6h    ; Я
        db 0E6h,0F6h,0F6h,0DEh,0DEh,0CEh,0E6h    ; N
        db 000h,000h,000h,07Ch,000h,000h,000h    ; -
        db 000h,038h,038h,0FEh,038h,038h,000h    ; +
        db 038h,038h,038h,038h,000h,038h,038h    ; !
        db 000h,038h,038h,000h,038h,038h,000h    ; :
        db 000h,000h,000h,000h,000h,060h,060h    ; .
        db 000h,000h,000h,000h,060h,060h,0C0h    ; ,

; мелкий копирайт: 7 строк по 12 байт, сверху вниз
COPY_W      EQU 12
COPY_ADR    EQU 10*256+7
copy_bits:
        db 000h,000h,001h,0C0h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Bh,0BBh,082h,020h,06Ch,04Ah,0E6h,0A0h,001h,0A1h,02Bh,038h
        db 00Ah,088h,084h,0D0h,08Ah,0AAh,048h,0A0h,082h,022h,0AAh,0A0h
        db 03Ah,0B8h,085h,010h,0ACh,0E4h,048h,0E1h,0C2h,023h,0AAh,0B0h
        db 022h,0A1h,004h,0D0h,0AAh,0A4h,048h,0A0h,082h,022h,0AAh,0A0h
        db 03Bh,0B9h,002h,020h,06Ah,0A4h,0E6h,0A0h,001h,0BAh,0BBh,038h
        db 000h,000h,001h,0C0h,000h,000h,000h,000h,000h,000h,000h,000h

; табло
hud_text:
        ; ОЧКИ
        db 000h,000h,002h,024h,02Dh,020h,01Fh,0FFh
        ; РЕКОРД
        db 00Ch,000h,00Dh,026h,01Ch,020h,024h,026h,01Bh,0FFh
        ; ЯБЛ
        db 01Ah,000h,004h,035h,018h,021h,0FFh
        ; МАЯК
        db 000h,008h,00Eh,022h,017h,035h,020h,0FFh
        ; ЩИТ
        db 00Ch,008h,008h,02Fh,01Fh,028h,0FFh
        ; ДУХ
        db 01Ah,008h,009h,01Bh,029h,02Bh,0FFh
        db 0FFh

; конец игры
over_text:
        ; ОЧКИ
        db 007h,0C4h,002h,024h,02Dh,020h,01Fh,0FFh
        ; ПАУЗ
        db 013h,0C4h,00Ch,025h,017h,029h,01Eh,0FFh
        ; ВК
        db 009h,0D4h,001h,019h,020h,0FFh
        ; ЕЩЁ РАЗ
        db 00Fh,0D4h,00Fh,01Ch,02Fh,01Ch,000h,026h,017h,01Eh,0FFh
        ; 1-5
        db 009h,0DEh,001h,002h,037h,006h,0FFh
        ; СКОРОСТЬ
        db 00Fh,0DEh,00Fh,027h,020h,024h,026h,024h,027h,028h,032h,0FFh
        ; АР2
        db 009h,0E8h,001h,017h,026h,003h,0FFh
        ; МЕНЮ
        db 00Fh,0E8h,00Fh,022h,01Ch,023h,034h,0FFh
        db 0FFh
str_self:
        ; УКУСИЛ СЕБЯ!
        db 00Ah,0B4h,004h,029h,020h,029h,027h,01Fh,021h,000h,027h,01Ch,018h,035h,039h,0FFh
        db 0FFh
str_mine:
        ; ЭТО БЫЛА МИНА!
        db 009h,0B4h,004h,033h,028h,024h,000h,018h,031h,021h,017h,000h,022h,01Fh,023h,017h,039h,0FFh
        db 0FFh
str_solved:
        ; ГРУППА РАЗГАДАНА! +50
        db 005h,0F8h,00Fh,01Ah,026h,029h,025h,025h,017h,000h,026h,017h,01Eh,01Ah,017h,01Bh,017h,023h,017h,039h,000h,038h,006h,001h,000h,0FFh
str_fall:
        ; КАМНЕПАД В БРЮХО! -100
        db 005h,0F8h,004h,020h,017h,022h,023h,01Ch,025h,017h,01Bh,000h,019h,000h,018h,026h,034h,02Bh,024h,039h,000h,037h,002h,001h,001h,0FFh
str_blank:
        ;
        db 000h,0F8h,001h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,0FFh
str_bhint:
        ; БОНУС: МАЯК
        db 00Ah,0F8h,00Fh,018h,024h,023h,029h,027h,03Ah,000h,022h,017h,035h,020h,0FFh
str_bhalf:
        ; БОНУС: ПИТОН ВДВОЕ КОРОЧЕ
        db 003h,0F8h,00Fh,018h,024h,023h,029h,027h,03Ah,000h,025h,01Fh,028h,024h,023h,000h,019h,01Bh,019h,024h,01Ch,000h,020h,024h,026h,024h,02Dh,01Ch,0FFh
str_bshield:
        ; БОНУС: ЩИТ ОТ МИН
        db 007h,0F8h,008h,018h,024h,023h,029h,027h,03Ah,000h,02Fh,01Fh,028h,000h,024h,028h,000h,022h,01Fh,023h,0FFh
str_bghost:
        ; БОНУС: ДУХ, СКВОЗЬ СЕБЯ
        db 004h,0F8h,009h,018h,024h,023h,029h,027h,03Ah,000h,01Bh,029h,02Bh,03Ch,000h,027h,020h,019h,024h,01Eh,032h,000h,027h,01Ch,018h,035h,0FFh
str_ghost:
        ; ДУХ: СКВОЗЬ СЕБЯ!
        db 007h,0F8h,009h,01Bh,029h,02Bh,03Ah,000h,027h,020h,019h,024h,01Eh,032h,000h,027h,01Ch,018h,035h,039h,0FFh
str_save:
        ; ЩИТ СПАС!
        db 00Bh,0F8h,008h,02Fh,01Fh,028h,000h,027h,025h,017h,027h,039h,0FFh
str_ten:
        ; 10 ЯБЛОК: +1 МАЯК
        db 007h,0F8h,00Eh,002h,001h,000h,035h,018h,021h,024h,020h,03Ah,000h,038h,002h,000h,022h,017h,035h,020h,0FFh
str_nohint:
        ; МАЯКОВ НЕТ
        db 00Bh,0F8h,00Eh,022h,017h,035h,020h,024h,019h,000h,023h,01Ch,028h,0FFh
str_noshow:
        ; МАЯКУ НЕЧЕГО ПОКАЗАТЬ
        db 005h,0F8h,00Eh,022h,017h,035h,020h,029h,000h,023h,01Ch,02Dh,01Ch,01Ah,024h,000h,025h,024h,020h,017h,01Eh,017h,028h,032h,0FFh
str_hinted:
        ; МИНА ОТМЕЧЕНА КРАСНЫМ
        db 005h,0F8h,004h,022h,01Fh,023h,017h,000h,024h,028h,022h,01Ch,02Dh,01Ch,023h,017h,000h,020h,026h,017h,027h,023h,031h,022h,0FFh
str_len:
        ; ДЛИНА
        db 000h,0F8h,00Fh,01Bh,021h,01Fh,023h,017h,0FFh
str_len2:
        ; РЕКОРД
        db 016h,0F8h,00Dh,026h,01Ch,020h,024h,026h,01Bh,0FFh

; лотереи (ровно два решения): по 16 штук на 6, 7 и 8 камней
lotteries:
        db 030h,000h,00Ah,00Bh,009h,001h,008h,011h,000h,000h
        db 037h,000h,00Ah,00Bh,00Ch,014h,004h,012h,000h,000h
        db 025h,000h,00Ah,012h,002h,001h,009h,00Bh,000h,000h
        db 021h,000h,00Ah,012h,002h,013h,001h,003h,000h,000h
        db 01Eh,000h,00Ah,012h,013h,00Bh,00Ch,003h,000h,000h
        db 019h,000h,00Ah,002h,009h,012h,00Bh,011h,000h,000h
        db 018h,000h,00Ah,002h,012h,011h,003h,013h,000h,000h
        db 029h,000h,00Ah,009h,008h,002h,012h,00Bh,000h,000h
        db 01Ah,000h,00Ah,012h,002h,00Bh,011h,009h,000h,000h
        db 035h,000h,00Ah,002h,00Bh,009h,011h,00Ch,000h,000h
        db 016h,000h,00Ah,00Bh,00Ch,014h,004h,012h,000h,000h
        db 026h,000h,00Ah,00Bh,013h,009h,003h,011h,000h,000h
        db 027h,000h,00Ah,00Bh,013h,003h,00Ch,014h,000h,000h
        db 00Ch,000h,00Ah,009h,00Bh,012h,00Ch,002h,000h,000h
        db 02Dh,000h,00Ah,002h,012h,009h,008h,000h,000h,000h
        db 009h,000h,00Ah,009h,008h,002h,012h,000h,000h,000h
        db 029h,000h,00Ah,009h,008h,001h,00Bh,003h,004h,000h
        db 065h,000h,00Ah,00Bh,009h,013h,00Ch,011h,003h,000h
        db 049h,000h,00Ah,012h,00Bh,00Ch,011h,004h,014h,000h
        db 00Ah,000h,00Ah,009h,012h,002h,00Bh,003h,011h,000h
        db 028h,000h,00Ah,002h,001h,012h,000h,011h,013h,000h
        db 07Dh,000h,00Ah,012h,00Bh,013h,00Ch,009h,001h,000h
        db 063h,000h,00Ah,00Bh,009h,002h,001h,008h,013h,000h
        db 00Bh,000h,00Ah,012h,00Bh,009h,011h,003h,008h,000h
        db 003h,000h,00Ah,012h,002h,009h,00Bh,008h,00Ch,000h
        db 048h,000h,00Ah,009h,011h,00Bh,00Ch,004h,014h,000h
        db 070h,000h,00Ah,00Bh,003h,009h,008h,013h,000h,000h
        db 030h,000h,00Ah,00Bh,00Ch,014h,009h,004h,001h,000h
        db 065h,000h,00Ah,009h,012h,002h,003h,00Bh,011h,000h
        db 063h,000h,00Ah,009h,002h,008h,010h,003h,000h,000h
        db 03Fh,000h,00Ah,009h,008h,00Bh,003h,000h,010h,000h
        db 00Ch,000h,00Ah,002h,012h,003h,011h,001h,013h,000h
        db 0DCh,000h,00Ah,012h,00Bh,013h,011h,003h,010h,00Ch
        db 094h,000h,00Ah,002h,012h,003h,004h,001h,011h,013h
        db 04Fh,000h,00Ah,009h,008h,000h,010h,00Bh,013h,002h
        db 014h,000h,00Ah,009h,008h,012h,000h,00Bh,013h,010h
        db 094h,000h,00Ah,00Bh,00Ch,012h,011h,009h,001h,008h
        db 04Ah,000h,00Ah,009h,012h,008h,002h,003h,001h,010h
        db 07Bh,000h,00Ah,00Bh,003h,012h,002h,013h,001h,011h
        db 080h,000h,00Ah,002h,00Bh,012h,00Ch,001h,014h,003h
        db 0C9h,000h,00Ah,009h,00Bh,003h,013h,011h,014h,001h
        db 0D0h,000h,00Ah,00Bh,013h,012h,00Ch,004h,002h,014h
        db 077h,000h,00Ah,00Bh,002h,012h,00Ch,001h,004h,000h
        db 0B1h,000h,00Ah,00Bh,00Ch,004h,014h,009h,012h,008h
        db 0C1h,000h,00Ah,012h,009h,011h,00Bh,001h,010h,003h
        db 0EEh,000h,00Ah,009h,00Bh,008h,013h,014h,001h,011h
        db 033h,000h,00Ah,002h,012h,009h,00Bh,00Ch,014h,008h
        db 047h,000h,00Ah,009h,008h,00Bh,012h,010h,000h,00Ch
YO_Y        EQU 212
YO_COL      EQU 17
str_pause:
        ; ПАУЗА
        db 00Dh,0F8h,002h,025h,017h,029h,01Eh,017h,0FFh
str_nopause:
        ;
        db 00Dh,0F8h,002h,000h,000h,000h,000h,000h,0FFh

TONGUE_ADR  EQU 0A000h+19*256+255-50   ; язык на картинке меню

; тайлы 8x8: 4 плоскости (E000,C000,A000,8000) по 8 строк
tiles:
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 008h,010h,000h,040h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 008h,010h,06Ch,0BEh,0FEh,0FEh,07Ch,028h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,014h,03Ch,000h,000h,000h,000h,000h,018h,000h,042h,07Eh,07Eh,07Eh,07Eh
        db 018h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,008h,00Ch,008h,00Ch,000h,000h,000h,0F8h,0F0h,0F2h,0F2h,0F0h,0F8h,000h
        db 000h,000h,000h,001h,001h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,03Ch,014h,000h,000h,07Eh,07Eh,07Eh,07Eh,042h,000h,018h,000h
        db 000h,000h,000h,000h,000h,000h,000h,018h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,010h,030h,010h,030h,000h,000h,000h,01Fh,00Fh,04Fh,04Fh,00Fh,01Fh,000h
        db 000h,000h,000h,080h,080h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 018h,018h,018h,018h,000h,000h,000h,000h,024h,024h,024h,024h,018h,000h,000h,000h
        db 03Ch,03Ch,03Ch,03Ch,018h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,00Fh,00Fh,000h,000h,000h,000h,000h,00Fh,010h,010h,00Fh,000h,000h
        db 000h,000h,00Fh,01Fh,01Fh,00Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,018h,018h,018h,018h,000h,000h,000h,018h,024h,024h,024h,024h
        db 000h,000h,000h,018h,03Ch,03Ch,03Ch,03Ch,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,0F0h,0F0h,000h,000h,000h,000h,000h,0F0h,008h,008h,0F0h,000h,000h
        db 000h,000h,0F0h,0F8h,0F8h,0F0h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Ch,018h,03Ch,03Ch,018h,03Ch,03Ch,042h,042h,066h,05Ah,05Ah,066h,042h,042h
        db 07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Ch,03Ch,024h,024h,03Ch,03Ch,03Ch,042h,042h,042h,05Ah,05Ah,042h,042h,042h
        db 07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,01Bh,03Fh,03Fh,01Bh,03Eh,03Ch,000h,03Fh,064h,058h,058h,064h,041h,042h
        db 000h,03Fh,07Fh,07Fh,07Fh,07Fh,07Fh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,03Fh,027h,027h,03Fh,03Eh,03Ch,000h,03Fh,040h,058h,058h,040h,041h,042h
        db 000h,03Fh,07Fh,07Fh,07Fh,07Fh,07Fh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,018h,03Ch,03Ch,018h,03Ch,03Ch,000h,03Ch,066h,05Ah,05Ah,066h,042h,042h
        db 000h,03Ch,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,03Ch,024h,024h,03Ch,03Ch,03Ch,000h,03Ch,042h,05Ah,05Ah,042h,042h,042h
        db 000h,03Ch,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0D8h,0FCh,0FCh,0D8h,07Ch,03Ch,000h,0FCh,026h,01Ah,01Ah,026h,082h,042h
        db 000h,0FCh,0FEh,0FEh,0FEh,0FEh,0FEh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0FCh,0E4h,0E4h,0FCh,07Ch,03Ch,000h,0FCh,002h,01Ah,01Ah,002h,082h,042h
        db 000h,0FCh,0FEh,0FEh,0FEh,0FEh,0FEh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,07Ch,0D8h,0FCh,0FCh,0D8h,000h,000h,042h,082h,026h,01Ah,01Ah,026h,0FCh,000h
        db 07Eh,0FEh,0FEh,0FEh,0FEh,0FEh,0FCh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,07Ch,0FCh,0E4h,0E4h,0FCh,000h,000h,042h,082h,002h,01Ah,01Ah,002h,0FCh,000h
        db 07Eh,0FEh,0FEh,0FEh,0FEh,0FEh,0FCh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0DBh,0FFh,0FFh,0DBh,000h,000h,000h,0FFh,024h,018h,018h,024h,0FFh,000h
        db 000h,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0FFh,0E7h,0E7h,0FFh,000h,000h,000h,0FFh,000h,018h,018h,000h,0FFh,000h
        db 000h,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0D8h,0FCh,0FCh,0D8h,07Ch,03Ch,000h,0FCh,026h,01Ah,01Ah,026h,082h,042h
        db 000h,0FCh,0FEh,0FEh,0FEh,0FEh,0FEh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0FCh,0E4h,0E4h,0FCh,07Ch,03Ch,000h,0FCh,002h,01Ah,01Ah,002h,082h,042h
        db 000h,0FCh,0FEh,0FEh,0FEh,0FEh,0FEh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0D8h,0FCh,0FCh,0D8h,000h,000h,000h,0FCh,026h,01Ah,01Ah,026h,0FCh,000h
        db 000h,0FCh,0FEh,0FEh,0FEh,0FEh,0FCh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0FCh,0E4h,0E4h,0FCh,000h,000h,000h,0FCh,002h,01Ah,01Ah,002h,0FCh,000h
        db 000h,0FCh,0FEh,0FEh,0FEh,0FEh,0FCh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Ch,018h,03Ch,03Ch,018h,000h,000h,042h,042h,066h,05Ah,05Ah,066h,03Ch,000h
        db 07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,03Ch,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Ch,03Ch,024h,024h,03Ch,000h,000h,042h,042h,042h,05Ah,05Ah,042h,03Ch,000h
        db 07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,03Ch,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Eh,01Bh,03Fh,03Fh,01Bh,000h,000h,042h,041h,064h,058h,058h,064h,03Fh,000h
        db 07Eh,07Fh,07Fh,07Fh,07Fh,07Fh,03Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Eh,03Fh,027h,027h,03Fh,000h,000h,042h,041h,040h,058h,058h,040h,03Fh,000h
        db 07Eh,07Fh,07Fh,07Fh,07Fh,07Fh,03Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Ch,018h,03Ch,03Ch,018h,03Ch,03Ch,042h,042h,066h,05Ah,05Ah,066h,042h,042h
        db 07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Ch,03Ch,024h,024h,03Ch,03Ch,03Ch,042h,042h,042h,05Ah,05Ah,042h,042h,042h
        db 07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,07Ch,0D8h,0FCh,0FCh,0D8h,000h,000h,042h,082h,026h,01Ah,01Ah,026h,0FCh,000h
        db 07Eh,0FEh,0FEh,0FEh,0FEh,0FEh,0FCh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,07Ch,0FCh,0E4h,0E4h,0FCh,000h,000h,042h,082h,002h,01Ah,01Ah,002h,0FCh,000h
        db 07Eh,0FEh,0FEh,0FEh,0FEh,0FEh,0FCh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Eh,01Bh,03Fh,03Fh,01Bh,000h,000h,042h,041h,064h,058h,058h,064h,03Fh,000h
        db 07Eh,07Fh,07Fh,07Fh,07Fh,07Fh,03Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 03Ch,03Eh,03Fh,027h,027h,03Fh,000h,000h,042h,041h,040h,058h,058h,040h,03Fh,000h
        db 07Eh,07Fh,07Fh,07Fh,07Fh,07Fh,03Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,01Bh,03Fh,03Fh,01Bh,000h,000h,000h,03Fh,064h,058h,058h,064h,03Fh,000h
        db 000h,03Fh,07Fh,07Fh,07Fh,07Fh,03Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,03Fh,027h,027h,03Fh,000h,000h,000h,03Fh,040h,058h,058h,040h,03Fh,000h
        db 000h,03Fh,07Fh,07Fh,07Fh,07Fh,03Fh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,01Bh,03Fh,03Fh,01Bh,03Eh,03Ch,000h,03Fh,064h,058h,058h,064h,041h,042h
        db 000h,03Fh,07Fh,07Fh,07Fh,07Fh,07Fh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,03Fh,027h,027h,03Fh,03Eh,03Ch,000h,03Fh,040h,058h,058h,040h,041h,042h
        db 000h,03Fh,07Fh,07Fh,07Fh,07Fh,07Fh,07Eh,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0DBh,0FFh,0FFh,0DBh,000h,000h,000h,0FFh,024h,018h,018h,024h,0FFh,000h
        db 000h,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,0FFh,0E7h,0E7h,0FFh,000h,000h,000h,0FFh,000h,018h,018h,000h,0FFh,000h
        db 000h,0FFh,0FFh,0FFh,0FFh,0FFh,0FFh,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DDh,0DDh,0DDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0E3h,0DDh,0DDh,0DDh,0DDh,0E3h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0F7h,0E7h,0F7h,0F7h,0F7h,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0F7h,0E7h,0F7h,0F7h,0F7h,0E3h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DDh,0FBh,0F7h,0EFh,0C1h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0E3h,0DDh,0FBh,0F7h,0EFh,0C1h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0C3h,0FDh,0E3h,0FDh,0FDh,0C3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0C3h,0FDh,0E3h,0FDh,0FDh,0C3h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0FBh,0F3h,0EBh,0DBh,0C1h,0FBh,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0FBh,0F3h,0EBh,0DBh,0C1h,0FBh,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0C1h,0DFh,0C3h,0FDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0C1h,0DFh,0C3h,0FDh,0DDh,0E3h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DFh,0C3h,0DDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0E3h,0DFh,0C3h,0DDh,0DDh,0E3h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0C1h,0FDh,0FBh,0F7h,0EFh,0EFh,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0C1h,0FDh,0FBh,0F7h,0EFh,0EFh,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DDh,0E3h,0DDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,0E3h,0DDh,0E3h,0DDh,0DDh,0E3h,07Eh
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,063h,05Dh,05Dh,05Dh,05Dh,063h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,077h,067h,077h,077h,077h,063h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,063h,05Dh,07Bh,077h,06Fh,041h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,043h,07Dh,063h,07Dh,07Dh,043h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,07Bh,073h,06Bh,05Bh,041h,07Bh,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,041h,05Fh,043h,07Dh,05Dh,063h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,063h,05Fh,043h,05Dh,05Dh,063h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,041h,07Dh,07Bh,077h,06Fh,06Fh,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,063h,05Dh,063h,05Dh,05Dh,063h,07Eh,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,01Ch,022h,022h,022h,022h,01Ch,000h,000h,01Ch,022h,022h,022h,022h,01Ch,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,008h,018h,008h,008h,008h,01Ch,000h,000h,008h,018h,008h,008h,008h,01Ch,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,01Ch,022h,004h,008h,010h,03Eh,000h,000h,01Ch,022h,004h,008h,010h,03Eh,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,03Ch,002h,01Ch,002h,002h,03Ch,000h,000h,03Ch,002h,01Ch,002h,002h,03Ch,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,004h,00Ch,014h,024h,03Eh,004h,000h,000h,004h,00Ch,014h,024h,03Eh,004h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,03Eh,020h,03Ch,002h,022h,01Ch,000h,000h,03Eh,020h,03Ch,002h,022h,01Ch,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,01Ch,020h,03Ch,022h,022h,01Ch,000h,000h,01Ch,020h,03Ch,022h,022h,01Ch,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,03Eh,002h,004h,008h,010h,010h,000h,000h,03Eh,002h,004h,008h,010h,010h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,01Ch,022h,01Ch,022h,022h,01Ch,000h,000h,01Ch,022h,01Ch,022h,022h,01Ch,000h
        db 000h,000h,014h,03Ch,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 018h,000h,000h,000h,000h,000h,000h,000h,000h,018h,000h,042h,07Eh,07Eh,07Eh,07Eh
        db 000h,000h,008h,00Ch,008h,00Ch,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,001h,001h,000h,000h,000h,000h,0F8h,0F0h,0F2h,0F2h,0F0h,0F8h,000h
        db 000h,000h,000h,000h,03Ch,014h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,018h,07Eh,07Eh,07Eh,07Eh,042h,000h,018h,000h
        db 000h,000h,010h,030h,010h,030h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,080h,080h,000h,000h,000h,000h,01Fh,00Fh,04Fh,04Fh,00Fh,01Fh,000h
        db 018h,018h,018h,018h,000h,000h,000h,000h,024h,024h,024h,024h,018h,000h,000h,000h
        db 024h,024h,024h,024h,018h,000h,000h,000h,018h,018h,018h,018h,000h,000h,000h,000h
        db 000h,000h,000h,00Fh,00Fh,000h,000h,000h,000h,000h,00Fh,010h,010h,00Fh,000h,000h
        db 000h,000h,00Fh,010h,010h,00Fh,000h,000h,000h,000h,000h,00Fh,00Fh,000h,000h,000h
        db 000h,000h,000h,000h,018h,018h,018h,018h,000h,000h,000h,018h,024h,024h,024h,024h
        db 000h,000h,000h,018h,024h,024h,024h,024h,000h,000h,000h,000h,018h,018h,018h,018h
        db 000h,000h,000h,0F0h,0F0h,000h,000h,000h,000h,000h,0F0h,008h,008h,0F0h,000h,000h
        db 000h,000h,0F0h,008h,008h,0F0h,000h,000h,000h,000h,000h,0F0h,0F0h,000h,000h,000h
        db 03Ch,03Ch,018h,03Ch,03Ch,018h,03Ch,03Ch,042h,042h,066h,05Ah,05Ah,066h,042h,042h
        db 042h,042h,066h,05Ah,05Ah,066h,042h,042h,03Ch,03Ch,018h,024h,024h,018h,03Ch,03Ch
        db 03Ch,03Ch,03Ch,024h,024h,03Ch,03Ch,03Ch,042h,042h,042h,05Ah,05Ah,042h,042h,042h
        db 042h,042h,042h,05Ah,05Ah,042h,042h,042h,03Ch,03Ch,03Ch,024h,024h,03Ch,03Ch,03Ch
        db 000h,000h,01Bh,03Fh,03Fh,01Bh,03Eh,03Ch,000h,03Fh,064h,058h,058h,064h,041h,042h
        db 000h,03Fh,064h,058h,058h,064h,041h,042h,000h,000h,01Bh,027h,027h,01Bh,03Eh,03Ch
        db 000h,000h,03Fh,027h,027h,03Fh,03Eh,03Ch,000h,03Fh,040h,058h,058h,040h,041h,042h
        db 000h,03Fh,040h,058h,058h,040h,041h,042h,000h,000h,03Fh,027h,027h,03Fh,03Eh,03Ch
        db 000h,000h,018h,03Ch,03Ch,018h,03Ch,03Ch,000h,03Ch,066h,05Ah,05Ah,066h,042h,042h
        db 000h,03Ch,066h,05Ah,05Ah,066h,042h,042h,000h,000h,018h,024h,024h,018h,03Ch,03Ch
        db 000h,000h,03Ch,024h,024h,03Ch,03Ch,03Ch,000h,03Ch,042h,05Ah,05Ah,042h,042h,042h
        db 000h,03Ch,042h,05Ah,05Ah,042h,042h,042h,000h,000h,03Ch,024h,024h,03Ch,03Ch,03Ch
        db 000h,000h,0D8h,0FCh,0FCh,0D8h,07Ch,03Ch,000h,0FCh,026h,01Ah,01Ah,026h,082h,042h
        db 000h,0FCh,026h,01Ah,01Ah,026h,082h,042h,000h,000h,0D8h,0E4h,0E4h,0D8h,07Ch,03Ch
        db 000h,000h,0FCh,0E4h,0E4h,0FCh,07Ch,03Ch,000h,0FCh,002h,01Ah,01Ah,002h,082h,042h
        db 000h,0FCh,002h,01Ah,01Ah,002h,082h,042h,000h,000h,0FCh,0E4h,0E4h,0FCh,07Ch,03Ch
        db 03Ch,07Ch,0D8h,0FCh,0FCh,0D8h,000h,000h,042h,082h,026h,01Ah,01Ah,026h,0FCh,000h
        db 042h,082h,026h,01Ah,01Ah,026h,0FCh,000h,03Ch,07Ch,0D8h,0E4h,0E4h,0D8h,000h,000h
        db 03Ch,07Ch,0FCh,0E4h,0E4h,0FCh,000h,000h,042h,082h,002h,01Ah,01Ah,002h,0FCh,000h
        db 042h,082h,002h,01Ah,01Ah,002h,0FCh,000h,03Ch,07Ch,0FCh,0E4h,0E4h,0FCh,000h,000h
        db 000h,000h,0DBh,0FFh,0FFh,0DBh,000h,000h,000h,0FFh,024h,018h,018h,024h,0FFh,000h
        db 000h,0FFh,024h,018h,018h,024h,0FFh,000h,000h,000h,0DBh,0E7h,0E7h,0DBh,000h,000h
        db 000h,000h,0FFh,0E7h,0E7h,0FFh,000h,000h,000h,0FFh,000h,018h,018h,000h,0FFh,000h
        db 000h,0FFh,000h,018h,018h,000h,0FFh,000h,000h,000h,0FFh,0E7h,0E7h,0FFh,000h,000h
        db 000h,000h,0D8h,0FCh,0FCh,0D8h,07Ch,03Ch,000h,0FCh,026h,01Ah,01Ah,026h,082h,042h
        db 000h,0FCh,026h,01Ah,01Ah,026h,082h,042h,000h,000h,0D8h,0E4h,0E4h,0D8h,07Ch,03Ch
        db 000h,000h,0FCh,0E4h,0E4h,0FCh,07Ch,03Ch,000h,0FCh,002h,01Ah,01Ah,002h,082h,042h
        db 000h,0FCh,002h,01Ah,01Ah,002h,082h,042h,000h,000h,0FCh,0E4h,0E4h,0FCh,07Ch,03Ch
        db 000h,000h,0D8h,0FCh,0FCh,0D8h,000h,000h,000h,0FCh,026h,01Ah,01Ah,026h,0FCh,000h
        db 000h,0FCh,026h,01Ah,01Ah,026h,0FCh,000h,000h,000h,0D8h,0E4h,0E4h,0D8h,000h,000h
        db 000h,000h,0FCh,0E4h,0E4h,0FCh,000h,000h,000h,0FCh,002h,01Ah,01Ah,002h,0FCh,000h
        db 000h,0FCh,002h,01Ah,01Ah,002h,0FCh,000h,000h,000h,0FCh,0E4h,0E4h,0FCh,000h,000h
        db 03Ch,03Ch,018h,03Ch,03Ch,018h,000h,000h,042h,042h,066h,05Ah,05Ah,066h,03Ch,000h
        db 042h,042h,066h,05Ah,05Ah,066h,03Ch,000h,03Ch,03Ch,018h,024h,024h,018h,000h,000h
        db 03Ch,03Ch,03Ch,024h,024h,03Ch,000h,000h,042h,042h,042h,05Ah,05Ah,042h,03Ch,000h
        db 042h,042h,042h,05Ah,05Ah,042h,03Ch,000h,03Ch,03Ch,03Ch,024h,024h,03Ch,000h,000h
        db 03Ch,03Eh,01Bh,03Fh,03Fh,01Bh,000h,000h,042h,041h,064h,058h,058h,064h,03Fh,000h
        db 042h,041h,064h,058h,058h,064h,03Fh,000h,03Ch,03Eh,01Bh,027h,027h,01Bh,000h,000h
        db 03Ch,03Eh,03Fh,027h,027h,03Fh,000h,000h,042h,041h,040h,058h,058h,040h,03Fh,000h
        db 042h,041h,040h,058h,058h,040h,03Fh,000h,03Ch,03Eh,03Fh,027h,027h,03Fh,000h,000h
        db 03Ch,03Ch,018h,03Ch,03Ch,018h,03Ch,03Ch,042h,042h,066h,05Ah,05Ah,066h,042h,042h
        db 042h,042h,066h,05Ah,05Ah,066h,042h,042h,03Ch,03Ch,018h,024h,024h,018h,03Ch,03Ch
        db 03Ch,03Ch,03Ch,024h,024h,03Ch,03Ch,03Ch,042h,042h,042h,05Ah,05Ah,042h,042h,042h
        db 042h,042h,042h,05Ah,05Ah,042h,042h,042h,03Ch,03Ch,03Ch,024h,024h,03Ch,03Ch,03Ch
        db 03Ch,07Ch,0D8h,0FCh,0FCh,0D8h,000h,000h,042h,082h,026h,01Ah,01Ah,026h,0FCh,000h
        db 042h,082h,026h,01Ah,01Ah,026h,0FCh,000h,03Ch,07Ch,0D8h,0E4h,0E4h,0D8h,000h,000h
        db 03Ch,07Ch,0FCh,0E4h,0E4h,0FCh,000h,000h,042h,082h,002h,01Ah,01Ah,002h,0FCh,000h
        db 042h,082h,002h,01Ah,01Ah,002h,0FCh,000h,03Ch,07Ch,0FCh,0E4h,0E4h,0FCh,000h,000h
        db 03Ch,03Eh,01Bh,03Fh,03Fh,01Bh,000h,000h,042h,041h,064h,058h,058h,064h,03Fh,000h
        db 042h,041h,064h,058h,058h,064h,03Fh,000h,03Ch,03Eh,01Bh,027h,027h,01Bh,000h,000h
        db 03Ch,03Eh,03Fh,027h,027h,03Fh,000h,000h,042h,041h,040h,058h,058h,040h,03Fh,000h
        db 042h,041h,040h,058h,058h,040h,03Fh,000h,03Ch,03Eh,03Fh,027h,027h,03Fh,000h,000h
        db 000h,000h,01Bh,03Fh,03Fh,01Bh,000h,000h,000h,03Fh,064h,058h,058h,064h,03Fh,000h
        db 000h,03Fh,064h,058h,058h,064h,03Fh,000h,000h,000h,01Bh,027h,027h,01Bh,000h,000h
        db 000h,000h,03Fh,027h,027h,03Fh,000h,000h,000h,03Fh,040h,058h,058h,040h,03Fh,000h
        db 000h,03Fh,040h,058h,058h,040h,03Fh,000h,000h,000h,03Fh,027h,027h,03Fh,000h,000h
        db 000h,000h,01Bh,03Fh,03Fh,01Bh,03Eh,03Ch,000h,03Fh,064h,058h,058h,064h,041h,042h
        db 000h,03Fh,064h,058h,058h,064h,041h,042h,000h,000h,01Bh,027h,027h,01Bh,03Eh,03Ch
        db 000h,000h,03Fh,027h,027h,03Fh,03Eh,03Ch,000h,03Fh,040h,058h,058h,040h,041h,042h
        db 000h,03Fh,040h,058h,058h,040h,041h,042h,000h,000h,03Fh,027h,027h,03Fh,03Eh,03Ch
        db 000h,000h,0DBh,0FFh,0FFh,0DBh,000h,000h,000h,0FFh,024h,018h,018h,024h,0FFh,000h
        db 000h,0FFh,024h,018h,018h,024h,0FFh,000h,000h,000h,0DBh,0E7h,0E7h,0DBh,000h,000h
        db 000h,000h,0FFh,0E7h,0E7h,0FFh,000h,000h,000h,0FFh,000h,018h,018h,000h,0FFh,000h
        db 000h,0FFh,000h,018h,018h,000h,0FFh,000h,000h,000h,0FFh,0E7h,0E7h,0FFh,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,018h,018h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DDh,0DDh,0DDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0F7h,0E7h,0F7h,0F7h,0F7h,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DDh,0FBh,0F7h,0EFh,0C1h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0C3h,0FDh,0E3h,0FDh,0FDh,0C3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0FBh,0F3h,0EBh,0DBh,0C1h,0FBh,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0C1h,0DFh,0C3h,0FDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DFh,0C3h,0DDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0C1h,0FDh,0FBh,0F7h,0EFh,0EFh,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 07Eh,080h,080h,080h,080h,080h,080h,000h,07Eh,0E3h,0DDh,0E3h,0DDh,0DDh,0E3h,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,080h,080h,080h,080h,080h,080h,000h
        db 000h,000h,014h,03Ch,000h,000h,000h,000h,000h,018h,000h,042h,07Eh,07Eh,07Eh,07Eh
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,008h,00Ch,008h,00Ch,000h,000h,000h,0F8h,0F0h,0F2h,0F2h,0F0h,0F8h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,03Ch,014h,000h,000h,07Eh,07Eh,07Eh,07Eh,042h,000h,018h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,010h,030h,010h,030h,000h,000h,000h,01Fh,00Fh,04Fh,04Fh,00Fh,01Fh,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,014h,03Ch,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,018h,000h,042h,07Eh,07Eh,07Eh,07Eh
        db 000h,000h,008h,00Ch,008h,00Ch,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,0F8h,0F0h,0F2h,0F2h,0F0h,0F8h,000h
        db 000h,000h,000h,000h,03Ch,014h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,07Eh,07Eh,07Eh,07Eh,042h,000h,018h,000h
        db 000h,000h,010h,030h,010h,030h,000h,000h,000h,000h,000h,000h,000h,000h,000h,000h
        db 000h,000h,000h,000h,000h,000h,000h,000h,000h,01Fh,00Fh,04Fh,04Fh,00Fh,01Fh,000h

; верх начального экрана (184 строк), сжатый
image:
        db 06Ah,000h,081h,00Fh,044h,008h,081h,00Fh,072h,000h,081h,0FFh,044h,000h,081h,0FFh
        db 072h,000h,081h,0FFh,009h,000h,082h,07Eh,07Ah,003h,07Eh,082h,07Ah,07Eh,00Dh,000h
        db 082h,07Eh,07Ah,003h,07Eh,082h,07Ah,07Eh,020h,000h,081h,0FFh,060h,000h,081h,07Eh
        db 005h,0E0h,081h,07Eh,00Bh,000h,081h,0FFh,044h,000h,081h,0FFh,024h,000h,086h,03Fh
        db 03Fh,0FFh,0FFh,0FCh,0FCh,006h,0FFh,084h,0FCh,0FCh,03Fh,03Fh,02Ch,000h,087h,0E6h
        db 0ECh,0F8h,0F0h,0F8h,0ECh,0E6h,00Bh,000h,081h,0FFh,009h,000h,005h,0D4h,082h,0FEh
        db 002h,00Dh,000h,081h,03Ch,004h,06Ch,082h,0FEh,0C6h,020h,000h,081h,0FFh,024h,000h
        db 082h,0FCh,0FCh,00Ah,03Fh,084h,00Fh,00Fh,0FCh,0FCh,02Ch,000h,081h,07Ch,005h,0E6h
        db 081h,07Ch,00Bh,000h,081h,0FFh,009h,000h,087h,0E6h,0EEh,0EEh,0FEh,0F6h,0E6h,0E6h
        db 00Dh,000h,003h,0E6h,084h,07Eh,006h,006h,0FCh,020h,000h,081h,0FFh,024h,000h,084h
        db 03Fh,03Fh,0FCh,0FCh,008h,0F3h,084h,0FCh,0FCh,03Fh,03Fh,02Ch,000h,084h,0FCh,0E6h
        db 0E6h,0FCh,003h,0E0h,00Bh,000h,081h,0FFh,009h,000h,082h,0FEh,0FEh,005h,038h,00Dh
        db 000h,087h,0E6h,0E6h,078h,038h,07Ch,0E6h,0E6h,020h,000h,081h,0FFh,024h,000h,084h
        db 0FCh,0FCh,00Fh,00Fh,008h,0F3h,084h,00Fh,00Fh,0FCh,0FCh,02Ch,000h,081h,07Ch,005h
        db 0E6h,081h,07Ch,00Bh,000h,081h,0FFh,044h,000h,081h,0FFh,024h,000h,086h,03Fh,03Fh
        db 0FFh,0FFh,0FCh,0FCh,006h,0FFh,084h,0FCh,0FCh,03Fh,03Fh,02Ch,000h,081h,07Eh,005h
        db 0E0h,081h,07Eh,00Bh,000h,081h,0FFh,009h,000h,081h,07Ch,005h,0E6h,081h,07Ch,00Dh
        db 000h,081h,07Eh,005h,0E0h,081h,07Eh,020h,000h,081h,0FFh,024h,000h,082h,0FCh,0FCh
        db 00Ah,03Fh,084h,00Fh,00Fh,0FCh,0FCh,02Ch,000h,082h,0FEh,0FEh,005h,038h,00Bh,000h
        db 081h,0FFh,009h,000h,082h,0FEh,0FEh,005h,038h,00Dh,000h,087h,0E6h,0ECh,0F8h,0F0h
        db 0F8h,0ECh,0E6h,020h,000h,081h,0FFh,060h,000h,003h,0E0h,084h,0FCh,0E6h,0E6h,0FCh
        db 00Bh,000h,081h,0FFh,01Dh,000h,087h,0FCh,0E6h,0E6h,0FCh,0E6h,0E6h,0FCh,020h,000h
        db 081h,0FFh,072h,000h,081h,0FFh,009h,000h,084h,0C6h,0EEh,0FEh,0D6h,003h,0C6h,00Dh
        db 000h,081h,07Ch,005h,0E6h,081h,07Ch,020h,000h,081h,0FFh,072h,000h,081h,0FFh,009h
        db 000h,087h,0E6h,0EEh,0EEh,0FEh,0F6h,0E6h,0E6h,00Dh,000h,087h,0FCh,00Eh,00Eh,03Ch
        db 00Eh,00Eh,0FCh,020h,000h,081h,0FFh,05Ch,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h
        db 000h,081h,0FFh,009h,000h,003h,0E6h,081h,0FEh,003h,0E6h,00Dh,000h,003h,0E0h,084h
        db 0FCh,0E6h,0E6h,0FCh,020h,000h,081h,0FFh,05Ch,000h,081h,0FFh,00Dh,000h,081h,0FFh
        db 007h,000h,081h,0FFh,044h,000h,081h,0FFh,05Ch,000h,081h,0F0h,00Dh,010h,081h,0F0h
        db 007h,000h,081h,0FFh,044h,000h,081h,0FFh,05Ch,000h,081h,00Fh,00Dh,008h,081h,00Fh
        db 007h,000h,081h,0FFh,044h,000h,081h,0FFh,05Ch,000h,081h,0FFh,00Dh,000h,081h,0FFh
        db 007h,000h,081h,0FFh,009h,000h,088h,07Eh,0E3h,0DDh,0FBh,0F7h,0EFh,0C1h,07Eh,021h
        db 000h,082h,008h,018h,003h,008h,081h,01Ch,00Ch,000h,081h,0FFh,044h,000h,086h,03Fh
        db 03Fh,0FCh,0FCh,0F3h,0F3h,004h,0FFh,086h,0FCh,0FCh,0F0h,0F0h,03Fh,03Fh,008h,000h
        db 081h,0F0h,00Dh,010h,081h,0F0h,007h,000h,081h,0FFh,044h,000h,081h,0FFh,044h,000h
        db 090h,0FCh,0FCh,00Fh,00Fh,0F3h,0F3h,0CFh,0CFh,03Fh,03Fh,0FFh,0FFh,003h,003h,0FCh
        db 0FCh,008h,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,031h,000h,081h
        db 07Eh,005h,0E0h,081h,07Eh,00Ch,000h,081h,0FFh,044h,000h,082h,03Fh,03Fh,016h,000h
        db 081h,0FFh,00Dh,000h,081h,0FFh,007h,000h,081h,0FFh,031h,000h,087h,0E0h,060h,060h
        db 07Ch,066h,066h,07Ch,00Ch,000h,081h,0FFh,044h,000h,082h,0FCh,0FCh,016h,000h,081h
        db 0F0h,00Dh,010h,081h,0F0h,007h,000h,081h,0FFh,031h,000h,087h,07Eh,0E0h,0E0h,0FCh
        db 0E0h,0E0h,07Eh,00Ch,000h,081h,0FFh,024h,000h,086h,03Fh,03Fh,0FFh,0FFh,0FCh,0FCh
        db 006h,0FFh,084h,0FCh,0FCh,03Fh,03Fh,010h,000h,086h,03Fh,03Fh,0FCh,0FCh,0F3h,0F3h
        db 004h,0FFh,086h,0FCh,0FCh,0F0h,0F0h,03Fh,03Fh,008h,000h,081h,00Fh,00Dh,008h,081h
        db 00Fh,007h,000h,081h,0FFh,031h,000h,081h,03Ch,004h,06Ch,082h,0FEh,0C6h,00Ch,000h
        db 081h,0FFh,024h,000h,082h,0FCh,0FCh,00Ah,03Fh,084h,00Fh,00Fh,0FCh,0FCh,010h,000h
        db 090h,0FCh,0FCh,00Fh,00Fh,0F3h,0F3h,0CFh,0CFh,03Fh,03Fh,0FFh,0FFh,003h,003h,0FCh
        db 0FCh,008h,000h,081h,0FFh,00Dh,000h,081h,0FFh,007h,000h,081h,0FFh,031h,000h,087h
        db 07Eh,0E0h,0E0h,0FCh,0E0h,0E0h,07Eh,00Ch,000h,081h,0FFh,05Ch,000h,081h,0F0h,00Dh
        db 010h,081h,0F0h,007h,000h,081h,0FFh,031h,000h,003h,0E6h,081h,0FEh,003h,0E6h,00Ch
        db 000h,081h,0FFh,05Ch,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,031h
        db 000h,081h,07Ch,005h,0E6h,081h,07Ch,00Ch,000h,081h,0FFh,05Ch,000h,081h,0FFh,00Dh
        db 000h,081h,0FFh,007h,000h,081h,0FFh,044h,000h,081h,0FFh,05Ch,000h,081h,0F0h,00Dh
        db 010h,081h,0F0h,007h,000h,081h,0FFh,044h,000h,081h,0FFh,072h,000h,081h,0FFh,044h
        db 000h,081h,0FFh,072h,000h,081h,0FFh,044h,000h,081h,0FFh,072h,000h,081h,0FFh,044h
        db 000h,081h,0FFh,072h,000h,081h,0F0h,044h,010h,081h,0F0h,008h,000h,000h,042h,000h
        db 004h,003h,07Fh,000h,033h,000h,008h,0FFh,07Fh,000h,01Fh,000h,082h,00Fh,00Fh,00Eh
        db 03Fh,00Ch,0FFh,052h,000h,088h,008h,010h,06Ch,0BEh,0FEh,0FEh,07Ch,028h,042h,000h
        db 00Ch,0FFh,00Eh,0FCh,082h,0F0h,0F0h,00Eh,000h,081h,07Eh,005h,0E0h,081h,07Eh,07Fh
        db 000h,008h,000h,00Ch,0FFh,01Eh,000h,087h,0E6h,0ECh,0F8h,0F0h,0F8h,0ECh,0E6h,03Dh
        db 000h,087h,07Eh,0E0h,0E0h,0FCh,0E0h,0E0h,07Eh,043h,000h,00Ch,0FFh,01Eh,000h,081h
        db 07Ch,005h,0E6h,081h,07Ch,03Dh,000h,081h,03Ch,004h,06Ch,082h,0FEh,0C6h,043h,000h
        db 00Ch,0FFh,00Eh,03Fh,082h,00Fh,00Fh,00Eh,000h,084h,0FCh,0E6h,0E6h,0FCh,003h,0E0h
        db 03Dh,000h,084h,07Ch,0E6h,0E6h,0FEh,003h,0E6h,043h,000h,082h,0F0h,0F0h,00Eh,0FCh
        db 00Ch,0FFh,00Eh,000h,081h,07Ch,005h,0E6h,081h,07Ch,07Fh,000h,018h,000h,00Ch,0FFh
        db 00Eh,000h,081h,07Eh,005h,0E0h,081h,07Eh,07Fh,000h,018h,000h,00Ch,0FFh,00Eh,000h
        db 082h,0FEh,0FEh,005h,038h,07Fh,000h,018h,000h,00Ch,0FFh,00Eh,000h,003h,0E0h,084h
        db 0FCh,0E6h,0E6h,0FCh,07Fh,000h,018h,000h,00Ch,0FFh,07Fh,000h,01Dh,000h,082h,00Fh
        db 00Fh,00Eh,03Fh,00Ch,0FFh,07Fh,000h,01Dh,000h,00Ch,0FFh,00Eh,0FCh,082h,0F0h,0F0h
        db 00Ah,000h,081h,00Fh,00Dh,008h,081h,00Fh,07Fh,000h,004h,000h,00Ch,0FFh,01Ah,000h
        db 081h,0FFh,00Dh,000h,081h,0FFh,07Fh,000h,004h,000h,00Ch,0FFh,01Ah,000h,081h,0F0h
        db 00Dh,010h,081h,0F0h,07Fh,000h,004h,000h,00Ch,0FFh,01Ah,000h,081h,00Fh,00Dh,008h
        db 081h,00Fh,07Fh,000h,004h,000h,00Ch,0FFh,01Ah,000h,081h,0FFh,00Dh,000h,081h,0FFh
        db 025h,000h,083h,07Eh,0F7h,0E7h,003h,0F7h,082h,0E3h,07Eh,00Dh,000h,082h,008h,018h
        db 003h,008h,081h,01Ch,069h,000h,081h,0F0h,00Dh,010h,081h,0F0h,07Fh,000h,008h,000h
        db 004h,003h,01Eh,000h,081h,00Fh,00Dh,008h,081h,00Fh,025h,000h,087h,0FCh,00Eh,00Eh
        db 07Eh,00Eh,00Eh,0FCh,00Dh,000h,081h,07Eh,005h,0E0h,081h,07Eh,053h,000h,084h,0FFh
        db 0FFh,0FCh,0FCh,006h,0FFh,084h,0FCh,0FCh,03Fh,03Fh,008h,000h,081h,0FFh,00Dh,000h
        db 081h,0FFh,025h,000h,082h,0FEh,0FEh,005h,038h,00Dh,000h,087h,0E0h,060h,060h,07Ch
        db 066h,066h,07Ch,053h,000h,00Ah,03Fh,084h,00Fh,00Fh,0FCh,0FCh,008h,000h,081h,0F0h
        db 00Dh,010h,081h,0F0h,025h,000h,081h,07Ch,005h,0E6h,081h,07Ch,00Dh,000h,087h,07Eh
        db 0E0h,0E0h,0FCh,0E0h,0E0h,07Eh,069h,000h,081h,00Fh,00Dh,008h,081h,00Fh,039h,000h
        db 081h,03Ch,004h,06Ch,082h,0FEh,0C6h,069h,000h,081h,0FFh,00Dh,000h,081h,0FFh,025h
        db 000h,084h,0C6h,0EEh,0FEh,0D6h,003h,0C6h,00Dh,000h,087h,07Eh,0E0h,0E0h,0FCh,0E0h
        db 0E0h,07Eh,069h,000h,081h,0F0h,00Dh,010h,081h,0F0h,025h,000h,087h,0E6h,0EEh,0EEh
        db 0FEh,0F6h,0E6h,0E6h,00Dh,000h,003h,0E6h,081h,0FEh,003h,0E6h,069h,000h,081h,00Fh
        db 00Dh,008h,081h,00Fh,025h,000h,003h,0E6h,081h,0FEh,003h,0E6h,00Dh,000h,081h,07Ch
        db 005h,0E6h,081h,07Ch,043h,000h,086h,003h,003h,03Ch,03Ch,0CFh,0CFh,004h,0FFh,084h
        db 03Fh,03Fh,00Ch,00Ch,018h,000h,081h,0FFh,00Dh,000h,081h,0FFh,025h,000h,084h,07Ch
        db 0E6h,0E6h,0FEh,003h,0E6h,055h,000h,086h,0C0h,0C0h,000h,000h,0F0h,0F0h,006h,0FCh
        db 084h,0F0h,0F0h,0C0h,0C0h,018h,000h,081h,0F0h,00Dh,010h,081h,0F0h,07Fh,000h,07Fh
        db 000h,07Fh,000h,07Fh,000h,07Fh,000h,07Fh,000h,03Bh,000h,000h,042h,000h,004h,003h
        db 024h,000h,081h,00Fh,044h,008h,081h,00Fh,048h,000h,082h,0FFh,0FFh,004h,000h,082h
        db 0FFh,0FFh,022h,000h,081h,0FFh,044h,000h,081h,0FFh,036h,000h,084h,00Fh,00Fh,030h
        db 030h,004h,033h,008h,030h,084h,0C0h,0C0h,00Ch,00Ch,004h,003h,084h,00Ch,00Ch,0FFh
        db 0FFh,020h,000h,081h,0FFh,044h,000h,081h,0FFh,036h,000h,084h,0FFh,0FFh,000h,000h
        db 004h,0C0h,084h,000h,000h,003h,003h,006h,00Ch,082h,03Ch,03Ch,004h,0CCh,084h,03Ch
        db 03Ch,0F0h,0F0h,00Eh,000h,081h,07Eh,005h,0E0h,081h,07Eh,00Bh,000h,081h,0FFh,044h
        db 000h,081h,0FFh,024h,000h,086h,03Fh,03Fh,0FFh,0FFh,0FCh,0FCh,006h,0FFh,08Ah,0FCh
        db 0FCh,03Fh,03Fh,000h,000h,0FFh,0FFh,00Ch,00Ch,004h,003h,084h,00Ch,00Ch,0FFh,0FFh
        db 01Eh,000h,087h,0E6h,0ECh,0F8h,0F0h,0F8h,0ECh,0E6h,00Bh,000h,081h,0FFh,044h,000h
        db 081h,0FFh,00Fh,000h,005h,0FFh,009h,0FEh,081h,07Eh,006h,000h,082h,0FCh,0FCh,00Ah
        db 03Fh,08Ah,00Fh,00Fh,0FCh,0FCh,000h,000h,0FFh,0FFh,030h,030h,004h,0C0h,084h,030h
        db 030h,0FFh,0FFh,01Eh,000h,081h,07Ch,005h,0E6h,081h,07Ch,00Bh,000h,081h,0FFh,044h
        db 000h,081h,0FFh,00Fh,000h,081h,0FCh,004h,0FEh,009h,03Eh,081h,01Eh,006h,000h,084h
        db 03Fh,03Fh,0FCh,0FCh,008h,0F3h,08Ah,0FCh,0FCh,03Fh,03Fh,000h,000h,0FFh,0FFh,000h
        db 000h,004h,003h,084h,000h,000h,0C0h,0C0h,006h,030h,082h,03Ch,03Ch,004h,033h,084h
        db 03Ch,03Ch,00Fh,00Fh,00Eh,000h,084h,0FCh,0E6h,0E6h,0FCh,003h,0E0h,00Bh,000h,081h
        db 0FFh,044h,000h,081h,0FFh,00Fh,000h,081h,0FCh,005h,0FEh,005h,0FFh,003h,0FEh,081h
        db 07Eh,006h,000h,084h,0FCh,0FCh,00Fh,00Fh,008h,0F3h,08Ah,00Fh,00Fh,0FCh,0FCh,000h
        db 000h,0F0h,0F0h,00Ch,00Ch,004h,0CCh,008h,00Ch,084h,003h,003h,030h,030h,004h,0C0h
        db 084h,030h,030h,0FFh,0FFh,00Eh,000h,081h,07Ch,005h,0E6h,081h,07Ch,00Bh,000h,081h
        db 0FFh,044h,000h,081h,0FFh,00Fh,000h,082h,03Ch,03Eh,007h,0FEh,082h,0BEh,0BEh,003h
        db 03Eh,081h,01Eh,006h,000h,086h,03Fh,03Fh,0FFh,0FFh,0FCh,0FCh,006h,0FFh,084h,0FCh
        db 0FCh,03Fh,03Fh,012h,000h,084h,0FFh,0FFh,000h,000h,004h,003h,084h,000h,000h,0FFh
        db 0FFh,00Eh,000h,081h,07Eh,005h,0E0h,081h,07Eh,00Bh,000h,081h,0FFh,044h,000h,081h
        db 0FFh,00Fh,000h,004h,0FFh,081h,07Fh,009h,00Fh,081h,007h,006h,000h,082h,0FCh,0FCh
        db 00Ah,03Fh,084h,00Fh,00Fh,0FCh,0FCh,012h,000h,084h,0FFh,0FFh,000h,000h,004h,0C0h
        db 084h,000h,000h,0FFh,0FFh,00Eh,000h,082h,0FEh,0FEh,005h,038h,00Bh,000h,081h,0FFh
        db 044h,000h,081h,0FFh,00Fh,000h,081h,0FCh,004h,0FEh,00Ah,0E0h,028h,000h,084h,0FFh
        db 0FFh,00Ch,00Ch,004h,003h,084h,00Ch,00Ch,0FFh,0FFh,00Eh,000h,003h,0E0h,084h,0FCh
        db 0E6h,0E6h,0FCh,00Bh,000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,083h,03Fh,03Fh
        db 0FFh,009h,0FEh,083h,07Fh,03Fh,01Fh,028h,000h,084h,0FFh,0FFh,030h,030h,004h,0C0h
        db 084h,030h,030h,0FFh,0FFh,020h,000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,083h
        db 0F0h,0F8h,0FCh,009h,03Eh,083h,0FEh,0F8h,0F8h,018h,000h,084h,00Fh,00Fh,03Ch,03Ch
        db 004h,033h,082h,03Ch,03Ch,006h,030h,084h,0C0h,0C0h,000h,000h,004h,003h,084h,000h
        db 000h,0FFh,0FFh,020h,000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,081h,0FCh,005h
        db 0FEh,003h,0FFh,005h,0FEh,081h,07Eh,018h,000h,084h,0FFh,0FFh,030h,030h,004h,0C0h
        db 084h,030h,030h,003h,003h,008h,00Ch,004h,0CCh,084h,00Ch,00Ch,0F0h,0F0h,00Ah,000h
        db 081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h
        db 081h,03Ch,005h,03Eh,003h,0FEh,005h,03Eh,081h,01Eh,018h,000h,084h,0FFh,0FFh,000h
        db 000h,004h,003h,084h,000h,000h,0FFh,0FFh,01Ah,000h,081h,0FFh,00Dh,000h,081h,0FFh
        db 007h,000h,081h,0FFh,044h,000h,081h,0FFh,015h,000h,083h,03Fh,03Fh,01Fh,01Eh,000h
        db 084h,0FFh,0FFh,000h,000h,004h,0C0h,084h,000h,000h,0FFh,0FFh,01Ah,000h,081h,0F0h
        db 00Dh,010h,081h,0F0h,007h,000h,081h,0FFh,044h,000h,081h,0FFh,015h,000h,083h,0F0h
        db 0F8h,0F8h,01Eh,000h,084h,0FFh,0FFh,00Ch,00Ch,004h,003h,084h,00Ch,00Ch,0FFh,0FFh
        db 01Ah,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,044h,000h,081h,0FFh
        db 00Fh,000h,083h,03Fh,03Fh,0FFh,009h,0FEh,083h,07Fh,03Fh,01Fh,018h,000h,084h,0FFh
        db 0FFh,030h,030h,004h,0C0h,084h,030h,030h,0FFh,0FFh,01Ah,000h,081h,0FFh,00Dh,000h
        db 081h,0FFh,007h,000h,081h,0FFh,009h,000h,088h,07Eh,0E3h,0DDh,0FBh,0F7h,0EFh,0C1h
        db 07Eh,033h,000h,081h,0FFh,00Fh,000h,083h,0FCh,0FEh,0FEh,009h,000h,083h,0FCh,0FEh
        db 0FEh,018h,000h,00Ch,0FFh,088h,000h,000h,03Fh,03Fh,0FCh,0FCh,0F3h,0F3h,004h,0FFh
        db 086h,0FCh,0FCh,0F0h,0F0h,03Fh,03Fh,008h,000h,081h,0F0h,00Dh,010h,081h,0F0h,007h
        db 000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,083h,03Fh,03Fh,0FFh,003h,0FEh,003h
        db 0FFh,005h,0FEh,081h,07Eh,018h,000h,084h,0C0h,0C0h,000h,000h,004h,00Ch,096h,000h
        db 000h,0C0h,0C0h,000h,000h,0FCh,0FCh,00Fh,00Fh,0F3h,0F3h,0CFh,0CFh,03Fh,03Fh,0FFh
        db 0FFh,003h,003h,0FCh,0FCh,008h,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h
        db 0FFh,044h,000h,081h,0FFh,00Fh,000h,083h,0F0h,0F8h,0FCh,003h,03Eh,003h,0FEh,005h
        db 03Eh,081h,01Eh,026h,000h,082h,03Fh,03Fh,016h,000h,081h,0FFh,00Dh,000h,081h,0FFh
        db 007h,000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,005h,0FFh,009h,0FEh,081h,07Eh
        db 026h,000h,082h,0FCh,0FCh,016h,000h,081h,0F0h,00Dh,010h,081h,0F0h,007h,000h,081h
        db 0FFh,044h,000h,081h,0FFh,00Fh,000h,081h,0FCh,004h,0FEh,009h,03Eh,081h,01Eh,006h
        db 000h,086h,03Fh,03Fh,0FFh,0FFh,0FCh,0FCh,006h,0FFh,084h,0FCh,0FCh,03Fh,03Fh,010h
        db 000h,086h,03Fh,03Fh,0FCh,0FCh,0F3h,0F3h,004h,0FFh,086h,0FCh,0FCh,0F0h,0F0h,03Fh
        db 03Fh,008h,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,044h,000h,081h
        db 0FFh,00Bh,000h,087h,00Ch,00Eh,006h,000h,03Fh,03Fh,0FFh,003h,0FEh,003h,0FFh,003h
        db 0FEh,083h,07Fh,03Fh,01Fh,006h,000h,082h,0FCh,0FCh,00Ah,03Fh,084h,00Fh,00Fh,0FCh
        db 0FCh,010h,000h,090h,0FCh,0FCh,00Fh,00Fh,0F3h,0F3h,0CFh,0CFh,03Fh,03Fh,0FFh,0FFh
        db 003h,003h,0FCh,0FCh,008h,000h,081h,0FFh,00Dh,000h,081h,0FFh,007h,000h,081h,0FFh
        db 044h,000h,081h,0FFh,00Bh,000h,087h,0C0h,0E0h,060h,000h,0FCh,0FEh,0FEh,003h,000h
        db 083h,0F0h,0F8h,0F8h,003h,000h,083h,0FCh,0FEh,0FEh,03Eh,000h,081h,0F0h,00Dh,010h
        db 081h,0F0h,007h,000h,081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,003h,0FFh,003h,0FEh
        db 003h,0FFh,005h,0FEh,081h,07Eh,03Eh,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h
        db 081h,0FFh,044h,000h,081h,0FFh,00Fh,000h,083h,0F0h,0F8h,0FCh,003h,03Eh,083h,0FEh
        db 0F8h,0F8h,044h,000h,081h,0FFh,00Dh,000h,081h,0FFh,007h,000h,081h,0FFh,044h,000h
        db 081h,0FFh,05Ch,000h,081h,0F0h,00Dh,010h,081h,0F0h,007h,000h,081h,0FFh,044h,000h
        db 081h,0FFh,072h,000h,081h,0FFh,044h,000h,081h,0FFh,072h,000h,081h,0FFh,044h,000h
        db 081h,0FFh,072h,000h,081h,0FFh,044h,000h,081h,0FFh,072h,000h,081h,0F0h,044h,010h
        db 081h,0F0h,008h,000h,000h,06Ah,000h,081h,00Fh,044h,008h,081h,00Fh,04Ah,000h,004h
        db 0FFh,024h,000h,081h,0FFh,044h,000h,081h,0FFh,038h,000h,082h,00Fh,00Fh,004h,00Ch
        db 008h,00Fh,084h,03Fh,03Fh,0F3h,0F3h,004h,0FFh,082h,0F3h,0F3h,022h,000h,081h,0FFh
        db 01Dh,000h,082h,07Eh,07Ah,003h,07Eh,082h,07Ah,07Eh,00Dh,000h,084h,008h,010h,000h
        db 040h,00Fh,000h,081h,0FFh,038h,000h,082h,0FFh,0FFh,004h,03Fh,084h,0FFh,0FFh,0FCh
        db 0FCh,006h,0F0h,082h,0C0h,0C0h,004h,0F0h,082h,0C0h,0C0h,010h,000h,081h,07Eh,005h
        db 0E0h,081h,07Eh,00Bh,000h,081h,0FFh,044h,000h,081h,0FFh,024h,000h,082h,03Fh,03Fh
        db 012h,000h,082h,0F3h,0F3h,004h,0FFh,082h,0F3h,0F3h,020h,000h,087h,0E6h,0ECh,0F8h
        db 0F0h,0F8h,0ECh,0E6h,00Bh,000h,081h,0FFh,01Dh,000h,081h,03Ch,004h,06Ch,082h,0FEh
        db 0C6h,020h,000h,081h,0FFh,013h,000h,081h,003h,009h,002h,081h,07Eh,006h,000h,082h
        db 0FCh,0FCh,012h,000h,082h,0CFh,0CFh,004h,0FFh,082h,0CFh,0CFh,020h,000h,081h,07Ch
        db 005h,0E6h,081h,07Ch,00Bh,000h,081h,0FFh,01Dh,000h,003h,0E6h,084h,07Eh,006h,006h
        db 0FCh,020h,000h,081h,0FFh,010h,000h,003h,002h,081h,0C2h,009h,002h,081h,01Eh,006h
        db 000h,082h,03Fh,03Fh,012h,000h,082h,0FFh,0FFh,004h,0FCh,084h,0FFh,0FFh,03Fh,03Fh
        db 006h,00Fh,082h,003h,003h,004h,00Fh,082h,003h,003h,010h,000h,084h,0FCh,0E6h,0E6h
        db 0FCh,003h,0E0h,00Bh,000h,081h,0FFh,01Dh,000h,087h,0E6h,0E6h,078h,038h,07Ch,0E6h
        db 0E6h,020h,000h,081h,0FFh,010h,000h,005h,002h,004h,000h,081h,003h,003h,002h,081h
        db 07Eh,006h,000h,082h,0FCh,0FCh,012h,000h,082h,0F0h,0F0h,004h,030h,008h,0F0h,084h
        db 0FCh,0FCh,0CFh,0CFh,004h,0FFh,082h,0CFh,0CFh,010h,000h,081h,07Ch,005h,0E6h,081h
        db 07Ch,00Bh,000h,081h,0FFh,044h,000h,081h,0FFh,010h,000h,007h,002h,083h,0C2h,082h
        db 082h,003h,002h,081h,01Eh,006h,000h,082h,03Fh,03Fh,022h,000h,082h,0FFh,0FFh,004h
        db 0FCh,082h,0FFh,0FFh,010h,000h,081h,07Eh,005h,0E0h,081h,07Eh,00Bh,000h,081h,0FFh
        db 01Dh,000h,081h,07Eh,005h,0E0h,081h,07Eh,020h,000h,081h,0FFh,013h,000h,081h,070h
        db 009h,000h,081h,007h,006h,000h,082h,0FCh,0FCh,022h,000h,082h,0FFh,0FFh,004h,03Fh
        db 082h,0FFh,0FFh,010h,000h,082h,0FEh,0FEh,005h,038h,00Bh,000h,081h,0FFh,01Dh,000h
        db 087h,0E6h,0ECh,0F8h,0F0h,0F8h,0ECh,0E6h,020h,000h,081h,0FFh,010h,000h,003h,002h
        db 081h,03Eh,009h,020h,081h,0E0h,02Ah,000h,082h,0F3h,0F3h,004h,0FFh,082h,0F3h,0F3h
        db 010h,000h,003h,0E0h,084h,0FCh,0E6h,0E6h,0FCh,00Bh,000h,081h,0FFh,01Dh,000h,087h
        db 0FCh,0E6h,0E6h,0FCh,0E6h,0E6h,0FCh,020h,000h,081h,0FFh,011h,000h,081h,003h,009h
        db 002h,083h,040h,000h,01Fh,02Ah,000h,082h,0CFh,0CFh,004h,0FFh,082h,0CFh,0CFh,022h
        db 000h,081h,0FFh,01Dh,000h,081h,07Ch,005h,0E6h,081h,07Ch,020h,000h,081h,0FFh,010h
        db 000h,082h,008h,0C0h,009h,002h,083h,00Eh,008h,0F8h,01Ah,000h,082h,003h,003h,004h
        db 00Fh,082h,003h,003h,006h,00Fh,084h,03Fh,03Fh,0FFh,0FFh,004h,0FCh,082h,0FFh,0FFh
        db 022h,000h,081h,0FFh,01Dh,000h,087h,0FCh,00Eh,00Eh,03Ch,00Eh,00Eh,0FCh,020h,000h
        db 081h,0FFh,010h,000h,005h,002h,083h,000h,000h,003h,005h,002h,081h,07Eh,01Ah,000h
        db 082h,0CFh,0CFh,004h,0FFh,084h,0CFh,0CFh,0FCh,0FCh,008h,0F0h,004h,030h,082h,0F0h
        db 0F0h,00Ch,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,01Dh,000h,003h
        db 0E0h,084h,0FCh,0E6h,0E6h,0FCh,020h,000h,081h,0FFh,010h,000h,007h,002h,081h,0C2h
        db 005h,002h,081h,01Eh,01Ah,000h,082h,0FFh,0FFh,004h,0FCh,082h,0FFh,0FFh,01Ch,000h
        db 081h,0FFh,003h,000h,082h,038h,078h,004h,038h,081h,07Ch,003h,000h,081h,0FFh,007h
        db 000h,081h,0FFh,044h,000h,081h,0FFh,017h,000h,081h,01Fh,020h,000h,082h,0FFh,0FFh
        db 004h,03Fh,082h,0FFh,0FFh,01Ch,000h,081h,0F0h,00Dh,010h,081h,0F0h,007h,000h,081h
        db 0FFh,044h,000h,081h,0FFh,016h,000h,082h,008h,0F8h,020h,000h,082h,0F3h,0F3h,004h
        db 0FFh,082h,0F3h,0F3h,01Ch,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh
        db 044h,000h,081h,0FFh,011h,000h,081h,003h,009h,002h,083h,040h,000h,01Fh,01Ah,000h
        db 082h,0CFh,0CFh,004h,0FFh,082h,0CFh,0CFh,01Ch,000h,081h,0FFh,003h,000h,087h,0FCh
        db 00Eh,00Eh,07Ch,0E0h,0E0h,0FEh,003h,000h,081h,0FFh,007h,000h,081h,0FFh,044h,000h
        db 081h,0FFh,010h,000h,082h,002h,0FEh,00Ah,000h,082h,002h,0FEh,026h,000h,082h,03Fh
        db 03Fh,016h,000h,081h,0F0h,00Dh,010h,081h,0F0h,007h,000h,081h,0FFh,044h,000h,081h
        db 0FFh,011h,000h,081h,003h,003h,002h,083h,000h,000h,003h,005h,002h,081h,07Eh,01Ah
        db 000h,088h,0C0h,0C0h,0F0h,0F0h,0C0h,0C0h,0F0h,0F0h,004h,000h,082h,0FCh,0FCh,016h
        db 000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,009h,000h,084h,0C6h,0EEh
        db 0FEh,0D6h,003h,0C6h,034h,000h,081h,0FFh,010h,000h,082h,008h,0C0h,005h,002h,081h
        db 0C2h,005h,002h,081h,01Eh,026h,000h,082h,03Fh,03Fh,016h,000h,081h,0FFh,003h,000h
        db 087h,0FCh,00Eh,00Eh,03Ch,00Eh,00Eh,0FCh,003h,000h,081h,0FFh,007h,000h,081h,0FFh
        db 009h,000h,087h,0E6h,0EEh,0EEh,0FEh,0F6h,0E6h,0E6h,034h,000h,081h,0FFh,013h,000h
        db 081h,003h,009h,002h,081h,07Eh,026h,000h,082h,0FCh,0FCh,016h,000h,081h,0F0h,00Dh
        db 010h,081h,0F0h,007h,000h,081h,0FFh,009h,000h,003h,0E6h,081h,0FEh,003h,0E6h,034h
        db 000h,081h,0FFh,010h,000h,003h,002h,081h,0C2h,009h,002h,081h,01Eh,006h,000h,082h
        db 03Fh,03Fh,01Eh,000h,082h,03Fh,03Fh,016h,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h
        db 000h,081h,0FFh,044h,000h,081h,0FFh,00Ch,000h,082h,002h,006h,003h,000h,081h,003h
        db 003h,002h,083h,000h,000h,003h,003h,002h,083h,040h,000h,01Fh,006h,000h,082h,0FCh
        db 0FCh,01Eh,000h,082h,0FCh,0FCh,016h,000h,081h,0FFh,003h,000h,003h,0E6h,081h,0FEh
        db 003h,00Eh,003h,000h,081h,0FFh,007h,000h,081h,0FFh,009h,000h,084h,0FCh,0E6h,0E6h
        db 0FCh,003h,0E0h,034h,000h,081h,0FFh,00Ch,000h,086h,020h,060h,000h,000h,002h,0FEh
        db 004h,000h,082h,008h,0F8h,004h,000h,082h,002h,0FEh,03Eh,000h,081h,0F0h,00Dh,010h
        db 081h,0F0h,007h,000h,081h,0FFh,009h,000h,087h,07Eh,0E6h,0E6h,07Eh,066h,0E6h,0E6h
        db 034h,000h,081h,0FFh,011h,000h,081h,003h,003h,002h,083h,000h,000h,003h,005h,002h
        db 081h,07Eh,03Eh,000h,081h,00Fh,00Dh,008h,081h,00Fh,007h,000h,081h,0FFh,009h,000h
        db 081h,03Ch,004h,06Ch,082h,0FEh,0C6h,034h,000h,081h,0FFh,010h,000h,082h,008h,0C0h
        db 003h,002h,083h,00Eh,008h,0F8h,01Eh,000h,086h,003h,003h,000h,000h,030h,030h,020h
        db 000h,081h,0FFh,003h,000h,083h,0FEh,0E0h,0FCh,003h,00Eh,081h,0FCh,003h,000h,081h
        db 0FFh,007h,000h,081h,0FFh,009h,000h,081h,07Ch,005h,0E6h,081h,07Ch,034h,000h,081h
        db 0FFh,034h,000h,082h,0C0h,0C0h,026h,000h,081h,0F0h,00Dh,010h,081h,0F0h,007h,000h
        db 081h,0FFh,009h,000h,084h,0C6h,0EEh,0FEh,0D6h,003h,0C6h,034h,000h,081h,0FFh,072h
        db 000h,081h,0FFh,044h,000h,081h,0FFh,072h,000h,081h,0FFh,044h,000h,081h,0FFh,072h
        db 000h,081h,0FFh,044h,000h,081h,0FFh,072h,000h,081h,0F0h,044h,010h,081h,0F0h,008h
        db 000h,000h
