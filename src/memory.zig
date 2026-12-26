const std = @import("std");
pub const Access = enum { read, write, execute };
pub const Permissions = struct {
    read: bool = false,
    write: bool = false,
    execute: bool = false,
    pub fn allows(p: Permissions, a: Access) bool {
        return switch (a) {
            .read => p.read,
            .write => p.write,
            .execute => p.execute,
        };
    }
};
// Guest threads share one host thread, so a plain counter is enough.
var code_generations: u64 = 0;
fn nextCodeGeneration() u64 {
    code_generations += 1;
    return code_generations;
}
pub const Fault = struct { address: u64, size: usize, access: Access };
// Anonymous host pages back owned mappings: the host zero-fills and commits them lazily, so large
// PROT_NONE reservations cost only address space. Splits share one backing through its reference count.
const Backing = struct {
    bytes: []u8,
    references: usize = 1,
    fn create(a: std.mem.Allocator, size: usize) !*Backing {
        const c = @import("host.zig").c;
        const raw = c.mmap(null, size, c.PROT_READ | c.PROT_WRITE, c.MAP_PRIVATE | c.MAP_ANON, -1, 0);
        if (raw == c.MAP_FAILED or raw == null) return error.MemoryLimit;
        errdefer _ = c.munmap(raw, size);
        const backing = try a.create(Backing);
        backing.* = .{ .bytes = @as([*]u8, @ptrCast(raw.?))[0..size] };
        return backing;
    }
    fn release(b: *Backing, a: std.mem.Allocator) void {
        b.references -= 1;
        if (b.references != 0) return;
        _ = @import("host.zig").c.munmap(b.bytes.ptr, b.bytes.len);
        a.destroy(b);
    }
};
// Only accessible memory counts toward the guest limit; PROT_NONE reservations are free.
fn charge(p: Permissions, size: usize) usize {
    return if (p.read or p.write or p.execute) size else 0;
}
pub const Dirty = struct { pages: *std.AutoHashMapUnmanaged(u64, void), offset: u64 = 0 };
const Region = struct {
    address: u64,
    data: []u8,
    permissions: Permissions,
    maximum: Permissions = .{ .read = true, .write = true, .execute = true },
    file_end: ?u64 = null,
    owned: bool = true,
    copy: bool = false,
    dirty: ?Dirty = null,
    // Owned host pages; null for allocator-owned (detached copy-on-write) pages and borrowed views.
    backing: ?*Backing = null,
    // False until a guest or loader write: untouched owned bytes are known to be zero.
    touched: bool = false,
    fn release(r: Region, allocator: std.mem.Allocator) void {
        if (!r.owned) return;
        if (r.backing) |b| b.release(allocator) else allocator.free(r.data);
    }
    fn slice(r: Region, allocator: std.mem.Allocator, start: usize, end: usize) !Region {
        var result = r;
        result.address += start;
        result.data = if (r.owned and r.backing == null) try allocator.dupe(u8, r.data[start..end]) else r.data[start..end];
        if (r.backing) |b| b.references += 1;
        if (result.dirty) |*dirty| dirty.offset += start;
        return result;
    }
};
pub const Memory = struct {
    pub const Budget = struct { limit: usize, used: usize = 0 };
    allocator: std.mem.Allocator,
    regions: std.ArrayList(Region) = .empty,
    used: usize = 0,
    generation: u64 = 0,
    // Changes only when executable bytes may change or stop being executable; decoded and JIT code key on it.
    // Cached code only exists for memory that was executable when decoded, so adding executable memory needs no bump.
    // Values are unique across all guest memories (a fork child shares its parent's identical code until either changes),
    // so caches stay valid across guest process switches.
    code_generation: u64 = 0,
    writes: u64 = 0,
    // Changes whenever a guest address may start to mean other host bytes or permissions; unique across guest memories.
    layout: u64 = 0,
    // Pages (hashed) with decoded or translated code. Writing executable bytes elsewhere cannot make cached code stale.
    code_pages: [1024]u64 = @splat(0),
    // After a fork both memories use one code generation, so either one's cached code may cover a page the other never marked.
    shares_code: bool = false,
    limit: usize = 256 * 1024 * 1024,
    budget: ?*Budget = null,
    fault: ?Fault = null,
    // Direct-mapped by 64 KiB block; entries are hints, always verified by containment.
    region_hints: [64]u16 = @splat(0),
    pub const page_size = 4096;
    pub fn init(a: std.mem.Allocator) Memory {
        return .{ .allocator = a, .code_generation = nextCodeGeneration(), .layout = nextCodeGeneration() };
    }
    fn changed(m: *Memory) void {
        m.generation +%= 1;
        m.layout = nextCodeGeneration();
    }
    fn newCode(m: *Memory) void {
        m.code_generation = nextCodeGeneration();
        m.code_pages = @splat(0);
        m.shares_code = false;
    }
    pub fn markCode(m: *Memory, address: u64, size: u64) void {
        var page = address / page_size;
        while (page <= (address + size - 1) / page_size) : (page += 1) m.code_pages[@intCast(page / 64 % 1024)] |= @as(u64, 1) << @as(u6, @truncate(page));
    }
    fn holdsCode(m: *const Memory, address: u64, size: usize) bool {
        if (m.shares_code) return true;
        var page = address / page_size;
        while (page <= (address + size - 1) / page_size) : (page += 1) if (m.code_pages[@intCast(page / 64 % 1024)] >> @as(u6, @truncate(page)) & 1 != 0) return true;
        return false;
    }
    /// Host bytes for a plain access: `addend` turns the guest address into a host address, and `page` says whether that
    /// holds for the whole guest page until `layout` changes. Null sends the access through the checked path.
    pub fn direct(m: *Memory, address: u64, size: usize, access: Access) ?struct { addend: u64, page: bool } {
        const r = m.region(address) orelse return null;
        if (size > r.data.len - @as(usize, @intCast(address - r.address)) or !r.permissions.allows(access)) return null;
        if (r.file_end) |end| if (address + size > end) return null;
        if (access == .write) {
            if (!r.owned or r.copy or r.dirty != null or r.permissions.execute) return null;
            r.touched = true;
        }
        return .{ .addend = @intFromPtr(r.data.ptr) -% r.address, .page = if (r.file_end) |end| (address | (page_size - 1)) < end else true };
    }
    pub fn deinit(m: *Memory) void {
        for (m.regions.items) |r| r.release(m.allocator);
        m.regions.deinit(m.allocator);
        m.resizeBudget(m.used, 0);
    }
    fn checkBudget(m: *const Memory, removed: usize, added: usize) !void {
        if (m.budget) |b| if (added > b.limit - (b.used - removed)) return error.MemoryLimit;
    }
    fn resizeBudget(m: *Memory, removed: usize, added: usize) void {
        if (m.budget) |b| b.used = b.used - removed + added;
    }
    pub fn replaceAll(m: *Memory, next: *Memory) !void {
        if (m == next or next.budget != null) return error.InvalidMapping;
        if (next.used > m.limit) return error.MemoryLimit;
        try m.checkBudget(m.used, next.used);
        const budget = m.budget;
        const limit = m.limit;
        const generation = m.generation;
        const writes = m.writes;
        m.deinit();
        m.* = next.*;
        m.budget = budget;
        m.limit = limit;
        m.resizeBudget(0, m.used);
        m.generation = generation +% 1;
        m.layout = nextCodeGeneration();
        m.newCode();
        m.writes = writes +% 1;
        next.* = Memory.init(next.allocator);
    }
    pub fn fork(m: *Memory, a: std.mem.Allocator) !Memory {
        try m.checkBudget(0, m.used);
        for (m.regions.items) |r| if (!r.owned) return error.SharedMemoryForkUnsupported;
        // ponytail: eager private copies; add refcounted COW only for a measured fork workload.
        var child = Memory.init(a);
        errdefer child.deinit();
        child.limit = m.limit;
        child.generation = m.generation;
        child.code_generation = m.code_generation;
        child.writes = m.writes;
        child.shares_code = true;
        m.shares_code = true;
        try child.regions.ensureTotalCapacity(a, m.regions.items.len);
        for (m.regions.items) |r| {
            var copy = r;
            const backing = try Backing.create(a, r.data.len);
            if (r.touched or r.backing == null) @memcpy(backing.bytes, r.data);
            copy.data = backing.bytes;
            copy.backing = backing;
            copy.touched = r.touched or r.backing == null;
            child.regions.appendAssumeCapacity(copy);
        }
        child.used = m.used;
        child.budget = m.budget;
        child.resizeBudget(0, child.used);
        return child;
    }
    pub fn map(m: *Memory, address: u64, size: usize, permissions: Permissions) !void {
        return m.mapWithMaximum(address, size, permissions, .{ .read = true, .write = true, .execute = true });
    }
    pub fn mapWithMaximum(m: *Memory, address: u64, size: usize, permissions: Permissions, maximum: Permissions) !void {
        if (!subset(permissions, maximum)) return error.ProtectionLimit;
        const end = try mappingEnd(address, size);
        const charged = charge(permissions, size);
        if (charged > m.limit - m.used or m.regions.items.len >= 1024) return error.MemoryLimit;
        try m.checkBudget(0, charged);
        for (m.regions.items) |r| if (address < r.address + r.data.len and r.address < end) return error.OverlappingMapping;
        const backing = try Backing.create(m.allocator, size);
        errdefer backing.release(m.allocator);
        try m.regions.append(m.allocator, .{ .address = address, .data = backing.bytes, .permissions = permissions, .maximum = maximum, .backing = backing });
        m.used += charged;
        m.resizeBudget(0, charged);
        m.changed();
    }
    // The caller retains backing ownership until this complete view is unmapped.
    pub fn borrow(m: *Memory, address: u64, data: []u8, permissions: Permissions, copy: bool, dirty: ?Dirty) !void {
        _ = try mappingEnd(address, data.len);
        const charged = charge(permissions, data.len);
        if (charged > m.limit - m.used or m.regions.items.len >= 1024) return error.MemoryLimit;
        try m.checkBudget(0, charged);
        if (!m.available(address, data.len)) return error.OverlappingMapping;
        try m.regions.append(m.allocator, .{ .address = address, .data = data, .permissions = permissions, .maximum = permissions, .owned = false, .copy = copy, .dirty = dirty, .touched = true });
        m.used += charged;
        m.resizeBudget(0, charged);
        m.changed();
    }
    pub fn available(m: *Memory, address: u64, size: usize) bool {
        const end = mappingEnd(address, size) catch return false;
        for (m.regions.items) |r| if (address < r.address + r.data.len and r.address < end) return false;
        return true;
    }
    pub fn findFree(m: *Memory, start: u64, size: usize) !u64 {
        var address = start;
        while (true) {
            const end = try mappingEnd(address, size);
            for (m.regions.items) |r| {
                if (address < r.address + r.data.len and r.address < end) {
                    address = r.address + r.data.len;
                    break;
                }
            } else return address;
        }
    }
    // Allocate all replacement pages and surviving tails before changing a mapping.
    pub fn replace(m: *Memory, address: u64, size: usize, permissions: Permissions) !void {
        const end = try mappingEnd(address, size);
        const code = m.touchesCode(address, end);
        var used = m.used;
        var count: usize = 1;
        for (m.regions.items) |r| {
            const r_end = r.address + r.data.len;
            if (address < r_end and r.address < end) {
                used -= charge(r.permissions, @intCast(@min(end, r_end) - @max(address, r.address)));
                count += @intFromBool(r.address < address) + @as(usize, @intFromBool(r_end > end));
            } else count += 1;
        }
        const charged = charge(permissions, size);
        if (charged > m.limit - used or count > 1024) return error.MemoryLimit;
        try m.checkBudget(m.used - used, charged);
        const backing = try Backing.create(m.allocator, size);
        errdefer backing.release(m.allocator);
        var next: std.ArrayList(Region) = .empty;
        errdefer next.deinit(m.allocator);
        try next.ensureTotalCapacity(m.allocator, count);
        var tails: [2]Region = undefined;
        var tail_count: usize = 0;
        errdefer for (tails[0..tail_count]) |tail| tail.release(m.allocator);
        for (m.regions.items) |r| {
            const r_end = r.address + r.data.len;
            if (address >= r_end or r.address >= end) {
                next.appendAssumeCapacity(r);
                continue;
            }
            if (r.address < address) {
                const tail = try r.slice(m.allocator, 0, @intCast(address - r.address));
                tails[tail_count] = tail;
                tail_count += 1;
                next.appendAssumeCapacity(tail);
            }
            if (r_end > end) {
                const tail = try r.slice(m.allocator, @intCast(end - r.address), r.data.len);
                tails[tail_count] = tail;
                tail_count += 1;
                next.appendAssumeCapacity(tail);
            }
        }
        next.appendAssumeCapacity(.{ .address = address, .data = backing.bytes, .permissions = permissions, .backing = backing });
        for (m.regions.items) |r| if (address < r.address + r.data.len and r.address < end) r.release(m.allocator);
        m.regions.deinit(m.allocator);
        m.regions = next;
        m.resizeBudget(m.used - used, charged);
        m.used = used + charged;
        m.changed();
        if (code) m.newCode();
    }
    pub fn fileEnd(m: *Memory, address: u64, valid_size: usize) void {
        m.region(address).?.file_end = address + valid_size;
        m.layout = nextCodeGeneration();
    }
    fn region(m: *Memory, address: u64) ?*Region {
        // shortcut: hinted lookup plus linear search capped at 1024 mappings; use a page table when profiling warrants it.
        const items = m.regions.items;
        const hint = &m.region_hints[@intCast((address >> 16) & 63)];
        if (hint.* < items.len) {
            const r = &items[hint.*];
            if (address >= r.address and address - r.address < r.data.len) return r;
        }
        for (items, 0..) |*r, i| if (address >= r.address and address - r.address < r.data.len) {
            hint.* = @intCast(i);
            return r;
        };
        return null;
    }
    // Fast path: the whole range lies in one mapped, permitted region without a file end.
    fn within(m: *Memory, address: u64, size: usize, access: Access) ?*Region {
        const r = m.region(address) orelse return null;
        const offset = address - r.address;
        if (size > r.data.len - offset or !r.permissions.allows(access) or r.file_end != null) return null;
        return r;
    }
    pub fn check(m: *Memory, address: u64, size: usize, access: Access) !void {
        if (m.within(address, size, access) != null) {
            m.fault = null;
            return;
        }
        m.fault = .{ .address = address, .size = size, .access = access };
        _ = std.math.add(u64, address, size) catch return error.AddressOverflow;
        var done: usize = 0;
        while (done < size) {
            const r = m.region(address + done) orelse return error.UnmappedMemory;
            if (!r.permissions.allows(access)) return error.PermissionDenied;
            const n = @min(size - done, r.data.len - @as(usize, @intCast(address + done - r.address)));
            if (r.file_end) |end| if (address + done >= end or n > end - (address + done)) return error.BusError;
            done += n;
        }
        m.fault = null;
    }
    pub fn read(m: *Memory, address: u64, out: []u8, access: Access) !void {
        if (m.within(address, out.len, access)) |r| {
            const offset: usize = @intCast(address - r.address);
            @memcpy(out, r.data[offset..][0..out.len]);
            m.fault = null;
            return;
        }
        try m.check(address, out.len, access);
        var done: usize = 0;
        while (done < out.len) {
            const r = m.region(address + done).?;
            const off: usize = @intCast(address + done - r.address);
            const n = @min(out.len - done, r.data.len - off);
            @memcpy(out[done..][0..n], r.data[off..][0..n]);
            done += n;
        }
    }
    pub fn write(m: *Memory, address: u64, data: []const u8) !void {
        try m.check(address, data.len, .write);
        try m.initialize(address, data);
    }
    // Reserve COW pages and dirty bookkeeping before publishing separate guest outputs.
    pub fn prepareWrite(m: *Memory, address: u64, size: usize) !void {
        try m.check(address, size, .write);
        try m.prepare(address, size);
    }
    // Loader-only initialization: mapped pages may already be RX or read-only.
    pub fn initialize(m: *Memory, address: u64, data: []const u8) !void {
        try m.prepare(address, data.len);
        var done: usize = 0;
        while (done < data.len) {
            const r = m.region(address + done) orelse return error.UnmappedMemory;
            const off: usize = @intCast(address + done - r.address);
            const n = @min(data.len - done, r.data.len - off);
            if (r.permissions.execute or !r.owned) { // Shared aliases may contain executable guest code.
                m.generation +%= 1;
                if (!r.owned or m.holdsCode(address + done, n)) m.newCode();
            }
            m.writes +%= 1;
            r.touched = true;
            @memcpy(r.data[off..][0..n], data[done..][0..n]);
            done += n;
        }
    }
    fn prepare(m: *Memory, address: u64, size: usize) !void {
        _ = std.math.add(u64, address, size) catch return error.AddressOverflow;
        // Detach only written guest pages, independently of the host's larger page size.
        var prepared: usize = 0;
        while (prepared < size) {
            const r = m.region(address + prepared) orelse return error.UnmappedMemory;
            if (r.copy) {
                const page = std.mem.alignBackward(u64, address + prepared, page_size);
                const bytes = try m.allocator.dupe(u8, r.data[@intCast(page - r.address)..][0..page_size]);
                errdefer m.allocator.free(bytes);
                const extra = @as(usize, @intFromBool(page > r.address)) + @as(usize, @intFromBool(page + page_size < r.address + r.data.len));
                if (m.regions.items.len + extra > 1024) return error.MemoryLimit;
                try m.regions.ensureUnusedCapacity(m.allocator, extra);
                try m.split(page);
                try m.split(page + page_size);
                const detached = m.region(page).?;
                detached.data = bytes;
                detached.owned = true;
                detached.copy = false;
                detached.dirty = null;
                detached.backing = null;
                detached.touched = true;
                m.layout = nextCodeGeneration(); // The page now lives in private bytes.
                continue;
            }
            const off: usize = @intCast(address + prepared - r.address);
            const n = @min(size - prepared, r.data.len - off);
            if (r.dirty) |dirty| {
                var page = (dirty.offset + off) / page_size;
                const end = (dirty.offset + off + n - 1) / page_size + 1;
                while (page < end) : (page += 1) try dirty.pages.put(m.allocator, page, {});
            }
            prepared += n;
        }
    }
    pub fn readInt(m: *Memory, address: u64, width: u7, access: Access) !u64 {
        var buf: [8]u8 = @splat(0);
        try m.read(address, buf[0 .. width / 8], access);
        return std.mem.readInt(u64, &buf, .little);
    }
    pub fn writeInt(m: *Memory, address: u64, width: u7, value: u64) !void {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, value, .little);
        try m.write(address, buf[0 .. width / 8]);
    }
    pub fn cstring(m: *Memory, a: std.mem.Allocator, address: u64, limit: usize) ![:0]u8 {
        var bytes: std.ArrayList(u8) = .empty;
        defer bytes.deinit(a);
        for (0..limit) |i| {
            const v: u8 = @intCast(try m.readInt(std.math.add(u64, address, i) catch return error.AddressOverflow, 8, .read));
            if (v == 0) return try a.dupeZ(u8, bytes.items);
            try bytes.append(a, v);
        }
        return error.StringTooLong;
    }
    fn split(m: *Memory, address: u64) !void {
        for (m.regions.items, 0..) |r, i| {
            if (address <= r.address or address >= r.address + r.data.len) continue;
            if (m.regions.items.len >= 1024) return error.MemoryLimit;
            const off: usize = @intCast(address - r.address);
            const left = try r.slice(m.allocator, 0, off);
            errdefer left.release(m.allocator);
            const right = try r.slice(m.allocator, off, r.data.len);
            errdefer right.release(m.allocator);
            try m.regions.append(m.allocator, right);
            r.release(m.allocator);
            m.regions.items[i] = left;
            return;
        }
    }
    fn rangeEnd(address: u64, size: usize) !u64 {
        if (address % page_size != 0 or size == 0 or size % page_size != 0) return error.InvalidMapping;
        return std.math.add(u64, address, size) catch error.AddressOverflow;
    }
    fn mappingEnd(address: u64, size: usize) !u64 {
        const end = try rangeEnd(address, size);
        if (address < page_size or end > 0x800000000000) return error.InvalidMapping;
        return end;
    }
    pub fn protect(m: *Memory, address: u64, size: usize, p: Permissions) !void {
        const end = try rangeEnd(address, size);
        var cursor = address;
        var released: usize = 0;
        var added: usize = 0;
        while (cursor < end) {
            const r = m.region(cursor) orelse return error.UnmappedMemory;
            if (!subset(p, r.maximum)) return error.ProtectionLimit;
            const next = @min(end, r.address + r.data.len);
            released += charge(r.permissions, @intCast(next - cursor));
            added += charge(p, @intCast(next - cursor));
            cursor = next;
        }
        // Committing a reservation (PROT_NONE to accessible) is where the guest memory limit applies.
        if (added > m.limit - (m.used - released)) return error.MemoryLimit;
        try m.checkBudget(released, added);
        m.changed();
        if (m.touchesCode(address, end)) m.newCode();
        try m.split(address);
        try m.split(end);
        for (m.regions.items) |*r| if (r.address >= address and r.address < end) {
            r.permissions = p;
        };
        m.used = m.used - released + added;
        m.resizeBudget(released, added);
    }
    fn touchesCode(m: *Memory, address: u64, end: u64) bool {
        for (m.regions.items) |r| if (r.permissions.execute and address < r.address + r.data.len and r.address < end) return true;
        return false;
    }
    fn subset(p: Permissions, maximum: Permissions) bool {
        return (!p.read or maximum.read) and (!p.write or maximum.write) and (!p.execute or maximum.execute);
    }
    pub fn unmap(m: *Memory, address: u64, size: usize) !void {
        const end = try rangeEnd(address, size);
        m.changed();
        if (m.touchesCode(address, end)) m.newCode();
        try m.split(address);
        try m.split(end);
        var i: usize = 0;
        while (i < m.regions.items.len) {
            const r = m.regions.items[i];
            if (r.address >= address and r.address < end) {
                m.used -= charge(r.permissions, r.data.len);
                m.resizeBudget(charge(r.permissions, r.data.len), 0);
                r.release(m.allocator);
                _ = m.regions.swapRemove(i);
            } else i += 1;
        }
    }
    // MADV_DONTNEED: later reads of these guest pages see zeros. Whole host pages are replaced with fresh zero
    // pages so freed memory is not committed again; only the unaligned edges are cleared byte by byte.
    // True when every page of the range is mapped, whatever its permissions.
    pub fn mapped(m: *Memory, address: u64, size: usize) bool {
        const end = rangeEnd(address, size) catch return false;
        var cursor = address;
        while (cursor < end) {
            const r = m.region(cursor) orelse return false;
            cursor = @min(end, r.address + r.data.len);
        }
        return true;
    }
    pub fn discard(m: *Memory, address: u64, size: usize) !void {
        const end = try rangeEnd(address, size);
        if (!m.mapped(address, size)) return error.UnmappedMemory;
        const c = @import("host.zig").c;
        const host_page: usize = @intCast(c.getpagesize());
        for (m.regions.items) |*r| {
            const first = @max(address, r.address);
            const last = @min(end, r.address + r.data.len);
            if (first >= last) continue;
            const bytes = r.data[@intCast(first - r.address)..@intCast(last - r.address)];
            if (r.permissions.execute or !r.owned) m.newCode();
            m.changed();
            m.writes +%= 1;
            const start = std.mem.alignForward(usize, @intFromPtr(bytes.ptr), host_page);
            const stop = std.mem.alignBackward(usize, @intFromPtr(bytes.ptr) + bytes.len, host_page);
            if (r.backing != null and stop > start) {
                const fresh = c.mmap(@ptrFromInt(start), stop - start, c.PROT_READ | c.PROT_WRITE, c.MAP_PRIVATE | c.MAP_ANON | c.MAP_FIXED, -1, 0);
                if (fresh == c.MAP_FAILED) return error.MemoryLimit;
                @memset(bytes[0 .. start - @intFromPtr(bytes.ptr)], 0);
                @memset(bytes[stop - @intFromPtr(bytes.ptr) ..], 0);
            } else @memset(bytes, 0);
        }
    }
    // Linux mremap inside one owned mapping: shrink, grow in place at the mapping end, or move to `destination`.
    pub fn remap(m: *Memory, address: u64, old_size: usize, new_size: usize, destination: ?u64) !u64 {
        const r = m.region(address) orelse return error.UnmappedMemory;
        const offset: usize = @intCast(address - r.address);
        if (!r.owned or old_size > r.data.len - offset) return error.InvalidMapping;
        _ = try mappingEnd(address, new_size);
        if (new_size <= old_size) {
            if (new_size < old_size) try m.unmap(address + new_size, old_size - new_size);
            return address;
        }
        const extra = new_size - old_size;
        const charged = charge(r.permissions, extra);
        if (charged > m.limit - m.used) return error.MemoryLimit;
        if (offset + old_size == r.data.len and m.available(address + old_size, extra)) {
            try m.checkBudget(0, charged);
            const grown = try Backing.create(m.allocator, r.data.len + extra);
            if (r.touched or r.backing == null) @memcpy(grown.bytes[0..r.data.len], r.data);
            r.touched = r.touched or r.backing == null;
            r.release(m.allocator);
            r.data = grown.bytes;
            r.backing = grown;
            m.used += charged;
            m.resizeBudget(0, charged);
            m.changed();
            if (r.permissions.execute) m.newCode();
            return address;
        }
        const target = destination orelse return error.OutOfMemory;
        const permissions = r.permissions;
        try m.mapWithMaximum(target, new_size, permissions, r.maximum);
        errdefer m.unmap(target, new_size) catch {};
        const source = m.region(address).?;
        const moved = m.region(target).?;
        @memcpy(moved.data[0..old_size], source.data[@intCast(address - source.address)..][0..old_size]);
        moved.touched = true;
        try m.unmap(address, old_size);
        return target;
    }
};
test "remap shrinks, grows in place and moves owned bytes" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x10000, 8192, .{ .read = true, .write = true });
    try m.write(0x10000, "abc");
    try std.testing.expectEqual(@as(u64, 0x10000), try m.remap(0x10000, 8192, 4096, null));
    try std.testing.expect(m.available(0x11000, 4096));
    try std.testing.expectEqual(@as(u64, 0x10000), try m.remap(0x10000, 4096, 12288, null));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x12ff8, 64, .read));
    try m.map(0x13000, 4096, .{ .read = true });
    try std.testing.expectError(error.OutOfMemory, m.remap(0x10000, 12288, 16384, null));
    try std.testing.expectEqual(@as(u64, 0x20000), try m.remap(0x10000, 12288, 16384, 0x20000));
    try std.testing.expect(m.available(0x10000, 12288));
    var bytes: [3]u8 = undefined;
    try m.read(0x20000, &bytes, .read);
    try std.testing.expectEqualStrings("abc", &bytes);
    try std.testing.expectEqual(@as(usize, 16384 + 4096), m.used);
    try std.testing.expectError(error.UnmappedMemory, m.remap(0x50000, 4096, 8192, 0x60000));
}
test "fork owns independent bytes and metadata, with atomic failure and a shared budget" {
    const a = std.testing.allocator;
    var budget = Memory.Budget{ .limit = 32768 };
    var parent = Memory.init(a);
    parent.budget = &budget;
    defer parent.deinit();
    try parent.mapWithMaximum(0x1000, 8192, .{ .read = true, .write = true }, .{ .read = true, .write = true });
    try parent.writeInt(0x1ffc, 64, 0x1122334455667788);
    try parent.protect(0x2000, 4096, .{ .read = true });
    parent.fileEnd(0x2000, 64);
    const generation = parent.generation;
    const writes = parent.writes;
    for (0..parent.regions.items.len + 1) |index| {
        var failing = std.testing.FailingAllocator.init(a, .{ .fail_index = index });
        try std.testing.expectError(error.OutOfMemory, parent.fork(failing.allocator()));
        try std.testing.expectEqual(@as(usize, 8192), budget.used);
        try std.testing.expectEqual(generation, parent.generation);
        try std.testing.expectEqual(writes, parent.writes);
        try std.testing.expectEqual(@as(u64, 0x1122334455667788), try parent.readInt(0x1ffc, 64, .read));
    }
    var child = try parent.fork(a);
    defer child.deinit();
    try std.testing.expectEqual(@as(usize, 16384), budget.used);
    try child.writeInt(0x1000, 64, 42);
    try std.testing.expectEqual(@as(u64, 0), try parent.readInt(0x1000, 64, .read));
    try parent.writeInt(0x1008, 64, 99);
    try std.testing.expectEqual(@as(u64, 0), try child.readInt(0x1008, 64, .read));
    try std.testing.expectError(error.PermissionDenied, child.writeInt(0x2000, 8, 1));
    try std.testing.expectError(error.ProtectionLimit, child.protect(0x2000, 4096, .{ .execute = true }));
    try std.testing.expectError(error.BusError, child.readInt(0x2040, 8, .read));
    try child.unmap(0x2000, 4096);
    try std.testing.expectEqual(@as(usize, 12288), budget.used);
    try std.testing.expectEqual(@as(u64, 0x11223344), try parent.readInt(0x2000, 32, .read));
    try child.replace(0x1000, 8192, .{ .read = true, .write = true });
    try std.testing.expectEqual(@as(usize, 16384), budget.used);
    budget.limit = budget.used;
    try std.testing.expectError(error.MemoryLimit, parent.fork(a));
    try std.testing.expectError(error.MemoryLimit, child.map(0x10000, 4096, .{ .read = true }));
    try std.testing.expectError(error.MemoryLimit, child.replace(0x1000, 12288, .{ .read = true }));
    try std.testing.expectEqual(@as(usize, 16384), budget.used);
    try std.testing.expectEqual(@as(u64, 0), try child.readInt(0x1000, 64, .read));
}

