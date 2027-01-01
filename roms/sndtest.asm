.project sndtest.rom    ; формат pretty-8080
        .tape v06c-rom

; =====================================================================
;  Тест звука Вектора-06Ц: КР580ВИ53 и AY-3-8910
;
;  1..7   - выбор теста (повторное нажатие начинает тест заново)
;  ТАБ    - ВИ53 -> AY -> оба вместе
;  ПРОБЕЛ - пауза
;  <- ->  - перенести звук в соседний канал (у AY это стереопозиция).
;           Многоголосые тесты 5 и 6 сдвигаются по кругу целиком.
;  A B C  - выключить / включить выходной канал
;
;  Оба чипа играют одни и те же ноты из общих таблиц.
;  Канал A = счётчик 0 ВИ53 = тон A AY, и так далее.
; =====================================================================

; --- Порты ---
PPI_CTRL  equ 00h               ; 8Ah - клавиатура, 88h - обычный режим
PPI_DATA  equ 02h               ; ряды клавиатуры / бордюр
PPI_GRP   equ 03h               ; выбор группы клавиш / прокрутка
VI53_CW   equ 08h               ; управляющее слово
VI53_CH2  equ 09h
VI53_CH1  equ 0Ah
VI53_CH0  equ 0Bh
PAL_PORT  equ 0Ch
QUASI_DIS equ 10h
AY_DATA   equ 14h
AY_REG    equ 15h

CHIP_VI   equ 1                 ; биты переменной chip
CHIP_AY   equ 2
NOENV     equ 0FFh              ; шаг без огибающей
ENVPER    equ 0D5Ah             ; период огибающей AY, один спад ~0.5 с
T_SWEEP   equ 3                 ; номера тестов (с нуля)
T_AYONLY  equ 6
NTESTS    equ 7

        .org 0100h
start:
        di
        lxi sp, 08000h
        mvi a, 0C3h
        sta 0000h
        sta 0038h
        lxi h, start
        shld 0001h
        lxi h, irq7
        shld 0039h
        mvi a, 88h
        out PPI_CTRL
        xra a
        out QUASI_DIS

        ; ВИ53: режим 3 задаём один раз. Пока делитель не записан - тишина.
        mvi a, 36h
        out VI53_CW
        mvi a, 76h
        out VI53_CW
        mvi a, 0B6h
        out VI53_CW

        call ay_init

        ; очистить все четыре плоскости 8000h..FFFFh
        lxi h, 08000h
cls:    mvi m, 0
        inx h
        mov a, h
        ora l
        jnz cls

        ; палитру пишем сразу после прерывания, пока луч на бордюре
        mvi a, 0C9h             ; временно RET вместо обработчика
        sta 0038h
        ei
        hlt
        di
        call set_palette
        mvi a, 0C3h
        sta 0038h

        call draw_static
        call restart_test
        ei

main:
        hlt
        ; сразу после прерывания луч ещё на бордюре
        call scan_keys
        call handle_keys
        lda paused
        ora a
        cz sequencer
        call build_output
        call route
        call apply_mute
        lxi h, dirty_menu
        mov a, m
        ora a
        jz main_notes
        mvi m, 0
        call draw_menu
main_notes:
        lxi h, dirty_notes
        mov a, m
        ora a
        jz main
        mvi m, 0
        call draw_notes
        jmp main

; =====================================================================
;  Прерывание 50 Гц: только вывод готовых значений в чипы.
;  Всё остальное делает основной цикл, заранее для следующего кадра.
; =====================================================================
irq7:
        push psw
        push b
        push d
        push h
        call vi_flush
        call ay_flush
        pop h
        pop d
        pop b
        pop psw
        ei
        ret

; =====================================================================
;  Клавиатура (1 = нажата)
; =====================================================================
scan_keys:
        mvi a, 8Ah
        out PPI_CTRL
        mvi a, 0FEh             ; бит 0 = ТАБ
        out PPI_GRP
        in PPI_DATA
        cma
        sta key_tab
        mvi a, 0FBh             ; биты 0..7 = клавиши 0..7
        out PPI_GRP
        in PPI_DATA
        cma
        sta key_num
        mvi a, 0EFh             ; биты 1..3 = A, B, C
        out PPI_GRP
        in PPI_DATA
        cma
        sta key_abc
        mvi a, 7Fh              ; бит 7 = ПРОБЕЛ
        out PPI_GRP
        in PPI_DATA
        cma
        sta key_spc
        mvi a, 88h
        out PPI_CTRL
        xra a
        out PPI_DATA            ; бордюр 0, режим 256
        mvi a, 0FFh
        out PPI_GRP             ; прокрутка на место
        ret

; A = нажатые сейчас, HL -> прошлое состояние. Выход: A = только что нажатые
edges:
        mov b, a
        mov a, m
        cma
        ana b
        mov m, b
        ret

handle_keys:
        lda key_tab
        ani 50h                 ; бит 4 = <-, бит 6 = ->
        lxi h, prev_arr
        call edges
        jz hk_abc
        ani 40h
        mvi b, 1                ; вправо: +1
        jnz hk_move
        mvi b, 2                ; влево: +2 по модулю 3
hk_move:
        lda out_ch
        add b
        cpi 3
        jc hk_out
        sui 3
hk_out:
        sta out_ch
        mvi a, 1
        sta dirty_menu
hk_abc:
        lda key_abc
        ani 0Eh                 ; биты 1..3 = A, B, C
        lxi h, prev_abc
        call edges
        jz hk_tab
        lxi h, ch_on
        xra m
        mov m, a
        mvi a, 1
        sta dirty_menu
hk_tab:
        lda key_tab
        ani 01h
        lxi h, prev_tab
        call edges
        jz hk_space
        lda chip                ; 1 -> 2 -> 3 -> 1
        inr a
        cpi 4
        jc hk_chip
        mvi a, CHIP_VI
