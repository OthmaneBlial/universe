const std = @import("std");
const builtin = @import("builtin");
/// The browser build (src/wasm.zig) supplies the C functions this file needs; the page itself has no files or processes.
pub const browser = builtin.cpu.arch == .wasm32;
/// Traces and fault reports. The browser build keeps them apart from what the guest writes to stderr.
pub const diagnostics: c_int = if (browser) 3 else 2;
pub const timespec = if (browser) extern struct { sec: i64, nsec: isize } else std.posix.timespec;
pub const Timestamp = struct { sec: i64, nsec: i64 };
pub const CpuTimes = struct { user: u64 = 0, kernel: u64 = 0 };
pub const DiskStat = struct { unit: u64, blocks: u64, free: u64, available: u64, block_size: u64 = 0, fragment_size: u64 = 0, files: u64 = 0, files_free: u64 = 0, identity: u64 = 0, kind: u64 = 0, name_max: u64 = 0, flags: u64 = 0x20 };
pub const FileStat = struct {
    dev: u64,
    ino: u64,
    mode: u32,
    nlink: u64,
    uid: u32,
    gid: u32,
    rdev: u64,
    size: i64,
    blksize: u64,
    blocks: i64,
    atime: Timestamp,
    mtime: Timestamp,
    ctime: Timestamp,
    birthtime: ?Timestamp = null,
};
pub const c = @cImport({
    @cUndef("_FORTIFY_SOURCE");
    @cDefine("_FORTIFY_SOURCE", "0");
    @cInclude("unistd.h");
    @cInclude("fcntl.h");
    @cInclude("errno.h");
    @cInclude("time.h");
    @cInclude("termios.h");
    @cInclude("sys/ioctl.h");
    @cInclude("sys/file.h");
    @cInclude("sys/stat.h");
    @cInclude("sys/statvfs.h");
    @cInclude("sys/resource.h");
    if (builtin.os.tag == .macos) {
        @cInclude("sys/attr.h");
        @cInclude("sys/mount.h");
        @cInclude("sys/clonefile.h");
    } else {
        @cInclude("sys/vfs.h");
        @cInclude("sys/xattr.h");
    }
    @cInclude("sys/utsname.h");
    @cInclude("stdlib.h");
    @cInclude("stdio.h");
    @cInclude("sys/mman.h");
    @cInclude("dirent.h");
    @cInclude("poll.h");
    @cInclude("signal.h");
});
// Zig ships no sys/xattr.h for macOS, which a build for an older macOS version needs.
pub const xattr = struct {
    pub const no_follow = 1;
    pub extern "c" fn listxattr([*:0]const u8, ?[*]u8, usize, c_int) isize;
    pub extern "c" fn setxattr([*:0]const u8, [*:0]const u8, *const anyopaque, usize, u32, c_int) c_int;
};
pub fn diskStatFd(fd: c_int) !DiskStat {
    return diskStat(null, fd);
}
pub fn diskStatPath(name: [:0]const u8) !DiskStat {
    return diskStat(name, 0);
}
fn diskStat(name: ?[:0]const u8, fd: c_int) !DiskStat {
    var info: c.struct_statfs = undefined;
    if ((if (name) |value| c.statfs(value.ptr, &info) else c.fstatfs(fd, &info)) != 0) return error.HostDiskStatFailed;
    if (builtin.os.tag == .macos) {
        // Darwin's POSIX statvfs uses 32-bit block counts; statfs retains 64-bit counts.
        var posix: c.struct_statvfs = undefined;
        if ((if (name) |value| c.statvfs(value.ptr, &posix) else c.fstatvfs(fd, &posix)) != 0) return error.HostDiskStatFailed;
        var flags: u64 = 0x20;
        for ([_]u32{ c.MNT_RDONLY, c.MNT_NOSUID, c.MNT_NODEV, c.MNT_NOEXEC, c.MNT_SYNCHRONOUS }, [_]u64{ 1, 2, 4, 8, 16 }) |native, linux|
            if (info.f_flags & native != 0) {
                flags |= linux;
            };
        // ponytail: Darwin has no Linux filesystem magic; report unknown (zero) rather than inventing a Linux filesystem type.
        return .{ .unit = info.f_bsize, .blocks = info.f_blocks, .free = info.f_bfree, .available = info.f_bavail, .block_size = info.f_bsize, .fragment_size = posix.f_frsize, .files = info.f_files, .files_free = info.f_ffree, .identity = std.mem.bytesToValue(u64, std.mem.asBytes(&info.f_fsid)), .name_max = posix.f_namemax, .flags = flags };
    } else {
        const fragment: u64 = @intCast(info.f_frsize);
        return .{ .unit = if (fragment != 0) fragment else @intCast(info.f_bsize), .blocks = info.f_blocks, .free = info.f_bfree, .available = info.f_bavail, .block_size = @intCast(info.f_bsize), .fragment_size = fragment, .files = info.f_files, .files_free = info.f_ffree, .identity = std.mem.bytesToValue(u64, std.mem.asBytes(&info.f_fsid)), .kind = @intCast(info.f_type), .name_max = @intCast(info.f_namelen), .flags = @intCast(info.f_flags) };
    }
}
pub fn output(fd: c_int, bytes: []const u8) !void {
    var done: usize = 0;
    while (done < bytes.len) {
        const n = c.write(fd, bytes.ptr + done, bytes.len - done);
        if (n < 0) {
            if (errno() == c.EINTR) continue;
            return error.HostWriteFailed;
        }
        if (n == 0) return error.HostWriteFailed;
        done += @intCast(n);
    }
}
pub fn print(fd: c_int, comptime format: []const u8, args: anytype) !void {
    var buf: [8192]u8 = undefined;
    const text = try std.fmt.bufPrint(&buf, format, args);
    try output(fd, text);
}
pub fn errno() c_int {
    return switch (@import("builtin").os.tag) {
        .macos => c.__error().*,
        .linux, .freestanding => c.__errno_location().*,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}
// Node.js alone is a 124 MiB executable.
const max_binary = 512 * 1024 * 1024;
pub fn readFile(a: std.mem.Allocator, path: [:0]const u8) ![]u8 {
    return readBinary(a, path, false);
}
pub fn readExecutable(a: std.mem.Allocator, path: [:0]const u8) ![]u8 {
    return readBinary(a, path, true);
}
fn readBinary(a: std.mem.Allocator, path: [:0]const u8, executable: bool) ![]u8 {
    const fd = c.open(path.ptr, c.O_RDONLY | c.O_NONBLOCK | c.O_CLOEXEC);
    if (fd < 0) return switch (errno()) {
        c.EACCES, c.EPERM => error.BinaryAccessDenied,
        c.EMFILE, c.ENFILE => error.BinaryFileLimit,
        else => error.CannotOpenBinary,
    };
    defer _ = c.close(fd);
    const info = try statFd(fd);
    if (!isRegular(info.mode)) return error.UnsupportedBinaryFile;
    if (executable and (info.mode & 0o111 == 0 or c.access(path.ptr, c.X_OK) != 0)) return error.BinaryAccessDenied;
    if (info.size < 0 or info.size > max_binary) return error.BinaryTooLarge;
    var data: std.ArrayList(u8) = .empty;
    errdefer data.deinit(a);
    var buf: [16384]u8 = undefined;
    while (true) {
        const n = c.read(fd, &buf, buf.len);
        if (n < 0) {
            if (errno() == c.EINTR) continue;
            return error.CannotReadBinary;
        }
        if (n == 0) break;
        if (data.items.len + @as(usize, @intCast(n)) > max_binary) return error.BinaryTooLarge;
        try data.appendSlice(a, buf[0..@intCast(n)]);
    }
    return data.toOwnedSlice(a);
}

test "guest executable reads require a regular executable file and retain exact bytes" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "guest", .data = "guest bytes\x00\xff" });
    const path = try tmp.dir.realPathFileAlloc(std.testing.io, "guest", a);
    defer a.free(path);
    try std.testing.expectError(error.BinaryAccessDenied, readExecutable(a, path));
    const fd = c.open(path.ptr, c.O_RDONLY | c.O_CLOEXEC);
    try std.testing.expect(fd >= 0);
    defer _ = c.close(fd);
    try std.testing.expectEqual(@as(c_int, 0), c.fchmod(fd, 0o755));
    const bytes = try readExecutable(a, path);
    defer a.free(bytes);
    try std.testing.expectEqualStrings("guest bytes\x00\xff", bytes);
}
pub fn absolutePath(a: std.mem.Allocator, path: []const u8) ![]u8 {
    if (std.fs.path.isAbsolutePosix(path)) return a.dupe(u8, path);
    const cwd = c.getcwd(null, 0);
    if (cwd == null) return if (errno() == c.ENOMEM) error.OutOfMemory else error.CannotGetWorkingDirectory;
    defer c.free(cwd);
    // Preserve host symlink/.. traversal rather than normalizing it lexically.
    return std.fmt.allocPrint(a, "{s}/{s}", .{ std.mem.trimEnd(u8, std.mem.span(cwd), "/"), path });
}
pub fn nowNs() !u64 {
    const ts = try clock(.monotonic);
    return @as(u64, @intCast(ts.sec)) * 1_000_000_000 + @as(u64, @intCast(ts.nsec));
}

