const std = @import("std");
const process = @import("../process.zig");
const host = @import("../host.zig");
const c = host.c;
const Memory = @import("../memory.zig").Memory;
const State = @import("../cpu/state.zig").State;
const Threads = @import("../linux_threads.zig").Threads;
const Pipe = @import("../linux_pipe.zig").Pipe;
const Device = @import("../linux_device.zig").Device;
const Signals = @import("../linux_signals.zig");
pub const Operation = enum { missing, getresuid, chown, lchown, fchown, fchownat, waitid, pidfd, flock, io_uring, clock_getres, socket_query, faccessat2, epoll_ctl, epoll_wait, tkill, tgkill, eventfd, getpgrp, getpgid, getsid, setpgid, getrusage, capget, capset, timer_create, setfsid, getrlimit, setsid, chdir, fchdir, symlink, symlinkat, link, linkat, chmod, fchmod, fchmodat, select, pselect6, ppoll, epoll_create, mremap, membarrier, kill, rt_sigpending, rt_sigsuspend, rt_sigreturn, execve, fork, wait4, time, sysinfo, gettimeofday, umask, socket, prctl, sigaltstack, futex, nanosleep, clock_nanosleep, poll, prlimit64, madvise, fadvise64, rseq, set_robust_list, readv, getcwd, fsync, fdatasync, ftruncate, pread64, pwrite64, readlink, readlinkat, rt_sigaction, rt_sigprocmask, fcntl, dup, dup2, dup3, pipe, pipe2, sendfile, getdents64, stat, lstat, sched_getaffinity, getuid, getgroups, setuid, setgid, arch_prctl, set_tid_address, writev, ioctl, read, write, open, openat, access, faccessat, mkdir, mkdirat, unlink, unlinkat, rmdir, rename, renameat, utimensat, close, lseek, fstatfs, statfs, statx, fstat, newfstatat, llistxattr, exit, brk, mmap, munmap, mprotect, clock_gettime, getrandom, uname, getpid, getppid, gettid, clone, clone3, sched_yield, exit_group };
pub fn operation(s: State, n: u64) !Operation {
    if (s.architecture == .x86_64) return switch (n) {
        201 => .time,
        99 => .sysinfo,
        95 => .umask,
        96 => .gettimeofday,
        79 => .getcwd,
        74 => .fsync,
        75 => .fdatasync,
        77 => .ftruncate,
        17 => .pread64,
        18 => .pwrite64,
        89 => .readlink,
        267 => .readlinkat,
        13 => .rt_sigaction,
        15 => .rt_sigreturn,
        127 => .rt_sigpending,
        130 => .rt_sigsuspend,
        62 => .kill,
        131 => .sigaltstack,
        202 => .futex,
        35 => .nanosleep,
        230 => .clock_nanosleep,
        14 => .rt_sigprocmask,
        72 => .fcntl,
        32 => .dup,
        33 => .dup2,
        292 => .dup3,
        22 => .pipe,
        293 => .pipe2,
        40 => .sendfile,
        217 => .getdents64,
        4 => .stat,
        6 => .lstat,
        204 => .sched_getaffinity,
        102, 104, 107, 108 => .getuid,
        118, 120 => .getresuid,
        115 => .getgroups,
        105 => .setuid,
        106 => .setgid,
        158 => .arch_prctl,
        157 => .prctl,
        218 => .set_tid_address,
        273 => .set_robust_list,
        334 => .rseq,
        25 => .mremap,
        213, 291 => .epoll_create,
        233 => .epoll_ctl,
        439 => .faccessat2,
        51, 52, 55 => .socket_query,
        232, 281, 441 => .epoll_wait,
        324 => .membarrier,
        19 => .readv,
        20 => .writev,
        16 => .ioctl,
        21 => .access,
        0 => .read,
        1 => .write,
        2 => .open,
        3 => .close,
        5 => .fstat,
        137 => .statfs,
        138 => .fstatfs,
        332 => .statx,
        195 => .llistxattr,
        8 => .lseek,
        7 => .poll,
        90 => .chmod,
        92 => .chown,
        93 => .fchown,
        94 => .lchown,
        260 => .fchownat,
        80 => .chdir,
        112 => .setsid,
        97 => .getrlimit,
        122, 123 => .setfsid,
        222 => .timer_create,
        125 => .capget,
        98 => .getrusage,
        284, 290 => .eventfd,
        200 => .tkill,
        234 => .tgkill,
        111 => .getpgrp,
        121 => .getpgid,
        124 => .getsid,
        109 => .setpgid,
        126 => .capset,
        81 => .fchdir,
        86 => .link,
        88 => .symlink,
        265 => .linkat,
        266 => .symlinkat,
        91 => .fchmod,
        268, 452 => .fchmodat,
        23 => .select,
        270 => .pselect6,
        271 => .ppoll,
        9 => .mmap,
        10 => .mprotect,
        11 => .munmap,
        28 => .madvise,
        221 => .fadvise64,
        302 => .prlimit64,
        12 => .brk,
        39 => .getpid,
        110 => .getppid,
        41 => .socket,
        59 => .execve,
        57 => .fork,
        58 => .fork, // vfork: a full copy is a valid vfork; the child may only exec or exit.
        61 => .wait4,
        56 => .clone,
        435 => .clone3,
        24 => .sched_yield,
        60 => .exit,
        231 => .exit_group,
        63 => .uname,
        83 => .mkdir,
        84 => .rmdir,
        87 => .unlink,
        82 => .rename,
        186 => .gettid,
        228 => .clock_gettime,
        229 => .clock_getres,
        73 => .flock,
        247 => .waitid,
        424, 434, 438 => .pidfd,
        425, 426, 427 => .io_uring,
        257 => .openat,
        258 => .mkdirat,
        262 => .newfstatat,
        263 => .unlinkat,
        269 => .faccessat,
        264 => .renameat,
        280 => .utimensat,
        318 => .getrandom,
        else => error.UnsupportedSyscall,
    };
    return switch (n) {
        179 => .sysinfo,
        166 => .umask,
        167 => .prctl,
        169 => .gettimeofday,
        17 => .getcwd,
        82 => .fsync,
        83 => .fdatasync,
        46 => .ftruncate,
        67 => .pread64,
        68 => .pwrite64,
        78 => .readlinkat,
        134 => .rt_sigaction,
        139 => .rt_sigreturn,
        136 => .rt_sigpending,
        133 => .rt_sigsuspend,
        129 => .kill,
        132 => .sigaltstack,
        98 => .futex,
        101 => .nanosleep,
        115 => .clock_nanosleep,
        135 => .rt_sigprocmask,
        25 => .fcntl,
        23 => .dup,
        24 => .dup3,
        59 => .pipe2,
        71 => .sendfile,
        61 => .getdents64,
        123 => .sched_getaffinity,
        174, 175, 176, 177 => .getuid,
        148, 150 => .getresuid,
        158 => .getgroups,
        146 => .setuid,
        144 => .setgid,
        96 => .set_tid_address,
        99 => .set_robust_list,
        293 => .rseq,
        216 => .mremap,
        20 => .epoll_create,
        21 => .epoll_ctl,
        439 => .faccessat2,
        204, 205, 209 => .socket_query,
        22, 441 => .epoll_wait,
        72 => .pselect6,
        52 => .fchmod,
        54 => .fchownat,
        55 => .fchown,
        49 => .chdir,
        157 => .setsid,
        163 => .getrlimit,
        151, 152 => .setfsid,
        107 => .timer_create,
        90 => .capget,
        165 => .getrusage,
        19 => .eventfd,
        130 => .tkill,
        131 => .tgkill,
        155 => .getpgid,
        156 => .getsid,
        154 => .setpgid,
        91 => .capset,
        50 => .fchdir,
        36 => .symlinkat,
        37 => .linkat,
        53, 452 => .fchmodat,
        73 => .ppoll,
        283 => .membarrier,
        65 => .readv,
        66 => .writev,
        29 => .ioctl,
        56 => .openat,
        34 => .mkdirat,
        35 => .unlinkat,
        48 => .faccessat,
        38 => .renameat,
        88 => .utimensat,
        57 => .close,
        62 => .lseek,
        63 => .read,
        64 => .write,
        79 => .newfstatat,
        80 => .fstat,
        43 => .statfs,
        44 => .fstatfs,
        291 => .statx,
        12 => .llistxattr,
        260 => .wait4,
        221 => .execve,
        220 => .clone,
        435 => .clone3,
        124 => .sched_yield,
        93 => .exit,
        94 => .exit_group,
        113 => .clock_gettime,
        114 => .clock_getres,
        32 => .flock,
        95 => .waitid,
        424, 434, 438 => .pidfd,
        425, 426, 427 => .io_uring,
        160 => .uname,
        172 => .getpid,
        173 => .getppid,
        198 => .socket,
        178 => .gettid,
        214 => .brk,
        215 => .munmap,
        233 => .madvise,
        223 => .fadvise64,
        261 => .prlimit64,
        222 => .mmap,
        226 => .mprotect,
        278 => .getrandom,
        else => error.UnsupportedSyscall,
    };
}
const address_space: u64 = 0x800000000000;
pub fn negative(n: u16) u64 {
    return @bitCast(-@as(i64, n));
}
pub fn hostError() u64 {
    const e = host.errno();
    const linux: u16 = if (e == c.EPERM) 1 else if (e == c.ENOENT) 2 else if (e == c.EINTR) 4 else if (e == c.EIO) 5 else if (e == c.EBADF) 9 else if (e == c.EAGAIN) 11 else if (e == c.ENOMEM) 12 else if (e == c.EACCES) 13 else if (e == c.EEXIST) 17 else if (e == c.ENOTDIR) 20 else if (e == c.EISDIR) 21 else if (e == c.EINVAL) 22 else if (e == c.EMFILE) 24 else if (e == c.EFBIG) 27 else if (e == c.ENOSPC) 28 else if (e == c.ESPIPE) 29 else if (e == c.EROFS) 30 else if (e == c.EPIPE) 32 else if (e == c.ERANGE) 34 else if (e == c.ENAMETOOLONG) 36 else if (e == c.ENOLCK) 37 else if (e == c.ENOTEMPTY) 39 else if (e == c.ELOOP) 40 else if (e == c.EOVERFLOW) 75 else if (e == c.EOPNOTSUPP) 95 else 5;
    return negative(linux);
}
pub const Linux = struct {
    allocator: std.mem.Allocator,
    descriptors: [64]?c_int = blk: {
        var f: [64]?c_int = @splat(null);
        f[0] = 0;
        f[1] = 1;
        f[2] = 2;
        break :blk f;
    },
    fd_flags: [64]u32 = @splat(0),
    pipes: [64]?*Pipe = @splat(null),
    open_flags: [64]u64 = blk: {
        var f: [64]u64 = @splat(0);
        f[1] = 1;
        f[2] = 1;
        break :blk f;
    },
    borrowed: [64]bool = blk: {
        var f: [64]bool = @splat(false);
        f[0] = true;
        f[1] = true;
        f[2] = true;
        break :blk f;
    },
    directories: [64]?*c.DIR = @splat(null),
    devices: [64]?*Device = @splat(null),
    allow_files: bool = false,
    sysroot: ?[:0]const u8 = null,
    trace: bool = false,
    exit_code: ?u8 = null,
    exit_signal: u7 = 0,
    auto_reap: bool = false,
    last_number: u64 = 0,
    heap_base: u64 = 0,
    heap_end: u64 = 0,
    heap_limit: u64 = 0,
    next_map: u64 = 0x100000000,
    // Inside an image an unknown syscall fails as on an older kernel, so programs use their fallback; a plain binary stops with a report.
    enosys: bool = false,
    page_size: u32 = 4096,
    calls: u64 = 0,
    pid: u32 = 1,
    parent_pid: u32 = 0,
    creator_tid: u32 = 1,
    process_count: u16 = 1,
    command_line: []u8 = &.{},
    comm: [16]u8 = @splat(0),
    comm_len: u8 = 0,
    start_ns: u64 = 0,
    proc_table: ?*Device.ProcessTable = null,
    resources_released: bool = false,
    threads: Threads = .{},
    boot_ns: u64 = 0,
    mask: ?c.mode_t = null,
    signal_actions: [64][32]u8 = @splat(@splat(0)),
    // Standard signals coalesce; real-time queued signals need a separate bounded queue.
    signal_pending: u64 = 0,
    signal_info: [31][128]u8 = @splat(@splat(0)),
    signal_restorer: ?u64 = null,
    // Host directory descriptor for this guest process's working directory; null keeps the host's.
    // Guest processes share one host process, so the runtime re-enters it on every process switch.
    cwd: ?c_int = null,
    // Stack for the next forked child, from a vfork-style clone; zero keeps the parent's stack pointer.
    fork_stack: u64 = 0,
    // glibc's fork asks for the child's TID to be stored in, and cleared from, the child's own memory.
    fork_set_tid: u64 = 0,
    fork_clear_tid: u64 = 0,
    pub fn releaseResources(l: *Linux) void {
        if (l.resources_released) return;
        l.resources_released = true;
        if (l.cwd) |fd| _ = c.close(fd);
        l.cwd = null;
        l.threads.deinit(l.allocator);
        for (l.descriptors, 0..) |fd, index| if (fd != null) {
            _ = l.closeDescriptor(index);
        };
    }
    pub fn deinit(l: *Linux) void {
        l.releaseResources();
        if (l.command_line.len != 0) l.allocator.free(l.command_line);
        l.command_line = &.{};
    }
    pub fn setProcessArgs(l: *Linux, args: []const [:0]const u8, executable: []const u8) !void {
        var length: usize = 0;
        for (args) |arg| length = try std.math.add(usize, length, arg.len + 1);
        const command_line = try l.allocator.alloc(u8, length);
        errdefer l.allocator.free(command_line);
        var offset: usize = 0;
        for (args) |arg| {
            @memcpy(command_line[offset..][0..arg.len], arg);
            offset += arg.len;
            command_line[offset] = 0;
            offset += 1;
        }
        if (l.command_line.len != 0) l.allocator.free(l.command_line);
        l.command_line = command_line;
        l.comm = @splat(0);
        const base = std.fs.path.basename(executable);
        l.comm_len = @intCast(@min(base.len, l.comm.len - 1));
        @memcpy(l.comm[0..l.comm_len], base[0..l.comm_len]);
    }
    fn creationMask(l: *Linux) c.mode_t {
        if (l.mask == null) {
            const initial = c.umask(0);
            _ = c.umask(initial);
            l.mask = initial;
        }
        return l.mask.?;
    }
    pub fn fork(l: *Linux, pid: u32) !Linux {
        for (l.directories) |dir| if (dir != null) return error.DirectoryForkUnsupported;
        var child = l.*;
        child.command_line = try l.allocator.dupe(u8, l.command_line);
        child.pid = pid;
        child.parent_pid = l.pid;
        child.creator_tid = l.threads.id();
        child.calls = 0;
        child.exit_code = null;
        child.exit_signal = 0;
        child.auto_reap = false;
        child.resources_released = false;
        child.signal_pending = 0;
        child.signal_info = @splat(@splat(0));
        child.descriptors = @splat(null);
        child.borrowed = @splat(false);
        child.pipes = @splat(null);
        child.devices = @splat(null);
        child.directories = @splat(null);
        child.cwd = null;
        child.mask = l.creationMask();
        child.threads = .{ .initial_id = pid, .initial = .{ .signal_mask = l.threads.metadata().signal_mask, .alternate_stack = l.threads.metadata().alternate_stack, .no_new_privs = l.threads.metadata().no_new_privs } };
        errdefer child.deinit();
        // Pin both working directories so either process can be re-entered after the other changes it.
        if (l.cwd == null) {
            const here = c.open(".", c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC);
            if (here < 0) return error.HostDescriptorCopyFailed;
            l.cwd = here;
        }
        const cwd = c.fcntl(l.cwd.?, c.F_DUPFD_CLOEXEC, @as(c_int, 0));
        if (cwd < 0) return error.HostDescriptorCopyFailed;
        child.cwd = cwd;
        for (l.descriptors, 0..) |fd, index| if (fd) |original| {
            const copy = try copyDescriptor(original);
            child.descriptors[index] = copy;
            if (l.pipes[index]) |pipe| child.attachPipe(index, pipe);
            if (l.devices[index]) |device| child.attachDevice(index, device);
        };
        return child;
    }
    pub fn afterExec(l: *Linux, heap: u64) void {
        const mask = l.threads.metadata().signal_mask;
        const no_new_privs = l.threads.metadata().no_new_privs;
        l.threads.deinit(l.allocator);
        l.threads = .{ .initial_id = l.pid, .initial = .{ .signal_mask = mask, .no_new_privs = no_new_privs } };
        for (&l.signal_actions) |*action| {
            const ignored = std.mem.readInt(u64, action[0..8], .little) == 1;
            action.* = @splat(0);
            if (ignored) put(action, 0, 64, 1);
        }
        for (l.fd_flags, 0..) |flags, index| if (flags & 1 != 0 and l.descriptors[index] != null) {
            _ = l.closeDescriptor(index);
        };
        l.heap_base = heap;
        l.heap_end = heap;
        l.heap_limit = heap + 16 * 1024 * 1024;
        l.next_map = 0x100000000;
        l.signal_restorer = null;
        l.resources_released = false;
    }
    pub fn afterExecImage(l: *Linux, next: *Linux) void {
        l.afterExec(next.heap_base);
        if (l.command_line.len != 0) l.allocator.free(l.command_line);
        l.command_line = next.command_line;
        next.command_line = &.{};
        l.comm = next.comm;
        l.comm_len = next.comm_len;
    }
    pub fn queueSignal(l: *Linux, sig: u7, info: [128]u8) void {
        std.debug.assert(sig > 0 and sig < 32);
        if (std.mem.readInt(u64, l.signal_actions[sig - 1][0..8], .little) == 1) return;
        const bit = @as(u64, 1) << @as(u6, @intCast(sig - 1));
        if (l.signal_pending & bit == 0) l.signal_info[sig - 1] = info;
        l.signal_pending |= bit;
    }
    pub fn pollSignals(l: *Linux, s: *State, m: *Memory) !void {
        while (l.signal_pending != 0) {
            const index = l.threads.signalCandidate(l.signal_pending) orelse return;
            const data = l.threads.signalMetadata(index);
            const sig: u7 = @intCast(@ctz(l.signal_pending & ~data.signal_mask) + 1);
            const bit = @as(u64, 1) << @as(u6, @intCast(sig - 1));
            const action = l.signal_actions[sig - 1];
            const handler = std.mem.readInt(u64, action[0..8], .little);
            if (handler == 1 or handler == 0 and (sig == 17 or sig == 23 or sig == 28)) {
                l.signal_pending &= ~bit;
                continue;
            }
            if (handler == 0) {
                if (sig >= 18 and sig <= 22) return error.UnsupportedGuestSignalAction;
                l.exit_signal = sig;
                l.exit_code = 128 + @as(u8, sig);
                l.threads.exitGroup(m);
                l.signal_pending &= ~bit;
                return;
            }
            const flags = std.mem.readInt(u64, action[8..16], .little);
            var next = try l.threads.signalContext(s.*, index, m, flags & 0x10000000 != 0);
            const restored_mask = data.saved_signal_mask orelse data.signal_mask;
            const previous_mask = data.signal_mask;
            const stack = data.alternate_stack;
            var restorer = if (s.architecture != .riscv64 and flags & 0x4000000 != 0) std.mem.readInt(u64, action[16..24], .little) else l.signal_restorer orelse 0;
            if (restorer == 0 and s.architecture != .x86_64) {
                restorer = try m.findFree(@import("../process.zig").stack_top + 4096, 4096);
                try m.map(restorer, 4096, .{ .read = true, .execute = true });
                errdefer m.unmap(restorer, 4096) catch {};
                const code: []const u8 = if (s.architecture == .arm64) &.{ 0x68, 0x11, 0x80, 0xd2, 0x01, 0x00, 0x00, 0xd4 } else &.{ 0x93, 0x08, 0xb0, 0x08, 0x73, 0x00, 0x00, 0x00 };
                try m.initialize(restorer, code);
                l.signal_restorer = restorer;
            }
            try Signals.enter(&next, m, sig, &l.signal_info[sig - 1], action, restored_mask, stack, restorer);
            l.threads.activateSignal(s, index, next);
            const mask_offset: usize = if (s.architecture == .riscv64) 16 else 24;
            l.threads.metadata().signal_mask = (previous_mask | std.mem.readInt(u64, action[mask_offset..][0..8], .little) | (if (flags & 0x40000000 == 0) bit else @as(u64, 0))) & ~Signals.unblockable;
            if (std.mem.readInt(u32, stack[8..12], .little) & 0x80000000 != 0) {
                l.threads.metadata().alternate_stack = @splat(0);
                put(&l.threads.metadata().alternate_stack, 8, 32, 2);
            }
            if (flags & 0x80000000 != 0) l.signal_actions[sig - 1] = @splat(0);
            l.signal_pending &= ~bit;
            return;
        }
    }
    fn descriptor(l: *Linux, n: u64) ?c_int {
        return if (n < l.descriptors.len) l.descriptors[@intCast(n)] else null;
    }
    fn descriptorStat(l: *Linux, n: u64) !?host.FileStat {
        const number: u32 = @truncate(n);
        const fd = l.descriptor(number) orelse return null;
        var stat = if (l.devices[number]) |device| Device.statPath(.{ .kind = device.kind, .pid = device.pid }) else try host.statFd(fd);
        if (l.pipes[number] != null) {
            stat.uid = process.identity;
            stat.gid = process.identity;
            stat.size = 0;
            stat.blksize = Pipe.capacity;
            stat.blocks = 0;
        }
        return stat;
    }
    fn epollDevice(l: *Linux, n: u64) ?*Device {
        if (n >= l.devices.len) return null;
        const device = l.devices[@intCast(n)] orelse return null;
        return if (device.kind == .epoll) device else null;
    }
    fn virtualPath(l: *Linux, name: []const u8, follow_self: bool) !?Device.Path {
        if (try Device.path(l.allocator, name)) |kind| return .{ .kind = kind };
        var entry = (try Device.procPath(l.allocator, name, l.pid)) orelse return null;
        if (entry.kind == .missing) return entry;
        if (entry.kind == .proc_self and follow_self) entry.kind = .proc_pid;
        if (entry.kind == .proc_pid or entry.kind == .proc_task or entry.kind == .proc_stat or entry.kind == .proc_status or entry.kind == .proc_cmdline or entry.kind == .proc_comm or entry.kind == .proc_statm or entry.kind == .proc_self) {
            if (l.proc_table == null or l.proc_table.?.find(entry.pid) == null) return .{ .kind = .missing, .pid = entry.pid };
        }
        return entry;
    }
    fn virtualPathAt(l: *Linux, name: []const u8, dirfd: ?u64, follow_self: bool) !?Device.Path {
        if (std.fs.path.isAbsolutePosix(name)) return l.virtualPath(name, follow_self);
        const number = dirfd orelse return null;
        if (number >= l.devices.len) return null;
        const device = l.devices[@intCast(number)] orelse return null;
        if (!device.isDirectory()) return null;
        const base = if (device.kind == .proc_root) "/proc" else try std.fmt.allocPrint(l.allocator, "/proc/{d}{s}", .{ device.pid, if (device.kind == .proc_task) "/task" else "" });
        defer if (device.kind != .proc_root) l.allocator.free(base);
        const path = try std.fmt.allocPrint(l.allocator, "{s}/{s}", .{ base, name });
        defer l.allocator.free(path);
        return l.virtualPath(path, follow_self);
    }
    fn atDescriptor(l: *Linux, n: u64) !?c_int {
        const number: u32 = @truncate(n); // Linux dirfd arguments are signed 32-bit ints.
        if (@as(i32, @bitCast(number)) == -100) return c.AT_FDCWD;
        const fd = l.descriptor(number) orelse return null;
        if (fd == Device.fd) return error.NotDirectory;
        return fd;
    }
    fn copyDescriptor(fd: c_int) !c_int {
        if (fd == Device.fd) return fd;
        const copy = c.fcntl(fd, c.F_DUPFD_CLOEXEC, @as(c_int, 0));
        if (copy < 0) return error.HostDescriptorCopyFailed;
        return copy;
    }
    fn register(l: *Linux, fd: c_int, flags: u64, minimum: usize) u64 {
        for (minimum..l.descriptors.len) |i| if (l.descriptors[i] == null) {
            l.descriptors[i] = fd;
            l.borrowed[i] = false;
            l.fd_flags[i] = @intFromBool(flags & 0x80000 != 0);
            l.open_flags[i] = flags;
            return i;
        };
        if (fd != Device.fd) _ = c.close(fd);
        return negative(24);
    }
    fn closeDescriptor(l: *Linux, index: u64) u64 {
        const fd = l.descriptor(index) orelse return negative(9);
        const i: usize = @intCast(index);
        const result = if (fd != Device.fd and !l.borrowed[i] and c.close(fd) < 0) hostError() else 0;
        if (l.directories[i]) |dir| {
            _ = c.closedir(dir);
            l.directories[i] = null;
        }
        l.descriptors[i] = null;
        if (l.devices[i]) |device| {
            l.devices[i] = null;
            device.release();
        }
        if (l.pipes[i]) |pipe| {
            if (l.open_flags[i] & 3 == 1) pipe.writers -= 1 else pipe.readers -= 1;
            l.pipes[i] = null;
            pipe.release();
        }
        return result;
    }
    fn attachPipe(l: *Linux, index: usize, pipe: *Pipe) void {
        l.pipes[index] = pipe;
        pipe.retain();
        if (l.open_flags[index] & 3 == 1) pipe.writers += 1 else pipe.readers += 1;
    }
    fn attachDevice(l: *Linux, index: usize, device: *Device) void {
        l.devices[index] = device;
        device.retain();
    }
    // Linux readiness for 8-byte pollfd rows, written in place; returns the ready count or a negative errno.
    fn pollRows(l: *Linux, bytes: []u8) !u64 {
        const count = bytes.len / 8;
        const fds = try l.allocator.alloc(c.struct_pollfd, count);
        defer l.allocator.free(fds);
        for (fds, 0..) |*fd, index| {
            const row = bytes[index * 8 ..][0..8];
            const guest = std.mem.readInt(i32, row[0..4], .little);
            const events = std.mem.readInt(u16, row[4..6], .little);
            fd.fd = if (guest < 0) -1 else l.descriptor(@intCast(guest)) orelse -1;
            // Translate normal/band bits; Linux POLLRDHUP has no effect on our regular files.
            fd.events = @intCast(events & 7);
            if (events & 64 != 0) fd.events |= c.POLLRDNORM;
            if (events & 128 != 0) fd.events |= c.POLLRDBAND;
            if (events & 256 != 0) fd.events |= c.POLLWRNORM;
            if (events & 512 != 0) fd.events |= c.POLLWRBAND;
            fd.revents = 0;
            std.mem.writeInt(u16, row[6..8], if (guest >= 0 and fd.fd == -1) 32 else 0, .little);
            if (guest >= 0 and guest < l.pipes.len) if (l.pipes[@intCast(guest)]) |pipe| {
                const writing = l.open_flags[@intCast(guest)] & 3 == 1;
                const ready_events: u16 = if (writing)
                    @as(u16, if (pipe.used < Pipe.capacity) events & 0x104 else 0) | @as(u16, if (pipe.readers == 0) 8 else 0)
                else
                    @as(u16, if (pipe.used != 0) events & 0x41 else 0) | @as(u16, if (pipe.writers == 0) 16 else 0);
                std.mem.writeInt(u16, row[6..8], ready_events, .little);
                fd.fd = -1;
                continue;
            };
            if (guest >= 0 and guest < l.devices.len and l.devices[@intCast(guest)] != null) {
                const device = l.devices[@intCast(guest)].?;
                // shortcut: a nested epoll descriptor never reports readiness; poll its own events directly instead.
                const ready: u16 = switch (device.kind) {
                    .epoll => 0,
                    .eventfd => @as(u16, if (device.counter != 0) 0x41 else 0) | @as(u16, if (device.counter < std.math.maxInt(u64) - 1) 0x104 else 0),
                    else => 0x145,
                };
                std.mem.writeInt(u16, row[6..8], events & ready, .little);
                fd.fd = -1;
                continue;
            }
            // Linux regular files are always ready; Darwin poll may report NVAL for them.
            if (fd.fd >= 0) {
                const stat = host.statFd(fd.fd) catch return hostError();
                if (host.isRegular(stat.mode)) {
                    const ready_events = events & 0x145;
                    std.mem.writeInt(u16, row[6..8], ready_events, .little);
                    fd.fd = -1;
                }
            }
        }
        const ready = c.poll(fds.ptr, @intCast(count), 0);
        if (ready < 0) return hostError();
        var result: u64 = 0;
        for (fds, 0..) |fd, index| {
            const row = bytes[index * 8 ..][0..8];
            var events = std.mem.readInt(u16, row[6..8], .little) | (@as(u16, @bitCast(fd.revents)) & 63);
            if (fd.revents & c.POLLRDNORM != 0) events |= 64;
            if (fd.revents & c.POLLRDBAND != 0) events |= 128;
            if (fd.revents & c.POLLWRNORM != 0) events |= 256;
            if (fd.revents & c.POLLWRBAND != 0) events |= 512;
            events &= std.mem.readInt(u16, row[4..6], .little) | 56;
            std.mem.writeInt(u16, row[6..8], events, .little);
            result += @intFromBool(events != 0);
        }
        return result;
    }
    // Blocks the guest thread for `timeout_ns` (null waits forever) when nothing is ready yet.
    fn pollWait(l: *Linux, s: *State, ready: u64, timeout_ns: ?u64) !void {
        const metadata = l.threads.metadata();
        if (ready == 0 and (timeout_ns == null or timeout_ns.? != 0)) {
            const now = try host.nowNs();
            if (timeout_ns) |timeout| if (metadata.poll_deadline == null) {
                metadata.poll_deadline = now +| timeout;
            };
            const until = if (timeout_ns == null) std.math.maxInt(u64) else metadata.poll_deadline.?;
            if (now < until) {
                // ponytail: poll readiness every millisecond; add event-driven wakeups for measured latency needs.
                try l.threads.retryAfter(l.allocator, s.*, @min(now +| 1_000_000, until), false);
                return error.SyscallPending;
            }
        }
        metadata.poll_deadline = null;
    }
    fn guestTimeout(m: *Memory, address: u64, microseconds: bool) !?u64 {
        if (address == 0) return null;
        const sec: i64 = @bitCast(try m.readInt(address, 64, .read));
        const fraction: i64 = @bitCast(try m.readInt(address + 8, 64, .read));
        if (sec < 0 or fraction < 0 or fraction >= (if (microseconds) @as(i64, 1_000_000) else 1_000_000_000)) return error.InvalidTimeout;
        return @as(u64, @intCast(sec)) *| 1_000_000_000 +| @as(u64, @intCast(fraction)) * (if (microseconds) @as(u64, 1000) else 1);
    }
    // Linux eventfd: reads take the counter (or one, for semaphores), writes add; both wait at the limits.
    fn eventIO(l: *Linux, s: State, device: *Device, buf: []u8, writing: bool) !u64 {
        if (buf.len < 8) return negative(22);
        const limit = std.math.maxInt(u64) - 1;
        const value = if (writing) std.mem.readInt(u64, buf[0..8], .little) else 0;
        if (writing and value > limit) return negative(22);
        const ready = if (writing) value <= limit - device.counter else device.counter != 0;
        if (!ready) {
            if (device.status & 0x800 != 0) return negative(11);
            try l.threads.retryAfter(l.allocator, s, (try host.nowNs()) +| 1_000_000, false);
            return error.SyscallPending;
        }
        if (writing) {
            device.counter += value;
        } else {
            const taken = if (device.semaphore) 1 else device.counter;
            device.counter -= taken;
            std.mem.writeInt(u64, buf[0..8], taken, .little);
        }
        return 8;
    }
    fn streamIO(l: *Linux, s: State, index: u64, buf: []u8, writing: bool) !u64 {
        const fd = l.descriptor(index) orelse return negative(9);
        if (l.devices[@intCast(index)]) |device| {
            if (!device.permitsIO(writing)) return negative(9);
            if (device.kind == .eventfd) return l.eventIO(s, device, buf, writing);
            return if (writing) buf.len else device.read(buf);
        }
        var count = buf.len;
        if (l.pipes[@intCast(index)]) |pipe| {
            if (writing != (l.open_flags[@intCast(index)] & 3 == 1)) return negative(9);
            if (count == 0) return 0;
            if (writing and pipe.readers == 0) {
                l.queueSignal(13, Signals.makeInfo(13, 128, 0, 0, 0));
                return negative(32); // SIGPIPE stays within the guest; never signal the host.
            }
            const minimum = if (writing and count <= Pipe.capacity) count else 1;
            if (!pipe.ready(writing, minimum)) {
                if (pipe.status[@intFromBool(writing)] & 0x800 != 0) return negative(11);
                try l.threads.waitPipe(l.allocator, s, pipe, writing, minimum);
                return error.SyscallPending;
            }
            count = @min(count, if (writing) Pipe.capacity - pipe.used else pipe.used);
        }
        const result = if (writing) c.write(fd, buf.ptr, count) else c.read(fd, buf.ptr, count);
        if (result < 0) return hostError();
        if (l.pipes[@intCast(index)]) |pipe| {
            if (writing) pipe.used += @intCast(result) else pipe.used -= @intCast(result);
        }
        return @intCast(result);
    }
    pub fn arguments(s: State) [6]u64 {
        const regs: [6]u6 = switch (s.architecture) {
            .x86_64 => .{ 7, 6, 2, 10, 8, 9 },
            .riscv64 => .{ 10, 11, 12, 13, 14, 15 },
            .arm64 => .{ 0, 1, 2, 3, 4, 5 },
        };
        var args: [6]u64 = undefined;
        for (regs, 0..) |r, i| args[i] = s.get(r);
        return args;
    }
    pub fn pending(l: *Linux, s: *State, op: Operation) !void {
        // Retry the same trap after readiness; preserve the syscall number and every argument.
        s.pc -= if (s.architecture == .x86_64) @as(u64, 2) else 4;
        l.calls += 1;
        if (l.trace) try host.print(host.diagnostics, "syscall[{d}] {s}: waiting\n", .{ l.threads.id(), @tagName(op) });
    }
    pub fn complete(l: *Linux, s: *State, m: *Memory, op: Operation, args: [6]u64, result: u64) !void {
        s.set(if (s.architecture == .riscv64) 10 else 0, result);
        l.calls += 1;
        if (!l.trace) return;
        // Show the guest path for path-taking calls; unreadable strings are simply omitted.
        const path_arg: ?usize = switch (op) {
            .open, .stat, .lstat, .access, .readlink, .execve, .chdir, .mkdir, .unlink, .rmdir, .chmod, .statfs => 0,
            .openat, .newfstatat, .faccessat, .readlinkat, .statx, .mkdirat, .unlinkat, .fchmodat, .utimensat => 1,
            else => null,
        };
        var buffer: [256]u8 = undefined;
        var path: []const u8 = "";
        if (path_arg) |index| for (&buffer, 0..) |*byte, n| {
            byte.* = @truncate(m.readInt(args[index] +% n, 8, .read) catch break);
            if (byte.* == 0) {
                path = buffer[0..n];
                break;
            }
        };
        m.fault = null;
        // Multi-threaded guests tag each line with the calling thread's ID.
        var tag: [16]u8 = undefined;
        const thread = if (l.threads.records.items.len > 1) try std.fmt.bufPrint(&tag, "[{d}]", .{l.threads.id()}) else "";
        try host.print(host.diagnostics, "syscall{s} {s}({x}, {x}, {x}, {x}, {x}, {x}){s}{s}{s} = {d}\n", .{ thread, @tagName(op), args[0], args[1], args[2], args[3], args[4], args[5], if (path.len != 0) " \"" else "", path, if (path.len != 0) "\"" else "", @as(i64, @bitCast(result)) });
    }
    pub fn dispatch(l: *Linux, s: *State, m: *Memory) !void {
        const nr = if (s.architecture == .x86_64) s.get(0) else if (s.architecture == .riscv64) s.get(17) else s.get(8);
        l.last_number = nr;
        const args = arguments(s.*);
        const op = operation(s.*, nr) catch |err| if (l.enosys) .missing else return err;
        const result = l.invoke(s, m, op, args) catch |err| {
            if (err != error.SyscallPending) return err;
            try l.pending(s, op);
            return;
        };
        try l.complete(s, m, op, args, result);
    }
    pub fn resultForError(err: anyerror) !u64 {
        return switch (err) {
            error.UnmappedMemory, error.PermissionDenied, error.AddressOverflow, error.StringTooLong, error.BusError => negative(14),
            error.ArgumentListTooLong => negative(7),
            error.ProtectionLimit => negative(13),
            error.MemoryLimit, error.OutOfMemory => negative(12),
            error.InvalidMapping, error.OverlappingMapping => negative(22),
            error.DirectoryForkUnsupported, error.SharedMemoryForkUnsupported => negative(38),
            error.HostDescriptorCopyFailed => hostError(),
            error.NotDirectory => negative(20),
            error.SymbolicLinkLoop => negative(40),
            error.InvalidTimeout => negative(22),
            error.NameTooLong => negative(36),
            else => return err,
        };
    }
    /// Shared checked POSIX services; arguments and results use canonical Linux encodings.
    pub fn invoke(l: *Linux, s: *State, m: *Memory, op: Operation, args: [6]u64) !u64 {
        const result = l.perform(s, m, op, args) catch |err| blk: {
            if ((op == .poll or op == .ppoll or op == .select or op == .pselect6 or op == .epoll_wait) and err != error.SyscallPending) l.threads.metadata().poll_deadline = null;
            break :blk try resultForError(err);
        };
        m.fault = null;
        return result;
    }
    fn perform(l: *Linux, s: *State, m: *Memory, op: Operation, a: [6]u64) !u64 {
        switch (op) {
            .socket => return negative(97), // No supported socket families; use libc file fallbacks.
            // getsockname/getpeername/getsockopt: no guest descriptor is ever a socket.
            .socket_query => return if (l.descriptor(a[0]) == null) negative(9) else negative(88),
            .prctl => {
                const option: u32 = @truncate(a[0]);
                // Guest identity is unprivileged and its capability bounding set is empty, independently of the host.
                return switch (option) {
                    2 => blk: { // PR_GET_PDEATHSIG: no parent death signal can be set.
                        try m.writeInt(a[1], 32, 0);
                        break :blk 0;
                    },
                    38 => blk: { // PR_SET_NO_NEW_PRIVS: recorded only, since the guest never gains privileges.
                        if (a[1] != 1 or a[2] | a[3] | a[4] != 0) break :blk negative(22);
                        l.threads.metadata().no_new_privs = true;
                        break :blk 0;
                    },
                    39 => if (a[1] | a[2] | a[3] | a[4] != 0) negative(22) else @intFromBool(l.threads.metadata().no_new_privs), // PR_GET_NO_NEW_PRIVS
                    23 => if (a[1] <= 40) 0 else negative(22), // PR_CAPBSET_READ, through CAP_CHECKPOINT_RESTORE.
                    27 => 0, // PR_GET_SECUREBITS: no guest securebits are set.
                    24, 28 => negative(1), // Dropping the bounding set or setting securebits requires CAP_SETPCAP.
                    else => negative(22), // Other prctl facilities are outside the supported profile.
                };
            },
            .pipe, .pipe2 => {
                const flags: u32 = if (op == .pipe2) @truncate(a[1]) else 0;
                if (flags & ~@as(u32, 0x800 | 0x80000) != 0) return negative(22);
                var slots: [2]usize = undefined;
                var count: usize = 0;
                for (l.descriptors, 0..) |fd, i| if (fd == null) {
                    slots[count] = i;
                    count += 1;
                    if (count == 2) break;
                };
                if (count != 2) return negative(24);
                try m.prepareWrite(a[0], 8);
                var fds: [2]c_int = undefined;
                if (c.pipe(&fds) != 0) return hostError();
                var published = false;
                defer if (!published) {
                    for (fds) |fd| _ = c.close(fd);
                };
                for (fds) |fd| {
                    if (c.fcntl(fd, c.F_SETFD, @as(c_int, c.FD_CLOEXEC)) < 0 or c.fcntl(fd, c.F_SETFL, @as(c_int, c.O_NONBLOCK)) < 0) return hostError();
                }
                const pipe = try l.allocator.create(Pipe);
                errdefer l.allocator.destroy(pipe);
                pipe.* = .{ .allocator = l.allocator, .status = .{ flags & 0x800, flags & 0x800 | 1 } };
                var output: [8]u8 = undefined;
                std.mem.writeInt(u32, output[0..4], @intCast(slots[0]), .little);
                std.mem.writeInt(u32, output[4..8], @intCast(slots[1]), .little);
                try m.write(a[0], &output);
                for (slots, fds, 0..) |slot, fd, end| {
                    l.descriptors[slot] = fd;
                    l.borrowed[slot] = false;
                    l.fd_flags[slot] = @intFromBool(flags & 0x80000 != 0);
                    l.open_flags[slot] = (flags & 0x800) | end;
                    l.attachPipe(slot, pipe);
                }
                published = true;
                return 0;
            },
            .execve => return error.ProcessExec,
            .kill => return error.ProcessSignal,
            .fork => return error.ProcessFork,
            .wait4, .waitid => return error.ProcessWait,
            .clone => {
                const flags: u32 = @truncate(a[0]);
                if (flags & ~@as(u32, 0x1200000) == 17 and a[1] == 0) {
                    const child_tid = if (s.architecture == .x86_64) a[3] else a[4];
                    l.fork_set_tid = if (flags & 0x1000000 != 0) child_tid else 0;
                    l.fork_clear_tid = if (flags & 0x200000 != 0) child_tid else 0;
                    return error.ProcessFork;
                }
                // A CLONE_VM|CLONE_VFORK child may only exec or exit, so a full copy serves it: posix_spawn passes its
                // own stack, Go's os/exec keeps the parent's (stack 0), which the copy gives the child privately.
                if (@as(u32, @truncate(a[0])) == 0x4100 | 17) {
                    l.fork_stack = a[1];
                    return error.ProcessFork;
                }
                return l.threads.clone(l.allocator, s.*, m, a);
            },
            .clone3 => return negative(38),
            .futex => return l.threads.futex(l.allocator, s.*, m, a),
            .nanosleep => return l.threads.sleep(l.allocator, s.*, m, 1, 0, a[0], a[1]),
            .clock_nanosleep => return l.threads.sleep(l.allocator, s.*, m, @truncate(a[0]), @truncate(a[1]), a[2], a[3]),
            // shortcut: sessions and process groups are not modelled; the caller simply leads a new session.
            .setsid => return l.pid,
            // setfsuid/setfsgid report the previous ID; the fixed guest identity 1000 never changes.
            .setfsid => return process.identity,
            // The guest user 1000 holds no Linux capabilities, so every set reads as empty and nothing can be raised.
            .capget => {
                const version: u32 = @truncate(try m.readInt(a[0], 32, .read));
                const words: u64 = switch (version) {
                    0x19980330 => 1,
                    0x20071026, 0x20080522 => 2,
                    else => {
                        try m.writeInt(a[0], 32, 0x20080522);
                        return if (a[1] == 0) 0 else negative(22);
                    },
                };
                const pid: u32 = @truncate(try m.readInt(a[0] + 4, 32, .read));
                if (pid != 0 and pid != l.pid) return negative(3);
                const empty: [24]u8 = @splat(0);
                if (a[1] != 0) try m.write(a[1], empty[0..@intCast(words * 12)]);
                return 0;
            },
            .capset => return negative(1),
            // The single virtual CPU always runs the guest, so its elapsed time is its user time; children are not accounted.
            // Process groups and sessions are not modelled: like /proc, every guest process is in group and session 1.
            .getpgrp => return 1,
            .flock => {
                const fd = l.descriptor(a[0]) orelse return negative(9);
                const operation_bits: u32 = @truncate(a[1]);
                const kind = operation_bits & ~@as(u32, 4);
                if (kind != 1 and kind != 2 and kind != 8) return negative(22);
                if (fd == Device.fd or l.pipes[@intCast(a[0])] != null) return 0; // Guest-internal objects have no other lockers.
                // Never block the host: a waiting guest thread retries, so other guest threads keep running.
                const host_op: c_int = (if (kind == 1) c.LOCK_SH else if (kind == 2) c.LOCK_EX else c.LOCK_UN) | c.LOCK_NB;
                if (c.flock(fd, host_op) == 0) return 0;
                if (host.errno() != c.EWOULDBLOCK or operation_bits & 4 != 0) return hostError();
                try l.threads.retryAfter(l.allocator, s.*, (try host.nowNs()) +| 1_000_000, false);
                return error.SyscallPending;
            },
            .epoll_create => {
                const flags = if (l.last_number == 213) 0 else a[0];
                if (l.last_number == 213 and @as(i32, @bitCast(@as(u32, @truncate(a[0])))) <= 0) return negative(22);
                if (flags & ~@as(u64, 0x80000) != 0) return negative(22);
                const device = try Device.create(l.allocator, .{ .kind = .epoll }, 2, null);
                const slot = l.register(Device.fd, 2 | (flags & 0x80000), 0);
                if (slot >= l.devices.len) {
                    device.release();
                    return slot;
                }
                l.attachDevice(@intCast(slot), device);
                device.release();
                return slot;
            },
            .epoll_ctl => {
                const epoll = l.epollDevice(a[0]) orelse return if (l.descriptor(a[0]) == null) negative(9) else negative(22);
                const fd: u32 = @truncate(a[2]);
                if (l.descriptor(fd) == null) return negative(9);
                if (fd == @as(u32, @truncate(a[0]))) return negative(22);
                if (l.devices[fd] == null and l.pipes[fd] == null) {
                    const stat = host.statFd(l.descriptor(fd).?) catch return hostError();
                    if (host.isRegular(stat.mode) or host.isDirectory(stat.mode)) return negative(1);
                }
                const index = for (epoll.interests.items, 0..) |interest, i| {
                    if (interest.fd == fd) break i;
                } else null;
                switch (a[1]) {
                    1, 3 => {
                        const x86 = s.architecture == .x86_64;
                        const events: u32 = @truncate(try m.readInt(a[3], 32, .read));
                        const data = try m.readInt(a[3] + if (x86) @as(u64, 4) else 8, 64, .read);
                        const interest = Device.Interest{ .fd = fd, .events = events, .data = data };
                        if (a[1] == 1) {
                            if (index != null) return negative(17);
                            if (epoll.interests.items.len >= l.descriptors.len) return negative(28);
                            try epoll.interests.append(l.allocator, interest);
                        } else epoll.interests.items[index orelse return negative(2)] = interest;
                    },
                    2 => _ = epoll.interests.swapRemove(index orelse return negative(2)),
                    else => return negative(22),
                }
                return 0;
            },
            .epoll_wait => {
                const epoll = l.epollDevice(a[0]) orelse return if (l.descriptor(a[0]) == null) negative(9) else negative(22);
                const capacity: i32 = @bitCast(@as(u32, @truncate(a[2])));
                if (capacity <= 0) return negative(22);
                const x86 = s.architecture == .x86_64;
                const record: u64 = if (x86) 12 else 16;
                try m.prepareWrite(a[1], @intCast(@as(u64, @intCast(capacity)) * record));
                // Descriptors closed since registration leave the interest list, as their file descriptions would.
                var i: usize = 0;
                while (i < epoll.interests.items.len) {
                    if (l.descriptor(epoll.interests.items[i].fd) == null) _ = epoll.interests.swapRemove(i) else i += 1;
                }
                var rows: [64 * 8]u8 = undefined;
                const items = epoll.interests.items;
                for (items, 0..) |interest, n| {
                    std.mem.writeInt(i32, rows[n * 8 ..][0..4], @intCast(interest.fd), .little);
                    std.mem.writeInt(u16, rows[n * 8 + 4 ..][0..2], @truncate(interest.events & 0x3ff), .little);
                }
                const polled = try l.pollRows(rows[0 .. items.len * 8]);
                if (@as(i64, @bitCast(polled)) < 0) return polled;
                // shortcut: EPOLLET is level-triggered here; correct edge-triggered readers drain to EAGAIN anyway.
                var ready: u64 = 0;
                for (items, 0..) |*interest, n| {
                    const revents = std.mem.readInt(u16, rows[n * 8 + 6 ..][0..2], .little) & ~@as(u16, 32);
                    if (revents == 0 or ready == @as(u64, @intCast(capacity))) continue;
                    const out = a[1] + ready * record;
                    try m.writeInt(out, 32, revents);
                    if (!x86) try m.writeInt(out + 4, 32, 0);
                    try m.writeInt(out + if (x86) @as(u64, 4) else 8, 64, interest.data);
                    if (interest.events & (1 << 30) != 0) interest.events = 0; // EPOLLONESHOT disarms until EPOLL_CTL_MOD.
                    ready += 1;
                }
                const milliseconds: i32 = @bitCast(@as(u32, @truncate(a[3])));
                const timeout: ?u64 = if (l.last_number == 441) try guestTimeout(m, a[4], false) else if (milliseconds < 0) null else @as(u64, @intCast(milliseconds)) * 1_000_000;
                try l.pollWait(s, ready, timeout);
                return ready;
            },
            .tkill, .tgkill => {
                const tid: u32 = @truncate(if (op == .tkill) a[0] else a[1]);
                const sig: u64 = if (op == .tkill) a[1] else a[2];
                const group: i32 = @bitCast(@as(u32, @truncate(a[0])));
                if (tid == 0 or @as(i32, @bitCast(tid)) < 0 or sig > 64 or (op == .tgkill and group <= 0)) return negative(22);
                if (op == .tgkill and group != l.pid) return negative(3);
                if (tid != l.pid and !l.threads.contains(tid)) return negative(3);
                if (sig == 0) return 0;
                if (sig >= 32 or sig >= 18 and sig <= 22) return negative(38);
                // shortcut: thread-directed signals are queued process-wide, so any thread not blocking one may handle it.
                const si_tkill: i32 = -6;
                l.queueSignal(@intCast(sig), Signals.makeInfo(@intCast(sig), si_tkill, l.pid, 1000, 0));
                return 0;
            },
            .eventfd => {
                // eventfd (no flags argument) arrives with a zero second register on x86-64 only via eventfd2.
                const flags = if (l.last_number == 284) 0 else a[1];
                if (flags & ~@as(u64, 1 | 0x800 | 0x80000) != 0) return negative(22);
                const device = try Device.create(l.allocator, .{ .kind = .eventfd }, 2 | (flags & 0x800), null);
                device.counter = @as(u32, @truncate(a[0]));
                device.semaphore = flags & 1 != 0;
                const slot = l.register(Device.fd, 2 | (flags & (0x800 | 0x80000)), 0);
                if (slot >= l.devices.len) {
                    device.release();
                    return slot;
                }
                l.attachDevice(@intCast(slot), device);
                device.release();
                return slot;
            },
            .getpgid, .getsid => {
                const pid: u32 = @truncate(a[0]);
                if (pid != 0 and pid != l.pid and (l.proc_table == null or l.proc_table.?.find(pid) == null)) return negative(3);
                return 1;
            },
            .setpgid => return if (a[1] == 0 or a[1] == 1) 0 else negative(1),
            .getrusage => {
                const who: i32 = @bitCast(@as(u32, @truncate(a[0])));
                if (who != 0 and who != 1 and who != -1) return negative(22);
                var usage: [144]u8 = @splat(0);
                if (who != -1) {
                    const elapsed = (try host.nowNs()) -| l.start_ns;
                    put(&usage, 0, 64, elapsed / 1_000_000_000);
                    put(&usage, 8, 64, elapsed % 1_000_000_000 / 1000);
                    put(&usage, 32, 64, m.used / 1024); // ru_maxrss in KiB
                }
                try m.write(a[1], &usage);
                return 0;
            },
            .getrlimit => return l.perform(s, m, .prlimit64, .{ 0, a[0], 0, a[1], 0, 0 }),
            .sched_yield => {
                l.threads.yield_pending = true;
                return 0;
            },
            // Guest threads run serially on one host thread, so global and private barriers are already satisfied.
            .membarrier => {
                const supported: u64 = 1 | 8 | 16; // GLOBAL, PRIVATE_EXPEDITED, REGISTER_PRIVATE_EXPEDITED
                if (a[1] != 0) return negative(22);
                if (a[0] == 0) return supported;
                return if (a[0] & supported == a[0] and @popCount(a[0]) == 1) 0 else negative(22);
            },
            .sigaltstack => {
                var previous = l.threads.metadata().alternate_stack;
                const base = std.mem.readInt(u64, previous[0..8], .little);
                const size = std.mem.readInt(u64, previous[16..24], .little);
                const flags = std.mem.readInt(u32, previous[8..12], .little);
                const sp = s.get(s.stackRegister());
                const active = flags & 0x80000002 == 0 and sp > base and sp - base <= size;
                if (active) put(&previous, 8, 32, flags | 1);
                var next = l.threads.metadata().alternate_stack;
                if (a[0] != 0) {
                    try m.read(a[0], &next, .read);
                    if (active) return negative(1);
                    const new_flags = std.mem.readInt(u32, next[8..12], .little);
                    if (new_flags & ~@as(u32, 0x80000003) != 0 or new_flags & 3 == 3) return negative(22);
                    if (new_flags & 2 != 0) {
                        next = @splat(0);
                        put(&next, 8, 32, 2);
                    } else {
                        if (std.mem.readInt(u64, next[16..24], .little) < (if (s.architecture == .arm64) @as(u64, 5120) else 2048)) return negative(12);
                        put(&next, 8, 32, new_flags & 0x80000000);
                        put(&next, 12, 32, 0);
                    }
                }
                if (a[1] != 0) try m.write(a[1], &previous);
                l.threads.metadata().alternate_stack = next;
                return 0;
            },
            // shortcut: ppoll/pselect6 ignore the temporary signal mask; apply it if an app relies on atomic unmasking.
            .poll, .ppoll => {
                if (a[1] > l.descriptors.len) return negative(22);
                const count: usize = @intCast(a[1]);
                const bytes = try l.allocator.alloc(u8, count * 8);
                defer l.allocator.free(bytes);
                try m.read(a[0], bytes, .read);
                try m.prepareWrite(a[0], bytes.len);
                const result = try l.pollRows(bytes);
                if (@as(i64, @bitCast(result)) < 0) return result;
                const milliseconds: i32 = @bitCast(@as(u32, @truncate(a[2])));
                const timeout = if (op == .ppoll) try guestTimeout(m, a[2], false) else if (milliseconds < 0) null else @as(u64, @intCast(milliseconds)) * 1_000_000;
                try l.pollWait(s, result, timeout);
                try m.write(a[0], bytes);
                return result;
            },
            .select, .pselect6 => {
                if (a[0] > 1024) return negative(22);
                const nfds: usize = @intCast(a[0]);
                const size = (nfds + 63) / 64 * 8;
                var sets: [3][128]u8 = @splat(@splat(0));
                for (0..3) |n| if (a[1 + n] != 0) {
                    try m.read(a[1 + n], sets[n][0..size], .read);
                    try m.prepareWrite(a[1 + n], size);
                };
                var rows: [64 * 8]u8 = undefined;
                var fds: [64]usize = undefined;
                var count: usize = 0;
                for (0..nfds) |fd| {
                    var events: u16 = 0;
                    for ([_]u16{ 1, 4, 2 }, 0..) |event, n| if (sets[n][fd / 8] & (@as(u8, 1) << @intCast(fd % 8)) != 0) {
                        events |= event;
                    };
                    if (events == 0) continue;
                    if (fd >= l.descriptors.len or l.descriptors[fd] == null) return negative(9);
                    std.mem.writeInt(i32, rows[count * 8 ..][0..4], @intCast(fd), .little);
                    std.mem.writeInt(u16, rows[count * 8 + 4 ..][0..2], events, .little);
                    fds[count] = fd;
                    count += 1;
                }
                const ready_rows = try l.pollRows(rows[0 .. count * 8]);
                if (@as(i64, @bitCast(ready_rows)) < 0) return ready_rows;
                var ready: u64 = 0;
                var results: [3][128]u8 = @splat(@splat(0));
                for (fds[0..count], 0..) |fd, row| {
                    const revents = std.mem.readInt(u16, rows[row * 8 + 6 ..][0..2], .little);
                    if (revents & 32 != 0) return negative(9);
                    // Linux select reports hang-ups and errors as readable, errors as writable.
                    for ([_]u16{ 1 | 8 | 16, 4 | 8, 2 }, 0..) |event, n| if (sets[n][fd / 8] & (@as(u8, 1) << @intCast(fd % 8)) != 0 and revents & event != 0) {
                        results[n][fd / 8] |= @as(u8, 1) << @intCast(fd % 8);
                        ready += 1;
                    };
                }
                try l.pollWait(s, ready, try guestTimeout(m, a[4], op == .select));
                for (0..3) |n| if (a[1 + n] != 0) try m.write(a[1 + n], results[n][0..size]);
                return ready;
            },
            .prlimit64 => {
                if (a[1] >= 16) return negative(22);
                const pid: u32 = @truncate(a[0]);
                if (pid != 0 and pid != l.pid) return negative(3);
                if (a[2] != 0) return negative(38); // Limit mutation remains unsupported.
                const limit: u64 = switch (a[1]) {
                    3 => @import("../process.zig").stack_size,
                    7 => l.descriptors.len,
                    9 => std.math.maxInt(u64), // RLIMIT_AS: reservations are free; accessible memory is limited separately.
                    else => return negative(38),
                };
                if (a[3] != 0) {
                    var bytes: [16]u8 = undefined;
                    std.mem.writeInt(u64, bytes[0..8], limit, .little);
                    std.mem.writeInt(u64, bytes[8..16], limit, .little);
                    try m.write(a[3], &bytes);
                }
                return 0;
            },
            // Optional capabilities remain unavailable; libc can use its error fallbacks.
            .set_robust_list, .rseq, .timer_create, .io_uring, .pidfd => return negative(38),
            .madvise => {
                if (a[0] % l.page_size != 0) return negative(22);
                if (a[1] == 0) return 0;
                const size: usize = @intCast(std.mem.alignForward(u64, @min(a[1], address_space), l.page_size));
                switch (a[2]) {
                    // Placement, fork, huge-page, dump and reclaim hints: nothing to change in this memory model.
                    0, 1, 2, 3, 8, 10, 11, 12, 13, 14, 15, 16, 17, 20, 21 => {
                        return if (m.mapped(a[0], size)) 0 else negative(12);
                    },
                    4 => {
                        m.discard(a[0], size) catch |err| return if (err == error.UnmappedMemory) negative(12) else err;
                        return 0;
                    },
                    else => return negative(22),
                }
            },
            .fadvise64 => {
                const number: u32 = @truncate(a[0]);
                const fd = l.descriptor(number) orelse return negative(9);
                if (l.pipes[number] != null) return negative(29);
                if (fd != Device.fd) {
                    const stat = host.statFd(fd) catch return hostError();
                    if (stat.mode & 0o170000 == 0o010000) return negative(29);
                }
                const advice: i32 = @bitCast(@as(u32, @truncate(a[3])));
                if (@as(i64, @bitCast(a[2])) < 0 or advice < 0 or advice > 5) return negative(22);
                // ponytail: guest I/O has no page-cache policy; accept validated, nonbinding hints until cache tuning is measurable.
                return 0;
            },
            .sendfile => return negative(38), // No accelerated transfer; guests can fall back to read/write.
            .rt_sigaction => {
                const sig: u32 = @truncate(a[0]);
                if (a[3] != 8 or sig == 0 or sig > 64 or (a[1] != 0 and (sig == 9 or sig == 19))) return negative(22);
                const size: usize = if (s.architecture == .riscv64) 24 else 32;
                const mask_offset: usize = if (s.architecture == .riscv64) 16 else 24;
                const previous = l.signal_actions[sig - 1];
                if (a[1] != 0) {
                    var action: [32]u8 = @splat(0);
                    try m.read(a[1], action[0..size], .read);
                    const flags = std.mem.readInt(u64, action[8..16], .little);
                    const supported: u64 = if (s.architecture == .riscv64) 0xd8000007 else 0xdc000007;
                    put(&action, 8, 64, flags & supported);
                    const mask = std.mem.readInt(u64, action[mask_offset..][0..8], .little);
                    put(&action, mask_offset, 64, mask & ~@as(u64, 0x40100));
                    l.signal_actions[sig - 1] = action;
                    if (std.mem.readInt(u64, action[0..8], .little) == 1) l.signal_pending &= ~(@as(u64, 1) << @as(u6, @intCast(sig - 1)));
                }
                if (a[2] != 0) try m.write(a[2], previous[0..size]);
                return 0;
            },
            .rt_sigpending => {
                if (a[1] != 8) return negative(22);
                try m.writeInt(a[0], 64, l.signal_pending & l.threads.metadata().signal_mask);
                return 0;
            },
            .rt_sigsuspend => {
                if (a[1] != 8) return negative(22);
                const mask = (try m.readInt(a[0], 64, .read)) & ~Signals.unblockable;
                try l.threads.waitSignal(l.allocator, s.*, mask);
                return negative(4); // Visible only after a real caught signal wakes this context.
            },
            .rt_sigreturn => {
                const restored = Signals.restore(s, m) catch return error.InvalidSignalContext;
                l.threads.metadata().signal_mask = restored.mask;
                l.threads.metadata().alternate_stack = restored.alternate_stack;
                l.threads.metadata().poll_deadline = null;
                return s.get(if (s.architecture == .riscv64) 10 else 0);
            },
            .rt_sigprocmask => {
                if (a[3] != 8) return negative(22);
                const previous = l.threads.metadata().signal_mask;
                if (a[1] != 0) {
                    const mask = (try m.readInt(a[1], 64, .read)) & ~@as(u64, 0x40100);
                    l.threads.metadata().signal_mask = switch (@as(u32, @truncate(a[0]))) {
                        0 => previous | mask,
                        1 => previous & ~mask,
                        2 => mask,
                        else => return negative(22),
                    };
                }
                if (a[2] != 0) try m.writeInt(a[2], 64, previous);
                return 0;
            },
            .dup, .dup2, .dup3 => {
                const index: u32 = @truncate(a[0]);
                const target: u32 = @truncate(a[1]);
                const flags: u32 = if (op == .dup3) @truncate(a[2]) else 0;
                if (op == .dup3 and (flags & ~@as(u32, 0x80000) != 0 or index == target)) return negative(22);
                const fd = l.descriptor(index) orelse return negative(9);
                if (op != .dup) {
                    if (target >= l.descriptors.len) return negative(9);
                    if (index == target) return index;
                }
                const copy = try copyDescriptor(fd);
                if (op != .dup) _ = l.closeDescriptor(target);
                const slot = l.register(copy, l.open_flags[index] & ~@as(u64, 0x80000) | flags, if (op != .dup) target else 0);
                if (slot < l.pipes.len) if (l.pipes[index]) |pipe| l.attachPipe(@intCast(slot), pipe);
                if (slot < l.devices.len) if (l.devices[index]) |device| l.attachDevice(@intCast(slot), device);
                return slot;
            },
            .fcntl => {
                const fd = l.descriptor(a[0]) orelse return negative(9);
                const index: usize = @intCast(a[0]);
                switch (a[1]) {
                    0, 1030 => {
                        const minimum: i32 = @bitCast(@as(u32, @truncate(a[2])));
                        if (minimum < 0 or minimum >= l.descriptors.len) return negative(22);
                        // Host descriptors always stay private; guest FD_CLOEXEC is separate metadata.
                        const copy = try copyDescriptor(fd);
                        const flags = (l.open_flags[index] & ~@as(u64, 0x80000)) | @as(u64, if (a[1] == 1030) 0x80000 else 0);
                        const slot = l.register(copy, flags, @intCast(minimum));
                        if (slot < l.pipes.len) if (l.pipes[index]) |pipe| l.attachPipe(@intCast(slot), pipe);
                        if (slot < l.devices.len) if (l.devices[index]) |device| l.attachDevice(@intCast(slot), device);
                        return slot;
                    },
                    1 => return l.fd_flags[index],
                    2 => {
                        l.fd_flags[index] = @truncate(a[2] & 1);
                        return 0;
                    },
                    3 => return if (l.devices[index]) |device| device.status else if (l.pipes[index]) |pipe| pipe.status[@intFromBool(l.open_flags[index] & 3 == 1)] else l.open_flags[index] & ~@as(u64, 64 | 128 | 512 | 0x80000),
                    4 => {
                        const flags: u32 = @truncate(a[2]);
                        if (flags & (0x2000 | 0x4000) != 0) return negative(38); // Asynchronous notification and packet pipes need separate implementations.
                        if (l.devices[index]) |device| {
                            device.status = (device.status & ~@as(u64, 0x400 | 0x800)) | (flags & (0x400 | 0x800));
                            return 0;
                        }
                        if (l.pipes[index]) |pipe| {
                            const end = @intFromBool(l.open_flags[index] & 3 == 1);
                            pipe.status[end] = @as(u32, end) | (flags & (0x400 | 0x800));
                            return 0;
                        }
                        // Inherited host stdio keeps its host flags so a guest can never leave the user's terminal
                        // or shell pipe non-blocking; descriptors the guest opened take O_NONBLOCK/O_APPEND for real.
                        if (!l.borrowed[index]) {
                            const current = c.fcntl(fd, c.F_GETFL);
                            if (current < 0) return hostError();
                            var host_flags = current & ~@as(c_int, c.O_NONBLOCK | c.O_APPEND);
                            if (flags & 0x800 != 0) host_flags |= c.O_NONBLOCK;
                            if (flags & 0x400 != 0) host_flags |= c.O_APPEND;
                            if (c.fcntl(fd, c.F_SETFL, host_flags) < 0) return hostError();
                        }
                        l.open_flags[index] = (l.open_flags[index] & ~@as(u64, 0x400 | 0x800)) | (flags & (0x400 | 0x800));
                        return 0;
                    },
                    5, 6 => {
                        if (fd == Device.fd) return negative(38); // Device record locks are outside the supported profile.
                        var bytes: [32]u8 = undefined;
                        try m.read(a[2], &bytes, .read);
                        if (a[1] == 5) try m.check(a[2], bytes.len, .write);
                        const kind = std.mem.readInt(u16, bytes[0..2], .little);
                        const whence = std.mem.readInt(u16, bytes[2..4], .little);
                        var lock = std.mem.zeroes(c.struct_flock);
                        lock.l_type = switch (kind) {
                            0 => c.F_RDLCK,
                            1 => c.F_WRLCK,
                            2 => c.F_UNLCK,
                            else => return negative(22),
                        };
                        lock.l_whence = switch (whence) {
                            0 => c.SEEK_SET,
                            1 => c.SEEK_CUR,
                            2 => c.SEEK_END,
                            else => return negative(22),
                        };
                        lock.l_start = @bitCast(std.mem.readInt(u64, bytes[8..16], .little));
                        lock.l_len = @bitCast(std.mem.readInt(u64, bytes[16..24], .little));
                        if (c.fcntl(fd, @as(c_int, if (a[1] == 5) c.F_GETLK else c.F_SETLK), &lock) < 0) return hostError();
                        if (a[1] == 5) {
                            put(&bytes, 0, 16, if (lock.l_type == c.F_RDLCK) 0 else if (lock.l_type == c.F_WRLCK) 1 else 2);
                            // Linux leaves the remaining fields unchanged when there is no conflict.
                            if (lock.l_type != c.F_UNLCK) {
                                put(&bytes, 2, 16, if (lock.l_whence == c.SEEK_SET) 0 else if (lock.l_whence == c.SEEK_CUR) 1 else 2);
                                put(&bytes, 8, 64, @bitCast(lock.l_start));
                                put(&bytes, 16, 64, @bitCast(lock.l_len));
                                put(&bytes, 24, 32, @as(u32, @bitCast(lock.l_pid)));
                            }
                            try m.write(a[2], &bytes);
                        }
                        return 0;
                    },
                    else => return negative(22),
                }
            },
            .getdents64 => {
                const fd = l.descriptor(a[0]) orelse return negative(9);
                if (a[2] == 0 or a[2] > 1024 * 1024) return negative(22);
                try m.check(a[1], @intCast(a[2]), .write);
                const index: usize = @intCast(a[0]);
                if (l.devices[index]) |device| {
                    if (!device.isDirectory()) return negative(20);
                    var done: u64 = 0;
                    while (device.dirEntryCount() > device.offset) {
                        const entry_index: usize = @intCast(device.offset);
                        const entry = device.dirEntry(entry_index) orelse break;
                        var pid_name: [10]u8 = undefined;
                        const name = if (entry.pid != 0) try std.fmt.bufPrint(&pid_name, "{d}", .{entry.pid}) else entry.name;
                        const size = std.mem.alignForward(usize, 20 + name.len, 8);
                        if (size > a[2] - done) {
                            if (done == 0) return negative(22);
                            break;
                        }
                        var bytes: [280]u8 = @splat(0);
                        put(&bytes, 0, 64, entry.inode);
                        put(&bytes, 8, 64, entry_index + 1);
                        put(&bytes, 16, 16, size);
                        bytes[18] = entry.kind;
                        @memcpy(bytes[19..][0..name.len], name);
                        try m.write(a[1] + done, bytes[0..size]);
                        done += size;
                        device.offset += 1;
                    }
                    return done;
                }
                if (fd == Device.fd) return negative(20);
                if (!l.allow_files) return negative(13);
                if (l.directories[index] == null) {
                    const copy = c.dup(fd);
                    if (copy < 0) return hostError();
                    const dir = c.fdopendir(copy);
                    if (dir == null) {
                        const result = hostError();
                        _ = c.close(copy);
                        return result;
                    }
                    l.directories[index] = dir;
                }
                const dir = l.directories[index].?;
                var done: u64 = 0;
                while (true) {
                    const before = c.telldir(dir);
                    if (before < 0) return hostError();
                    host.resetErrno();
                    const entry = c.readdir(dir);
                    if (entry == null) {
                        if (host.errno() != 0 and done == 0) return hostError();
                        break;
                    }
                    const raw: []const u8 = entry.*.d_name[0..];
                    const name = raw[0 .. std.mem.indexOfScalar(u8, raw, 0) orelse return error.InvalidHostDirectoryEntry];
                    if (name.len > 255) return error.HostDirectoryEntryTooLong;
                    const size = std.mem.alignForward(usize, 20 + name.len, 8);
                    if (size > a[2] - done) {
                        c.seekdir(dir, before);
                        if (done == 0) return negative(22);
                        break;
                    }
                    var bytes: [280]u8 = @splat(0);
                    put(&bytes, 0, 64, entry.*.d_ino);
                    const after = c.telldir(dir);
                    if (after < 0) {
                        c.seekdir(dir, before);
                        return hostError();
                    }
                    put(&bytes, 8, 64, @intCast(after));
                    put(&bytes, 16, 16, size);
                    bytes[18] = entry.*.d_type;
                    @memcpy(bytes[19..][0..name.len], name);
                    try m.write(a[1] + done, bytes[0..size]);
                    done += size;
                }
                return done;
            },
            .getuid => return process.identity,
            .missing => return negative(38),
            .getresuid => {
                try m.check(a[0], 4, .write);
                try m.check(a[1], 4, .write);
                for (a[0..3]) |pointer| try m.writeInt(pointer, 32, process.identity);
                return 0;
            },
            .getgroups => {
                // ponytail: no supplementary groups in the fixed identity model; track groups with mutable credentials.
                const size: i32 = @bitCast(@as(u32, @truncate(a[0])));
                return if (size < 0) negative(22) else 0;
            },
            .setuid, .setgid => {
                // ponytail: fixed unprivileged IDs; track credentials when guest identity changes are supported.
                const id: u32 = @truncate(a[0]);
                return if (id == 0xffffffff) negative(22) else if (id == process.identity) 0 else negative(1);
            },
            .sched_getaffinity => {
                if (!l.threads.contains(a[0])) return negative(3);
                if (a[1] < 8) return negative(22);
                try m.writeInt(a[2], 64, 1);
                return 8;
            },
            .arch_prctl => {
                if (a[0] == 0x1002 or a[0] == 0x1001) {
                    if (a[1] >= 0x800000000000) return negative(1);
                    if (a[0] == 0x1002) s.fs_base = a[1] else s.gs_base = a[1];
                    return 0;
                }
                if (a[0] == 0x1003 or a[0] == 0x1004) {
                    try m.writeInt(a[1], 64, if (a[0] == 0x1003) s.fs_base else s.gs_base);
                    return 0;
                }
                return negative(22);
            },
            .set_tid_address => {
                l.threads.metadata().clear_tid = a[0];
                return l.threads.id();
            },
            .ioctl => {
                if (l.descriptor(a[0]) == null) return negative(9);
                switch (@as(u32, @truncate(a[1]))) {
                    // FIONBIO toggles O_NONBLOCK exactly like fcntl(F_SETFL); FIONCLEX/FIOCLEX set FD_CLOEXEC.
                    0x5421 => {
                        const on = try m.readInt(a[2], 32, .read) != 0;
                        const status = l.open_flags[@intCast(a[0])];
                        return l.perform(s, m, .fcntl, .{ a[0], 4, if (on) status | 0x800 else status & ~@as(u64, 0x800), 0, 0, 0 });
                    },
                    0x5450, 0x5451 => return l.perform(s, m, .fcntl, .{ a[0], 2, @intFromBool(a[1] & 0xffffffff == 0x5451), 0, 0, 0 }),
                    else => {},
                }
                if (l.pipes[@intCast(a[0])]) |pipe| if (@as(u32, @truncate(a[1])) == 0x541b) {
                    try m.writeInt(a[2], 32, pipe.used);
                    return 0;
                };
                const fd = l.descriptor(a[0]).?;
                if (fd == Device.fd or c.isatty(fd) == 0) return negative(25);
                const terminal = @import("../linux_terminal.zig");
                const request: u32 = @truncate(a[1]);
                if (request == terminal.tiocgwinsz) {
                    var size: c.struct_winsize = undefined;
                    if (c.ioctl(fd, c.TIOCGWINSZ, &size) < 0) return hostError();
                    var bytes: [8]u8 = undefined;
                    for ([_]u16{ size.ws_row, size.ws_col, size.ws_xpixel, size.ws_ypixel }, 0..) |value, n| std.mem.writeInt(u16, bytes[n * 2 ..][0..2], value, .little);
                    try m.write(a[2], &bytes);
                    return 0;
                }
                switch (request) {
                    // TCSBRK (0 drains, like tcdrain), TCXONC and TCFLSH map to the host terminal.
                    0x5409 => return if ((if (a[2] == 0) c.tcdrain(fd) else 0) < 0) hostError() else 0,
                    0x540a => return if (a[2] > 3 or c.tcflow(fd, @intCast(a[2] + 1)) < 0) negative(22) else 0,
                    0x540b => {
                        const queues = [_]c_int{ c.TCIFLUSH, c.TCOFLUSH, c.TCIOFLUSH };
                        if (a[2] > 2) return negative(22);
                        return if (c.tcflush(fd, queues[@intCast(a[2])]) < 0) hostError() else 0;
                    },
                    // Process groups are not modelled: the guest's group 1 is always the foreground group.
                    0x540f => {
                        try m.writeInt(a[2], 32, 1);
                        return 0;
                    },
                    0x5410 => return if (try m.readInt(a[2], 32, .read) == 1) 0 else negative(1),
                    else => {},
                }
                if (request < terminal.tcgets or request > terminal.tcsets + 2) return negative(25);
                var current: c.struct_termios = undefined;
                if (c.tcgetattr(fd, &current) != 0) return hostError();
                if (request == terminal.tcgets) {
                    try m.write(a[2], &terminal.encode(current));
                    return 0;
                }
                var bytes: [36]u8 = undefined;
                try m.read(a[2], &bytes, .read);
                const actions = [_]c_int{ c.TCSANOW, c.TCSADRAIN, c.TCSAFLUSH };
                const updated = terminal.decode(bytes, current);
                return if (c.tcsetattr(fd, actions[request - terminal.tcsets], &updated) != 0) hostError() else 0;
            },
            .readv, .writev => {
                if (l.descriptor(a[0]) == null) return negative(9);
                if (a[2] > 1024) return negative(22);
                try m.check(a[1], @intCast(a[2] * 16), .read);
                const device = l.devices[@intCast(a[0])];
                const writing = op == .writev;
                if (device) |d| if (!d.permitsIO(writing)) return negative(9);
                const no_copy = if (device) |d| d.noCopy(writing) else false;
                var total: usize = 0;
                var buffers: std.ArrayList(u8) = .empty;
                defer buffers.deinit(l.allocator);
                var entries: [1024]struct { address: u64, size: usize } = undefined;
                for (0..@as(usize, @intCast(a[2]))) |n| {
                    const addr = try m.readInt(a[1] + n * 16, 64, .read);
                    const size = try m.readInt(a[1] + n * 16 + 8, 64, .read);
                    if (size > 1024 * 1024 - total) return negative(22);
                    total += @intCast(size);
                    if (no_copy) {
                        try Device.checkRange(addr, size);
                        continue;
                    }
                    if (op == .readv) try m.prepareWrite(addr, @intCast(size)) else try m.check(addr, @intCast(size), .read);
                    entries[n] = .{ .address = addr, .size = @intCast(size) };
                    const off = buffers.items.len;
                    try buffers.resize(l.allocator, off + @as(usize, @intCast(size)));
                    if (op == .writev) try m.read(addr, buffers.items[off..], .read);
                }
                if (no_copy) return if (writing) total else 0;
                const result = try l.streamIO(s.*, a[0], buffers.items, writing);
                if (@as(i64, @bitCast(result)) < 0) return result;
                if (op == .readv) {
                    var offset: usize = 0;
                    for (entries[0..@intCast(a[2])]) |entry| {
                        const count = @min(entry.size, @as(usize, @intCast(result)) - offset);
                        try m.write(entry.address, buffers.items[offset..][0..count]);
                        offset += count;
                    }
                }
                return @intCast(result);
            },
            .exit => {
                if (l.threads.exit(m)) l.exit_code = @truncate(a[0]);
                return 0;
            },
            .exit_group => {
                l.threads.exitGroup(m);
                l.exit_code = @truncate(a[0]);
                return 0;
            },
            .getpid => return l.pid,
            .getppid => return l.parent_pid,
            .gettid => return l.threads.id(),
            .umask => {
                const previous = l.creationMask();
                l.mask = @intCast(a[0] & 0o777);
                return previous;
            },
            .read, .write, .pread64, .pwrite64 => {
                const fd = l.descriptor(a[0]) orelse return negative(9);
                const reading = op == .read or op == .pread64;
                const positioned = op == .pread64 or op == .pwrite64;
                if (positioned and a[3] > std.math.maxInt(i64)) return negative(22);
                // Like Linux's MAX_RW_COUNT, large requests become short transfers rather than errors.
                const n: usize = @intCast(@min(a[2], 64 * 1024 * 1024));
                if (l.devices[@intCast(a[0])]) |device| {
                    if (device.isDirectory()) return negative(21);
                    if (!device.permitsIO(!reading)) return negative(9);
                    if (device.noCopy(!reading)) {
                        try Device.checkRange(a[1], a[2]);
                        return if (reading) 0 else a[2];
                    }
                }
                // ponytail: whole-buffer preflight; Linux partial-fault zero reads need page streaming.
                if (reading) try m.prepareWrite(a[1], n) else try m.check(a[1], n, .read);
                const buf = try l.allocator.alloc(u8, n);
                defer l.allocator.free(buf);
                if (!reading) try m.read(a[1], buf, .read);
                const result = if (positioned and reading and l.devices[@intCast(a[0])] != null and Device.readOnly(l.devices[@intCast(a[0])].?.kind)) blk: {
                    break :blk @as(u64, l.devices[@intCast(a[0])].?.readAt(a[3], buf));
                } else if (positioned and fd != Device.fd) blk: {
                    const value = if (reading) c.pread(fd, buf.ptr, n, @intCast(a[3])) else c.pwrite(fd, buf.ptr, n, @intCast(a[3]));
                    if (value < 0) return hostError();
                    break :blk @as(u64, @intCast(value));
                } else try l.streamIO(s.*, a[0], buf, !reading);
                if (@as(i64, @bitCast(result)) < 0) return result;
                if (reading) try m.write(a[1], buf[0..@intCast(result)]);
                return @intCast(result);
            },
            .getcwd => {
                if (!l.allow_files) return negative(13);
                if (a[1] == 0) return negative(34);
                if (a[1] > 1024 * 1024) return negative(22);
                var buf: [4096]u8 = undefined;
                if (c.getcwd(&buf, buf.len) == null) return hostError();
                var path = buf[0 .. std.mem.indexOfScalar(u8, &buf, 0) orelse return error.InvalidHostPath];
                if (l.sysroot) |root| {
                    const physical = c.realpath(root.ptr, null);
                    if (physical == null) return hostError();
                    defer c.free(physical);
                    const prefix = std.mem.trimEnd(u8, std.mem.span(physical), "/");
                    if (!std.mem.startsWith(u8, path, prefix) or (path.len > prefix.len and path[prefix.len] != '/')) return negative(2);
                    path = if (path.len == prefix.len) buf[0..0] else path[prefix.len..];
                }
                if (path.len == 0) {
                    if (a[1] < 2) return negative(34);
                    try m.write(a[0], "/\x00");
                    return 2;
                }
                if (a[1] < path.len + 1) return negative(34);
                try m.check(a[0], path.len + 1, .write);
                try m.write(a[0], path);
                try m.writeInt(a[0] + path.len, 8, 0);
                return path.len + 1;
            },
            .readlink, .readlinkat => {
                const legacy = op == .readlink;
                const destination = a[if (legacy) 1 else 2];
                const size = a[if (legacy) 2 else 3];
                if (size == 0 or size > 1024 * 1024) return negative(22);
                try m.check(destination, @intCast(size), .write);
                const path = try m.cstring(l.allocator, a[if (legacy) 0 else 1], 4096);
                defer l.allocator.free(path);
                if (try l.virtualPathAt(path, if (legacy) null else a[0], false)) |entry| {
                    if (entry.kind == .missing) return negative(2);
                    if (entry.kind != .proc_self) return negative(22);
                    var target: [10]u8 = undefined;
                    const bytes = try std.fmt.bufPrint(&target, "{d}", .{entry.pid});
                    const count: usize = @intCast(@min(size, bytes.len));
                    try m.write(destination, bytes[0..count]);
                    return count;
                }
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, false);
                defer l.allocator.free(host_path);
                const dir = if (legacy or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                const buf = try l.allocator.alloc(u8, @intCast(size));
                defer l.allocator.free(buf);
                const result = c.readlinkat(dir, host_path.ptr, buf.ptr, buf.len);
                if (result < 0) return hostError();
                try m.write(destination, buf[0..@intCast(result)]);
                return @intCast(result);
            },
            .open, .openat => {
                const path_addr = if (op == .open) a[0] else a[1];
                const flags = if (op == .open) a[1] else a[2];
                const mode = if (op == .open) a[2] else a[3];
                const path = m.cstring(l.allocator, path_addr, 4096) catch |err| {
                    // Keep permission-first behavior when no valid virtual-device name can be read.
                    if (!l.allow_files and err != error.OutOfMemory) return negative(13);
                    return err;
                };
                defer l.allocator.free(path);
                const directory: u64 = if (s.architecture == .arm64) 0x4000 else 0x10000;
                const nofollow: u64 = if (s.architecture == .arm64) 0x8000 else 0x20000;
                const largefile: u64 = if (s.architecture == .arm64) 0x20000 else 0x8000;
                const allowed: u64 = 3 | 64 | 128 | 0x100 | 512 | 1024 | 2048 | directory | nofollow | largefile | 0x80000;
                if (flags & ~allowed != 0 or flags & 3 == 3) return negative(22);
                if (try l.virtualPathAt(path, if (op == .openat) a[0] else null, false)) |resolved| {
                    if (resolved.kind == .missing) return negative(2);
                    var entry = resolved;
                    if (entry.kind == .proc_self) {
                        if (flags & nofollow != 0) return negative(40);
                        entry.kind = .proc_pid;
                    }
                    const is_directory = entry.kind == .proc_root or entry.kind == .proc_pid or entry.kind == .proc_task;
                    if (flags & directory != 0 and !is_directory) return negative(20);
                    if (is_directory and flags & 3 != 0) return negative(21);
                    if (Device.readOnly(entry.kind) and (flags & 3 != 0 or flags & 512 != 0)) return negative(13);
                    if (flags & (64 | 128) == 64 | 128) return negative(17);
                    const device = Device.create(l.allocator, entry, flags & ~@as(u64, 64 | 128 | 512 | 0x80000), l.proc_table) catch |err| {
                        if (err == error.FileNotFound) return negative(2);
                        return err;
                    };
                    if (entry.kind == .meminfo) device.populateMeminfo(m.limit, m.used);
                    if (entry.kind == .system_stat or entry.kind == .uptime or entry.kind == .loadavg) {
                        const uptime = (try host.nowNs()) -| l.boot_ns;
                        const now = host.clock(.realtime) catch return hostError();
                        device.populateSystem(uptime, @as(i64, @intCast(now.sec)) - @as(i64, @intCast(uptime / 1_000_000_000)), l.proc_table);
                    }
                    const slot = l.register(Device.fd, flags, 0);
                    if (slot >= l.devices.len) {
                        device.release();
                        return slot;
                    }
                    l.attachDevice(@intCast(slot), device);
                    device.release();
                    return slot;
                }
                if (!l.allow_files) return negative(13);
                var translated: c_int = switch (flags & 3) {
                    0 => c.O_RDONLY,
                    1 => c.O_WRONLY,
                    2 => c.O_RDWR,
                    else => unreachable,
                };
                if (flags & 64 != 0) translated |= c.O_CREAT;
                if (flags & 128 != 0) translated |= c.O_EXCL;
                if (flags & 512 != 0) translated |= c.O_TRUNC;
                if (flags & 1024 != 0) translated |= c.O_APPEND;
                if (flags & 2048 != 0) translated |= c.O_NONBLOCK;
                if (flags & directory != 0) translated |= c.O_DIRECTORY;
                if (flags & nofollow != 0) translated |= c.O_NOFOLLOW;
                if (flags & 0x100 != 0) translated |= c.O_NOCTTY;
                translated |= c.O_CLOEXEC;
                // /dev/tty is the controlling terminal, which the guest already shares through its stdio.
                const host_path = if (std.mem.eql(u8, path, "/dev/tty")) try l.allocator.dupeZ(u8, "/dev/tty") else try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, flags & nofollow == 0);
                defer l.allocator.free(host_path);
                const dir = if (op == .open or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                // ponytail: serial native creation; concurrent embedding needs host umask isolation.
                const previous_mask = if (flags & 64 != 0) c.umask(l.creationMask()) else null;
                defer if (previous_mask) |previous| {
                    _ = c.umask(previous);
                };
                const fd = c.openat(dir, host_path.ptr, translated, @as(c.mode_t, @intCast(mode & 0o777)));
                return if (fd < 0) hostError() else l.register(fd, flags, 0);
            },
            .mkdir, .mkdirat, .unlink, .unlinkat, .rmdir => {
                const legacy = op == .mkdir or op == .unlink or op == .rmdir;
                const path = try m.cstring(l.allocator, a[if (legacy) 0 else 1], 4096);
                defer l.allocator.free(path);
                const flags: u64 = if (op == .unlinkat) a[2] else if (op == .rmdir) 0x200 else 0;
                if (flags & ~@as(u64, 0x200) != 0) return negative(22);
                if (try l.virtualPathAt(path, if (legacy) null else a[0], false)) |entry| return if (entry.kind == .missing) negative(2) else negative(30);
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, false);
                defer l.allocator.free(host_path);
                const dir = if (legacy or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                if (op == .mkdir or op == .mkdirat) {
                    const mode = if (op == .mkdirat) a[2] else a[1];
                    const previous_mask = c.umask(l.creationMask());
                    defer _ = c.umask(previous_mask);
                    return if (c.mkdirat(dir, host_path.ptr, @intCast(mode & 0o777)) < 0) hostError() else 0;
                }
                const host_flags: c_int = if (flags & 0x200 != 0) c.AT_REMOVEDIR else 0;
                return if (c.unlinkat(dir, host_path.ptr, host_flags) < 0) hostError() else 0;
            },
            .chdir, .fchdir => {
                if (!l.allow_files) return negative(13);
                const directory = if (op == .chdir) blk: {
                    const path = try m.cstring(l.allocator, a[0], 4096);
                    defer l.allocator.free(path);
                    if (try l.virtualPath(path, true)) |entry| return if (entry.kind == .missing) negative(2) else negative(13);
                    const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, true);
                    defer l.allocator.free(host_path);
                    break :blk c.open(host_path.ptr, c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC);
                } else blk: {
                    const fd = l.descriptor(a[0]) orelse return negative(9);
                    if (fd == Device.fd) return negative(20);
                    break :blk c.fcntl(fd, c.F_DUPFD_CLOEXEC, @as(c_int, 0));
                };
                if (directory < 0) return hostError();
                if (c.fchdir(directory) != 0) {
                    const result = hostError();
                    _ = c.close(directory);
                    return result;
                }
                if (l.cwd) |previous| _ = c.close(previous);
                l.cwd = directory;
                return 0;
            },
            .symlink, .symlinkat => {
                // The target is stored verbatim; absolute targets are resolved inside the sysroot when followed.
                const target = try m.cstring(l.allocator, a[0], 4096);
                defer l.allocator.free(target);
                const path = try m.cstring(l.allocator, a[if (op == .symlink) 1 else 2], 4096);
                defer l.allocator.free(path);
                if (target.len == 0) return negative(2);
                if (try l.virtualPathAt(path, if (op == .symlink) null else a[1], false)) |entry| return if (entry.kind == .missing) negative(2) else negative(17);
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, false);
                defer l.allocator.free(host_path);
                const dir = if (op == .symlink or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[1])) orelse return negative(9);
                return if (c.symlinkat(target.ptr, dir, host_path.ptr) < 0) hostError() else 0;
            },
            .link, .linkat => {
                const legacy = op == .link;
                const flags = if (legacy) 0 else a[4];
                if (flags & ~@as(u64, 0x400) != 0) return negative(22); // Only AT_SYMLINK_FOLLOW; AT_EMPTY_PATH is unsupported.
                const old_path = try m.cstring(l.allocator, a[if (legacy) 0 else 1], 4096);
                defer l.allocator.free(old_path);
                const new_path = try m.cstring(l.allocator, a[if (legacy) 1 else 3], 4096);
                defer l.allocator.free(new_path);
                if (try l.virtualPathAt(old_path, if (legacy) null else a[0], flags != 0)) |entry| return if (entry.kind == .missing) negative(2) else negative(18);
                if (try l.virtualPathAt(new_path, if (legacy) null else a[2], false)) |entry| return if (entry.kind == .missing) negative(2) else negative(18);
                if (!l.allow_files) return negative(13);
                const old_host = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, old_path, flags != 0);
                defer l.allocator.free(old_host);
                const new_host = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, new_path, false);
                defer l.allocator.free(new_host);
                const old_dir = if (legacy or std.fs.path.isAbsolutePosix(old_path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                const new_dir = if (legacy or std.fs.path.isAbsolutePosix(new_path)) c.AT_FDCWD else (try l.atDescriptor(a[2])) orelse return negative(9);
                return if (c.linkat(old_dir, old_host.ptr, new_dir, new_host.ptr, if (flags != 0) c.AT_SYMLINK_FOLLOW else 0) < 0) hostError() else 0;
            },
            .chmod, .fchmodat => {
                const legacy = op == .chmod;
                const mode = a[if (legacy) 1 else 2];
                // fchmodat2 shares this number path; Linux reports EOPNOTSUPP for no-follow mode changes.
                if (!legacy and a[3] & 0x100 != 0) return negative(95);
                if (mode & ~@as(u64, 0o7777) != 0 or (!legacy and a[3] != 0)) return negative(22);
                const path = try m.cstring(l.allocator, a[if (legacy) 0 else 1], 4096);
                defer l.allocator.free(path);
                if (try l.virtualPathAt(path, if (legacy) null else a[0], true)) |entry| return if (entry.kind == .missing) negative(2) else negative(1);
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, true);
                defer l.allocator.free(host_path);
                const dir = if (legacy or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                return if (c.fchmodat(dir, host_path.ptr, @intCast(mode), 0) < 0) hostError() else 0;
            },
            .fchmod => {
                if (a[1] & ~@as(u64, 0o7777) != 0) return negative(22);
                const fd = l.descriptor(a[0]) orelse return negative(9);
                if (fd == Device.fd or l.pipes[@intCast(a[0])] != null) return negative(1);
                if (!l.allow_files) return negative(13);
                return if (c.fchmod(fd, @intCast(a[1])) < 0) hostError() else 0;
            },
            // Ownership is not recorded: a container's root may set any owner on files that exist, a plain
            // guest only its own. Every file keeps reading back as the guest's.
            .chown, .lchown, .fchown, .fchownat => {
                const at = op == .fchownat;
                const first: usize = if (at) 2 else 1;
                for (a[first..][0..2]) |id| if (process.identity != 0 and @as(u32, @truncate(id)) != 0xffffffff and @as(u32, @truncate(id)) != process.identity) return negative(1);
                if (op == .fchown or at and a[4] & 0x1000 != 0) return if (l.descriptor(a[0]) == null and @as(i32, @bitCast(@as(u32, @truncate(a[0])))) != -100) negative(9) else 0;
                const path = try m.cstring(l.allocator, a[if (at) 1 else 0], 4096);
                defer l.allocator.free(path);
                if (try l.virtualPathAt(path, if (at) a[0] else null, true)) |entry| return if (entry.kind == .missing) negative(2) else negative(1);
                if (!l.allow_files) return negative(13);
                const follow = op == .chown or at and a[4] & 0x100 == 0;
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, follow);
                defer l.allocator.free(host_path);
                const dir = if (!at or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                _ = host.statAt(dir, host_path, !follow) catch return hostError();
                return 0;
            },
            .access, .faccessat, .faccessat2 => {
                const path_index: usize = if (op == .access) 0 else 1;
                const mode = a[if (op == .access) 1 else 2];
                // Only faccessat2 has flags. AT_EACCESS changes nothing: the guest's real and effective IDs are equal.
                const flags = if (op == .faccessat2) a[3] else 0;
                if (mode & ~@as(u64, 7) != 0 or flags & ~@as(u64, 0x100 | 0x200) != 0) return negative(22);
                const follow = flags & 0x100 == 0;
                const path = try m.cstring(l.allocator, a[path_index], 4096);
                defer l.allocator.free(path);
                if (try l.virtualPathAt(path, if (op == .access) null else a[0], follow)) |entry| {
                    if (entry.kind == .missing) return negative(2);
                    return if (mode & 1 == 0 and (mode & 2 == 0 or !Device.readOnly(entry.kind))) 0 else negative(13);
                }
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, follow);
                defer l.allocator.free(host_path);
                const dir = if (op == .access or std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                const result = if (op == .access) c.access(host_path.ptr, @intCast(mode)) else c.faccessat(dir, host_path.ptr, @intCast(mode), if (follow) 0 else c.AT_SYMLINK_NOFOLLOW);
                return if (result < 0) hostError() else 0;
            },
            .rename, .renameat => {
                const legacy = op == .rename;
                const old_path = try m.cstring(l.allocator, a[if (legacy) 0 else 1], 4096);
                defer l.allocator.free(old_path);
                const new_path = try m.cstring(l.allocator, a[if (legacy) 1 else 3], 4096);
                defer l.allocator.free(new_path);
                if (try l.virtualPathAt(old_path, if (legacy) null else a[0], false)) |entry| return if (entry.kind == .missing) negative(2) else negative(30);
                if (try l.virtualPathAt(new_path, if (legacy) null else a[2], false)) |entry| return if (entry.kind == .missing) negative(2) else negative(30);
                if (!l.allow_files) return negative(13);
                const old_host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, old_path, false);
                defer l.allocator.free(old_host_path);
                const new_host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, new_path, false);
                defer l.allocator.free(new_host_path);
                const old_dir = if (legacy or std.fs.path.isAbsolutePosix(old_path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                const new_dir_index: usize = if (legacy) 0 else 2;
                const new_dir = if (legacy or std.fs.path.isAbsolutePosix(new_path)) c.AT_FDCWD else (try l.atDescriptor(a[new_dir_index])) orelse return negative(9);
                return if (c.renameat(old_dir, old_host_path.ptr, new_dir, new_host_path.ptr) < 0) hostError() else 0;
            },
            .utimensat => {
                if (a[3] & ~@as(u64, 0x100) != 0) return negative(22);
                var guest_times: [2]host.timespec = undefined;
                if (a[2] != 0) {
                    try m.check(a[2], 32, .read);
                    for (&guest_times, 0..) |*ts, index| {
                        const offset: u64 = @intCast(index * 16);
                        const sec: i64 = @bitCast(try m.readInt(a[2] + offset, 64, .read));
                        const nsec: i64 = @bitCast(try m.readInt(a[2] + offset + 8, 64, .read));
                        if (nsec < 0 or (nsec > 999_999_999 and nsec != 1_073_741_823 and nsec != 1_073_741_822)) return negative(22);
                        ts.sec = @intCast(sec);
                        ts.nsec = @intCast(if (nsec == 1_073_741_823) c.UTIME_NOW else if (nsec == 1_073_741_822) c.UTIME_OMIT else nsec);
                    }
                }
                const times: ?*const c.struct_timespec = if (a[2] == 0) null else @ptrCast(&guest_times);
                if (a[1] == 0) {
                    if (a[3] != 0) return negative(22);
                    const number: u32 = @truncate(a[0]);
                    if (@as(i32, @bitCast(number)) == -100) return negative(14);
                    const fd = l.descriptor(number) orelse return negative(9);
                    if (fd == Device.fd) return negative(30);
                    return if (c.futimens(fd, times) < 0) hostError() else 0;
                }
                const path = try m.cstring(l.allocator, a[1], 4096);
                defer l.allocator.free(path);
                if (try l.virtualPathAt(path, a[0], a[3] & 0x100 == 0)) |entry| return if (entry.kind == .missing) negative(2) else negative(30);
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, a[3] & 0x100 == 0);
                defer l.allocator.free(host_path);
                const dir = if (std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                const host_flags: c_int = if (a[3] & 0x100 != 0) c.AT_SYMLINK_NOFOLLOW else 0;
                return if (c.utimensat(dir, host_path.ptr, times, host_flags) < 0) hostError() else 0;
            },
            .close => return l.closeDescriptor(a[0]),
            .fsync, .fdatasync, .ftruncate => {
                const fd = l.descriptor(a[0]) orelse return negative(9);
                if (fd == Device.fd) return negative(22);
                if (op == .ftruncate and !l.allow_files) return negative(13);
                if (op == .ftruncate and a[1] > std.math.maxInt(i64)) return negative(22);
                // fsync also covers fdatasync's durability requirements on both hosts.
                const result = if (op == .ftruncate) c.ftruncate(fd, @intCast(a[1])) else c.fsync(fd);
                return if (result < 0) hostError() else 0;
            },
            .lseek => {
                const fd = l.descriptor(a[0]) orelse return negative(9);
                if (fd == Device.fd) {
                    if (l.devices[@intCast(a[0])]) |device| {
                        if (Device.readOnly(device.kind) or device.isDirectory()) return if (device.seek(@bitCast(a[1]), a[2])) |position| @intCast(position) else negative(22);
                    }
                    return if (a[2] <= 4) 0 else negative(22);
                }
                if (a[2] > 2) return negative(22);
                if (l.directories[@intCast(a[0])]) |dir| {
                    if (a[2] != 0 or a[1] > std.math.maxInt(c_long)) return negative(22);
                    c.seekdir(dir, @intCast(a[1]));
                    return a[1];
                }
                const result = c.lseek(fd, @bitCast(a[1]), @intCast(a[2]));
                return if (result < 0) hostError() else @intCast(result);
            },
            .brk => {
                if (a[0] == 0) return l.heap_end;
                if (a[0] >= l.heap_base and a[0] <= l.heap_limit) l.heap_end = a[0];
                return l.heap_end;
            },
            .mmap => {
                // MAP_NORESERVE (0x4000) and MAP_POPULATE (0x8000) need no action: host pages commit lazily either way.
                const allowed: u64 = 2 | 0x10 | 0x20 | 0x800 | 0x1000 | 0x4000 | 0x8000 | 0x20000 | 0x100000;
                if (a[1] == 0 or a[2] & ~@as(u64, 7) != 0 or a[3] & 3 != 2 or a[3] & ~allowed != 0 or a[5] % l.page_size != 0) return negative(22);
                // Reservations may exceed the guest memory limit; only accessible pages are charged against it.
                if (a[1] > address_space) return negative(12);
                const size: usize = @intCast(std.mem.alignForward(u64, a[1], l.page_size));
                const anonymous = a[3] & 0x20 != 0;
                const fixed = a[3] & (0x10 | 0x100000) != 0;
                const noreplace = a[3] & 0x100000 != 0;
                if (fixed and (a[0] < l.page_size or a[0] % l.page_size != 0 or a[0] > @as(u64, 0x800000000000) - size)) return negative(22);
                if (noreplace and !m.available(a[0], size)) return negative(17);
                var contents: ?[]u8 = null;
                defer if (contents) |bytes| l.allocator.free(bytes);
                var valid_size = size;
                if (!anonymous) {
                    const fd = l.descriptor(a[4]) orelse return negative(9);
                    if (l.open_flags[@intCast(a[4])] & 3 == 1) return negative(13);
                    if (a[5] > @as(u64, std.math.maxInt(i64)) - size) return negative(75);
                    if (l.devices[@intCast(a[4])]) |device| {
                        if (device.kind != .zero) return negative(19);
                    } else {
                        if (!l.allow_files) return negative(13);
                        const stat = host.statFd(fd) catch return hostError();
                        if (!host.isRegular(stat.mode)) return negative(19);
                        if (stat.size < 0) return negative(22);
                        const length: u64 = @intCast(stat.size);
                        const bytes: usize = @intCast(@min(size, length - @min(length, a[5])));
                        valid_size = std.mem.alignForward(usize, bytes, l.page_size);
                        contents = try l.allocator.alloc(u8, bytes);
                        var done: usize = 0;
                        // ponytail: eager private snapshot; shared mappings and file-change coherence need page backing.
                        while (done < bytes) {
                            const n = c.pread(fd, contents.?.ptr + done, bytes - done, @intCast(a[5] + done));
                            if (n < 0) {
                                if (host.errno() == c.EINTR) continue;
                                return hostError();
                            }
                            if (n == 0) return negative(5); // File shrank while being copied; preserve a fixed destination.
                            done += @intCast(n);
                        }
                    }
                }
                const hint = a[0] & ~(@as(u64, l.page_size) - 1);
                const initial = if (m.available(hint, size)) hint else l.next_map;
                var addr = if (fixed) a[0] else try m.findFree(initial, size);
                while (addr % l.page_size != 0) addr = try m.findFree(std.mem.alignForward(u64, addr, l.page_size), size);
                const permissions = @import("../memory.zig").Permissions{ .read = a[2] & 1 != 0, .write = a[2] & 2 != 0, .execute = a[2] & 4 != 0 };
                if (fixed and !noreplace) try m.replace(addr, size, permissions) else try m.map(addr, size, permissions);
                if (contents) |bytes| {
                    try m.initialize(addr, bytes);
                    m.fileEnd(addr, valid_size);
                }
                if (!fixed and initial == l.next_map) l.next_map = addr + size + l.page_size;
                return addr;
            },
            .mremap => {
                const may_move = a[3] & 1 != 0;
                if (a[0] % l.page_size != 0 or a[3] & ~@as(u64, 1) != 0 or a[2] == 0) return negative(22);
                if (a[1] > address_space or a[2] > address_space) return negative(12);
                const old_size: usize = @intCast(std.mem.alignForward(u64, a[1], l.page_size));
                const new_size: usize = @intCast(std.mem.alignForward(u64, a[2], l.page_size));
                if (old_size == 0) return negative(22); // Shared-mapping duplication is unsupported.
                const destination = if (may_move) try m.findFree(l.next_map, new_size) else null;
                const result = try m.remap(a[0], old_size, new_size, destination);
                if (destination) |target| if (result == target) {
                    l.next_map = target + new_size + l.page_size;
                };
                return result;
            },
            .munmap, .mprotect => {
                if (a[1] == 0 or a[1] > address_space or a[0] % l.page_size != 0) return negative(22);
                const size: usize = @intCast(std.mem.alignForward(u64, a[1], l.page_size));
                if (op == .munmap) try m.unmap(a[0], size) else {
                    if (a[2] & ~@as(u64, 7) != 0) return negative(22);
                    try m.protect(a[0], size, .{ .read = a[2] & 1 != 0, .write = a[2] & 2 != 0, .execute = a[2] & 4 != 0 });
                }
                return 0;
            },
            // Realtime/monotonic families use host clocks; CPU-time clocks count guest elapsed time, because the
            // single virtual CPU is always running the guest.
            .clock_gettime, .clock_getres => {
                const clock: u32 = @truncate(a[0]);
                if (clock > 7) return negative(22);
                if (op == .clock_getres) {
                    if (a[1] == 0) return 0;
                    try m.writeInt(a[1], 64, 0);
                    try m.writeInt(a[1] + 8, 64, if (clock == 5 or clock == 6) 4_000_000 else 1);
                    return 0;
                }
                try m.check(a[1], 16, .write);
                var sec: u64 = 0;
                var nsec: u64 = 0;
                if (clock == 2 or clock == 3) {
                    const elapsed = (try host.nowNs()) -| l.start_ns;
                    sec = elapsed / 1_000_000_000;
                    nsec = elapsed % 1_000_000_000;
                } else {
                    const ts = host.clock(if (clock == 0 or clock == 5) .realtime else .monotonic) catch return hostError();
                    sec = @intCast(ts.sec);
                    nsec = @intCast(ts.nsec);
                }
                try m.writeInt(a[1], 64, sec);
                try m.writeInt(a[1] + 8, 64, nsec);
                return 0;
            },
            .sysinfo => {
                try m.check(a[0], 112, .write);
                var bytes: [112]u8 = @splat(0);
                const now = host.nowNs() catch return hostError();
                put(&bytes, 0, 64, (now -| l.boot_ns) / 1_000_000_000);
                // No host process or memory-capacity information is exposed.
                put(&bytes, 32, 64, m.limit);
                put(&bytes, 40, 64, if (m.budget) |b| b.limit - b.used else m.limit - m.used);
                put(&bytes, 80, 16, l.process_count);
                put(&bytes, 104, 32, 1);
                try m.write(a[0], &bytes);
                return 0;
            },
            .time => {
                if (a[0] != 0) try m.check(a[0], 8, .write);
                const ts = host.clock(.realtime) catch return hostError();
                const seconds: u64 = @bitCast(ts.sec);
                if (a[0] != 0) try m.writeInt(a[0], 64, seconds);
                return seconds;
            },
            .gettimeofday => {
                if (a[0] != 0) try m.check(a[0], 16, .write);
                if (a[1] != 0) try m.check(a[1], 8, .write);
                if (a[0] != 0) {
                    const ts = host.clock(.realtime) catch return hostError();
                    try m.writeInt(a[0], 64, @bitCast(ts.sec));
                    try m.writeInt(a[0] + 8, 64, @intCast(@divTrunc(ts.nsec, 1000)));
                }
                // Obsolete kernel timezone metadata is modeled as UTC, without DST.
                if (a[1] != 0) try m.writeInt(a[1], 64, 0);
                return 0;
            },
            .getrandom => {
                if (a[1] > 1024 * 1024 or a[2] & ~@as(u64, 3) != 0) return negative(22);
                try m.check(a[0], @intCast(a[1]), .write);
                const buf = try l.allocator.alloc(u8, @intCast(a[1]));
                defer l.allocator.free(buf);
                try host.random(buf);
                try m.write(a[0], buf);
                return a[1];
            },
            .uname => {
                var buf: [390]u8 = @splat(0);
                const names = [_][]const u8{ "Linux", "universe", "6.0.0-universe", "UNIVERSE experimental ABI", switch (s.architecture) {
                    .x86_64 => "x86_64",
                    .riscv64 => "riscv64",
                    .arm64 => "aarch64",
                }, "localdomain" };
                for (names, 0..) |name, i| @memcpy(buf[i * 65 ..][0..name.len], name);
                try m.write(a[0], &buf);
                return 0;
            },
            .statfs, .fstatfs => {
                const stat = if (op == .fstatfs) blk: {
                    const number: u32 = @truncate(a[0]);
                    const fd = l.descriptor(number) orelse return negative(9);
                    if (fd == Device.fd) return negative(95); // Virtual devices have no backing native mount.
                    break :blk host.diskStatFd(fd) catch return hostError();
                } else blk: {
                    const path = try m.cstring(l.allocator, a[0], 4096);
                    defer l.allocator.free(path);
                    if (try l.virtualPath(path, true)) |entry| return if (entry.kind == .missing) negative(2) else negative(95);
                    if (!l.allow_files) return negative(13);
                    const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, true);
                    defer l.allocator.free(host_path);
                    break :blk host.diskStatPath(host_path) catch return hostError();
                };
                try writeStatfs(m, stat, a[1]);
                return 0;
            },
            .statx => {
                const flags: u32 = @truncate(a[2]);
                const mask: u32 = @truncate(a[3]);
                if (flags & ~@as(u32, 0x7900) != 0 or flags & 0x6000 == 0x6000 or mask & 0x80000000 != 0) return negative(22);
                // ponytail: native metadata only; explicit cache synchronization needs a mount-aware VFS.
                if (flags & 0x6000 != 0) return negative(95);
                const path = if (a[1] == 0 and flags & ~@as(u32, 0x800) == 0x1000) try l.allocator.dupeZ(u8, "") else try m.cstring(l.allocator, a[1], 4096);
                defer l.allocator.free(path);
                const stat = if (path.len == 0 and flags & 0x1000 != 0) blk: {
                    const number: u32 = @truncate(a[0]);
                    if (@as(i32, @bitCast(number)) == -100) {
                        if (!l.allow_files) return negative(13);
                        break :blk host.statAt(c.AT_FDCWD, ".", false) catch return hostError();
                    }
                    break :blk (l.descriptorStat(number) catch return hostError()) orelse return negative(9);
                } else blk: {
                    if (try l.virtualPathAt(path, a[0], flags & 0x100 == 0)) |entry| {
                        if (entry.kind == .missing) return negative(2);
                        break :blk Device.statPath(entry);
                    }
                    if (!l.allow_files) return negative(13);
                    const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, flags & 0x100 == 0);
                    defer l.allocator.free(host_path);
                    const dir = if (std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                    break :blk host.statAt(dir, host_path, flags & 0x100 != 0) catch return hostError();
                };
                try packStatx(m, a[4], stat);
                return 0;
            },
            .llistxattr => {
                const path = try m.cstring(l.allocator, a[0], 4096);
                defer l.allocator.free(path);
                if (try l.virtualPath(path, false)) |entry| return if (entry.kind == .missing) negative(2) else 0;
                if (!l.allow_files) return negative(13);
                const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, false);
                defer l.allocator.free(host_path);
                var native: [64 * 1024]u8 = undefined;
                const length = if (@import("builtin").os.tag == .macos)
                    host.xattr.listxattr(host_path.ptr, &native, native.len, host.xattr.no_follow)
                else
                    c.llistxattr(host_path.ptr, &native, native.len);
                if (length < 0) return if (host.errno() == c.ERANGE) negative(7) else hostError();
                const names = native[0..@intCast(length)];
                var filtered: [64 * 1024]u8 = undefined;
                var written: usize = 0;
                var start: usize = 0;
                while (start < names.len) {
                    const end = start + (std.mem.indexOfScalar(u8, names[start..], 0) orelse return error.InvalidHostAttributeList);
                    const name = names[start..end];
                    if (@import("builtin").os.tag != .macos or std.mem.startsWith(u8, name, "user.")) {
                        @memcpy(filtered[written..][0..name.len], name);
                        written += name.len;
                        filtered[written] = 0;
                        written += 1;
                    }
                    start = end + 1;
                }
                if (a[2] != 0 and written > a[2]) return negative(34);
                if (a[2] != 0 and written != 0) {
                    if (a[1] == 0) return negative(14);
                    try m.write(a[1], filtered[0..written]);
                }
                return written;
            },
            .fstat, .newfstatat, .stat, .lstat => {
                const stat = if (op == .fstat) blk: {
                    break :blk (l.descriptorStat(a[0]) catch return hostError()) orelse return negative(9);
                } else if (op == .stat or op == .lstat) blk: {
                    const path = try m.cstring(l.allocator, a[0], 4096);
                    defer l.allocator.free(path);
                    if (try l.virtualPath(path, op != .lstat)) |entry| {
                        if (entry.kind == .missing) return negative(2);
                        break :blk Device.statPath(entry);
                    }
                    if (!l.allow_files) return negative(13);
                    const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, op != .lstat);
                    defer l.allocator.free(host_path);
                    break :blk host.statAt(c.AT_FDCWD, host_path, op == .lstat) catch return hostError();
                } else blk: {
                    if (a[3] & ~@as(u64, 0x100) != 0) return negative(22);
                    const path = try m.cstring(l.allocator, a[1], 4096);
                    defer l.allocator.free(path);
                    if (try l.virtualPathAt(path, a[0], a[3] & 0x100 == 0)) |entry| {
                        if (entry.kind == .missing) return negative(2);
                        break :blk Device.statPath(entry);
                    }
                    if (!l.allow_files) return negative(13);
                    const host_path = try @import("../filesystem.zig").chroot(l.allocator, l.sysroot, path, a[3] & 0x100 == 0);
                    defer l.allocator.free(host_path);
                    const dir = if (std.fs.path.isAbsolutePosix(path)) c.AT_FDCWD else (try l.atDescriptor(a[0])) orelse return negative(9);
                    break :blk host.statAt(dir, host_path, a[3] & 0x100 != 0) catch return hostError();
                };
                const destination = if (op == .newfstatat) a[2] else a[1];
                try packStat(m, destination, stat, s.architecture == .x86_64);
                return 0;
            },
        }
    }
};