hk_chip:
        sta chip
        mvi a, 1
        sta dirty_menu
hk_space:
        lda key_spc
        ani 80h
        lxi h, prev_spc
        call edges
        jz hk_digits
        lda paused
        xri 1
        sta paused
        mvi a, 1
        sta dirty_menu
hk_digits:
        lda key_num
        ani 0FEh                ; клавиши 1..7
        lxi h, prev_num
        call edges
        rz
        rar                     ; бит 0 (клавиша "0") пропускаем
        mvi c, 0
hk_bit: rar
        jc hk_found
        inr c
        jmp hk_bit
hk_found:
        mov a, c
        sta test
        xra a
        sta paused
        ; дальше restart_test

restart_test:
        lda test
        add a
        mov e, a
        mvi d, 0
        lxi h, test_tbl
        dad d
        mov e, m
        inx h
        mov d, m
        xchg
        shld seq_start
        shld seq_ptr
        xra a
        sta seq_left
        sta sweep_pos
        sta sweep_dir
        sta cur_noise
        sta env_trig
        lxi h, 0
        shld src_vi
        shld src_vi+2
        shld src_vi+4
        shld src_ay
        shld src_ay+2
        shld src_ay+4
        shld cur_note
        sta cur_note+2
        mvi a, NOENV
        sta cur_env
        mvi a, 15
        sta cur_vol
        mvi a, 1
        sta dirty_menu
        sta dirty_notes
        ret

; =====================================================================
;  Секвенсор. Шаг таблицы, 7 байт:
;  кадры, нота A, нота B, нота C, громкость AY, шум AY, огибающая AY
;  кадры = 0 - конец, повторить сначала
; =====================================================================
sequencer:
        lda test
        cpi T_SWEEP
        jz sweep
        lda seq_left
        ora a
        jnz seq_count
        lhld seq_ptr
        mov a, m
        ora a
        jnz seq_load
        lhld seq_start
        mov a, m
seq_load:
        sta seq_left
        inx h
        lxi d, cur_note
        mvi b, 6                ; 3 ноты, громкость, шум, огибающая
seq_copy:
        mov a, m
        stax d
        inx h
        inx d
        dcr b
        jnz seq_copy
        shld seq_ptr

        lda cur_env
        cpi NOENV
        jz seq_notes
        mvi a, 1
        sta env_trig
seq_notes:
        lxi h, cur_note
        lxi d, src_vi
        lxi b, note_vi
        call notes_to_div
        lxi h, cur_note
        lxi d, src_ay
        lxi b, note_ay
        call notes_to_div
        mvi a, 1
        sta dirty_notes
seq_count:
        lxi h, seq_left
        dcr m
        ret

; HL -> 3 номера нот, DE -> куда писать 3 делителя, BC -> таблица
notes_to_div:
        mvi a, 3
ntd_loop:
        push psw
        push h
        mov l, m
        mvi h, 0
        dad h
        dad b
        mov a, m
        stax d
        inx d
        inx h
        mov a, m
        stax d
        inx d
        pop h
        inx h
        pop psw
        dcr a
        jnz ntd_loop
        ret

; --- глиссандо A2..A6 и обратно по четвертьтонам ---
sweep:
        lda sweep_dir
        ora a
        lda sweep_pos
        jnz sw_down
        inr a
        cpi SWEEP_LEN-1
        jc sw_set
        mvi a, 1
        sta sweep_dir
        sta dirty_notes
        mvi a, SWEEP_LEN-1
        jmp sw_set
sw_down:
        dcr a
        jnz sw_set
        sta sweep_dir           ; A = 0
        inr a
        sta dirty_notes
        dcr a
sw_set:
        sta sweep_pos
        mov l, a
        mvi h, 0
        dad h
        dad h                   ; *4: слово ВИ53, слово AY
        lxi d, sweep_tbl
        dad d
        mov e, m
        inx h
        mov d, m
        inx h
        xchg
        shld src_vi
        xchg
        mov e, m
        inx h
        mov d, m
        xchg
        shld src_ay
        ret

; =====================================================================
;  Что должно звучать в следующем кадре
; =====================================================================
build_output:
        ; --- ВИ53 ---
        lxi h, 0
        shld vi_want
        shld vi_want+2
        shld vi_want+4
        shld ay_shadow+8           ; R8, R9 = 0
        xra a
        sta ay_shadow+10
        mvi a, 3Fh
        sta ay_shadow+7
        lda paused
        ora a
        rnz
        lda test
        cpi T_AYONLY
        jz bo_ay
        lda chip
        ani CHIP_VI
        jz bo_ay_sel
        lhld src_vi
        shld vi_want
        lhld src_vi+2
        shld vi_want+2
        lhld src_vi+4
        shld vi_want+4
bo_ay_sel:
        lda chip
        ani CHIP_AY
        rz
bo_ay:
        lhld src_ay
        shld ay_shadow
        lhld src_ay+2
        shld ay_shadow+2
        lhld src_ay+4
        shld ay_shadow+4
        lda cur_noise
        sta ay_shadow+6

        ; микшер и громкости: 0 в делителе = канал молчит
        lda cur_vol
        mov b, a
        mvi c, 3Fh
        lhld src_ay
        mov a, h
        ora l
        jz bo_b
        mvi a, 0FEh             ; разрешить тон A
        ana c
        mov c, a
        mov a, b
        sta ay_shadow+8
bo_b:   lhld src_ay+2
        mov a, h
        ora l
        jz bo_c
        mvi a, 0FDh
        ana c
        mov c, a
        mov a, b
        sta ay_shadow+9
bo_c:   lhld src_ay+4
        mov a, h
        ora l
        jz bo_noise
        mvi a, 0FBh
        ana c
        mov c, a
        mov a, b
        sta ay_shadow+10
