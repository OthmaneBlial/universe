const std = @import("std");
const ir = @import("../ir.zig");
const Memory = @import("../memory.zig").Memory;
const Cursor = struct {
    memory: *Memory,
    pc: u64,
    start: u64,
    rex: u8 = 0,
    word: bool = false,
    address32: bool = false,
    segment: @FieldType(ir.Address, "segment") = .none,
    fn byte(c: *Cursor) !u8 {
        if (c.pc - c.start >= 15) return error.InstructionTooLong;
        const b: u8 = @intCast(try c.memory.readInt(c.pc, 8, .execute));
        c.pc +%= 1;
        return b;
    }
    fn number(c: *Cursor, width: u7) !u64 {
        var v: u64 = 0;
        for (0..width / 8) |i| v |= @as(u64, try c.byte()) << @as(u6, @intCast(i * 8));
        return v;
    }
    fn displacement(c: *Cursor, width: u7) !i64 {
        return ir.signed(try c.number(width), width);
    }
    fn register(c: Cursor, code: u8, extension: u8, width: u7) ir.Operand {
        if (width == 8 and c.rex == 0 and code >= 4 and code <= 7) return .{ .reg = .{ .index = @intCast(code - 4), .high = true } };
        return ir.reg(@intCast(code | extension));
    }
    fn operands(c: *Cursor, width: u7) !struct { rm: ir.Operand, reg: ir.Operand, group: u3, byte: u8 } {
        const b = try c.byte();
        const mode = b >> 6;
        const r = (b >> 3) & 7;
        const rm = b & 7;
        const regop = c.register(r, if (c.rex & 4 != 0) 8 else 0, width);
        if (mode == 3) return .{ .rm = c.register(rm, if (c.rex & 1 != 0) 8 else 0, width), .reg = regop, .group = @intCast(r), .byte = b };
        var a = ir.Address{ .segment = c.segment, .width = if (c.address32) 32 else 64 };
        if (rm == 4) {
            const sib = try c.byte();
            const base = sib & 7;
            const index = (sib >> 3) & 7;
            a.scale = @intCast(sib >> 6);
            if (index != 4 or c.rex & 2 != 0) a.index = @intCast(index | (if (c.rex & 2 != 0) @as(u8, 8) else 0));
            if (base == 5 and mode == 0) a.displacement = try c.displacement(32) else a.base = @intCast(base | (if (c.rex & 1 != 0) @as(u8, 8) else 0));
        } else if (rm == 5 and mode == 0) {
            a.relative = true;
            a.displacement = try c.displacement(32);
        } else a.base = @intCast(rm | (if (c.rex & 1 != 0) @as(u8, 8) else 0));
        if (mode == 1) a.displacement += try c.displacement(8);
        if (mode == 2) a.displacement += try c.displacement(32);
        return .{ .rm = .{ .mem = a }, .reg = regop, .group = @intCast(r), .byte = b };
    }
};
fn condition(code: u4) ir.Condition {
    return switch (code) {
        0 => .overflow,
        1 => .no_overflow,
        2 => .below,
        3 => .above_equal,
        4 => .eq,
        5 => .ne,
        6 => .below_equal,
        7 => .above,
        8 => .sign,
        9 => .no_sign,
        10 => .parity,
        11 => .no_parity,
        12 => .lt,
        13 => .ge,
        14 => .le,
        15 => .gt,
    };
}
fn arithmetic(group: u3) ir.Op {
    return switch (group) {
        0 => .add,
        1 => .or_,
        2 => .adc,
        3 => .sbb,
        4 => .and_,
        5 => .sub,
        6 => .xor,
        7 => .cmp,
    };
}
pub fn decode(m: *Memory, pc: u64) !ir.Instruction {
    var c = Cursor{ .memory = m, .pc = pc, .start = pc };
    var op = try c.byte();
    var repeat: u8 = 0;
    var locked = false;
    while (true) {
        if (op >= 0x40 and op <= 0x4f) c.rex = op else if (op == 0x64 or op == 0x65) {
            c.segment = if (op == 0x64) .fs else .gs;
            c.rex = 0;
        } else if (op == 0x2e or op == 0x3e or op == 0x26 or op == 0x36) {
            c.rex = 0;
        } else if (op == 0x66) {
            c.word = true;
            c.rex = 0;
        } else if (op == 0x67) {
            c.address32 = true;
            c.rex = 0;
        } else if (op == 0xf0) {
            locked = true;
            c.rex = 0;
        } else if (op == 0xf3 or op == 0xf2) {
            repeat = op;
            c.rex = 0;
        } else break;
        op = try c.byte();
    }
    const string = op == 0xa4 or op == 0xa5 or op == 0xa6 or op == 0xa7 or (op >= 0xaa and op <= 0xaf);
    if (repeat != 0 and op != 0x0f and !string and op != 0x90 and !(repeat == 0xf3 and op == 0xc3)) return error.UnsupportedRepeatPrefix;
    const w: u7 = if (c.rex & 8 != 0) 64 else if (c.word) 16 else 32;
    var i = ir.Instruction{ .op = .nop, .width = w, .pc = pc };
    if (op <= 0x3d and op & 7 <= 5) {
        i.op = arithmetic(@intCast(op >> 3));
        if (op & 7 <= 3) {
            i.width = if (op & 1 == 0) 8 else w;
            const operands = try c.operands(i.width);
            i.dst = if (op & 2 == 0) operands.rm else operands.reg;
            i.src = if (op & 2 == 0) operands.reg else operands.rm;
        } else {
            i.width = if (op & 1 == 0) 8 else w;
            i.dst = ir.reg(0);
            const iw: u7 = if (i.width == 64) 32 else i.width;
            const v = try c.number(iw);
            i.src = ir.imm(if (i.width == 64) @bitCast(ir.signed(v, 32)) else v);
        }
    } else switch (op) {
        0x50...0x57 => {
            i.op = .push;
            i.width = if (c.word) 16 else 64;
            i.src = c.register(op - 0x50, if (c.rex & 1 != 0) 8 else 0, i.width);
        },
        0x58...0x5f => {
            i.op = .pop;
            i.width = if (c.word) 16 else 64;
            i.dst = c.register(op - 0x58, if (c.rex & 1 != 0) 8 else 0, i.width);
        },
        0x63 => {
            const o = try c.operands(32);
            i.op = .movsx;
            i.dst = o.reg;
            i.src = o.rm;
            i.source_width = 32;
        },
        0x68, 0x6a => {
            i.op = .push;
            i.width = if (c.word) 16 else 64;
            i.src = ir.imm(@bitCast(try c.displacement(if (op == 0x6a) 8 else if (c.word) 16 else 32)));
        },
        0x69, 0x6b => {
            const o = try c.operands(w);
            i.op = .imul;
            i.dst = o.reg;
            i.lhs = o.rm;
            i.src = ir.imm(@bitCast(try c.displacement(if (op == 0x6b) 8 else if (w == 16) 16 else 32)));
        },
        0x70...0x7f => {
            i.op = .branch;
            i.condition = condition(@intCast(op & 15));
            const d = try c.displacement(8);
            i.src = ir.imm(c.pc +% @as(u64, @bitCast(d)));
        },
        // JRCXZ (JECXZ with 0x67): branch when the count register is zero; flags are unchanged.
        0xe3 => {
            i.op = .branch;
            i.condition = .eq;
            i.width = if (c.address32) 32 else 64;
            i.lhs = ir.reg(1);
            i.rhs = ir.imm(0);
            const d = try c.displacement(8);
            i.src = ir.imm(c.pc +% @as(u64, @bitCast(d)));
        },
        0x80, 0x81, 0x83 => {
            i.width = if (op == 0x80) 8 else w;
            const o = try c.operands(i.width);
            i.op = arithmetic(o.group);
            i.dst = o.rm;
            const iw: u7 = if (op == 0x83) 8 else if (i.width == 64) 32 else i.width;
            const v = try c.number(iw);
            i.src = ir.imm(if (iw < i.width) @bitCast(ir.signed(v, iw)) else v);
        },
        0x84, 0x85 => {
            i.op = .test_;
            i.width = if (op == 0x84) 8 else w;
            const o = try c.operands(i.width);
            i.dst = o.rm;
            i.src = o.reg;
        },
        0x86, 0x87 => {
            i.op = .exchange;
            i.width = if (op == 0x86) 8 else w;
            const o = try c.operands(i.width);
            i.dst = o.rm;
            i.src = o.reg;
        },
        0x88...0x8b => {
            i.op = .mov;
            i.width = if (op & 1 == 0) 8 else w;
            const o = try c.operands(i.width);
            i.dst = if (op & 2 == 0) o.rm else o.reg;
            i.src = if (op & 2 == 0) o.reg else o.rm;
        },
        0x8d => {
            const o = try c.operands(w);
            if (o.rm != .mem) return error.InvalidInstruction;
            i.op = .lea;
            i.dst = o.reg;
            i.src = o.rm;
        },
        0x8f => {
            const o = try c.operands(if (c.word) 16 else 64);
            if (o.group != 0) return error.UnsupportedInstruction;
            i.op = .pop;
            i.width = if (c.word) 16 else 64;
            i.dst = o.rm;
        },
        0x90...0x97 => {
            if (op != 0x90 or c.rex & 1 != 0) {
                i.op = .exchange;
                i.dst = ir.reg(0);
                i.src = c.register(op - 0x90, if (c.rex & 1 != 0) 8 else 0, w);
                i.set_flags = false;
            }
        },
        0x98 => {
            i.op = .movsx;
            i.dst = ir.reg(0);
            i.src = ir.reg(0);
            i.source_width = w / 2;
        },
        0x99 => {
            i.op = .sign_extend;
        },
        0x9c, 0x9d => {
            i.op = if (op == 0x9c) .push_flags else .pop_flags;
            i.width = if (c.word) 16 else 64;
            i.set_flags = false;
        },
        0xa4...0xa7, 0xaa...0xaf => {
            i.width = if (op & 1 == 0) 8 else w;
            i.address_width = if (c.address32) 32 else 64;
            const source = ir.Operand{ .mem = .{ .index = 6, .index_width = i.address_width, .segment = c.segment } };
            const destination = ir.Operand{ .mem = .{ .index = 7, .index_width = i.address_width } };
            i.op = switch (op & 0xfe) {
                0xa4 => .string_move,
                0xa6 => .string_compare,
                0xaa => .string_store,
                0xac => .string_load,
                0xae => .string_scan,
                else => unreachable,
            };
            i.dst = if (i.op == .string_load or i.op == .string_scan) ir.reg(0) else if (i.op == .string_compare) source else destination;
            i.src = if (i.op == .string_store) ir.reg(0) else if (i.op == .string_scan or i.op == .string_compare) destination else source;
            if (repeat != 0) i.repeat = if (i.op != .string_compare and i.op != .string_scan) .count else if (repeat == 0xf3) .equal else .not_equal;
        },
        0xa8, 0xa9 => {
            i.op = .test_;
            i.width = if (op == 0xa8) 8 else w;
            i.dst = ir.reg(0);
            const iw: u7 = if (i.width == 64) 32 else i.width;
            i.src = ir.imm(@bitCast(ir.signed(try c.number(iw), iw)));
        },
        0xb0...0xbf => {
            i.op = .mov;
            i.width = if (op < 0xb8) 8 else w;
            i.dst = c.register(op & 7, if (c.rex & 1 != 0) 8 else 0, i.width);
            i.src = ir.imm(try c.number(i.width));
        },
        0xc0, 0xc1, 0xd0...0xd3 => {
            i.width = if (op & 1 == 0) 8 else w;
            const o = try c.operands(i.width);
            i.dst = o.rm;
            i.op = switch (o.group) {
                0 => .rol,
                1 => .ror,
                2 => .rcl,
                3 => .rcr,
                4, 6 => .shl,
                5 => .shr,
                7 => .sar,
            };
            i.src = if (op == 0xc0 or op == 0xc1) ir.imm(try c.byte()) else if (op == 0xd0 or op == 0xd1) ir.imm(1) else ir.reg(1);
        },
        0xc2, 0xc3 => {
            i.op = .ret;
            i.width = 64;
            i.src = ir.imm(if (op == 0xc2) try c.number(16) else 0);
        },
        0xc6, 0xc7 => {
            i.op = .mov;
            i.width = if (op == 0xc6) 8 else w;
            const o = try c.operands(i.width);
            if (o.group != 0) return error.UnsupportedInstruction;
            i.dst = o.rm;
            const iw: u7 = if (i.width == 64) 32 else i.width;
            const v = try c.number(iw);
            i.src = ir.imm(if (i.width == 64) @bitCast(ir.signed(v, 32)) else v);
        },
        0xc9 => {
            i.op = .pop;
            i.dst = ir.reg(5);
            i.lhs = ir.reg(5);
            i.width = 64;
        },
        0xe8, 0xe9, 0xeb => {
            i.op = if (op == 0xe8) .call else .branch;
            i.width = 64;
            const d = try c.displacement(if (op == 0xeb) 8 else 32);
            i.src = ir.imm(c.pc +% @as(u64, @bitCast(d)));
        },
        0xf6, 0xf7 => {
            i.width = if (op == 0xf6) 8 else w;
            const o = try c.operands(i.width);
            i.dst = o.rm;
            i.op = switch (o.group) {
                0 => .test_,
                2 => .not_,
                3 => .neg,
                4 => .mul,
                5 => .imul,
                6 => .div,
                7 => .idiv,
                else => return error.UnsupportedInstruction,
            };
            if (o.group == 0) {
                const iw: u7 = if (i.width == 64) 32 else i.width;
                i.src = ir.imm(@bitCast(ir.signed(try c.number(iw), iw)));
            } else if (o.group >= 4) {
                i.src = o.rm;
                i.dst = .none;
            }
        },
        0xf5, 0xf8, 0xf9 => {
            i.op = .carry; // CMC, CLC and STC.
            i.src = ir.imm(if (op == 0xf5) 2 else op & 1);
        },
        0x9e, 0x9f => i.op = if (op == 0x9e) .store_flags else .load_flags, // SAHF and LAHF.
        0xa0...0xa3 => {
            i.op = .mov;
            i.width = if (op & 1 == 0) 8 else w;
            // The only instruction with a full 64-bit absolute address.
            const memory = ir.Operand{ .mem = .{ .displacement = @bitCast(try c.number(if (c.address32) 32 else 64)), .segment = c.segment } };
            i.dst = if (op < 0xa2) ir.reg(0) else memory;
            i.src = if (op < 0xa2) memory else ir.reg(0);
        },
        0xfc, 0xfd => {
            i.op = .direction;
            i.src = ir.imm(op & 1);
        },
        0xfe, 0xff => {
            i.width = if (op == 0xfe) 8 else w;
            const o = try c.operands(i.width);
            i.dst = o.rm;
            i.op = switch (o.group) {
                0 => .inc,
                1 => .dec,
                2 => .call,
                4 => .branch,
                6 => .push,
                else => return error.UnsupportedInstruction,
            };
            if (o.group >= 2) {
                if (op == 0xfe) return error.UnsupportedInstruction;
                i.src = o.rm;
                i.dst = .none;
                i.width = 64;
            }
        },
        0x9b => {
            i.op = .x87;
            i.width = 64;
            i.encoding = 0x9b;
        },
        0xd8...0xdf => {
            const o = try c.operands(64);
            i.encoding = (@as(u32, op) << 8) | o.byte;
            if (!@import("../x87.zig").supported(@intCast(i.encoding))) return error.UnsupportedInstruction;
            i.op = .x87;
            i.width = 64;
            if (o.rm == .mem and (op == 0xd9 or op == 0xdd) and (o.group == 4 or o.group == 6)) i.width = if (c.word) 16 else 32;
            if (o.rm == .mem) i.src = o.rm;
        },
        0x0f => try decodeExtended(&c, &i, w, repeat),
        else => return error.UnsupportedInstruction,
    }
    if (locked) {
        if (i.dst != .mem) return error.InvalidLockPrefix;
        switch (i.op) {
            .add, .sub, .adc, .sbb, .and_, .or_, .xor, .inc, .dec, .neg, .not_, .xadd, .cmpxchg, .cmpxchg_pair, .exchange, .bit_set, .bit_reset, .bit_complement => {},
            else => return error.InvalidLockPrefix,
        }
    }
    i.next = c.pc;
    return i;
}

fn decodeExtended(c: *Cursor, i: *ir.Instruction, w: u7, repeat: u8) !void {
    const ext = try c.byte();
    const float_arithmetic = ext == 0x51 or ext == 0x52 or ext == 0x53 or ext == 0x58 or ext == 0x59 or ext == 0x5a or ext == 0x5b or ext == 0x5c or ext == 0x5d or ext == 0x5e or ext == 0x5f or ext == 0xc2 or ext == 0x2a or ext == 0x2c or ext == 0x2d or ext == 0xe6;
    const scalar_move = (ext == 0x10 or ext == 0x11) and (repeat == 0xf2 or repeat == 0xf3);
    const sse3_move = (ext == 0x12 and (repeat == 0xf2 or repeat == 0xf3)) or (ext == 0x16 and repeat == 0xf3) or (ext == 0xf0 and repeat == 0xf2);
    const sse3_arithmetic = (ext == 0x7c or ext == 0x7d or ext == 0xd0) and repeat == 0xf2;
    const popcnt = ext == 0xb8 and repeat == 0xf3;
    if (repeat != 0 and ext != 0x1e and ext != 0x38 and ext != 0x6f and ext != 0x7f and ext != 0x70 and ext != 0x7e and ext != 0xd6 and !(repeat == 0xf3 and (ext == 0xbc or ext == 0xbd)) and !(float_arithmetic and (repeat == 0xf2 or repeat == 0xf3)) and !scalar_move and !sse3_move and !sse3_arithmetic and !popcnt) return error.UnsupportedRepeatPrefix;
    if (!c.word and repeat == 0) switch (ext) {
        0x60...0x6b, 0x6e, 0x6f, 0x70, 0x71...0x76, 0x7e, 0x7f, 0xc4, 0xc5, 0xd1, 0xd2, 0xd3, 0xd4, 0xd5, 0xd7, 0xd8, 0xd9, 0xda, 0xdb, 0xdc, 0xdd, 0xde, 0xdf, 0xe0, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5, 0xe7, 0xe8, 0xe9, 0xea, 0xeb, 0xec, 0xed, 0xee, 0xef, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe => return decodeMmx(c, i, ext),
        else => {},
    };
    switch (ext) {
        0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x28, 0x29, 0x2a, 0x2b, 0x2c, 0x2d, 0x2e, 0x2f, 0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x5b, 0x5c, 0x5d, 0x5e, 0x5f, 0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x6b, 0x6c, 0x6d, 0x6e, 0x6f, 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x7c, 0x7d, 0x7e, 0x7f, 0xc2, 0xc4, 0xc5, 0xc6, 0xd0, 0xd1, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xdb, 0xdc, 0xdd, 0xde, 0xdf, 0xe0, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xeb, 0xec, 0xed, 0xee, 0xef, 0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe => try decodeVector(c, i, ext, repeat),
        0x77 => {
            i.op = .emms;
            i.set_flags = false;
        },
        0xc3 => {
            if (c.word) return error.UnsupportedInstruction;
            const o = try c.operands(w);
            if (o.rm != .mem) return error.UnsupportedInstruction;
            // Streaming hints use ordinary synchronous guest writes.
            i.op = .mov;
            i.dst = o.rm;
            i.src = o.reg;
            i.set_flags = false;
        },
        0xae => {
            const o = try c.operands(64);
            if (o.rm == .reg and o.group >= 5 and !c.word and repeat == 0) {
                // Guest memory is synchronous on one thread; LFENCE/MFENCE/SFENCE
                // need no extra ordering until guest concurrency is implemented.
                i.op = .nop;
                return;
            }
            if (o.rm != .mem or o.group > 3) return error.UnsupportedInstruction;
            i.op = switch (o.group) {
                0 => .fxsave,
                1 => .fxrstor,
                2 => .ldmxcsr,
                3 => .stmxcsr,
                else => unreachable,
            };
            i.src = o.rm;
            i.width = if (c.rex & 8 != 0) 64 else 32;
            i.set_flags = false;
        },
        0x05 => {
            i.op = .syscall;
            i.width = 64;
        },
        0xa2 => {
            i.op = .cpuid;
            i.width = 32;
            i.set_flags = false;
        },
        0x31 => {
            i.op = .rdtsc;
            i.width = 32;
            i.set_flags = false;
        },
        0x38 => try decodeExtended38(c, i, repeat),
        0x3a => try decodeExtended3A(c, i, repeat),
        0x0d, 0x18 => {
            const o = try c.operands(64);
            if (o.rm != .mem or o.group > 3) return error.UnsupportedInstruction;
            // Cache prefetch hints do not read guest data or fault on their target.
        },
        0x1e => {
            const b = try c.byte();
            if (repeat != 0xf3 or (b != 0xfa and !(b >= 0xc8 and b <= 0xcf and !c.word))) return error.UnsupportedInstruction;
            // RDSSPD/Q is a NOP while CET shadow stacks are disabled.
        },
        0x1f => {
            const o = try c.operands(w);
            if (o.group != 0) return error.UnsupportedInstruction;
        },
        0x40...0x4f => {
            const o = try c.operands(w);
            i.op = .cmov;
            i.dst = o.reg;
            i.src = o.rm;
            i.condition = condition(@intCast(ext & 15));
        },
        0x80...0x8f => {
            i.op = .branch;
            i.condition = condition(@intCast(ext & 15));
            const d = try c.displacement(32);
            i.src = ir.imm(c.pc +% @as(u64, @bitCast(d)));
        },
        0x90...0x9f => {
            const o = try c.operands(8);
            i.op = .setcc;
            i.dst = o.rm;
            i.width = 8;
            i.condition = condition(@intCast(ext & 15));
        },
        0xa4, 0xa5, 0xac, 0xad => {
            const o = try c.operands(w);
            i.op = if (ext < 0xac) .shld else .shrd;
            i.dst = o.rm;
            i.rhs = o.reg;
            i.src = if (ext & 1 == 0) ir.imm(try c.byte()) else ir.reg(1);
        },
        0xa3, 0xab, 0xb3, 0xbb, 0xba => {
            const o = try c.operands(w);
            i.dst = o.rm;
            i.src = if (ext == 0xba) ir.imm(try c.byte()) else o.reg;
            const group = if (ext == 0xba) o.group else switch (ext) {
                0xa3 => @as(u3, 4),
                0xab => 5,
                0xb3 => 6,
                0xbb => 7,
                else => unreachable,
            };
            i.op = switch (group) {
                4 => .bit_test,
                5 => .bit_set,
                6 => .bit_reset,
                7 => .bit_complement,
                else => return error.InvalidInstruction,
            };
        },
        0xbc, 0xbd => {
            const o = try c.operands(w);
            i.op = if (repeat == 0xf3) (if (ext == 0xbc) .count_trailing_zeros else .count_leading_zeros) else if (ext == 0xbc) .bit_scan_forward else .bit_scan_reverse;
            i.dst = o.reg;
            i.src = o.rm;
        },
        0xb0, 0xb1, 0xc0, 0xc1 => {
            i.width = if (ext == 0xb0 or ext == 0xc0) 8 else w;
            const o = try c.operands(i.width);
            i.op = if (ext >= 0xc0) .xadd else .cmpxchg;
            i.dst = o.rm;
            i.src = o.reg;
        },
        0xc7 => {
            const o = try c.operands(64);
            if (o.group != 1 or o.rm != .mem) return error.UnsupportedInstruction;
            i.op = .cmpxchg_pair;
            i.width = 64;
            i.source_width = if (c.rex & 8 != 0) 64 else 32;
            i.dst = o.rm;
        },
        0xb8 => {
            if (repeat != 0xf3) return error.UnsupportedInstruction;
            const o = try c.operands(w);
            i.op = .popcount;
            i.dst = o.reg;
            i.src = o.rm;
        },
        0xc8...0xcf => {
            if (w == 16) return error.UnsupportedInstruction;
            i.op = .byte_swap;
            i.dst = ir.reg(@as(u6, @intCast(ext & 7)) | (if (c.rex & 1 != 0) @as(u6, 8) else 0));
        },
        0xaf => {
            const o = try c.operands(w);
            i.op = .imul;
            i.dst = o.reg;
            i.src = o.rm;
        },
        0xb6, 0xb7, 0xbe, 0xbf => {
            i.source_width = if (ext & 1 == 0) 8 else 16;
            const o = try c.operands(i.source_width);
            i.op = if (ext < 0xbe) .movzx else .movsx;
            i.dst = ir.reg(@as(u6, o.group) | (if (c.rex & 4 != 0) @as(u6, 8) else 0));
            i.src = o.rm;
        },
        else => return error.UnsupportedInstruction,
    }
}