test "absolute virtual devices preserve memory guards, file grants, stat layouts and failed opens on every Linux ABI" {
    const allocator = std.testing.allocator;
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var l = Linux{ .allocator = allocator, .sysroot = "/universe-device-root-does-not-exist" };
        defer l.deinit();
        var m = Memory.init(allocator);
        defer m.deinit();
        try m.map(0x1000, 4096, .{ .read = true, .write = true });
        try m.write(0x1000, "/dev/./null\x00/dev/zero\x00/ordinary-file\x00");
        var s = State{ .architecture = arch };
        try std.testing.expectEqual(@as(u64, 3), try l.invoke(&s, &m, .openat, .{ 99, 0x1000, 2, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 4), try l.invoke(&s, &m, .openat, .{ 99, 0x100c, 2, 0, 0, 0 }));
        try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, .openat, .{ 99, 0x1016, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .read, .{ 3, 1, 8, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 8), try l.invoke(&s, &m, .pwrite64, .{ 4, 1, 8, 42, 0, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .write, .{ 3, 0xffffffffffffffff, 8, 0, 0, 0 }));
        try m.write(0x1100, "XXXXXXXX");
        try std.testing.expectEqual(@as(u64, 4), try l.invoke(&s, &m, .pread64, .{ 4, 0x1102, 4, 42, 0, 0 }));
        var bytes: [8]u8 = undefined;
        try m.read(0x1100, &bytes, .read);
        try std.testing.expectEqualSlices(u8, "XX\x00\x00\x00\x00XX", &bytes);
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .read, .{ 4, 1, 8, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fstat, .{ 3, 0x1200, 0, 0, 0, 0 }));
        const x86 = arch == .x86_64;
        try std.testing.expectEqual(@as(u64, 0o20666), try m.readInt(0x1200 + @as(u64, if (x86) 24 else 16), 32, .read));
        try std.testing.expectEqual(@as(u64, 0x103), try m.readInt(0x1200 + @as(u64, if (x86) 40 else 32), 64, .read));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .newfstatat, .{ 99, 0x100c, 0x1200, 0x100, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x105), try m.readInt(0x1200 + @as(u64, if (x86) 40 else 32), 64, .read));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .faccessat, .{ 99, 0x100c, 6, 0, 0, 0 }));
        try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, .faccessat, .{ 99, 0x100c, 1, 0, 0, 0 }));
        try m.writeInt(0x1300, 32, 3);
        try m.writeInt(0x1304, 16, 0x145);
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .poll, .{ 0x1300, 1, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x145), try m.readInt(0x1306, 16, .read));
        const mapped = try l.invoke(&s, &m, .mmap, .{ 0, 4096, 3, 2, 4, 4096 });
        try std.testing.expectEqual(@as(u64, 0), try m.readInt(mapped + 4088, 64, .read));
        try m.writeInt(mapped, 64, 42);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .munmap, .{ mapped, 4096, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(19), try l.invoke(&s, &m, .mmap, .{ 0, 4096, 3, 2, 3, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .fsync, .{ 4, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(20), try l.invoke(&s, &m, .getdents64, .{ 4, 0x1100, 8, 0, 0, 0 }));
        l.allow_files = true;
        try std.testing.expectEqual(negative(30), try l.invoke(&s, &m, .unlinkat, .{ 99, 0x1000, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(30), try l.invoke(&s, &m, .renameat, .{ 99, 0x1000, 99, 0x1016, 0, 0 }));
        try std.testing.expectEqual(negative(30), try l.invoke(&s, &m, .utimensat, .{ 4, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(17), try l.invoke(&s, &m, .openat, .{ 99, 0x1000, 64 | 128, 0, 0, 0 }));
        try std.testing.expectEqual(negative(20), try l.invoke(&s, &m, .openat, .{ 99, 0x1000, if (arch == .arm64) 0x4000 else 0x10000, 0, 0, 0 }));
        try m.write(0x1400, "/dev/zero/\x00");
        try std.testing.expectEqual(negative(20), try l.invoke(&s, &m, .openat, .{ 99, 0x1400, 0, 0, 0, 0 }));
        for (&l.descriptors, &l.borrowed, 0..) |*fd, *borrowed, i| if (i > 4) {
            fd.* = 1;
            borrowed.* = true;
        };
        const before = l.descriptors;
        try std.testing.expectEqual(negative(24), try l.invoke(&s, &m, .openat, .{ 99, 0x1000, 2, 0, 0, 0 }));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
    }
    for (0..4) |fail_index| {
        var failing = std.testing.FailingAllocator.init(allocator, .{ .fail_index = fail_index });
        var l = Linux{ .allocator = failing.allocator() };
        defer l.deinit();
        var m = Memory.init(allocator);
        defer m.deinit();
        try m.map(0x1000, 4096, .{ .read = true, .write = true });
        try m.write(0x1000, "/dev/zero\x00");
        var s = State{ .architecture = .x86_64 };
        const result = try l.invoke(&s, &m, .openat, .{ 99, 0x1000, 2, 0, 0, 0 });
        try std.testing.expectEqual(@as(u64, if (failing.has_induced_failure) negative(12) else 3), result);
        if (failing.has_induced_failure) try std.testing.expect(l.descriptors[3] == null and l.devices[3] == null);
    }
}

test "read-only mount list supports shared reads, positioned reads and seek on every Linux ABI" {
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        var m = Memory.init(std.testing.allocator);
        defer m.deinit();
        try m.map(0x1000, 4096, .{ .read = true, .write = true });
        try m.write(0x1000, "/proc/mounts\x00");
        var state = State{ .architecture = arch };
        var bytes: [27]u8 = undefined;
        const fd = try l.invoke(&state, &m, .openat, .{ 99, 0x1000, 0, 0, 0, 0 });
        try std.testing.expectEqual(@as(u64, 3), fd);
        try std.testing.expectEqual(@as(u64, 8), try l.invoke(&state, &m, .read, .{ fd, 0x1100, 8, 0, 0, 0 }));
        try m.read(0x1100, bytes[0..8], .read);
        try std.testing.expectEqualSlices(u8, "universe", bytes[0..8]);
        try std.testing.expectEqual(@as(u64, 2), try l.invoke(&state, &m, .pread64, .{ fd, 0x1110, 2, 9, 0, 0 }));
        try m.read(0x1110, bytes[0..2], .read);
        try std.testing.expectEqualSlices(u8, "/ ", bytes[0..2]);
        try std.testing.expectEqual(@as(u64, 3), try l.invoke(&state, &m, .read, .{ fd, 0x1120, 3, 0, 0, 0 }));
        try m.read(0x1120, bytes[0..3], .read);
        try std.testing.expectEqualSlices(u8, " / ", bytes[0..3]);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&state, &m, .lseek, .{ fd, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 27), try l.invoke(&state, &m, .read, .{ fd, 0x1140, 27, 0, 0, 0 }));
        try m.read(0x1140, &bytes, .read);
        try std.testing.expectEqualSlices(u8, "universe / universe rw 0 0\n", &bytes);
        try std.testing.expectEqual(negative(13), try l.invoke(&state, &m, .openat, .{ 99, 0x1000, 1, 0, 0, 0 }));
        try std.testing.expectEqual(negative(13), try l.invoke(&state, &m, .faccessat, .{ 99, 0x1000, 2, 0, 0, 0 }));
    }
}

test "proc meminfo reports the guest memory budget without file grants on every Linux ABI" {
    const expected = "MemTotal: 16384 kB\nMemFree: 16380 kB\nMemAvailable: 16380 kB\nBuffers: 0 kB\nCached: 0 kB\nSwapCached: 0 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n";
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        var m = Memory.init(std.testing.allocator);
        defer m.deinit();
        m.limit = 16 * 1024 * 1024;
        try m.map(0x1000, 4096, .{ .read = true, .write = true });
        try m.write(0x1000, "/proc/meminfo\x00");
        var state = State{ .architecture = arch };
        const fd = try l.invoke(&state, &m, .openat, .{ 99, 0x1000, 0, 0, 0, 0 });
        try std.testing.expectEqual(@as(u64, 3), fd);
        try std.testing.expectEqual(@as(u64, expected.len), try l.invoke(&state, &m, .read, .{ fd, 0x1100, 512, 0, 0, 0 }));
        var bytes: [expected.len]u8 = undefined;
        try m.read(0x1100, &bytes, .read);
        try std.testing.expectEqualSlices(u8, expected, &bytes);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&state, &m, .read, .{ fd, 0x1100, 512, 0, 0, 0 }));
        try std.testing.expectEqual(negative(13), try l.invoke(&state, &m, .openat, .{ 99, 0x1000, 1, 0, 0, 0 }));
        try std.testing.expectEqual(negative(13), try l.invoke(&state, &m, .faccessat, .{ 99, 0x1000, 2, 0, 0, 0 }));
    }
    const info = Device.stat(.meminfo);
    try std.testing.expectEqual(@as(u32, 0o100444), info.mode);
    try std.testing.expectEqual(@as(i64, 0), info.size);
}