bo_noise:
        lda cur_noise
        ora a
        jz bo_env
        mvi a, 0F7h             ; шум в канал A
        ana c
        mov c, a
        mov a, b
        sta ay_shadow+8
bo_env:
        lda cur_env
        cpi NOENV
        jz bo_done
        sta ay_shadow+13
        mvi a, 10h              ; канал A от генератора огибающей
        sta ay_shadow+8
bo_done:
        mov a, c
        sta ay_shadow+7
        ret

; заглушить выключенные каналы в готовом кадре
apply_mute:
        lda ch_on
        rar                     ; бит 0 не используется
        rar                     ; CY = канал A
        jc am_b
        lxi h, 0
        shld vi_want
        push psw
        xra a
        sta ay_shadow+8
        pop psw
am_b:   rar
        jc am_c
        lxi h, 0
        shld vi_want+2
        push psw
        xra a
        sta ay_shadow+9
        pop psw
am_c:   rar
        rc
        lxi h, 0
        shld vi_want+4
        xra a
        sta ay_shadow+10
        ret

; повернуть готовый кадр: A->B->C->A, out_ch раз
route:
        lda out_ch
        ora a
        rz
        mov c, a
rt_loop:
        lxi h, vi_want
        call rot_words
        lxi h, ay_shadow        ; делители тонов AY
        call rot_words
        lxi h, ay_shadow+8      ; громкости (и признак огибающей)
        mov d, m
        inx h
        mov e, m
        inx h
        mov a, m                ; C -> A
        mov m, e                ; B -> C
        dcx h
        mov m, d                ; A -> B
        dcx h
        mov m, a
        ; микшер: крутим три бита тона и три бита шума
        lda ay_shadow+7
        call rot3
        mov b, a
        lda ay_shadow+7
        rrc
        rrc
        rrc
        call rot3
        add a
        add a
        add a
        ora b
        sta ay_shadow+7
        dcr c
        jnz rt_loop
        ret

; младшие 3 бита A по кругу влево
rot3:
        ani 7
        add a
        cpi 8
        rc
        sui 7
        ret

; три слова по HL: A->B, B->C, C->A
rot_words:
        mvi b, 2                ; отдельно младшие и старшие байты
rw_loop:
        push h
        mov d, m
        inx h
        inx h
        mov e, m
        inx h
        inx h
        mov a, m
        mov m, e
        dcx h
        dcx h
        mov m, d
        dcx h
        dcx h
        mov m, a
        pop h
        inx h
        dcr b
        jnz rw_loop
        ret

; =====================================================================
;  Вывод в ВИ53. Пишем только изменения.
;  Новая нота - только два байта делителя (без управляющего слова,
;  иначе фаза сбрасывается и слышен щелчок).
;  Пауза - управляющее слово канала без делителя.
; =====================================================================
vi_flush:
        lhld vi_want
        xchg
        lhld vi_last
        call cmp_de_hl
        jz vf1
        xchg
        shld vi_last
        mov a, h
        ora l
        jz vf0_off
        mov a, l
        out VI53_CH0
        mov a, h
        out VI53_CH0
        jmp vf1
vf0_off:
        mvi a, 36h
        out VI53_CW
vf1:
        lhld vi_want+2
        xchg
        lhld vi_last+2
        call cmp_de_hl
        jz vf2
        xchg
        shld vi_last+2
        mov a, h
        ora l
        jz vf1_off
        mov a, l
        out VI53_CH1
        mov a, h
        out VI53_CH1
        jmp vf2
vf1_off:
        mvi a, 76h
        out VI53_CW
vf2:
        lhld vi_want+4
        xchg
        lhld vi_last+4
        call cmp_de_hl
        rz
        xchg
        shld vi_last+4
        mov a, h
        ora l
        jz vf2_off
        mov a, l
        out VI53_CH2
        mov a, h
        out VI53_CH2
        ret
vf2_off:
        mvi a, 0B6h
        out VI53_CW
        ret

cmp_de_hl:
        mov a, d
        cmp h
        rnz
        mov a, e
        cmp l
        ret

; =====================================================================
;  Вывод в AY. Регистры 0..10 пишутся только при изменении.
;  R13 пишется только по env_trig: запись перезапускает огибающую.
; =====================================================================
ay_flush:
        lxi h, ay_shadow
        lxi d, ay_old
        mvi c, 0
af_loop:
        ldax d
        cmp m
        jz af_next
        mov a, c
        out AY_REG
        mov a, m
        out AY_DATA
        stax d
af_next:
        inx h
        inx d
        inr c
        mov a, c
        cpi 11
        jc af_loop
        lda env_trig
        ora a
        rz
        xra a
        sta env_trig
        mvi a, 13
        out AY_REG
        lda ay_shadow+13
        out AY_DATA
        ret

; все 14 регистров в известное состояние
ay_init:
        lxi h, ay_shadow
        lxi d, ay_old
        mvi c, 0
ai_loop:
        mov a, c
        out AY_REG
        mov a, m
        out AY_DATA
        stax d
        inx h
        inx d
        inr c
        mov a, c
        cpi 14
        jc ai_loop
        ret

; =====================================================================
;  Палитра: нечётные цвета (плоскость E000h) белые, чётные чёрные
; =====================================================================
set_palette:
        mvi c, 15
sp_loop:
        mov a, c
        out PPI_DATA            ; номер цвета = цвет бордюра
        ani 1
        jz sp_black
        mvi a, 0FFh
sp_black:
        out PAL_PORT
        xthl
        xthl
        xthl
        xthl
        out PAL_PORT
        dcr c
        jp sp_loop
        xra a
        out PPI_DATA
        mvi a, 0FFh
        out PPI_GRP
        ret