pub fn sleepNs(delay: u64) !void {
    if (browser) return @import("wasm.zig").sleep(delay);
    const request = std.posix.timespec{ .sec = @intCast(delay / 1_000_000_000), .nsec = @intCast(delay % 1_000_000_000) };
    if (std.posix.system.nanosleep(&request, null) != 0 and errno() != c.EINTR) return error.HostClockFailed;
}
pub fn clock(which: enum { realtime, monotonic }) !Timestamp {
    if (browser) return @import("wasm.zig").clock(which == .realtime);
    var ts: std.posix.timespec = undefined;
    const id = switch (which) {
        .realtime => std.posix.CLOCK.REALTIME,
        .monotonic => std.posix.CLOCK.MONOTONIC,
    };
    if (std.posix.system.clock_gettime(id, &ts) != 0) return error.HostClockFailed;
    return .{ .sec = @intCast(ts.sec), .nsec = @intCast(ts.nsec) };
}
pub fn localOffset(seconds: i64) !i64 {
    const instant: c.time_t = @intCast(seconds);
    var local: c.struct_tm = undefined;
    if (c.localtime_r(&instant, &local) == null) return error.HostTimezoneFailed;
    return @intCast(local.tm_gmtoff);
}
pub fn cpuTimes() !CpuTimes {
    var usage: c.struct_rusage = undefined;
    if (c.getrusage(c.RUSAGE_SELF, &usage) != 0) return error.HostCpuClockFailed;
    return .{
        .user = @as(u64, @intCast(usage.ru_utime.tv_sec)) * 10_000_000 + @as(u64, @intCast(usage.ru_utime.tv_usec)) * 10,
        .kernel = @as(u64, @intCast(usage.ru_stime.tv_sec)) * 10_000_000 + @as(u64, @intCast(usage.ru_stime.tv_usec)) * 10,
    };
}
pub fn setFileTimes(fd: c_int, creation: ?Timestamp, access: ?Timestamp, write: ?Timestamp) c_int {
    return switch (builtin.os.tag) {
        .macos => blk: {
            var attributes = std.mem.zeroes(c.struct_attrlist);
            attributes.bitmapcount = c.ATTR_BIT_MAP_COUNT;
            var times: [3]c.struct_timespec = undefined;
            var count: usize = 0;
            // Native common attributes are packed in creation/modification/access order.
            for ([_]?Timestamp{ creation, write, access }, [_]u32{ c.ATTR_CMN_CRTIME, c.ATTR_CMN_MODTIME, c.ATTR_CMN_ACCTIME }) |time, bit| if (time) |value| {
                attributes.commonattr |= bit;
                times[count] = .{ .tv_sec = @intCast(value.sec), .tv_nsec = @intCast(value.nsec) };
                count += 1;
            };
            if (count == 0) break :blk 0;
            break :blk c.fsetattrlist(fd, &attributes, &times, count * @sizeOf(c.struct_timespec), 0);
        },
        .linux => blk: {
            if (creation != null) {
                c.__errno_location().* = c.ENOTSUP;
                break :blk -1;
            }
            var times: [2]std.posix.timespec = undefined;
            for (&times, [_]?Timestamp{ access, write }) |*time, value| time.* = if (value) |stamp| .{ .sec = @intCast(stamp.sec), .nsec = @intCast(stamp.nsec) } else .{ .sec = 0, .nsec = c.UTIME_OMIT };
            break :blk c.futimens(fd, @ptrCast(&times));
        },
        .freestanding => -1,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}

pub fn lstat(path: [:0]const u8) !FileStat {
    return statAt(c.AT_FDCWD, path, true);
}
pub fn isRegular(mode: u32) bool {
    return switch (builtin.os.tag) {
        .linux, .freestanding => mode & std.os.linux.S.IFMT == std.os.linux.S.IFREG,
        .macos => mode & std.c.S.IFMT == std.c.S.IFREG,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}
pub fn isDirectory(mode: u32) bool {
    return switch (builtin.os.tag) {
        .linux, .freestanding => mode & std.os.linux.S.IFMT == std.os.linux.S.IFDIR,
        .macos => mode & std.c.S.IFMT == std.c.S.IFDIR,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}

// Never emulate no-replace with a stat/rename pair: another host process can win that race.
pub fn renameExclusive(old: [:0]const u8, new: [:0]const u8) c_int {
    return switch (builtin.os.tag) {
        .macos => c.renamex_np(old.ptr, new.ptr, c.RENAME_EXCL),
        .linux => blk: {
            const result = std.os.linux.renameat2(c.AT_FDCWD, old.ptr, c.AT_FDCWD, new.ptr, .{ .NOREPLACE = true });
            const code = std.os.linux.errno(result);
            if (code == .SUCCESS) break :blk 0;
            c.__errno_location().* = @intCast(@intFromEnum(code));
            break :blk -1;
        },
        .freestanding => -1,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}

pub fn statFd(fd: c_int) !FileStat {
    return switch (builtin.os.tag) {
        .linux => blk: {
            const linux = std.os.linux;
            var info = std.mem.zeroes(linux.Statx);
            var mask = linux.STATX.BASIC_STATS;
            mask.BTIME = true;
            const result = linux.statx(fd, "", linux.AT.EMPTY_PATH, mask, &info);
            checkStatx(result) catch return error.CannotReadBinary;
            if (!info.mask.TYPE or !info.mask.SIZE) return error.CannotReadBinary;
            break :blk fromStatx(info);
        },
        .macos => blk: {
            var info: std.c.Stat = undefined;
            if (std.c.fstat(fd, &info) != 0) return error.CannotReadBinary;
            break :blk fromDarwinStat(info);
        },
        .freestanding => error.CannotReadBinary,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}

// Retain the symbolic link itself, including a dangling link, without opening its target.
pub fn openLink(path: [:0]const u8) c_int {
    const flags: c_int = switch (builtin.os.tag) {
        .macos => c.O_RDONLY | c.O_SYMLINK | c.O_CLOEXEC | c.O_NONBLOCK,
        .linux => @bitCast(std.os.linux.O{ .PATH = true, .NOFOLLOW = true, .CLOEXEC = true }),
        .freestanding => return -1,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
    return c.open(path.ptr, flags);
}

pub fn statAt(dirfd: c_int, path: [:0]const u8, nofollow: bool) !FileStat {
    return switch (builtin.os.tag) {
        .linux => blk: {
            const linux = std.os.linux;
            var info = std.mem.zeroes(linux.Statx);
            var mask = linux.STATX.BASIC_STATS;
            mask.BTIME = true;
            const result = linux.statx(dirfd, path.ptr, if (nofollow) linux.AT.SYMLINK_NOFOLLOW else 0, mask, &info);
            checkStatx(result) catch return error.CannotReadBinary;
            if (!info.mask.TYPE or !info.mask.SIZE) return error.CannotReadBinary;
            break :blk fromStatx(info);
        },
        .macos => blk: {
            var info: std.c.Stat = undefined;
            if (std.c.fstatat(dirfd, path.ptr, &info, if (nofollow) std.c.AT.SYMLINK_NOFOLLOW else 0) != 0) return error.CannotReadBinary;
            break :blk fromDarwinStat(info);
        },
        .freestanding => error.CannotReadBinary,
        else => @compileError("UNIVERSE requires macOS or Linux"),
    };
}

fn checkStatx(result: usize) !void {
    const err = std.os.linux.errno(result);
    if (err == .SUCCESS) return;
    c.__errno_location().* = @intCast(@intFromEnum(err));
    return error.HostStatFailed;
}

fn fromStatx(s: std.os.linux.Statx) FileStat {
    return .{
        .dev = deviceNumber(s.dev_major, s.dev_minor),
        .ino = s.ino,
        .mode = s.mode,
        .nlink = s.nlink,
        .uid = s.uid,
        .gid = s.gid,
        .rdev = deviceNumber(s.rdev_major, s.rdev_minor),
        .size = @intCast(s.size),
        .blksize = s.blksize,
        .blocks = @intCast(s.blocks),
        .atime = .{ .sec = s.atime.sec, .nsec = s.atime.nsec },
        .mtime = .{ .sec = s.mtime.sec, .nsec = s.mtime.nsec },
        .ctime = .{ .sec = s.ctime.sec, .nsec = s.ctime.nsec },
        .birthtime = if (s.mask.BTIME) .{ .sec = s.btime.sec, .nsec = s.btime.nsec } else null,
    };
}

fn deviceNumber(major: u32, minor: u32) u64 {
    return @as(u64, minor & 0xff) | (@as(u64, major & 0xfff) << 8) | (@as(u64, minor & ~@as(u32, 0xff)) << 12) | (@as(u64, major & ~@as(u32, 0xfff)) << 32);
}

fn fromDarwinStat(s: std.c.Stat) FileStat {
    return .{
        .dev = @bitCast(@as(i64, s.dev)),
        .ino = @intCast(s.ino),
        .mode = s.mode,
        .nlink = s.nlink,
        .uid = s.uid,
        .gid = s.gid,
        .rdev = @bitCast(@as(i64, s.rdev)),
        .size = s.size,
        .blksize = @intCast(s.blksize),
        .blocks = s.blocks,
        .atime = .{ .sec = s.atimespec.sec, .nsec = s.atimespec.nsec },
        .mtime = .{ .sec = s.mtimespec.sec, .nsec = s.mtimespec.nsec },
        .ctime = .{ .sec = s.ctimespec.sec, .nsec = s.ctimespec.nsec },
        .birthtime = .{ .sec = s.birthtimespec.sec, .nsec = s.birthtimespec.nsec },
    };
}

pub fn random(bytes: []u8) !void {
    if (browser) return @import("wasm.zig").random(bytes);
    const fd = c.open("/dev/urandom", c.O_RDONLY | c.O_CLOEXEC);
    if (fd < 0) return error.HostEntropyFailed;
    defer _ = c.close(fd);
    var done: usize = 0;
    while (done < bytes.len) {
        const n = c.read(fd, bytes.ptr + done, bytes.len - done);
        if (n < 0 and errno() == c.EINTR) continue;
        if (n <= 0) return error.HostEntropyFailed;
        done += @intCast(n);
    }
}

test "Darwin signed device identifiers retain their native widened bit pattern" {
    if (builtin.os.tag == .macos) {
        var info = std.mem.zeroes(std.c.Stat);
        info.dev = -1;
        info.rdev = std.math.minInt(i32);
        const converted = fromDarwinStat(info);
        try std.testing.expectEqual(std.math.maxInt(u64), converted.dev);
        try std.testing.expectEqual(@as(u64, 0xffffffff80000000), converted.rdev);
    }
}

pub fn resetErrno() void {
    if (@import("builtin").os.tag == .macos) c.__error().* = 0 else c.__errno_location().* = 0;
}