test "virtual devices share flags through dup and fork, respect CLOEXEC and release every descriptor reference" {
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        const allocator = std.testing.allocator;
        var l = Linux{ .allocator = allocator };
        defer l.deinit();
        var m = Memory.init(allocator);
        defer m.deinit();
        var state = State{ .architecture = arch };
        const device = try allocator.create(Device);
        device.* = .{ .allocator = allocator, .kind = .zero, .status = 2 };
        try std.testing.expectEqual(@as(u64, 3), l.register(Device.fd, 2, 0));
        l.attachDevice(3, device);
        try std.testing.expectEqual(@as(u64, 7), try l.invoke(&state, &m, .dup3, .{ 3, 7, 0x80000, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 8), try l.invoke(&state, &m, .fcntl, .{ 7, 1030, 8, 0, 0, 0 }));
        try std.testing.expectEqual(@as(usize, 3), device.references);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&state, &m, .fcntl, .{ 8, 4, 0x802, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x802), try l.invoke(&state, &m, .fcntl, .{ 3, 3, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&state, &m, .fcntl, .{ 7, 1, 0, 0, 0, 0 }));
        var child = try l.fork(2);
        defer child.deinit();
        try std.testing.expectEqual(@as(usize, 6), device.references);
        try std.testing.expectEqual(device, child.devices[3].?);
        try std.testing.expectEqual(@as(u64, 0), try child.invoke(&state, &m, .fcntl, .{ 3, 4, 0x402, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x402), try l.invoke(&state, &m, .fcntl, .{ 8, 3, 0, 0, 0, 0 }));
        try std.testing.expectError(error.NotDirectory, child.atDescriptor(3));
        l.afterExec(0x10000);
        try std.testing.expect(l.descriptors[7] == null and l.devices[7] == null and l.descriptors[8] == null and l.devices[8] == null);
        try std.testing.expectEqual(@as(usize, 4), device.references);
        try std.testing.expectEqual(@as(u64, 0), l.closeDescriptor(3));
        try std.testing.expectEqual(@as(usize, 3), device.references);
        try std.testing.expectEqual(@as(u64, 0), child.closeDescriptor(3));
        try std.testing.expectEqual(@as(u64, 0), child.closeDescriptor(7));
        try std.testing.expectEqual(@as(u64, 0), child.closeDescriptor(8));
        try std.testing.expect(child.devices[3] == null and child.devices[7] == null and child.devices[8] == null);
    }
}

test "fork inherits descriptor offsets, shared pipe ends, independent masks and calling-thread metadata" {
    const a = std.testing.allocator;
    var m = Memory.init(a);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var parent = Linux{ .allocator = a };
    defer parent.deinit();
    var s = State{ .architecture = .x86_64 };
    parent.threads.initial = .{ .clear_tid = 0x1100, .signal_mask = 42, .poll_deadline = 99 };
    try std.testing.expectEqual(@as(u64, 0), try parent.invoke(&s, &m, .pipe2, .{ 0x1000, 0x80000, 0, 0, 0, 0 }));
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = c.openat(tmp.dir.handle, "fork-offset", c.O_CREAT | c.O_RDWR | c.O_CLOEXEC, @as(c.mode_t, 0o600));
    try std.testing.expect(file >= 0);
    try std.testing.expectEqual(@as(u64, 5), parent.register(file, 2, 0));
    try m.write(0x1010, "abc");
    try std.testing.expectEqual(@as(u64, 3), try parent.invoke(&s, &m, .write, .{ 5, 0x1010, 3, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try parent.invoke(&s, &m, .lseek, .{ 5, 0, 0, 0, 0, 0 }));
    _ = try parent.invoke(&s, &m, .umask, .{ 0o022, 0, 0, 0, 0, 0 });
    var child = try parent.fork(42);
    defer child.deinit();
    try std.testing.expectEqual(@as(u64, 42), try child.invoke(&s, &m, .getpid, @splat(0)));
    try std.testing.expectEqual(@as(u64, 1), try child.invoke(&s, &m, .getppid, @splat(0)));
    try std.testing.expectEqual(@as(u64, 42), try child.invoke(&s, &m, .gettid, @splat(0)));
    try std.testing.expect(!child.threads.contains(1));
    try std.testing.expectEqual(@as(u64, 0), child.threads.initial.clear_tid);
    try std.testing.expectEqual(@as(u64, 42), child.threads.initial.signal_mask);
    try std.testing.expect(child.threads.initial.poll_deadline == null);
    try std.testing.expectEqual(@as(u64, 0o022), try child.invoke(&s, &m, .umask, .{ 0o077, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(c.mode_t, 0o022), parent.mask.?);
    for (parent.descriptors, 0..) |fd, index| if (fd) |original| try std.testing.expect(original != child.descriptors[index].?);
    try std.testing.expectEqual(@as(u32, 1), child.fd_flags[3]);
    try std.testing.expectEqual(@as(usize, 2), child.pipes[3].?.readers);
    try std.testing.expectEqual(@as(usize, 2), child.pipes[3].?.writers);
    for ([_]*Linux{ &child, &parent, &parent }, 0..) |owner, index| {
        try std.testing.expectEqual(@as(u64, 1), try owner.invoke(&s, &m, .read, .{ 5, 0x1100, 1, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, "abc"[index]), try m.readInt(0x1100, 8, .read));
    }
    try std.testing.expectEqual(@as(u64, 0), try child.invoke(&s, &m, .close, .{ 4, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try parent.invoke(&s, &m, .write, .{ 4, 0x1010, 1, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try child.invoke(&s, &m, .read, .{ 3, 0x1100, 1, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try parent.invoke(&s, &m, .close, .{ 4, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try child.invoke(&s, &m, .read, .{ 3, 0x1100, 1, 0, 0, 0 }));
}

test "exec resets calling-thread state and caught actions while closing only CLOEXEC guest descriptors" {
    const a = std.testing.allocator;
    var m = Memory.init(a);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var l = Linux{ .allocator = a, .pid = 7, .parent_pid = 1, .boot_ns = 99, .mask = 0o022 };
    defer l.deinit();
    var s = State{ .architecture = .x86_64 };
    _ = try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0x80000, 0, 0, 0, 0 });
    try std.testing.expectEqual(@as(u64, 5), try l.invoke(&s, &m, .dup, .{ 4, 0, 0, 0, 0, 0 }));
    const pipe = l.pipes[5].?;
    _ = try l.threads.clone(a, s, &m, .{ 0x10f00, 0x1800, 0, 0, 0, 0 });
    try std.testing.expect(try l.threads.schedule(&s));
    l.threads.metadata().signal_mask = 42;
    l.threads.metadata().clear_tid = 0x1100;
    l.threads.metadata().alternate_stack[8] = 0;
    try l.threads.waitPipe(a, s, pipe, false, 1);
    put(&l.signal_actions[0], 0, 64, 0x1234);
    @memset(&l.signal_actions[1], 0xff);
    put(&l.signal_actions[1], 0, 64, 1);
    l.afterExec(0x4000);
    try std.testing.expectEqual(@as(u32, 7), l.threads.id());
    try std.testing.expectEqual(@as(u32, 1), l.parent_pid);
    try std.testing.expectEqual(@as(u64, 99), l.boot_ns);
    try std.testing.expectEqual(@as(c.mode_t, 0o022), l.mask.?);
    try std.testing.expectEqual(@as(usize, 0), l.threads.records.items.len);
    try std.testing.expectEqual(@as(u64, 42), l.threads.metadata().signal_mask);
    try std.testing.expectEqual(@as(u64, 0), l.threads.metadata().clear_tid);
    try std.testing.expectEqual(@as(u8, 2), l.threads.metadata().alternate_stack[8]);
    try std.testing.expectEqualSlices(u8, &@as([32]u8, @splat(0)), &l.signal_actions[0]);
    try std.testing.expectEqual(@as(u64, 1), std.mem.readInt(u64, l.signal_actions[1][0..8], .little));
    try std.testing.expectEqualSlices(u8, &@as([24]u8, @splat(0)), l.signal_actions[1][8..]);
    try std.testing.expect(l.descriptors[0] != null and l.descriptors[3] == null and l.descriptors[4] == null and l.descriptors[5] != null);
    try std.testing.expectEqual(@as(usize, 0), pipe.readers);
    try std.testing.expectEqual(@as(usize, 1), pipe.writers);
    try std.testing.expectEqual(@as(u64, 0x4000), l.heap_end);
}

test "pipe2 publishes two private guest descriptors across Linux ABIs and preserves failed outputs" {
    const allocator = std.testing.allocator;
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var m = Memory.init(allocator);
        defer m.deinit();
        try m.map(0x1000, 8192, .{ .read = true, .write = true });
        var l = Linux{ .allocator = allocator };
        defer l.deinit();
        var s = State{ .architecture = arch };
        try std.testing.expectEqual(Operation.pipe2, try operation(s, if (arch == .x86_64) 293 else 59));
        if (arch == .x86_64) try std.testing.expectEqual(Operation.pipe, try operation(s, 22));
        try m.write(0x1ffc, "sentinel");
        const before = l.descriptors;
        for ([_]u64{ 1, 0x4000, 0x200000, 0xffffffff }) |flags| {
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .pipe2, .{ 0x1ffc, flags, 0, 0, 0, 0 }));
            try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
            var output: [8]u8 = undefined;
            try m.read(0x1ffc, &output, .read);
            try std.testing.expectEqualStrings("sentinel", &output);
        }
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .pipe2, .{ 0x2ffc, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1ffc, 0x100080800, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 3), try m.readInt(0x1ffc, 32, .read));
        try std.testing.expectEqual(@as(u64, 4), try m.readInt(0x2000, 32, .read));
        for ([_]u64{ 3, 4 }, 0..) |fd, end| {
            try std.testing.expect(!l.borrowed[@intCast(fd)]);
            try std.testing.expect(c.fcntl(l.descriptors[@intCast(fd)].?, c.F_GETFD) & c.FD_CLOEXEC != 0);
            try std.testing.expect(c.fcntl(l.descriptors[@intCast(fd)].?, c.F_GETFL) & c.O_NONBLOCK != 0);
            try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .fcntl, .{ fd, 1, 0, 0, 0, 0 }));
            try std.testing.expectEqual(@as(u64, 0x800) | end, try l.invoke(&s, &m, .fcntl, .{ fd, 3, 0, 0, 0, 0 }));
        }
        const pipe = l.pipes[3].?;
        try std.testing.expect(pipe == l.pipes[4].? and pipe.readers == 1 and pipe.writers == 1);
    }
}

test "pipe atomic writes, shared status, vector bytes, EOF and broken ends do not signal the host" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 16384, .{ .read = true, .write = true });
    var l = Linux{ .allocator = allocator };
    defer l.deinit();
    var s = State{ .architecture = .x86_64 };
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0x800, 0, 0, 0, 0 }));
    const pipe = l.pipes[3].?;
    var bytes: [4096]u8 = undefined;
    for (&bytes, 0..) |*b, i| b.* = @truncate(i);
    try m.write(0x2000, &bytes);
    try std.testing.expectEqual(@as(u64, 4096), try l.invoke(&s, &m, .write, .{ 4, 0x2000, 4096, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 512), try l.invoke(&s, &m, .read, .{ 3, 0x3000, 512, 0, 0, 0 }));
    // Darwin would publish 512 bytes here; a Linux atomic write must publish none.
    try std.testing.expectEqual(negative(11), try l.invoke(&s, &m, .write, .{ 4, 0x2000, 4096, 0, 0, 0 }));
    try std.testing.expectEqual(@as(usize, 3584), pipe.used);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .ioctl, .{ 3, 0x541b, 0x1010, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 3584), try m.readInt(0x1010, 32, .read));
    try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .read, .{ 3, 0x4fff, 3584, 0, 0, 0 }));
    try std.testing.expectEqual(@as(usize, 3584), pipe.used);
    for ([_]u64{ 0x1018, 0x1028 }, 0..) |addr, i| {
        try m.writeInt(addr, 64, 0x3200 + i * 1792);
        try m.writeInt(addr + 8, 64, 1792);
    }
    try std.testing.expectEqual(@as(u64, 3584), try l.invoke(&s, &m, .readv, .{ 3, 0x1018, 2, 0, 0, 0 }));
    var output: [4096]u8 = undefined;
    try m.read(0x3000, &output, .read);
    try std.testing.expectEqualSlices(u8, &bytes, &output);
    try std.testing.expectEqual(@as(u64, 4096), try l.invoke(&s, &m, .write, .{ 4, 0x2000, 8192, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 4096), try l.invoke(&s, &m, .read, .{ 3, 0x3000, 4096, 0, 0, 0 }));
    try m.read(0x3000, &output, .read);
    try std.testing.expectEqualSlices(u8, &bytes, &output);
    try std.testing.expectEqual(@as(u64, 5), try l.invoke(&s, &m, .dup, .{ 3, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fcntl, .{ 5, 4, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fcntl, .{ 3, 3, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fcntl, .{ 3, 4, 0x800, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0x800), try l.invoke(&s, &m, .fcntl, .{ 5, 3, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 5, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 5), try l.invoke(&s, &m, .fcntl, .{ 4, 1030, 5, 0, 0, 0 }));
    try std.testing.expectEqual(@as(usize, 2), pipe.writers);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 4, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(negative(11), try l.invoke(&s, &m, .read, .{ 3, 0x3000, 1, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 5, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .read, .{ 3, 0x3000, 1, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 3, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe, .{ 0x1000, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 3, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(negative(32), try l.invoke(&s, &m, .write, .{ 4, 0x2000, 1, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .write, .{ 4, 0x2000, 0, 0, 0, 0 }));
    try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .read, .{ 4, 0x3000, 1, 0, 0, 0 }));
}

test "blocked pipe reads retry the trap with unchanged syscall registers on three ABIs" {
    const allocator = std.testing.allocator;
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var m = Memory.init(allocator);
        defer m.deinit();
        try m.map(0x1000, 4096, .{ .read = true, .write = true });
        var l = Linux{ .allocator = allocator };
        defer l.deinit();
        var s = State{ .architecture = arch, .pc = 0x5000, .instructions = 10 };
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0, 0, 0, 0, 0 }));
        const regs: [4]u6 = if (arch == .x86_64) .{ 0, 7, 6, 2 } else if (arch == .riscv64) .{ 17, 10, 11, 12 } else .{ 8, 0, 1, 2 };
        for (regs, [_]u64{ if (arch == .x86_64) 0 else 63, 3, 0x1100, 1 }) |reg, value| s.set(reg, value);
        s.pc += if (arch == .x86_64) @as(u64, 2) else 4;
        var expected = s;
        expected.pc = 0x5000;
        try l.dispatch(&s, &m);
        try std.testing.expectEqualDeep(expected, s);
        try std.testing.expect(l.threads.blocked());
        try std.testing.expect(!try l.threads.schedule(&s));
        try m.write(0x1200, "x");
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .write, .{ 4, 0x1200, 1, 0, 0, 0 }));
        try std.testing.expect(try l.threads.schedule(&s));
        try std.testing.expectEqualDeep(expected, s);
        s.pc += if (arch == .x86_64) @as(u64, 2) else 4;
        try l.dispatch(&s, &m);
        try std.testing.expectEqual(@as(u64, 1), s.get(if (arch == .riscv64) 10 else 0));
        try std.testing.expectEqual(@as(u64, 'x'), try m.readInt(0x1100, 8, .read));
    }
}

test "pipe allocation and descriptor exhaustion leave native handles and guest buffers unchanged" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.write(0x1100, "sentinel");
    var s = State{ .architecture = .x86_64 };
    var failing = std.testing.FailingAllocator.init(allocator, .{ .fail_index = 0 });
    var l = Linux{ .allocator = failing.allocator() };
    defer l.deinit();
    const before = l.descriptors;
    const probe = c.open("/dev/null", c.O_RDONLY | c.O_CLOEXEC);
    try std.testing.expect(probe >= 0);
    _ = c.close(probe);
    try std.testing.expectEqual(negative(12), try l.invoke(&s, &m, .pipe2, .{ 0x1100, 0, 0, 0, 0, 0 }));
    const after = c.open("/dev/null", c.O_RDONLY | c.O_CLOEXEC);
    defer _ = c.close(after);
    try std.testing.expectEqual(probe, after);
    try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
    for (&l.descriptors, &l.borrowed, 0..) |*fd, *borrowed, i| if (i >= 3 and i != 63) {
        fd.* = 1;
        borrowed.* = true;
    };
    const full = l.descriptors;
    try std.testing.expectEqual(negative(24), try l.invoke(&s, &m, .pipe2, .{ 0x1100, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqualSlices(?c_int, &full, &l.descriptors);
    var output: [8]u8 = undefined;
    try m.read(0x1100, &output, .read);
    try std.testing.expectEqualStrings("sentinel", &output);
}

test "pipe poll readiness and timeout retries retain one absolute deadline" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var l = Linux{ .allocator = allocator };
    defer l.deinit();
    var s = State{ .architecture = .x86_64 };
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0, 0, 0, 0, 0 }));
    try m.writeInt(0x1100, 32, 3);
    try m.writeInt(0x1104, 16, 1);
    try m.writeInt(0x1106, 16, 0xffff);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .poll, .{ 0x1100, 1, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1106, 16, .read));
    try std.testing.expectError(error.SyscallPending, l.invoke(&s, &m, .poll, .{ 0x1100, 1, 1000, 0, 0, 0 }));
    const deadline = l.threads.metadata().poll_deadline.?;
    l.threads.records.items[0].wait.?.deadline = 0;
    try std.testing.expect(try l.threads.schedule(&s));
    try std.testing.expectError(error.SyscallPending, l.invoke(&s, &m, .poll, .{ 0x1100, 1, 1000, 0, 0, 0 }));
    try std.testing.expectEqual(deadline, l.threads.metadata().poll_deadline.?);
    l.threads.records.items[0].wait.?.deadline = 0;
    try std.testing.expect(try l.threads.schedule(&s));
    l.threads.metadata().poll_deadline = 0;
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .poll, .{ 0x1100, 1, 1000, 0, 0, 0 }));
    try std.testing.expect(l.threads.metadata().poll_deadline == null);
    try m.write(0x1200, "data");
    try std.testing.expectEqual(@as(u64, 4), try l.invoke(&s, &m, .write, .{ 4, 0x1200, 4, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .poll, .{ 0x1100, 1, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try m.readInt(0x1106, 16, .read));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 4, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .poll, .{ 0x1100, 1, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 17), try m.readInt(0x1106, 16, .read));
}

test "sysinfo reports the guest memory budget and tracks mapping changes" {
    var memory = Memory.init(std.testing.allocator);
    defer memory.deinit();
    try memory.map(0x1000, 4096, .{ .read = true, .write = true });
    var linux = Linux{ .allocator = std.testing.allocator, .boot_ns = (try host.nowNs()) -| 5_000_000_000 };
    defer linux.deinit();
    var state = State{ .architecture = .x86_64 };
    for (0..3) |iteration| {
        if (iteration == 1) try memory.map(0x4000, 8192, .{ .read = true });
        if (iteration == 2) try memory.unmap(0x4000, 8192);
        try std.testing.expectEqual(@as(u64, 0), try linux.invoke(&state, &memory, .sysinfo, .{ 0x1100, 0, 0, 0, 0, 0 }));
        try std.testing.expect(try memory.readInt(0x1100, 64, .read) >= 5);
        try std.testing.expectEqual(@as(u64, memory.limit), try memory.readInt(0x1120, 64, .read));
        try std.testing.expectEqual(@as(u64, memory.limit - memory.used), try memory.readInt(0x1128, 64, .read));
        try std.testing.expectEqual(@as(u64, 1), try memory.readInt(0x1150, 16, .read));
        try std.testing.expectEqual(@as(u64, 1), try memory.readInt(0x1168, 32, .read));
        var bytes: [112]u8 = undefined;
        try memory.read(0x1100, &bytes, .read);
        @memset(bytes[0..8], 0); // Uptime depends only on elapsed host monotonic time.
        @memset(bytes[32..48], 0);
        bytes[80] = 0;
        bytes[104] = 0;
        try std.testing.expectEqualSlices(u8, &([_]u8{0} ** 112), &bytes);
    }
    const sentinel = [_]u8{0xaa} ** 16;
    try memory.write(0x1ff0, &sentinel);
    try std.testing.expectEqual(negative(14), try linux.invoke(&state, &memory, .sysinfo, .{ 0x1ff0, 0, 0, 0, 0, 0 }));
    var actual: [16]u8 = undefined;
    try memory.read(0x1ff0, &actual, .read);
    try std.testing.expectEqualSlices(u8, &sentinel, &actual);
}

test "guest umask keeps independent permission bits without changing the host mask" {
    const original = c.umask(0o022);
    defer _ = c.umask(original);
    var memory = Memory.init(std.testing.allocator);
    defer memory.deinit();
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .riscv64, .arm64 }) |architecture| {
        {
            var linux = Linux{ .allocator = std.testing.allocator };
            defer linux.deinit();
            var state = State{ .architecture = architecture };
            try std.testing.expectEqual(@as(u64, 0o022), try linux.invoke(&state, &memory, .umask, .{ std.math.maxInt(u64), 0, 0, 0, 0, 0 }));
            try std.testing.expectEqual(@as(c.mode_t, 0o022), c.umask(0o022));
            try std.testing.expectEqual(@as(u64, 0o777), try linux.invoke(&state, &memory, .umask, .{ 0o077, 0, 0, 0, 0, 0 }));
            var other = Linux{ .allocator = std.testing.allocator };
            defer other.deinit();
            try std.testing.expectEqual(@as(u64, 0o022), try other.invoke(&state, &memory, .umask, .{ 0, 0, 0, 0, 0, 0 }));
            try std.testing.expectEqual(@as(u64, 0o077), try linux.invoke(&state, &memory, .umask, .{ 0, 0, 0, 0, 0, 0 }));
        }
        try std.testing.expectEqual(@as(c.mode_t, 0o022), c.umask(0o022));
    }
}

