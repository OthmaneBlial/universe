//! ARM64-host code generator for x86-64, AArch64 and RISC-V guests.
//!
//! A basic block becomes one piece of host code. Sixteen guest registers live in host registers, guest flags use the
//! host's NZCV, memory goes through a small software TLB, and blocks jump straight to each other. An operation with no
//! native form calls the interpreter from inside the block, so the interpreter stays the one definition of its meaning.
const std = @import("std");
const builtin = @import("builtin");
const host = @import("host.zig");
const c = host.c;
const ir = @import("ir.zig");
const State = @import("cpu/state.zig").State;
const Memory = @import("memory.zig").Memory;
const Architecture = @import("loader/elf.zig").Architecture;

// Host register roles. x18 belongs to the platform; x8-x15 are scratch; the rest of the caller-visible set holds guest registers.
const tlb = 27;
const state_reg = 28;
const budget = 26;
const flags_reg = 25;
const xzr = 31;
const mapped_hosts = [16]u5{ 0, 1, 2, 19, 20, 21, 3, 4, 5, 6, 7, 16, 22, 23, 24, 17 };
fn mappedGuests(arch: Architecture) [16]u6 {
    return switch (arch) {
        .x86_64 => .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15 },
        .riscv64 => .{ 10, 11, 12, 1, 2, 8, 13, 14, 15, 16, 17, 5, 9, 18, 7, 6 },
        .arm64 => .{ 0, 1, 2, 19, 31, 29, 3, 4, 5, 8, 9, 10, 20, 21, 30, 22 },
    };
}
const tlb_entries = 1024;
const TlbEntry = extern struct { read_page: u64 = empty_page, read_addend: u64 = 0, write_page: u64 = empty_page, write_addend: u64 = 0 };
const empty_page = std.math.maxInt(u64);
const Reason = enum(u64) { chain, indirect, budget, interpret };
// x27 points at `entries`; the fields before it are reached with short negative offsets.
const Context = extern struct {
    jumps: [*]Jump,
    fill: *const fn (*Context, *const Miss) callconv(.c) u64,
    help: *const fn (*Context, *const Call) callconv(.c) u64,
    budget: u64 = 0,
    nzcv: u64 = 0,
    parity: u64 = 0,
    auxiliary: u64 = 0,
    miss_address: u64 = 0,
    miss_addend: u64 = 0,
    link: u64 = 0,
    reason: u64 = 0,
    state: *State = undefined,
    memory: *Memory = undefined,
    entries: [tlb_entries]TlbEntry = @splat(.{}),
    // Guest flags travel as host NZCV, with the x86 parity and auxiliary carry kept as the values they derive from.
    fn storeFlags(context: *Context) void {
        const f = context.state.flags;
        context.nzcv = @as(u64, @intFromBool(f.sign)) << 31 | @as(u64, @intFromBool(f.zero)) << 30 | @as(u64, @intFromBool(f.carry)) << 29 | @as(u64, @intFromBool(f.overflow)) << 28;
        context.parity = @intFromBool(!f.parity);
        context.auxiliary = @as(u64, @intFromBool(f.auxiliary)) << 4;
    }
    fn loadFlags(context: *const Context) void {
        const f = &context.state.flags;
        f.sign = context.nzcv >> 31 & 1 != 0;
        f.zero = context.nzcv >> 30 & 1 != 0;
        f.carry = context.nzcv >> 29 & 1 != 0;
        f.overflow = context.nzcv >> 28 & 1 != 0;
        f.parity = @popCount(@as(u8, @truncate(context.parity))) % 2 == 0;
        f.auxiliary = context.auxiliary >> 4 & 1 != 0;
    }
};
fn field(comptime name: []const u8) i32 {
    return @as(i32, @offsetOf(Context, name)) - @offsetOf(Context, "entries");
}
fn tlbIndex(address: u64) usize {
    return @intCast(((address ^ (address >> 11)) >> 12) & (tlb_entries - 1));
}
const Jump = extern struct { pc: u64 = empty_page, code: u64 = 0 };
const jump_entries = 4096;
fn jumpIndex(arch: Architecture, pc: u64) usize {
    return @intCast(((pc ^ (pc >> 11)) >> jumpShift(arch)) & (jump_entries - 1));
}
fn jumpShift(arch: Architecture) u6 {
    return switch (arch) {
        .x86_64 => 0,
        .riscv64 => 1,
        .arm64 => 2,
    };
}
// Literals that follow a call into the shared thunks.
const Miss = extern struct { pc: u64, credit: u32, size: u16, write: u16 };
const Call = extern struct { instruction: u64, credit: u64 };

const Flag = struct {
    const carry = 1;
    const zero = 2;
    const sign = 4;
    const overflow = 8;
    const parity = 16;
    const auxiliary = 32;
    const nzcv = 15;
    const all = 63;
};
fn conditionFlags(condition: ir.Condition) u8 {
    return switch (condition) {
        .always => 0,
        .eq, .ne => Flag.zero,
        .lt, .ge => Flag.sign | Flag.overflow,
        .le, .gt => Flag.zero | Flag.sign | Flag.overflow,
        .below, .above_equal => Flag.carry,
        .below_equal, .above => Flag.carry | Flag.zero,
        .overflow, .no_overflow => Flag.overflow,
        .sign, .no_sign => Flag.sign,
        .parity, .no_parity => Flag.parity,
    };
}
const Effect = struct { reads: u8 = 0, kills: u8 = 0, plain: bool = false };
// Flags an instruction reads and always overwrites. `plain` readers can use live host flags directly.
fn effect(i: *const ir.Instruction) Effect {
    const all: u8 = Flag.all;
    return switch (i.op) {
        .setcc, .cmov, .select => .{ .reads = conditionFlags(i.condition), .plain = true },
        .branch => if (i.lhs != null) .{} else .{ .reads = conditionFlags(i.condition), .plain = true },
        .add, .sub, .cmp, .neg => .{ .kills = if (i.set_flags) all else 0 },
        .adc, .sbb => .{ .reads = Flag.carry, .kills = if (i.set_flags) all else 0 },
        .and_, .or_, .xor, .test_ => .{ .kills = if (i.set_flags) all & ~@as(u8, Flag.auxiliary) else 0 },
        .inc, .dec => .{ .kills = all & ~@as(u8, Flag.carry) },
        .shl, .shr, .sar => .{ .kills = if (i.set_flags and shiftCount(i) != null and shiftCount(i).? != 0) Flag.carry | Flag.zero | Flag.sign | Flag.parity else 0 },
        .bit_test, .bit_set, .bit_reset, .bit_complement => .{ .kills = Flag.carry },
        .imul => .{ .kills = if (i.dst == .none) Flag.carry | Flag.overflow else if (i.set_flags) all & ~@as(u8, Flag.auxiliary) else 0 },
        .mul => .{ .kills = Flag.carry | Flag.overflow },
        .nop, .mov, .movzx, .movsx, .lea, .not_, .push, .pop, .call, .ret, .exchange, .sign_extend, .bitfield_unsigned, .bitfield_signed, .bitfield_insert, .load_pair, .store_pair, .madd, .msub, .set_compare, .mul_high_signed, .mul_high_unsigned, .divide_signed, .divide_unsigned, .remainder_signed, .remainder_unsigned, .byte_swap, .div, .idiv, .load_acquire, .store_release, .cpuid, .rdtsc, .riscv_fp => .{},
        .vector_float_compare_flags, .vector_test => .{ .kills = all },
        else => if (std.mem.startsWith(u8, @tagName(i.op), "vector_")) .{} else .{ .reads = all },
    };
}
fn shiftCount(i: *const ir.Instruction) ?u6 {
    return if (i.src == .imm) @intCast(i.src.imm & (if (i.width == 64) @as(u64, 63) else 31)) else null;
}
fn terminates(op: ir.Op) bool {
    return switch (op) {
        .branch, .call, .ret, .syscall => true,
        else => false,
    };
}