test "shared views retain aliases through splits and copy only written guest pages" {
    const allocator = std.testing.allocator;
    const backing = try allocator.alloc(u8, 8192);
    defer allocator.free(backing);
    @memset(backing, 0);
    var dirty: std.AutoHashMapUnmanaged(u64, void) = .empty;
    defer dirty.deinit(allocator);
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.borrow(0x10000, backing, .{ .read = true, .write = true }, false, .{ .pages = &dirty, .offset = 65536 });
    try m.borrow(0x20000, backing, .{ .read = true }, false, null);
    try m.borrow(0x30000, backing, .{ .read = true, .write = true }, true, null);
    try m.protect(0x11000, 4096, .{ .read = true });
    const generation = m.generation;
    try m.writeInt(0x10001, 8, 11);
    try std.testing.expect(m.generation > generation and dirty.contains(16));
    try std.testing.expectEqual(@as(u64, 11), try m.readInt(0x20001, 8, .read));
    try m.writeInt(0x30002, 8, 22);
    try m.writeInt(0x10001, 8, 33);
    try std.testing.expectEqual(@as(u64, 11), try m.readInt(0x30001, 8, .read));
    try std.testing.expectEqual(@as(u8, 0), backing[2]);
    backing[4097] = 44;
    try std.testing.expectEqual(@as(u64, 44), try m.readInt(0x31001, 8, .read));
    try std.testing.expectError(error.PermissionDenied, m.writeInt(0x21001, 8, 1));
    try std.testing.expectError(error.ProtectionLimit, m.protect(0x20000, 4096, .{ .execute = true }));
    try m.replace(0x10000, 4096, .{ .read = true, .write = true });
    try std.testing.expectEqual(@as(u64, 44), try m.readInt(0x11001, 8, .read));
    try m.unmap(0x10000, 8192);
    try std.testing.expectEqual(@as(u64, 33), try m.readInt(0x20001, 8, .read));
    try std.testing.expectEqual(@as(usize, 1), dirty.count());
}
test "guest isolation, BSS, permissions, split protection and unmap" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 8192, .{ .read = true, .write = true });
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1000, 64, .read));
    try m.writeInt(0x1ffc, 64, 0x1234);
    try std.testing.expectEqual(@as(u64, 0x1234), try m.readInt(0x1ffc, 64, .read));
    try std.testing.expectError(error.PermissionDenied, m.readInt(0x1000, 8, .execute));
    try m.protect(0x2000, 4096, .{ .read = true });
    try std.testing.expectError(error.PermissionDenied, m.writeInt(0x1ffc, 64, 0xffff));
    try std.testing.expectEqual(@as(u64, 0x1234), try m.readInt(0x1ffc, 64, .read));
    try m.unmap(0x1000, 4096);
    try std.testing.expectError(error.UnmappedMemory, m.readInt(0x1000, 8, .read));
    try std.testing.expectError(error.AddressOverflow, m.readInt(std.math.maxInt(u64), 64, .read));
    try std.testing.expectError(error.OverlappingMapping, m.map(0x2000, 4096, .{}));
}
test "maximum protection survives region splits and fixed replacement tails" {
    var memory = Memory.init(std.testing.allocator);
    defer memory.deinit();
    try memory.mapWithMaximum(0x1000, 12288, .{ .read = true, .execute = true }, .{ .read = true, .execute = true });
    try memory.protect(0x2000, 4096, .{ .read = true });
    try std.testing.expectError(error.ProtectionLimit, memory.protect(0x2000, 4096, .{ .write = true }));
    try memory.replace(0x1000, 4096, .{ .read = true, .write = true });
    try std.testing.expectError(error.ProtectionLimit, memory.protect(0x3000, 4096, .{ .write = true }));
    try memory.protect(0x2000, 4096, .{ .read = true, .execute = true });
    try std.testing.expectError(error.PermissionDenied, memory.writeInt(0x2000, 8, 1));
}
test "fixed replacement preserves both tails, invalidates code and leaves failed mappings intact" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, replacementAllocationCheck, .{});
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 12288, .{ .read = true, .write = true, .execute = true });
    try m.writeInt(0x1000, 64, 11);
    try m.writeInt(0x3000, 64, 33);
    const generation = m.generation;
    try m.replace(0x2000, 4096, .{ .read = true });
    try std.testing.expect(m.generation > generation);
    try std.testing.expectEqual(@as(u64, 11), try m.readInt(0x1000, 64, .read));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x2000, 64, .read));
    try std.testing.expectEqual(@as(u64, 33), try m.readInt(0x3000, 64, .read));
    try std.testing.expectError(error.PermissionDenied, m.writeInt(0x2000, 64, 1));
    m.limit = m.used;
    try std.testing.expectError(error.MemoryLimit, m.replace(0x1000, 16384, .{ .read = true }));
    try std.testing.expectEqual(@as(u64, 11), try m.readInt(0x1000, 64, .read));
    try std.testing.expectEqual(@as(u64, 0x4000), try m.findFree(0x1000, 4096));
}
fn replacementAllocationCheck(a: std.mem.Allocator) !void {
    var m = Memory.init(a);
    defer m.deinit();
    try m.map(0x1000, 12288, .{ .read = true, .write = true });
    try m.writeInt(0x2000, 64, 22);
    m.replace(0x2000, 4096, .{ .read = true }) catch |err| {
        try std.testing.expectEqual(@as(u64, 22), try m.readInt(0x2000, 64, .read));
        try std.testing.expectEqual(@as(usize, 12288), m.used);
        return err;
    };
}
test "whole pages beyond file EOF remain faults across permission changes and splits" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 12288, .{ .read = true, .write = true });
    m.fileEnd(0x1000, 4096);
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1fff, 8, .read));
    try std.testing.expectError(error.BusError, m.readInt(0x2000, 8, .read));
    try m.protect(0x2000, 4096, .{ .read = true });
    try std.testing.expectError(error.BusError, m.readInt(0x2000, 8, .read));
    try m.replace(0x2000, 4096, .{ .read = true });
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x2000, 8, .read));
    try std.testing.expectError(error.BusError, m.readInt(0x3000, 8, .read));
}