test "wall clocks handle optional buffers and validate outputs before writing" {
    var memory = Memory.init(std.testing.allocator);
    defer memory.deinit();
    try memory.map(0x1000, 4096, .{ .read = true, .write = true });
    var linux = Linux{ .allocator = std.testing.allocator };
    defer linux.deinit();
    var state = State{ .architecture = .x86_64 };
    const before = try host.clock(.realtime);
    try std.testing.expectEqual(@as(u64, 0), try linux.invoke(&state, &memory, .gettimeofday, .{ 0x1100, 0x1200, 0, 0, 0, 0 }));
    const after = try host.clock(.realtime);
    const sec = try memory.readInt(0x1100, 64, .read);
    const micro = try memory.readInt(0x1108, 64, .read);
    const captured = @as(i128, sec) * 1_000_000 + micro;
    try std.testing.expect(captured >= @as(i128, before.sec) * 1_000_000 + @divTrunc(before.nsec, 1000));
    try std.testing.expect(captured <= @as(i128, after.sec) * 1_000_000 + @divTrunc(after.nsec, 1000));
    try std.testing.expect(micro < 1_000_000);
    try std.testing.expectEqual(@as(u64, 0), try memory.readInt(0x1200, 64, .read));
    for ([_][2]u64{ .{ 0, 0 }, .{ 0, 0x1200 }, .{ 0x1100, 0 } }) |pointers| {
        try std.testing.expectEqual(@as(u64, 0), try linux.invoke(&state, &memory, .gettimeofday, .{ pointers[0], pointers[1], 0, 0, 0, 0 }));
    }
    for ([_][2]u64{ .{ 0x1ff8, 0x1200 }, .{ 0x1100, 0x1ffc } }) |pointers| {
        const bytes = [_]u8{0xaa} ** 24;
        try memory.write(0x1100, &bytes);
        try memory.writeInt(0x1200, 64, 0xaaaaaaaaaaaaaaaa);
        try std.testing.expectEqual(negative(14), try linux.invoke(&state, &memory, .gettimeofday, .{ pointers[0], pointers[1], 0, 0, 0, 0 }));
        var actual: [24]u8 = undefined;
        try memory.read(0x1100, &actual, .read);
        try std.testing.expectEqualSlices(u8, &bytes, &actual);
        try std.testing.expectEqual(@as(u64, 0xaaaaaaaaaaaaaaaa), try memory.readInt(0x1200, 64, .read));
    }
    const seconds = try linux.invoke(&state, &memory, .time, .{ 0x1100, 0, 0, 0, 0, 0 });
    try std.testing.expect(seconds >= sec);
    try std.testing.expectEqual(seconds, try memory.readInt(0x1100, 64, .read));
    try std.testing.expect(try linux.invoke(&state, &memory, .time, .{ 0, 0, 0, 0, 0, 0 }) >= seconds);
    try std.testing.expectEqual(negative(14), try linux.invoke(&state, &memory, .time, .{ 0x1ffc, 0, 0, 0, 0, 0 }));
}
// The guest's virtual user/group 1000 stands for the host user that runs UNIVERSE; other owners pass through.
fn guestOwner(s: host.FileStat) [2]u32 {
    return .{ if (process.identity == 0 or s.uid == c.geteuid()) process.identity else s.uid, if (process.identity == 0 or s.gid == c.getegid()) process.identity else s.gid };
}
fn packStat(m: *Memory, address: u64, s: host.FileStat, x86: bool) !void {
    const owner = guestOwner(s);
    var b: [144]u8 = @splat(0);
    put(&b, 0, 64, s.dev);
    put(&b, 8, 64, s.ino);
    if (x86) {
        put(&b, 16, 64, s.nlink);
        put(&b, 24, 32, s.mode);
        put(&b, 28, 32, owner[0]);
        put(&b, 32, 32, owner[1]);
        put(&b, 40, 64, s.rdev);
        put(&b, 48, 64, @bitCast(s.size));
        put(&b, 56, 64, s.blksize);
        put(&b, 64, 64, @bitCast(s.blocks));
    } else {
        put(&b, 16, 32, s.mode);
        put(&b, 20, 32, s.nlink);
        put(&b, 24, 32, owner[0]);
        put(&b, 28, 32, owner[1]);
        put(&b, 32, 64, s.rdev);
        put(&b, 48, 64, @bitCast(s.size));
        put(&b, 56, 32, s.blksize);
        put(&b, 64, 64, @bitCast(s.blocks));
    }
    put(&b, 72, 64, @bitCast(s.atime.sec));
    put(&b, 80, 64, @intCast(s.atime.nsec));
    put(&b, 88, 64, @bitCast(s.mtime.sec));
    put(&b, 96, 64, @intCast(s.mtime.nsec));
    put(&b, 104, 64, @bitCast(s.ctime.sec));
    put(&b, 112, 64, @intCast(s.ctime.nsec));
    try m.write(address, b[0..if (x86) 144 else 128]);
}
fn packStatx(m: *Memory, address: u64, s: host.FileStat) !void {
    var b: [256]u8 = @splat(0);
    put(&b, 0, 32, if (s.birthtime != null) 0xfff else 0x7ff);
    put(&b, 4, 32, s.blksize);
    put(&b, 16, 32, s.nlink);
    const owner = guestOwner(s);
    put(&b, 20, 32, owner[0]);
    put(&b, 24, 32, owner[1]);
    put(&b, 28, 16, s.mode);
    put(&b, 32, 64, s.ino);
    put(&b, 40, 64, @bitCast(s.size));
    put(&b, 48, 64, @bitCast(s.blocks));
    const timestamps = [_]?host.Timestamp{ s.atime, s.birthtime, s.ctime, s.mtime };
    for (timestamps, 0..) |timestamp, index| if (timestamp) |value| {
        put(&b, 64 + index * 16, 64, @bitCast(value.sec));
        put(&b, 72 + index * 16, 32, @intCast(value.nsec));
    };
    // Split the same guest device numbers exposed by the legacy stat layouts.
    for ([_]u64{ s.rdev, s.dev }, 0..) |device, index| {
        put(&b, 128 + index * 8, 32, ((device >> 8) & 0xfff) | ((device >> 32) & 0xfffff000));
        put(&b, 132 + index * 8, 32, (device & 0xff) | ((device >> 12) & 0xffffff00));
    }
    try m.write(address, &b);
}
fn writeStatfs(m: *Memory, stat: host.DiskStat, address: u64) !void {
    var bytes: [120]u8 = @splat(0);
    const values = [_]u64{ stat.kind, stat.block_size, stat.blocks, stat.free, stat.available, stat.files, stat.files_free, stat.identity, stat.name_max, stat.fragment_size, stat.flags };
    for (values, 0..) |value, index| put(&bytes, index * 8, 64, value);
    try m.write(address, &bytes);
}
fn put(b: []u8, o: usize, w: u7, v: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, v, .little);
    @memcpy(b[o..][0 .. w / 8], bytes[0 .. w / 8]);
}
test "syscall buffers are checked before host reads and default files denied" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    var s = State{ .architecture = .x86_64 };
    var l = Linux{ .allocator = std.testing.allocator };
    defer l.deinit();
    s.set(0, 0);
    s.set(7, 0);
    s.set(6, 0);
    s.set(2, 1);
    try l.dispatch(&s, &m);
    try std.testing.expectEqual(negative(14), s.get(0));
    s.set(0, 257);
    s.set(7, @bitCast(@as(i64, -100)));
    try l.dispatch(&s, &m);
    try std.testing.expectEqual(negative(13), s.get(0));
    s.set(0, 9999);
    try std.testing.expectError(error.UnsupportedSyscall, l.dispatch(&s, &m));
    try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, .ftruncate, .{ 0, 0, 0, 0, 0, 0 }));
}