fn decodeExtended38(c: *Cursor, i: *ir.Instruction, repeat: u8) !void {
    const ext = try c.byte();
    if (repeat == 0xf2 and (ext == 0xf0 or ext == 0xf1)) {
        const destination_width: u7 = if (c.rex & 8 != 0) 64 else 32;
        const source_width: u7 = if (ext == 0xf0) 8 else if (c.rex & 8 != 0) 64 else if (c.word) 16 else 32;
        const o = try c.operands(destination_width);
        var source = o.rm;
        if (source_width == 8 and c.rex == 0 and source == .reg and source.reg.index >= 4 and source.reg.index <= 7) {
            source.reg.index -= 4;
            source.reg.high = true;
        }
        i.op = .crc32;
        i.width = destination_width;
        i.source_width = source_width;
        i.dst = o.reg;
        i.src = source;
        i.set_flags = false;
        return;
    }
    const element: u4 = switch (ext) {
        0x10, 0x17, 0x2a => 1,
        0x14 => 4,
        0x15 => 8,
        0x00, 0x04, 0x08, 0x1c, 0x38, 0x3c => 1,
        0x01, 0x03, 0x05, 0x07, 0x09, 0x0b, 0x1d => 2,
        0x3a, 0x3e => 2,
        0x39, 0x3b, 0x3d, 0x3f, 0x40 => 4,
        0x02, 0x06 => 4,
        0x0a, 0x1e => 4,
        0x28, 0x37 => 8,
        0x29 => 8,
        0x2b, 0x41 => 2,
        0x20, 0x30 => 2,
        0x21, 0x23, 0x31, 0x33 => 4,
        0x22, 0x24, 0x25, 0x32, 0x34, 0x35 => 8,
        else => return error.UnsupportedInstruction,
    };
    if (repeat != 0 or (!c.word and ext > 0x0b and !(ext >= 0x1c and ext <= 0x1e))) return error.UnsupportedInstruction;
    const o = try c.operands(32);
    if (ext == 0x2a and o.rm == .reg) return error.UnsupportedInstruction;
    i.op = switch (ext) {
        0x2a => .vector_mov,
        0x10, 0x14, 0x15 => .vector_blend_variable,
        0x00 => .vector_shuffle_bytes,
        0x01, 0x02 => .vector_horizontal_add,
        0x03 => .vector_horizontal_add_saturate_signed,
        0x04 => .vector_madd_unsigned_signed_sat,
        0x05, 0x06 => .vector_horizontal_sub,
        0x07 => .vector_horizontal_sub_saturate_signed,
        0x08...0x0a => .vector_sign,
        0x0b => .vector_mul_high_round,
        0x1c...0x1e => .vector_abs,
        0x29 => .vector_compare_equal,
        0x37 => .vector_compare_greater_signed,
        0x38 => .vector_min_signed,
        0x3c => .vector_max_signed,
        0x39 => .vector_min_signed,
        0x3a => .vector_min_unsigned,
        0x3b => .vector_min_unsigned,
        0x3d => .vector_max_signed,
        0x3e => .vector_max_unsigned,
        0x3f => .vector_max_unsigned,
        0x40 => .vector_mul_low_dword,
        0x20...0x25, 0x30...0x35 => .vector_extend,
        0x17 => .vector_test,
        0x28 => .vector_mul_signed_even_dword,
        0x2b => .vector_pack_unsigned_word,
        0x41 => .vector_minpos_unsigned_word,
        else => unreachable,
    };
    const extends = (ext >= 0x20 and ext <= 0x25) or (ext >= 0x30 and ext <= 0x35);
    if (extends) {
        i.source_width = switch (ext & 0x0f) {
            0 => 64,
            1 => 32,
            2 => 16,
            3 => 64,
            4 => 32,
            5 => 64,
            else => unreachable,
        };
        i.sign_result = ext < 0x30;
    }
    i.vector_element = element;
    i.dst = .{ .vector = @intCast(o.reg.reg.index) };
    i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
    i.vector_aligned = !(extends or ext == 0x10 or ext == 0x14 or ext == 0x15 or ext == 0x17 or ext == 0x28 or ext == 0x2b or ext == 0x41);
    i.set_flags = ext == 0x17;
    if (!c.word) mmxOperands(i);
}

fn decodeExtended3A(c: *Cursor, i: *ir.Instruction, repeat: u8) !void {
    const ext = try c.byte();
    if (repeat != 0 or (!c.word and ext != 0x0f)) return error.UnsupportedInstruction;
    switch (ext) {
        0x08...0x0b => {
            const o = try c.operands(32);
            i.op = .vector_round;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (ext == 0x09 or ext == 0x0b) 8 else 4;
            i.vector_bytes = if (ext == 0x0a) 4 else if (ext == 0x0b) 8 else 16;
            i.shuffle = try c.byte();
        },
        0x0c...0x0f => {
            const o = try c.operands(32);
            i.op = if (ext == 0x0f) .vector_align_right else .vector_blend;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = switch (ext) {
                0x0c => 4,
                0x0d => 8,
                0x0e => 2,
                else => 1,
            };
            i.shuffle = try c.byte();
            i.vector_aligned = ext == 0x0f;
        },
        0x40, 0x41 => {
            const o = try c.operands(32);
            i.op = .vector_dot;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (ext == 0x40) 4 else 8;
            i.shuffle = try c.byte();
        },
        0x14...0x17 => {
            const element: u4 = switch (ext) {
                0x14 => 1,
                0x15 => 2,
                0x16 => if (c.rex & 8 != 0) 8 else 4,
                0x17 => 4,
                else => unreachable,
            };
            const source_width: u7 = @as(u7, element) * 8;
            const o = try c.operands(64);
            i.op = .vector_to_scalar;
            i.dst = o.rm;
            i.src = .{ .vector = @intCast(o.reg.reg.index) };
            i.source_width = source_width;
            i.width = if (o.rm == .reg) (if (element == 8) 64 else 32) else source_width;
            i.vector_index = @intCast((try c.byte()) & (16 / @as(u8, element) - 1));
        },
        0x20, 0x22 => {
            const element: u4 = if (ext == 0x20) 1 else if (c.rex & 8 != 0) 8 else 4;
            const o = try c.operands(if (element == 8) 64 else 32);
            i.op = .vector_insert_lane;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = o.rm;
            i.vector_element = element;
            i.vector_index = @intCast((try c.byte()) & (16 / @as(u8, element) - 1));
            i.vector_aligned = false;
        },
        0x21 => {
            const o = try c.operands(32);
            i.op = .vector_insert_ps;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.shuffle = try c.byte();
            i.vector_aligned = false;
        },
        0x42 => {
            const o = try c.operands(32);
            i.op = .vector_mpsadbw;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.shuffle = try c.byte();
            i.vector_aligned = false;
        },
        else => return error.UnsupportedInstruction,
    }
    i.set_flags = false;
    if (!c.word) mmxOperands(i);
}

fn decodeMmx(c: *Cursor, i: *ir.Instruction, ext: u8) !void {
    // MMX lane operations and stores share their 66-prefixed SSE semantics.
    c.word = true;
    defer c.word = false;
    try decodeVector(c, i, ext, 0);
    if (i.op == .vector_byte_shl or i.op == .vector_byte_shr) return error.InvalidInstruction;
    if (ext == 0x70) i.vector_element = 2;
    if (ext == 0xc4 or ext == 0xc5) i.vector_index &= 3;
    mmxOperands(i);
}

fn mmxOperands(i: *ir.Instruction) void {
    i.vector_bytes = 8;
    i.vector_aligned = false;
    if (i.dst == .vector) i.dst.vector = 16 + (i.dst.vector & 7);
    if (i.src == .vector) i.src.vector = 16 + (i.src.vector & 7);
    if (i.lhs) |*lhs| if (lhs.* == .vector) {
        lhs.vector = 16 + (lhs.vector & 7);
    };
}

