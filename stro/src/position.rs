use std::arch::x86_64::{_mm_cvtsi128_si64, _mm_set_epi64x};
use std::{arch::x86_64::_mm_aesenc_si128, fmt};
use std::num::NonZeroU16;

use crate::movegen::{MoveBuf, gen_moves};
use crate::{consts, evaluate, movegen};

pub type Bitboard = u64;

#[repr(align(128), C)]
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Board {
    pieces: [[Bitboard; 6]; 2],
    colors: [Bitboard; 2],
    side_to_move: Color,
    ep: u8,
    castling: u8,
    fifty_moves: u8,
    move_index: u32,
    padding: u64,
}

unsafe fn _size_check() {
    // SAFETY: This is never called
    unsafe {
        std::mem::transmute::<[u8; 128], Board>([0_u8; 128]);
    }
}

impl Board {
    pub const STARTPOS: Board = Board {
        pieces: [
            [
                0x0000_0000_0000_FF00,
                0x0000_0000_0000_0042,
                0x0000_0000_0000_0024,
                0x0000_0000_0000_0081,
                0x0000_0000_0000_0008,
                0x0000_0000_0000_0010,
            ],
            [
                0x00FF_0000_0000_0000,
                0x4200_0000_0000_0000,
                0x2400_0000_0000_0000,
                0x8100_0000_0000_0000,
                0x0800_0000_0000_0000,
                0x1000_0000_0000_0000,
            ],
        ],
        colors: [0x0000_0000_0000_FFFF, 0xFFFF_0000_0000_0000],
        side_to_move: Color::White,
        ep: 64,
        castling: 0b1111,
        fifty_moves: 0,
        move_index: 0,
        padding: 0,
    };

    pub fn get_piece(&self, sq: Square, side_to_move: SideToMove) -> Option<Piece> {
        for i in 0..6 {
            if sq.intersects(self.pieces[side_to_move as usize][i]) {
                return Piece::from_index(i as u8);
            }
        }

        None
    }

    /// Makes a pseudo-legal move and returns a boolean
    /// indicating if the move was legal
    #[must_use]
    pub fn make_move(&mut self, mov: Move) -> bool {
        let piece = self.get_piece(mov.origin(), SideToMove::Side).unwrap();
        let pieces = &mut self.pieces[0];

        // move the piece
        pieces[piece as usize] ^= mov.origin().as_mask();

        let dest_piece = mov.flags().promo_piece().unwrap_or(piece);
        pieces[dest_piece as usize] ^= mov.dest().as_mask();

        self.move_index = if self.side_to_move == Color::White {
            dest_piece as u32 * 64 + mov.dest() as u32
        } else {
            dest_piece as u32 * 64 + mov.dest().flip_vertical() as u32
        };

        // captures
        if mov.flags().is_capture() {
            if mov.flags() == MoveFlags::EN_PASSANT {
                // rank of origin, file of destination
                let captured_index =
                    (mov.origin() as u8 & 0b111000) | (mov.dest() as u8 & 0b000111);
                self.pieces[1][0] ^= 1 << captured_index;
            } else {
                let dest_piece = self
                    .get_piece(mov.dest(), SideToMove::Other)
                    .unwrap();
                self.pieces[1][dest_piece as usize] ^= mov.dest().as_mask();
            }
        }

        let pieces = &mut self.pieces[0];
        let mut king_area = pieces[Piece::King as usize];
        if piece == Piece::King {
            self.castling &= 0b1100;

            if mov.flags() == MoveFlags::QUEENSIDE_CASTLE {
                pieces[Piece::Rook as usize] ^= 0b0000_1001;
                king_area = 0b0001_1100;
            } else if mov.flags() == MoveFlags::KINGSIDE_CASTLE {
                pieces[Piece::Rook as usize] ^= 0b1010_0000;
                king_area = 0b0111_0000;
            }
        }

        // update colors
        for c in 0..2 {
            let mut color = 0;
            for p in 0..6 {
                color |= self.pieces[c][p];
            }

            self.colors[c] = color;
        }

        // check for illegal move
        if self.is_area_attacked(king_area) {
            return false;
        }

        // remove castling rights
        let moved = mov.origin().as_mask() | mov.dest().as_mask();
        if Square::A1.intersects(moved) {
            self.castling &= 0b1110;
        }

        if Square::H1.intersects(moved) {
            self.castling &= 0b1101;
        }

        if Square::A8.intersects(moved) {
            self.castling &= 0b1011;
        }

        if Square::H8.intersects(moved) {
            self.castling &= 0b0111;
        }

        self.flip_board();

        // ep target halfway between origin and dest
        self.ep = if mov.flags() == MoveFlags::DOUBLE_PAWN_PUSH {
            mov.origin() as u8 + 32 // This is correct after flipping
        } else {
            64
        };

        // set 50 move rule
        self.fifty_moves = if piece == Piece::Pawn || mov.flags().is_capture() {
            0
        } else {
            self.fifty_moves + 1
        };

        true
    }