test "llistxattr maps the three Linux ABIs, filters native metadata, and checks output atomically" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "file", .data = "x" });
    try std.testing.expectEqual(@as(c_int, 0), c.symlinkat("file", tmp.dir.handle, "link"));
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", allocator);
    defer allocator.free(root);
    const path = try std.fmt.allocPrintSentinel(allocator, "{s}/file", .{root}, 0);
    defer allocator.free(path);
    const stored = if (@import("builtin").os.tag == .macos)
        host.xattr.setxattr(path.ptr, "user.universe", "x", 1, 0, 0)
    else
        c.setxattr(path.ptr, "user.universe", "x", 1, 0);
    try std.testing.expectEqual(@as(c_int, 0), stored);

    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.write(0x1000, "/file\x00");
    try m.write(0x1020, "/link\x00");
    try m.write(0x1040, "/dev/null\x00");
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |architecture| {
        var s = State{ .architecture = architecture };
        var l = Linux{ .allocator = allocator, .sysroot = root };
        defer l.deinit();
        const number: u64 = if (architecture == .x86_64) 195 else 12;
        try std.testing.expectEqual(Operation.llistxattr, try operation(s, number));
        try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, .llistxattr, .{ 0x1000, 0x1200, 4096, 0, 0, 0 }));
        l.allow_files = true;
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .llistxattr, .{ 0x1040, 0x1200, 4096, 0, 0, 0 }));
        const length = try l.invoke(&s, &m, .llistxattr, .{ 0x1000, 0, 0, 0, 0, 0 });
        try std.testing.expect(length >= "user.universe".len + 1);
        try std.testing.expectEqual(length, try l.invoke(&s, &m, .llistxattr, .{ 0x1000, 0x1200, 4096, 0, 0, 0 }));
        var names: [4096]u8 = undefined;
        try m.read(0x1200, names[0..@intCast(length)], .read);
        try std.testing.expect(std.mem.indexOf(u8, names[0..@intCast(length)], "user.universe\x00") != null);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .llistxattr, .{ 0x1020, 0x1200, 4096, 0, 0, 0 }));
        try m.write(0x1300, &@as([16]u8, @splat(0xa5)));
        try std.testing.expectEqual(negative(34), try l.invoke(&s, &m, .llistxattr, .{ 0x1000, 0x1300, 1, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x1300, 8, .read));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .llistxattr, .{ 0x1000, 0x5000, 4096, 0, 0, 0 }));
    }
}

