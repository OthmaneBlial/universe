//! Browser entry point: the same loaders, CPU engine and OS layers, with a page instead of a host kernel.
const std = @import("std");
const host = @import("host.zig");
const runtime = @import("runtime.zig");
const a = std.heap.wasm_allocator;

const page = struct {
    extern "page" fn output(fd: c_int, ptr: [*]const u8, len: usize) void;
    extern "page" fn now(realtime: bool) f64;
    extern "page" fn random(ptr: [*]u8, len: usize) void;
};

pub fn sleep(delay: u64) void {
    const end = page.now(false) + @as(f64, @floatFromInt(delay)) / 1e6;
    while (page.now(false) < end) {}
}
pub fn clock(realtime: bool) host.Timestamp {
    const ms = page.now(realtime);
    const sec = @floor(ms / 1000);
    return .{ .sec = @intFromFloat(sec), .nsec = @intFromFloat((ms - sec * 1000) * 1e6) };
}
pub fn random(bytes: []u8) void {
    page.random(bytes.ptr, bytes.len);
}

var stdin: []const u8 = "";
var error_number: c_int = 0;
var current: ?runtime.Runtime = null;

export fn allocate(len: usize) ?[*]u8 {
    return (a.alloc(u8, len) catch return null).ptr;
}
export fn instructions() f64 {
    return if (current) |r| @floatFromInt(r.state.instructions) else 0;
}

/// Runs one guest to its end and returns its exit status, or 125 after printing a fault.
/// `argv` holds NUL-terminated strings, starting with the program's name.
export fn run(binary: [*]const u8, len: usize, argv: [*:0]const u8, argv_len: usize, input: [*]const u8, input_len: usize, syscalls: bool, traced: u32, limit: f64) c_int {
    stdin = input[0..input_len];
    const options = runtime.Options{ .syscalls = syscalls, .max_instructions = @intFromFloat(limit), .timeout_ms = 600_000 };
    return execute(binary[0..len], argv[0..argv_len], options, traced) catch |err| {
        if (current) |*r| r.fault(err, "guest") catch {} else host.print(host.diagnostics, "UNIVERSE: {s}\n", .{@errorName(err)}) catch {};
        return 125;
    };
}
fn execute(bytes: []const u8, argv: []const u8, options: runtime.Options, traced: u32) !c_int {
    var list: std.ArrayList([:0]const u8) = .empty;
    var rest = argv;
    while (std.mem.indexOfScalar(u8, rest, 0)) |end| : (rest = rest[end + 1 ..]) try list.append(a, rest[0..end :0]);
    const args = list.items;
    current = if (std.mem.startsWith(u8, bytes, "MZ"))
        try runtime.Runtime.initPE(a, try @import("loader/pe.zig").parse(bytes), args, &.{}, options)
    else if (std.mem.startsWith(u8, bytes, "\x7fELF"))
        try runtime.Runtime.init(a, try @import("loader/elf.zig").parse(bytes), args, &.{}, options)
    else
        try runtime.Runtime.initMachO(a, try @import("loader/macho.zig").parse(bytes), args, &.{}, options);
    const r = &current.?;
    r.options.trace_instructions = true;
    while (r.state.instructions < traced and r.exitCode() == null) try r.step();
    r.options.trace_instructions = false;
    return try r.run();
}

// The C functions the engine reaches for. Files stay closed here, so everything about them fails with ENOSYS.
export fn __errno_location() *c_int {
    return &error_number;
}
export fn write(fd: c_int, ptr: [*]const u8, len: usize) isize {
    page.output(fd, ptr, len);
    return @intCast(len);
}
export fn read(fd: c_int, ptr: [*]u8, len: usize) isize {
    if (fd != 0) return fail(host.c.EBADF);
    const n = @min(len, stdin.len);
    @memcpy(ptr[0..n], stdin[0..n]);
    stdin = stdin[n..];
    return @intCast(n);
}
export fn poll(fds: [*]host.c.struct_pollfd, count: c_ulong, _: c_int) c_int {
    var ready: c_int = 0;
    for (fds[0..count]) |*entry| {
        entry.revents = entry.events & @as(c_short, host.c.POLLIN | host.c.POLLOUT);
        if (entry.revents != 0) ready += 1;
    }
    return ready;
}
export fn fcntl(fd: c_int, command: c_int, argument: c_int) c_int {
    return switch (command) {
        host.c.F_GETFL => if (fd <= 2) host.c.O_RDWR else fail(host.c.EBADF),
        host.c.F_DUPFD_CLOEXEC, host.c.F_DUPFD => if (fd <= 2) @max(argument, 0) else fail(host.c.EBADF),
        else => 0,
    };
}
export fn isatty(_: c_int) c_int {
    return 0;
}
export fn close(_: c_int) c_int {
    return 0;
}
export fn lseek(_: c_int, _: i64, _: c_int) i64 {
    return fail(host.c.ESPIPE);
}
export fn getpagesize() c_int {
    return 4096;
}
export fn mmap(_: ?*anyopaque, len: usize, _: c_int, _: c_int, _: c_int, _: i64) *anyopaque {
    const bytes = a.alignedAlloc(u8, .fromByteUnits(4096), len) catch return @ptrFromInt(std.math.maxInt(usize)); // MAP_FAILED
    @memset(bytes, 0);
    return bytes.ptr;
}
export fn munmap(ptr: [*]align(4096) u8, len: usize) c_int {
    a.free(ptr[0..len]);
    return 0;
}
export fn getrusage(_: c_int, usage: *host.c.struct_rusage) c_int {
    usage.* = std.mem.zeroes(host.c.struct_rusage);
    const ms = page.now(false);
    usage.ru_utime.tv_sec = @intFromFloat(@floor(ms / 1000));
    usage.ru_utime.tv_usec = @intFromFloat(@mod(ms, 1000) * 1000);
    return 0;
}
fn fail(code: c_int) c_int {
    error_number = code;
    return -1;
}
export fn getcwd(_: ?[*]u8, _: usize) [*:0]const u8 {
    return "/";
}
export fn free(_: ?*anyopaque) void {} // Only getcwd's result ever reaches it.