    /// # Safety
    /// The position must not be check
    pub unsafe fn make_null_move(&mut self) {
        self.ep = 64;
        self.fifty_moves += 1;
        self.flip_board();
    }

    pub fn white(&self) -> u64 {
        self.colors[0]
    }

    pub fn black(&self) -> u64 {
        self.colors[1]
    }

    pub fn pieces(&self) -> &[[u64; 6]; 2] {
        &self.pieces
    }

    pub fn side_to_move(&self) -> Color {
        self.side_to_move
    }

    pub fn colors(&self) -> &[u64; 2] {
        &self.colors
    }

    pub fn ep(&self) -> Option<Square> {
        Square::from_index(self.ep)
    }

    pub fn castling(&self) -> u8 {
        self.castling
    }

    pub fn fifty_moves(&self) -> u8 {
        self.fifty_moves
    }

    pub fn move_index(&self) -> u32 {
        self.move_index
    }

    pub fn is_check(&self) -> bool {
        self.is_area_attacked(self.pieces[0][5])
    }

    pub fn has_legal_ep(&self) -> bool {
        if self.ep == 64 {
            return false;
        }

        let mut buffer = MoveBuf::uninit();
        let moves = gen_moves(self, &mut buffer);

        moves
            .iter()
            .any(|mov| {
                if mov.mov.flags() != MoveFlags::EN_PASSANT {
                    return false;
                }

                let mut position = *self;
                position.make_move(mov.mov)
            })
    }