fn decodeVector(c: *Cursor, i: *ir.Instruction, ext: u8, repeat: u8) !void {
    const float_arithmetic = ext == 0x51 or ext == 0x52 or ext == 0x53 or ext == 0x58 or ext == 0x59 or ext == 0x5a or ext == 0x5b or ext == 0x5c or ext == 0x5d or ext == 0x5e or ext == 0x5f or ext == 0xc2 or ext == 0x2a or ext == 0x2c or ext == 0x2d or ext == 0xe6;
    const scalar_move = (ext == 0x10 or ext == 0x11) and (repeat == 0xf2 or repeat == 0xf3);
    const sse3_move = (ext == 0x12 and (repeat == 0xf2 or repeat == 0xf3)) or (ext == 0x16 and repeat == 0xf3) or (ext == 0xf0 and repeat == 0xf2);
    if (c.word and repeat != 0 and !float_arithmetic and !scalar_move and !sse3_move) return error.UnsupportedRepeatPrefix;
    switch (ext) {
        0xf7 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            if (o.rm != .reg) return error.UnsupportedInstruction;
            i.op = .vector_mask_store;
            i.dst = .{ .mem = .{ .base = 7, .width = if (c.address32) 32 else 64, .segment = c.segment } };
            i.src = .{ .vector = @intCast(o.reg.reg.index) };
            i.lhs = .{ .vector = @intCast(o.rm.reg.index) };
            i.set_flags = false;
        },
        0x2b, 0xe7 => {
            if (repeat != 0 or (ext == 0xe7 and !c.word)) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            if (o.rm != .mem) return error.UnsupportedInstruction;
            i.op = .vector_mov;
            i.dst = o.rm;
            i.src = .{ .vector = @intCast(o.reg.reg.index) };
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0x7c, 0x7d, 0xd0 => {
            if (!(repeat == 0xf2 and !c.word) and !(repeat == 0 and c.word)) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = switch (ext) {
                0x7c => .vector_float_horizontal_add,
                0x7d => .vector_float_horizontal_sub,
                0xd0 => .vector_float_add_sub,
                else => unreachable,
            };
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (repeat == 0xf2) 4 else 8;
            i.vector_bytes = 16;
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0x12, 0x13, 0x16, 0x17 => {
            const o = try c.operands(64);
            const regop = ir.Operand{ .vector = @intCast(o.reg.reg.index) };
            const rmop: ir.Operand = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            if (sse3_move) {
                if (c.word) return error.UnsupportedInstruction;
                i.op = .vector_duplicate_lanes;
                i.dst = regop;
                i.src = rmop;
                i.vector_element = if (ext == 0x12 and repeat == 0xf2) 8 else 4;
                i.vector_high = ext == 0x16;
            } else {
                if (repeat != 0 or ((c.word or ext & 1 != 0) and o.rm == .reg)) return error.UnsupportedInstruction;
                i.width = 64;
                i.vector_element = 8;
                if (ext & 1 == 0) {
                    i.op = .vector_insert_lane;
                    i.dst = regop;
                    i.src = rmop;
                    i.vector_index = if (ext == 0x16) 1 else 0;
                    i.vector_high = ext == 0x12 and o.rm == .reg;
                } else {
                    i.op = .vector_to_scalar;
                    i.dst = o.rm;
                    i.src = regop;
                    i.vector_index = if (ext == 0x17) 1 else 0;
                }
            }
            i.set_flags = false;
        },
        0xf0 => {
            if (c.word or repeat != 0xf2) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            if (o.rm != .mem) return error.UnsupportedInstruction;
            i.op = .vector_mov;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = o.rm;
            i.vector_bytes = 16;
            i.vector_aligned = false;
            i.set_flags = false;
        },
        0x10, 0x11 => if (scalar_move) {
            if (c.word) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            const regop = ir.Operand{ .vector = @intCast(o.reg.reg.index) };
            const rmop: ir.Operand = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.op = .vector_move_scalar;
            i.dst = if (ext == 0x10) regop else rmop;
            i.src = if (ext == 0x10) rmop else regop;
            i.vector_element = if (repeat == 0xf3) 4 else 8;
            i.vector_bytes = @intCast(i.vector_element);
            i.set_flags = false;
        } else {
            const o = try c.operands(32);
            const regop = ir.Operand{ .vector = @intCast(o.reg.reg.index) };
            const rmop: ir.Operand = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.op = .vector_mov;
            i.vector_aligned = false;
            i.set_flags = false;
            i.dst = if (ext == 0x11) rmop else regop;
            i.src = if (ext == 0x11) regop else rmop;
        },
        0x2a => {
            if (repeat == 0) {
                const o = try c.operands(64);
                i.op = if (c.word) .vector_packed_int_to_double else .vector_packed_int_to_float;
                i.dst = .{ .vector = @intCast(o.reg.reg.index) };
                i.src = if (o.rm == .reg) .{ .vector = @intCast(16 + (o.rm.reg.index & 7)) } else o.rm;
                i.vector_bytes = if (c.word) 16 else 8;
                i.set_flags = false;
                return;
            }
            if (c.word or repeat != 0xf2 and repeat != 0xf3) return error.UnsupportedInstruction;
            const width: u7 = if (c.rex & 8 != 0) 64 else 32;
            const o = try c.operands(width);
            i.op = .vector_int_to_float;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = o.rm;
            i.width = width;
            i.vector_element = if (repeat == 0xf2) 8 else 4;
            i.vector_bytes = @as(u5, i.vector_element);
            i.set_flags = false;
        },
        0x2c, 0x2d => {
            if (repeat == 0) {
                const o = try c.operands(64);
                i.op = if (c.word) (if (ext == 0x2c) .vector_packed_double_to_int_trunc else .vector_packed_double_to_int) else if (ext == 0x2c) .vector_packed_float_to_int_trunc else .vector_packed_float_to_int;
                i.dst = .{ .vector = @intCast(16 + (o.reg.reg.index & 7)) };
                i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
                i.vector_bytes = if (c.word) 16 else 8;
                i.vector_aligned = c.word;
                i.set_flags = false;
                return;
            }
            if (c.word or repeat != 0xf2 and repeat != 0xf3) return error.UnsupportedInstruction;
            const width: u7 = if (c.rex & 8 != 0) 64 else 32;
            const o = try c.operands(width);
            i.op = if (ext == 0x2c) .vector_float_to_int_trunc else .vector_float_to_int;
            i.dst = o.reg;
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.width = width;
            i.vector_element = if (repeat == 0xf2) 8 else 4;
            i.vector_bytes = @as(u5, i.vector_element);
            i.set_flags = false;
        },
        0x5b => {
            if (c.word and repeat != 0 or !c.word and repeat != 0 and repeat != 0xf3) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = if (c.word) .vector_packed_float_to_int else if (repeat == 0xf3) .vector_packed_float_to_int_trunc else .vector_packed_int_to_float;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = 4;
            i.vector_bytes = 16;
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0x5a => {
            const op: ir.Op = if (!c.word and repeat == 0) .vector_float_to_double else if (c.word and repeat == 0) .vector_double_to_float else if (!c.word and repeat == 0xf3) .vector_float_to_double_scalar else if (!c.word and repeat == 0xf2) .vector_double_to_float_scalar else return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = op;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = 4;
            i.vector_bytes = 16;
            i.vector_aligned = op == .vector_double_to_float;
            i.set_flags = false;
        },
        0xe6 => {
            i.op = if (c.word and repeat == 0) .vector_packed_double_to_int_trunc else if (repeat == 0xf2 and !c.word) .vector_packed_double_to_int else if (repeat == 0xf3 and !c.word) .vector_packed_int_to_double else return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_bytes = 16;
            i.vector_aligned = repeat != 0xf3;
            i.set_flags = false;
        },
        0x2e, 0x2f => {
            if (repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = .vector_float_compare_flags;
            i.sign_result = ext == 0x2f; // COMI signals on quiet NaNs; UCOMI only on signaling NaNs.
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (c.word) 8 else 4;
            i.vector_bytes = @as(u5, i.vector_element);
            i.set_flags = false;
        },
        0x51, 0x52, 0x53, 0x58, 0x59, 0x5c, 0x5d, 0x5e, 0x5f => {
            if (repeat != 0 and repeat != 0xf2 and repeat != 0xf3 or c.word and repeat != 0) return error.UnsupportedInstruction;
            if ((ext == 0x52 or ext == 0x53) and (c.word or repeat == 0xf2)) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = switch (ext) {
                0x58 => .vector_float_add,
                0x5c => .vector_float_sub,
                0x59 => .vector_float_mul,
                0x5e => .vector_float_div,
                0x51 => .vector_float_sqrt,
                0x52 => .vector_float_reciprocal_sqrt,
                0x53 => .vector_float_reciprocal,
                0x5d => .vector_float_min,
                0x5f => .vector_float_max,
                else => unreachable,
            };
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (c.word or repeat == 0xf2) 8 else 4;
            i.vector_bytes = if (repeat == 0) 16 else @as(u5, i.vector_element);
            i.vector_aligned = repeat == 0;
            i.set_flags = false;
        },
        0x14, 0x15 => {
            if (repeat != 0) return error.UnsupportedRepeatPrefix;
            const o = try c.operands(32);
            i.op = if (ext == 0x14) .vector_unpack_low else .vector_unpack_high;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (c.word) 8 else 4;
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0x50 => {
            if (repeat != 0) return error.UnsupportedRepeatPrefix;
            const o = try c.operands(32);
            if (o.rm != .reg) return error.InvalidInstruction;
            i.op = .vector_mask;
            i.dst = o.reg;
            i.src = .{ .vector = @intCast(o.rm.reg.index) };
            i.vector_element = if (c.word) 8 else 4;
            i.width = 32;
            i.set_flags = false;
        },
        0xc6 => {
            if (repeat != 0) return error.UnsupportedRepeatPrefix;
            const o = try c.operands(32);
            i.op = .vector_shuffle_pair;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (c.word) 8 else 4;
            i.shuffle = try c.byte();
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0xc2 => {
            if (repeat != 0 and repeat != 0xf2 and repeat != 0xf3 or c.word and repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = .vector_float_compare;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.shuffle = try c.byte();
            if (i.shuffle & 0xf8 != 0) return error.InvalidInstruction;
            i.vector_element = if (c.word or repeat == 0xf2) 8 else 4;
            i.vector_bytes = if (repeat == 0) 16 else @as(u5, i.vector_element);
            i.vector_aligned = repeat == 0;
            i.set_flags = false;
        },
        0xc4 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = .vector_insert_lane;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = o.rm;
            i.vector_element = 2;
            i.vector_index = @intCast((try c.byte()) & 7);
            i.set_flags = false;
        },
        0x63, 0x67, 0x6b => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = switch (ext) {
                0x63 => .vector_pack_signed_byte,
                0x67 => .vector_pack_unsigned_byte,
                0x6b => .vector_pack_signed_word,
                else => unreachable,
            };
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0xe0, 0xe3, 0xf6 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = if (ext == 0xf6) .vector_sum_abs_diff else .vector_average_unsigned;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = if (ext == 0xe3) 2 else 1;
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0xd1, 0xd2, 0xd3, 0xe1, 0xe2, 0xf1, 0xf2, 0xf3 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = switch (ext) {
                0xd1, 0xd2, 0xd3 => .vector_shr,
                0xe1, 0xe2 => .vector_sar,
                else => .vector_shl,
            };
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = switch (ext) {
                0xd1, 0xe1, 0xf1 => 2,
                0xd2, 0xe2, 0xf2 => 4,
                0xd3, 0xf3 => 8,
                else => unreachable,
            };
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0xc5 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            if (o.rm != .reg) return error.InvalidInstruction;
            i.op = .vector_to_scalar;
            i.dst = o.reg;
            i.src = .{ .vector = @intCast(o.rm.reg.index) };
            i.width = 32;
            i.source_width = 16;
            i.vector_index = @intCast((try c.byte()) & 7);
            i.set_flags = false;
        },
        0x71, 0x72, 0x73 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            if (o.rm != .reg) return error.InvalidInstruction;
            i.dst = .{ .vector = @intCast(o.rm.reg.index) };
            i.src = ir.imm(try c.byte());
            i.set_flags = false;
            i.vector_element = @as(u4, 2) << @as(u2, @intCast(ext - 0x71));
            i.op = switch (o.group) {
                2 => .vector_shr,
                4 => if (ext == 0x73) return error.InvalidInstruction else .vector_sar,
                6 => .vector_shl,
                3 => if (ext == 0x73) .vector_byte_shr else return error.InvalidInstruction,
                7 => if (ext == 0x73) .vector_byte_shl else return error.InvalidInstruction,
                else => return error.InvalidInstruction,
            };
        },
        0xd4, 0xf8, 0xf9, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe, 0xd8, 0xd9, 0xdc, 0xdd, 0xe8, 0xe9, 0xec, 0xed => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = switch (ext) {
                0xd4, 0xfc, 0xfd, 0xfe => .vector_add,
                0xdc, 0xdd => .vector_add_saturate_unsigned,
                0xec, 0xed => .vector_add_saturate_signed,
                0xd8, 0xd9 => .vector_sub_saturate_unsigned,
                0xe8, 0xe9 => .vector_sub_saturate_signed,
                else => .vector_sub,
            };
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_element = switch (ext) {
                0xf8, 0xfc, 0xd8, 0xdc, 0xe8, 0xec => 1,
                0xf9, 0xfd, 0xd9, 0xdd, 0xe9, 0xed => 2,
                0xfa, 0xfe => 4,
                0xd4, 0xfb => 8,
                else => unreachable,
            };
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0xd5, 0xe4, 0xe5, 0xf4, 0xf5 => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.op = switch (ext) {
                0xd5 => .vector_mul_low,
                0xe4 => .vector_mul_high_unsigned,
                0xe5 => .vector_mul_high_signed,
                0xf4 => .vector_mul_even_unsigned,
                0xf5 => .vector_madd_signed,
                else => unreachable,
            };
            if (ext == 0xd5) i.vector_element = 2;
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.vector_aligned = true;
            i.set_flags = false;
        },
        0x64, 0x65, 0x66, 0x74, 0x75, 0x76, 0xd7, 0xda, 0xde, 0xea, 0xee => {
            if (!c.word or repeat != 0) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.set_flags = false;
            if (ext == 0xda or ext == 0xde or ext == 0xea or ext == 0xee) {
                i.op = switch (ext) {
                    0xda => .vector_min_unsigned,
                    0xde => .vector_max_unsigned,
                    0xea => .vector_min_signed,
                    0xee => .vector_max_signed,
                    else => unreachable,
                };
                i.vector_element = if (ext == 0xda or ext == 0xde) 1 else 2;
                i.dst = .{ .vector = @intCast(o.reg.reg.index) };
                i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
                i.vector_aligned = true;
            } else if (ext == 0xd7) {
                if (o.rm != .reg) return error.InvalidInstruction;
                i.op = .vector_mask;
                i.width = 32;
                i.dst = o.reg;
                i.src = .{ .vector = @intCast(o.rm.reg.index) };
            } else {
                i.op = if (ext < 0x74) .vector_compare_greater_signed else .vector_compare_equal;
                i.dst = .{ .vector = @intCast(o.reg.reg.index) };
                i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
                i.vector_element = switch (ext) {
                    0x64, 0x74 => 1,
                    0x65, 0x75 => 2,
                    0x66, 0x76 => 4,
                    else => unreachable,
                };
                i.vector_aligned = true;
            }
        },
        0x6e, 0x7e, 0xd6 => {
            if (ext == 0xd6 and !c.word and (repeat == 0xf2 or repeat == 0xf3)) {
                const o = try c.operands(64);
                if (o.rm != .reg) return error.UnsupportedInstruction;
                i.op = .vector_move_low;
                i.width = 64;
                i.dst = .{ .vector = @intCast(if (repeat == 0xf2) 16 + (o.reg.reg.index & 7) else o.reg.reg.index) };
                i.src = .{ .vector = @intCast(if (repeat == 0xf3) 16 + (o.rm.reg.index & 7) else o.rm.reg.index) };
            } else if ((ext == 0x7e and repeat == 0xf3) or (ext == 0xd6 and c.word and repeat == 0)) {
                const o = try c.operands(32);
                const regop = ir.Operand{ .vector = @intCast(o.reg.reg.index) };
                const rmop: ir.Operand = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
                i.op = .vector_move_low;
                i.width = 64;
                i.dst = if (ext == 0xd6) rmop else regop;
                i.src = if (ext == 0xd6) regop else rmop;
            } else {
                if (!c.word or repeat != 0) return error.UnsupportedInstruction;
                i.width = if (c.rex & 8 != 0) 64 else 32;
                const o = try c.operands(i.width);
                const regop = ir.Operand{ .vector = @intCast(o.reg.reg.index) };
                i.op = if (ext == 0x6e) .scalar_to_vector else .vector_to_scalar;
                i.dst = if (ext == 0x6e) regop else o.rm;
                i.src = if (ext == 0x6e) o.rm else regop;
            }
            i.set_flags = false;
        },
        0x60, 0x61, 0x62, 0x68, 0x69, 0x6a, 0x6c, 0x6d, 0x70 => {
            if (ext != 0x70 and (!c.word or repeat != 0)) return error.UnsupportedInstruction;
            if (ext == 0x70 and !c.word and repeat != 0xf2 and repeat != 0xf3) return error.UnsupportedInstruction;
            const o = try c.operands(32);
            i.dst = .{ .vector = @intCast(o.reg.reg.index) };
            i.src = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.set_flags = false;
            i.vector_aligned = true;
            if (ext == 0x70) {
                i.op = .vector_shuffle;
                i.vector_element = if (c.word) 4 else 2;
                i.vector_high = repeat == 0xf3;
                i.shuffle = try c.byte();
            } else {
                i.op = if (ext == 0x68 or ext == 0x69 or ext == 0x6a or ext == 0x6d) .vector_unpack_high else .vector_unpack_low;
                i.vector_element = switch (ext) {
                    0x60, 0x68 => 1,
                    0x61, 0x69 => 2,
                    0x62, 0x6a => 4,
                    0x6c, 0x6d => 8,
                    else => unreachable,
                };
            }
        },
        0x28, 0x29, 0x54, 0x55, 0x56, 0x57, 0x6f, 0x7f, 0xdb, 0xdf, 0xeb, 0xef => {
            if ((ext == 0xef or ext == 0xdb or ext == 0xdf or ext == 0xeb) and !c.word) return error.UnsupportedInstruction;
            if ((ext == 0x6f or ext == 0x7f) and !c.word and repeat != 0xf3) return error.UnsupportedInstruction;
            if (repeat != 0 and (c.word or repeat != 0xf3)) return error.UnsupportedRepeatPrefix;
            const o = try c.operands(32);
            const regop = ir.Operand{ .vector = @intCast(o.reg.reg.index) };
            const rmop: ir.Operand = if (o.rm == .reg) .{ .vector = @intCast(o.rm.reg.index) } else o.rm;
            i.op = switch (ext) {
                0x54, 0xdb => .vector_and,
                0x55, 0xdf => .vector_and_not,
                0x56, 0xeb => .vector_or,
                0x57, 0xef => .vector_xor,
                else => .vector_mov,
            };
            i.vector_aligned = (ext >= 0x54 and ext <= 0x57) or ext == 0xef or ext == 0xdb or ext == 0xdf or ext == 0xeb or ext == 0x28 or ext == 0x29 or ((ext == 0x6f or ext == 0x7f) and c.word);
            i.set_flags = false;
            i.dst = if (ext == 0x11 or ext == 0x29 or ext == 0x7f) rmop else regop;
            i.src = if (ext == 0x11 or ext == 0x29 or ext == 0x7f) regop else rmop;
        },
        else => unreachable,
    }
}
test "legacy packed SSE memory requires alignment before data and FP state changes while narrow sources remain unaligned" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true, .write = true });
    const Case = struct { prefix: u8, opcode: u8, aligned: bool };
    var cases: std.ArrayList(Case) = .empty;
    defer cases.deinit(std.testing.allocator);
    for ([_]u8{ 0, 0x66 }) |prefix| {
        for ([_]u8{ 0x28, 0x29, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5c, 0x5d, 0x5e, 0x5f, 0xc2 }) |opcode| {
            if (prefix == 0x66 and (opcode == 0x52 or opcode == 0x53)) continue;
            try cases.append(std.testing.allocator, .{ .prefix = prefix, .opcode = opcode, .aligned = true });
        }
        for ([_]u8{ 0xd4, 0xf8, 0xf9, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe, 0xd8, 0xd9, 0xdc, 0xdd, 0xe8, 0xe9, 0xec, 0xed }) |opcode| {
            try cases.append(std.testing.allocator, .{ .prefix = prefix, .opcode = opcode, .aligned = prefix == 0x66 });
        }
    }
    for ([_]Case{
        .{ .prefix = 0, .opcode = 0x5b, .aligned = true },
        .{ .prefix = 0x66, .opcode = 0x5b, .aligned = true },
        .{ .prefix = 0xf3, .opcode = 0x5b, .aligned = true },
        .{ .prefix = 0, .opcode = 0x5a, .aligned = false },
        .{ .prefix = 0x66, .opcode = 0x5a, .aligned = true },
        .{ .prefix = 0xf2, .opcode = 0x5a, .aligned = false },
        .{ .prefix = 0xf3, .opcode = 0x5a, .aligned = false },
        .{ .prefix = 0x66, .opcode = 0xe6, .aligned = true },
        .{ .prefix = 0xf2, .opcode = 0xe6, .aligned = true },
        .{ .prefix = 0xf3, .opcode = 0xe6, .aligned = false },
        .{ .prefix = 0, .opcode = 0x10, .aligned = false },
        .{ .prefix = 0x66, .opcode = 0x10, .aligned = false },
        .{ .prefix = 0xf2, .opcode = 0x10, .aligned = false },
        .{ .prefix = 0xf3, .opcode = 0x10, .aligned = false },
        .{ .prefix = 0xf3, .opcode = 0x6f, .aligned = false },
    }) |case| try cases.append(std.testing.allocator, case);
    for ([_]u8{ 0x66, 0xf2 }) |prefix| for ([_]u8{ 0x7c, 0x7d, 0xd0 }) |opcode| {
        try cases.append(std.testing.allocator, .{ .prefix = prefix, .opcode = opcode, .aligned = true });
    };
    for (cases.items) |case| {
        var bytes: [5]u8 = undefined;
        var length: usize = 0;
        if (case.prefix != 0) {
            bytes[0] = case.prefix;
            length = 1;
        }
        bytes[length] = 0x0f;
        bytes[length + 1] = case.opcode;
        bytes[length + 2] = 0;
        length += 3;
        if (case.opcode == 0xc2) {
            bytes[length] = 1;
            length += 1;
        }
        try m.initialize(0x1000, bytes[0..length]);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(case.aligned, i.vector_aligned);
        for (0..16) |offset| {
            try m.initialize(0x2000, &@as([32]u8, @splat(0)));
            var s = State{ .architecture = .x86_64, .pc = 0x1000 };
            s.set(0, 0x2000 + offset);
            s.vectors[0] = @splat(0xa5);
            s.flags = .{ .carry = true, .zero = true, .overflow = true };
            const before = s;
            if (case.aligned and offset != 0) {
                try std.testing.expectError(error.MisalignedMemory, execute(&s, &m, i));
                try std.testing.expectEqualDeep(before, s);
                var memory: [32]u8 = undefined;
                try m.read(0x2000, &memory, .read);
                try std.testing.expectEqualSlices(u8, &@as([32]u8, @splat(0)), &memory);
            } else _ = try execute(&s, &m, i);
        }
    }
}

test "RCP and RSQRT preserve state and scalar lanes through checked exact-width sources" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    const reciprocal = @import("../x86_float.zig").reciprocal;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true });
    try m.map(0x4000, 4096, .{ .write = true });
    const edges = [_]u32{ 0, 0x80000000, 1, 0x807fffff, 0x7f800000, 0xff800000, 0x7f812345, 0xffc12345, 0x40400000, 0x7e800001 };
    var right: [16]u8 = undefined;
    for (0..4) |lane| std.mem.writeInt(u32, right[lane * 4 ..][0..4], edges[lane + 6], .little);
    try m.initialize(0x2ff0, &right);
    for ([_]u8{ 0x52, 0x53 }) |opcode| for ([_]bool{ false, true }) |scalar| for (0..16) |dst| for (0..17) |src| {
        var bytes: [5]u8 = undefined;
        var n: usize = 0;
        if (scalar) {
            bytes[n] = 0xf3;
            n += 1;
        }
        bytes[n] = 0x40 | (if (dst >= 8) @as(u8, 4) else 0) | (if (src < 16 and src >= 8) @as(u8, 1) else 0);
        n += 1;
        bytes[n] = 0x0f;
        bytes[n + 1] = opcode;
        bytes[n + 2] = @as(u8, @intCast((dst & 7) << 3)) | (if (src == 16) 0 else @as(u8, 0xc0) | @as(u8, @intCast(src & 7)));
        n += 3;
        try m.initialize(0x1000, bytes[0..n]);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(if (opcode == 0x52) ir.Op.vector_float_reciprocal_sqrt else ir.Op.vector_float_reciprocal, i.op);
        try std.testing.expectEqual(@as(u5, if (scalar) 4 else 16), i.vector_bytes);
        var s = State{ .architecture = .x86_64, .pc = 0x1000 };
        for (&s.vectors, 0..) |*v, reg| for (0..4) |lane| {
            std.mem.writeInt(u32, v[lane * 4 ..][0..4], edges[(reg * 3 + lane) % edges.len], .little);
        };
        s.set(0, if (scalar) 0x2ffc else 0x2ff0);
        s.flags = .{ .carry = true, .parity = true, .auxiliary = true, .zero = true, .sign = true, .overflow = true, .direction = true };
        s.x86_fp.control = 0;
        s.x86_fp.status = 0x81;
        s.x86_fp.tag = 0xff;
        const controls = [_]u32{ 0, 0x1f80, 0x3fbf, 0x5fc0, 0x7fc0, 0xffbf };
        s.x86_fp.mxcsr = controls[(dst + src) % controls.len];
        const before = s;
        _ = try execute(&s, &m, i);
        var expected = before;
        const source = if (src == 16 and scalar) right[12..16] else if (src == 16) right[0..16] else before.vectors[src][0..16];
        for (0..i.vector_bytes / 4) |lane| {
            const offset = lane * 4;
            std.mem.writeInt(u32, expected.vectors[dst][offset..][0..4], reciprocal(std.mem.readInt(u32, source[offset..][0..4], .little), opcode == 0x52), .little);
        }
        expected.pc = i.next;
        expected.instructions += 1;
        try std.testing.expectEqualDeep(expected, s);
        if (src == 16) {
            for ([_]struct { addr: u64, err: anyerror }{
                .{ .addr = 0x3000, .err = error.UnmappedMemory },
                .{ .addr = 0x4000, .err = error.PermissionDenied },
                .{ .addr = if (scalar) 0x2fff else 0x2ff1, .err = if (scalar) error.UnmappedMemory else error.MisalignedMemory },
            }) |fault| {
                s = before;
                s.set(0, fault.addr);
                const saved = s;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            }
        }
    };
    // Scalar memory sources are unaligned and read only four bytes.
    for ([_]u8{ 0x52, 0x53 }) |opcode| {
        try m.initialize(0x1000, &.{ 0xf3, 0x44, 0x0f, opcode, 0x00 });
        const scalar = try decode(&m, 0x1000);
        for (0..16) |offset| {
            const addr = 0x2200 + offset;
            try m.initialize(addr, &.{ 0, 0, 0x80, 0x3f });
            var s = State{ .architecture = .x86_64 };
            s.vectors[8] = @splat(0xa5);
            s.set(0, addr);
            var expected = s;
            std.mem.writeInt(u32, expected.vectors[8][0..4], 0x3f800000, .little);
            expected.pc = scalar.next;
            expected.instructions += 1;
            _ = try execute(&s, &m, scalar);
            try std.testing.expectEqualDeep(expected, s);
        }
        for ([_][]const u8{ &.{ 0x66, 0x0f, opcode, 0xc1 }, &.{ 0xf2, 0x0f, opcode, 0xc1 }, &.{ 0x66, 0xf3, 0x0f, opcode, 0xc1 }, &.{ 0xf0, 0x0f, opcode, 0xc1 } }, 0..) |bytes, n| {
            try m.initialize(0x1000, bytes);
            try std.testing.expectError(if (n == 3) error.InvalidLockPrefix else error.UnsupportedInstruction, decode(&m, 0x1000));
        }
    }
}