; =====================================================================
;  Текст. Экран 32x32 знакоместа, D = колонка, E = строка сверху.
; =====================================================================
; A = символ (20h..5Fh)
putc:
        push b
        push d
        push h
        sui 20h
        mov l, a
        mvi h, 0
        dad h
        dad h
        dad h
        lxi b, font
        dad b
        mov a, d
        adi 0E0h
        mov b, a                ; старший байт адреса экрана
        mov a, e
        add a
        add a
        add a
        cma
        sui 7                   ; 248 - строка*8
        mov c, a
        mvi e, 8
pc_loop:
        mov a, m                ; глифы хранятся снизу вверх
        stax b
        inx h
        inr c
        dcr e
        jnz pc_loop
        pop h
        pop d
        pop b
        ret

; HL -> строка с нулём в конце, DE = позиция (двигается)
puts:
        mov a, m
        ora a
        rz
        call putc
        inx h
        inr d
        jmp puts

; A = 0..99, вывести двумя цифрами
put2:
        mvi b, '0'
p2_tens:
        cpi 10
        jc p2_out
        sui 10
        inr b
        jmp p2_tens
p2_out:
        push psw
        mov a, b
        call putc
        inr d
        pop psw
        adi '0'
        call putc
        inr d
        ret

draw_static:
        lxi h, s_title
        lxi d, 0501h            ; колонка 5, строка 1
        call puts
        lxi h, s_keys
        lxi d, 011Dh
        call puts
        lxi h, s_keys2
        lxi d, 011Fh
        call puts
        ; список тестов
        mvi c, 0
ds_list:
        mov a, c
        add a
        adi 15                  ; строки 15..27
        mov e, a
        mvi d, 4
        mov a, c
        adi '1'
        call putc
        mvi d, 6
        push b
        mov a, c
        call test_name
        call puts
        pop b
        inr c
        mov a, c
        cpi NTESTS
        jc ds_list
        ret

; A = номер теста -> HL = имя
test_name:
        add a
        mov c, a
        mvi b, 0
        lxi h, name_tbl
        dad b
        mov a, m
        inx h
        mov h, m
        mov l, a
        ret

draw_menu:
        ; стереть остатки прошлого теста в строках 7, 9, 11, 13
        mvi e, 7
dm_clr: mvi d, 2
        lxi h, s_blank
        call puts
        inr e
        inr e
        mov a, e
        cpi 15
        jc dm_clr
        mvi a, 1
        sta dirty_notes
        lxi h, s_chip
        lxi d, 0203h
        call puts
        lda test
        cpi T_AYONLY
        lxi h, s_ayonly
        jz dm_chip
        lda chip
        lxi h, s_vi
        cpi CHIP_VI
        jz dm_chip
        lxi h, s_ay
        cpi CHIP_AY
        jz dm_chip
        lxi h, s_both
dm_chip:
        call puts
        lxi h, s_out
        lxi d, 1603h
        call puts
        lda out_ch
        adi 'A'
        call putc
        lda paused
        ora a
        lxi h, s_nopause
        jz dm_pause
        lxi h, s_pause
dm_pause:
        lxi d, 0205h
        call puts
        ; указатель текущего теста
        mvi c, 0
dm_mark:
        mov a, c
        add a
        adi 15
        mov e, a
        mvi d, 2
        lda test
        cmp c
        mvi a, '>'
        jz dm_put
        mvi a, ' '
dm_put: call putc
        inr c
        mov a, c
        cpi NTESTS
        jc dm_mark
        ret

draw_notes:
        lda test
        cpi T_SWEEP
        jz dn_sweep
        ; три канала: имя ноты
        mvi c, 0
dn_ch:  mov a, c
        add a
        adi 7                   ; строки 7, 9, 11
        mov e, a
        mvi d, 2
        mov a, c
        adi 'A'
        call putc
        mvi d, 4
        mvi a, 1                ; бит канала в ch_on: 2, 4, 8
        mov b, c
        inr b
dn_bit: add a
        dcr b
        jnz dn_bit
        lxi h, ch_on
        ana m
        lxi h, s_off
        jz dn_name
        lda out_ch              ; какой голос попал в канал C
        mov b, a
        mov a, c
        sub b
        jnc dn_voice
        adi 3
dn_voice:
        mov l, a
        mvi h, 0
        lxi d, cur_note
        dad d
        mov l, m
        lxi d, 0400h            ; восстановить позицию
        mov a, c
        add a
        adi 7
        mov e, a
        mvi b, 0
        mvi h, 0
        dad h
        dad h
        push b
        lxi b, note_name
        dad b
        pop b
dn_name:
        call puts
        inr c
        mov a, c
        cpi 3
        jc dn_ch
        ; строка пояснений
        lxi d, 020Dh
        lxi h, s_blank
        call puts
        mvi d, 2
        lda test
        cpi T_AYONLY
        rnz
        lda cur_env
        cpi NOENV
        jz dn_noenv
        lxi h, s_env
        call puts
        lda cur_env
        jmp put2
dn_noenv:
        lda cur_noise
        ora a
        jz dn_vol
        lxi h, s_noise
        call puts
        lda cur_noise
        jmp put2
dn_vol:
        lxi h, s_vol
        call puts
        lda cur_vol
        jmp put2

dn_sweep:
        lda sweep_dir
        ora a
        lxi h, s_up
        jz dn_dir
        lxi h, s_down
dn_dir: lxi d, 0207h
        call puts
        ret

s_title:   db 'VECTOR-06C SOUND TEST',0
s_keys:    db '1-7 TEST  TAB CHIP  SPACE PAUSE',0
s_keys2:   db 'A B C  ON-OFF    ARROWS  MOVE',0
s_off:     db 'OFF',0
s_out:     db 'OUT: ',0
s_chip:    db 'CHIP: ',0
s_vi:      db 'VI53        ',0
s_ay:      db 'AY-3-8910   ',0
s_both:    db 'VI53 + AY   ',0
s_ayonly:  db 'AY ONLY     ',0
s_pause:   db '** PAUSE **',0
s_nopause: db '           ',0
s_blank:   db '                  ',0
s_up:      db 'SWEEP A2-A6 UP  ',0
s_down:    db 'SWEEP A2-A6 DOWN',0
s_vol:     db 'VOLUME   ',0
s_noise:   db 'NOISE    ',0
s_env:     db 'ENVELOPE ',0