    pub fn from_fen(fen: &str) -> Option<Self> {
        let mut parts = fen.split_ascii_whitespace();
        let mut position = Self {
            pieces: [[0; 6]; 2],
            colors: [0; 2],
            side_to_move: Color::White,
            fifty_moves: 0,
            ep: 64,
            castling: 0,
            move_index: 0,
            padding: 0,
        };

        let mut file = 0;
        let mut rank = 7;

        // Placement of pieces
        for c in parts.next()?.bytes() {
            if file > 8 {
                return None;
            }

            match c {
                b'P' => position.pieces[0][0] |= 1 << (rank * 8 + file),
                b'N' => position.pieces[0][1] |= 1 << (rank * 8 + file),
                b'B' => position.pieces[0][2] |= 1 << (rank * 8 + file),
                b'R' => position.pieces[0][3] |= 1 << (rank * 8 + file),
                b'Q' => position.pieces[0][4] |= 1 << (rank * 8 + file),
                b'K' => position.pieces[0][5] |= 1 << (rank * 8 + file),
                b'p' => position.pieces[1][0] |= 1 << (rank * 8 + file),
                b'n' => position.pieces[1][1] |= 1 << (rank * 8 + file),
                b'b' => position.pieces[1][2] |= 1 << (rank * 8 + file),
                b'r' => position.pieces[1][3] |= 1 << (rank * 8 + file),
                b'q' => position.pieces[1][4] |= 1 << (rank * 8 + file),
                b'k' => position.pieces[1][5] |= 1 << (rank * 8 + file),
                b'1'..=b'8' => {
                    file += c - b'0';
                    continue;
                }
                b'/' => {
                    if file != 8 || rank == 0 {
                        return None;
                    }

                    file = 0;
                    rank -= 1;
                    continue;
                }
                b' ' => {
                    if file != 8 || rank != 0 {
                        return None;
                    }

                    break;
                }
                _ => return None,
            };

            file += 1;
        }

        // Calculate colours
        for i in 0..6 {
            position.colors[0] |= position.pieces[0][i];
            position.colors[1] |= position.pieces[1][i];
        }

        let flip = match parts.next()?.as_bytes() {
            b"w" => false,
            b"b" => true,
            _ => return None,
        };

        let castling = parts.next()?;
        position.castling = if castling == "-" {
            0b0000
        } else {
            if castling.len() > 4 {
                return None;
            }

            // Accept both regular and shredder fen castling.
            let mut castling_rights = 0b0000;
            for c in castling.bytes() {
                match c {
                    b'k' => castling_rights |= 0b1000,
                    b'q' => castling_rights |= 0b0100,
                    b'K' => castling_rights |= 0b0010,
                    b'Q' => castling_rights |= 0b0001,
                    _ => return None,
                }
            }
            castling_rights
        };

        let en_passant = parts.next()?;
        position.ep = if en_passant == "-" {
            64
        } else {
            en_passant.parse::<Square>().ok()? as u8
        };

        // Treat empty 50mr counter as 0
        position.fifty_moves = parts.next().map_or(Some(0), |x| x.parse::<u8>().ok())?;

        // Ignore full moves

        // flip if black
        if flip {
            if position.ep != 64 {
                position.ep ^= 0b111000;
            }

            position.flip_board();
        }

        Some(position)
    }

    pub fn hash(&self) -> u64 {
        // SAFETY: aes-ni and 64 bit required for build
        unsafe {
            use std::arch::x86_64::*;

            let ptr = self as *const _ as *const i64;
            let mut value =
                _mm_loadu_si128((&raw const self.fifty_moves).cast::<__m128i>().offset(-1));

            // pieces and color
            for i in (0..=12).rev() {
                value = _mm_aesenc_si128(value, _mm_loadu_si128(ptr.add(i).cast()));
            }

            _mm_cvtsi128_si64x(value) as u64
        }
    }

    pub fn pawn_hash(&self) -> u64 {
        // SAFETY: aes-ni and 64 bit required for build
        unsafe {
            use std::arch::x86_64::*;

            let mut value = _mm_set_epi64x(self.pieces[1][0] as _, self.pieces[0][0] as _);
            value = _mm_aesenc_si128(value, value);
            value = _mm_aesenc_si128(value, value);

            _mm_cvtsi128_si64x(value) as u64
        }
    }

    pub fn non_pawn_hash(&self, side: SideToMove) -> u64 {
        // SAFETY: aes-ni and 64 bit required for build
        unsafe {
            use std::arch::x86_64::*;

            let pieces = self.pieces[side as usize];
            let v1 = _mm_set_epi64x(pieces[2] as _, pieces[1] as _);
            let v2 = _mm_set_epi64x(pieces[4] as _, pieces[3] as _);
            let v3 = _mm_set_epi64x(pieces[3] as _, pieces[2] as _);
            let v4 = _mm_set_epi64x(pieces[5] as _, pieces[4] as _);

            let v1 = _mm_aesenc_si128(v1, v3);
            let v2 = _mm_aesenc_si128(v2, v4);

            let mut value = _mm_aesenc_si128(v1, v2);
            value = _mm_aesenc_si128(value, value);
            value = _mm_aesenc_si128(value, value);

            _mm_cvtsi128_si64x(value) as u64
        }
    }