test "ANDNPS and ANDNPD reuse raw bitwise lanes with checked aligned sources" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true });
    const right: [16]u8 = .{ 1, 0, 128, 127, 255, 255, 255, 255, 1, 0, 0, 0, 0, 0, 240, 127 };
    try m.initialize(0x2ff0, &right);
    for ([_]bool{ false, true }) |wide| for (0..16) |dst| for (0..17) |src| {
        var bytes: [5]u8 = undefined;
        var n: usize = 0;
        if (wide) {
            bytes[n] = 0x66;
            n += 1;
        }
        bytes[n] = 0x40 | (if (dst >= 8) @as(u8, 4) else 0) | (if (src < 16 and src >= 8) @as(u8, 1) else 0);
        n += 1;
        bytes[n] = 0x0f;
        bytes[n + 1] = 0x55;
        bytes[n + 2] = @as(u8, @intCast((dst & 7) << 3)) | (if (src == 16) 0 else @as(u8, 0xc0) | @as(u8, @intCast(src & 7)));
        n += 3;
        try m.initialize(0x1000, bytes[0..n]);
        const i = try decode(&m, 0x1000);
        var s = State{ .architecture = .x86_64, .pc = 0x1000 };
        for (&s.vectors, 0..) |*v, r| for (v, 0..) |*b, lane| {
            b.* = @truncate(r * 37 + lane * 19);
        };
        s.set(0, 0x2ff0);
        s.flags = .{ .carry = true, .parity = true, .zero = true, .sign = true, .overflow = true, .direction = true };
        // Bitwise operations ignore floating classes, DAZ/FTZ and pending x87 faults.
        s.x86_fp.control = 0;
        s.x86_fp.status = 1;
        s.x86_fp.mxcsr = 0xe07f;
        const before = s;
        _ = try execute(&s, &m, i);
        var expected = before;
        const source = if (src == 16) right else before.vectors[src];
        for (&expected.vectors[dst], before.vectors[dst], source) |*b, a, c| b.* = ~a & c;
        expected.pc = i.next;
        expected.instructions += 1;
        try std.testing.expectEqualDeep(expected, s);
        if (src == 16) {
            for ([_]struct { addr: u64, err: anyerror }{ .{ .addr = 0x2ff1, .err = error.MisalignedMemory }, .{ .addr = 0x3000, .err = error.UnmappedMemory }, .{ .addr = 0x1000, .err = error.PermissionDenied } }) |fault| {
                s = before;
                s.set(0, fault.addr);
                const saved = s;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            }
        }
    };
    for ([_][]const u8{ &.{ 0xf0, 0x0f, 0x55, 0xc1 }, &.{ 0xf3, 0x0f, 0x55, 0xc1 }, &.{ 0xf2, 0x66, 0x0f, 0x55, 0xc1 } }, 0..) |bytes, n| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectError(if (n == 0) error.InvalidLockPrefix else error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
    }
}
test "Streaming stores keep exact widths, alignment, MMX state and transactional faults" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true, .write = true });
    try m.map(0x3000, 4096, .{ .read = true });
    try m.map(0x5000, 4096, .{ .write = true });
    const fill: [64]u8 = @splat(0xa5);
    const forms = [_]struct { opcode: u8, word: bool = false, size: u5, scalar: bool = false }{
        .{ .opcode = 0x2b, .size = 16 },                .{ .opcode = 0x2b, .word = true, .size = 16 },
        .{ .opcode = 0xe7, .word = true, .size = 16 },  .{ .opcode = 0xe7, .size = 8 },
        .{ .opcode = 0xc3, .size = 4, .scalar = true }, .{ .opcode = 0xc3, .size = 8, .scalar = true },
    };
    for (forms) |form| for (0..16) |reg| {
        const mmx = form.opcode == 0xe7 and !form.word;
        var bytes: [5]u8 = undefined;
        var n: usize = 0;
        if (form.word) {
            bytes[n] = 0x66;
            n += 1;
        }
        bytes[n] = 0x40 | (if (reg >= 8) @as(u8, 4) else 0) | (if (form.scalar and form.size == 8) @as(u8, 8) else 0);
        n += 1;
        bytes[n] = 0x0f;
        bytes[n + 1] = form.opcode;
        bytes[n + 2] = @intCast((reg & 7) << 3);
        n += 3;
        try m.initialize(0x1000, bytes[0..n]);
        const i = try decode(&m, 0x1000);
        var s = State{ .architecture = .x86_64, .pc = 0x1000 };
        for (&s.vectors, 0..) |*v, r| for (v, 0..) |*b, lane| {
            b.* = @truncate(r * 37 + lane * 19);
        };
        s.x86_fp.status = 0x2800;
        s.x86_fp.tag = 0x42;
        s.x86_fp.mxcsr = 0xe07f;
        for (&s.x86_fp.registers, 0..) |*v, r| for (v, 0..) |*b, lane| {
            b.* = @truncate(r * 23 + lane * 17);
        };
        s.flags = .{ .carry = true, .parity = true, .zero = true, .sign = true, .overflow = true, .direction = true };
        s.set(@intCast(reg), 0x123456789abcdef0);
        var value: [16]u8 = @splat(0);
        if (form.scalar) std.mem.writeInt(u64, value[0..8], s.get(@intCast(reg)), .little) else value = s.getVector(@intCast(if (mmx) 16 + (reg & 7) else reg));
        for ([_]u64{ @as(u64, 0x3000) - form.size, 0x5001 }) |addr| {
            if (form.size == 16 and addr == 0x5001) continue;
            s.set(0, addr);
            // RAX can also be the scalar source; capture its effective value.
            if (form.scalar) std.mem.writeInt(u64, value[0..8], s.get(@intCast(reg)), .little);
            try m.initialize(0x2fc0, &fill);
            const before = s;
            _ = try execute(&s, &m, i);
            var expected = before;
            if (mmx) expected.x86_fp.enterMmx();
            expected.pc = i.next;
            expected.instructions += 1;
            try std.testing.expectEqualDeep(expected, s);
            var actual: [16]u8 = undefined;
            try m.read(addr, actual[0..form.size], .write);
            try std.testing.expectEqualSlices(u8, value[0..form.size], actual[0..form.size]);
            var untouched: [64]u8 = undefined;
            try m.read(0x2fc0, &untouched, .read);
            var image = fill;
            if (addr < 0x3000) @memcpy(image[@as(usize, 64) - form.size ..], value[0..form.size]);
            try std.testing.expectEqualSlices(u8, &image, &untouched);
        }
        for ([_]struct { addr: u64, err: anyerror }{
            .{ .addr = 0x3000, .err = error.PermissionDenied },                                                                                   .{ .addr = 0x4000, .err = error.UnmappedMemory },
            .{ .addr = if (form.size == 16) 0x2ff1 else 0x2fff, .err = if (form.size == 16) error.MisalignedMemory else error.PermissionDenied },
        }) |fault| {
            s.set(0, fault.addr);
            try m.initialize(0x2fc0, &fill);
            const saved = s;
            try std.testing.expectError(fault.err, execute(&s, &m, i));
            try std.testing.expectEqualDeep(saved, s);
            var actual: [64]u8 = undefined;
            try m.read(0x2fc0, &actual, .read);
            try std.testing.expectEqualSlices(u8, &fill, &actual);
        }
        if (mmx) {
            s.set(0, 0x2ff8);
            s.x86_fp.control = 0;
            s.x86_fp.status |= 1;
            const saved = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(saved, s);
        }
    };
    for ([_][]const u8{ &.{ 0x0f, 0x2b, 0xc1 }, &.{ 0x66, 0x0f, 0xe7, 0xc1 }, &.{ 0x0f, 0xe7, 0xc1 }, &.{ 0x0f, 0xc3, 0xc1 }, &.{ 0x66, 0x0f, 0xc3, 0x00 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
    }
    for ([_][]const u8{ &.{ 0xf0, 0x0f, 0x2b, 0x00 }, &.{ 0xf0, 0x0f, 0xc3, 0x00 }, &.{ 0xf0, 0x0f, 0xe7, 0x00 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
    }
}
test "Masked streaming stores select byte MSBs, preserve lanes and address RDI" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .write = true });
    const fill: [32]u8 = @splat(0xa5);
    for ([_]bool{ false, true }) |mmx| {
        try m.initialize(0x1000, if (mmx) &.{ 0x45, 0x0f, 0xf7, 0xfe } else &.{ 0x66, 0x45, 0x0f, 0xf7, 0xc7 });
        const i = try decode(&m, 0x1000);
        const size: usize = if (mmx) 8 else 16;
        const count: usize = if (mmx) 256 else 65536;
        for (0..count) |bits| {
            var s = State{ .architecture = .x86_64, .pc = 0x1000 };
            s.flags = .{ .carry = true, .parity = true, .zero = true, .sign = true, .overflow = true, .direction = true };
            s.x86_fp.status = 0x2800;
            s.x86_fp.tag = 0x42;
            s.x86_fp.mxcsr = 0xe07f;
            var data: [16]u8 = undefined;
            var mask: [16]u8 = undefined;
            for (&data, &mask, 0..) |*d, *b, n| {
                d.* = @truncate(n * 23 + 7);
                b.* = @as(u8, @truncate(n * 13 + bits)) & 127;
                if (bits & (@as(usize, 1) << @as(u4, @intCast(n))) != 0) b.* |= 128;
            }
            s.setVector(i.src.vector, data);
            s.setVector(i.lhs.?.vector, mask);
            s.set(7, 0x2001);
            const before = s;
            try m.initialize(0x2000, &fill);
            _ = try execute(&s, &m, i);
            var expected = before;
            if (mmx) expected.x86_fp.enterMmx();
            expected.pc = i.next;
            expected.instructions += 1;
            try std.testing.expectEqualDeep(expected, s);
            var image = fill;
            for (0..size) |n| if (bits & (@as(usize, 1) << @as(u4, @intCast(n))) != 0) {
                image[n + 1] = data[n];
            };
            var actual: [32]u8 = undefined;
            try m.read(0x2000, &actual, .write);
            try std.testing.expectEqualSlices(u8, &image, &actual);
        }
    }
    // Address-size truncation occurs before adding an FS/GS base. REX.B names
    // the mask register and never replaces the implicit RDI destination.
    for ([_]u8{ 0x64, 0x65 }) |segment| {
        try m.initialize(0x1000, &.{ 0x66, 0x67, segment, 0x45, 0x0f, 0xf7, 0xc7 });
        const i = try decode(&m, 0x1000);
        var s = State{ .architecture = .x86_64, .fs_base = 0x1000, .gs_base = 0x1000 };
        s.set(7, 0xfeed00001001);
        s.set(15, 0x4000);
        s.vectors[8] = @splat(0x37);
        s.vectors[15] = @splat(0x80);
        try m.initialize(0x2000, &fill);
        _ = try execute(&s, &m, i);
        var actual: [16]u8 = undefined;
        try m.read(0x2001, &actual, .write);
        try std.testing.expectEqualSlices(u8, &@as([16]u8, @splat(0x37)), &actual);
        try std.testing.expectEqual(@as(u64, 0xfeed00001001), s.get(7));
    }
    // Aliased data and mask registers use their original byte values.
    try m.initialize(0x1000, &.{ 0x66, 0x45, 0x0f, 0xf7, 0xff });
    var s = State{ .architecture = .x86_64 };
    s.set(7, 0x2001);
    s.vectors[15] = .{ 0, 127, 128, 255, 1, 129, 254, 126, 2, 130, 253, 125, 3, 131, 252, 124 };
    try m.initialize(0x2000, &fill);
    _ = try execute(&s, &m, try decode(&m, 0x1000));
    var actual: [16]u8 = undefined;
    try m.read(0x2001, &actual, .write);
    for (actual, s.vectors[15]) |a, b| try std.testing.expectEqual(if (b & 128 != 0) b else 0xa5, a);
    for ([_][]const u8{ &.{ 0x66, 0x0f, 0xf7, 0x00 }, &.{ 0x0f, 0xf7, 0x00 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
    }
    try m.initialize(0x1000, &.{ 0xf0, 0x66, 0x0f, 0xf7, 0xc1 });
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
    try m.initialize(0x1000, &.{ 0xf3, 0x0f, 0xf7, 0xc1 });
    try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
}
test "Masked stores reserve COW bytes before writes and defer MMX faults" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true, .write = true });
    try m.map(0x3000, 4096, .{ .read = true });
    const fill: [16]u8 = @splat(0xa5);
    for ([_]bool{ false, true }) |mmx| {
        try m.initialize(0x1000, if (mmx) &.{ 0x0f, 0xf7, 0xc1 } else &.{ 0x66, 0x0f, 0xf7, 0xc1 });
        const i = try decode(&m, 0x1000);
        var s = State{ .architecture = .x86_64 };
        s.setVector(i.src.vector, @splat(0x37));
        s.setVector(i.lhs.?.vector, @splat(0x80));
        for ([_]struct { addr: u64, err: anyerror }{ .{ .addr = 0x2fff, .err = error.PermissionDenied }, .{ .addr = 0x4000, .err = error.UnmappedMemory }, .{ .addr = 0xffffffffffffffff, .err = error.AddressOverflow } }) |fault| {
            s.set(7, fault.addr);
            try m.initialize(0x2ff0, &fill);
            const saved = s;
            const writes = m.writes;
            try std.testing.expectError(fault.err, execute(&s, &m, i));
            try std.testing.expectEqualDeep(saved, s);
            try std.testing.expectEqual(writes, m.writes);
            var actual: [16]u8 = undefined;
            try m.read(0x2ff0, &actual, .read);
            try std.testing.expectEqualSlices(u8, &fill, &actual);
        }
        // Only selected bytes need writable mappings, including at page ends.
        s.set(7, 0x2fff);
        s.setVector(i.lhs.?.vector, @splat(0));
        var mask: [16]u8 = @splat(0);
        mask[0] = 128;
        s.setVector(i.lhs.?.vector, mask);
        _ = try execute(&s, &m, i);
        try std.testing.expectEqual(@as(u64, 0x37), try m.readInt(0x2fff, 8, .read));
        s.set(7, 0xffffffffffffffff);
        s.setVector(i.lhs.?.vector, @splat(0x7f));
        const writes = m.writes;
        _ = try execute(&s, &m, i); // All-zero MSBs suppress memory faults in this profile.
        try std.testing.expectEqual(writes, m.writes);
        if (mmx) {
            s.x86_fp.control = 0;
            s.x86_fp.status |= 1;
            const saved = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(saved, s);
        }
    }
    // A later COW page failure must not publish bytes on the earlier page.
    var backing: [8192]u8 = @splat(0xa5);
    try m.borrow(0x6000, &backing, .{ .read = true, .write = true }, true, null);
    try m.initialize(0x1000, &.{ 0x66, 0x0f, 0xf7, 0xc1 });
    const i = try decode(&m, 0x1000);
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 1 });
    const allocator = m.allocator;
    m.allocator = failing.allocator();
    defer m.allocator = allocator;
    var s = State{ .architecture = .x86_64 };
    s.set(7, 0x6ff8);
    s.vectors[0] = @splat(0x37);
    s.vectors[1] = @splat(128);
    const before = s;
    const writes = m.writes;
    try std.testing.expectError(error.OutOfMemory, execute(&s, &m, i));
    try std.testing.expectEqualDeep(before, s);
    try std.testing.expectEqual(writes, m.writes);
    try std.testing.expectEqualSlices(u8, &@as([8192]u8, @splat(0xa5)), &backing);
    var actual: [16]u8 = undefined;
    try m.read(0x6ff8, &actual, .read);
    try std.testing.expectEqualSlices(u8, &fill, &actual);
}
test "PUSHFW and PUSHFQ store modeled flags without changes on stack faults" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true, .write = true });
    try m.map(0x3000, 4096, .{ .read = true });
    const fill: [16]u8 = @splat(0xa5);
    for ([_][]const u8{ &.{0x9c}, &.{ 0x66, 0x9c }, &.{ 0x48, 0x9c }, &.{ 0x66, 0x48, 0x9c }, &.{ 0x67, 0x9c } }) |bytes| {
        try m.initialize(0x1000, bytes);
        const i = try decode(&m, 0x1000);
        const size: u64 = i.width / 8;
        for (0..128) |bits| {
            var s = State{ .architecture = .x86_64, .pc = 0x1000 };
            s.flags = .{ .carry = bits & 1 != 0, .parity = bits & 2 != 0, .auxiliary = bits & 4 != 0, .zero = bits & 8 != 0, .sign = bits & 16 != 0, .direction = bits & 32 != 0, .overflow = bits & 64 != 0 };
            s.x86_fp.control = 0;
            s.x86_fp.status = 1;
            const image: u64 = 2 | (bits & 1) | ((bits & 2) << 1) | ((bits & 4) << 2) | ((bits & 8) << 3) | ((bits & 16) << 3) | ((bits & 32) << 5) | ((bits & 64) << 5);
            for ([_]u64{ 0x3000, 0x2011 }) |sp| {
                try m.initialize(sp - 16, &fill);
                s.set(4, sp);
                const before = s;
                _ = try execute(&s, &m, i);
                var expected = before;
                expected.set(4, sp - size);
                expected.pc = i.next;
                expected.instructions += 1;
                try std.testing.expectEqualDeep(expected, s);
                try std.testing.expectEqual(image, try m.readInt(sp - size, i.width, .read));
                var restored = s;
                restored.flags = .{ .carry = !before.flags.carry, .direction = !before.flags.direction };
                var reversed = i;
                reversed.op = .pop_flags;
                _ = try execute(&restored, &m, reversed);
                try std.testing.expectEqual(before.flags, restored.flags);
                try std.testing.expectEqual(sp, restored.get(4));
                var actual: [16]u8 = undefined;
                try m.read(sp - 16, &actual, .read);
                try std.testing.expectEqualSlices(u8, fill[0 .. 16 - size], actual[0 .. 16 - size]);
            }
            for ([_]struct { sp: u64, err: anyerror }{ .{ .sp = 0x3000 + size, .err = error.PermissionDenied }, .{ .sp = 0x4000 + size, .err = error.UnmappedMemory }, .{ .sp = 0x3001, .err = error.PermissionDenied }, .{ .sp = 1, .err = error.AddressOverflow } }) |fault| {
                try m.initialize(0x2ff0, &fill);
                s.set(4, fault.sp);
                const before = s;
                const writes = m.writes;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(before, s);
                try std.testing.expectEqual(writes, m.writes);
                var actual: [16]u8 = undefined;
                try m.read(0x2ff0, &actual, .read);
                try std.testing.expectEqualSlices(u8, &fill, &actual);
            }
        }
    }
    try m.initialize(0x1000, &.{ 0xf0, 0x9c });
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
    try m.initialize(0x1000, &.{ 0xf3, 0x9c });
    try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
    var page: [4096]u8 = @splat(0xa5);
    try m.borrow(0x6000, &page, .{ .read = true, .write = true }, true, null);
    try m.initialize(0x1000, &.{0x9c});
    const i = try decode(&m, 0x1000);
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    const allocator = m.allocator;
    m.allocator = failing.allocator();
    defer m.allocator = allocator;
    var s = State{ .architecture = .x86_64 };
    s.set(4, 0x6010);
    s.flags.auxiliary = true;
    const before = s;
    const writes = m.writes;
    try std.testing.expectError(error.OutOfMemory, execute(&s, &m, i));
    try std.testing.expectEqualDeep(before, s);
    try std.testing.expectEqual(writes, m.writes);
    try std.testing.expectEqualSlices(u8, &@as([4096]u8, @splat(0xa5)), &page);
}
test "REX, ModRM SIB, high byte and RIP relative immediate" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .execute = true });
    try m.initialize(0x1000, &.{ 0x48, 0x8b, 0x44, 0x8d, 0xf0, 0xc7, 0x05, 0x10, 0, 0, 0, 0x34, 0x12, 0, 0, 0xb4, 0x7f });
    const a = try decode(&m, 0x1000);
    try std.testing.expectEqual(ir.Op.mov, a.op);
    try std.testing.expectEqual(@as(i64, -16), a.src.mem.displacement);
    try std.testing.expectEqual(@as(?u6, 1), a.src.mem.index);
    const b = try decode(&m, a.next);
    try std.testing.expectEqual(@as(u64, 0x100f), b.next);
    try std.testing.expect(b.dst.mem.relative);
    const d = try decode(&m, b.next);
    try std.testing.expect(d.dst.reg.high);
}
test "REP RET returns once without changing the count or flags" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.initialize(0x1000, &.{ 0xf3, 0xc3, 0xf2, 0xc3, 0xf3, 0x01, 0xc0 });
    try m.writeInt(0x1100, 64, 0x1234);
    const i = try decode(&m, 0x1000);
    try std.testing.expectEqual(ir.Op.ret, i.op);
    try std.testing.expectEqual(@as(u64, 0x1002), i.next);
    for ([_]u64{ 0, 1, 3 }) |count| {
        var state = @import("state.zig").State{ .architecture = .x86_64 };
        state.set(1, count);
        state.set(4, 0x1100);
        state.flags.carry = true;
        state.flags.zero = true;
        const flags = state.flags;
        _ = try @import("../interpreter.zig").execute(&state, &m, i);
        try std.testing.expectEqual(@as(u64, 0x1234), state.pc);
        try std.testing.expectEqual(@as(u64, 0x1108), state.get(4));
        try std.testing.expectEqual(count, state.get(1));
        try std.testing.expectEqualDeep(flags, state.flags);
    }
    try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1002));
    try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1004));
}

test "x86 decoder fuzz" {
    try std.testing.fuzz({}, fuzz, .{});
}
fn fuzz(_: void, smith: *std.testing.Smith) !void {
    var b: [32]u8 = undefined;
    smith.bytes(&b);
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.initialize(0x1000, &b);
    _ = decode(&m, 0x1000) catch {};
}

test "SSE2 bitwise vectors, unaligned transfer and alignment faults" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.initialize(0x1000, &.{ 0x66, 0x0f, 0xef, 0xc0, 0x0f, 0x11, 0x4f, 0x03, 0x0f, 0x10, 0x57, 0x03, 0x0f, 0x54, 0xd1, 0x0f, 0x56, 0xd3, 0x0f, 0x29, 0x4f, 0x03 });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(7, 0x1100);
    s.vectors[0] = @splat(255);
    s.vectors[1] = @splat(0x5a);
    s.vectors[3] = @splat(0xa5);
    var pc: u64 = 0x1000;
    for (0..5) |_| {
        const i = try decode(&m, pc);
        _ = try @import("../interpreter.zig").execute(&s, &m, i);
        pc = i.next;
    }
    try std.testing.expectEqualSlices(u8, &@as([16]u8, @splat(0)), &s.vectors[0]);
    try std.testing.expectEqualSlices(u8, &@as([16]u8, @splat(255)), &s.vectors[2]);
    const i = try decode(&m, pc);
    try std.testing.expectError(error.MisalignedMemory, @import("../interpreter.zig").execute(&s, &m, i));
}

