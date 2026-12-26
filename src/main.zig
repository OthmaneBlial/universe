const std = @import("std");
const host = @import("host.zig");
const elf = @import("loader/elf.zig");
const Runtime = @import("runtime.zig").Runtime;
const version = "0.5.0";
const help =
    \\UNIVERSE 0.5.0 — run Linux images and foreign binaries. No VM, no Docker, no QEMU.
    \\
    \\  universe run alpine                              Open an x86-64 Alpine shell
    \\  universe run --platform linux/riscv64 alpine     The same, on another CPU
    \\  universe run node:22-alpine node -e 'console.log(process.arch)'
    \\  universe ./program.exe [args...]                 Run an ELF, PE or Mach-O file
    \\
    \\Usage: universe [run|inspect|disasm|trace|debug] [options] <image|binary> [guest args...]
    \\Images:
    \\  --platform linux/ARCH     amd64 (default), arm64 or riscv64
    \\  --pull                    Fetch the image again, even when it is cached
    \\  --env KEY=VALUE, -e       Add a guest environment variable
    \\  --workdir DIR, -w         Start in this guest directory
    \\  --entrypoint PROGRAM      Replace the image's entrypoint
    \\  --quiet, -q               Hide pull progress
    \\Every run gets a private copy of the image, deleted when it exits. Images are cached in ~/.universe
    \\(or UNIVERSE_HOME). Guests have no network. --rm, -i and -t are accepted and are always on.
    \\Binaries:
    \\  --allow-files             Allow host file access with host user privileges
    \\  --sysroot DIR             Linux guest root, like chroot / locate DLLs (not a sandbox)
    \\  --unlimited               Disable both execution limits, for long-running apps
    \\  --max-instructions N      Execution limit (default 10000000; none for images)
    \\  --timeout-ms N            Execution time limit (default 10000; 0 disables; none for images)
    \\  --memory-mb N             Guest memory limit (default 256; 2048 for images)
    \\  --arch NAME               Require x86_64, riscv64 or arm64
    \\Engine:
    \\  --jit, --no-jit           ARM64-host native translation (default: on for images)
    \\  --stats                   Report instructions, memory and time, including faults
    \\  --syscalls                Trace guest syscalls/APIs to stderr
    \\  --trace-instructions      Trace decoded instructions to stderr
    \\  --ir                      Dump decoded UIR (inspect or disasm)
    \\  --count N                 Disassembly limit (default 64)
    \\  --help, --version         Show help or version
    \\UNIVERSE is not a security sandbox: run only programs you trust.
    \\