name_tbl:  dw n1, n2, n3, n4, n5, n6, n7
n1:        db 'TONE 440 HZ',0
n2:        db 'SCALE A MAJOR',0
n3:        db 'RANGE AND ULTRASOUND',0
n4:        db 'SWEEP',0
n5:        db 'CHANNELS AND CHORD',0
n6:        db 'GREENSLEEVES AND BASS',0
n7:        db 'AY VOL NOISE ENV',0

; =====================================================================
;  Переменные
; =====================================================================
chip:        db CHIP_VI
test:        db 0
paused:      db 0
dirty_menu:  db 0
dirty_notes: db 0
key_tab:     db 0
key_num:     db 0
key_spc:     db 0
out_ch:      db 0               ; куда идёт первый голос: 0..2 = A, B, C
ch_on:       db 0Eh             ; биты 1..3 = каналы A, B, C включены
prev_arr:    db 0
key_abc:     db 0
prev_abc:    db 0
prev_tab:    db 0
prev_num:    db 0
prev_spc:    db 0
seq_start:   dw 0
seq_ptr:     dw 0
seq_left:    db 0
cur_note:    db 0, 0, 0         ; эти шесть байт идут подряд,
cur_vol:     db 15              ; секвенсор копирует в них шаг
cur_noise:   db 0
cur_env:     db NOENV
env_trig:    db 0
sweep_pos:   db 0
sweep_dir:   db 0
src_vi:      dw 0, 0, 0
src_ay:      dw 0, 0, 0
vi_want:     dw 0, 0, 0
vi_last:     dw 0, 0, 0
; R0..R13: тоны, шум, микшер (всё выкл.), громкости, период огибающей, форма
ay_shadow:      db 0,0, 0,0, 0,0, 0, 3Fh, 0,0,0, ENVPER & 0FFh, ENVPER >> 8, 0
ay_old:      db 0,0,0,0,0,0,0,0,0,0,0,0,0,0

; --- ноты: номер в таблицах note_vi / note_ay / note_name ---
N_A1       equ 1
N_A2       equ 13
N_B2       equ 15
N_D3       equ 18
N_E3       equ 20
N_G3       equ 23
N_A3       equ 25
N_C4       equ 28
N_E4       equ 32
N_FS4      equ 34
N_G4       equ 35
N_GS4      equ 36
N_A4       equ 37
N_B4       equ 39
N_C5       equ 40
N_CS5      equ 41
N_D5       equ 42
N_E5       equ 44
N_F5       equ 45
N_FS5      equ 46
N_G5       equ 47
N_GS5      equ 48
N_A5       equ 49
N_A6       equ 61
N_A7       equ 73
N_10K      equ 74
N_20K      equ 75
N_US       equ 76

test_tbl:    dw seq_tone, seq_scale, seq_range, seq_tone, seq_chan, seq_mel, seq_ay
seq_tone:
        db 250, N_A4, 0, 0, 15, 0, NOENV
        db 0
seq_scale:
        db 16, N_A4, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_B4, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_CS5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_D5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_E5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_FS5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_GS5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_A5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_GS5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_FS5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_E5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_D5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_CS5, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 16, N_B4, 0, 0, 15, 0, NOENV
        db 4, 0, 0, 0, 15, 0, NOENV
        db 0
seq_range:
        db 40, N_A1, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_A2, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_A3, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_A4, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_A5, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_A6, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_A7, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_10K, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_20K, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_US, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 25, 0, 0, 0, 15, 0, NOENV
        db 0
seq_chan:
        db 50, N_C4, 0, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 50, 0, N_E4, 0, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 50, 0, 0, N_G4, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, N_C4, N_E4, 0, 15, 0, NOENV
        db 40, 0, N_E4, N_G4, 15, 0, NOENV
        db 40, N_C4, 0, N_G4, 15, 0, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_C4, N_E4, N_G4, 15, 0, NOENV
        db 25, 0, 0, 0, 15, 0, NOENV
        db 0
seq_mel:
        db 11, N_A4, 0, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_C5, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 11, N_D5, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_E5, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 5, N_F5, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_E5, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_D5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 11, N_B4, N_G3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_G4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 5, N_A4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 11, N_B4, N_D3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_C5, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 11, N_A4, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_A4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 5, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_A4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_B4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_E4, N_B2, 0, 15, 0, NOENV
        db 1, 0, N_B2, 0, 15, 0, NOENV
        db 11, N_A4, N_B2, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_C5, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 11, N_D5, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_E5, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 5, N_F5, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_E5, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_D5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 11, N_B4, N_G3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_G4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 5, N_A4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 11, N_B4, N_D3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_C5, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 5, N_B4, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 11, N_A4, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 5, N_FS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 35, N_A4, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_A4, N_E3, 0, 15, 0, NOENV
        db 12, 0, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 35, N_G5, N_C4, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_G5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 5, N_FS5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 11, N_E5, N_G3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_D5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 11, N_B4, N_G3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_G4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 5, N_A4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 11, N_B4, N_D3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_C5, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 11, N_A4, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_A4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 5, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_A4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_B4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 35, N_E4, N_B2, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 35, N_G5, N_C4, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_G5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 5, N_FS5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 11, N_E5, N_G3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 23, N_D5, N_G3, 0, 15, 0, NOENV
        db 1, 0, N_G3, 0, 15, 0, NOENV
        db 11, N_B4, N_G3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_G4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 5, N_A4, N_D3, 0, 15, 0, NOENV
        db 1, 0, N_D3, 0, 15, 0, NOENV
        db 11, N_B4, N_D3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_C5, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 5, N_B4, N_A3, 0, 15, 0, NOENV
        db 1, 0, N_A3, 0, 15, 0, NOENV
        db 11, N_A4, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 17, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 5, N_FS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, N_E3, 0, 15, 0, NOENV
        db 11, N_GS4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 35, N_A4, N_A3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 35, N_A4, N_E3, 0, 15, 0, NOENV
        db 1, 0, 0, 0, 15, 0, NOENV
        db 40, 0, 0, 0, 15, 0, NOENV
        db 0