    pub fn minor_piece_hash(&self) -> u64 {
        unsafe {
            let side = _mm_set_epi64x(self.pieces[0][2] as _, self.pieces[0][1] as _);
            let other = _mm_set_epi64x(self.pieces[1][2] as _, self.pieces[1][1] as _);

            let mut value = _mm_aesenc_si128(side, other);
            value = _mm_aesenc_si128(value, value);
            value = _mm_aesenc_si128(value, value);

            _mm_cvtsi128_si64(value) as u64
        }
    }

    pub fn material_hash(&self) -> u64 {
        // SAFETY: aes-ni and 64 bit required for build
        unsafe {
            use std::arch::x86_64::*;

            let mut data = [0_u8; 16];
            let ptr = self.pieces.as_ptr().cast::<u64>();
            for (i, v) in data.iter_mut().enumerate() {
                if i < 8 {
                    *v = (*(ptr.add(i))).count_ones() as u8;
                } else {
                    *v = (*(ptr.add(i - 4))).count_ones() as u8;
                }
            }

            let mut value = _mm_loadu_si128(data.as_ptr().cast());
            value = _mm_aesenc_si128(value, value);
            value = _mm_aesenc_si128(value, value);

            _mm_cvtsi128_si64x(value) as u64
        }
    }

    pub fn repetition_eq(&self, other: &Board) -> bool {
        self.repetition_eq_without_ep(other) && self.ep == other.ep
    }

    pub fn repetition_eq_without_ep(&self, other: &Board) -> bool {
        self.pieces == other.pieces
            && self.side_to_move == other.side_to_move
            && self.castling == other.castling
    }

    pub fn is_area_attacked(&self, area: Bitboard) -> bool {
        self.area_attacked_by(area).is_some()
    }

    pub fn area_attacked_by(&self, area: Bitboard) -> Option<(Piece, Bitboard)> {
        // Use xor to match asm implementation
        let attacks = (((area << 9) & !consts::A_FILE) | ((area & !consts::A_FILE) << 7)) & self.pieces[1][0];

        if attacks != 0 {
            return Some((Piece::Pawn, attacks));
        }

        self.area_attacked_by_non_pawns(area, &self.pieces[1])
    }

    #[must_use]
    pub fn see(mut self, mov: Move) -> i32 {
        let mut eval = 0;

        // Remove the captured piece
        if let Some(captured_piece) = self.get_piece(mov.dest(), SideToMove::Other) {
            eval = evaluate::PIECE_VALUES[captured_piece as usize];
        }

        // Remove the attacking piece
        let attacking_piece = self
            .get_piece(mov.origin(), SideToMove::Side)
            .unwrap();
        self.pieces[0][attacking_piece as usize] ^= mov.origin().as_mask();
        self.colors[0] ^= mov.origin().as_mask();

        let mut beta = eval;
        eval -= evaluate::PIECE_VALUES[attacking_piece as usize];
        let mut alpha = eval;

        loop {
            // Get piece opponent captures with
            if let Some((piece, attackers)) = self.area_attacked_by(mov.dest().as_mask()) {
                let attacker = if self.side_to_move == Color::White {
                    attackers.isolate_lowest_one()
                } else {
                    attackers.swap_bytes().isolate_lowest_one().swap_bytes()
                };
                self.pieces[1][piece as usize] ^= attacker;
                self.colors[0] ^= attacker;
                eval += evaluate::PIECE_VALUES[piece as usize];
            } else {
                return beta;
            }

            if eval <= alpha {
                return alpha;
            }

            beta = std::cmp::min(beta, eval);

            // Get piece we capture with
            let pawn_attacks = {
                let area = mov.dest().as_mask();
                let attacks = (((area >> 7) & !consts::A_FILE) | ((area & !consts::A_FILE) >> 9)) & self.pieces[0][0];

                (attacks != 0).then_some((Piece::Pawn, attacks))
            };

            if let Some((piece, attackers)) = pawn_attacks.or_else(|| self.area_attacked_by_non_pawns(mov.dest().as_mask(), &self.pieces[0])) {
                let attacker = if self.side_to_move == Color::White {
                    attackers.isolate_lowest_one()
                } else {
                    attackers.swap_bytes().isolate_lowest_one().swap_bytes()
                };
                self.pieces[0][piece as usize] ^= attacker;
                self.colors[0] ^= attacker;
                eval -= evaluate::PIECE_VALUES[piece as usize];
            } else {
                return alpha;
            }

            if eval >= beta {
                return beta;
            }

            alpha = std::cmp::max(alpha, eval);
        }
    }