test "SSE4.1 MOVNTDQA loads aligned memory and rejects a register source" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.initialize(0x1000, &.{ 0x66, 0x0f, 0x38, 0x2a, 0x00, 0x66, 0x0f, 0x38, 0x2a, 0xc1 });
    const expected = [_]u8{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 };
    try m.initialize(0x1100, &expected);
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(0, 0x1100);

    const load = try decode(&m, 0x1000);
    try std.testing.expectEqual(ir.Op.vector_mov, load.op);
    try std.testing.expect(load.vector_aligned);
    _ = try @import("../interpreter.zig").execute(&s, &m, load);
    try std.testing.expectEqualSlices(u8, &expected, &s.vectors[0]);
    try std.testing.expectError(error.UnsupportedInstruction, decode(&m, load.next));
}

test "SSE2 signed word min and max" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.initialize(0x1000, &.{ 0x66, 0x0f, 0xea, 0xd0, 0x66, 0x0f, 0xee, 0xd0 });

    const lhs = [_]i16{ -32768, 32767, -1, 0, 0x1234, -0x1234, 0x4000, -0x4000 };
    const rhs = [_]i16{ 32767, -32768, 0, -1, -0x1234, 0x1234, -0x4000, 0x4000 };
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    for (lhs, rhs, 0..) |a, b, n| {
        std.mem.writeInt(u16, s.vectors[0][n * 2 ..][0..2], @bitCast(a), .little);
        std.mem.writeInt(u16, s.vectors[2][n * 2 ..][0..2], @bitCast(b), .little);
    }

    const min = try decode(&m, 0x1000);
    try std.testing.expectEqual(ir.Op.vector_min_signed, min.op);
    _ = try execute(&s, &m, min);
    for (lhs, rhs, 0..) |a, b, n| {
        const got: i16 = @bitCast(std.mem.readInt(u16, s.vectors[2][n * 2 ..][0..2], .little));
        try std.testing.expectEqual(@min(a, b), got);
        std.mem.writeInt(u16, s.vectors[2][n * 2 ..][0..2], @bitCast(b), .little);
    }

    const max = try decode(&m, min.next);
    try std.testing.expectEqual(ir.Op.vector_max_signed, max.op);
    _ = try execute(&s, &m, max);
    for (lhs, rhs, 0..) |a, b, n| {
        const got: i16 = @bitCast(std.mem.readInt(u16, s.vectors[2][n * 2 ..][0..2], .little));
        try std.testing.expectEqual(@max(a, b), got);
    }

    var memory_words: [16]u8 = undefined;
    for (rhs, 0..) |b, n| std.mem.writeInt(u16, memory_words[n * 2 ..][0..2], @bitCast(b), .little);
    try m.initialize(0x1008, &.{ 0x66, 0x0f, 0xea, 0x10 }); // PMINSW xmm2, [rax]
    try m.initialize(0x1100, &memory_words);
    s.set(0, 0x1100);
    for (lhs, 0..) |a, n| std.mem.writeInt(u16, s.vectors[2][n * 2 ..][0..2], @bitCast(a), .little);
    const memory_min = try decode(&m, 0x1008);
    _ = try execute(&s, &m, memory_min);
    for (lhs, rhs, 0..) |a, b, n| {
        const got: i16 = @bitCast(std.mem.readInt(u16, s.vectors[2][n * 2 ..][0..2], .little));
        try std.testing.expectEqual(@min(a, b), got);
    }
    s.set(0, 0x1101);
    try std.testing.expectError(error.MisalignedMemory, execute(&s, &m, memory_min));
}

test "string operations repeat, direction, segments, address size and restartable faults" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true, .write = true });
    try m.map(0x4000, 4096, .{ .read = true, .write = true });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    try m.initialize(0x1000, &.{ 0xf3, 0x48, 0xab }); // REP STOSQ
    const store = try decode(&m, 0x1000);
    s.set(0, 0x123456789abcdef0);
    s.set(1, 3);
    s.set(7, 0x2000);
    s.flags.carry = true;
    s.flags.zero = true;
    const flags = s.flags.bits();
    for (0..3) |n| {
        _ = try execute(&s, &m, store);
        try std.testing.expectEqual(@as(u64, if (n == 2) 0x1003 else 0x1000), s.pc);
        try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), try m.readInt(0x2000 + n * 8, 64, .read));
    }
    try std.testing.expectEqual(@as(u64, 0), s.get(1));
    try std.testing.expectEqual(flags, s.flags.bits());
    s.set(7, 0xffffffffffffffff);
    _ = try execute(&s, &m, store); // Zero count does not access memory.
    try std.testing.expectEqual(@as(u64, 0x1003), s.pc);

    try m.initialize(0x1000, &.{ 0xfd, 0xf3, 0xaa, 0xfc }); // STD; REP STOSB; CLD
    _ = try execute(&s, &m, try decode(&m, 0x1000));
    try std.testing.expect(s.flags.bits() & 0x400 != 0);
    s.set(0, 'z');
    s.set(1, 2);
    s.set(7, 0x2011);
    const backwards = try decode(&m, 0x1001);
    _ = try execute(&s, &m, backwards);
    _ = try execute(&s, &m, backwards);
    try std.testing.expectEqual(@as(u64, 0x200f), s.get(7));
    try std.testing.expectEqual(@as(u64, 0x7a7a), try m.readInt(0x2010, 16, .read));
    _ = try execute(&s, &m, try decode(&m, 0x1003));
    try std.testing.expect(!s.flags.direction);

    try m.initialize(0x1000, &.{ 0x64, 0xf3, 0xa4 }); // FS: REP MOVSB
    try m.initialize(0x4100, "abc");
    s.fs_base = 0x4000;
    s.set(6, 0x100);
    s.set(7, 0x2100);
    s.set(1, 3);
    const move = try decode(&m, 0x1000);
    for (0..3) |_| _ = try execute(&s, &m, move);
    try std.testing.expectEqual(@as(u64, 0x636261), try m.readInt(0x2100, 32, .read));
    // Overlapping copies are element ordered, not host memmove.
    try m.initialize(0x1000, &.{ 0xf3, 0xa4 });
    s.set(6, 0x2100);
    s.set(7, 0x2101);
    s.set(1, 3);
    const overlap = try decode(&m, 0x1000);
    for (0..3) |_| _ = try execute(&s, &m, overlap);
    try std.testing.expectEqual(@as(u64, 0x61616161), try m.readInt(0x2100, 32, .read));

    try m.initialize(0x2200, "aab");
    try m.initialize(0x2300, "aac");
    try m.initialize(0x1000, &.{ 0xf3, 0xa6 }); // REPE CMPSB stops at mismatch.
    s.set(6, 0x2200);
    s.set(7, 0x2300);
    s.set(1, 5);
    const cmp = try decode(&m, 0x1000);
    for (0..3) |_| _ = try execute(&s, &m, cmp);
    try std.testing.expectEqual(@as(u64, 2), s.get(1));
    try std.testing.expectEqual(@as(u64, 0x1002), s.pc);
    try std.testing.expect(!s.flags.zero and s.flags.carry);
    try m.initialize(0x1000, &.{ 0xf2, 0xae }); // REPNE SCASB stops at match.
    s.set(0, 'b');
    s.set(7, 0x2200);
    s.set(1, 5);
    const scan = try decode(&m, 0x1000);
    for (0..3) |_| _ = try execute(&s, &m, scan);
    try std.testing.expect(s.flags.zero);
    try std.testing.expectEqual(@as(u64, 2), s.get(1));
    try std.testing.expectEqual(@as(u64, 0x1002), s.pc);

    try m.initialize(0x1000, &.{ 0x67, 0xf3, 0xaa });
    s.set(1, 0xffffffff00000002);
    s.set(7, 0xffffffff00002200);
    const narrow = try decode(&m, 0x1000);
    _ = try execute(&s, &m, narrow);
    try std.testing.expectEqual(@as(u64, 1), s.get(1));
    try std.testing.expectEqual(@as(u64, 0x2201), s.get(7));
    try m.initialize(0x1000, &.{ 0x66, 0xad }); // LODSW keeps upper accumulator bits.
    s.set(0, 0x123456789abc0000);
    s.set(6, 0x2300);
    const load = try decode(&m, 0x1000);
    _ = try execute(&s, &m, load);
    try std.testing.expectEqual(@as(u64, 0x123456789abc6161), s.get(0));
    try std.testing.expectEqual(@as(u64, 0x2302), s.get(6));

    try m.initialize(0x1000, &.{ 0xf3, 0xaa });
    s.set(7, 0x2fff);
    s.set(1, 2);
    const faulting = try decode(&m, 0x1000);
    _ = try execute(&s, &m, faulting);
    const completed = s.instructions;
    try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, faulting));
    try std.testing.expectEqual(completed, s.instructions);
    try std.testing.expectEqual(@as(u64, 0x1000), s.pc);
    try std.testing.expectEqual(@as(u64, 1), s.get(1));
    try std.testing.expectEqual(@as(u64, 0x3000), s.get(7));
}

test "TZCNT and LZCNT zero input, width and result flags" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    for ([_]u8{ 0xbc, 0xbd }) |opcode| {
        for ([_]u7{ 16, 32, 64 }) |width| {
            const bytes: []const u8 = if (width == 16) &.{ 0x66, 0xf3, 0x0f, opcode, 0xc1 } else if (width == 64) &.{ 0xf3, 0x48, 0x0f, opcode, 0xc1 } else &.{ 0xf3, 0x0f, opcode, 0xc1 };
            try m.initialize(0x1000, bytes);
            const instruction = try decode(&m, 0x1000);
            for ([_]u64{ 0, 1, @as(u64, 1) << @as(u6, @intCast(width - 1)) }) |value| {
                s.set(1, value);
                _ = try @import("../interpreter.zig").execute(&s, &m, instruction);
                const expected: u64 = if (value == 0) width else if ((opcode == 0xbc) == (value == 1)) 0 else width - 1;
                try std.testing.expectEqual(expected, s.get(0) & ir.mask(width));
                try std.testing.expectEqual(value == 0, s.flags.carry);
                try std.testing.expectEqual(expected == 0, s.flags.zero);
            }
        }
    }
}

test "SHLD and SHRD decode both counts and preserve aliases, widths, flags and fault state" {
    const execute = @import("../interpreter.zig").execute;
    const State = @import("state.zig").State;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true, .write = true });
    const Form = enum { register, alias, memory, cl_destination, cl_source };
    for ([_]u7{ 16, 32, 64 }) |width| {
        for ([_]u8{ 0xa4, 0xa5, 0xac, 0xad }) |ext| {
            for ([_]Form{ .register, .alias, .memory, .cl_destination, .cl_source }) |form| {
                for (0..256) |raw| {
                    var code: [8]u8 = undefined;
                    var size: usize = 0;
                    if (width == 16) {
                        code[size] = 0x66;
                        size += 1;
                    }
                    code[size] = 0x40 | (if (width == 64) @as(u8, 8) else 0) | (if (form == .cl_source) @as(u8, 0) else 4) | (if (form == .cl_destination) @as(u8, 0) else 1);
                    size += 1;
                    code[size] = 0x0f;
                    code[size + 1] = ext;
                    code[size + 2] = if (form == .memory) 0x08 else if (form == .alias or form == .cl_destination) 0xc9 else 0xc8;
                    size += 3;
                    if (ext & 1 == 0) {
                        code[size] = @intCast(raw);
                        size += 1;
                    }
                    try m.initialize(0x1000, code[0..size]);
                    const instruction = try decode(&m, 0x1000);
                    try std.testing.expectEqual(@as(u64, 0x1000 + size), instruction.next);
                    for ([_]u64{ 0, 0xffffffffffffffff, 0x80017fff89abcdef, 0x7ffe800076543210 }) |initial| {
                        var s = State{ .architecture = .x86_64, .pc = 0x1000 };
                        s.set(8, if (form == .memory) 0x2000 else initial);
                        s.set(9, ~initial);
                        s.set(1, if (ext & 1 != 0) 0x9876543210abcd00 | raw else initial);
                        try m.writeInt(0x2000, width, initial);
                        const destination: u6 = if (form == .alias) 9 else if (form == .cl_destination) 1 else 8;
                        const original = if (form == .memory) initial else s.get(destination);
                        const original_source = s.get(if (form == .cl_source) 1 else 9);
                        var expected = original & ir.mask(width);
                        var source = original_source & ir.mask(width);
                        var carry = true;
                        const count = raw & (if (width == 64) @as(usize, 63) else 31);
                        const high: u6 = @intCast(width - 1);
                        for (0..count) |_| {
                            if (ext < 0xac) {
                                carry = expected >> high != 0;
                                expected = ((expected << 1) | (source >> high)) & ir.mask(width);
                                source = (source << 1) & ir.mask(width);
                            } else {
                                carry = expected & 1 != 0;
                                expected = (expected >> 1) | ((source & 1) << high);
                                source >>= 1;
                            }
                        }
                        s.flags = .{ .carry = true, .zero = true, .sign = true, .parity = true, .overflow = true, .auxiliary = true, .direction = true };
                        const before = s.flags.bits();
                        _ = try execute(&s, &m, instruction);
                        if (count > width) continue; // Intel leaves these 16-bit results and flags undefined.
                        const full = if (width == 16) (original & ~@as(u64, 0xffff)) | expected else expected;
                        try std.testing.expectEqual(if (form == .memory) expected else full, if (form == .memory) try m.readInt(0x2000, width, .read) else s.get(destination));
                        if (count == 0) {
                            try std.testing.expectEqual(before, s.flags.bits());
                        } else {
                            try std.testing.expectEqual(carry, s.flags.carry);
                            try std.testing.expectEqual(expected == 0, s.flags.zero);
                            try std.testing.expectEqual(expected >> high != 0, s.flags.sign);
                            try std.testing.expectEqual(@popCount(@as(u8, @truncate(expected))) % 2 == 0, s.flags.parity);
                            if (count == 1) try std.testing.expectEqual(((original & ir.mask(width)) ^ expected) >> high != 0, s.flags.overflow);
                            try std.testing.expect(s.flags.auxiliary and s.flags.direction);
                        }
                        if (destination != 9) try std.testing.expectEqual(~initial, s.get(9));
                    }
                }
            }
        }
    }
    try m.protect(0x2000, 4096, .{ .read = true });
    for ([_]u8{ 0xa4, 0xa5, 0xac, 0xad }) |ext| {
        for ([_]u8{ 0, 1, 63 }) |count| {
            try m.initialize(0x1000, &.{ 0x4d, 0x0f, ext, 0x08, count });
            const instruction = try decode(&m, 0x1000);
            for ([_]u64{ 0x2000, 0x2ffc, 0x3000 }) |address| {
                var s = State{ .architecture = .x86_64, .pc = 0x1000 };
                s.set(8, address);
                s.set(9, 0xabcdef);
                s.set(1, count);
                s.flags = .{ .carry = true, .zero = true, .overflow = true };
                const before = s;
                const expected_error = if (address == 0x2000) error.PermissionDenied else error.UnmappedMemory;
                try std.testing.expectError(expected_error, execute(&s, &m, instruction));
                try std.testing.expectEqualDeep(before, s);
            }
        }
        for ([_]u8{ 0xf0, 0xf2, 0xf3 }) |prefix| {
            try m.initialize(0x1000, &.{ prefix, 0x4d, 0x0f, ext, 0x08, 1 });
            try std.testing.expectError(if (prefix == 0xf0) error.InvalidLockPrefix else error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
        }
    }
}

test "ROL and ROR mask counts, preserve status flags and update carry" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    for ([_]u8{ 0xc0, 0xc8 }) |modrm| {
        for ([_]u7{ 8, 16, 32, 64 }) |width| {
            for ([_]u8{ 0, 1, @intCast(width), @intCast(width + 1), 255 }) |count| {
                const bytes: []const u8 = if (width == 8) &.{ 0xc0, modrm, count } else if (width == 16) &.{ 0x66, 0xc1, modrm, count } else if (width == 64) &.{ 0x48, 0xc1, modrm, count } else &.{ 0xc1, modrm, count };
                try m.initialize(0x1000, bytes);
                const instruction = try decode(&m, 0x1000);
                const initial = (@as(u64, 1) << @as(u6, @intCast(width - 1))) | 1;
                var expected = initial;
                const masked = count & (if (width == 64) @as(u8, 63) else 31);
                for (0..masked % width) |_| {
                    expected = if (modrm == 0xc0) ((expected << 1) | (expected >> @as(u6, @intCast(width - 1)))) & ir.mask(width) else (expected >> 1) | ((expected & 1) << @as(u6, @intCast(width - 1)));
                }
                s.set(0, initial);
                s.flags = .{ .carry = false, .zero = true, .sign = true, .parity = true };
                _ = try @import("../interpreter.zig").execute(&s, &m, instruction);
                try std.testing.expectEqual(expected, s.get(0) & ir.mask(width));
                try std.testing.expect(s.flags.zero and s.flags.sign and s.flags.parity);
                try std.testing.expectEqual(masked != 0 and (if (modrm == 0xc0) expected & 1 != 0 else expected >> @as(u6, @intCast(width - 1)) != 0), s.flags.carry);
                if (masked == 1) {
                    const high = expected >> @as(u6, @intCast(width - 1)) != 0;
                    try std.testing.expectEqual(high != (if (modrm == 0xc0) s.flags.carry else (expected >> @as(u6, @intCast(width - 2))) & 1 != 0), s.flags.overflow);
                }
            }
        }
    }
}

test "RDTSC returns a monotonic virtual counter in zero-extended EDX:EAX" {
    const execute = @import("../interpreter.zig").execute;
    const host = @import("../host.zig");
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.initialize(0x1000, &.{ 0x0f, 0x31, 0xf0, 0x0f, 0x31 });
    const i = try decode(&m, 0x1000);
    try std.testing.expectEqual(ir.Op.rdtsc, i.op);
    try std.testing.expectEqual(@as(u64, 0x1002), i.next);
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.flags = .{ .carry = true, .parity = true, .zero = true, .sign = true, .overflow = true, .direction = true };
    const flags = s.flags.bits();
    s.set(1, 0x123456789abcdef0);
    var previous: u64 = 0;
    for (0..2) |_| {
        s.set(0, 0xffffffffffffffff);
        s.set(2, 0xffffffffffffffff);
        const before = try host.nowNs();
        _ = try execute(&s, &m, i);
        const after = try host.nowNs();
        try std.testing.expect(s.get(0) <= 0xffffffff and s.get(2) <= 0xffffffff);
        const counter = (s.get(2) << 32) | s.get(0);
        try std.testing.expect(counter >= before and counter <= after and counter >= previous);
        previous = counter;
        try std.testing.expectEqual(flags, s.flags.bits());
        try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), s.get(1));
        try std.testing.expectEqual(i.next, s.pc);
    }
    try std.testing.expectEqual(@as(u64, 2), s.instructions);
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, i.next));
}

test "SSE half-register transfers preserve lanes and access exactly eight bytes" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    const a: u64 = 0x1122334455667788;
    const b: u64 = 0x99aabbccddeeff00;
    const c: u64 = 0x0102030405060708;
    const d: u64 = 0x1020304050607080;
    const memory: u64 = 0x876543210fedcba9;
    const cases = [_]struct { bytes: []const u8, low: u64, high: u64, stored: u64 = memory }{
        .{ .bytes = &.{ 0x0f, 0x12, 0x07 }, .low = memory, .high = b },
        .{ .bytes = &.{ 0x0f, 0x16, 0x07 }, .low = a, .high = memory },
        .{ .bytes = &.{ 0x66, 0x0f, 0x12, 0x07 }, .low = memory, .high = b },
        .{ .bytes = &.{ 0x66, 0x0f, 0x16, 0x07 }, .low = a, .high = memory },
        .{ .bytes = &.{ 0x0f, 0x13, 0x07 }, .low = a, .high = b, .stored = a },
        .{ .bytes = &.{ 0x0f, 0x17, 0x07 }, .low = a, .high = b, .stored = b },
        .{ .bytes = &.{ 0x66, 0x0f, 0x13, 0x07 }, .low = a, .high = b, .stored = a },
        .{ .bytes = &.{ 0x66, 0x0f, 0x17, 0x07 }, .low = a, .high = b, .stored = b },
        .{ .bytes = &.{ 0x0f, 0x12, 0xc1 }, .low = d, .high = b },
        .{ .bytes = &.{ 0x0f, 0x16, 0xc1 }, .low = a, .high = c },
        .{ .bytes = &.{ 0x0f, 0x12, 0xc0 }, .low = b, .high = b },
        .{ .bytes = &.{ 0x0f, 0x16, 0xc0 }, .low = a, .high = a },
    };
    for (cases) |case| {
        try m.initialize(0x1000, case.bytes);
        for ([_]u64{ 0x1103, 0x1ff8 }) |addr| {
            var s = @import("state.zig").State{ .architecture = .x86_64 };
            s.set(7, addr);
            s.flags = .{ .carry = true, .overflow = true };
            std.mem.writeInt(u64, s.vectors[0][0..8], a, .little);
            std.mem.writeInt(u64, s.vectors[0][8..16], b, .little);
            std.mem.writeInt(u64, s.vectors[1][0..8], c, .little);
            std.mem.writeInt(u64, s.vectors[1][8..16], d, .little);
            try m.writeInt(addr, 64, memory);
            const i = try decode(&m, 0x1000);
            _ = try execute(&s, &m, i);
            try std.testing.expectEqual(case.low, std.mem.readInt(u64, s.vectors[0][0..8], .little));
            try std.testing.expectEqual(case.high, std.mem.readInt(u64, s.vectors[0][8..16], .little));
            try std.testing.expectEqual(case.stored, try m.readInt(addr, 64, .read));
            try std.testing.expectEqual(c, std.mem.readInt(u64, s.vectors[1][0..8], .little));
            try std.testing.expectEqual(d, std.mem.readInt(u64, s.vectors[1][8..16], .little));
            try std.testing.expect(s.flags.carry and s.flags.overflow);
        }
    }
    for ([_][]const u8{ &.{ 0x66, 0x0f, 0x12, 0xc1 }, &.{ 0x66, 0x0f, 0x16, 0xc1 }, &.{ 0x0f, 0x13, 0xc1 }, &.{ 0x0f, 0x17, 0xc1 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
    }
    try m.initialize(0x1000, &.{ 0x0f, 0x16, 0x07 });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(7, 0x1ffc);
    s.vectors[0] = @splat(0xab);
    const original = s.vectors[0];
    try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, try decode(&m, 0x1000)));
    try std.testing.expectEqualSlices(u8, &original, &s.vectors[0]);
    try std.testing.expectEqual(@as(u64, 0), s.instructions);
}

