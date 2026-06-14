MAX_EVAL equ 128 * 256 - 1
MIN_EVAL equ -MAX_EVAL

MG_BISHOP_PAIR equ 27
EG_BISHOP_PAIR equ 95

MG_TEMPO equ 32
EG_TEMPO equ 14

section .rodata
MATERIAL_EVAL:
    dw  115,  178
    dw  368,  488
    dw  414,  486
    dw  559,  853
    dw 1386, 1430

; For smaller size
BISHOP_PAIR_EVAL:
    dw MG_BISHOP_PAIR, EG_BISHOP_PAIR

TEMPO_EVAL:
    db MG_TEMPO, EG_TEMPO

MOBILITY_EVAL:
    db   13,    8
    db    8,    8
    db    5,    6
    db    4,    3

; stored in reverse, with queens attacked first. Pawns attacked are stored separately
MOBILITY_ATTACK_EVAL:
    db   49,    2
    db   76,   11
    db   50,   32
    db   -2,   -7

    db   51,   88
    db   49,   40
    db    3,    0
    db   19,   53

    db   64,   24
    db   -4,   19
    db   20,   41
    db   22,   33

    db   -7,   11
    db  -12,   28
    db    3,   40
    db    7,   23

MOBILITY_ATTACK_PAWN_EVAL:
    db   -6,   27
    db    4,   29
    db    3,   34
    db    2,   14


; first two in each row and unblocked mg and eg
; second two are blocked mg and eg
PASSED_PAWN_EVAL:
    db  -12,   -4,  -14,    5
    db  -17,    9,  -27,   10
    db  -10,   41,  -21,   19
    db   21,   67,   17,   14
    db   47,  108,   49,   26
    db  102,  124,   16,   30


; first two in each row are doubled mg and eg
; second two are isolated mg and eg
DOUBLED_ISOLATED_PAWN_EVAL:
    db  -57,  -86,    5,    8
    db  -33,  -50,  -14,  -14
    db  -26,  -28,  -13,  -17
    db  -38,  -16,  -30,  -24
    db  -22,  -27,  -22,  -29
    db  -30,  -34,  -21,   -8
    db    0,  -59,  -13,  -16
    db  -36,  -79,  -21,    9


; first two in each row are open mg and eg
; second two semi-open mg and eg
OPEN_FILE_EVAL:
    db    0,  -10,   -1,    8
    db   -6,    3,   -6,   22
    db   34,   -4,   20,   -9
    db  -10,   18,    3,    6
    db  -55,   -6,  -13,   11

; 0-4 pawns, 4 is max possible
PAWN_SHIELD_EVAL:
    db  -34,  -22
    db  -33,   29
    db   -6,  -19
    db    3,   42
    db    3,  -69
    db  -15,    6
    db   18,  -22
    db   24,   37

EVAL_WEIGHTS:
PAWN_DEFENDED_EVAL:
    db   14,    7
    db    1,    9
    db    1,   14
    db    9,   17
    db   -4,   28
    db  -49,   38

PAWN_ATTACKED_EVAL:
    db    8,   30
    db  -70,  -49
    db  -53,  -78
    db  -55,  -36
    db  -57,   -7
    ; db    0,    0

RANK_PST:
    db    0,    0
    db  -11,   -7
    db  -21,  -17
    db    1,  -17
    db   18,   -6
    db   47,   18
    db   84,  119
    db    0,    0


    db  -27,    0
    db  -12,    4
    db  -14,   10
    db   18,   30
    db   38,   30
    db   72,   14
    db   63,   13
    db  -82,   31


    db  -10,   14
    db    7,   10
    db   11,   13
    db   12,   14
    db   11,   22
    db   42,   17
    db   -2,   22
    db  -44,   35


    db   -9,   15
    db  -21,   22
    db  -17,   26
    db   -9,   39
    db   17,   42
    db   49,   32
    db   41,   37
    db   72,   30


    db   18,    8
    db   27,   11
    db   13,   48
    db    9,   79
    db   13,   98
    db   44,   94
    db   16,  107
    db   62,   72


    db   14,  -60
    db   -2,  -19
    db  -39,    1
    db  -43,   25
    db  -19,   47
    db   34,   65
    db   70,   52
    db  106,    1