seq_ay:
        db 8, N_A4, 0, 0, 15, 0, NOENV
        db 8, N_A4, 0, 0, 14, 0, NOENV
        db 8, N_A4, 0, 0, 13, 0, NOENV
        db 8, N_A4, 0, 0, 12, 0, NOENV
        db 8, N_A4, 0, 0, 11, 0, NOENV
        db 8, N_A4, 0, 0, 10, 0, NOENV
        db 8, N_A4, 0, 0, 9, 0, NOENV
        db 8, N_A4, 0, 0, 8, 0, NOENV
        db 8, N_A4, 0, 0, 7, 0, NOENV
        db 8, N_A4, 0, 0, 6, 0, NOENV
        db 8, N_A4, 0, 0, 5, 0, NOENV
        db 8, N_A4, 0, 0, 4, 0, NOENV
        db 8, N_A4, 0, 0, 3, 0, NOENV
        db 8, N_A4, 0, 0, 2, 0, NOENV
        db 8, N_A4, 0, 0, 1, 0, NOENV
        db 8, N_A4, 0, 0, 0, 0, NOENV
        db 20, 0, 0, 0, 15, 0, NOENV
        db 40, 0, 0, 0, 15, 1, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, 0, 0, 0, 15, 8, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, 0, 0, 0, 15, 16, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 40, 0, 0, 0, 15, 31, NOENV
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 0
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 4
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 8
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 10
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 11
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 12
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 13
        db 10, 0, 0, 0, 15, 0, NOENV
        db 100, N_A4, 0, 0, 15, 0, 14
        db 10, 0, 0, 0, 15, 0, NOENV
        db 25, 0, 0, 0, 15, 0, NOENV
        db 0

; делители: ВИ53 = 1500000/F, AY = 1750000/16/F
note_vi:
        dw 00000h, 06A89h, 0648Eh, 05EE9h, 05996h, 0548Eh, 04FCFh, 04B55h
        dw 0471Ah, 0431Dh, 03F58h, 03BCAh, 0386Fh, 03544h, 03247h, 02F75h
        dw 02CCBh, 02A47h, 027E8h, 025AAh, 0238Dh, 0218Eh, 01FACh, 01DE5h
        dw 01C38h, 01AA2h, 01924h, 017BAh, 01665h, 01524h, 013F4h, 012D5h
        dw 011C7h, 010C7h, 00FD6h, 00EF3h, 00E1Ch, 00D51h, 00C92h, 00BDDh
        dw 00B33h, 00A92h, 009FAh, 0096Bh, 008E3h, 00864h, 007EBh, 00779h
        dw 0070Eh, 006A9h, 00649h, 005EFh, 00599h, 00549h, 004FDh, 004B5h
        dw 00472h, 00432h, 003F6h, 003BDh, 00387h, 00354h, 00324h, 002F7h
        dw 002CDh, 002A4h, 0027Eh, 0025Bh, 00239h, 00219h, 001FBh, 001DEh
        dw 001C3h, 001AAh, 00096h, 0004Bh, 00004h
note_ay:
        dw 00000h, 007C5h, 00755h, 006ECh, 00688h, 0062Ah, 005D2h, 0057Eh
        dw 0052Fh, 004E5h, 0049Eh, 0045Ch, 0041Dh, 003E2h, 003ABh, 00376h
        dw 00344h, 00315h, 002E9h, 002BFh, 00298h, 00272h, 0024Fh, 0022Eh
        dw 0020Fh, 001F1h, 001D5h, 001BBh, 001A2h, 0018Bh, 00174h, 00160h
        dw 0014Ch, 00139h, 00128h, 00117h, 00107h, 000F9h, 000EBh, 000DDh
        dw 000D1h, 000C5h, 000BAh, 000B0h, 000A6h, 0009Dh, 00094h, 0008Ch
        dw 00084h, 0007Ch, 00075h, 0006Fh, 00069h, 00063h, 0005Dh, 00058h
        dw 00053h, 0004Eh, 0004Ah, 00046h, 00042h, 0003Eh, 0003Bh, 00037h
        dw 00034h, 00031h, 0002Fh, 0002Ch, 00029h, 00027h, 00025h, 00023h
        dw 00021h, 0001Fh, 0000Bh, 00005h, 00001h