test "whole image replacement accounts for released memory and preserves both images on failure" {
    const a = std.testing.allocator;
    var budget = Memory.Budget{ .limit = 8192, .used = 4096 }; // Another process retains one page.
    var old = Memory.init(a);
    defer old.deinit();
    old.budget = &budget;
    old.limit = 8192;
    try old.map(0x1000, 4096, .{ .read = true, .write = true });
    try old.writeInt(0x1000, 64, 42);
    var next = Memory.init(a);
    defer next.deinit();
    try next.map(0x2000, 8192, .{ .read = true, .write = true });
    try next.writeInt(0x2000, 64, 99);
    try std.testing.expectError(error.MemoryLimit, old.replaceAll(&next));
    try std.testing.expectEqual(@as(usize, 8192), budget.used);
    try std.testing.expectEqual(@as(u64, 42), try old.readInt(0x1000, 64, .read));
    try std.testing.expectEqual(@as(u64, 99), try next.readInt(0x2000, 64, .read));
    try next.unmap(0x3000, 4096);
    const generation = old.generation;
    try old.replaceAll(&next);
    try std.testing.expectEqual(@as(usize, 8192), budget.used);
    try std.testing.expectEqual(@as(usize, 0), next.used);
    try std.testing.expectEqual(generation +% 1, old.generation);
    try std.testing.expectEqual(@as(u64, 99), try old.readInt(0x2000, 64, .read));
    try std.testing.expectError(error.UnmappedMemory, old.readInt(0x1000, 64, .read));
    try std.testing.expectError(error.InvalidMapping, old.replaceAll(&old));
}
test "PROT_NONE reservations are free, committing them is limited, and fork keeps untouched pages zero" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    m.limit = 64 * 1024;
    // A 1 GiB reservation costs host address space only.
    try m.map(0x100000000, 1 << 30, .{});
    try std.testing.expectEqual(@as(usize, 0), m.used);
    try std.testing.expectError(error.PermissionDenied, m.readInt(0x100000000, 64, .read));
    try m.protect(0x100000000, 32 * 1024, .{ .read = true, .write = true });
    try std.testing.expectEqual(@as(usize, 32 * 1024), m.used);
    try m.writeInt(0x100001000, 64, 0xfeed);
    try std.testing.expectError(error.MemoryLimit, m.protect(0x100008000, 64 * 1024, .{ .read = true }));
    try std.testing.expectEqual(@as(usize, 32 * 1024), m.used);
    var child = try m.fork(std.testing.allocator);
    defer child.deinit();
    try std.testing.expectEqual(@as(u64, 0xfeed), try child.readInt(0x100001000, 64, .read));
    try child.protect(0x100008000, 4096, .{ .read = true });
    try std.testing.expectEqual(@as(u64, 0), try child.readInt(0x100008ff8, 64, .read));
    try m.unmap(0x100000000, 1 << 30);
    try std.testing.expectEqual(@as(usize, 0), m.used);
}
test "discard zeroes guest pages and keeps neighbours" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x100000, 256 * 1024, .{ .read = true, .write = true });
    for ([_]u64{ 0x100000, 0x104ff8, 0x105000, 0x13fff8 }) |address| try m.writeInt(address, 64, 0xabcdef);
    try m.discard(0x101000, 0x3e000);
    try std.testing.expectEqual(@as(u64, 0xabcdef), try m.readInt(0x100000, 64, .read));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x104ff8, 64, .read));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x105000, 64, .read));
    try std.testing.expectEqual(@as(u64, 0xabcdef), try m.readInt(0x13fff8, 64, .read));
    try m.writeInt(0x105000, 64, 7);
    try std.testing.expectEqual(@as(u64, 7), try m.readInt(0x105000, 64, .read));
    try std.testing.expectError(error.UnmappedMemory, m.discard(0x200000, 4096));
}