FILE_PST:
    db  -22,    9
    db   -2,   26
    db  -17,    8
    db    2,   -3
    db    4,    8
    db   29,   -5
    db   14,   15
    db    2,  -12


    db   -9,    1
    db    2,   10
    db   -4,   19
    db   13,   27
    db    7,   27
    db    3,   14
    db   13,   19
    db    9,    5


    db   12,    9
    db   15,   12
    db    0,   19
    db    2,   22
    db    0,   22
    db   -5,   23
    db   20,   13
    db   20,    6


    db  -17,   36
    db  -12,   37
    db    4,   38
    db   17,   30
    db   19,   22
    db   -1,   33
    db    7,   26
    db    7,   12


    db   16,   29
    db   16,   47
    db   14,   64
    db    9,   78
    db   11,   78
    db   19,   78
    db   40,   57
    db   54,   51


    db   44,  -39
    db   37,   -2
    db   -2,   16
    db  -68,   31
    db  -15,   11
    db  -60,   22
    db   25,  -12
    db   23,  -38


section .text

; board - rsi
evaluate:
    push r15
    push r14
    push r13
    push rbp
    push rbx
    lea rbp, [EVAL_WEIGHTS]

    ; Side to move
    mov r10, rsi
    lea r11, [rsi + Board.black_pieces]
    lea r15, [rsi + Board.black]

    ; Pawn attacks
    mov r8, 0101010101010101h

    ; white
    mov rdi, qword [r10]
    andn rax, r8, rdi
    shl rax, 7
    shl rdi, 9
    andn r13, r8, rdi
    or r13, rax
    ; andn r14, r8, rdi
    ; or r14, rax
    ; mov r13, r14

    ; black
    mov rdi, qword [r11]
    andn rax, r8, rdi
    shr rax, 9
    shr rdi, 7
    andn r14, r8, rdi
    or r14, rax

    vpmovsxbw xmm0, qword [rbp + TEMPO_EVAL - EVAL_WEIGHTS]

    ; r9 - occ
    mov r9, qword [rsi + Board.white]
    xor r9, qword [rsi + Board.black]

    cmp byte [rsi + Board.side_to_move], 0
    je .white_to_move

.side_eval_head:
    xchg r10, r11
    xchg r13, r14
    xor r15, 8
.white_to_move:

    ; bishop pair
    mov rbx, LIGHT_SQUARES
    mov rax, qword [r10 + 16]
    test rax, rbx
    jz .no_bishop_pair
    ; neg rbx
    ; test rax, rbx
    andn rax, rbx, rax
    jz .no_bishop_pair

    vpaddw xmm0, xmm0, oword [rbp + BISHOP_PAIR_EVAL - EVAL_WEIGHTS]
.no_bishop_pair:

    ; Pawn shield

    xor eax, eax
    ; mov edx, 4
    push 4
    pop rdx
.side_phase_head:
    popcnt rdi, qword [r11 + 8 * rdx]
    lea eax, [rdi + 2 * rax]
    dec edx
    jnz .side_phase_head

    add edi, eax
    push rdi

    mov rcx, qword [r10] ; pawns
    mov rdx, qword [r10 + 40] ; king

    cmp r11, r10
    ja .pawn_shield_white

    bswap rcx
    bswap rdx
.pawn_shield_white:
    shr ecx, 8
    or cl, ch

    test edx, 0707h
    jz .no_queenside_pawn_shield

    ; 4 bit look-up table to reverse bits
    shl ecx, 2
    mov eax, 73516240h
    shr eax, cl
    jmp .queenside_pawn_shield

.no_queenside_pawn_shield:
    test edx, 0E0E0h
    jz .no_pawn_shield

    shr ecx, 5
    xchg eax, ecx
.queenside_pawn_shield:
.kingside_pawn_shield:
    and eax, 111b
    vpmovsxbw xmm1, qword [rbp + PAWN_SHIELD_EVAL - EVAL_WEIGHTS + 2 * rax]