note_name:
        db '---',0
        db 'A1 ',0
        db 'A#1',0
        db 'B1 ',0
        db 'C2 ',0
        db 'C#2',0
        db 'D2 ',0
        db 'D#2',0
        db 'E2 ',0
        db 'F2 ',0
        db 'F#2',0
        db 'G2 ',0
        db 'G#2',0
        db 'A2 ',0
        db 'A#2',0
        db 'B2 ',0
        db 'C3 ',0
        db 'C#3',0
        db 'D3 ',0
        db 'D#3',0
        db 'E3 ',0
        db 'F3 ',0
        db 'F#3',0
        db 'G3 ',0
        db 'G#3',0
        db 'A3 ',0
        db 'A#3',0
        db 'B3 ',0
        db 'C4 ',0
        db 'C#4',0
        db 'D4 ',0
        db 'D#4',0
        db 'E4 ',0
        db 'F4 ',0
        db 'F#4',0
        db 'G4 ',0
        db 'G#4',0
        db 'A4 ',0
        db 'A#4',0
        db 'B4 ',0
        db 'C5 ',0
        db 'C#5',0
        db 'D5 ',0
        db 'D#5',0
        db 'E5 ',0
        db 'F5 ',0
        db 'F#5',0
        db 'G5 ',0
        db 'G#5',0
        db 'A5 ',0
        db 'A#5',0
        db 'B5 ',0
        db 'C6 ',0
        db 'C#6',0
        db 'D6 ',0
        db 'D#6',0
        db 'E6 ',0
        db 'F6 ',0
        db 'F#6',0
        db 'G6 ',0
        db 'G#6',0
        db 'A6 ',0
        db 'A#6',0
        db 'B6 ',0
        db 'C7 ',0
        db 'C#7',0
        db 'D7 ',0
        db 'D#7',0
        db 'E7 ',0
        db 'F7 ',0
        db 'F#7',0
        db 'G7 ',0
        db 'G#7',0
        db 'A7 ',0
        db '10K',0
        db '20K',0
        db 'US ',0

SWEEP_LEN   equ 193
sweep_tbl:               ; пары ВИ53, AY
        dw 03544h, 003E2h, 03481h, 003D4h, 033C0h, 003C6h, 03302h, 003B8h
        dw 03247h, 003ABh, 0318Eh, 0039Dh, 030D9h, 00390h, 03025h, 00383h
        dw 02F75h, 00376h, 02EC6h, 00369h, 02E1Bh, 0035Dh, 02D72h, 00350h
        dw 02CCBh, 00344h, 02C26h, 00338h, 02B84h, 0032Ch, 02AE5h, 00321h
        dw 02A47h, 00315h, 029ACh, 0030Ah, 02913h, 002FFh, 0287Ch, 002F4h
        dw 027E8h, 002E9h, 02755h, 002DEh, 026C5h, 002D4h, 02637h, 002C9h
        dw 025AAh, 002BFh, 02520h, 002B5h, 02498h, 002ABh, 02412h, 002A1h
        dw 0238Dh, 00298h, 0230Bh, 0028Eh, 0228Ah, 00285h, 0220Bh, 0027Bh
        dw 0218Eh, 00272h, 02113h, 00269h, 0209Ah, 00261h, 02022h, 00258h
        dw 01FACh, 0024Fh, 01F38h, 00247h, 01EC5h, 0023Eh, 01E54h, 00236h
        dw 01DE5h, 0022Eh, 01D77h, 00226h, 01D0Bh, 0021Eh, 01CA1h, 00216h
        dw 01C38h, 0020Fh, 01BD0h, 00207h, 01B6Ah, 00200h, 01B05h, 001F8h
        dw 01AA2h, 001F1h, 01A40h, 001EAh, 019E0h, 001E3h, 01981h, 001DCh
        dw 01924h, 001D5h, 018C7h, 001CFh, 0186Ch, 001C8h, 01813h, 001C1h
        dw 017BAh, 001BBh, 01763h, 001B5h, 0170Dh, 001AEh, 016B9h, 001A8h
        dw 01665h, 001A2h, 01613h, 0019Ch, 015C2h, 00196h, 01572h, 00190h
        dw 01524h, 0018Bh, 014D6h, 00185h, 0148Ah, 0017Fh, 0143Eh, 0017Ah
        dw 013F4h, 00174h, 013ABh, 0016Fh, 01362h, 0016Ah, 0131Bh, 00165h
        dw 012D5h, 00160h, 01290h, 0015Bh, 0124Ch, 00156h, 01209h, 00151h
        dw 011C7h, 0014Ch, 01185h, 00147h, 01145h, 00142h, 01106h, 0013Eh
        dw 010C7h, 00139h, 0108Ah, 00135h, 0104Dh, 00130h, 01011h, 0012Ch
        dw 00FD6h, 00128h, 00F9Ch, 00123h, 00F63h, 0011Fh, 00F2Ah, 0011Bh
        dw 00EF3h, 00117h, 00EBCh, 00113h, 00E86h, 0010Fh, 00E50h, 0010Bh
        dw 00E1Ch, 00107h, 00DE8h, 00104h, 00DB5h, 00100h, 00D83h, 000FCh
        dw 00D51h, 000F9h, 00D20h, 000F5h, 00CF0h, 000F2h, 00CC1h, 000EEh
        dw 00C92h, 000EBh, 00C64h, 000E7h, 00C36h, 000E4h, 00C09h, 000E1h
        dw 00BDDh, 000DDh, 00BB2h, 000DAh, 00B87h, 000D7h, 00B5Ch, 000D4h
        dw 00B33h, 000D1h, 00B0Ah, 000CEh, 00AE1h, 000CBh, 00AB9h, 000C8h
        dw 00A92h, 000C5h, 00A6Bh, 000C2h, 00A45h, 000C0h, 00A1Fh, 000BDh
        dw 009FAh, 000BAh, 009D5h, 000B8h, 009B1h, 000B5h, 0098Eh, 000B2h
        dw 0096Bh, 000B0h, 00948h, 000ADh, 00926h, 000ABh, 00904h, 000A8h
        dw 008E3h, 000A6h, 008C3h, 000A4h, 008A3h, 000A1h, 00883h, 0009Fh
        dw 00864h, 0009Dh, 00845h, 0009Ah, 00826h, 00098h, 00809h, 00096h
        dw 007EBh, 00094h, 007CEh, 00092h, 007B1h, 00090h, 00795h, 0008Eh
        dw 00779h, 0008Ch, 0075Eh, 0008Ah, 00743h, 00088h, 00728h, 00086h
        dw 0070Eh, 00084h, 006F4h, 00082h, 006DAh, 00080h, 006C1h, 0007Eh
        dw 006A9h, 0007Ch, 00690h, 0007Bh, 00678h, 00079h, 00660h, 00077h
        dw 00649h, 00075h, 00632h, 00074h, 0061Bh, 00072h, 00605h, 00070h
        dw 005EFh, 0006Fh, 005D9h, 0006Dh, 005C3h, 0006Ch, 005AEh, 0006Ah
        dw 00599h, 00069h, 00585h, 00067h, 00571h, 00066h, 0055Dh, 00064h
        dw 00549h, 00063h, 00536h, 00061h, 00522h, 00060h, 00510h, 0005Eh
        dw 004FDh, 0005Dh, 004EBh, 0005Ch, 004D9h, 0005Ah, 004C7h, 00059h
        dw 004B5h, 00058h, 004A4h, 00057h, 00493h, 00055h, 00482h, 00054h
        dw 00472h, 00053h, 00461h, 00052h, 00451h, 00051h, 00441h, 0004Fh
        dw 00432h, 0004Eh, 00422h, 0004Dh, 00413h, 0004Ch, 00404h, 0004Bh
        dw 003F6h, 0004Ah, 003E7h, 00049h, 003D9h, 00048h, 003CBh, 00047h
        dw 003BDh, 00046h, 003AFh, 00045h, 003A1h, 00044h, 00394h, 00043h
        dw 00387h, 00042h, 0037Ah, 00041h, 0036Dh, 00040h, 00361h, 0003Fh
        dw 00354h, 0003Eh