;
fn explain(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.CannotOpenBinary => "no such file. To run an image, use: universe run <image>",
        error.MissingBinary => "nothing to run. Try: universe run alpine",
        error.UnknownOption => "unknown option. See: universe --help",
        error.NotELF => "not an ELF, PE or Mach-O executable",
        error.ELF32Unsupported => "32-bit programs are not supported",
        error.BinaryAccessDenied => "permission denied",
        error.MissingSysroot => "this program needs Linux libraries. Give its root with --sysroot DIR --allow-files, or use: universe run <image>",
        error.FileAccessDenied => "this program needs files. Add --allow-files (it grants your own file access)",
        error.ImageNotFound => "no such image, or it is private",
        error.InvalidImageReference => "not a valid image name",
        error.PlatformNotAvailable => "the image has no build for this platform",
        error.UnsupportedPlatform => "supported platforms: linux/amd64, linux/arm64, linux/riscv64",
        error.RegistryRateLimit => "the registry is rate limiting this address; try again later",
        error.DigestMismatch => "a download does not match its SHA-256 digest; nothing was installed",
        error.UnknownHostName, error.NameServerFailure, error.NetworkUnreachable, error.ConnectionRefused, error.TemporaryNameServerFailure => "cannot reach the registry; check your connection",
        error.CommandNotFound => "command not found in the image",
        error.MissingCommand => "the image names no command; add one after its name",
        error.UnsupportedJitHost => "--jit needs an ARM64 host",
        else => null,
    };
}
pub fn main(init: std.process.Init) void {
    const a = init.arena.allocator();
    const args = init.minimal.args.toSlice(a) catch {
        std.process.exit(125);
    };
    const code = cli(a, init, args[1..]) catch |err| {
        if (explain(err)) |text| host.print(2, "universe: {s} ({s})\n", .{ text, @errorName(err) }) catch {} else host.print(2, "UNIVERSE: {s}\n", .{@errorName(err)}) catch {};
        std.process.exit(125);
    };
    std.process.exit(code);
}
fn cli(a: std.mem.Allocator, init: std.process.Init, args: []const [:0]const u8) !u8 {
    if (args.len == 0) {
        try host.output(1, help);
        return 0;
    }
    var command: []const u8 = "run";
    var i: usize = 0;
    for ([_][]const u8{ "run", "inspect", "disasm", "trace", "debug" }) |name| if (std.mem.eql(u8, args[0], name)) {
        command = name;
        i = 1;
        break;
    };
    var options = @import("runtime.zig").Options{};
    var stats = false;
    var dump = false;
    var count: u64 = 64;
    var arch: ?[]const u8 = null;
    var env: std.ArrayList([]const u8) = .empty;
    var image_options = ImageOptions{};
    var limits = struct { instructions: ?u64 = null, timeout: ?u64 = null, memory: ?u64 = null, jit: ?bool = null }{};
    defer env.deinit(a);
    if (std.mem.eql(u8, command, "trace")) options.syscalls = true;
    while (i < args.len and args[i].len > 1 and args[i][0] == '-') : (i += 1) {
        const flag = args[i];
        if (std.mem.eql(u8, flag, "--")) {
            i += 1;
            break;
        }
        if (std.mem.eql(u8, flag, "--help")) {
            try host.output(1, help);
            return 0;
        }
        if (std.mem.eql(u8, flag, "--version")) {
            try host.output(1, "UNIVERSE " ++ version ++ "\n");
            return 0;
        }
        if (std.mem.eql(u8, flag, "--rm") or std.mem.eql(u8, flag, "-i") or std.mem.eql(u8, flag, "-t") or std.mem.eql(u8, flag, "-it") or std.mem.eql(u8, flag, "-ti")) continue;
        if (std.mem.eql(u8, flag, "--pull")) image_options.refresh = true else if (std.mem.eql(u8, flag, "--quiet") or std.mem.eql(u8, flag, "-q")) image_options.quiet = true else if (std.mem.eql(u8, flag, "--no-jit")) limits.jit = false else if (std.mem.eql(u8, flag, "--platform") or std.mem.eql(u8, flag, "--workdir") or std.mem.eql(u8, flag, "-w") or std.mem.eql(u8, flag, "--entrypoint")) {
            i += 1;
            if (i >= args.len) return error.MissingOptionValue;
            if (std.mem.eql(u8, flag, "--platform")) image_options.platform = args[i] else if (std.mem.eql(u8, flag, "--entrypoint")) image_options.entrypoint = args[i] else image_options.directory = args[i];
        } else if (std.mem.eql(u8, flag, "--jit")) limits.jit = true else if (std.mem.eql(u8, flag, "--stats")) stats = true else if (std.mem.eql(u8, flag, "--syscalls")) options.syscalls = true else if (std.mem.eql(u8, flag, "--trace-instructions")) options.trace_instructions = true else if (std.mem.eql(u8, flag, "--allow-files")) options.allow_files = true else if (std.mem.eql(u8, flag, "--ir")) dump = true else if (std.mem.eql(u8, flag, "--unlimited")) {
            limits.instructions = std.math.maxInt(u64);
            limits.timeout = 0;
        } else if (std.mem.eql(u8, flag, "--env") or std.mem.eql(u8, flag, "-e")) {
            i += 1;
            if (i >= args.len or std.mem.indexOfScalar(u8, args[i], '=') == null) return error.InvalidEnvironment;
            try env.append(a, args[i]);
        } else if (std.mem.eql(u8, flag, "--sysroot")) {
            i += 1;
            if (i >= args.len or args[i].len == 0) return error.MissingOptionValue;
            options.sysroot = args[i];
        } else if (std.mem.eql(u8, flag, "--arch")) {
            i += 1;
            if (i >= args.len) return error.MissingOptionValue;
            arch = args[i];
        } else if (std.mem.eql(u8, flag, "--max-instructions") or std.mem.eql(u8, flag, "--timeout-ms") or std.mem.eql(u8, flag, "--memory-mb") or std.mem.eql(u8, flag, "--count")) {
            i += 1;
            if (i >= args.len) return error.MissingOptionValue;
            const n = std.fmt.parseInt(u64, args[i], 10) catch return error.InvalidOptionValue;
            if (std.mem.eql(u8, flag, "--max-instructions")) limits.instructions = n else if (std.mem.eql(u8, flag, "--memory-mb")) {
                if (n == 0 or n > 1 << 20) return error.InvalidOptionValue;
                limits.memory = n;
            } else if (std.mem.eql(u8, flag, "--timeout-ms")) {
                if (n > 86_400_000) return error.InvalidOptionValue;
                limits.timeout = n;
            } else count = @min(n, 100000);
        } else return error.UnknownOption;
    }
    if (i >= args.len) return error.MissingBinary;
    const local = host.c.access(args[i].ptr, host.c.F_OK) == 0 or options.sysroot != null or std.mem.startsWith(u8, args[i], "/") or std.mem.startsWith(u8, args[i], ".");
    // Like Docker, a bare name after `run` is an image; a file with that name wins.
    const from_image = !local and i > 0 and std.mem.eql(u8, args[0], "run") or image_options.platform != null;
    options.max_instructions = limits.instructions orelse if (from_image) std.math.maxInt(u64) else options.max_instructions;
    options.timeout_ms = limits.timeout orelse if (from_image) 0 else options.timeout_ms;
    options.memory_limit = @intCast((limits.memory orelse if (from_image) @as(u64, 2048) else 256) << 20);
    options.jit = limits.jit orelse (from_image and @import("builtin").cpu.arch == .aarch64);
    if (from_image) return runImage(a, init, args[i], args[i + 1 ..], env.items, options, image_options, stats);
    // With a sysroot, an absolute binary path that exists inside it names the guest file, as under chroot.
    const path = if (options.sysroot != null and std.fs.path.isAbsolutePosix(args[i])) blk: {
        const inside = try @import("filesystem.zig").chroot(a, options.sysroot, args[i], true);
        break :blk if (host.c.access(inside.ptr, host.c.F_OK) == 0) inside else args[i];
    } else args[i];
    const bytes = try host.readFile(a, path);
    defer a.free(bytes);
    if (std.mem.startsWith(u8, bytes, "MZ")) {
        const image = try @import("loader/pe.zig").parse(bytes);
        if (arch) |name| if (!std.mem.eql(u8, name, "x86_64")) return error.ArchitectureMismatch;
        if (std.mem.eql(u8, command, "inspect")) {
            try host.print(1, "Format: PE32+\nArchitecture: x86_64\nImage kind: {s}\nEntry point: {?x}\nImage base: 0x{x}\nSections: {d}\nRequired OS: Windows\n", .{ if (image.is_dll) "DLL" else "executable", if (image.entry_rva == 0) @as(?u64, null) else image.base + image.entry_rva, image.base, image.section_count });
            if (!dump) return 0;
        }
        var runtime = try Runtime.initPE(a, image, args[i..], env.items, options);
        defer runtime.deinit();
        return execute(&runtime, command, dump, count, stats, path);
    }
    if (bytes.len >= 4 and std.mem.eql(u8, bytes[0..4], "\xcf\xfa\xed\xfe")) {
        const image = try @import("loader/macho.zig").parse(bytes);
        if (arch) |name| if (!std.mem.eql(u8, name, @tagName(image.architecture))) return error.ArchitectureMismatch;
        if (std.mem.eql(u8, command, "inspect")) {
            try host.print(1, "Format: Mach-O64\nArchitecture: {s}\nLoad commands: {d}\nSegments: {d}\nLibraries: {d}\nEntry point: {?x}\nRequired OS: macOS (execution subset)\n", .{ @tagName(image.architecture), image.commands, image.segments, image.libraries, image.entry });
            if (!dump) return 0;
        }
        var runtime = try Runtime.initMachO(a, image, args[i..], env.items, options);
        defer runtime.deinit();
        return execute(&runtime, command, dump, count, stats, path);
    }
    const image = try elf.parse(bytes);
    if (arch) |name| if (!std.mem.eql(u8, name, @tagName(image.architecture))) return error.ArchitectureMismatch;
    if (std.mem.eql(u8, command, "inspect")) {
        try host.print(1, "Format: ELF64 little-endian\nArchitecture: {s}\nEntry point: 0x{x}\nInterpreter: {s}\nSections: {d}\nProgram headers: {d}\nRequired OS ABI: Linux (execution subset)\n", .{ @tagName(image.architecture), image.entry, image.interpreter orelse "none", image.shnum, image.phnum });
        for (0..image.phnum) |n| {
            const seg = try image.segment(n);
            if (seg.kind == 1) try host.print(1, "LOAD 0x{x} filesz={d} memsz={d} permissions={s}{s}{s}\n", .{ seg.address, seg.filesz, seg.memsz, if (seg.flags & 4 != 0) "r" else "-", if (seg.flags & 2 != 0) "w" else "-", if (seg.flags & 1 != 0) "x" else "-" });
        }
        if (!dump) return 0;
    }
    const guest_args = try guestArgs(a, args[i..], options.sysroot);
    if (options.sysroot) |root| options.sysroot = try enterSysroot(a, root);
    var runtime = try Runtime.init(a, image, guest_args, env.items, options);
    defer runtime.deinit();
    return execute(&runtime, command, dump, count, stats, path);
}
const ImageOptions = struct { platform: ?[]const u8 = null, refresh: bool = false, quiet: bool = false, directory: ?[]const u8 = null, entrypoint: ?[]const u8 = null };
fn runImage(a: std.mem.Allocator, init: std.process.Init, name: []const u8, args: []const [:0]const u8, extra: []const []const u8, base: @import("runtime.zig").Options, choice: ImageOptions, stats: bool) !u8 {
    const c = host.c;
    const wanted = choice.platform orelse "linux/amd64";
    const cpu = if (std.mem.startsWith(u8, wanted, "linux/")) wanted[6..] else wanted;
    const architecture = for ([_][2][]const u8{ .{ "amd64", "amd64" }, .{ "x86_64", "amd64" }, .{ "arm64", "arm64" }, .{ "arm64/v8", "arm64" }, .{ "aarch64", "arm64" }, .{ "riscv64", "riscv64" } }) |names| {
        if (std.mem.eql(u8, cpu, names[0])) break names[1];
    } else return error.UnsupportedPlatform;
    var store = try @import("oci.zig").Store.init(a, init.io, init.environ_map.get("HOME"), init.environ_map.get("UNIVERSE_HOME"));
    store.quiet = choice.quiet;
    const image = try store.image(name, architecture, choice.refresh);
    const root = try store.container(image.rootfs);
    defer store.remove(root);
    @import("process.zig").identity = 0;

    var env: std.ArrayList([]const u8) = .empty;
    const terminal = try std.fmt.allocPrint(a, "TERM={s}", .{init.environ_map.get("TERM") orelse "xterm"});
    for ([_][]const []const u8{ &.{ "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", "HOME=/root", "HOSTNAME=universe", terminal }, image.env, extra }) |list| for (list) |entry| {
        const key = entry[0 .. (std.mem.indexOfScalar(u8, entry, '=') orelse continue) + 1];
        for (env.items) |*old| {
            if (std.mem.startsWith(u8, old.*, key)) {
                old.* = entry;
                break;
            }
        } else try env.append(a, entry);
    };
    var command: std.ArrayList([:0]const u8) = .empty;
    if (choice.entrypoint) |entry| try command.append(a, try a.dupeZ(u8, entry)) else for (image.entrypoint) |word| try command.append(a, try a.dupeZ(u8, word));
    if (args.len != 0) try command.appendSlice(a, args) else if (choice.entrypoint == null) for (image.command) |word| try command.append(a, try a.dupeZ(u8, word));
    if (command.items.len == 0) return error.MissingCommand;

    const chroot = @import("filesystem.zig").chroot;
    const directory = try std.fs.path.resolvePosix(a, &.{ "/", image.directory, choice.directory orelse "" });
    const start = try chroot(a, root, directory, true);
    try std.Io.Dir.cwd().createDirPath(init.io, start);
    if (c.chdir(start.ptr) != 0) return error.CannotEnterSysroot;
    const path = for (env.items) |entry| {
        if (std.mem.startsWith(u8, entry, "PATH=")) break entry[5..];
    } else "";
    var bytes: []const u8 = undefined;
    for (0..5) |_| {
        const program = try findProgram(a, root, directory, path, command.items[0]);
        command.items[0] = program;
        bytes = try host.readFile(a, try chroot(a, root, program, true));
        const line = Runtime.shebang(bytes) orelse break;
        if (line.argument) |argument| try command.insert(a, 0, try a.dupeZ(u8, argument));
        try command.insert(a, 0, try a.dupeZ(u8, line.interpreter));
    }
    var options = base;
    options.sysroot = root;
    options.allow_files = true;
    options.enosys = true;
    var runtime = try Runtime.init(a, try elf.parse(bytes), command.items, env.items, options);
    defer runtime.deinit();
    return execute(&runtime, "run", false, 0, stats, command.items[0]);
}
fn findProgram(a: std.mem.Allocator, root: [:0]const u8, directory: []const u8, path: []const u8, name: []const u8) ![:0]const u8 {
    var places = std.mem.splitScalar(u8, if (std.mem.indexOfScalar(u8, name, '/') != null) directory else path, ':');
    while (places.next()) |place| {
        const guest = try std.fs.path.resolvePosix(a, &.{ "/", place, name });
        const target = try @import("filesystem.zig").chroot(a, root, guest, true);
        const info = host.lstat(target) catch continue;
        if (host.isRegular(info.mode) and info.mode & 0o111 != 0) return a.dupeZ(u8, guest);
    }
    return error.CommandNotFound;
}
// Like chroot(1), a Linux guest whose host working directory lies outside the sysroot starts at its "/".
fn enterSysroot(a: std.mem.Allocator, root: [:0]const u8) ![:0]const u8 {
    const c = host.c;
    const physical = c.realpath(root.ptr, null) orelse return root;
    defer c.free(physical);
    const absolute = try a.dupeZ(u8, std.mem.span(physical));
    var buffer: [4096]u8 = undefined;
    const cwd = std.mem.span(c.getcwd(&buffer, buffer.len) orelse return absolute);
    const prefix = std.mem.trimEnd(u8, absolute, "/");
    const inside = std.mem.startsWith(u8, cwd, prefix) and (cwd.len == prefix.len or cwd[prefix.len] == '/');
    if (!inside and c.chdir(absolute.ptr) != 0) return error.CannotEnterSysroot;
    return absolute;
}
// Like chroot, a binary inside the sysroot sees its guest path in argv[0]; the basename is kept for multi-call binaries.
fn guestArgs(a: std.mem.Allocator, args: []const [:0]const u8, sysroot: ?[:0]const u8) ![]const [:0]const u8 {
    const c = host.c;
    const root = c.realpath((sysroot orelse return args).ptr, null) orelse return args;
    defer c.free(root);
    const directory = try a.dupeZ(u8, std.fs.path.dirnamePosix(args[0]) orelse ".");
    const physical = c.realpath(directory.ptr, null) orelse return args;
    defer c.free(physical);
    const prefix = std.mem.trimEnd(u8, std.mem.span(root), "/");
    const parent = std.mem.span(physical);
    if (!std.mem.startsWith(u8, parent, prefix) or (parent.len > prefix.len and parent[prefix.len] != '/')) return args;
    const copy = try a.dupe([:0]const u8, args);
    copy[0] = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ parent[prefix.len..], std.fs.path.basenamePosix(args[0]) }, 0);
    return copy;
}
fn execute(runtime: *Runtime, command: []const u8, dump: bool, count: u64, stats: bool, path: []const u8) !u8 {
    if (dump or std.mem.eql(u8, command, "disasm")) {
        var pc = runtime.state.pc;
        for (0..count) |_| {
            const inst = runtime.decode(pc) catch |err| {
                try host.print(2, "Disassembly stopped at 0x{x}: {s}\n", .{ pc, @errorName(err) });
                break;
            };
            try @import("format.zig").instruction(1, inst);
            pc = inst.next;
        }
        return 0;
    }
    const code = (if (std.mem.eql(u8, command, "debug")) @import("debug.zig").run(runtime) else runtime.run()) catch |err| {
        try runtime.fault(err, path);
        if (stats) try runtime.stats();
        return 125;
    };
    if (stats) try runtime.stats();
    return code;
}
test {
    _ = @import("loader/elf.zig");
    _ = @import("loader/pe.zig");
    _ = @import("loader/macho.zig");
    _ = @import("syscall/windows.zig");
    _ = @import("windows_unwind.zig");
    _ = @import("windows_exception.zig");
    _ = @import("linux_threads.zig");
    _ = @import("linux_signals.zig");
    _ = @import("linux_device.zig");
    _ = @import("linux_terminal.zig");
    _ = @import("memory.zig");
    _ = @import("cpu/x86_64.zig");
    _ = @import("cpu/riscv64.zig");
    _ = @import("cpu/arm64.zig");
    _ = @import("interpreter.zig");
    _ = @import("jit.zig");
    _ = @import("process.zig");
    _ = @import("oci.zig");
    _ = @import("syscall/linux.zig");
    _ = @import("syscall/macos.zig");
}