%ifdef AVX512
    vpbroadcastw xmm2, edi
%else
    vpbroadcastw xmm2, word [rsp]
%endif
    vpmullw xmm2, xmm1, xmm2
    vpsraw xmm2, xmm2, 4
    vpaddw xmm0, xmm0, xmm2
.no_pawn_shield:

    mov ecx, 5
.side_pieces_head:
    mov r12, qword [r10 + 8 * rcx]
.piece_type_head:
    ; ebx - piece index
    tzcnt rbx, r12
    jc .piece_type_end
    btr r12, rbx

    ; Material
    ; It does not matter if a random value is added for
    ; king eval because it cancels out anyway
    vpaddw xmm0, xmm0, oword [rbp + MATERIAL_EVAL - EVAL_WEIGHTS + 4 * rcx]

    ; pawn defended
    bt r13, rbx
    jnc .not_pawn_defended

    vpmovsxbw xmm1, qword [rbp + PAWN_DEFENDED_EVAL - EVAL_WEIGHTS + 2 * rcx]
    vpaddw xmm0, xmm0, xmm1
.not_pawn_defended:

    ; pawn attacked
    bt r14, rbx
    jnc .not_pawn_attacked

    vpmovsxbw xmm1, qword [rbp + PAWN_ATTACKED_EVAL - EVAL_WEIGHTS + 2 * rcx]
    vpaddw xmm0, xmm0, xmm1
.not_pawn_attacked:

    ; mobility
    cmp ecx, 0
    je .no_mobility
    cmp ecx, 5
    je .no_mobility

    ; rax - move fn
    lea rax, [move_fns - 2]
    lea rax, [rax + 2 * rcx]

    ; r8 - piece
    ; r9 - occ
    xor r8d, r8d
    bts r8, rbx

    call rax

    ; exclude enemy pawn attacks
    andn rax, r14, rax

    vpmovsxbw xmm1, qword [rbp + MOBILITY_EVAL - EVAL_WEIGHTS + 2 * rcx - 2]

    popcnt rdi, rax
%ifdef AVX512
    vpbroadcastw xmm2, edi
%else
    vmovd xmm2, edi
    vpbroadcastw xmm2, xmm2
%endif
    vpmullw xmm2, xmm1, xmm2

    ; Alternatively with multiplication in GPRs
    ; EG << 16 + MG
    ; movsx edx, word [rbp + MOBILITY_EVAL - EVAL_WEIGHTS + 2 * rcx - 2]
    ; shl edx, 8
    ; xchg dl, dh
    ;
    ; imul edx, eax
    ; vmovd xmm1, edx
    vpaddw xmm0, xmm0, xmm2

    ; mobility attacks
    vpmovsxbw xmm1, qword [rbp + MOBILITY_ATTACK_EVAL - EVAL_WEIGHTS - 8 + rcx * 8]
    vpmovsxbw xmm3, qword [rbp + MOBILITY_ATTACK_PAWN_EVAL - EVAL_WEIGHTS - 2 + rcx * 2]

    push 4
    pop rdx
.mobility_attack_head:
    mov rdi, rax
    and rdi, qword [r11 + rdx * 8]
    popcnt rdi, rdi

%ifdef AVX512
    vpbroadcastw xmm2, edi
%else
    vmovd xmm2, edi
    vpbroadcastw xmm2, xmm2
%endif
    vpmullw xmm2, xmm1, xmm2
    vpaddw xmm0, xmm0, xmm2

    vpalignr xmm1, xmm3, xmm1, 4

    dec edx
    jns .mobility_attack_head