    fn area_attacked_by_non_pawns(&self, area: Bitboard, enemy: &[Bitboard; 6]) -> Option<(Piece, Bitboard)> {
        // Use xor to match asm implementation
        let occ = self.colors[0] ^ self.colors[1];

        let move_fns = [
            movegen::knight_moves,
            movegen::bishop_moves,
            movegen::rook_moves,
            movegen::queen_moves,
            movegen::king_moves,
        ];

        for i in 1..6 {
            let attacks = move_fns[i - 1](area, occ) & enemy[i];
            if attacks != 0 {
                return Some((Piece::from_index(i as u8).unwrap(), attacks));
            }
        }

        None
    }


    /// Flips the board, including castling but ignoring ep
    fn flip_board(&mut self) {
        // flip board
        for i in 0..6 {
            let temp = self.pieces[0][i].swap_bytes();
            self.pieces[0][i] = self.pieces[1][i].swap_bytes();
            self.pieces[1][i] = temp;
        }

        {
            let temp = self.colors[0].swap_bytes();
            self.colors[0] = self.colors[1].swap_bytes();
            self.colors[1] = temp;
        }

        // set side to move
        self.side_to_move = match self.side_to_move {
            Color::White => Color::Black,
            Color::Black => Color::White,
        };

        self.castling = self.castling.wrapping_mul(0x44) >> 4;
    }
}

#[repr(u8)]
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
#[rustfmt::skip]
pub enum Square {
    A1, B1, C1, D1, E1, F1, G1, H1,
    A2, B2, C2, D2, E2, F2, G2, H2,
    A3, B3, C3, D3, E3, F3, G3, H3,
    A4, B4, C4, D4, E4, F4, G4, H4,
    A5, B5, C5, D5, E5, F5, G5, H5,
    A6, B6, C6, D6, E6, F6, G6, H6,
    A7, B7, C7, D7, E7, F7, G7, H7,
    A8, B8, C8, D8, E8, F8, G8, H8,
}

impl Square {
    #[rustfmt::skip]
    const STR_SQ: [&'static str; 64] = [
        "a1", "b1", "c1", "d1", "e1", "f1", "g1", "h1",
        "a2", "b2", "c2", "d2", "e2", "f2", "g2", "h2",
        "a3", "b3", "c3", "d3", "e3", "f3", "g3", "h3",
        "a4", "b4", "c4", "d4", "e4", "f4", "g4", "h4",
        "a5", "b5", "c5", "d5", "e5", "f5", "g5", "h5",
        "a6", "b6", "c6", "d6", "e6", "f6", "g6", "h6",
        "a7", "b7", "c7", "d7", "e7", "f7", "g7", "h7",
        "a8", "b8", "c8", "d8", "e8", "f8", "g8", "h8",
    ];

    pub const fn from_index(index: u8) -> Option<Square> {
        if index < 64 {
            // SAFETY: Squares in 0..64 are valid
            unsafe { Some(std::mem::transmute::<u8, Square>(index)) }
        } else {
            None
        }
    }

    pub const fn offset(self, offset: i8) -> Option<Square> {
        Self::from_index((self as u8).wrapping_add_signed(offset))
    }

    pub const fn flip_vertical(self) -> Square {
        Self::from_index(self as u8 ^ 0b111000).unwrap()
    }

    pub const fn as_mask(self) -> Bitboard {
        1 << self as u8
    }

    pub const fn intersects(self, bb: Bitboard) -> bool {
        bb & self.as_mask() != 0
    }
}

impl std::str::FromStr for Square {
    type Err = ();

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        Self::STR_SQ
            .iter()
            .position(|&x| x == s)
            .map_or(Err(()), |x| Self::from_index(x as u8).ok_or(()))
    }
}