test "CPUID exposes a conservative virtual CPU without host feature leakage" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.initialize(0x1000, &.{ 0x0f, 0xa2, 0xf0, 0x0f, 0xa2 });
    const i = try decode(&m, 0x1000);
    try std.testing.expectEqual(ir.Op.cpuid, i.op);
    const cases = [_]struct { leaf: u32, result: [4]u32 }{
        .{ .leaf = 0, .result = .{ 1, 0x756e6547, 0x6c65746e, 0x49656e69 } },
        .{ .leaf = 1, .result = .{ 0x600, 0x10000, 0x2000, 0x7808111 } },
        .{ .leaf = 7, .result = .{ 0, 0, 0, 0 } },
        .{ .leaf = 0x80000000, .result = .{ 0x80000001, 0, 0, 0 } },
        .{ .leaf = 0x80000001, .result = .{ 0, 0, 0, 0x20000800 } },
        .{ .leaf = 0xffffffff, .result = .{ 0, 0, 0, 0 } },
    };
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.flags = .{ .carry = true, .zero = true, .overflow = true };
    const flags = s.flags.bits();
    s.set(7, 0xabcdef9876543210);
    for (cases) |case| {
        s.set(0, @as(u64, case.leaf) | 0xffffffff00000000);
        s.set(1, 0xffffffffffffffff); // No supported leaf uses a subleaf.
        s.set(2, 0xffffffffffffffff);
        s.set(3, 0xffffffffffffffff);
        _ = try execute(&s, &m, i);
        for ([_]u6{ 0, 3, 1, 2 }, case.result) |reg, value| try std.testing.expectEqual(@as(u64, value), s.get(reg));
        try std.testing.expectEqual(flags, s.flags.bits());
        try std.testing.expectEqual(@as(u64, 0xabcdef9876543210), s.get(7));
        try std.testing.expectEqual(i.next, s.pc);
    }
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, i.next));
}

test "Short XCHG accumulator encodings honor operand width and extended registers" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    const cases = [_]struct { bytes: []const u8, reg: u6, width: u7 }{
        .{ .bytes = &.{0x91}, .reg = 1, .width = 32 },
        .{ .bytes = &.{ 0x66, 0x97 }, .reg = 7, .width = 16 },
        .{ .bytes = &.{ 0x48, 0x93 }, .reg = 3, .width = 64 },
        .{ .bytes = &.{ 0x41, 0x90 }, .reg = 8, .width = 32 },
        .{ .bytes = &.{ 0x41, 0x92 }, .reg = 10, .width = 32 },
        .{ .bytes = &.{ 0x49, 0x97 }, .reg = 15, .width = 64 },
        .{ .bytes = &.{ 0x66, 0x41, 0x95 }, .reg = 13, .width = 16 },
    };
    for (cases) |case| {
        try m.initialize(0x1000, case.bytes);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(ir.Op.exchange, i.op);
        try std.testing.expectEqual(case.width, i.width);
        var s = @import("state.zig").State{ .architecture = .x86_64 };
        const a: u64 = 0x1122334455667788;
        const b: u64 = 0x99aabbccddeeff00;
        s.set(0, a);
        s.set(case.reg, b);
        s.flags = .{ .carry = true, .overflow = true, .direction = true };
        const flags = s.flags.bits();
        _ = try execute(&s, &m, i);
        const mask = ir.mask(case.width);
        try std.testing.expectEqual((b & mask) | (if (case.width == 16) a & ~mask else 0), s.get(0));
        try std.testing.expectEqual((a & mask) | (if (case.width == 16) b & ~mask else 0), s.get(case.reg));
        try std.testing.expectEqual(flags, s.flags.bits());
    }
    for ([_][]const u8{ &.{0x90}, &.{ 0xf3, 0x90 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectEqual(ir.Op.nop, (try decode(&m, 0x1000)).op);
    }
}

test "CMOV reads untaken memory and zero-extends untaken 32-bit destinations" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    const cases = [_]struct { bytes: []const u8, width: u7 }{
        .{ .bytes = &.{ 0x66, 0x0f, 0x44, 0xc1 }, .width = 16 },
        .{ .bytes = &.{ 0x0f, 0x44, 0xc1 }, .width = 32 },
        .{ .bytes = &.{ 0x48, 0x0f, 0x44, 0xc1 }, .width = 64 },
    };
    for (cases) |case| {
        try m.initialize(0x1000, case.bytes);
        for ([_]bool{ false, true }) |take| {
            var s = @import("state.zig").State{ .architecture = .x86_64 };
            const destination: u64 = 0x1122334455667788;
            const source: u64 = 0x99aabbccddeeff00;
            s.set(0, destination);
            s.set(1, source);
            s.flags = .{ .zero = take, .carry = true, .overflow = true };
            const flags = s.flags.bits();
            _ = try execute(&s, &m, try decode(&m, 0x1000));
            const mask = ir.mask(case.width);
            const expected = if (take) (source & mask) | (if (case.width == 16) destination & ~mask else 0) else if (case.width == 32) destination & mask else destination;
            try std.testing.expectEqual(expected, s.get(0));
            try std.testing.expectEqual(flags, s.flags.bits());
        }
    }
    try m.initialize(0x1000, &.{ 0x0f, 0x44, 0x07 });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(0, 0x1122334455667788);
    s.set(7, 0x2000);
    s.flags.zero = false;
    try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, try decode(&m, 0x1000)));
    try std.testing.expectEqual(@as(u64, 0x1122334455667788), s.get(0));
    try std.testing.expectEqual(@as(u64, 0), s.instructions);
}

test "CMPXCHG8B and CMPXCHG16B compare both halves and write on both outcomes" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    const cases = [_]struct { bytes: []const u8, half: u7, base: u6 = 7 }{
        .{ .bytes = &.{ 0x0f, 0xc7, 0x0f }, .half = 32 },
        .{ .bytes = &.{ 0xf0, 0x0f, 0xc7, 0x0f }, .half = 32 },
        .{ .bytes = &.{ 0x66, 0x0f, 0xc7, 0x0f }, .half = 32 },
        .{ .bytes = &.{ 0x48, 0x0f, 0xc7, 0x0f }, .half = 64 },
        .{ .bytes = &.{ 0xf0, 0x48, 0x0f, 0xc7, 0x0f }, .half = 64 },
        .{ .bytes = &.{ 0x49, 0x0f, 0xc7, 0x08 }, .half = 64, .base = 8 },
    };
    for (cases) |case| {
        try m.initialize(0x1000, case.bytes);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(ir.Op.cmpxchg_pair, i.op);
        try std.testing.expectEqual(case.half, i.source_width);
        const addr: u64 = if (case.half == 32) 0x1103 else 0x1100;
        const half_size: u64 = case.half / 8;
        const low = @as(u64, 0x0123456789abcdef) & ir.mask(case.half);
        const high = @as(u64, 0xfedcba9876543210) & ir.mask(case.half);
        for ([_]bool{ false, true }) |equal| {
            var s = @import("state.zig").State{ .architecture = .x86_64 };
            s.set(case.base, addr);
            const a = low ^ @as(u64, @intFromBool(!equal)) | (if (case.half == 32) @as(u64, 0xaabbccdd00000000) else 0);
            const d = high | (if (case.half == 32) @as(u64, 0x1122334400000000) else 0);
            s.set(0, a);
            s.set(2, d);
            s.set(3, 0x8877665544332211);
            s.set(1, 0x1122334455667788);
            s.flags = .{ .carry = true, .parity = true, .sign = true, .overflow = true, .direction = true };
            const unchanged_flags = s.flags.bits();
            try m.writeInt(addr, case.half, low);
            try m.writeInt(addr + half_size, case.half, high);
            const writes = m.writes;
            _ = try execute(&s, &m, i);
            try std.testing.expectEqual(writes + 1, m.writes);
            try std.testing.expectEqual(equal, s.flags.zero);
            try std.testing.expectEqual(unchanged_flags, s.flags.bits() & ~@as(u64, 64));
            try std.testing.expectEqual(if (equal) a else low, s.get(0));
            try std.testing.expectEqual(if (equal) d else high, s.get(2));
            try std.testing.expectEqual(if (equal) s.get(3) & ir.mask(case.half) else low, try m.readInt(addr, case.half, .read));
            try std.testing.expectEqual(if (equal) s.get(1) & ir.mask(case.half) else high, try m.readInt(addr + half_size, case.half, .read));
            try std.testing.expectEqual(@as(u64, 0x8877665544332211), s.get(3));
            try std.testing.expectEqual(@as(u64, 0x1122334455667788), s.get(1));
        }
    }
    for ([_][]const u8{ &.{ 0x0f, 0xc7, 0xc8 }, &.{ 0x48, 0x0f, 0xc7, 0xc8 }, &.{ 0x0f, 0xc7, 0x37 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
    }
}

test "Compare-exchange memory faults preserve flags and registers even on mismatch" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.map(0x2000, 4096, .{ .read = true });
    try m.initialize(0x2000, &.{ 1, 2, 3, 4, 5, 6, 7, 8 });
    for ([_][]const u8{ &.{ 0x0f, 0xb1, 0x0f }, &.{ 0x0f, 0xc7, 0x0f }, &.{ 0x48, 0x0f, 0xc7, 0x0f } }) |bytes| {
        try m.initialize(0x1000, bytes);
        var s = @import("state.zig").State{ .architecture = .x86_64 };
        s.set(7, 0x2000);
        s.set(0, 0xffffffffffffffff);
        s.flags.zero = true;
        const original = s;
        const writes = m.writes;
        try std.testing.expectError(error.PermissionDenied, execute(&s, &m, try decode(&m, 0x1000)));
        try std.testing.expect(std.meta.eql(original, s));
        try std.testing.expectEqual(writes, m.writes);
    }
    try m.initialize(0x1000, &.{ 0x48, 0x0f, 0xc7, 0x0f });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(7, 0x2001);
    try std.testing.expectError(error.MisalignedMemory, execute(&s, &m, try decode(&m, 0x1000)));
    try m.initialize(0x1000, &.{ 0x0f, 0xc7, 0x0f });
    s.set(7, 0x1ffc); // One half writable, the other half read-only.
    const before = try m.readInt(0x1ffc, 64, .read);
    const original = s;
    const writes = m.writes;
    try std.testing.expectError(error.PermissionDenied, execute(&s, &m, try decode(&m, 0x1000)));
    try std.testing.expect(std.meta.eql(original, s));
    try std.testing.expectEqual(before, try m.readInt(0x1ffc, 64, .read));
    try std.testing.expectEqual(writes, m.writes);
}

test "32-bit addresses wrap offsets before FS and keep 64-bit stack and branch targets" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 8192, .{ .read = true, .write = true, .execute = true });
    try m.map(0x100001000, 8192, .{ .read = true, .write = true, .execute = true });
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(12, 0xdeadbeef00000880);
    s.set(13, 0xcafe1234fffffff8);
    s.fs_base = 0x100000000;
    try m.writeInt(0x100002200, 64, 0x123456789abcdef0);
    try m.initialize(0x1000, &.{ 0x64, 0x67, 0x4b, 0x8b, 0x44, 0xa5, 0x08 });
    const sib = try decode(&m, 0x1000);
    try std.testing.expectEqual(@as(u7, 32), sib.src.mem.width);
    _ = try execute(&s, &m, sib);
    try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), s.get(0));
    try m.initialize(0x1000, &.{ 0x64, 0x67, 0x4b, 0x8d, 0x44, 0xa5, 0x08 });
    _ = try execute(&s, &m, try decode(&m, 0x1000));
    try std.testing.expectEqual(@as(u64, 0x2200), s.get(0));
    // EIP-relative offsets truncate the next PC and the signed sum to 32 bits.
    try m.writeInt(0x2200, 32, 0x87654321);
    try m.initialize(0x100001000, &.{ 0x67, 0x8b, 0x05, 0xf9, 0x11, 0, 0 });
    _ = try execute(&s, &m, try decode(&m, 0x100001000));
    try std.testing.expectEqual(@as(u64, 0x87654321), s.get(0));
    // A no-base SIB negative displacement is zero-extended after address wrapping.
    try m.initialize(0x1000, &.{ 0x67, 0x48, 0x8d, 0x04, 0x25, 0xff, 0xff, 0xff, 0xff });
    _ = try execute(&s, &m, try decode(&m, 0x1000));
    try std.testing.expectEqual(@as(u64, 0xffffffff), s.get(0));
    try m.initialize(0x100001000, &.{ 0x67, 0xe8, 0x10, 0, 0, 0 });
    s.set(4, 0x100002008);
    _ = try execute(&s, &m, try decode(&m, 0x100001000));
    try std.testing.expectEqual(@as(u64, 0x100001016), s.pc);
    try std.testing.expectEqual(@as(u64, 0x100002000), s.get(4));
    try std.testing.expectEqual(@as(u64, 0x100001006), try m.readInt(s.get(4), 64, .read));
}

test "XADD exchanges old operands, stages memory faults and handles aliases" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 8192, .{ .read = true, .write = true, .execute = true });
    for ([_]u7{ 8, 16, 32, 64 }) |width| {
        const bytes: []const u8 = if (width == 8) &.{ 0x0f, 0xc0, 0xc8 } else if (width == 16) &.{ 0x66, 0x0f, 0xc1, 0xc8 } else if (width == 32) &.{ 0x0f, 0xc1, 0xc8 } else &.{ 0x48, 0x0f, 0xc1, 0xc8 };
        try m.initialize(0x1000, bytes);
        var s = @import("state.zig").State{ .architecture = .x86_64 };
        s.set(0, ir.mask(width));
        s.set(1, 1);
        _ = try execute(&s, &m, try decode(&m, 0x1000));
        try std.testing.expectEqual(@as(u64, 0), s.get(0));
        try std.testing.expectEqual(ir.mask(width), s.get(1));
        try std.testing.expect(s.flags.carry and s.flags.zero and s.flags.parity and !s.flags.sign and !s.flags.overflow);
        s.set(0, ir.mask(width) >> 1);
        s.set(1, 1);
        _ = try execute(&s, &m, try decode(&m, 0x1000));
        try std.testing.expect(s.flags.overflow and s.flags.sign and !s.flags.carry);
    }
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    try m.initialize(0x1000, &.{ 0x0f, 0xc0, 0xc4 }); // XADD AH,AL.
    s.set(0, 0xdeadbeef00000102);
    _ = try execute(&s, &m, try decode(&m, 0x1000));
    try std.testing.expectEqual(@as(u64, 0xdeadbeef00000301), s.get(0));
    try m.initialize(0x1000, &.{ 0x0f, 0xc1, 0xc0 }); // XADD EAX,EAX.
    s.set(0, 0xabcdef0100000003);
    _ = try execute(&s, &m, try decode(&m, 0x1000));
    try std.testing.expectEqual(@as(u64, 6), s.get(0));
    try m.initialize(0x1000, &.{ 0xf0, 0x48, 0x0f, 0xc1, 0x3f }); // LOCK XADD [rdi],rdi.
    try m.writeInt(0x2ff8, 64, 7);
    s.set(7, 0x2ff8);
    const memory = try decode(&m, 0x1000);
    _ = try execute(&s, &m, memory);
    try std.testing.expectEqual(@as(u64, 0x2fff), try m.readInt(0x2ff8, 64, .read));
    try std.testing.expectEqual(@as(u64, 7), s.get(7));
    s.set(7, 0x2ffc);
    const before = s;
    try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, memory));
    try std.testing.expect(std.meta.eql(before, s));
    s.set(7, 0x2ff8);
    try m.protect(0x2000, 4096, .{ .read = true });
    const protected = s;
    try std.testing.expectError(error.PermissionDenied, execute(&s, &m, memory));
    try std.testing.expect(std.meta.eql(protected, s));
    try m.initialize(0x1000, &.{ 0xf0, 0x0f, 0xc1, 0xc0 });
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
}

test "float shuffles and unpacks select both source halves with exact bits and checked memory" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    var a: [16]u8 = undefined;
    var b: [16]u8 = undefined;
    for (0..16) |n| {
        a[n] = @intCast(n);
        b[n] = @intCast(128 + n);
    }
    try m.write(0x1ff0, &b);
    for ([_]usize{ 4, 8 }) |element| {
        for ([_]bool{ false, true }) |memory| {
            for (0..256) |control| {
                var bytes: [6]u8 = .{ 0x66, 0x45, 0x0f, 0xc6, if (memory) 0x07 else 0xc1, @intCast(control) };
                if (memory) bytes[1] = 0x44;
                const code = if (element == 4) bytes[1..] else bytes[0..];
                try m.initialize(0x1000, code);
                var s = @import("state.zig").State{ .architecture = .x86_64 };
                s.set(7, 0x1ff0);
                s.setVector(8, a);
                s.setVector(9, b);
                s.x86_fp.mxcsr = 0x1fbf;
                s.flags.carry = true;
                var expected: [16]u8 = undefined;
                const lanes = 16 / element;
                for (0..lanes) |lane| {
                    const index = (control >> @as(u6, @intCast(lane * (if (element == 8) @as(usize, 1) else 2)))) & (lanes - 1);
                    const data = if (lane < lanes / 2) a else b;
                    @memcpy(expected[lane * element ..][0..element], data[index * element ..][0..element]);
                }
                _ = try execute(&s, &m, try decode(&m, 0x1000));
                try std.testing.expectEqualSlices(u8, &expected, &s.getVector(8));
                try std.testing.expect(s.flags.carry);
                try std.testing.expectEqual(@as(u32, 0x1fbf), s.x86_fp.mxcsr);
            }
        }
    }
    for ([_]usize{ 4, 8 }) |element| {
        for (0..4) |variant| {
            var bytes: [5]u8 = .{ 0x66, if (variant >= 2) 0x44 else 0x45, 0x0f, @intCast(0x14 + (variant & 1)), if (variant >= 2) 0x07 else 0xc1 };
            try m.initialize(0x1000, if (element == 4) bytes[1..] else &bytes);
            var unpacked = @import("state.zig").State{ .architecture = .x86_64 };
            unpacked.set(7, 0x1ff0);
            unpacked.setVector(8, a);
            unpacked.setVector(9, b);
            const expected = if (element == 4) [2][16]u8{
                .{ 0, 1, 2, 3, 128, 129, 130, 131, 4, 5, 6, 7, 132, 133, 134, 135 },
                .{ 8, 9, 10, 11, 136, 137, 138, 139, 12, 13, 14, 15, 140, 141, 142, 143 },
            } else [2][16]u8{
                .{ 0, 1, 2, 3, 4, 5, 6, 7, 128, 129, 130, 131, 132, 133, 134, 135 },
                .{ 8, 9, 10, 11, 12, 13, 14, 15, 136, 137, 138, 139, 140, 141, 142, 143 },
            };
            _ = try execute(&unpacked, &m, try decode(&m, 0x1000));
            try std.testing.expectEqualSlices(u8, &expected[variant & 1], &unpacked.getVector(8));
        }
    }
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    try m.initialize(0x1000, &.{ 0x66, 0x0f, 0xc6, 0x07, 0 });
    const instruction = try decode(&m, 0x1000);
    s.set(7, 0x2000);
    var before = s;
    try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, instruction));
    try std.testing.expect(std.meta.eql(before, s));
    s.set(7, 0x1ff8);
    before = s;
    try std.testing.expectError(error.MisalignedMemory, execute(&s, &m, instruction));
    try std.testing.expect(std.meta.eql(before, s));
}