const Emitter = struct {
    words: [8192]u32 = undefined,
    len: usize = 0,
    arch: Architecture,
    instructions: []const ir.Instruction,
    // Flags still needed after each instruction.
    live: [max_block + 1]u8 = undefined,
    at: usize = 0,
    temporary: u5 = 8,
    native: enum { none, direct, inverted, logic } = .none,
    stubs: [max_stubs]Stub = undefined,
    stub_count: usize = 0,
    // A flag result left only in the host flags; when something later cannot use them, the block is emitted again.
    unpublished: bool = false,
    fuse: bool = true,
    helpers: std.mem.Allocator,
    const max_stubs = 4 * max_block + 8;
    const Stub = struct { site: usize, resumed: usize = 0, kind: union(enum) { miss: struct { address: u5, addend: u5, size: u16, write: bool }, exit: struct { pc: u64, credit: u32, reason: Reason }, indirect: u5 }, instruction: usize };
    const Error = error{ JitBlockTooLarge, NoNativeForm, FlagsLost, OutOfMemory };

    fn emit(e: *Emitter, word: u32) Error!void {
        if (e.len == e.words.len) return error.JitBlockTooLarge;
        e.words[e.len] = word;
        e.len += 1;
    }
    fn temp(e: *Emitter) Error!u5 {
        if (e.temporary > 16) return error.NoNativeForm;
        defer e.temporary += 1;
        return if (e.temporary == 16) 29 else e.temporary; // The frame pointer is saved on entry.
    }
    fn wide(width: u7) u32 {
        return if (width == 64) 0x80000000 else 0;
    }
    // op rd, rn, rm
    fn three(e: *Emitter, op: u32, width: u7, rd: u5, rn: u5, rm: u5) Error!void {
        try e.emit(op | wide(width) | @as(u32, rm) << 16 | @as(u32, rn) << 5 | rd);
    }
    fn shiftedAdd(e: *Emitter, op: u32, width: u7, rd: u5, rn: u5, rm: u5, amount: u6) Error!void {
        try e.three(op | @as(u32, amount) << 10, width, rd, rn, rm);
    }
    fn move(e: *Emitter, width: u7, rd: u5, rm: u5) Error!void {
        if (rd == rm and width == 64) return;
        try e.three(0x2a000000, width, rd, xzr, rm);
    }
    fn immediate(e: *Emitter, reg: u5, value: u64) Error!void {
        var inverted: u32 = 0;
        for (0..4) |n| inverted += @intFromBool((value >> @as(u6, @intCast(n * 16))) & 0xffff == 0xffff);
        var zeros: u32 = 0;
        for (0..4) |n| zeros += @intFromBool((value >> @as(u6, @intCast(n * 16))) & 0xffff == 0);
        const flip = inverted > zeros;
        const skip: u32 = if (flip) 0xffff else 0;
        var first = true;
        for (0..4) |n| {
            const part: u32 = @intCast((value >> @as(u6, @intCast(n * 16))) & 0xffff);
            if (part == skip) continue;
            const op: u32 = if (!first) 0xf2800000 else if (flip) 0x92800000 else 0xd2800000;
            try e.emit(op | @as(u32, @intCast(n)) << 21 | (if (first and flip) ~part & 0xffff else part) << 5 | reg);
            first = false;
        }
        if (first) try e.emit((if (flip) @as(u32, 0x92800000) else 0xd2800000) | reg);
    }
    fn bitfield(e: *Emitter, op: enum(u32) { unsigned = 0x53000000, signed = 0x13000000, insert = 0x33000000 }, width: u7, rd: u5, rn: u5, rotate: u32, last: u32) Error!void {
        try e.emit(@intFromEnum(op) | (if (width == 64) @as(u32, 0x80400000) else 0) | rotate << 16 | last << 10 | @as(u32, rn) << 5 | rd);
    }
    fn shiftLeft(e: *Emitter, width: u7, rd: u5, rn: u5, amount: u32) Error!void {
        try e.bitfield(.unsigned, width, rd, rn, (width - amount) % width, width - 1 - amount);
    }
    fn shiftRight(e: *Emitter, width: u7, rd: u5, rn: u5, amount: u32) Error!void {
        try e.bitfield(.unsigned, width, rd, rn, amount, width - 1);
    }
    fn insert(e: *Emitter, width: u7, rd: u5, rn: u5, low: u32, count: u32) Error!void {
        try e.bitfield(.insert, width, rd, rn, (width - low) % width, count - 1);
    }
    fn contextLoad(e: *Emitter, reg: u5, offset: i32) Error!void {
        try e.emit(0xf8400000 | @as(u32, @as(u9, @bitCast(@as(i9, @intCast(offset))))) << 12 | @as(u32, tlb) << 5 | reg);
    }
    fn contextStore(e: *Emitter, reg: u5, offset: i32) Error!void {
        try e.emit(0xf8000000 | @as(u32, @as(u9, @bitCast(@as(i9, @intCast(offset))))) << 12 | @as(u32, tlb) << 5 | reg);
    }
    fn stateOffset(comptime name: []const u8, index: usize) u32 {
        const offset = @offsetOf(State, name) + index * 8;
        comptime std.debug.assert(@offsetOf(State, name) % 8 == 0 and @offsetOf(State, name) < 32000);
        return @intCast(offset / 8);
    }
    fn stateLoad(e: *Emitter, reg: u5, scaled: u32) Error!void {
        try e.emit(0xf9400000 | scaled << 10 | @as(u32, state_reg) << 5 | reg);
    }
    fn stateStore(e: *Emitter, reg: u5, scaled: u32) Error!void {
        try e.emit(0xf9000000 | scaled << 10 | @as(u32, state_reg) << 5 | reg);
    }

    fn isZero(e: *const Emitter, index: u6) bool {
        return (e.arch == .riscv64 and index == 0) or (e.arch == .arm64 and index == 32);
    }
    fn hostOf(e: *const Emitter, index: u6) ?u5 {
        for (mappedGuests(e.arch), mapped_hosts) |guest, reg| if (guest == index) return reg;
        return null;
    }
    // Host register holding the whole guest register. xzr stands for a hard-wired zero.
    fn get(e: *Emitter, index: u6) Error!u5 {
        if (e.isZero(index)) return xzr;
        if (e.hostOf(index)) |reg| return reg;
        const reg = try e.temp();
        try e.stateLoad(reg, stateOffset("registers", index));
        return reg;
    }
    fn set(e: *Emitter, index: u6, width: u7, value: u5) Error!void {
        if (e.isZero(index)) return;
        if (e.hostOf(index)) |reg| return e.move(width, reg, value);
        if (width == 64) return e.stateStore(value, stateOffset("registers", index));
        const reg = try e.temp();
        try e.move(width, reg, value);
        try e.stateStore(reg, stateOffset("registers", index));
    }
    fn locate(e: *Emitter, a: ir.Address) Error!u5 {
        const next = e.instructions[e.at].next;
        const result = try e.temp();
        const saved = e.temporary;
        if (a.relative and a.index == null) {
            try e.immediate(result, (next +% @as(u64, @bitCast(a.displacement))) & ir.mask(a.width));
        } else {
            var current: u5 = xzr;
            if (a.relative) {
                try e.immediate(result, next);
                current = result;
            } else if (a.base) |b| current = try e.get(b);
            if (a.index) |index| {
                var reg = try e.get(index);
                if (a.index_width != 64) {
                    const t = if (reg >= 8 and reg <= 15) reg else try e.temp();
                    try e.bitfield(if (a.index_signed) .signed else .unsigned, 64, t, reg, 0, a.index_width - 1);
                    reg = t;
                }
                try e.shiftedAdd(0x0b000000, 64, result, current, reg, a.scale);
                current = result;
            }
            const d = a.displacement;
            if (d != 0 and current != xzr and d > -4096 and d < 4096) {
                try e.emit((if (d < 0) @as(u32, 0xd1000000) else 0x91000000) | @as(u32, @intCast(@abs(d))) << 10 | @as(u32, current) << 5 | result);
                current = result;
            } else if (d != 0) {
                const t = try e.temp();
                try e.immediate(t, @bitCast(d));
                try e.three(0x0b000000, 64, result, current, t);
                current = result;
            }
            if (a.width == 32) try e.move(32, result, current) else if (a.width != 64) return error.NoNativeForm else try e.move(64, result, current);
        }
        if (a.segment != .none) {
            const t = try e.temp();
            try e.stateLoad(t, if (a.segment == .fs) stateOffset("fs_base", 0) else stateOffset("gs_base", 0));
            try e.three(0x0b000000, 64, result, result, t);
        }
        e.temporary = saved;
        return result;
    }
    // Leaves the host addend for `where` in a scratch register, or leaves the block when the access is not plain memory.
    fn translate(e: *Emitter, where: u5, size: u16, write: bool) Error!u5 {
        const addend = try e.temp();
        const entry = try e.temp();
        const page = try e.temp();
        // The index mixes higher address bits, so stack, heap and library pages with equal low bits do not evict each other.
        try e.shiftedAdd(0x4a400000, 64, entry, where, where, 11);
        try e.bitfield(.unsigned, 64, entry, entry, 12, 21); // UBFX entry, entry, #12, #10
        try e.shiftedAdd(0x0b000000, 64, entry, tlb, entry, 5);
        try e.emit((if (write) @as(u32, 0xa9410000) else 0xa9400000) | @as(u32, addend) << 10 | @as(u32, entry) << 5 | page);
        if (size > 1) {
            // Compare the page of the last byte, so an access that crosses a page misses.
            try e.emit(0x91000000 | (@as(u32, size) - 1) << 10 | @as(u32, where) << 5 | entry);
            try e.shiftedAdd(0x4a400000, 64, page, page, entry, 12);
        } else try e.shiftedAdd(0x4a400000, 64, page, page, where, 12);
        try e.stub(.{ .site = e.len, .instruction = e.at, .kind = .{ .miss = .{ .address = where, .addend = addend, .size = size, .write = write } } });
        try e.emit(@as(u32, 0xb5000000) | page); // CBNZ page, miss
        e.stubs[e.stub_count - 1].resumed = e.len;
        e.temporary = entry;
        return addend;
    }
    fn stub(e: *Emitter, value: Stub) Error!void {
        if (e.stub_count == max_stubs) return error.JitBlockTooLarge;
        e.stubs[e.stub_count] = value;
        e.stub_count += 1;
    }
    fn sizeBits(width: u7) u32 {
        return @as(u32, @ctz(width) - 3) << 30;
    }
    fn hostLoad(e: *Emitter, width: u7, value: u5, where: u5, addend: u5) Error!void {
        try e.emit(0x38606800 | sizeBits(width) | @as(u32, addend) << 16 | @as(u32, where) << 5 | value);
    }
    fn hostStore(e: *Emitter, width: u7, value: u5, where: u5, addend: u5) Error!void {
        try e.emit(0x38206800 | sizeBits(width) | @as(u32, addend) << 16 | @as(u32, where) << 5 | value);
    }
    fn load(e: *Emitter, where: u5, width: u7) Error!u5 {
        const addend = try e.translate(where, width / 8, false);
        try e.hostLoad(width, addend, where, addend);
        return addend;
    }
    fn store(e: *Emitter, where: u5, width: u7, value: u5) Error!void {
        const saved = e.temporary;
        const addend = try e.translate(where, width / 8, true);
        try e.hostStore(width, value, where, addend);
        e.temporary = saved;
    }
    // Bits above `width` are unspecified for a register operand and zero otherwise; `clean` gives a zero-extended value.
    fn operand(e: *Emitter, o: ir.Operand, width: u7) Error!u5 {
        switch (o) {
            .none => return xzr,
            .imm => |v| {
                if (v & ir.mask(width) == 0) return xzr;
                const reg = try e.temp();
                try e.immediate(reg, v & ir.mask(width));
                return reg;
            },
            .reg => |r| {
                const reg = try e.get(r.index);
                if (!r.high) return reg;
                const t = try e.temp();
                try e.bitfield(.unsigned, 32, t, reg, 8, 15);
                return t;
            },
            .address => |a| return e.locate(a),
            .mem => |a| return e.load(try e.locate(a), width),
            .shifted => |r| {
                const reg = try e.temp();
                const source = try e.get(r.index);
                if (r.kind == .ror) {
                    if (r.width != 32 and r.width != 64 or r.extend_signed) return error.NoNativeForm;
                    try e.emit(0x13800000 | (if (r.width == 64) @as(u32, 0x80400000) else 0) | @as(u32, source) << 16 | @as(u32, r.amount) << 10 | @as(u32, source) << 5 | reg);
                } else {
                    // The interpreter masks to `r.width` first and then shifts in 64 bits.
                    try e.bitfield(if (r.extend_signed or r.kind == .asr) .signed else .unsigned, 64, reg, source, 0, r.width - 1);
                    if (r.amount != 0) switch (r.kind) {
                        .lsl => try e.shiftLeft(64, reg, reg, r.amount),
                        .lsr => try e.shiftRight(64, reg, reg, r.amount),
                        .asr => try e.bitfield(.signed, 64, reg, reg, r.amount, 63),
                        .ror => unreachable,
                    };
                    if (r.extend_signed and r.kind == .asr) return error.NoNativeForm;
                }
                if (r.invert) try e.three(0x2a200000, 64, reg, xzr, reg);
                if (r.mask != std.math.maxInt(u64)) {
                    const t = try e.temp();
                    try e.immediate(t, r.mask);
                    try e.three(0x0a000000, 64, reg, reg, t);
                }
                return reg;
            },
            .vector => return error.NoNativeForm,
        }
    }
    fn clean(e: *Emitter, o: ir.Operand, width: u7) Error!u5 {
        const reg = try e.operand(o, width);
        if (width == 64 or o == .mem or o == .imm or o == .none or o == .reg and (o.reg.high or e.isZero(o.reg.index))) return reg;
        const t = try e.temp();
        try e.bitfield(.unsigned, 64, t, reg, 0, width - 1);
        return t;
    }
    fn signedValue(e: *Emitter, o: ir.Operand, width: u7) Error!u5 {
        const reg = try e.operand(o, width);
        if (width == 64) return reg;
        const t = try e.temp();
        try e.bitfield(.signed, 64, t, reg, 0, width - 1);
        return t;
    }
    fn assign(e: *Emitter, o: ir.Operand, width: u7, result: u5) Error!void {
        const r = switch (o) {
            .reg => |r| r,
            .mem => |a| return e.store(try e.locate(a), width, result),
            else => return error.NoNativeForm,
        };
        if (width >= 32 and !r.high) return e.set(r.index, width, result);
        if (e.isZero(r.index)) return;
        const reg = try e.get(r.index);
        try e.insert(64, reg, result, if (r.high) 8 else 0, width);
        if (e.hostOf(r.index) == null) try e.stateStore(reg, stateOffset("registers", r.index));
    }
    // A register the result can be computed into: the destination itself when nothing can fail afterwards.
    fn output(e: *Emitter, i: *const ir.Instruction) Error!u5 {
        if (i.dst == .reg and !i.dst.reg.high and i.width >= 32 and !e.isZero(i.dst.reg.index)) if (e.hostOf(i.dst.reg.index)) |reg| return reg;
        return e.temp();
    }

    // Host condition for live flags, or null when they need the canonical copy first.
    fn code(e: *const Emitter, condition: ir.Condition, form: @TypeOf(e.native)) ?u4 {
        const inverted = e.arch == .arm64 or form == .inverted;
        return switch (condition) {
            .eq => 0,
            .ne => 1,
            .lt => 11,
            .ge => 10,
            .le => 13,
            .gt => 12,
            .overflow => 6,
            .no_overflow => 7,
            .sign => 4,
            .no_sign => 5,
            .below => if (inverted) 3 else 2,
            .above_equal => if (inverted) 2 else 3,
            .below_equal => if (inverted) 9 else if (form == .logic) 0 else null,
            .above => if (inverted) 8 else if (form == .logic) 1 else null,
            .always, .parity, .no_parity => null,
        };
    }
    fn holds(e: *Emitter, condition: ir.Condition) Error!u4 {
        if (condition == .always) return error.NoNativeForm;
        if (condition == .parity or condition == .no_parity) {
            if (e.unpublished) return error.FlagsLost;
            const t = try e.temp();
            try e.contextLoad(t, field("parity"));
            for ([_]u6{ 4, 2, 1 }) |amount| try e.shiftedAdd(0x4a400000, 32, t, t, t, amount);
            try e.emit(0x7200001f | @as(u32, t) << 5); // TST t, #1
            e.native = .none;
            return if (condition == .parity) 0 else 1;
        }
        if (e.native != .none) if (e.code(condition, e.native)) |known| return known;
        if (e.unpublished) return error.FlagsLost;
        if (e.code(condition, .direct)) |known| {
            try e.emit(0xd51b4200 | @as(u32, flags_reg)); // MSR NZCV
            e.native = .direct;
            return known;
        }
        const t = try e.temp();
        try e.emit(0xd2630000 | @as(u32, flags_reg) << 5 | t); // EOR #carry
        try e.emit(0xd51b4200 | @as(u32, t));
        e.native = .inverted;
        return e.code(condition, .inverted).?;
    }
    // True when every later use of these flags can read the host's, so no copy has to be kept.
    fn fused(e: *const Emitter, form: @TypeOf(e.native)) bool {
        var needed = e.live[e.at];
        for (e.instructions[e.at + 1 ..]) |*i| {
            const next = effect(i);
            if (next.reads & needed != 0 and (!next.plain or e.code(i.condition, form) == null)) return false;
            needed &= ~next.kills;
            if (needed == 0) return true;
            if (next.kills != 0 or !next.plain and !e.keepsFlags(i)) return false;
        }
        return needed & e.live[e.instructions.len - 1] == 0;
    }
    // Operations whose native form never touches the host flags. Anything else may end up in the interpreter.
    fn keepsFlags(e: *const Emitter, i: *const ir.Instruction) bool {
        _ = e;
        return switch (i.op) {
            .nop, .lea => true,
            .mov, .movzx, .movsx, .push, .pop, .not_, .sign_extend => i.src != .vector and i.dst != .vector,
            .add, .sub, .and_, .or_, .xor => !i.set_flags and i.width >= 32,
            .call, .ret => true,
            .load_pair, .store_pair => true,
            else => false,
        };
    }
    // Publishes the flags of the host operation just emitted. `keep` lists canonical bits to carry over.
    fn publish(e: *Emitter, form: @TypeOf(e.native), result: u5, a: u5, b: u5, keep: u8) Error!void {
        e.native = form;
        const live = e.live[e.at];
        if (e.arch == .x86_64) {
            if (live & Flag.parity != 0) try e.contextStore(result, field("parity"));
            if (live & Flag.auxiliary != 0 and form != .logic) {
                const t = try e.temp();
                try e.three(0x4a000000, 64, t, a, b);
                try e.three(0x4a000000, 64, t, t, result);
                try e.contextStore(t, field("auxiliary"));
            }
        }
        e.unpublished = false;
        if (live & Flag.nzcv == 0) return;
        if (e.fuse and live & keep & Flag.nzcv == 0 and e.fused(form)) {
            e.unpublished = true;
            return;
        }
        const kept = live & keep & Flag.nzcv;
        const target: u5 = if (kept != 0) try e.temp() else flags_reg;
        try e.emit(0xd53b4200 | @as(u32, target)); // MRS NZCV
        if (form == .inverted and e.arch == .x86_64) try e.emit(0xd2630000 | @as(u32, target) << 5 | target);
        if (kept != 0) {
            for ([_]struct { flag: u8, bit: u5 }{ .{ .flag = Flag.carry, .bit = 29 }, .{ .flag = Flag.overflow, .bit = 28 } }) |entry| if (kept & entry.flag != 0) {
                const t = try e.temp();
                try e.shiftRight(64, t, flags_reg, entry.bit);
                try e.insert(64, target, t, entry.bit, 1);
            };
            try e.move(64, flags_reg, target);
            // The host's carry is this operation's, not the guest's.
            e.native = .none;
        }
    }

    fn arithmetic(e: *Emitter, i: *const ir.Instruction) Error!void {
        const w = i.width;
        const live = e.live[e.at];
        const facts = effect(i);
        const flags = live & facts.kills != 0;
        const step = i.op == .inc or i.op == .dec;
        const subtract = i.op == .sub or i.op == .cmp or i.op == .dec or i.op == .neg or i.op == .sbb;
        const logical = i.op == .and_ or i.op == .or_ or i.op == .xor or i.op == .test_;
        const carries = i.op == .adc or i.op == .sbb;
        if (carries and w < 32) return error.NoNativeForm;
        const target: ?u5 = if (i.dst == .mem) try e.locate(i.dst.mem) else null;
        const left_operand = i.lhs orelse i.dst;
        var a = if (i.op == .neg) xzr else if (left_operand == .mem and target != null and i.lhs == null) try e.load(target.?, w) else try e.operand(left_operand, w);
        const constant: ?u64 = if (step) 1 else if (i.src == .imm and i.op != .neg) i.src.imm & ir.mask(w) else null;
        const short = constant != null and constant.? < 4096 and !logical and !carries and w >= 32 and a != xzr;
        var b: u5 = xzr;
        if (i.op == .neg) b = if (target) |t| try e.load(t, w) else try e.operand(i.dst, w) else if (!short) b = if (constant) |v| try e.operand(ir.imm(v), w) else try e.operand(i.src, w);
        const discard = i.op == .cmp or i.op == .test_;
        // Auxiliary carry needs both inputs after the result exists.
        const wants_aux = flags and e.arch == .x86_64 and !logical and live & Flag.auxiliary != 0;
        const wants_result = !discard or live & Flag.parity != 0 and e.arch == .x86_64 or wants_aux;
        if (short and wants_aux) {
            b = try e.temp();
            try e.immediate(b, constant.?);
        }
        if (carries) {
            if (subtract and e.arch == .x86_64) {
                const t = try e.temp();
                try e.emit(0xd2630000 | @as(u32, flags_reg) << 5 | t);
                try e.emit(0xd51b4200 | @as(u32, t));
            } else try e.emit(0xd51b4200 | @as(u32, flags_reg));
            e.native = .none;
        }
        if (w < 32 and flags) {
            // Narrow operands move to the top of a 32-bit register, where the host computes the right flags.
            const spare: u32 = 32 - @as(u32, w);
            const high = try e.temp();
            const other = try e.temp();
            const low = if (wants_result) try e.temp() else xzr;
            try e.shiftLeft(32, high, a, spare);
            try e.shiftLeft(32, other, b, spare);
            if (logical) {
                try e.three(switch (i.op) {
                    .or_ => 0x2a000000,
                    .xor => 0x4a000000,
                    else => 0x0a000000,
                }, 32, high, high, other);
            }
            const op: u32 = if (logical) 0x6a000000 else if (subtract) 0x6b000000 else 0x2b000000;
            const result = if (logical or !wants_result) xzr else low;
            // Only a store can still leave the block, and it keeps the host flags.
            try e.three(op, 32, result, high, if (logical) high else other);
            if (wants_result) try e.shiftRight(32, low, if (logical) high else low, spare);
            if (!discard) {
                if (target) |t| try e.store(t, w, low) else try e.assign(i.dst, w, low);
            }
            if (wants_aux and target == null and !discard) {
                // The destination was one of the inputs; the shifted copies still hold them.
                try e.shiftRight(32, high, high, spare);
                try e.shiftRight(32, other, other, spare);
                a = high;
                b = other;
            }
            return e.publish(if (logical) .logic else if (subtract) .inverted else .direct, low, a, b, Flag.all & ~facts.kills);
        }
        const destination = if (discard) xzr else if (target != null or wants_aux) try e.temp() else try e.output(i);
        const result = if (discard and wants_result) try e.temp() else destination;
        const width: u7 = if (w == 64) 64 else 32;
        if (short) {
            const op: u32 = if (subtract) (if (flags) @as(u32, 0x71000000) else 0x51000000) else if (flags) @as(u32, 0x31000000) else 0x11000000;
            // With flags, register 31 discards the result; without flags it would name the stack pointer.
            if (result == xzr and !flags) return;
            try e.emit(op | wide(width) | @as(u32, @intCast(constant.?)) << 10 | @as(u32, a) << 5 | result);
        } else {
            const op: u32 = switch (i.op) {
                .and_, .test_ => if (flags) 0x6a000000 else 0x0a000000,
                .or_ => 0x2a000000,
                .xor => 0x4a000000,
                .adc => if (flags) 0x3a000000 else 0x1a000000,
                .sbb => if (flags) 0x7a000000 else 0x5a000000,
                else => if (subtract) (if (flags) 0x6b000000 else 0x4b000000) else if (flags) 0x2b000000 else 0x0b000000,
            };
            try e.three(op, width, result, a, b);
            if (flags and (i.op == .or_ or i.op == .xor)) try e.three(0x6a000000, width, xzr, result, result);
        }
        if (!discard) {
            if (target) |t| try e.store(t, w, result) else if (i.sign_result and w == 32) {
                const t = try e.temp();
                try e.bitfield(.signed, 64, t, result, 0, 31);
                try e.set(i.dst.reg.index, 64, t);
            } else if (wants_aux and i.dst == .reg and w >= 32) {
                // Written below, once the inputs are no longer needed.
            } else if (i.dst != .reg or i.dst.reg.high or w < 32 or e.hostOf(i.dst.reg.index) != result) try e.assign(i.dst, w, result);
        }
        if (flags) try e.publish(if (logical) .logic else if (subtract) .inverted else .direct, result, a, b, Flag.all & ~facts.kills);
        if (wants_aux and !discard and target == null) try e.assign(i.dst, w, result);
    }
    fn shift(e: *Emitter, i: *const ir.Instruction) Error!void {
        const w = i.width;
        const live = e.live[e.at];
        const count = shiftCount(i);
        const flags = i.set_flags and live & (Flag.all & ~@as(u8, Flag.auxiliary)) != 0;
        if (count == null and (flags or w < 32)) return error.NoNativeForm;
        if (count != null and count.? >= w) return error.NoNativeForm;
        if (count != null and count.? == 0 and (i.dst != .reg or w < 32 or i.lhs != null)) return error.NoNativeForm;
        const target: ?u5 = if (i.dst == .mem) try e.locate(i.dst.mem) else null;
        const left = i.lhs orelse i.dst;
        const width: u7 = if (w == 64) 64 else 32;
        var a = if (target != null and i.lhs == null) try e.load(target.?, w) else try e.operand(left, w);
        if (w < 32 and i.op != .shl) {
            const t = try e.temp();
            try e.bitfield(if (i.op == .sar) .signed else .unsigned, 32, t, a, 0, w - 1);
            a = t;
        }
        const result = try e.temp();
        if (count) |amount| {
            switch (i.op) {
                .shl => try e.shiftLeft(width, result, a, amount),
                .shr => try e.shiftRight(width, result, a, amount),
                else => try e.bitfield(.signed, width, result, a, amount, width - 1),
            }
        } else {
            const b = try e.operand(i.src, w);
            try e.three(switch (i.op) {
                .shl => 0x1ac02000,
                .shr => 0x1ac02400,
                else => 0x1ac02800,
            }, width, result, a, b);
        }
        if (target) |t| try e.store(t, w, result);
        if (flags and count.? != 0) {
            const amount = count.?;
            var shown = result;
            const spare = try e.temp();
            if (w < 32) {
                try e.shiftLeft(32, spare, result, 32 - @as(u32, w));
                shown = spare;
            }
            try e.three(0x6a000000, width, xzr, shown, shown);
            if (live & Flag.parity != 0) try e.contextStore(result, field("parity"));
            e.native = .logic;
            // Sign and zero match a logical result, so a following JE or JS can use the host flags.
            e.unpublished = e.fuse and live & (Flag.carry | Flag.overflow) == 0 and e.fused(.logic);
            if (!e.unpublished) {
                e.native = .none;
                const packed_flags = try e.temp();
                try e.emit(0xd53b4200 | @as(u32, packed_flags));
                if (live & Flag.carry != 0) {
                    try e.shiftRight(64, spare, a, if (i.op == .shl) @as(u32, w) - amount else @as(u32, amount) - 1);
                    try e.insert(64, packed_flags, spare, 29, 1);
                }
                if (live & Flag.overflow != 0) {
                    if (amount != 1) try e.shiftRight(64, spare, flags_reg, 28) else switch (i.op) {
                        .shl => {
                            // Carry out XOR new sign: the two top bits of the source.
                            try e.shiftedAdd(0x4a400000, 64, spare, a, a, 1);
                            try e.shiftRight(64, spare, spare, @as(u32, w) - 2);
                        },
                        .shr => try e.shiftRight(64, spare, a, @as(u32, w) - 1),
                        else => try e.move(64, spare, xzr),
                    }
                    try e.insert(64, packed_flags, spare, 28, 1);
                }
                try e.move(64, flags_reg, packed_flags);
            }
        }
        if (target != null) return;
        if (i.sign_result and w == 32) {
            try e.bitfield(.signed, 64, result, result, 0, 31);
            try e.set(i.dst.reg.index, 64, result);
        } else try e.assign(i.dst, w, result);
    }
    fn bitTest(e: *Emitter, i: *const ir.Instruction) Error!void {
        const w = i.width;
        if (w < 32 or i.dst == .mem and i.src != .imm) return error.NoNativeForm;
        const target: ?u5 = if (i.dst == .mem) try e.locate(i.dst.mem) else null;
        const source = if (target) |t| try e.load(t, w) else try e.operand(i.dst, w);
        const bit = try e.temp();
        const index: u5 = if (i.src == .imm) xzr else try e.operand(i.src, w);
        const position: u32 = if (i.src == .imm) @intCast(i.src.imm & (w - 1)) else 0;
        const taken = try e.temp();
        if (i.src == .imm) try e.shiftRight(w, taken, source, position) else try e.three(0x1ac02400, w, taken, source, index);
        if (i.op != .bit_test) {
            const one = try e.temp();
            try e.immediate(one, 1);
            if (i.src == .imm) try e.shiftLeft(w, bit, one, position) else try e.three(0x1ac02000, w, bit, one, index);
            try e.three(switch (i.op) {
                .bit_set => 0x2a000000,
                .bit_reset => 0x0a200000,
                else => 0x4a000000,
            }, w, bit, source, bit);
            if (target) |t| try e.store(t, w, bit) else try e.assign(i.dst, w, bit);
        }
        if (e.live[e.at] & Flag.carry != 0) try e.insert(64, flags_reg, taken, 29, 1);
        e.native = .none;
    }
    fn multiply(e: *Emitter, i: *const ir.Instruction) Error!void {
        const w = i.width;
        if (w < 32 or e.live[e.at] & effect(i).kills != 0) return error.NoNativeForm;
        if (i.op == .mul or i.dst == .none) {
            const a = try e.get(0);
            const b = try e.operand(i.src, w);
            const low = try e.temp();
            const high = try e.temp();
            if (w == 64) {
                try e.emit((if (i.op == .mul) @as(u32, 0x9bc07c00) else 0x9b407c00) | @as(u32, b) << 16 | @as(u32, a) << 5 | high);
                try e.three(0x1b007c00, 64, low, a, b);
            } else {
                try e.emit((if (i.op == .mul) @as(u32, 0x9ba07c00) else 0x9b207c00) | @as(u32, b) << 16 | @as(u32, a) << 5 | low);
                try e.shiftRight(64, high, low, 32);
            }
            try e.set(0, w, low);
            return e.set(2, w, high);
        }
        const a = try e.operand(i.lhs orelse i.dst, w);
        const b = try e.operand(i.src, w);
        const result = try e.temp();
        try e.three(0x1b007c00, w, result, a, b);
        if (i.sign_result and w == 32) {
            try e.bitfield(.signed, 64, result, result, 0, 31);
            return e.set(i.dst.reg.index, 64, result);
        }
        try e.assign(i.dst, w, result);
    }
    // Every guest-visible change happens after the last point where the block can still leave for the interpreter.
    fn operation(e: *Emitter, i: *const ir.Instruction) Error!void {
        const w = i.width;
        const updated: ?u5 = if (i.update_reg) |r| blk: {
            const t = try e.temp();
            const base = try e.get(r);
            const delta = i.update_delta;
            if (delta > -4096 and delta < 4096) {
                try e.emit((if (delta < 0) @as(u32, 0xd1000000) else 0x91000000) | @as(u32, @intCast(@abs(delta))) << 10 | @as(u32, base) << 5 | t);
            } else {
                try e.immediate(t, @bitCast(delta));
                try e.three(0x0b000000, 64, t, base, t);
            }
            break :blk t;
        } else null;
        switch (i.op) {
            .nop => {},
            .mov, .movzx, .movsx => {
                if (i.op == .mov and i.src == .imm and i.dst == .reg and !i.dst.reg.high and w >= 32 and updated == null) if (e.hostOf(i.dst.reg.index)) |reg| if (!e.isZero(i.dst.reg.index)) return e.immediate(reg, i.src.imm & ir.mask(w));
                const sw = if (i.source_width == 0) w else i.source_width;
                if (i.op == .movsx) return e.finish(i, updated, try e.signedValue(i.src, sw));
                // A 32-bit register write zero-extends by itself; narrower sources need it spelled out.
                const plain = sw == w and w != 64 or sw == 64;
                try e.finish(i, updated, if (plain) try e.operand(i.src, sw) else try e.clean(i.src, sw));
                return;
            },
            .lea => {
                if (i.src != .mem) return error.NoNativeForm;
                var a = i.src.mem;
                a.segment = .none;
                try e.assign(i.dst, w, try e.locate(a));
            },
            .add, .sub, .and_, .or_, .xor, .cmp, .test_, .inc, .dec, .neg, .adc, .sbb => try e.arithmetic(i),
            .not_ => {
                const target: ?u5 = if (i.dst == .mem) try e.locate(i.dst.mem) else null;
                const a = if (target) |t| try e.load(t, w) else try e.operand(i.lhs orelse i.dst, w);
                const result = try e.temp();
                try e.three(0x2a200000, 64, result, xzr, a);
                if (target) |t| try e.store(t, w, result) else try e.assign(i.dst, w, result);
            },
            .shl, .shr, .sar => try e.shift(i),
            .bit_test, .bit_set, .bit_reset, .bit_complement => try e.bitTest(i),
            .imul, .mul => try e.multiply(i),
            .push => {
                const source = try e.operand(i.src, w);
                const sp = try e.get(4);
                const where = try e.temp();
                try e.emit(0xd1000000 | @as(u32, w / 8) << 10 | @as(u32, sp) << 5 | where);
                try e.store(where, w, source);
                try e.set(4, 64, where);
            },
            .pop => {
                if (i.dst != .reg) return error.NoNativeForm;
                const where = if (i.lhs) |o| try e.operand(o, 64) else try e.get(4);
                const result = try e.load(where, w);
                const next = try e.temp();
                try e.emit(0x91000000 | @as(u32, w / 8) << 10 | @as(u32, where) << 5 | next);
                try e.set(4, 64, next);
                try e.assign(i.dst, w, result);
            },
            .setcc => {
                const target: ?u5 = if (i.dst == .mem) try e.locate(i.dst.mem) else null;
                const condition = try e.holds(i.condition);
                const result = try e.temp();
                try e.emit(0x1a9f07e0 | @as(u32, condition ^ 1) << 12 | result);
                if (target) |t| try e.store(t, 8, result) else try e.assign(i.dst, 8, result);
            },
            .cmov => {
                if (w < 32) return error.NoNativeForm;
                const source = try e.operand(i.src, w);
                const old = try e.operand(i.dst, w);
                const condition = try e.holds(i.condition);
                const result = try e.output(i);
                try e.three(0x1a800000 | @as(u32, condition) << 12, w, result, source, old);
                if (e.hostOf(i.dst.reg.index) != result) try e.assign(i.dst, w, result);
            },
            .select => {
                const yes = try e.operand(i.lhs.?, w);
                const no = try e.operand(i.src, w);
                const condition = try e.holds(i.condition);
                const result = try e.temp();
                const op: u32 = switch (i.false_op) {
                    .none => 0x1a800000,
                    .inc => 0x1a800400,
                    .invert => 0x5a800000,
                    .negate => 0x5a800400,
                };
                try e.three(op | @as(u32, condition) << 12, w, result, yes, no);
                try e.assign(i.dst, w, result);
            },
            .exchange => {
                if (w < 32 or i.dst != .reg or i.src != .reg) return error.NoNativeForm;
                const a = try e.temp();
                try e.move(64, a, try e.operand(i.dst, w));
                const b = try e.temp();
                try e.move(64, b, try e.operand(i.src, w));
                try e.assign(i.dst, w, b);
                try e.assign(i.src, w, a);
            },
            .sign_extend => {
                const t = try e.temp();
                try e.bitfield(.signed, 64, t, try e.get(0), w - 1, w - 1); // SBFX #w-1, #1
                try e.assign(ir.reg(2), w, t);
            },
            .byte_swap => {
                if (w < 32) return error.NoNativeForm;
                const t = try e.temp();
                try e.emit((if (w == 64) @as(u32, 0xdac00c00) else 0x5ac00800) | @as(u32, try e.operand(i.dst, w)) << 5 | t);
                try e.assign(i.dst, w, t);
            },
            .set_compare => {
                if (w < 32) return error.NoNativeForm;
                const a = try e.operand(i.lhs orelse i.dst, w);
                const b = try e.operand(i.src, w);
                try e.three(0x6b000000, w, xzr, a, b);
                e.native = .none;
                const t = try e.temp();
                try e.emit(0x1a9f07e0 | @as(u32, (e.code(i.condition, .inverted) orelse return error.NoNativeForm) ^ 1) << 12 | t);
                try e.assign(i.dst, w, t);
            },
            .mul_high_signed, .mul_high_unsigned => {
                if (w != 64 or i.sign_result) return error.NoNativeForm;
                const a = try e.operand(i.lhs orelse i.dst, w);
                const b = try e.operand(i.src, w);
                const t = try e.temp();
                try e.emit((if (i.op == .mul_high_signed) @as(u32, 0x9b407c00) else 0x9bc07c00) | @as(u32, b) << 16 | @as(u32, a) << 5 | t);
                try e.assign(i.dst, w, t);
            },
            .madd, .msub => {
                const sw = if (i.source_width == 0) w else i.source_width;
                const accumulator = try e.operand(i.rhs.?, w);
                const a = if (i.multiply_signed) try e.signedValue(i.lhs.?, sw) else if (sw == w) try e.operand(i.lhs.?, sw) else try e.clean(i.lhs.?, sw);
                const b = if (i.multiply_signed) try e.signedValue(i.src, sw) else if (sw == w) try e.operand(i.src, sw) else try e.clean(i.src, sw);
                const t = try e.temp();
                try e.three((if (i.op == .madd) @as(u32, 0x1b000000) else 0x1b008000) | @as(u32, accumulator) << 10, w, t, a, b);
                try e.assign(i.dst, w, t);
            },
            .divide_signed, .divide_unsigned, .remainder_signed, .remainder_unsigned => {
                // The host matches AArch64 for zero divisors and overflow. RISC-V only differs for a quotient by zero.
                if (w < 32) return error.NoNativeForm;
                const is_signed = i.op == .divide_signed or i.op == .remainder_signed;
                const a = try e.operand(i.lhs orelse i.dst, w);
                const b = try e.operand(i.src, w);
                var t = try e.temp();
                try e.three(if (is_signed) 0x1ac00c00 else 0x1ac00800, w, t, a, b);
                if (i.op == .remainder_signed or i.op == .remainder_unsigned) {
                    try e.three(0x1b008000 | @as(u32, a) << 10, w, t, t, b);
                } else if (e.arch != .arm64) {
                    try e.three(0x6b000000, w, xzr, b, xzr);
                    e.native = .none;
                    const quotient = t;
                    t = try e.temp();
                    try e.three(0x5a800000 | 1 << 12, w, t, quotient, xzr); // CSINV: all ones when the divisor is zero.
                }
                if (i.sign_result and w == 32) try e.bitfield(.signed, 64, t, t, 0, 31);
                try e.assign(i.dst, if (i.sign_result) 64 else w, t);
            },
            .bitfield_unsigned, .bitfield_signed, .bitfield_insert => {
                const source = try e.operand(i.src, w);
                const old = if (i.op == .bitfield_insert) try e.operand(i.dst, w) else xzr;
                const rotated = try e.temp();
                try e.emit(0x13800000 | (if (w == 64) @as(u32, 0x80400000) else 0) | @as(u32, source) << 16 | @as(u32, i.rotate) << 10 | @as(u32, source) << 5 | rotated);
                const t = try e.temp();
                const bits = i.bit_mask & i.top_mask;
                try e.immediate(t, bits);
                try e.three(0x0a000000, w, rotated, rotated, t);
                if (i.op == .bitfield_insert) {
                    try e.three(0x0a200000, w, t, old, t);
                    try e.three(0x2a000000, w, rotated, rotated, t);
                } else if (i.op == .bitfield_signed) {
                    const sign = try e.temp();
                    try e.bitfield(.signed, w, sign, source, i.sign_bit, i.sign_bit);
                    try e.immediate(t, i.top_mask & ir.mask(w));
                    try e.three(0x0a200000, w, sign, sign, t);
                    try e.three(0x2a000000, w, rotated, rotated, sign);
                }
                try e.assign(i.dst, w, rotated);
            },
            .load_pair => {
                const where = try e.locate(i.lhs.?.mem);
                const addend = try e.translate(where, w / 4, false);
                try e.three(0x0b000000, 64, addend, where, addend);
                const second = try e.temp();
                const op: u32 = if (w == 64) 0xa9400000 else if (i.sign_result) 0x69400000 else 0x29400000;
                try e.emit(op | @as(u32, second) << 10 | @as(u32, addend) << 5 | addend);
                const dw: u7 = if (i.sign_result) 64 else w;
                try e.assign(i.dst, dw, addend);
                try e.assign(i.src, dw, second);
            },
            .store_pair => {
                const where = try e.locate(i.lhs.?.mem);
                const a = try e.operand(i.dst, w);
                const b = try e.operand(i.src, w);
                const addend = try e.translate(where, w / 4, true);
                try e.three(0x0b000000, 64, addend, where, addend);
                try e.emit((if (w == 64) @as(u32, 0xa9000000) else 0x29000000) | @as(u32, b) << 10 | @as(u32, addend) << 5 | a);
            },
            .vector_mov, .vector_xor, .vector_and, .vector_and_not, .vector_or, .vector_move_scalar, .scalar_to_vector, .vector_to_scalar, .vector_add, .vector_sub, .vector_compare_equal => try e.vector(i),
            else => return error.NoNativeForm,
        }
        if (updated) |t| try e.set(i.update_reg.?, 64, t);
    }
    fn vectorState(e: *Emitter, load_it: bool, reg: u5, index: u5) Error!void {
        if (e.arch == .x86_64 and index >= 16) return error.NoNativeForm; // MMX aliases the x87 stack.
        const offset = @offsetOf(State, "vectors") + @as(u32, index) * 16;
        comptime std.debug.assert(@offsetOf(State, "vectors") % 16 == 0);
        try e.emit((if (load_it) @as(u32, 0x3dc00000) else 0x3d800000) | offset / 16 << 10 | @as(u32, state_reg) << 5 | reg);
    }
    // Vector registers stay in guest state between instructions; v0-v2 are scratch.
    fn vector(e: *Emitter, i: *const ir.Instruction) Error!void {
        const scalar = i.op == .scalar_to_vector or i.op == .vector_to_scalar;
        if (scalar and (i.sign_result or i.vector_index != 0)) return error.NoNativeForm;
        const bytes: u32 = if (scalar) (if (i.source_width == 0) i.width else i.source_width) / 8 else if (i.op == .vector_move_scalar) i.vector_element else i.vector_bytes;
        if (bytes != 4 and bytes != 8 and bytes != 16) return error.NoNativeForm;
        const memory: ?ir.Address = if (i.src == .mem) i.src.mem else if (i.dst == .mem) i.dst.mem else null;
        var where: u5 = 0;
        if (memory) |a| {
            where = try e.locate(a);
            if (i.vector_aligned) {
                const t = try e.temp();
                try e.emit(0x92400c00 | @as(u32, where) << 5 | t); // AND t, where, #15
                try e.stub(.{ .site = e.len, .instruction = e.at, .kind = .{ .exit = .{ .pc = i.pc, .credit = @intCast(e.instructions.len - e.at), .reason = .interpret } } });
                try e.emit(@as(u32, 0xb5000000) | t);
                e.temporary = t;
            }
        }
        const access: u32 = if (bytes == 16) 0x3ca06800 else if (bytes == 8) 0xfc206800 else 0xbc206800;
        switch (i.src) {
            .vector => |r| try e.vectorState(true, 0, r),
            .mem => {
                const addend = try e.translate(where, @intCast(bytes), false);
                try e.emit(access | 0x400000 | @as(u32, addend) << 16 | @as(u32, where) << 5);
            },
            .reg => {
                if (bytes == 16) return error.NoNativeForm;
                const source = try e.operand(i.src, @intCast(bytes * 8));
                try e.emit((if (bytes == 8) @as(u32, 0x9e670000) else 0x1e270000) | @as(u32, source) << 5); // FMOV
            },
            else => return error.NoNativeForm,
        }
        const lanes: u32 = @as(u32, @ctz(i.vector_element)) << 22;
        const operation_code: ?u32 = switch (i.op) {
            .vector_xor => 0x6e201c00,
            .vector_and => 0x4e201c00,
            .vector_or => 0x4ea01c00,
            .vector_and_not => 0x4e601c00,
            .vector_add => 0x4e208400 | lanes,
            .vector_sub => 0x6e208400 | lanes,
            .vector_compare_equal => 0x6e208c00 | lanes,
            else => null,
        };
        if (operation_code) |op| {
            const other = i.lhs orelse i.dst;
            if (other != .vector or i.dst != .vector) return error.NoNativeForm;
            try e.vectorState(true, 1, other.vector);
            // BIC and SUB take the operands in opposite roles: source AND NOT destination, destination minus source.
            try e.emit(if (i.op == .vector_sub) op | 0 << 16 | 1 << 5 else op | 1 << 16);
        }
        switch (i.dst) {
            .vector => |r| {
                if (i.op == .vector_move_scalar and i.src == .vector) {
                    try e.vectorState(true, 1, r);
                    try e.emit(if (bytes == 8) 0x6e080401 else 0x6e040401); // INS v1.lane[0], v0.lane[0]
                    return e.vectorState(false, 1, r);
                }
                if (bytes != 16 and i.src == .vector or operation_code != null and bytes != 16) try e.emit(if (bytes == 8) 0x1e604000 else 0x1e204000); // FMOV clears the rest.
                try e.vectorState(false, 0, r);
            },
            .mem => {
                const addend = try e.translate(where, @intCast(bytes), true);
                // The value is loaded again: a TLB fill may use every vector register.
                if (i.src != .vector) return error.NoNativeForm;
                try e.vectorState(true, 0, i.src.vector);
                try e.emit(access | @as(u32, addend) << 16 | @as(u32, where) << 5);
            },
            .reg => {
                if (bytes == 16) return error.NoNativeForm;
                const t = try e.temp();
                try e.emit((if (bytes == 8) @as(u32, 0x9e660000) else 0x1e260000) | t);
                try e.assign(i.dst, i.width, t);
            },
            else => return error.NoNativeForm,
        }
    }
    fn finish(e: *Emitter, i: *const ir.Instruction, updated: ?u5, result: u5) Error!void {
        try e.assign(i.dst, i.width, result);
        if (updated) |t| try e.set(i.update_reg.?, 64, t);
    }
    fn helper(e: *Emitter, i: *const ir.Instruction, thunk: u64) Error!void {
        if (e.unpublished) return error.FlagsLost;
        const kept = try e.helpers.create(ir.Instruction);
        kept.* = i.*;
        // Scratch registers are free here: the interpreter works on the stored guest state.
        try e.fixed(8, thunk);
        if (e.len % 2 == 0) try e.emit(0xd503201f); // Keeps the literals 8-byte aligned.
        try e.emit(0xd63f0000 | 8 << 5); // BLR x8
        try e.literal(@intFromPtr(kept));
        try e.literal(e.instructions.len - e.at);
        e.native = .none;
    }
    // Four instructions whatever the value, which keeps the literal alignment check simple.
    fn fixed(e: *Emitter, reg: u5, word: u64) Error!void {
        for (0..4) |n| try e.emit((if (n == 0) @as(u32, 0xd2800000) else 0xf2800000) | @as(u32, @intCast(n)) << 21 | @as(u32, @intCast((word >> @as(u6, @intCast(n * 16))) & 0xffff)) << 5 | reg);
    }
    fn literal(e: *Emitter, word: u64) Error!void {
        try e.emit(@truncate(word));
        try e.emit(@truncate(word >> 32));
    }
    fn jumpTo(e: *Emitter, pc: u64) Error!void {
        try e.stub(.{ .site = e.len, .instruction = e.at, .kind = .{ .exit = .{ .pc = pc, .credit = 0, .reason = .chain } } });
        try e.emit(0x14000000);
    }
    fn jumpIndirect(e: *Emitter, target: u5) Error!void {
        const entry = try e.temp();
        const t = try e.temp();
        const destination = try e.temp();
        const shift_amount = jumpShift(e.arch);
        try e.shiftedAdd(0x4a400000, 64, entry, target, target, 11);
        try e.bitfield(.unsigned, 64, entry, entry, shift_amount, shift_amount + 11);
        try e.contextLoad(t, field("jumps"));
        try e.shiftedAdd(0x0b000000, 64, entry, t, entry, 4);
        try e.emit(0xa9400000 | @as(u32, destination) << 10 | @as(u32, entry) << 5 | t);
        try e.three(0x4a000000, 64, t, t, target);
        try e.stub(.{ .site = e.len, .instruction = e.at, .kind = .{ .indirect = target } });
        try e.emit(@as(u32, 0xb5000000) | t);
        try e.emit(0xd61f0000 | @as(u32, destination) << 5);
    }
    fn destinationOf(e: *Emitter, i: *const ir.Instruction) Error!u5 {
        const reg = try e.operand(i.src, 64);
        const t = try e.temp();
        try e.move(64, t, reg);
        if (i.target_mask != std.math.maxInt(u64)) {
            const mask = try e.temp();
            try e.immediate(mask, i.target_mask);
            try e.three(0x0a000000, 64, t, t, mask);
            e.temporary = mask;
        }
        return t;
    }
    fn terminator(e: *Emitter, i: *const ir.Instruction) Error!void {
        if (i.update_reg != null) return error.NoNativeForm;
        switch (i.op) {
            .branch => {
                const direct = i.src == .imm;
                if (i.lhs == null and i.condition == .always) {
                    if (direct) return e.jumpTo(i.src.imm & i.target_mask);
                    return e.jumpIndirect(try e.destinationOf(i));
                }
                if (!direct) return error.NoNativeForm;
                const site = blk: {
                    if (i.lhs) |lhs| {
                        const a = if (i.width < 32) try e.clean(lhs, i.width) else try e.operand(lhs, i.width);
                        const right = i.rhs orelse .none;
                        if ((right == .none or right == .imm and right.imm == 0) and (i.condition == .eq or i.condition == .ne)) {
                            const site = e.len;
                            try e.emit((if (i.condition == .eq) @as(u32, 0x34000000) else 0x35000000) | wide(i.width) | a);
                            break :blk site;
                        }
                        if (i.width < 32) return error.NoNativeForm;
                        const b = try e.operand(right, i.width);
                        try e.three(0x6b000000, i.width, xzr, a, b);
                        const site = e.len;
                        try e.emit(0x54000000 | @as(u32, e.code(i.condition, .inverted) orelse return error.NoNativeForm));
                        break :blk site;
                    }
                    const condition = try e.holds(i.condition);
                    const site = e.len;
                    try e.emit(0x54000000 | @as(u32, condition));
                    break :blk site;
                };
                try e.jumpTo(i.next);
                e.words[site] |= @as(u32, @intCast(e.len - site)) << 5;
                try e.jumpTo(i.src.imm & i.target_mask);
            },
            .call => {
                const indirect: ?u5 = if (i.src == .imm) null else try e.destinationOf(i);
                const link = try e.temp();
                try e.immediate(link, i.next);
                if (e.arch == .x86_64) {
                    const sp = try e.get(4);
                    const where = try e.temp();
                    try e.emit(0xd1002000 | @as(u32, sp) << 5 | where);
                    try e.store(where, 64, link);
                    try e.set(4, 64, where);
                    e.temporary = link;
                } else {
                    try e.assign(i.dst, 64, link);
                    e.temporary = link;
                }
                if (indirect) |t| return e.jumpIndirect(t);
                try e.jumpTo(i.src.imm & i.target_mask);
            },
            .ret => {
                const sp = try e.get(4);
                const next = try e.load(sp, 64);
                const extra = i.src.imm +% 8;
                if (extra >= 4096) return error.NoNativeForm;
                try e.emit(0x91000000 | @as(u32, @intCast(extra)) << 10 | @as(u32, sp) << 5 | sp);
                try e.jumpIndirect(next);
            },
            else => unreachable,
        }
    }
    // The code before the first instruction charges the whole block; every early exit gives the rest back.
    fn block(e: *Emitter, thunks: Thunks, next: u64) Error!void {
        const count: u32 = @intCast(e.instructions.len);
        try e.emit(0xd1000000 | count << 10 | @as(u32, budget) << 5 | budget);
        try e.emit(0xb6f80000 | 2 << 5 | budget); // TBZ x26, #63, +2
        try e.stub(.{ .site = e.len, .instruction = 0, .kind = .{ .exit = .{ .pc = e.instructions[0].pc, .credit = count, .reason = .budget } } });
        try e.emit(0x14000000);
        var ended = false;
        for (e.instructions, 0..) |*i, n| {
            e.at = n;
            e.temporary = 8;
            if (n != 0 and e.live[n - 1] == 0) e.unpublished = false;
            const start = e.len;
            const stub_count = e.stub_count;
            const native = e.native;
            const result = if (terminates(i.op)) e.terminator(i) else e.operation(i);
            if (result) |_| ended = terminates(i.op) else |err| {
                if (err != error.NoNativeForm) return err;
                e.len = start;
                e.stub_count = stub_count;
                e.native = native;
                try e.helper(i, thunks.help);
                ended = terminates(i.op);
                if (ended) try e.jumpTo(i.next); // Reached only when the interpreter did not move the program counter.
            }
        }
        if (!ended) try e.jumpTo(next);
        for (e.stubs[0..e.stub_count]) |entry| {
            const distance: u32 = @intCast(e.len - entry.site);
            const conditional = e.words[entry.site] >> 26 != 5;
            e.words[entry.site] |= if (conditional) distance << 5 else distance;
            switch (entry.kind) {
                .miss => |miss| {
                    try e.contextStore(miss.address, field("miss_address"));
                    try e.fixed(30, thunks.fill);
                    if (e.len % 2 == 0) try e.emit(0xd503201f);
                    try e.emit(0xd63f0000 | 30 << 5); // BLR x30
                    const credit: u64 = e.instructions.len - entry.instruction;
                    try e.literal(e.instructions[entry.instruction].pc);
                    try e.literal(credit | @as(u64, miss.size) << 32 | @as(u64, @intFromBool(miss.write)) << 48);
                    try e.contextLoad(miss.addend, field("miss_addend"));
                    const back = @as(i64, @intCast(entry.resumed)) - @as(i64, @intCast(e.len));
                    try e.emit(0x14000000 | @as(u32, @as(u26, @truncate(@as(u64, @bitCast(back))))));
                },
                .exit => |exit| {
                    try e.immediate(8, exit.pc);
                    try e.immediate(9, exit.credit);
                    try e.immediate(10, @intFromEnum(exit.reason));
                    // ADR x11, site: lets the dispatcher turn this exit into a direct jump.
                    const back: i64 = (@as(i64, @intCast(entry.site)) - @as(i64, @intCast(e.len))) * 4;
                    const offset: u21 = @bitCast(@as(i21, @intCast(back)));
                    try e.emit(0x10000000 | @as(u32, offset & 3) << 29 | @as(u32, offset >> 2) << 5 | 11);
                    try e.leave(thunks.exit);
                },
                .indirect => |reg| {
                    try e.move(64, 8, reg);
                    try e.immediate(9, 0);
                    try e.immediate(10, @intFromEnum(Reason.indirect));
                    try e.immediate(11, 0);
                    try e.leave(thunks.exit);
                },
            }
        }
    }
    fn leave(e: *Emitter, exit: u64) Error!void {
        try e.immediate(12, exit);
        try e.emit(0xd61f0000 | 12 << 5);
    }
    // Shared code: entry, exit, TLB fill and interpreter call.
    fn guestRegisters(e: *Emitter, save: bool) Error!void {
        for (mappedGuests(e.arch), mapped_hosts) |guest, reg| if (save) try e.stateStore(reg, stateOffset("registers", guest)) else try e.stateLoad(reg, stateOffset("registers", guest));
    }
    fn pair(e: *Emitter, op: u32, first: u5, second: u5, slot: u32) Error!void {
        try e.emit(op | slot * 2 << 15 | @as(u32, second) << 10 | 31 << 5 | first);
    }
    fn enter(e: *Emitter) Error!void {
        try e.emit(0xa9ba7bfd); // STP x29, x30, [sp, #-96]!
        try e.emit(0x910003fd); // MOV x29, sp
        for (0..5) |n| try e.pair(0xa9000000, @intCast(19 + n * 2), @intCast(20 + n * 2), @intCast(1 + n));
        try e.move(64, tlb, 0);
        try e.move(64, state_reg, 1);
        try e.move(64, 8, 2);
        try e.contextLoad(budget, field("budget"));
        try e.contextLoad(flags_reg, field("nzcv"));
        try e.guestRegisters(false);
        try e.emit(0xd61f0000 | 8 << 5);
    }
    // x8 = guest pc, x9 = instructions to give back, x10 = reason, x11 = link site.
    fn exitCode(e: *Emitter) Error!void {
        try e.guestRegisters(true);
        try e.stateStore(8, stateOffset("pc", 0));
        try e.three(0x0b000000, 64, budget, budget, 9);
        try e.contextStore(10, field("reason"));
        try e.contextStore(11, field("link"));
        try e.contextStore(budget, field("budget"));
        try e.contextStore(flags_reg, field("nzcv"));
        for (0..5) |n| try e.pair(0xa9400000, @intCast(19 + n * 2), @intCast(20 + n * 2), @intCast(1 + n));
        try e.emit(0xa8c67bfd); // LDP x29, x30, [sp], #96
        try e.emit(0xd65f03c0);
    }
    fn fillCode(e: *Emitter, exit: u64) Error!void {
        // Everything caller-saved survives, including the host flags, because the access resumes in mid-instruction.
        try e.emit(0xd10283ff); // SUB sp, sp, #160
        for (0..9) |n| try e.pair(0xa9000000, @intCast(n * 2), @intCast(n * 2 + 1), @intCast(n));
        try e.emit(0xd53b4200 | 9);
        try e.pair(0xa9000000, 30, 9, 9);
        try e.move(64, 1, 30);
        try e.emit(0xd1000000 | @as(u32, @offsetOf(Context, "entries")) << 10 | @as(u32, tlb) << 5);
        try e.contextLoad(10, field("fill"));
        try e.emit(0xd63f0000 | 10 << 5);
        try e.move(64, 12, 0);
        try e.pair(0xa9400000, 30, 9, 9);
        try e.emit(0xb4000000 | 12); // CBZ x12, fail
        const site = e.len - 1;
        try e.emit(0xd51b4200 | 9);
        for (0..9) |n| try e.pair(0xa9400000, @intCast(n * 2), @intCast(n * 2 + 1), @intCast(n));
        try e.emit(0x910283ff);
        try e.emit(0x910043de); // ADD x30, x30, #16
        try e.emit(0xd61f0000 | 30 << 5);
        e.words[site] |= @as(u32, @intCast(e.len - site)) << 5;
        try e.move(64, 13, 30);
        for (0..9) |n| if (n != 4 and n != 5 and n != 6) try e.pair(0xa9400000, @intCast(n * 2), @intCast(n * 2 + 1), @intCast(n));
        try e.emit(0x910283ff);
        try e.emit(0xf9400000 | 13 << 5 | 8); // LDR x8, [x13]
        try e.emit(0xb9400800 | 13 << 5 | 9); // LDR w9, [x13, #8]
        try e.immediate(10, @intFromEnum(Reason.interpret));
        try e.immediate(11, 0);
        try e.leave(exit);
    }
    fn helpCode(e: *Emitter, exit: u64) Error!void {
        try e.guestRegisters(true);
        try e.contextStore(budget, field("budget"));
        try e.contextStore(flags_reg, field("nzcv"));
        try e.move(64, flags_reg, 30); // Callee-saved, and reloaded below.
        try e.move(64, 1, 30);
        try e.emit(0xd1000000 | @as(u32, @offsetOf(Context, "entries")) << 10 | @as(u32, tlb) << 5);
        try e.contextLoad(10, field("help"));
        try e.emit(0xd63f0000 | 10 << 5);
        try e.move(64, 13, 0);
        try e.move(64, 14, flags_reg);
        try e.contextLoad(budget, field("budget"));
        try e.contextLoad(flags_reg, field("nzcv"));
        try e.guestRegisters(false);
        const site = e.len;
        try e.emit(0xb5000000 | 13);
        try e.emit(0x910041ce); // ADD x14, x14, #16
        try e.emit(0xd61f0000 | 14 << 5);
        e.words[site] |= @as(u32, @intCast(e.len - site)) << 5;
        // 1 repeats the instruction in the interpreter, 2 continues at the stored pc.
        try e.stateLoad(8, stateOffset("pc", 0));
        try e.immediate(9, 0);
        try e.immediate(10, @intFromEnum(Reason.interpret));
        try e.emit(0xd1000400 | 13 << 5 | 13); // SUB x13, x13, #1
        try e.emit(0xb4000000 | 2 << 5 | 13); // CBZ x13, +2
        try e.immediate(10, @intFromEnum(Reason.indirect));
        try e.immediate(11, 0);
        try e.leave(exit);
    }
};
const max_block = 48;
const Thunks = struct { enter: u64 = 0, exit: u64 = 0, fill: u64 = 0, help: u64 = 0 };