impl fmt::Display for Square {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(Self::STR_SQ[*self as usize])
    }
}

#[repr(u8)]
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Color {
    White,
    Black,
}

#[repr(u8)]
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum SideToMove {
    Side,
    Other,
}

impl SideToMove {
    pub const fn other(self) -> SideToMove {
        match self {
            SideToMove::Side => SideToMove::Other,
            SideToMove::Other => SideToMove::Side,
        }
    }
}

#[repr(u8)]
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub enum Piece {
    Pawn,
    Knight,
    Bishop,
    Rook,
    Queen,
    King,
}

impl Piece {
    pub const fn from_index(index: u8) -> Option<Piece> {
        if index < 6 {
            // SAFETY: Pieces in 0..6 are valid
            unsafe { Some(std::mem::transmute::<u8, Piece>(index)) }
        } else {
            None
        }
    }
}

#[repr(transparent)]
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
/// Format:
/// Bits 5-0: origin square
/// Bits 11-6: destination square
/// Bits 15-12: flags
pub struct Move(pub NonZeroU16);

impl Move {
    pub fn new(origin: Square, dest: Square, flags: MoveFlags) -> Move {
        Move(NonZeroU16::new(origin as u16 | (dest as u16) << 6 | (flags.0 as u16) << 12).unwrap())
    }

    pub fn origin(self) -> Square {
        Square::from_index((self.0.get() & 0x3F) as u8).unwrap()
    }

    pub fn dest(self) -> Square {
        Square::from_index(((self.0.get() >> 6) & 0x3F) as u8).unwrap()
    }

    pub fn flags(self) -> MoveFlags {
        MoveFlags((self.0.get() >> 12) as u8)
    }

    pub fn to_string(self, color: Color) -> String {
        let (origin, dest) = if color == Color::White {
            (self.origin(), self.dest())
        } else {
            (self.origin().flip_vertical(), self.dest().flip_vertical())
        };

        const PROMOS: [&str; 4] = ["n", "b", "r", "q"];
        let promo = self
            .flags()
            .promo_piece()
            .map_or("", |p| PROMOS[p as usize - 1]);

        format!("{}{}{}", origin, dest, promo)
    }
}

/// Move flags
/// Format:
/// bit 0: double pawn push
/// bit 1: en passant
/// bit 2: queenside castle
/// bit 3: kingside castle
/// bit 4: capture (non ep)
/// bit 5: promo
/// bits 7-6: promo piece
#[repr(transparent)]
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug)]
pub struct MoveFlags(pub u8);

impl MoveFlags {
    pub const NONE: MoveFlags = MoveFlags(0b0);
    pub const DOUBLE_PAWN_PUSH: MoveFlags = MoveFlags(0b1);
    pub const QUEENSIDE_CASTLE: MoveFlags = MoveFlags(0b10);
    pub const KINGSIDE_CASTLE: MoveFlags = MoveFlags(0b11);
    pub const CAPTURE: MoveFlags = MoveFlags(0b0100);
    pub const PROMO: MoveFlags = MoveFlags(0b1000);
    pub const EN_PASSANT: MoveFlags = MoveFlags(Self::CAPTURE.0 | 0b1);

    pub const fn is_promo(self) -> bool {
        self.0 & Self::PROMO.0 != 0
    }

    pub const fn is_capture(self) -> bool {
        self.0 & Self::CAPTURE.0 != 0
    }

    pub const fn is_noisy(self) -> bool {
        self.0 & (Self::CAPTURE.0 | Self::PROMO.0) != 0
    }

    pub fn promo_piece(self) -> Option<Piece> {
        self.is_promo()
            .then(|| Piece::from_index((self.0 & 0b11) + 1).unwrap())
    }
}

#[repr(C)]
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct MovePlus {
    pub mov: Move,
    pub score: i16,
}

impl From<Move> for MovePlus {
    fn from(mov: Move) -> Self {
        Self { mov, score: 0 }
    }
}