test "MOVMSKPS and MOVMSKPD extract raw signs and zero-extend general registers" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    for ([_]usize{ 4, 8 }) |element| {
        var bytes = [_]u8{ 0x66, 0x4d, 0x0f, 0x50, 0xc8 };
        try m.initialize(0x1000, if (element == 4) bytes[1..] else &bytes);
        const instruction = try decode(&m, 0x1000);
        for (0..@as(usize, 1) << @intCast(16 / element)) |mask| {
            var s = @import("state.zig").State{ .architecture = .x86_64 };
            var vector: [16]u8 = @splat(0x7f);
            for (0..16 / element) |lane| vector[(lane + 1) * element - 1] = if (mask & (@as(usize, 1) << @intCast(lane)) != 0) 0xff else 0x7f;
            s.setVector(8, vector);
            s.set(9, 0xffffffffffffffff);
            s.flags.carry = true;
            s.x86_fp.mxcsr = 0x1fbf;
            _ = try execute(&s, &m, instruction);
            try std.testing.expectEqual(@as(u64, mask), s.get(9));
            try std.testing.expectEqualSlices(u8, &vector, &s.getVector(8));
            try std.testing.expect(s.flags.carry);
            try std.testing.expectEqual(@as(u32, 0x1fbf), s.x86_fp.mxcsr);
        }
    }
    try m.initialize(0x1000, &.{ 0x0f, 0x50, 0x07 });
    try std.testing.expectError(error.InvalidInstruction, decode(&m, 0x1000));
}

test "single-thread fences, prefetch hints and disabled CET reads preserve guest state" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    for ([_][]const u8{ &.{ 0x0f, 0xae, 0xe8 }, &.{ 0x0f, 0xae, 0xf0 }, &.{ 0x0f, 0xae, 0xff }, &.{ 0xf3, 0x0f, 0x1e, 0xc8 }, &.{ 0xf3, 0x49, 0x0f, 0x1e, 0xcf }, &.{ 0x41, 0x0f, 0x18, 0x09 }, &.{ 0x0f, 0x18, 0x5f, 0x40 } }) |bytes| {
        try m.initialize(0x1000, bytes);
        var s = @import("state.zig").State{ .architecture = .x86_64, .pc = 0x1000 };
        s.set(0, 0xabcdef0123456789);
        s.set(15, 0x123456789abcdef0);
        s.flags = .{ .carry = true, .zero = true, .sign = true };
        var expected = s;
        expected.pc += bytes.len;
        expected.instructions += 1;
        _ = try execute(&s, &m, try decode(&m, 0x1000));
        try std.testing.expect(std.meta.eql(expected, s));
    }
    try m.initialize(0x1000, &.{ 0xf0, 0x0f, 0xae, 0xf0 });
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
}

test "MMX PINSRW PEXTRW and PMOVMSKB preserve GP field extensions and wrap selectors" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true });
    try m.map(0x4000, 4096, .{ .write = true });
    const left: u64 = 0x8877665544332211;
    const scalar: u64 = 0x11223344fedcba98;
    const word = [_]u8{ 0x98, 0xba };
    try m.initialize(0x2ffe, &word);
    for ([_]u8{ 0xc4, 0xc5, 0xd7 }) |opcode| for (0..256) |imm| {
        const insert = opcode == 0xc4;
        for (0..@as(usize, if (insert) 8 else 16)) |dst| for (0..@as(usize, if (insert) 17 else 8)) |src| {
            const memory = insert and src == 16;
            const rex: u8 = if (insert) 0x4c | (if (src >= 8) @as(u8, 1) else 0) else 0x49 | (if (dst >= 8) @as(u8, 4) else 0);
            const code = [_]u8{ rex, 0x0f, opcode, @intCast(((dst & 7) << 3) | (if (memory) 0 else 0xc0 | (src & 7))), @intCast(imm) };
            try m.initialize(0x1000, code[0..if (opcode == 0xd7) @as(usize, 4) else 5]);
            const i = try decode(&m, 0x1000);
            if (insert) {
                try std.testing.expectEqual(@as(u5, @intCast(16 + dst)), i.dst.vector);
                if (!memory) try std.testing.expectEqual(@as(u6, @intCast(src)), i.src.reg.index);
            } else {
                try std.testing.expectEqual(@as(u6, @intCast(dst)), i.dst.reg.index);
                try std.testing.expectEqual(@as(u5, @intCast(16 + src)), i.src.vector);
            }
            var s = State{ .architecture = .x86_64 };
            s.registers = @splat(0xa5a5a5a5a5a5a5a5);
            s.vectors = @splat(@splat(0xa5));
            s.x86_fp.registers = @splat(@splat(0x6b));
            var data = left;
            if (opcode == 0xd7) {
                data &= 0x7f7f7f7f7f7f7f7f;
                for (0..8) |lane| data |= @as(u64, @intCast((imm >> @as(u3, @intCast(lane))) & 1)) << @as(u6, @intCast(lane * 8 + 7));
            }
            std.mem.writeInt(u64, s.x86_fp.registers[if (insert) dst else src][0..8], data, .little);
            if (insert) s.set(@intCast(if (memory) 8 else src), if (memory) 0x2ffe else scalar);
            s.x86_fp.status = 0x6d20;
            s.x86_fp.tag = 0x81;
            s.x86_fp.mxcsr = 0xffbf;
            s.flags = .{ .carry = true, .parity = true, .auxiliary = true, .zero = true, .sign = true, .overflow = true, .direction = true };
            const before = s;
            var expected = before;
            expected.pc = i.next;
            expected.instructions += 1;
            const shift: u6 = @intCast((imm & 3) * 16);
            if (insert) {
                var value: [16]u8 = @splat(0);
                std.mem.writeInt(u64, value[0..8], (left & ~(@as(u64, 0xffff) << shift)) | ((scalar & 0xffff) << shift), .little);
                expected.setVector(@intCast(16 + dst), value);
            } else {
                expected.set(@intCast(dst), if (opcode == 0xd7) imm else (left >> shift) & 0xffff);
                expected.x86_fp.enterMmx();
            }
            _ = try execute(&s, &m, i);
            try std.testing.expectEqualDeep(expected, s);
            if (imm == 255) {
                if (memory) for ([_]struct { addr: u64, err: anyerror }{ .{ .addr = 0x2fff, .err = error.UnmappedMemory }, .{ .addr = 0x4000, .err = error.PermissionDenied } }) |fault| {
                    s = before;
                    s.set(8, fault.addr);
                    const saved = s;
                    try std.testing.expectError(fault.err, execute(&s, &m, i));
                    try std.testing.expectEqualDeep(saved, s);
                };
                s = before;
                s.x86_fp.control &= ~@as(u16, 1);
                s.x86_fp.status |= 1;
                s.set(8, 0x4000);
                const pending = s;
                try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
                try std.testing.expectEqualDeep(pending, s);
            }
        };
        if (imm == 255) {
            if (!insert) {
                try m.initialize(0x1000, &.{ 0x0f, opcode, 0, 0 });
                try std.testing.expectError(error.InvalidInstruction, decode(&m, 0x1000));
            }
            try m.initialize(0x1000, &.{ 0xf0, 0x0f, opcode, 0xc0, 0 });
            try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
            try m.initialize(0x1000, &.{ 0xf3, 0x0f, opcode, 0xc0, 0 });
            try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
        }
    };
}

test "PSHUFW and PALIGNR handle every immediate, MMX field and alias with exact eight-byte sources" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true });
    try m.map(0x4000, 4096, .{ .write = true });
    const left: u64 = 0x8888777766665555;
    const right: u64 = 0x4321321021031032;
    for ([_]bool{ false, true }) |palignr| for (0..256) |imm| for ([_]u8{ 0x40, 0x4f }) |rex| for (0..8) |dst| for (0..9) |src| {
        const memory = src == 8;
        const modrm: u8 = @intCast((dst << 3) | (if (memory) 0 else 0xc0 | src));
        const code = if (palignr) [_]u8{ rex, 0x0f, 0x3a, 0x0f, modrm, @intCast(imm) } else [_]u8{ rex, 0x0f, 0x70, modrm, @intCast(imm), 0 };
        try m.initialize(0x1000, code[0..if (palignr) @as(usize, 6) else 5]);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(@as(u5, 8), i.vector_bytes);
        try std.testing.expectEqual(@as(u4, if (palignr) 1 else 2), i.vector_element);
        try std.testing.expect(!i.vector_aligned);
        try std.testing.expectEqual(@as(u5, @intCast(16 + dst)), i.dst.vector);
        if (!memory) try std.testing.expectEqual(@as(u5, @intCast(16 + src)), i.src.vector);
        var s = State{ .architecture = .x86_64 };
        const base: u6 = if (rex & 1 != 0) 8 else 0;
        s.set(base, 0x2ff8 - @as(u64, @intFromBool(palignr and imm & 1 != 0)));
        var bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &bytes, right, .little);
        try m.initialize(s.get(base), &bytes);
        s.vectors = @splat(@splat(0xa5));
        s.x86_fp.registers = @splat(@splat(0x6b));
        if (!memory and src != dst) std.mem.writeInt(u64, s.x86_fp.registers[src][0..8], right, .little);
        std.mem.writeInt(u64, s.x86_fp.registers[dst][0..8], left, .little);
        s.x86_fp.status = 0x6d20;
        s.x86_fp.tag = 0x81;
        s.x86_fp.mxcsr = 0xffbf;
        s.flags = .{ .carry = true, .parity = true, .auxiliary = true, .zero = true, .sign = true, .overflow = true, .direction = true };
        const before = s;
        var expected = before;
        expected.pc = i.next;
        expected.instructions += 1;
        const source = if (!memory and src == dst) left else right;
        var value: [16]u8 = @splat(0);
        if (palignr) {
            const joined = (@as(u128, left) << 64) | source;
            std.mem.writeInt(u64, value[0..8], if (imm < 16) @truncate(joined >> @as(u7, @intCast(imm * 8))) else 0, .little);
        } else for (0..4) |lane| {
            const selector: u6 = @intCast(((imm >> @as(u3, @intCast(lane * 2))) & 3) * 16);
            std.mem.writeInt(u16, value[lane * 2 ..][0..2], @truncate(source >> selector), .little);
        }
        expected.setVector(@intCast(16 + dst), value);
        _ = try execute(&s, &m, i);
        try std.testing.expectEqualDeep(expected, s);
        if (imm == 255) {
            if (memory) for ([_]struct { addr: u64, err: anyerror }{ .{ .addr = 0x2ffc, .err = error.UnmappedMemory }, .{ .addr = 0x4000, .err = error.PermissionDenied } }) |fault| {
                s = before;
                s.set(base, fault.addr);
                const saved = s;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            };
            s = before;
            s.x86_fp.control &= ~@as(u16, 1);
            s.x86_fp.status |= 1;
            s.set(base, 0x4000);
            const pending = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(pending, s);
        }
    };
    try m.initialize(0x1000, &.{ 0xf0, 0x0f, 0x70, 0xc0, 0 });
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
    try m.initialize(0x1000, &.{ 0xf0, 0x0f, 0x3a, 0x0f, 0xc0, 0 });
    try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
    for ([_]u8{ 0xf2, 0xf3 }) |prefix| {
        try m.initialize(0x1000, &.{ prefix, 0x0f, 0x3a, 0x0f, 0xc0, 0 });
        try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
    }
}

test "MMX SSE and SSSE3 integer extensions use physical registers, exact widths and staged faults" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .execute = true });
    try m.map(0x2000, 4096, .{ .read = true });
    try m.map(0x4000, 4096, .{ .write = true });
    const left: u64 = 0xfedcba98ffffffff;
    const right: u64 = 0x0123456780000001;
    const cases = [_]struct { map: u8 = 0, opcode: u8, initial: u64 = left, input: u64 = right, result: u64, alias: u64 }{
        .{ .opcode = 0xd4, .result = 0x0000000080000000, .alias = 0xfdb97531fffffffe },
        .{ .opcode = 0xfb, .result = 0xfdb975317ffffffe, .alias = 0 },
        .{ .opcode = 0xf4, .result = 0x800000007fffffff, .alias = 0xfffffffe00000001 },
        .{ .opcode = 0xe0, .result = 0x80808080c0808080, .alias = left },
        .{ .opcode = 0xe3, .result = 0x80008000c0008000, .alias = left },
        .{ .opcode = 0xf6, .result = 0x5d7, .alias = 0 },
        .{ .opcode = 0xe4, .result = 0x012132967fff0000, .alias = 0xfdb98801fffefffe },
        .{ .opcode = 0xda, .result = 0x0123456780000001, .alias = left },
        .{ .opcode = 0xde, .result = left, .alias = left },
        .{ .opcode = 0xea, .result = 0xfedcba988000ffff, .alias = left },
        .{ .opcode = 0xee, .result = 0x01234567ffff0001, .alias = left },
        .{ .map = 0x38, .opcode = 0x00, .input = 0x0f0e0d0c0b0a0908, .result = left, .alias = 0 },
        .{ .map = 0x38, .opcode = 0x00, .result = 0xffffbafe00ffffff, .alias = 0 },
        .{ .map = 0x38, .opcode = 0x08, .result = 0xfedcba98010000ff, .alias = 0x0224466801010101 },
        .{ .map = 0x38, .opcode = 0x09, .result = 0xfedcba980001ffff, .alias = 0x0124456800010001 },
        .{ .map = 0x38, .opcode = 0x0a, .result = 0xfedcba9800000001, .alias = 0x0123456800000001 },
        .{ .map = 0x38, .opcode = 0x1c, .result = 0x0123456780000001, .alias = 0x0224466801010101 },
        .{ .map = 0x38, .opcode = 0x1d, .result = 0x0123456780000001, .alias = 0x0124456800010001 },
        .{ .map = 0x38, .opcode = 0x1e, .result = 0x012345677fffffff, .alias = 0x0123456800000001 },
        .{ .map = 0x38, .opcode = 0x01, .result = 0x468a8001b974fffe, .alias = 0xb974fffeb974fffe },
        .{ .map = 0x38, .opcode = 0x02, .result = 0x81234568fedcba97, .alias = 0xfedcba97fedcba97 },
        .{ .map = 0x38, .opcode = 0x03, .result = 0x468a8001b974fffe, .alias = 0xb974fffeb974fffe },
        .{ .map = 0x38, .opcode = 0x03, .input = 0x7fff7fff80008000, .result = 0x7fff8000b974fffe, .alias = 0xb974fffeb974fffe },
        .{ .map = 0x38, .opcode = 0x05, .result = 0x44448001bbbc0000, .alias = 0xbbbc0000bbbc0000 },
        .{ .map = 0x38, .opcode = 0x06, .result = 0x7edcba9a01234567, .alias = 0x0123456701234567 },
        .{ .map = 0x38, .opcode = 0x07, .result = 0x44447fffbbbc0000, .alias = 0xbbbc0000bbbc0000 },
        .{ .map = 0x38, .opcode = 0x07, .input = 0x80007fff7fff8000, .result = 0x7fff8000bbbc0000, .alias = 0xbbbc0000bbbc0000 },
        .{ .map = 0x38, .opcode = 0x04, .result = 0x1f126f4a808000ff, .alias = 0xdf148f64fe02fe02 },
        .{ .map = 0x38, .opcode = 0x04, .input = 0x7f7f808080807f7f, .result = 0x7fff800080007fff, .alias = 0xdf148f64fe02fe02 },
        .{ .map = 0x38, .opcode = 0x0b, .result = 0xfffdda5e00010000, .alias = 0x000325a200000000 },
        .{ .map = 0x38, .opcode = 0x0b, .initial = 0x8000800080008000, .input = 0x8000800080008000, .result = 0x8000800080008000, .alias = 0x8000800080008000 },
        .{ .map = 0x38, .opcode = 0x0b, .initial = 0x0001000100010001, .input = 0x4000400040004000, .result = 0x0001000100010001, .alias = 0 },
        .{ .map = 0x38, .opcode = 0x0b, .initial = 0xffffffffffffffff, .input = 0x4000400040004000, .result = 0, .alias = 0 },
    };
    for (cases) |case| for ([_]u8{ 0x40, 0x4f }) |rex| for (0..8) |dst| for (0..9) |src| {
        const memory = src == 8;
        const modrm: u8 = @intCast((dst << 3) | (if (memory) 0 else 0xc0 | src));
        const code = [_]u8{ rex, 0x0f, if (case.map == 0) case.opcode else case.map, if (case.map == 0) modrm else case.opcode, modrm };
        const length: usize = if (case.map == 0) 4 else 5;
        try m.initialize(0x1000, code[0..length]);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(@as(u5, 8), i.vector_bytes);
        try std.testing.expectEqual(@as(u5, @intCast(16 + dst)), i.dst.vector);
        if (!memory) try std.testing.expectEqual(@as(u5, @intCast(16 + src)), i.src.vector);
        for (0..@as(usize, if (memory) 2 else 1)) |unaligned| {
            var s = State{ .architecture = .x86_64 };
            const base: u6 = if (rex & 1 != 0) 8 else 0;
            s.set(base, 0x2ff8 - unaligned);
            var bytes: [8]u8 = undefined;
            std.mem.writeInt(u64, &bytes, case.input, .little);
            try m.initialize(s.get(base), &bytes);
            s.vectors = @splat(@splat(0xa5));
            s.x86_fp.registers = @splat(@splat(0x6b));
            if (!memory and src != dst) std.mem.writeInt(u64, s.x86_fp.registers[src][0..8], case.input, .little);
            std.mem.writeInt(u64, s.x86_fp.registers[dst][0..8], case.initial, .little);
            s.x86_fp.status = 0x6d20;
            s.x86_fp.tag = 0x81;
            s.x86_fp.mxcsr = 0xffbf;
            s.flags = .{ .carry = true, .parity = true, .auxiliary = true, .zero = true, .sign = true, .overflow = true, .direction = true };
            const before = s;
            var expected = before;
            expected.pc = i.next;
            expected.instructions += 1;
            var value: [16]u8 = @splat(0);
            std.mem.writeInt(u64, value[0..8], if (!memory and src == dst) case.alias else case.result, .little);
            expected.setVector(@intCast(16 + dst), value);
            _ = try execute(&s, &m, i);
            try std.testing.expectEqualDeep(expected, s);
            if (memory) for ([_]struct { addr: u64, err: anyerror }{ .{ .addr = 0x2ffc, .err = error.UnmappedMemory }, .{ .addr = 0x4000, .err = error.PermissionDenied } }) |fault| {
                s = before;
                s.set(base, fault.addr);
                const saved = s;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            };
            s = before;
            s.x86_fp.control &= ~@as(u16, 1);
            s.x86_fp.status |= 1;
            s.set(base, 0x4000);
            const pending = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(pending, s);
        }
        var prefixed: [6]u8 = undefined;
        prefixed[0] = 0xf0;
        @memcpy(prefixed[1..][0..length], code[0..length]);
        try m.initialize(0x1000, prefixed[0 .. length + 1]);
        try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
        for ([_]u8{ 0xf2, 0xf3 }) |prefix| {
            prefixed[0] = prefix;
            try m.initialize(0x1000, prefixed[0 .. length + 1]);
            try std.testing.expectError(if (case.map == 0) error.UnsupportedRepeatPrefix else error.UnsupportedInstruction, decode(&m, 0x1000));
        }
    };
    // The other extended-map instructions require their mandatory 66 prefix.
    for ([_]u8{ 0x10, 0x14, 0x15, 0x17, 0x20, 0x25, 0x28, 0x29, 0x2a, 0x2b, 0x30, 0x35, 0x37, 0x38, 0x3f, 0x40, 0x41 }) |opcode| {
        try m.initialize(0x1000, &.{ 0x4f, 0x0f, 0x38, opcode, 0xc0 });
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
    }
    for ([_]u8{ 0x08, 0x0b, 0x0c, 0x0d, 0x0e, 0x14, 0x17, 0x20, 0x21, 0x22, 0x40, 0x41, 0x42 }) |opcode| {
        try m.initialize(0x1000, &.{ 0x4f, 0x0f, 0x3a, opcode, 0xc0, 0 });
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
    }
}

test "MMX floating conversions aggregate invalid and precision exceptions before committing" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    for ([_]bool{ false, true }) |wide| for ([_]u8{ 0x2c, 0x2d }) |opcode| {
        const code = [_]u8{ 0x66, 0x0f, opcode, 0xc0 };
        try m.initialize(0x1000, code[if (wide) @as(usize, 0) else 1..]);
        const i = try decode(&m, 0x1000);
        for ([_]u64{ 0, 1, 0x400123 }) |payload| for ([_]u32{ 0x1f80, 0x1f00, 0x0f80 }) |control| {
            var s = State{ .architecture = .x86_64 };
            if (wide) {
                std.mem.writeInt(u64, s.vectors[0][0..8], 0x7ff0000000000000 | payload, .little);
                std.mem.writeInt(u64, s.vectors[0][8..16], 0x3fe0000000000000, .little);
            } else {
                std.mem.writeInt(u32, s.vectors[0][0..4], 0x7f800000 | @as(u32, @intCast(payload)), .little);
                std.mem.writeInt(u32, s.vectors[0][4..8], 0x3f000000, .little);
            }
            s.x86_fp.registers = @splat(@splat(0x6b));
            s.x86_fp.status = 0x6d20;
            s.x86_fp.tag = 0x81;
            s.x86_fp.mxcsr = control;
            s.flags = .{ .auxiliary = true, .sign = true };
            var expected = s;
            expected.x86_fp.mxcsr |= if (control & 0x80 == 0) @as(u32, 1) else 33;
            if (control == 0x1f80) {
                expected.pc = i.next;
                expected.instructions += 1;
                var value: [16]u8 = @splat(0);
                std.mem.writeInt(u64, value[0..8], 0x80000000, .little);
                expected.setVector(16, value);
                _ = try execute(&s, &m, i);
            } else try std.testing.expectError(error.SimdFloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(expected, s);
        };
    };
}