fn fill(context: *Context, miss: *const Miss) callconv(.c) u64 {
    const address = context.miss_address;
    const direct = context.memory.direct(address, miss.size, if (miss.write != 0) .write else .read) orelse return 0;
    context.miss_addend = direct.addend;
    // An access is checked by its last byte's page in its first byte's entry, so neighbours must never share an entry.
    if (direct.page and tlbIndex(address) != tlbIndex(address -% 4096)) {
        const entry = &context.entries[tlbIndex(address)];
        if (miss.write != 0) {
            entry.write_page = address >> 12;
            entry.write_addend = direct.addend;
        } else {
            entry.read_page = address >> 12;
            entry.read_addend = direct.addend;
        }
    }
    return 1;
}
fn help(context: *Context, call: *const Call) callconv(.c) u64 {
    const s = context.state;
    const m = context.memory;
    const i: *const ir.Instruction = @ptrFromInt(call.instruction);
    const generation = m.code_generation;
    const layout = m.layout;
    const available = context.budget + call.credit;
    context.loadFlags();
    s.pc = i.pc;
    var repeated: u64 = 0;
    // A repeated string operation is one guest instruction per element; it stays here while the budget lasts.
    const failed = while (true) : (repeated += 1) {
        _ = @import("interpreter.zig").executeRef(s, m, i) catch break true;
        if (s.pc != i.pc or repeated + 1 >= available) break false;
    };
    context.storeFlags();
    if (m.layout != layout) context.entries = @splat(.{});
    context.budget -%= repeated;
    if (failed) {
        context.budget +%= call.credit;
        return 1;
    }
    if (s.pc == i.next and m.code_generation == generation and context.budget >> 63 == 0) return 0;
    context.budget +%= call.credit - 1;
    return 2;
}