test "Linux signal metadata checks guest layouts, masks and pointers" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |architecture| {
        var s = State{ .architecture = architecture };
        try std.testing.expectEqual(Operation.rt_sigaction, try operation(s, if (architecture == .x86_64) 13 else 134));
        try std.testing.expectEqual(Operation.rt_sigprocmask, try operation(s, if (architecture == .x86_64) 14 else 135));
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const offset: u64 = if (architecture == .riscv64) 16 else 24;
        try m.writeInt(0x1000, 64, 0x1234);
        try m.writeInt(0x1008, 64, 0xffffffffffffffff);
        try m.writeInt(0x1010, 64, 0x5678);
        try m.writeInt(0x1000 + offset, 64, 0x40102);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigaction, .{ 2, 0x1000, 0, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigaction, .{ 2, 0, 0x1100, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x1234), try m.readInt(0x1100, 64, .read));
        try std.testing.expectEqual(@as(u64, if (architecture == .riscv64) 0xd8000007 else 0xdc000007), try m.readInt(0x1108, 64, .read));
        try std.testing.expectEqual(@as(u64, 2), try m.readInt(0x1100 + offset, 64, .read));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .rt_sigaction, .{ 9, 0x1000, 0, 8, 0, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .rt_sigaction, .{ 2, 0x3000, 0, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x1234), std.mem.readInt(u64, l.signal_actions[1][0..8], .little));
        // Aliased old/new pointers still return the previous mask.
        try m.writeInt(0x1200, 64, 0x40102);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigprocmask, .{ 0, 0x1200, 0x1200, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1200, 64, .read));
        try std.testing.expectEqual(@as(u64, 2), l.threads.metadata().signal_mask);
        try m.writeInt(0x1200, 64, 4);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigprocmask, .{ 0, 0x1200, 0, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 6), l.threads.metadata().signal_mask);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigprocmask, .{ 1, 0x1200, 0, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 2), l.threads.metadata().signal_mask);
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .rt_sigprocmask, .{ 2, 0x1200, 0x3000, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 4), l.threads.metadata().signal_mask);
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .rt_sigprocmask, .{ 3, 0x1200, 0, 8, 0, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .rt_sigprocmask, .{ 2, 0, 0, 16, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigprocmask, .{ 99, 0, 0x1200, 8, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 4), try m.readInt(0x1200, 64, .read));
    }
}

test "standard signals coalesce, suspend until caught, restore masks and honor reset and nodefer" {
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var m = Memory.init(std.testing.allocator);
        defer m.deinit();
        try m.map(0x1000, 4096, .{ .read = true, .execute = true });
        try m.map(0x4000, 32768, .{ .read = true, .write = true });
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        var s = State{ .architecture = arch, .pc = 0x1100, .instructions = 123 };
        s.set(s.stackRegister(), 0xb000);
        const mask_offset: u64 = if (arch == .riscv64) 16 else 24;
        try m.writeInt(0x4000, 64, 0x1200);
        try m.writeInt(0x4008, 64, 4 | (if (arch == .x86_64) @as(u64, 0x4000000) else 0));
        try m.writeInt(0x4010, 64, 0x1300);
        try m.writeInt(0x4000 + mask_offset, 64, 0);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigaction, .{ 10, 0x4000, 0, 8, 0, 0 }));
        l.threads.metadata().signal_mask = 1 << 9;
        l.queueSignal(10, Signals.makeInfo(10, 0, 40, 1000, 0));
        l.queueSignal(10, Signals.makeInfo(10, 0, 41, 1000, 0));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigpending, .{ 0x4100, 8, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 1 << 9), try m.readInt(0x4100, 64, .read));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .rt_sigpending, .{ 0x4100, 16, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .rt_sigsuspend, .{ 0xc000, 8, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(?u64, null), l.threads.metadata().saved_signal_mask);
        try l.pollSignals(&s, &m);
        try std.testing.expectEqual(@as(u64, 0x1100), s.pc);
        try m.writeInt(0x4100, 64, Signals.unblockable);
        const suspended = try l.invoke(&s, &m, .rt_sigsuspend, .{ 0x4100, 8, 0, 0, 0, 0 });
        s.set(if (arch == .riscv64) 10 else 0, suspended);
        try std.testing.expect(l.threads.blocked());
        try std.testing.expectEqual(@as(u64, 0), l.threads.metadata().signal_mask);
        try l.pollSignals(&s, &m);
        try std.testing.expect(!l.threads.blocked());
        try std.testing.expectEqual(@as(u64, 0x1200), s.pc);
        try std.testing.expectEqual(@as(u64, 123), s.instructions);
        try std.testing.expectEqual(@as(u64, 0), l.signal_pending);
        try std.testing.expectEqual(@as(u64, 1 << 9), l.threads.metadata().signal_mask);
        const info_address = s.get(if (arch == .x86_64) 6 else if (arch == .arm64) 1 else 11);
        try std.testing.expectEqual(@as(u64, 40), try m.readInt(info_address + 16, 32, .read));
        if (arch != .x86_64) try m.check(l.signal_restorer.?, 8, .execute);
        if (arch == .x86_64) s.set(4, s.get(4) + 8);
        try std.testing.expectEqual(negative(4), try l.invoke(&s, &m, .rt_sigreturn, @splat(0)));
        try std.testing.expectEqual(@as(u64, 0x1100), s.pc);
        try std.testing.expectEqual(@as(u64, 1 << 9), l.threads.metadata().signal_mask);
        l.threads.metadata().signal_mask = 0;
        try m.writeInt(0x4008, 64, 4 | 0xc0000000 | (if (arch == .x86_64) @as(u64, 0x4000000) else 0));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigaction, .{ 10, 0x4000, 0, 8, 0, 0 }));
        l.queueSignal(10, Signals.makeInfo(10, 0, 42, 1000, 0));
        try l.pollSignals(&s, &m);
        try std.testing.expectEqual(@as(u64, 0), l.threads.metadata().signal_mask); // SA_NODEFER.
        try std.testing.expectEqualSlices(u8, &@as([32]u8, @splat(0)), &l.signal_actions[9]); // SA_RESETHAND.
        if (arch == .x86_64) s.set(4, s.get(4) + 8);
        _ = try l.invoke(&s, &m, .rt_sigreturn, @splat(0));
        l.queueSignal(12, Signals.makeInfo(12, 0, 42, 1000, 0));
        try m.writeInt(0x4000, 64, 1);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .rt_sigaction, .{ 12, 0x4000, 0, 8, 0, 0 }));
        l.queueSignal(12, Signals.makeInfo(12, 0, 42, 1000, 0));
        try std.testing.expectEqual(@as(u64, 0), l.signal_pending); // Ignoring discards pending and future signals.
        l.queueSignal(13, Signals.makeInfo(13, 128, 0, 0, 0));
        try l.pollSignals(&s, &m);
        try std.testing.expectEqual(@as(?u8, 141), l.exit_code);
        try std.testing.expectEqual(@as(u7, 13), l.exit_signal);
    }
}