.no_mobility:
    cmp r11, r10 ; sets CF if r11 < r10
    sbb eax, eax ; -1 if black pieces

    ; edx - file index
    ; eax - rank index
    mov edx, ebx
    xor eax, ebx
    shr eax, 3
    and edx, 111b
    and eax, 111b

    ; file
    lea edi, [rdx + rcx * 8]
    vpmovsxbw xmm1, qword [rbp + FILE_PST - EVAL_WEIGHTS + 2 * rdi]
    vpaddw xmm0, xmm0, xmm1

    ; rank
    lea edi, [rax + rcx * 8]
    vpmovsxbw xmm1, qword [rbp + RANK_PST - EVAL_WEIGHTS + 2 * rdi]
    vpaddw xmm0, xmm0, xmm1

    ; r8 - A-file
    mov r8, 0101010101010101h

    ; Free up rdx and rax
    vpmovsxbw xmm1, qword [rbp + DOUBLED_ISOLATED_PAWN_EVAL - EVAL_WEIGHTS + 4 * rdx]
    vpmovsxbw xmm2, qword [rbp + PASSED_PAWN_EVAL - EVAL_WEIGHTS + 4 * rax - 4]

    test ecx, ecx
    jnz .not_pawn_eval

    ; Doubled, isolated, and passed pawns

    ; rdi - mask in front of pawn
    ; rdx - file mask
    ; rax - stop square
    shlx rdi, r8, rbx
    shlx rdx, r8, rdx
    lea eax, [rbx + 8]
    cmp r11, r10
    ja .pawn_eval_white_piece

    xor rdi, rdx
    sub eax, 16
.pawn_eval_white_piece:
    btr rdi, rbx
    test rdi, qword [r10]
    jz .no_doubled_pawn

    vpaddw xmm0, xmm0, xmm1
    jmp .no_passed_pawn
.no_doubled_pawn:
    ; passed pawn
    bts rdi, rbx
    test rdi, qword [r11]
    jnz .no_passed_pawn

    test rdi, r14
    jnz .no_passed_pawn

    bt qword [r15], rax
    jnc .no_blocked_passed_pawn

    vpshufd xmm2, xmm2, 01h
.no_blocked_passed_pawn:

    vpaddw xmm0, xmm0, xmm2
.no_passed_pawn:
    ; isolated pawn
    test rdx, r13
    jnz .no_isolated_pawn

    vpshufd xmm1, xmm1, 01h
    vpaddw xmm0, xmm0, xmm1
; .no_isolated_pawn:
    jmp .not_piece_eval
.not_pawn_eval:
    ; Non-pawn eval
    ; Open files

    ; edx - file index
    shlx rdi, r8, rdx
    test rdi, qword [r10]
    jnz .closed_file

    vpmovsxbw xmm1, qword [rbp + OPEN_FILE_EVAL - EVAL_WEIGHTS + 4 * rcx - 4]
    test rdi, qword [r11]
    jz .semi_open_file

    vpshufd xmm1, xmm1, 01h
.semi_open_file:
    vpaddw xmm0, xmm0, xmm1

.closed_file:
.no_isolated_pawn:
.not_piece_eval:

    jmp .piece_type_head
.piece_type_end:

    dec ecx
    jns .side_pieces_head

    vpxor xmm1, xmm1, xmm1
    vpsubw xmm0, xmm1, xmm0

    ; Since rsi is a pointer to a board, it must be aligned
    ; so we can loop twice by testing and complementing the
    ; least significant bit
    btc rsi, 0
    jnc .side_eval_head

    ; phase
    pop rcx
    pop rax
    add eax, ecx

    vmovd ecx, xmm0
    movsx ebx, cx
    sar ecx, 16

    imul ebx, eax

    sub eax, 48 ; 2 * -(24 - phase)
    imul eax, ecx

    sub ebx, eax
    movsx rax, ebx

    ; divide by 2 * 24
    imul rax, rax, 2aaaaaabh
    mov rcx, rax
    sar rax, 35
    shr rcx, 63
    add eax, ecx

    neg eax
    js .no_enemy_insufficient_material
    cmp qword [r10], 0
    jne .no_enemy_insufficient_material
    cmp eax, 700
    jg .no_enemy_insufficient_material
    sar eax, 2
.no_enemy_insufficient_material:

    neg eax
    js .no_side_insufficient_material
    cmp qword [r11], 0
    jne .no_side_insufficient_material
    cmp eax, 700
    jg .no_side_insufficient_material
    sar eax, 2
.no_side_insufficient_material:

    pop rbx
    pop rbp
    pop r13
    pop r14
    pop r15
    ret