test "Packed floating to MMX conversions round or truncate and stage destination writes" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.map(0x3000, 4096, .{ .write = true });
    const results = [_]u64{ 0xfffffffe00000002, 0xfffffffd00000001, 0xfffffffe00000002, 0xfffffffe00000001 };
    for ([_]bool{ false, true }) |wide| for ([_]u8{ 0x2c, 0x2d }) |opcode| for (0..8) |reg| for (0..17) |src| {
        const memory = src == 16;
        var code: [5]u8 = undefined;
        var n: usize = 0;
        if (wide) {
            code[n] = 0x66;
            n += 1;
        }
        code[n] = 0x4c | (if (src >= 8) @as(u8, 1) else 0);
        code[n + 1] = 0x0f;
        code[n + 2] = opcode;
        code[n + 3] = @intCast((reg << 3) | (if (memory) 7 else 0xc0 | (src & 7)));
        try m.initialize(0x1000, code[0 .. n + 4]);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(@as(u5, @intCast(16 + reg)), i.dst.vector);
        if (!memory) try std.testing.expectEqual(@as(u5, @intCast(src)), i.src.vector);
        var input: [16]u8 = @splat(0xa5);
        if (wide) {
            std.mem.writeInt(u64, input[0..8], 0x3ff8000000000000, .little);
            std.mem.writeInt(u64, input[8..16], 0xc004000000000000, .little);
        } else std.mem.writeInt(u64, input[0..8], 0xc02000003fc00000, .little);
        const size: usize = if (wide) 16 else 8;
        const addr: u64 = if (wide) 0x1ff0 else 0x1ff7;
        for (results, 0..) |result, mode| {
            var s = State{ .architecture = .x86_64 };
            s.set(15, addr);
            try m.write(addr, input[0..size]);
            if (!memory) s.vectors[src] = input;
            s.x86_fp.registers = @splat(@splat(0x6b));
            s.x86_fp.status = 0x6d20;
            s.x86_fp.tag = 0x81;
            s.x86_fp.mxcsr = 0x1f84 | (@as(u32, @intCast(mode)) << 13);
            s.flags = .{ .carry = true, .auxiliary = true };
            const before = s;
            _ = try execute(&s, &m, i);
            var expected = before;
            expected.pc = i.next;
            expected.instructions += 1;
            var value: [16]u8 = @splat(0);
            std.mem.writeInt(u64, value[0..8], if (opcode == 0x2c) results[3] else result, .little);
            expected.setVector(@intCast(16 + reg), value);
            expected.x86_fp.mxcsr |= 32;
            try std.testing.expectEqualDeep(expected, s);
            s = before;
            s.x86_fp.mxcsr &= ~@as(u32, 0x1000);
            var trapped = s;
            trapped.x86_fp.mxcsr |= 32;
            try std.testing.expectError(error.SimdFloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(trapped, s);
            s = before;
            s.x86_fp.control &= ~@as(u16, 1);
            s.x86_fp.status |= 1;
            s.set(15, 0x3001);
            const pending = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(pending, s);
            if (memory) for ([_]struct { addr: u64, err: anyerror }{
                .{ .addr = if (wide) 0x1ff8 else 0x1ffc, .err = if (wide) error.MisalignedMemory else error.UnmappedMemory },
                .{ .addr = 0x4000, .err = error.UnmappedMemory },
                .{ .addr = 0x3000, .err = error.PermissionDenied },
            }) |fault| {
                s = before;
                s.set(15, fault.addr);
                const saved = s;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            };
        }
    };
}

test "CVTPI2PD is exact and only its register source takes pending x87 exceptions" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.writeInt(0x1ff8, 64, 0x800000007fffffff);
    for (0..16) |reg| for (0..9) |src| {
        const memory = src == 8;
        const code = [_]u8{ 0x66, 0x49 | (if (reg >= 8) @as(u8, 4) else 0), 0x0f, 0x2a, @intCast(((reg & 7) << 3) | (if (memory) 7 else 0xc0 | src)) };
        try m.initialize(0x1000, &code);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(@as(u5, @intCast(reg)), i.dst.vector);
        if (!memory) try std.testing.expectEqual(@as(u5, @intCast(16 + src)), i.src.vector);
        for (0..4) |mode| {
            var s = State{ .architecture = .x86_64 };
            s.set(15, 0x1ff8);
            s.vectors[reg] = @splat(0xa5);
            if (!memory) std.mem.writeInt(u64, s.x86_fp.registers[src][0..8], 0x800000007fffffff, .little);
            s.x86_fp.status = 0x6d20;
            s.x86_fp.tag = 0x81;
            s.x86_fp.mxcsr = 63 | (@as(u32, @intCast(mode)) << 13);
            s.flags = .{ .carry = true, .auxiliary = true };
            const before = s;
            var expected = before;
            expected.pc = i.next;
            expected.instructions += 1;
            if (!memory) expected.x86_fp.enterMmx();
            std.mem.writeInt(u64, expected.vectors[reg][0..8], 0x41dfffffffc00000, .little);
            std.mem.writeInt(u64, expected.vectors[reg][8..16], 0xc1e0000000000000, .little);
            _ = try execute(&s, &m, i);
            try std.testing.expectEqualDeep(expected, s);
            s = before;
            s.x86_fp.control &= ~@as(u16, 1);
            s.x86_fp.status |= 1;
            const pending = s;
            if (memory) {
                expected.x86_fp = pending.x86_fp;
                _ = try execute(&s, &m, i);
                try std.testing.expectEqualDeep(expected, s);
                s = pending;
                s.set(15, 0x1ffc);
                const saved = s;
                try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            } else {
                try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
                try std.testing.expectEqualDeep(pending, s);
            }
        }
    };
}

test "CVTPI2PS preserves upper lanes and stages MMX transitions across rounding and faults" {
    const State = @import("state.zig").State;
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.map(0x3000, 4096, .{ .write = true });
    const input: u64 = 0xfeffffff01000001;
    const results = [_]u64{ 0xcb8000004b800000, 0xcb8000014b800000, 0xcb8000004b800001, 0xcb8000004b800000 };
    for (0..16) |reg| for (0..9) |src| {
        const memory = src == 8;
        const code = [_]u8{ 0x49 | (if (reg >= 8) @as(u8, 4) else 0), 0x0f, 0x2a, @intCast(((reg & 7) << 3) | (if (memory) 7 else 0xc0 | src)) };
        try m.initialize(0x1000, &code);
        const i = try decode(&m, 0x1000);
        try std.testing.expectEqual(@as(u5, @intCast(reg)), i.dst.vector);
        if (!memory) try std.testing.expectEqual(@as(u5, @intCast(16 + src)), i.src.vector);
        for (results, 0..) |result, mode| {
            var s = State{ .architecture = .x86_64 };
            s.set(15, 0x1ff7);
            try m.writeInt(0x1ff7, 64, input);
            s.vectors[reg] = @splat(0xa5);
            if (!memory) std.mem.writeInt(u64, s.x86_fp.registers[src][0..8], input, .little);
            s.x86_fp.status = 0x6d20;
            s.x86_fp.tag = 0x81;
            s.x86_fp.mxcsr = 0x1f84 | (@as(u32, @intCast(mode)) << 13);
            s.flags = .{ .auxiliary = true, .overflow = true };
            const before = s;
            _ = try execute(&s, &m, i);
            var expected = before;
            expected.pc = i.next;
            expected.instructions += 1;
            expected.x86_fp.enterMmx();
            expected.x86_fp.mxcsr |= 32;
            std.mem.writeInt(u64, expected.vectors[reg][0..8], result, .little);
            try std.testing.expectEqualDeep(expected, s);
            s = before;
            s.x86_fp.mxcsr &= ~@as(u32, 0x1000);
            var trapped = s;
            trapped.x86_fp.mxcsr |= 32;
            try std.testing.expectError(error.SimdFloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(trapped, s);
            s = before;
            s.x86_fp.control &= ~@as(u16, 1);
            s.x86_fp.status |= 1;
            s.set(15, 0x4000);
            const pending = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expectEqualDeep(pending, s);
            if (memory) for ([_]struct { addr: u64, err: anyerror }{ .{ .addr = 0x1ffc, .err = error.UnmappedMemory }, .{ .addr = 0x3000, .err = error.PermissionDenied } }) |fault| {
                s = before;
                s.set(15, fault.addr);
                const saved = s;
                try std.testing.expectError(fault.err, execute(&s, &m, i));
                try std.testing.expectEqualDeep(saved, s);
            };
        }
    };
}

test "MOVDQ2Q and MOVQ2DQ bridge extended XMM registers and physical MMX state" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    for ([_]u8{ 0xf2, 0xf3 }) |prefix| {
        for ([_]u8{ 0x45, 0x4d }) |rex| {
            try m.initialize(0x1000, &.{ prefix, rex, 0x0f, 0xd6, 0xff });
            const i = try decode(&m, 0x1000);
            const to_mmx = prefix == 0xf2;
            try std.testing.expectEqual(@as(u5, if (to_mmx) 23 else 15), i.dst.vector);
            try std.testing.expectEqual(@as(u5, if (to_mmx) 15 else 23), i.src.vector);
            var s = @import("state.zig").State{ .architecture = .x86_64 };
            s.vectors[15] = @splat(0xa5);
            s.x86_fp.registers = @splat(@splat(0x6b));
            s.x86_fp.tag = 0x81;
            s.x86_fp.status = 0x6d20;
            s.x86_fp.mxcsr = 0x7fbf;
            s.flags = .{ .carry = true, .auxiliary = true, .direction = true };
            const before = s;
            _ = try execute(&s, &m, i);
            var expected = before;
            expected.pc = i.next;
            expected.instructions += 1;
            expected.x86_fp.enterMmx();
            if (to_mmx) {
                @memcpy(expected.x86_fp.registers[7][0..8], before.vectors[15][0..8]);
                expected.x86_fp.registers[7][8] = 0xff;
                expected.x86_fp.registers[7][9] = 0xff;
            } else {
                expected.vectors[15] = @splat(0);
                @memcpy(expected.vectors[15][0..8], before.x86_fp.registers[7][0..8]);
            }
            try std.testing.expect(std.meta.eql(expected, s));
            s = before;
            s.x86_fp.control &= ~@as(u16, 1);
            s.x86_fp.status |= 1;
            const pending = s;
            try std.testing.expectError(error.FloatingPointException, execute(&s, &m, i));
            try std.testing.expect(std.meta.eql(pending, s));
        }
        try m.initialize(0x1000, &.{ prefix, 0x0f, 0xd6, 0x07 });
        try std.testing.expectError(error.UnsupportedInstruction, decode(&m, 0x1000));
        try m.initialize(0x1000, &.{ 0xf0, prefix, 0x0f, 0xd6, 0xc0 });
        try std.testing.expectError(error.InvalidLockPrefix, decode(&m, 0x1000));
        try m.initialize(0x1000, &.{ 0x66, prefix, 0x0f, 0xd6, 0xc0 });
        try std.testing.expectError(error.UnsupportedRepeatPrefix, decode(&m, 0x1000));
    }
}

test "MMX exact-width transfers alias x87 registers and EMMS clears tags and TOP" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.initialize(0x1000, &.{ 0x0f, 0x6f, 0x07, 0x0f, 0x7f, 0x07, 0x0f, 0x77, 0x0f, 0xef, 0xc0 });
    const raw: u64 = 0x8877665544332211;
    try m.writeInt(0x1ff8, 64, raw);
    var s = @import("state.zig").State{ .architecture = .x86_64 };
    s.set(7, 0x1ff8);
    s.x86_fp.status = 0x2800;
    s.flags.carry = true;
    s.vectors[0] = @splat(0x5a);
    const load = try decode(&m, 0x1000);
    try std.testing.expectEqual(@as(u5, 16), load.dst.vector);
    _ = try execute(&s, &m, load);
    try std.testing.expectEqual(raw, std.mem.readInt(u64, s.x86_fp.registers[0][0..8], .little));
    try std.testing.expectEqual(@as(u16, 0xffff), std.mem.readInt(u16, s.x86_fp.registers[0][8..10], .little));
    try std.testing.expectEqual(@as(u8, 0xff), s.x86_fp.tag);
    try std.testing.expectEqual(@as(u16, 0), s.x86_fp.status & 0x3800);
    const store = try decode(&m, load.next);
    _ = try execute(&s, &m, store);
    try std.testing.expectEqual(raw, try m.readInt(0x1ff8, 64, .read));
    const emms = try decode(&m, store.next);
    s.x86_fp.status = 0x6d01;
    const registers = s.x86_fp.registers;
    _ = try execute(&s, &m, emms);
    try std.testing.expectEqual(@as(u8, 0), s.x86_fp.tag);
    try std.testing.expectEqual(@as(u16, 0x4501), s.x86_fp.status);
    try std.testing.expect(std.meta.eql(registers, s.x86_fp.registers));
    try std.testing.expectEqual(raw, std.mem.readInt(u64, s.x86_fp.registers[0][0..8], .little));
    try std.testing.expectEqualSlices(u8, &@as([16]u8, @splat(0x5a)), &s.vectors[0]);
    try std.testing.expect(s.flags.carry);
    s.set(7, 0x1ffc);
    const original = s;
    try std.testing.expectError(error.UnmappedMemory, execute(&s, &m, load));
    try std.testing.expect(std.meta.eql(original, s));
    s.x86_fp.control &= ~@as(u16, 1);
    s.x86_fp.status |= 1;
    const pending = s;
    try std.testing.expectError(error.FloatingPointException, execute(&s, &m, try decode(&m, emms.next)));
    try std.testing.expect(std.meta.eql(pending, s));
    try std.testing.expectError(error.FloatingPointException, execute(&s, &m, emms));
    try std.testing.expect(std.meta.eql(pending, s));
    try m.initialize(0x1000, &.{ 0x0f, 0x73, 0xd8, 0x01 });
    try std.testing.expectError(error.InvalidInstruction, decode(&m, 0x1000));
}
test "JRCXZ and JECXZ branch on a zero count register without changing flags" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    // JRCXZ +0x10 at 0x1000; JECXZ (67 E3) +0x10 at 0x1002.
    try m.write(0x1000, &.{ 0xe3, 0x10, 0x67, 0xe3, 0x10 });
    var s = @import("state.zig").State{ .architecture = .x86_64, .pc = 0x1000 };
    s.flags.carry = true;
    const jrcxz = try decode(&m, 0x1000);
    const jecxz = try decode(&m, 0x1002);
    for ([_]struct { rcx: u64, jrcxz: u64, jecxz: u64 }{
        .{ .rcx = 0, .jrcxz = 0x1012, .jecxz = 0x1015 },
        .{ .rcx = 1, .jrcxz = 0x1002, .jecxz = 0x1005 },
        .{ .rcx = 0x100000000, .jrcxz = 0x1002, .jecxz = 0x1015 },
    }) |case| {
        s.set(1, case.rcx);
        s.pc = 0x1000;
        _ = try @import("../interpreter.zig").execute(&s, &m, jrcxz);
        try std.testing.expectEqual(case.jrcxz, s.pc);
        s.pc = 0x1002;
        _ = try @import("../interpreter.zig").execute(&s, &m, jecxz);
        try std.testing.expectEqual(case.jecxz, s.pc);
        try std.testing.expect(s.flags.carry);
    }
}
test "RCL and RCR rotate through carry with Linux width rules and CF/OF-only flag updates" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    const Interp = @import("../interpreter.zig");
    // Independent bit-loop oracle over a (width+1)-bit carry:value pair.
    const cases = [_]struct { bytes: []const u8, rcl: bool, width: u7, value: u64, count: u8, carry: bool }{
        .{ .bytes = &.{ 0x48, 0xd1, 0xdb }, .rcl = false, .width = 64, .value = 0x8000000000000001, .count = 1, .carry = false },
        .{ .bytes = &.{ 0x48, 0xd1, 0xd3 }, .rcl = true, .width = 64, .value = 0x8000000000000001, .count = 1, .carry = true },
        .{ .bytes = &.{ 0x48, 0xc1, 0xd3, 0x05 }, .rcl = true, .width = 64, .value = 0x0123456789abcdef, .count = 5, .carry = true },
        .{ .bytes = &.{ 0xc1, 0xdb, 0x1f }, .rcl = false, .width = 32, .value = 0xdeadbeef, .count = 31, .carry = false },
        .{ .bytes = &.{ 0x66, 0xc1, 0xd3, 0x14 }, .rcl = true, .width = 16, .value = 0x8421, .count = 20, .carry = true },
        .{ .bytes = &.{ 0xc0, 0xdb, 0x0d }, .rcl = false, .width = 8, .value = 0x5a, .count = 13, .carry = false },
    };
    for (cases) |case| {
        try m.write(0x1000, case.bytes);
        var s = @import("state.zig").State{ .architecture = .x86_64, .pc = 0x1000 };
        s.set(3, case.value);
        s.flags.carry = case.carry;
        s.flags.zero = true;
        const rcl = case.rcl;
        _ = try Interp.execute(&s, &m, try decode(&m, 0x1000));
        const mask = ir.mask(case.width);
        const reduced = if (case.width == 8) case.count % 9 else if (case.width == 16) case.count % 17 else case.count;
        var value = case.value & mask;
        var carry = case.carry;
        const high: u6 = @intCast(case.width - 1);
        for (0..reduced) |_| {
            if (rcl) {
                const out = (value >> high) & 1 != 0;
                value = ((value << 1) | @intFromBool(carry)) & mask;
                carry = out;
            } else {
                const out = value & 1 != 0;
                value = (value >> 1) | (@as(u64, @intFromBool(carry)) << high);
                carry = out;
            }
        }
        try std.testing.expectEqual(value, s.get(3) & mask);
        try std.testing.expectEqual(carry, s.flags.carry);
        try std.testing.expect(s.flags.zero); // Rotates leave ZF/SF/PF untouched.
    }
}

test "absolute 64-bit moves, LAHF, SAHF and carry instructions" {
    const execute = @import("../interpreter.zig").execute;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.map(0x123456789000, 4096, .{ .read = true, .write = true });
    try m.writeInt(0x123456789010, 64, 0x1122334455667788);
    var s = @import("state.zig").State{ .architecture = .x86_64, .pc = 0x1000 };
    for ([_]struct { bytes: []const u8, before: u64, after: u64, memory: u64 = 0x1122334455667788 }{
        .{ .bytes = &.{ 0x48, 0xa1, 0x10, 0x90, 0x78, 0x56, 0x34, 0x12, 0, 0 }, .before = 0, .after = 0x1122334455667788 },
        .{ .bytes = &.{ 0xa1, 0x10, 0x90, 0x78, 0x56, 0x34, 0x12, 0, 0 }, .before = std.math.maxInt(u64), .after = 0x55667788 },
        .{ .bytes = &.{ 0xa0, 0x10, 0x90, 0x78, 0x56, 0x34, 0x12, 0, 0 }, .before = 0xff00, .after = 0xff88 },
        .{ .bytes = &.{ 0x66, 0xa3, 0x10, 0x90, 0x78, 0x56, 0x34, 0x12, 0, 0 }, .before = 0xaaaabbbb, .after = 0xaaaabbbb, .memory = 0x112233445566bbbb },
        .{ .bytes = &.{ 0x9f, 0x90 }, .before = 0, .after = 0x9300 }, // Carry, auxiliary and sign, plus the fixed bit.
    }) |case| {
        try m.writeInt(0x123456789010, 64, 0x1122334455667788);
        try m.write(0x1000, case.bytes);
        s.flags = .{ .carry = true, .auxiliary = true, .sign = true, .overflow = true };
        s.set(0, case.before);
        s.pc = 0x1000;
        const i = try decode(&m, 0x1000);
        if (case.bytes[0] != 0x9f) try std.testing.expectEqual(0x1000 + case.bytes.len, i.next);
        _ = try execute(&s, &m, i);
        try std.testing.expectEqual(case.after, s.get(0));
        try std.testing.expectEqual(case.memory, try m.readInt(0x123456789010, 64, .read));
    }
    s.flags = .{ .overflow = true };
    s.set(0, 0xd500);
    for ([_]struct { byte: u8, carry: bool }{ .{ .byte = 0x9e, .carry = true }, .{ .byte = 0xf8, .carry = false }, .{ .byte = 0xf5, .carry = true }, .{ .byte = 0xf5, .carry = false }, .{ .byte = 0xf9, .carry = true } }) |case| {
        try m.write(0x1000, &.{case.byte});
        s.pc = 0x1000;
        _ = try execute(&s, &m, try decode(&m, 0x1000));
        try std.testing.expectEqual(case.carry, s.flags.carry);
        try std.testing.expect(s.flags.zero and s.flags.sign and s.flags.parity and s.flags.auxiliary and s.flags.overflow);
    }
}