test "fcntl duplicates use the lowest guest slot, independent flags and shared file offsets" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "duplicate", .{ .read = true });
    defer file.close(std.testing.io);
    try std.testing.expectEqual(@as(isize, 3), c.write(file.handle, "abc", 3));
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        // Borrowed stdin can be cloned without owning or closing the host's original fd.
        l.descriptors[0] = file.handle;
        try std.testing.expectEqual(Operation.fcntl, try operation(s, if (arch == .x86_64) 72 else 25));
        try std.testing.expectEqual(@as(i64, 0), c.lseek(file.handle, 0, c.SEEK_SET));
        try std.testing.expectEqual(@as(u64, 5), try l.invoke(&s, &m, .fcntl, .{ 0, 1030, 5, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 6), try l.invoke(&s, &m, .fcntl, .{ 5, 0, 5, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 3), try l.invoke(&s, &m, .fcntl, .{ 0, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .fcntl, .{ 5, 1, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fcntl, .{ 6, 1, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fcntl, .{ 5, 3, 0, 0, 0, 0 }));
        for ([_]u64{ 0, 5, 6 }, 0..) |fd, i| {
            try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .read, .{ fd, 0x1000 + i, 1, 0, 0, 0 }));
            try std.testing.expectEqual(@as(u64, 'a' + i), try m.readInt(0x1000 + i, 8, .read));
        }
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 5, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 5), try l.invoke(&s, &m, .fcntl, .{ 6, 0, 5, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .fcntl, .{ 5, 1, 0, 0, 0, 0 }));
        for ([_]u64{ 64, 0xffffffff }) |minimum| try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .fcntl, .{ 0, 0, minimum, 0, 0, 0 }));
        try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .fcntl, .{ 64, 1030, 3, 0, 0, 0 }));
        // Fill the table with borrowed handles: failure must leave every occupied slot intact.
        for (&l.descriptors, &l.borrowed) |*fd, *borrowed| if (fd.* == null) {
            fd.* = file.handle;
            borrowed.* = true;
        };
        const before = l.descriptors;
        try std.testing.expectEqual(negative(24), try l.invoke(&s, &m, .fcntl, .{ 0, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
        try std.testing.expect(c.fcntl(file.handle, c.F_GETFD) >= 0);
    }
}

test "dup uses the lowest slot, shares offsets and preserves borrowed host handles" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "dup", .{ .read = true });
    defer file.close(std.testing.io);
    try std.testing.expectEqual(@as(isize, 3), c.write(file.handle, "abc", 3));
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        l.descriptors[0] = file.handle;
        l.fd_flags[0] = 1;
        l.open_flags[0] = 2 | 0x80000;
        try std.testing.expectEqual(Operation.dup, try operation(s, if (arch == .x86_64) 32 else 23));
        try std.testing.expectEqual(@as(i64, 0), c.lseek(file.handle, 0, c.SEEK_SET));
        try std.testing.expectEqual(@as(u64, 3), try l.invoke(&s, &m, .dup, .{ 0x100000000, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u32, 0), l.fd_flags[3]);
        try std.testing.expectEqual(@as(u64, 2), l.open_flags[3]);
        try std.testing.expectEqual(@as(u32, 1), l.fd_flags[0]);
        try std.testing.expect(!l.borrowed[3] and l.descriptors[3] != file.handle);
        try std.testing.expect(c.fcntl(l.descriptors[3].?, c.F_GETFD) & c.FD_CLOEXEC != 0);
        for ([_]u64{ 0, 3 }, 0..) |fd, n| {
            try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .read, .{ fd, 0x1000 + n, 1, 0, 0, 0 }));
            try std.testing.expectEqual(@as(u64, 'a' + n), try m.readInt(0x1000 + n, 8, .read));
        }
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .close, .{ 0, 0, 0, 0, 0, 0 }));
        try std.testing.expect(c.fcntl(file.handle, c.F_GETFD) >= 0);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .dup, .{ 3, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .read, .{ 0, 0x1002, 1, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 'c'), try m.readInt(0x1002, 8, .read));
        for ([_]u64{ 64, 0xffffffff }) |bad| try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .dup, .{ bad, 0, 0, 0, 0, 0 }));
        for (&l.descriptors, &l.borrowed) |*fd, *borrowed| if (fd.* == null) {
            fd.* = file.handle;
            borrowed.* = true;
        };
        const before = l.descriptors;
        try std.testing.expectEqual(negative(24), try l.invoke(&s, &m, .dup, .{ 0, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
    }
}

test "dup2 replaces exact guest slots without closing borrowed handles or leaking directory streams" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "dup2", .{ .read = true });
    defer file.close(std.testing.io);
    try std.testing.expectEqual(@as(isize, 3), c.write(file.handle, "abc", 3));
    try std.testing.expectEqual(Operation.dup2, try operation(.{ .architecture = .x86_64 }, 33));
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        l.descriptors[0] = file.handle;
        l.descriptors[2] = file.handle;
        l.fd_flags[0] = 1;
        l.open_flags[0] = 2 | 0x80000;
        try std.testing.expectEqual(@as(i64, 0), c.lseek(file.handle, 0, c.SEEK_SET));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .dup2, .{ 0x100000000, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u32, 1), l.fd_flags[0]);
        try std.testing.expectEqual(@as(u64, 2), try l.invoke(&s, &m, .dup2, .{ 0, 0x100000002, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u32, 0), l.fd_flags[2]);
        try std.testing.expectEqual(@as(u64, 2), l.open_flags[2]);
        try std.testing.expect(!l.borrowed[2] and l.descriptors[2] != file.handle);
        try std.testing.expect(c.fcntl(file.handle, c.F_GETFD) >= 0);
        for ([_]u64{ 0, 2 }, 0..) |fd, n| {
            try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .read, .{ fd, 0x1000 + n, 1, 0, 0, 0 }));
            try std.testing.expectEqual(@as(u64, 'a' + n), try m.readInt(0x1000 + n, 8, .read));
        }
        // Real cached DIR ownership must be reclaimed when its guest slot is replaced.
        const dir_fd = c.openat(tmp.dir.handle, ".", c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC);
        try std.testing.expect(dir_fd >= 0);
        try std.testing.expectEqual(@as(u64, 3), l.register(dir_fd, 0, 3));
        const stream_fd = c.dup(dir_fd);
        try std.testing.expect(stream_fd >= 0);
        l.directories[3] = c.fdopendir(stream_fd);
        try std.testing.expect(l.directories[3] != null);
        try std.testing.expectEqual(@as(u64, 3), try l.invoke(&s, &m, .dup2, .{ 0, 3, 0, 0, 0, 0 }));
        try std.testing.expect(l.directories[3] == null);
        try std.testing.expect(c.fcntl(dir_fd, c.F_GETFD) < 0 and c.fcntl(stream_fd, c.F_GETFD) < 0);
        for ([_][2]u64{ .{ 64, 2 }, .{ 0, 64 }, .{ 0xffffffff, 2 }, .{ 0, 0xffffffff }, .{ 64, 64 } }) |bad| {
            const before = l.descriptors;
            try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .dup2, .{ bad[0], bad[1], 0, 0, 0, 0 }));
            try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
        }
        for (&l.descriptors, &l.borrowed) |*fd, *borrowed| if (fd.* == null) {
            fd.* = file.handle;
            borrowed.* = true;
        };
        const replaced = l.descriptors[2].?;
        try std.testing.expectEqual(@as(u64, 2), try l.invoke(&s, &m, .dup2, .{ 3, 2, 0, 0, 0, 0 }));
        try std.testing.expect(c.fcntl(replaced, c.F_GETFD) < 0);
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .read, .{ 2, 0x1002, 1, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 'c'), try m.readInt(0x1002, 8, .read));
    }
}

test "dup3 maps all Linux ABIs and validates flags before descriptor errors" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        try std.testing.expectEqual(Operation.dup3, try operation(s, if (arch == .x86_64) 292 else 24));
        for ([_]u64{ 0, 0x80000, 0x100080000 }) |flags| {
            try std.testing.expectEqual(@as(u64, 3), try l.invoke(&s, &m, .dup3, .{ 1, 3, flags, 0, 0, 0 }));
            try std.testing.expectEqual(@as(u32, @intFromBool(flags & 0x80000 != 0)), l.fd_flags[3]);
            try std.testing.expectEqual(@as(u64, 1 | (flags & 0x80000)), l.open_flags[3]);
            try std.testing.expect(c.fcntl(l.descriptors[3].?, c.F_GETFD) & c.FD_CLOEXEC != 0);
            try std.testing.expectEqual(@as(u32, 0), l.fd_flags[1]);
        }
        const before = l.descriptors;
        for ([_][3]u64{ .{ 1, 1, 0 }, .{ 64, 64, 0 }, .{ 1, 3, 1 }, .{ 64, 3, 0xffffffff }, .{ 1, 64, 1 } }) |bad|
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .dup3, .{ bad[0], bad[1], bad[2], 0, 0, 0 }));
        for ([_][2]u64{ .{ 64, 3 }, .{ 1, 64 }, .{ 0xffffffff, 3 }, .{ 1, 0xffffffff } }) |bad|
            try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .dup3, .{ bad[0], bad[1], 0, 0, 0, 0 }));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
        try std.testing.expectEqual(@as(u32, 1), l.fd_flags[3]);
    }
}

test "getppid reports the virtual parent across Linux ABIs and shared-process guest threads" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 110 else 173);
        try std.testing.expectEqual(Operation.getppid, op);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, @splat(0xffffffffffffffff)));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .getpid, @splat(0)));
        try l.threads.records.append(l.allocator, .{ .id = 1, .context = s, .data = .{} });
        try l.threads.records.append(l.allocator, .{ .id = 2, .context = s, .data = .{} });
        l.threads.current = 1;
        try std.testing.expectEqual(@as(u64, 2), try l.invoke(&s, &m, .gettid, @splat(0)));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .getpid, @splat(0)));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, @splat(0)));
    }
}

test "getgroups exposes only virtual groups, validates signed sizes and leaves buffers untouched" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.writeInt(0x1000, 64, 0x123456789abcdef0);
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 115 else 158);
        try std.testing.expectEqual(Operation.getgroups, op);
        for ([_]u64{ 0, 1, 65536, 0x7fffffff, 0x100000000, 0xffffffff00000001 }) |size| {
            for ([_]u64{ 0, 1, 0x1000, 0xffffffffffffffff }) |pointer|
                try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ size, pointer, 0, 0, 0, 0 }));
        }
        for ([_]u64{ 0xffffffff, 0xffffffffffffffff, 0x80000000 }) |size|
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ size, 0x1000, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), try m.readInt(0x1000, 64, .read));
        try std.testing.expectEqual(@as(u64, 1000), try l.invoke(&s, &m, .getuid, @splat(0)));
        try std.testing.expect(m.fault == null);
    }
}

test "setuid and setgid retain the guest's unprivileged identity without touching host credentials" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    const host_ids = [_]u32{ c.getuid(), c.geteuid(), c.getgid(), c.getegid() };
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        for ([_]Operation{ .setuid, .setgid }) |op| {
            const number: u64 = if (op == .setuid) (if (arch == .x86_64) @as(u64, 105) else 146) else (if (arch == .x86_64) @as(u64, 106) else 144);
            try std.testing.expectEqual(op, try operation(s, number));
            for ([_]u64{ 1000, 0x1000003e8 }) |id|
                try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ id, 0, 0, 0, 0, 0 }));
            for ([_]u64{ 0, 1001, 0xfffffffe, 0x100000000 }) |id|
                try std.testing.expectEqual(negative(1), try l.invoke(&s, &m, op, .{ id, 0, 0, 0, 0, 0 }));
            for ([_]u64{ 0xffffffff, 0xffffffffffffffff }) |id|
                try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ id, 0, 0, 0, 0, 0 }));
        }
        const numbers: [4]u64 = if (arch == .x86_64) .{ 102, 104, 107, 108 } else .{ 174, 175, 176, 177 };
        for (numbers) |number|
            try std.testing.expectEqual(@as(u64, 1000), try l.invoke(&s, &m, try operation(s, number), @splat(0)));
    }
    const after = [_]u32{ c.getuid(), c.geteuid(), c.getgid(), c.getegid() };
    try std.testing.expectEqualSlices(u32, &host_ids, &after);
}

test "unavailable sendfile returns ENOSYS on each Linux ABI without side effects" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.writeInt(0x1000, 64, 123);
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 40 else 71);
        try std.testing.expectEqual(Operation.sendfile, op);
        const before = l.descriptors;
        for ([_]u64{ 0, 0x1000, 1 }) |offset|
            try std.testing.expectEqual(negative(38), try l.invoke(&s, &m, op, .{ 1, 0, offset, 1024, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 123), try m.readInt(0x1000, 64, .read));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
        try std.testing.expect(m.fault == null);
    }
}

test "statx shares checked metadata for paths, links, descriptors, pipes and devices on each Linux ABI" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var sample = Device.stat(.zero);
    sample.size = 0x100000003;
    sample.blocks = 0x100000001;
    sample.atime = .{ .sec = -1, .nsec = 123 };
    sample.birthtime = .{ .sec = -2, .nsec = 456 };
    try packStatx(&m, 0x1200, sample);
    try std.testing.expectEqual(@as(u64, 0xfff), try m.readInt(0x1200, 32, .read));
    try std.testing.expectEqual(@as(u64, 0x100000003), try m.readInt(0x1228, 64, .read));
    try std.testing.expectEqual(@as(u64, 0x100000001), try m.readInt(0x1230, 64, .read));
    try std.testing.expectEqual(@as(u64, 0xffffffffffffffff), try m.readInt(0x1240, 64, .read));
    try std.testing.expectEqual(@as(u64, 123), try m.readInt(0x1248, 32, .read));
    try std.testing.expectEqual(@as(u64, 0xfffffffffffffffe), try m.readInt(0x1250, 64, .read));
    try std.testing.expectEqual(@as(u64, 456), try m.readInt(0x1258, 32, .read));
    try m.write(0x1000, "/file\x00");
    try m.write(0x1020, "file\x00");
    try m.write(0x1040, "/missing\x00");
    try m.write(0x1060, "\x00");
    try m.write(0x1080, "/link\x00");
    try m.write(0x10a0, "/dev/zero\x00");
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "file", .{ .read = true });
    defer file.close(std.testing.io);
    try std.testing.expectEqual(@as(isize, 3), c.write(file.handle, "abc", 3));
    try std.testing.expectEqual(@as(c_int, 0), c.symlinkat("file", tmp.dir.handle, "link"));
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    const native = try host.statFd(file.handle);
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator, .sysroot = root };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 332 else 291);
        try std.testing.expectEqual(Operation.statx, op);
        const copy = c.dup(file.handle);
        try std.testing.expect(copy >= 0);
        const fd = l.register(copy, 2, 0);
        const directory = c.dup(tmp.dir.handle);
        try std.testing.expect(directory >= 0);
        const dir = l.register(directory, 0, 0);
        try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, op, .{ 64, 0x1000, 0, 0xfff, 0x1200, 0 }));
        for ([_]u64{ 0, 0x1060 }) |path| {
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ fd | 0x100000000, path, 0x1000, 0x100000fff, 0x1200, 0 }));
            try std.testing.expectEqual(native.ino, try m.readInt(0x1220, 64, .read));
        }
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 64, 0x10a0, 0, 0xfff, 0x1200, 0 }));
        try std.testing.expectEqual(@as(u64, 0x7ff), try m.readInt(0x1200, 32, .read));
        try std.testing.expectEqual(@as(u64, 1), try m.readInt(0x1280, 32, .read));
        try std.testing.expectEqual(@as(u64, 5), try m.readInt(0x1284, 32, .read));
        l.allow_files = true;
        for ([_][3]u64{ .{ 64, 0x1000, 0x800 }, .{ dir, 0x1020, 0 }, .{ 64, 0x1080, 0 } }) |args| {
            try m.write(0x11ff, &@as([258]u8, @splat(0xa5)));
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ args[0], args[1], args[2], 0x10000, 0x1200, 0 }));
            try std.testing.expectEqual(@as(u64, 3), try m.readInt(0x1228, 64, .read));
            try std.testing.expectEqual(native.ino, try m.readInt(0x1220, 64, .read));
            try std.testing.expectEqual(@as(u64, native.mode), try m.readInt(0x121c, 16, .read));
            for (144..256) |offset| try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1200 + offset, 8, .read));
            try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x11ff, 8, .read));
            try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x1300, 8, .read));
        }
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 64, 0x1080, 0x100, 0xfff, 0x1200, 0 }));
        try std.testing.expectEqual(@as(u64, 0o120000), (try m.readInt(0x121c, 16, .read)) & 0o170000);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1100, 0, 0, 0, 0, 0 }));
        const input = try m.readInt(0x1100, 32, .read);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ input, 0, 0x1000, 0xfff, 0x1200, 0 }));
        try std.testing.expectEqual(@as(u64, 1000), try m.readInt(0x1214, 32, .read));
        try std.testing.expectEqual(@as(u64, 1000), try m.readInt(0x1218, 32, .read));
        try std.testing.expectEqual(@as(u64, Pipe.capacity), try m.readInt(0x1204, 32, .read));
        try std.testing.expectEqual(negative(2), try l.invoke(&s, &m, op, .{ 64, 0x1040, 0, 0xfff, 0x1200, 0 }));
        try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, op, .{ 64, 0, 0x1000, 0xfff, 0x1200, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, op, .{ fd, 0, 0, 0xfff, 0x1200, 0 }));
        for ([_]u64{ 2, 0x6000 }) |flags| try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ fd, 0x1000, flags, 0xfff, 0x1200, 0 }));
        for ([_]u64{ 0x2000, 0x4000 }) |flags| try std.testing.expectEqual(negative(95), try l.invoke(&s, &m, op, .{ fd, 0x1000, flags, 0xfff, 0x1200, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ fd, 0x1000, 0, 0x80000000, 0x1200, 0 }));
        try m.write(0x1f80, &@as([128]u8, @splat(0xa5)));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, op, .{ fd, 0, 0x1000, 0xfff, 0x1f80, 0 }));
        for (0..128) |offset| try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x1f80 + offset, 8, .read));
        try std.testing.expect(m.fault == null);
    }
}

test "statfs writes the LP64 volume layout on each ABI with grants, FD truncation and transactional faults" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.write(0x1000, "/file\x00/missing\x00/dev/zero\x00");
    const sample = host.DiskStat{ .kind = 0x0123456789abcdef, .unit = 4096, .block_size = 8192, .blocks = 0x100000003, .free = 0x100000002, .available = 0x100000001, .files = 0x200000002, .files_free = 0x200000001, .identity = 0x89abcdef01234567, .name_max = 255, .fragment_size = 4096, .flags = 0x2f };
    try writeStatfs(&m, sample, 0x1800);
    const words = [_]u64{ 0x0123456789abcdef, 8192, 0x100000003, 0x100000002, 0x100000001, 0x200000002, 0x200000001, 0x89abcdef01234567, 255, 4096, 0x2f, 0, 0, 0, 0 };
    for (words, 0..) |value, index| try std.testing.expectEqual(value, try m.readInt(0x1800 + index * 8, 64, .read));
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "file", .{ .read = true });
    defer file.close(std.testing.io);
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    const native = try host.diskStatFd(file.handle);
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator, .sysroot = root };
        defer l.deinit();
        const copy = c.dup(file.handle);
        try std.testing.expect(copy >= 0);
        const fd = l.register(copy, 2, 0);
        const op = try operation(s, if (arch == .x86_64) 137 else 43);
        const fd_op = try operation(s, if (arch == .x86_64) 138 else 44);
        try std.testing.expectEqual(Operation.statfs, op);
        try std.testing.expectEqual(Operation.fstatfs, fd_op);
        try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, op, .{ 0x1000, 0x1800, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(95), try l.invoke(&s, &m, op, .{ 0x100f, 0x1800, 0, 0, 0, 0 }));
        l.allow_files = true;
        for ([_]Operation{ op, fd_op }) |query| {
            const first = if (query == op) @as(u64, 0x1000) else fd | 0x100000000;
            try m.write(0x17ff, &@as([122]u8, @splat(0xa5)));
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, query, .{ first, 0x1800, 0, 0, 0, 0 }));
            const expected = [_]u64{ native.kind, native.block_size, native.blocks, 0, 0, native.files, 0, native.identity, native.name_max, native.fragment_size, native.flags };
            for (expected, 0..) |value, index| {
                const actual = try m.readInt(0x1800 + index * 8, 64, .read);
                if (index == 3 or index == 4) try std.testing.expect(actual <= try m.readInt(0x1810, 64, .read)) else if (index == 2) try std.testing.expect(actual > 0) else if (index != 5 and index != 6) try std.testing.expectEqual(value, actual);
            }
            for (88..120) |offset| try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1800 + offset, 8, .read));
            try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x17ff, 8, .read));
            try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x1878, 8, .read));
            try m.write(0x1fc0, &@as([64]u8, @splat(0xa5)));
            try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, query, .{ first, 0x1fc0, 0, 0, 0, 0 }));
            for (0..64) |offset| try std.testing.expectEqual(@as(u64, 0xa5), try m.readInt(0x1fc0 + offset, 8, .read));
        }
        try std.testing.expectEqual(negative(2), try l.invoke(&s, &m, op, .{ 0x1006, 0x1800, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, op, .{ 1, 0x1800, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, fd_op, .{ 64, 0x1800, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(i64, 0), c.lseek(copy, 0, c.SEEK_CUR));
        try std.testing.expect(m.fault == null);
    }
}

test "prctl exposes only the unprivileged guest bounding set and rejects privilege changes on each ABI" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.writeInt(0x1000, 64, 0x123456789abcdef0);
    const host_ids = [_]u32{ c.getuid(), c.geteuid(), c.getgid(), c.getegid() };
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 157 else 167);
        try std.testing.expectEqual(Operation.prctl, op);
        const before = l.descriptors;
        for (0..41) |capability|
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 0x100000017, capability, 1, 1, 1, 0 }));
        for ([_]u64{ 41, 0xffffffff, 0x100000000 }) |capability|
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ 23, capability, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 27, 1, 1, 1, 1, 0 }));
        for ([_]u64{ 24, 28 }) |option|
            try std.testing.expectEqual(negative(1), try l.invoke(&s, &m, op, .{ option, 0, 0, 0, 0, 0 }));
        for ([_]u64{ 0, 38, 0xffffffff }) |option|
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ option, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqualSlices(?c_int, &before, &l.descriptors);
        try std.testing.expectEqual(@as(u64, 1000), try l.invoke(&s, &m, .getuid, @splat(0)));
        try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), try m.readInt(0x1000, 64, .read));
        try std.testing.expect(m.fault == null);
    }
    const after = [_]u32{ c.getuid(), c.geteuid(), c.getgid(), c.getegid() };
    try std.testing.expectEqualSlices(u32, &host_ids, &after);
}

test "prctl records no_new_privs and reports no parent death signal on each ABI" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 157 else 167);
        try m.writeInt(0x1000, 64, 0xaaaaaaaaaaaaaaaa);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 2, 0x1000, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0xaaaaaaaa00000000), try m.readInt(0x1000, 64, .read));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, op, .{ 2, 0x9000, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 39, 0, 0, 0, 0, 0 }));
        // The flag only accepts 1 with zero trailing arguments, so it cannot be cleared.
        for ([_][4]u64{ .{ 0, 0, 0, 0 }, .{ 2, 0, 0, 0 }, .{ 1, 1, 0, 0 }, .{ 1, 0, 1, 0 }, .{ 1, 0, 0, 1 } }) |bad|
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ 38, bad[0], bad[1], bad[2], bad[3], 0 }));
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 39, 0, 0, 0, 0, 0 }));
        for (0..2) |_| try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ 38, 1, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ 38, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ 39, 1, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, op, .{ 39, 0, 0, 0, 0, 0 }));
        // Children inherit it, through both fork and exec.
        var child = try l.fork(2);
        defer child.deinit();
        try std.testing.expectEqual(@as(u64, 1), try child.invoke(&s, &m, op, .{ 39, 0, 0, 0, 0, 0 }));
        child.afterExec(0x4000);
        try std.testing.expectEqual(@as(u64, 1), try child.invoke(&s, &m, op, .{ 39, 0, 0, 0, 0, 0 }));
        // A new thread inherits it too.
        _ = try l.threads.clone(std.testing.allocator, s, &m, .{ 0x10f00, 0x1800, 0, 0, 0, 0 });
        try std.testing.expect(try l.threads.schedule(&s));
        try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, op, .{ 39, 0, 0, 0, 0, 0 }));
    }
}