extern "c" fn sys_icache_invalidate(*anyopaque, usize) void;
fn flush(code: *anyopaque, size: usize) void {
    if (builtin.cpu.arch != .aarch64) return;
    if (builtin.os.tag == .macos) {
        sys_icache_invalidate(code, size);
        return;
    }
    const ctr = asm volatile ("mrs %[value], ctr_el0"
        : [value] "=r" (-> u64),
    );
    const data_line: usize = @as(usize, 4) << @as(u6, @intCast((ctr >> 16) & 15));
    const instruction_line: usize = @as(usize, 4) << @as(u6, @intCast(ctr & 15));
    const end = @intFromPtr(code) + size;
    var p = @intFromPtr(code) & ~(data_line - 1);
    while (p < end) : (p += data_line) asm volatile ("dc cvau, %[addr]"
        :
        : [addr] "r" (p),
        : .{ .memory = true });
    asm volatile ("dsb ish" ::: .{ .memory = true });
    p = @intFromPtr(code) & ~(instruction_line - 1);
    while (p < end) : (p += instruction_line) asm volatile ("ic ivau, %[addr]"
        :
        : [addr] "r" (p),
        : .{ .memory = true });
    asm volatile ("dsb ish\nisb" ::: .{ .memory = true });
}
extern "c" fn pthread_jit_write_protect_np(c_int) void;
const region_size = 64 * 1024 * 1024;
const Key = struct { pc: u64, generation: u64 };
pub const Jit = struct {
    allocator: std.mem.Allocator,
    page_size: usize,
    context: *Context,
    emitter: *Emitter,
    helpers: std.heap.ArenaAllocator,
    // One reservation for all code, so any block can reach any other with a direct branch.
    region: [*]align(4096) u8,
    used: usize = 0,
    thunks: Thunks = .{},
    arch: ?Architecture = null,
    // Entry address per guest pc and code generation; 0 marks code that has to be interpreted. Generations are unique
    // across guest memories, so blocks stay valid across process switches and only link within their own generation.
    index: std.AutoHashMapUnmanaged(Key, u64) = .empty,
    heat: [16384]u8 = @splat(0),
    // Times a block is interpreted before it is worth translating.
    threshold: u8 = 0,
    // A guest pc that must reach the caller, such as the return address of a macOS main().
    stop: ?u64 = null,
    generation: u64 = 0,
    layout: u64 = 0,
    compiled: u64 = 0,
    hits: u64 = 0,
    compile_ns: u64 = 0,

    pub fn init(a: std.mem.Allocator) !Jit {
        if (builtin.cpu.arch != .aarch64) return error.UnsupportedJitHost;
        const page = c.sysconf(c._SC_PAGESIZE);
        if (page < 4096) return error.InvalidHostPageSize;
        const mac = builtin.os.tag == .macos;
        // macOS maps the region once and switches this thread between writing and executing; Linux flips page protection.
        const raw = c.mmap(null, region_size, c.PROT_READ | c.PROT_WRITE | (if (mac) c.PROT_EXEC else 0), c.MAP_PRIVATE | c.MAP_ANON | (if (mac) 0x800 else 0), -1, 0);
        if (raw == c.MAP_FAILED or raw == null) return error.JitAllocationFailed;
        errdefer _ = c.munmap(raw, region_size);
        const jumps = try a.alloc(Jump, jump_entries);
        errdefer a.free(jumps);
        @memset(jumps, .{});
        const context = try a.create(Context);
        errdefer a.destroy(context);
        context.* = .{ .jumps = jumps.ptr, .fill = fill, .help = help };
        const emitter = try a.create(Emitter);
        return .{ .allocator = a, .page_size = @intCast(page), .context = context, .emitter = emitter, .helpers = .init(a), .region = @ptrCast(@alignCast(raw.?)) };
    }
    /// For real programs: code that runs only a few times is cheaper to interpret than to translate.
    pub fn initHot(a: std.mem.Allocator) !Jit {
        var j = try init(a);
        j.threshold = 4;
        return j;
    }
    pub fn clear(j: *Jit) void {
        j.used = 0;
        j.arch = null;
        j.index.clearRetainingCapacity();
        _ = j.helpers.reset(.retain_capacity);
        j.forget();
    }
    fn forget(j: *Jit) void {
        @memset(j.context.jumps[0..jump_entries], .{});
    }
    pub fn deinit(j: *Jit) void {
        _ = c.munmap(j.region, region_size);
        j.index.deinit(j.allocator);
        j.helpers.deinit();
        j.allocator.free(@as([]Jump, j.context.jumps[0..jump_entries]));
        j.allocator.destroy(j.context);
        j.allocator.destroy(j.emitter);
    }
    fn protect(j: *Jit, start: usize, size: usize, writable: bool) !void {
        if (builtin.os.tag == .macos) {
            if (builtin.cpu.arch == .aarch64) pthread_jit_write_protect_np(@intFromBool(!writable));
            return;
        }
        const first = std.mem.alignBackward(usize, start, j.page_size);
        const end = std.mem.alignForward(usize, start + size, j.page_size);
        if (c.mprotect(j.region + first, end - first, if (writable) c.PROT_READ | c.PROT_WRITE else c.PROT_READ | c.PROT_EXEC) != 0) return error.JitProtectionFailed;
    }
    fn place(j: *Jit) !u64 {
        const words = j.emitter.words[0..j.emitter.len];
        const size = words.len * 4;
        const start = j.used;
        if (start + size > region_size) return error.JitRegionFull;
        try j.protect(start, size, true);
        @memcpy(j.region[start..][0..size], std.mem.sliceAsBytes(words));
        try j.protect(start, size, false);
        flush(j.region + start, size);
        j.used = std.mem.alignForward(usize, start + size, 16);
        return @intFromPtr(j.region) + start;
    }
    fn prepare(j: *Jit, arch: Architecture) !void {
        j.clear();
        const e = j.emitter;
        e.* = .{ .arch = arch, .instructions = &.{}, .helpers = j.helpers.allocator() };
        try e.enter();
        j.thunks.enter = try j.place();
        e.len = 0;
        try e.exitCode();
        j.thunks.exit = try j.place();
        e.len = 0;
        try e.fillCode(j.thunks.exit);
        j.thunks.fill = try j.place();
        e.len = 0;
        try e.helpCode(j.thunks.exit);
        j.thunks.help = try j.place();
        j.arch = arch;
    }
    fn decode(j: *const Jit, m: *Memory, arch: Architecture, pc: u64) ?ir.Instruction {
        if (j.stop) |stop| if (pc == stop) return null;
        return @import("cpu.zig").decode(m, arch, pc) catch null;
    }
    // Flags a successor may still read. A few decoded instructions usually prove them dead.
    fn wanted(j: *const Jit, m: *Memory, arch: Architecture, start: u64) u8 {
        var needed: u8 = if (arch == .x86_64) Flag.all else Flag.nzcv;
        var pc = start;
        for (0..6) |_| {
            const i = j.decode(m, arch, pc) orelse break;
            const facts = effect(&i);
            // A read of anything still pending keeps the whole set: precise tracking would need both sets here.
            if (facts.reads & needed != 0 or terminates(i.op)) break;
            needed &= ~facts.kills;
            if (needed == 0) break;
            pc = i.next;
        }
        return needed;
    }
    fn compile(j: *Jit, s: *const State, m: *Memory) !u64 {
        const arch = s.architecture;
        if (j.arch != arch or region_size - j.used < 64 * 1024 or j.index.count() >= 1 << 18) try j.prepare(arch);
        const started = try host.nowNs();
        const key = Key{ .pc = s.pc, .generation = m.code_generation };
        var instructions: [max_block]ir.Instruction = undefined;
        var count: usize = 0;
        var pc = s.pc;
        while (count < max_block) {
            const i = j.decode(m, arch, pc) orelse break;
            if (i.op == .syscall) break;
            instructions[count] = i;
            count += 1;
            pc = i.next;
            if (terminates(i.op)) break;
        }
        m.fault = null;
        if (count == 0) {
            try j.index.put(j.allocator, key, 0);
            return 0;
        }
        const e = j.emitter;
        var fuse = true;
        const entry = while (true) {
            e.len = 0;
            e.stub_count = 0;
            e.native = .none;
            e.unpublished = false;
            e.fuse = fuse;
            e.arch = arch;
            e.helpers = j.helpers.allocator();
            e.instructions = instructions[0..count];
            const last = &instructions[count - 1];
            var live: u8 = 0;
            if (arch != .riscv64) {
                const direct = last.src == .imm and (last.op == .branch or last.op == .call);
                live = if (!terminates(last.op)) j.wanted(m, arch, last.next) else if (direct) j.wanted(m, arch, last.src.imm & last.target_mask) else if (arch == .x86_64) Flag.all else Flag.nzcv;
                if (last.op == .branch and (last.condition != .always or last.lhs != null)) live |= j.wanted(m, arch, last.next);
                m.fault = null;
            }
            var n = count;
            while (n != 0) {
                n -= 1;
                e.live[n] = live;
                const facts = effect(&instructions[n]);
                live = (live & ~facts.kills) | facts.reads;
                if (arch != .x86_64) live &= Flag.nzcv;
            }
            e.block(j.thunks, instructions[count - 1].next) catch |err| switch (err) {
                error.FlagsLost => {
                    if (!fuse) return err;
                    fuse = false;
                    continue;
                },
                error.JitBlockTooLarge => {
                    if (count == 1) return err;
                    count /= 2;
                    continue;
                },
                else => return err,
            };
            break try j.place();
        };
        try j.index.put(j.allocator, key, entry);
        j.compiled += 1;
        j.compile_ns += (try host.nowNs()) - started;
        return entry;
    }
    fn hash(pc: u64) usize {
        return @truncate(pc ^ (pc >> 14));
    }
    // Entry for the current pc, or null while it is cold or cannot be translated.
    fn find(j: *Jit, s: *const State, m: *Memory) !?u64 {
        if (j.index.get(.{ .pc = s.pc, .generation = m.code_generation })) |entry| if (j.arch == s.architecture) return if (entry == 0) null else entry;
        if (j.threshold != 0) {
            const heat = &j.heat[hash(s.pc) % j.heat.len];
            if (heat.* < j.threshold) {
                heat.* += 1;
                return null;
            }
        }
        m.markCode(s.pc, 1024);
        const entry = try j.compile(s, m);
        return if (entry == 0) null else entry;
    }
    fn link(j: *Jit, site: u64, entry: u64) !void {
        const start: usize = @intCast(site - @intFromPtr(j.region));
        const distance = (@as(i64, @bitCast(entry)) - @as(i64, @bitCast(site))) >> 2;
        try j.protect(start, 4, true);
        std.mem.writeInt(u32, j.region[start..][0..4], 0x14000000 | @as(u32, @as(u26, @truncate(@as(u64, @bitCast(distance))))), .little);
        try j.protect(start, 4, false);
        flush(j.region + start, 4);
    }
    /// Runs translated code for at most `remaining` guest instructions. False means the caller must interpret the
    /// instruction at the current pc: it is cold, a system call, or an access that needs the full memory checks.
    pub fn run(j: *Jit, s: *State, m: *Memory, remaining: u64) !bool {
        if (builtin.cpu.arch != .aarch64) return false; // init never succeeds on other hosts.
        if (remaining == 0) return false;
        const context = j.context;
        if (j.generation != m.code_generation) {
            j.generation = m.code_generation;
            j.forget();
        }
        if (j.layout != m.layout) {
            j.layout = m.layout;
            context.entries = @splat(.{});
        }
        context.state = s;
        context.memory = m;
        const start = s.instructions;
        // Far below 2^63, where the sign of the remaining budget is still meaningful.
        const total = @min(remaining, 1 << 40);
        context.budget = total;
        context.storeFlags();
        defer context.loadFlags();
        var site: u64 = 0;
        while (true) {
            const used = j.used;
            const entry = (try j.find(s, m)) orelse return context.budget != total;
            if (j.used < used) site = 0; // The code region was recycled.
            const jump = &context.jumps[jumpIndex(s.architecture, s.pc)];
            jump.* = .{ .pc = s.pc, .code = entry };
            if (site != 0) try j.link(site, entry);
            j.hits += 1;
            const call: *const fn (*anyopaque, *State, u64) callconv(.c) void = @ptrFromInt(j.thunks.enter);
            call(&context.entries, s, entry);
            s.instructions = start + (total - context.budget);
            site = 0;
            switch (@as(Reason, @enumFromInt(context.reason))) {
                .chain => site = context.link,
                .indirect => {},
                .interpret => return context.budget == 0,
                .budget => {
                    // Fewer instructions are left than the next block holds: finish them one at a time.
                    context.loadFlags();
                    defer context.storeFlags();
                    while (s.instructions < start + total) {
                        const i = j.decode(m, s.architecture, s.pc) orelse return true;
                        if (i.op == .syscall) return true;
                        _ = @import("interpreter.zig").executeRef(s, m, &i) catch return false;
                        if (m.code_generation != j.generation) return true;
                    }
                    return true;
                },
            }
            if (context.budget == 0) return true;
            if (m.code_generation != j.generation) return true;
        }
    }
};
test "every flag and register agrees with the interpreter on random blocks" {
    if (builtin.cpu.arch != .aarch64) return error.SkipZigTest;
    const a = std.testing.allocator;
    var random = std.Random.DefaultPrng.init(0x5eed);
    const r = random.random();
    var j = try Jit.init(a);
    defer j.deinit();
    const ops = [_]ir.Op{ .add, .sub, .adc, .sbb, .and_, .or_, .xor, .cmp, .test_, .inc, .dec, .neg, .not_, .shl, .shr, .sar, .imul, .mul, .mov, .movzx, .movsx, .setcc, .cmov, .bit_test, .bit_set, .bit_reset, .bit_complement, .byte_swap, .sign_extend, .exchange, .push, .pop, .push_flags, .xadd, .cmpxchg, .bit_scan_forward, .rol, .rcl, .lea };
    const widths = [_]u7{ 8, 16, 32, 64 };
    for (0..6000) |round| {
        var m = Memory.init(a);
        defer m.deinit();
        var other = Memory.init(a);
        defer other.deinit();
        for ([_]*Memory{ &m, &other }) |memory| {
            try memory.map(0x10000, 8192, .{ .read = true, .write = true });
            try memory.map(0x12000, 4096, .{ .read = true, .write = true }); // A second region, for accesses across the seam.
        }
        var bytes: [64]u8 = undefined;
        r.bytes(&bytes);
        for ([_]u64{ 0x10800, 0x11fe0, 0x10fe0 }) |at| for ([_]*Memory{ &m, &other }) |memory| try memory.write(at, &bytes);
        var expected = State{ .architecture = .x86_64, .pc = 0x1000 };
        for (expected.registers[0..16]) |*reg| reg.* = switch (r.uintLessThan(u8, 4)) {
            0 => r.int(u64),
            1 => @as(u64, 1) << r.int(u6),
            2 => r.uintLessThan(u64, 4) -% 2,
            else => r.int(u8),
        };
        for (expected.vectors[0..4]) |*vector_bytes| r.bytes(vector_bytes);
        expected.registers[4] = 0x10a00;
        expected.registers[5] = switch (r.uintLessThan(u8, 3)) {
            0 => 0x10800,
            1 => 0x11ff9,
            else => 0x10ffb,
        };
        expected.flags = .{ .carry = r.boolean(), .zero = r.boolean(), .sign = r.boolean(), .overflow = r.boolean(), .parity = r.boolean(), .auxiliary = r.boolean() };
        const count = 1 + r.uintLessThan(usize, 8);
        var list: [8]ir.Instruction = undefined;
        for (list[0..count], 0..) |*i, n| {
            const width = widths[r.uintLessThan(usize, 4)];
            const pick = struct {
                fn reg(q: std.Random, w: u7) ir.Operand {
                    // rsp and rbp stay usable addresses.
                    var index = q.uintLessThan(u6, 14);
                    if (index >= 4) index += 2;
                    return .{ .reg = .{ .index = index, .high = w == 8 and index < 4 and q.boolean() } };
                }
                fn memory(q: std.Random) ir.Operand {
                    return .{ .mem = .{ .base = 5, .displacement = q.uintLessThan(u6, 16) } };
                }
            };
            i.* = .{ .op = ops[r.uintLessThan(usize, ops.len)], .width = width, .dst = pick.reg(r, width), .src = if (r.uintLessThan(u8, 3) == 0) ir.imm(r.int(u64) & 0x7f) else pick.reg(r, width), .condition = @enumFromInt(1 + r.uintLessThan(u8, 16)), .pc = 0x1000 + n, .next = 0x1001 + n };
            const memory_operand = r.uintLessThan(u8, 4);
            if (r.uintLessThan(u8, 5) == 0) {
                // A vector operation instead, in one of the shapes the decoder produces.
                const register = struct {
                    fn any(q: std.Random) ir.Operand {
                        return .{ .vector = q.uintLessThan(u5, 4) };
                    }
                }.any;
                const kinds = [_]ir.Op{ .vector_mov, .vector_xor, .vector_and, .vector_and_not, .vector_or, .vector_add, .vector_sub, .vector_compare_equal, .vector_move_scalar, .scalar_to_vector, .vector_to_scalar, .vector_unpack_low, .vector_mask };
                i.* = .{ .op = kinds[r.uintLessThan(usize, kinds.len)], .dst = register(r), .src = register(r), .pc = i.pc, .next = i.next, .vector_element = @as(u4, 1) << r.uintLessThan(u2, 3) };
                switch (i.op) {
                    .vector_move_scalar => i.vector_element = if (r.boolean()) 4 else 8,
                    .scalar_to_vector => {
                        i.width = if (r.boolean()) 32 else 64;
                        i.src = pick.reg(r, 64);
                    },
                    .vector_to_scalar, .vector_mask => {
                        i.width = if (r.boolean()) 32 else 64;
                        i.dst = pick.reg(r, 64);
                    },
                    else => {},
                }
                if (i.src == .vector and i.dst == .vector and memory_operand == 1) i.src = pick.memory(r);
                if ((i.op == .vector_mov or i.op == .vector_move_scalar) and i.src == .vector and memory_operand == 0) i.dst = pick.memory(r);
                if (i.op == .vector_mov and r.boolean()) i.vector_bytes = 8;
                continue;
            }
            switch (i.op) {
                .shl, .shr, .sar, .rol, .rcl => i.src = if (r.boolean()) ir.imm(r.uintLessThan(u64, width)) else ir.reg(1),
                .movzx, .movsx => i.source_width = widths[r.uintLessThan(usize, 4)],
                .setcc => i.width = 8,
                .push => i.width = 64,
                .pop => {
                    i.width = 64;
                    i.dst = pick.reg(r, 64);
                },
                .push_flags => i.width = 64,
                .lea => {
                    i.width = 64;
                    i.dst = pick.reg(r, 64);
                    i.src = .{ .mem = .{ .base = 5, .index = 3, .scale = 2, .displacement = -77 } };
                },
                .cmov, .byte_swap, .bit_scan_forward, .bit_test, .bit_set, .bit_reset, .bit_complement, .exchange, .sign_extend, .xadd, .cmpxchg => {
                    i.width = if (width < 32) 32 else width;
                    i.dst = pick.reg(r, 64);
                    if (i.src == .reg or i.op == .exchange or i.op == .xadd or i.op == .cmpxchg or i.op == .cmov or i.op == .bit_scan_forward) i.src = pick.reg(r, 64);
                },
                .imul, .mul => if (width == 8) {
                    i.width = 64;
                    i.dst = pick.reg(r, 64);
                    i.src = pick.reg(r, 64);
                },
                else => {},
            }
            // High-byte registers exist only for 8-bit operands.
            if (i.width != 8 and i.dst == .reg) i.dst.reg.high = false;
            if ((if (i.source_width == 0) i.width else i.source_width) != 8 and i.src == .reg) i.src.reg.high = false;
            if (memory_operand == 0) switch (i.op) {
                .add, .sub, .and_, .or_, .xor, .cmp, .test_, .inc, .dec, .neg, .not_, .shl, .shr, .sar, .mov, .setcc => i.dst = pick.memory(r),
                else => {},
            } else if (memory_operand == 1) switch (i.op) {
                .add, .sub, .adc, .sbb, .and_, .or_, .xor, .cmp, .test_, .mov, .movzx, .movsx, .cmov, .imul, .mul => i.src = pick.memory(r),
                else => {},
            };
        }
        var actual = expected;
        var executed: usize = 0;
        for (list[0..count]) |*i| {
            _ = try @import("interpreter.zig").executeRef(&expected, &other, i);
            executed += 1;
        }
        if (j.arch == null or region_size - j.used < 1 << 20) try j.prepare(.x86_64);
        const e = j.emitter;
        const entry = for ([_]bool{ true, false }) |fuse| {
            e.len = 0;
            e.stub_count = 0;
            e.native = .none;
            e.unpublished = false;
            e.fuse = fuse;
            e.instructions = list[0..count];
            var live: u8 = Flag.all;
            var n = count;
            while (n != 0) {
                n -= 1;
                e.live[n] = live;
                const facts = effect(&list[n]);
                live = (live & ~facts.kills) | facts.reads;
            }
            e.block(j.thunks, list[count - 1].next) catch |err| if (err == error.FlagsLost) continue else return err;
            break try j.place();
        } else return error.FlagsLost;
        j.context.entries = @splat(.{});
        j.context.state = &actual;
        j.context.memory = &m;
        j.context.budget = 100;
        j.context.storeFlags();
        const call: *const fn (*anyopaque, *State, u64) callconv(.c) void = @ptrFromInt(j.thunks.enter);
        call(&j.context.entries, &actual, entry);
        j.context.loadFlags();
        errdefer std.debug.print("round {d}: {f}\nexpected {any} {any}\nactual   {any} {any}\n", .{ round, std.json.fmt(list[0..count], .{}), expected.flags, expected.registers[0..16], actual.flags, actual.registers[0..16] });
        // An access across two mappings leaves the block, and the caller interprets from there.
        if (j.context.reason == @intFromEnum(Reason.interpret)) for (list[@intCast(actual.pc - 0x1000)..count]) |*i| {
            _ = try @import("interpreter.zig").executeRef(&actual, &m, i);
            j.context.budget -= 1;
        };
        try std.testing.expectEqual(@as(u64, 100 - count), j.context.budget);
        try std.testing.expectEqual(expected.pc, actual.pc);
        try std.testing.expectEqualSlices(u64, expected.registers[0..16], actual.registers[0..16]);
        try std.testing.expectEqual(expected.flags, actual.flags);
        try std.testing.expectEqualDeep(expected.vectors, actual.vectors);
        for ([_]u64{ 0x10000, 0x11000, 0x12000 }) |at| {
            var left: [4096]u8 = undefined;
            var right: [4096]u8 = undefined;
            try other.read(at, &left, .read);
            try m.read(at, &right, .read);
            try std.testing.expectEqualSlices(u8, &left, &right);
        }
    }
}