; шрифт 20h..5Fh, по 8 байт на знак, снизу вверх
font:
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 014h, 014h, 03Eh, 014h, 03Eh, 014h, 014h   ; #
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 008h, 02Ah, 01Ch, 02Ah, 008h, 000h   ; *
        db 000h, 000h, 008h, 008h, 03Eh, 008h, 008h, 000h   ; +
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 03Eh, 000h, 000h, 000h   ; -
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 01Ch, 022h, 032h, 02Ah, 026h, 022h, 01Ch   ; 0
        db 000h, 01Ch, 008h, 008h, 008h, 008h, 018h, 008h   ; 1
        db 000h, 03Eh, 010h, 008h, 004h, 002h, 022h, 01Ch   ; 2
        db 000h, 01Ch, 022h, 002h, 004h, 008h, 004h, 03Eh   ; 3
        db 000h, 004h, 004h, 03Eh, 024h, 014h, 00Ch, 004h   ; 4
        db 000h, 01Ch, 022h, 002h, 002h, 03Ch, 020h, 03Eh   ; 5
        db 000h, 01Ch, 022h, 022h, 03Ch, 020h, 010h, 00Ch   ; 6
        db 000h, 010h, 010h, 010h, 008h, 004h, 002h, 03Eh   ; 7
        db 000h, 01Ch, 022h, 022h, 01Ch, 022h, 022h, 01Ch   ; 8
        db 000h, 018h, 004h, 002h, 01Eh, 022h, 022h, 01Ch   ; 9
        db 000h, 000h, 018h, 018h, 000h, 018h, 018h, 000h   ; :
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 020h, 010h, 008h, 004h, 008h, 010h, 020h   ; >
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 022h, 022h, 022h, 03Eh, 022h, 022h, 01Ch   ; A
        db 000h, 03Ch, 022h, 022h, 03Ch, 022h, 022h, 03Ch   ; B
        db 000h, 01Ch, 022h, 020h, 020h, 020h, 022h, 01Ch   ; C
        db 000h, 038h, 024h, 022h, 022h, 022h, 024h, 038h   ; D
        db 000h, 03Eh, 020h, 020h, 03Ch, 020h, 020h, 03Eh   ; E
        db 000h, 020h, 020h, 020h, 03Ch, 020h, 020h, 03Eh   ; F
        db 000h, 01Eh, 022h, 022h, 02Eh, 020h, 022h, 01Ch   ; G
        db 000h, 022h, 022h, 022h, 03Eh, 022h, 022h, 022h   ; H
        db 000h, 01Ch, 008h, 008h, 008h, 008h, 008h, 01Ch   ; I
        db 000h, 018h, 024h, 004h, 004h, 004h, 004h, 00Eh   ; J
        db 000h, 022h, 024h, 028h, 030h, 028h, 024h, 022h   ; K
        db 000h, 03Eh, 020h, 020h, 020h, 020h, 020h, 020h   ; L
        db 000h, 022h, 022h, 022h, 02Ah, 02Ah, 036h, 022h   ; M
        db 000h, 022h, 022h, 026h, 02Ah, 032h, 022h, 022h   ; N
        db 000h, 01Ch, 022h, 022h, 022h, 022h, 022h, 01Ch   ; O
        db 000h, 020h, 020h, 020h, 03Ch, 022h, 022h, 03Ch   ; P
        db 000h, 01Ah, 024h, 02Ah, 022h, 022h, 022h, 01Ch   ; Q
        db 000h, 022h, 024h, 028h, 03Ch, 022h, 022h, 03Ch   ; R
        db 000h, 03Ch, 002h, 002h, 01Ch, 020h, 020h, 01Eh   ; S
        db 000h, 008h, 008h, 008h, 008h, 008h, 008h, 03Eh   ; T
        db 000h, 01Ch, 022h, 022h, 022h, 022h, 022h, 022h   ; U
        db 000h, 008h, 014h, 022h, 022h, 022h, 022h, 022h   ; V
        db 000h, 014h, 02Ah, 02Ah, 02Ah, 022h, 022h, 022h   ; W
        db 000h, 022h, 022h, 014h, 008h, 014h, 022h, 022h   ; X
        db 000h, 008h, 008h, 008h, 014h, 022h, 022h, 022h   ; Y
        db 000h, 03Eh, 020h, 010h, 008h, 004h, 002h, 03Eh   ; Z
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
        db 000h, 000h, 000h, 000h, 000h, 000h, 000h, 000h