test "file advice validates all Linux ABIs and FIFO errors without changing file state" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.writeInt(0x1010, 64, 0x123456789abcdef0);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "advice", .{ .read = true });
    defer file.close(std.testing.io);
    try std.testing.expectEqual(@as(isize, 6), c.write(file.handle, "abcdef", 6));
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        const op = try operation(s, if (arch == .x86_64) 221 else 223);
        try std.testing.expectEqual(Operation.fadvise64, op);
        const copy = c.dup(file.handle);
        try std.testing.expect(copy >= 0);
        const fd = l.register(copy, 2, 0);
        try std.testing.expectEqual(@as(i64, 2), c.lseek(copy, 2, c.SEEK_SET));
        var native_pipe: [2]c_int = undefined;
        try std.testing.expectEqual(@as(c_int, 0), c.pipe(&native_pipe));
        const input = l.register(native_pipe[0], 0, 0);
        _ = l.register(native_pipe[1], 1, 0);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0, 0, 0, 0, 0 }));
        const guest_pipe = try m.readInt(0x1000, 32, .read);
        const device = try l.allocator.create(Device);
        device.* = .{ .allocator = l.allocator, .kind = .zero, .status = 2 };
        device.retain();
        const zero = l.register(Device.fd, 2, 0);
        l.devices[@intCast(zero)] = device;
        const descriptors = l.descriptors;
        const flags = l.open_flags;
        for ([_]u64{ fd, fd | 0x100000000, zero }) |number| {
            for (0..6) |advice| {
                for ([_]u64{ 0, 0x7fffffffffffffff, 0xffffffffffffffff }) |offset| {
                    for ([_]u64{ 0, 17, 0x7fffffffffffffff }) |length|
                        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, op, .{ number, offset, length, advice | 0x100000000, 0, 0 }));
                }
            }
            try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ number, 0, 0x8000000000000000, 0, 0, 0 }));
            for ([_]u64{ 6, 0xffffffff, 0x100000006 }) |advice|
                try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, op, .{ number, 0, 0, advice, 0, 0 }));
        }
        for ([_]u64{ input, guest_pipe }) |number|
            try std.testing.expectEqual(negative(29), try l.invoke(&s, &m, op, .{ number, 0, 0xffffffffffffffff, 6, 0, 0 }));
        for ([_]u64{ 63, 64, 0xffffffff }) |number|
            try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, op, .{ number, 0, 0xffffffffffffffff, 6, 0, 0 }));
        try std.testing.expectEqual(@as(i64, 2), c.lseek(copy, 0, c.SEEK_CUR));
        var bytes: [4]u8 = undefined;
        try std.testing.expectEqual(@as(isize, 4), c.read(copy, &bytes, bytes.len));
        try std.testing.expectEqualSlices(u8, "cdef", &bytes);
        try std.testing.expectEqualSlices(?c_int, &descriptors, &l.descriptors);
        try std.testing.expectEqualSlices(u64, &flags, &l.open_flags);
        try std.testing.expectEqual(@as(u64, 0x123456789abcdef0), try m.readInt(0x1010, 64, .read));
        try std.testing.expect(m.fault == null);
    }
}

test "poll translates guest descriptors and normal events without partial writes" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var l = Linux{ .allocator = std.testing.allocator };
    defer l.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const file = try tmp.dir.createFile(std.testing.io, "poll", .{ .read = true });
    defer file.close(std.testing.io);
    const native = c.dup(file.handle);
    try std.testing.expect(native >= 0);
    const fd = l.register(native, 2, 0);
    var s = State{ .architecture = .x86_64 };
    try std.testing.expectEqual(Operation.poll, try operation(s, 7));
    var rows: [24]u8 = @splat(0);
    put(&rows, 0, 32, 64); // Invalid guest fd: ready immediately, even with no requested events.
    put(&rows, 8, 32, 0xffffffff); // Negative guest fd: ignored.
    put(&rows, 16, 32, fd);
    for ([_]u16{ 4, 256 }) |events| {
        put(&rows, 20, 16, events);
        try m.write(0x1fe8, &rows);
        try std.testing.expectEqual(@as(u64, 2), try l.invoke(&s, &m, .poll, .{ 0x1fe8, 3, 10000, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 32), try m.readInt(0x1fee, 16, .read));
        try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1ff6, 16, .read));
        try std.testing.expectEqual(@as(u64, events), try m.readInt(0x1ffe, 16, .read));
    }
    var before: [24]u8 = undefined;
    try m.read(0x1fe8, &before, .read);
    try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .poll, .{ 0x1fe9, 3, 0, 0, 0, 0 }));
    var after: [24]u8 = undefined;
    try m.read(0x1fe8, &after, .read);
    try std.testing.expectEqualSlices(u8, &before, &after);
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .poll, .{ 0x1000, 65, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .poll, .{ 0, 0, 0, 0, 0, 0 }));
}

test "alternate signal stack state validates size, active changes and output faults" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var l = Linux{ .allocator = std.testing.allocator };
        defer l.deinit();
        var s = State{ .architecture = arch };
        s.set(s.stackRegister(), 0x9000);
        try std.testing.expectEqual(Operation.sigaltstack, try operation(s, if (arch == .x86_64) 131 else 132));
        var stack_bytes: [24]u8 = @splat(0);
        put(&stack_bytes, 0, 64, 0x2200);
        put(&stack_bytes, 8, 32, 1); // Linux accepts SS_ONSTACK on installation as zero.
        put(&stack_bytes, 16, 64, 8192);
        try m.write(0x1fc0, &stack_bytes);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0x1fe8, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 2), try m.readInt(0x1ff0, 32, .read));
        try std.testing.expectEqual(@as(u32, 0), std.mem.readInt(u32, l.threads.metadata().alternate_stack[8..12], .little));
        s.set(s.stackRegister(), 0x3000);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .sigaltstack, .{ 0, 0x1fe8, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 1), try m.readInt(0x1ff0, 32, .read));
        const old = l.threads.metadata().alternate_stack;
        try std.testing.expectEqual(negative(1), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(old, l.threads.metadata().alternate_stack);
        s.set(s.stackRegister(), 0x9000);
        put(&stack_bytes, 8, 32, 0x80000000);
        try m.write(0x1fc0, &stack_bytes);
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0x1fe9, 0, 0, 0, 0 }));
        try std.testing.expectEqual(old, l.threads.metadata().alternate_stack);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0, 0, 0, 0, 0 }));
        put(&stack_bytes, 8, 32, 4);
        try m.write(0x1fc0, &stack_bytes);
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0, 0, 0, 0, 0 }));
        put(&stack_bytes, 8, 32, 0);
        put(&stack_bytes, 16, 64, 1);
        try m.write(0x1fc0, &stack_bytes);
        try std.testing.expectEqual(negative(12), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0, 0, 0, 0, 0 }));
        put(&stack_bytes, 8, 32, 2);
        try m.write(0x1fc0, &stack_bytes);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .sigaltstack, .{ 0x1fc0, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(@as(u64, 0), std.mem.readInt(u64, l.threads.metadata().alternate_stack[0..8], .little));
        try std.testing.expectEqual(@as(u64, 0), std.mem.readInt(u64, l.threads.metadata().alternate_stack[16..24], .little));
    }
}

test "Linux sleep validates timespecs, preserves outputs and wakes only on its deadline" {
    const a = std.testing.allocator;
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var m = Memory.init(a);
        defer m.deinit();
        try m.map(0x1000, 4096, .{ .read = true, .write = true });
        var l = Linux{ .allocator = a };
        defer l.deinit();
        var s = State{ .architecture = arch, .instructions = 99 };
        try std.testing.expectEqual(Operation.nanosleep, try operation(s, if (arch == .x86_64) 35 else 101));
        try std.testing.expectEqual(Operation.clock_nanosleep, try operation(s, if (arch == .x86_64) 230 else 115));
        try m.writeInt(0x1200, 64, 0xaaaaaaaaaaaaaaaa);
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .nanosleep, .{ 0x1100, 0xffffffffffffffff, 0, 0, 0, 0 }));
        for ([_]u64{ 0, 1 }) |clock|
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_nanosleep, .{ clock, 1, 0x1100, 0x1200, 0, 0 }));
        try m.writeInt(0x1108, 64, 1_000_000_000);
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .nanosleep, .{ 0x1100, 0, 0, 0, 0, 0 }));
        try m.writeInt(0x1100, 64, 0xffffffffffffffff);
        try m.writeInt(0x1108, 64, 0);
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .nanosleep, .{ 0x1100, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .nanosleep, .{ 0x1ff8, 0, 0, 0, 0, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .clock_nanosleep, .{ 3, 0, 0x1100, 0, 0, 0 }));
        try std.testing.expectEqual(negative(95), try l.invoke(&s, &m, .clock_nanosleep, .{ 2, 0, 0x1100, 0, 0, 0 }));
        try m.writeInt(0x1100, 64, 0);
        // Linux ignores flag bits other than TIMER_ABSTIME.
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_nanosleep, .{ 1, 2, 0x1100, 0, 0, 0 }));
        try std.testing.expectEqual(@as(usize, 0), l.threads.records.items.len);
        try m.writeInt(0x1100, 64, std.math.maxInt(i64)); // Large valid intervals saturate rather than overflow.
        try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_nanosleep, .{ 0, 0, 0x1100, 0x1200, 0, 0 }));
        try std.testing.expect(l.threads.blocked());
        try std.testing.expect(!l.threads.records.items[0].wait.?.realtime);
        try std.testing.expectEqual(@as(u64, 0), l.threads.wake(0, false, 0xffffffff, 1));
        l.threads.records.items[0].wait.?.deadline = 0;
        s.set(if (arch == .riscv64) 10 else 0, 123);
        try std.testing.expect(try l.threads.schedule(&s));
        try std.testing.expectEqual(@as(u64, 0), s.get(if (arch == .riscv64) 10 else 0));
        try std.testing.expectEqual(@as(u64, 99), s.instructions);
        try std.testing.expectEqual(@as(u64, 0xaaaaaaaaaaaaaaaa), try m.readInt(0x1200, 64, .read));
    }
}

test "futex wake without waiters and mismatched waits check mapped words" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var l = Linux{ .allocator = std.testing.allocator };
    defer l.deinit();
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        try std.testing.expectEqual(Operation.futex, try operation(s, if (arch == .x86_64) 202 else 98));
        for ([_]u64{ 1, 129, 10, 138 }) |command|
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .futex, .{ 0x1ffc, command, 0x7fffffff, 0, 0, 1 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .futex, .{ 0x1ffd, 1, 1, 0, 0, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .futex, .{ 0x1ffc, 9, 1, 0, 0, 0 }));
        try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .futex, .{ 0x2000, 1, 1, 0, 0, 0 }));
        try std.testing.expectEqual(negative(11), try l.invoke(&s, &m, .futex, .{ 0x1ffc, 0, 1, 0, 0, 0 }));
    }
}

test "prlimit64 queries virtual limits and rejects mutation without partial writes" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var l = Linux{ .allocator = std.testing.allocator };
    defer l.deinit();
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        try std.testing.expectEqual(Operation.prlimit64, try operation(s, if (arch == .x86_64) 302 else 261));
        for ([_]u64{ 3, 7, 9 }) |resource| {
            const limit: u64 = if (resource == 3) @import("../process.zig").stack_size else if (resource == 7) l.descriptors.len else std.math.maxInt(u64);
            try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .prlimit64, .{ 0, resource, 0, 0x1ff0, 0, 0 }));
            try std.testing.expectEqual(limit, try m.readInt(0x1ff0, 64, .read));
            try std.testing.expectEqual(limit, try m.readInt(0x1ff8, 64, .read));
            try std.testing.expectEqual(negative(14), try l.invoke(&s, &m, .prlimit64, .{ 1, resource, 0, 0x1ff1, 0, 0 }));
            try std.testing.expectEqual(limit, try m.readInt(0x1ff0, 64, .read));
            try std.testing.expectEqual(limit, try m.readInt(0x1ff8, 64, .read));
        }
        try std.testing.expectEqual(negative(38), try l.invoke(&s, &m, .prlimit64, .{ 0, 3, 0x1000, 0x1ff0, 0, 0 }));
        try std.testing.expectEqual(negative(3), try l.invoke(&s, &m, .prlimit64, .{ 2, 3, 0, 0x1ff0, 0, 0 }));
        try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .prlimit64, .{ 0, 16, 0, 0, 0, 0 }));
    }
}

test "Unavailable optional capabilities return ENOSYS for libc fallback on all CPUs" {
    var m = Memory.init(std.testing.allocator);
    defer m.deinit();
    var l = Linux{ .allocator = std.testing.allocator };
    defer l.deinit();
    for ([_]@import("../loader/elf.zig").Architecture{ .x86_64, .arm64, .riscv64 }) |arch| {
        var s = State{ .architecture = arch };
        for ([_]u64{ if (arch == .x86_64) 273 else 99, if (arch == .x86_64) 334 else 293, 425 }) |nr| {
            s.set(if (arch == .x86_64) 0 else if (arch == .arm64) 8 else 17, nr);
            try l.dispatch(&s, &m);
            try std.testing.expectEqual(negative(38), s.get(if (arch == .riscv64) 10 else 0));
            try std.testing.expect(m.fault == null);
        }
        try std.testing.expectEqual(Operation.socket, try operation(s, if (arch == .x86_64) 41 else 198));
        try std.testing.expectEqual(negative(97), try l.invoke(&s, &m, .socket, .{ 1, 0x80001, 0, 0, 0, 0 }));
    }
    try std.testing.expectEqual(@as(u64, 9), l.calls);
}
test "select and pselect6 report pipe readiness through Linux fd_sets" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var l = Linux{ .allocator = allocator };
    defer l.deinit();
    var s = State{ .architecture = .x86_64 };
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0, 0, 0, 0, 0 }));
    // Read end 3 and write end 4; a zero timeval polls once.
    try m.writeInt(0x1100, 64, 1 << 3);
    try m.writeInt(0x1108, 64, 1 << 4);
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .select, .{ 5, 0x1100, 0x1108, 0, 0x1180, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1100, 64, .read));
    try std.testing.expectEqual(@as(u64, 1 << 4), try m.readInt(0x1108, 64, .read));
    try m.writeInt(0x1100, 64, 1 << 3);
    try m.writeInt(0x1190, 64, 1);
    try std.testing.expectError(error.SyscallPending, l.invoke(&s, &m, .pselect6, .{ 4, 0x1100, 0, 0, 0x1190, 0 }));
    l.threads.metadata().poll_deadline = null;
    try m.write(0x1200, "x");
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .write, .{ 4, 0x1200, 1, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .pselect6, .{ 4, 0x1100, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1 << 3), try m.readInt(0x1100, 64, .read));
    try m.writeInt(0x1100, 64, 1 << 9);
    try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .select, .{ 10, 0x1100, 0, 0, 0x1180, 0 }));
    try m.writeInt(0x1198, 64, 1_000_000);
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .select, .{ 4, 0x1100, 0, 0, 0x1190, 0 }));
}
test "chmod, symlink, link, chdir and urandom serve git-style file workflows inside a sysroot" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "file", .data = "x" });
    try std.testing.expectEqual(@as(c_int, 0), c.mkdirat(tmp.dir.handle, "dir", 0o755));
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", allocator);
    defer allocator.free(root);
    const before = c.open(".", c.O_RDONLY | c.O_DIRECTORY | c.O_CLOEXEC);
    defer {
        _ = c.fchdir(before);
        _ = c.close(before);
    }
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    try m.write(0x1000, "/file\x00/abs\x00/hard\x00/dir\x00/dev/urandom\x00/dir/../abs\x00");
    var s = State{ .architecture = .x86_64 };
    var l = Linux{ .allocator = allocator, .sysroot = root };
    defer l.deinit();
    try std.testing.expectEqual(Operation.symlink, try operation(s, 88));
    try std.testing.expectEqual(negative(13), try l.invoke(&s, &m, .chmod, .{ 0x1000, 0o600, 0, 0, 0, 0 }));
    l.allow_files = true;
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .chmod, .{ 0x1000, 0o600, 0, 0, 0, 0 }));
    const stat = try host.statAt(tmp.dir.handle, "file", false);
    try std.testing.expectEqual(@as(u32, 0o600), stat.mode & 0o7777);
    try std.testing.expectEqual(negative(95), try l.invoke(&s, &m, .fchmodat, .{ @bitCast(@as(i64, -100)), 0x1000, 0o644, 0x100, 0, 0 }));
    // An absolute target is stored verbatim and followed inside the sysroot, not on the host.
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .symlink, .{ 0x1000, 0x1006, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .link, .{ 0x1000, 0x100b, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 2), (try host.statAt(tmp.dir.handle, "hard", false)).nlink);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .access, .{ 0x1023, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .chdir, .{ 0x1011, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 5), try l.invoke(&s, &m, .getcwd, .{ 0x1200, 64, 0, 0, 0, 0 }));
    var cwd: [5]u8 = undefined;
    try m.read(0x1200, &cwd, .read);
    try std.testing.expectEqualStrings("/dir\x00", &cwd);
    const random = try l.invoke(&s, &m, .open, .{ 0x1016, 0, 0, 0, 0, 0 });
    try std.testing.expectEqual(@as(u64, 32), try l.invoke(&s, &m, .read, .{ random, 0x1300, 32, 0, 0, 0 }));
    try std.testing.expectEqual(negative(1), try l.invoke(&s, &m, .fchmod, .{ random, 0o600, 0, 0, 0, 0 }));
}
test "proc stat, uptime, loadavg, statm and task views come from guest state; capget reports no capabilities" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 8192, .{ .read = true, .write = true });
    try m.write(0x1000, "/proc/stat\x00/proc/uptime\x00/proc/loadavg\x00/proc/7/task/7/statm\x00/proc/7/task/8/stat\x00");
    var table = Device.ProcessTable{};
    var comm: [16]u8 = @splat(0);
    @memcpy(comm[0..4], "demo");
    try table.append(.{ .pid = 7, .parent_pid = 0, .comm = comm, .comm_len = 4, .cmdline = "demo\x00", .memory_bytes = 8192 });
    var s = State{ .architecture = .x86_64 };
    var l = Linux{ .allocator = allocator, .pid = 7, .proc_table = &table, .boot_ns = (try host.nowNs()) -| 2_000_000_000 };
    defer l.deinit();
    const expectations = [_]struct { path: u64, prefix: []const u8 }{
        .{ .path = 0x1000, .prefix = "cpu  " },
        .{ .path = 0x100b, .prefix = "2." },
        .{ .path = 0x1018, .prefix = "0.00 0.00 0.00 1/1 7\n" },
        .{ .path = 0x1026, .prefix = "2 2 0 0 0 2 0\n" },
    };
    for (expectations) |case| {
        const fd = try l.invoke(&s, &m, .open, .{ case.path, 0, 0, 0, 0, 0 });
        try std.testing.expect(@as(i64, @bitCast(fd)) >= 0);
        const count = try l.invoke(&s, &m, .read, .{ fd, 0x1800, 512, 0, 0, 0 });
        var bytes: [512]u8 = undefined;
        try m.read(0x1800, bytes[0..@intCast(count)], .read);
        try std.testing.expect(std.mem.startsWith(u8, bytes[0..@intCast(count)], case.prefix));
        _ = try l.invoke(&s, &m, .close, .{ fd, 0, 0, 0, 0, 0 });
    }
    try std.testing.expectEqual(negative(2), try l.invoke(&s, &m, .open, .{ 0x103b, 0, 0, 0, 0, 0 }));
    try m.writeInt(0x1100, 32, 0x20080522);
    try m.writeInt(0x1104, 32, 0);
    try m.write(0x1110, &[_]u8{0xff} ** 24);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .capget, .{ 0x1100, 0x1110, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try m.readInt(0x1110, 64, .read));
    try m.writeInt(0x1100, 32, 1);
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .capget, .{ 0x1100, 0x1110, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0x20080522), try m.readInt(0x1100, 32, .read));
    try std.testing.expectEqual(negative(1), try l.invoke(&s, &m, .capset, .{ 0x1100, 0x1110, 0, 0, 0, 0 }));
}
test "eventfd counts writes, drains or decrements on read, and reports poll readiness" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var s = State{ .architecture = .x86_64 };
    var l = Linux{ .allocator = allocator };
    defer l.deinit();
    try std.testing.expectEqual(Operation.eventfd, try operation(s, 290));
    const fd = try l.invoke(&s, &m, .eventfd, .{ 2, 0x800, 0, 0, 0, 0 });
    try m.writeInt(0x1100, 64, 5);
    try std.testing.expectEqual(@as(u64, 8), try l.invoke(&s, &m, .write, .{ fd, 0x1100, 8, 0, 0, 0 }));
    try m.writeInt(0x1200, 32, @intCast(fd));
    try m.writeInt(0x1204, 16, 1 | 4);
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .poll, .{ 0x1200, 1, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 5), try m.readInt(0x1206, 16, .read));
    try std.testing.expectEqual(@as(u64, 8), try l.invoke(&s, &m, .read, .{ fd, 0x1300, 8, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 7), try m.readInt(0x1300, 64, .read));
    try std.testing.expectEqual(negative(11), try l.invoke(&s, &m, .read, .{ fd, 0x1300, 8, 0, 0, 0 }));
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .read, .{ fd, 0x1300, 4, 0, 0, 0 }));
    try m.writeInt(0x1100, 64, std.math.maxInt(u64));
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .write, .{ fd, 0x1100, 8, 0, 0, 0 }));
    const semaphore = try l.invoke(&s, &m, .eventfd, .{ 2, 1 | 0x800, 0, 0, 0, 0 });
    try std.testing.expectEqual(@as(u64, 8), try l.invoke(&s, &m, .read, .{ semaphore, 0x1300, 8, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try m.readInt(0x1300, 64, .read));
    try std.testing.expectEqual(@as(u64, 8), try l.invoke(&s, &m, .read, .{ semaphore, 0x1300, 8, 0, 0, 0 }));
    try std.testing.expectEqual(negative(11), try l.invoke(&s, &m, .read, .{ semaphore, 0x1300, 8, 0, 0, 0 }));
}
test "epoll reports pipe and eventfd readiness with user data, oneshot and closed-descriptor cleanup" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var s = State{ .architecture = .x86_64 };
    var l = Linux{ .allocator = allocator };
    defer l.deinit();
    l.last_number = 291;
    const epfd = try l.invoke(&s, &m, .epoll_create, .{ 0x80000, 0, 0, 0, 0, 0 });
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .pipe2, .{ 0x1000, 0, 0, 0, 0, 0 }));
    const read_end = try m.readInt(0x1000, 32, .read);
    const write_end = try m.readInt(0x1004, 32, .read);
    l.last_number = 290;
    const event = try l.invoke(&s, &m, .eventfd, .{ 0, 0x800, 0, 0, 0, 0 });
    // Packed x86-64 epoll_event: u32 events, u64 data.
    try m.writeInt(0x1100, 32, 1);
    try m.writeInt(0x1104, 64, 0xaaaa);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .epoll_ctl, .{ epfd, 1, read_end, 0x1100, 0, 0 }));
    try std.testing.expectEqual(negative(17), try l.invoke(&s, &m, .epoll_ctl, .{ epfd, 1, read_end, 0x1100, 0, 0 }));
    try m.writeInt(0x1100, 32, 1 | (1 << 30));
    try m.writeInt(0x1104, 64, 0xbbbb);
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .epoll_ctl, .{ epfd, 1, event, 0x1100, 0, 0 }));
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .epoll_ctl, .{ epfd, 1, epfd, 0x1100, 0, 0 }));
    l.last_number = 232;
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .epoll_wait, .{ epfd, 0x1200, 8, 0, 0, 0 }));
    try m.write(0x1300, "x");
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .write, .{ write_end, 0x1300, 1, 0, 0, 0 }));
    try m.writeInt(0x1310, 64, 3);
    try std.testing.expectEqual(@as(u64, 8), try l.invoke(&s, &m, .write, .{ event, 0x1310, 8, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 2), try l.invoke(&s, &m, .epoll_wait, .{ epfd, 0x1200, 8, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try m.readInt(0x1200, 32, .read));
    try std.testing.expectEqual(@as(u64, 0xaaaa), try m.readInt(0x1204, 64, .read));
    try std.testing.expectEqual(@as(u64, 0xbbbb), try m.readInt(0x1210, 64, .read));
    // The oneshot eventfd interest is disarmed; the pipe stays level-triggered.
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .epoll_wait, .{ epfd, 0x1200, 8, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 1), try l.invoke(&s, &m, .read, .{ read_end, 0x1320, 1, 0, 0, 0 }));
    try std.testing.expectError(error.SyscallPending, l.invoke(&s, &m, .epoll_wait, .{ epfd, 0x1200, 8, 1000, 0, 0 }));
    _ = try l.invoke(&s, &m, .close, .{ read_end, 0, 0, 0, 0, 0 });
    l.threads.metadata().poll_deadline = null;
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .epoll_wait, .{ epfd, 0x1200, 8, 0, 0, 0 }));
    try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .epoll_ctl, .{ epfd, 2, read_end, 0, 0, 0 }));
}
test "clock families, clock resolution, socket queries and io_uring report Linux results" {
    const allocator = std.testing.allocator;
    var m = Memory.init(allocator);
    defer m.deinit();
    try m.map(0x1000, 4096, .{ .read = true, .write = true });
    var s = State{ .architecture = .x86_64 };
    var l = Linux{ .allocator = allocator, .start_ns = (try host.nowNs()) -| 3_000_000_000 };
    defer l.deinit();
    for ([_]u64{ 0, 1, 4, 5, 6, 7 }) |clock| try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_gettime, .{ clock, 0x1000, 0, 0, 0, 0 }));
    // The process CPU clock counts guest elapsed time.
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_gettime, .{ 2, 0x1000, 0, 0, 0, 0 }));
    try std.testing.expect(try m.readInt(0x1000, 64, .read) >= 3);
    try std.testing.expectEqual(negative(22), try l.invoke(&s, &m, .clock_gettime, .{ 8, 0x1000, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_getres, .{ 6, 0x1010, 0, 0, 0, 0 }));
    try std.testing.expectEqual(@as(u64, 4_000_000), try m.readInt(0x1018, 64, .read));
    try std.testing.expectEqual(@as(u64, 0), try l.invoke(&s, &m, .clock_getres, .{ 1, 0, 0, 0, 0, 0 }));
    try std.testing.expectEqual(negative(88), try l.invoke(&s, &m, .socket_query, .{ 1, 0x1100, 0x1200, 0, 0, 0 }));
    try std.testing.expectEqual(negative(9), try l.invoke(&s, &m, .socket_query, .{ 40, 0x1100, 0x1200, 0, 0, 0 }));
    try std.testing.expectEqual(Operation.io_uring, try operation(s, 425));
    try std.testing.expectEqual(negative(38), try l.invoke(&s, &m, .io_uring, .{ 8, 0x1100, 0, 0, 0, 0 }));
}