test "JIT invalidates modified code and enforces execute permission" {
    if (builtin.cpu.arch != .aarch64) return error.SkipZigTest;
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    try m.write(0x1000, &.{ 0x93, 0x00, 0x10, 0x00 });
    var s = State{ .architecture = .riscv64, .pc = 0x1000 };
    var j = try Jit.init(std.testing.allocator);
    defer j.deinit();
    try std.testing.expect(try j.run(&s, &m, 1));
    try std.testing.expectEqual(@as(u64, 1), s.get(1));
    s.pc = 0x1000;
    try m.write(0x1000, &.{ 0x93, 0x00, 0x20, 0x00 });
    try std.testing.expect(try j.run(&s, &m, 1));
    try std.testing.expectEqual(@as(u64, 2), s.get(1));
    try m.protect(0x1000, 4096, .{ .read = true });
    s.pc = 0x1000;
    try std.testing.expect(!try j.run(&s, &m, 1));
}

test "JIT counts mixed RV64C instruction lengths and invalidates changed boundaries" {
    if (builtin.cpu.arch != .aarch64) return error.SkipZigTest;
    var memory = Memory.init(std.testing.allocator);
    defer memory.deinit();
    try memory.map(0x1000, 4096, .{ .read = true, .write = true, .execute = true });
    // C.LI a0,1; C.ADDI a0,1; ADDI a1,a0,3.
    try memory.write(0x1000, &.{ 0x05, 0x45, 0x05, 0x05, 0x93, 0x05, 0x35, 0x00 });
    var jit = try Jit.init(std.testing.allocator);
    defer jit.deinit();
    var state = State{ .architecture = .riscv64, .pc = 0x1000 };
    try std.testing.expect(try jit.run(&state, &memory, 3));
    try std.testing.expectEqual(@as(u64, 2), state.get(10));
    try std.testing.expectEqual(@as(u64, 5), state.get(11));
    try std.testing.expectEqual(@as(u64, 0x1008), state.pc);
    try std.testing.expectEqual(@as(u64, 3), state.instructions);
    state = .{ .architecture = .riscv64, .pc = 0x1000 };
    try std.testing.expect(try jit.run(&state, &memory, 1));
    try std.testing.expectEqual(@as(u64, 0x1002), state.pc);
    try std.testing.expectEqual(@as(u64, 1), state.instructions);
    try memory.writeInt(0x1000, 32, 0x00900513); // ADDI a0,x0,9 replaces two short instructions.
    state = .{ .architecture = .riscv64, .pc = 0x1000 };
    try std.testing.expect(try jit.run(&state, &memory, 1));
    try std.testing.expectEqual(@as(u64, 9), state.get(10));
    try std.testing.expectEqual(@as(u64, 0x1004), state.pc);
    try memory.writeInt(0x1ffe, 16, 1);
    state = .{ .architecture = .riscv64, .pc = 0x1ffe };
    try std.testing.expect(try jit.run(&state, &memory, 2));
    try std.testing.expectEqual(@as(u64, 0x2000), state.pc);
    try std.testing.expectEqual(@as(u64, 1), state.instructions);
    try std.testing.expect(memory.fault == null);
}
