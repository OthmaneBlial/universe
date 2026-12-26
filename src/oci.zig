//! Pulls OCI/Docker images straight from a registry into plain directories: no daemon, no VM, no root.
//! Every manifest, config and layer is checked against its SHA-256 digest before it is used.
const std = @import("std");
const builtin = @import("builtin");
const host = @import("host.zig");
const c = host.c;
const chroot = @import("filesystem.zig").chroot;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const Reference = struct {
    registry: []const u8,
    repository: []const u8,
    tag: []const u8 = "latest",
    digest: ?[]const u8 = null,

    pub fn parse(a: std.mem.Allocator, text: []const u8) !Reference {
        var rest = text;
        var result = Reference{ .registry = "registry-1.docker.io", .repository = "" };
        if (std.mem.indexOfScalar(u8, rest, '@')) |at| {
            result.digest = rest[at + 1 ..];
            if (!validDigest(result.digest.?)) return error.InvalidImageReference;
            rest = rest[0..at];
        }
        if (std.mem.lastIndexOfScalar(u8, rest, ':')) |colon| if (std.mem.indexOfScalarPos(u8, rest, colon, '/') == null) {
            result.tag = rest[colon + 1 ..];
            rest = rest[0..colon];
        };
        var docker = true;
        if (std.mem.indexOfScalar(u8, rest, '/')) |slash| {
            const first = rest[0..slash];
            if (std.mem.indexOfAny(u8, first, ".:") != null or std.mem.eql(u8, first, "localhost")) {
                docker = std.mem.eql(u8, first, "docker.io") or std.mem.eql(u8, first, "index.docker.io");
                if (!docker) result.registry = first;
                rest = rest[slash + 1 ..];
            }
        }
        result.repository = if (docker and std.mem.indexOfScalar(u8, rest, '/') == null) try std.fmt.allocPrint(a, "library/{s}", .{rest}) else rest;
        // These become URL and cache path components, so only the characters the distribution spec allows pass.
        if (rest.len == 0 or !validName(result.repository, "/") or !validName(result.registry, ":") or !validName(result.tag, "")) return error.InvalidImageReference;
        return result;
    }
    fn validName(text: []const u8, extra: []const u8) bool {
        if (text.len == 0 or text.len > 255 or text[0] == '.' or text[0] == '/' or text[0] == '-') return false;
        for (text) |ch| if (!std.ascii.isAlphanumeric(ch) and std.mem.indexOfScalar(u8, "._-", ch) == null and std.mem.indexOfScalar(u8, extra, ch) == null) return false;
        return std.mem.indexOf(u8, text, "..") == null and std.mem.indexOf(u8, text, "//") == null;
    }
};
fn validDigest(text: []const u8) bool {
    if (text.len != 71 or !std.mem.startsWith(u8, text, "sha256:")) return false;
    for (text[7..]) |ch| if (!std.ascii.isDigit(ch) and !(ch >= 'a' and ch <= 'f')) return false;
    return true;
}
test "image references default to Docker Hub and reject path tricks" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_][4][]const u8{
        .{ "alpine", "registry-1.docker.io", "library/alpine", "latest" },
        .{ "node:22-alpine", "registry-1.docker.io", "library/node", "22-alpine" },
        .{ "docker.io/grafana/grafana:1", "registry-1.docker.io", "grafana/grafana", "1" },
        .{ "ghcr.io/owner/app", "ghcr.io", "owner/app", "latest" },
        .{ "localhost:5000/app:v1", "localhost:5000", "app", "v1" },
    };
    for (cases) |case| {
        const r = try Reference.parse(a, case[0]);
        try std.testing.expectEqualStrings(case[1], r.registry);
        try std.testing.expectEqualStrings(case[2], r.repository);
        try std.testing.expectEqualStrings(case[3], r.tag);
    }
    for ([_][]const u8{ "", "../x", "a/../b", "a:..", "a b", "alpine@sha256:zz", "a//b", "/etc" }) |bad| try std.testing.expectError(error.InvalidImageReference, Reference.parse(a, bad));
}

pub const Image = struct { rootfs: [:0]const u8, entrypoint: []const []const u8, command: []const []const u8, env: []const []const u8, directory: []const u8 };
const Descriptor = struct { digest: []const u8, mediaType: []const u8 = "", size: u64 = 0, platform: ?struct { architecture: []const u8 = "", os: []const u8 = "" } = null };
const Manifest = struct { manifests: ?[]const Descriptor = null, config: ?Descriptor = null, layers: ?[]const Descriptor = null };
const Config = struct { config: ?struct { Entrypoint: ?[]const []const u8 = null, Cmd: ?[]const []const u8 = null, Env: ?[]const []const u8 = null, WorkingDir: ?[]const u8 = null } = null };
const max_document = 4 * 1024 * 1024;

pub const Store = struct {
    a: std.mem.Allocator, // An arena: everything lives until the guest exits.
    io: std.Io,
    root: []const u8,
    client: std.http.Client,
    token: ?[]const u8 = null,
    quiet: bool = false,

    pub fn init(a: std.mem.Allocator, io: std.Io, home: ?[]const u8, override: ?[]const u8) !Store {
        const root = override orelse try std.fmt.allocPrint(a, "{s}/.universe", .{home orelse return error.MissingHomeDirectory});
        return .{ .a = a, .io = io, .root = root, .client = .{ .allocator = a, .io = io } };
    }
    fn say(s: Store, comptime format: []const u8, args: anytype) void {
        if (!s.quiet) host.print(2, format, args) catch {};
    }
    fn path(s: Store, comptime format: []const u8, args: anytype) ![:0]u8 {
        return std.fmt.allocPrintSentinel(s.a, "{s}/" ++ format, .{s.root} ++ args, 0);
    }
    fn request(s: *Store, ref: Reference, kind: []const u8, name: []const u8, accept: []const u8, sink: anytype) !void {
        const insecure = std.mem.startsWith(u8, ref.registry, "localhost") or std.mem.startsWith(u8, ref.registry, "127.0.0.1");
        const origin = try std.Uri.parse(try std.fmt.allocPrint(s.a, "{s}://{s}/v2/{s}/{s}/{s}", .{ if (insecure) "http" else "https", ref.registry, ref.repository, kind, name }));
        var uri = origin;
        var authenticated = false;
        for (0..6) |_| {
            // Redirects are followed here because blobs live on a CDN, which must never see the registry token,
            // and std.http 0.16 keeps an Authorization header across hosts.
            const at_registry = std.meta.eql(uri.port, origin.port) and std.mem.eql(u8, uri.scheme, origin.scheme) and std.mem.eql(u8, (try uri.getHostAlloc(s.a)).bytes, (try origin.getHostAlloc(s.a)).bytes);
            var req = try s.client.request(.GET, uri, .{
                .redirect_behavior = .unhandled,
                .headers = .{
                    .accept_encoding = .{ .override = "identity" },
                    .user_agent = .{ .override = "universe" },
                    .authorization = if (at_registry and s.token != null) .{ .override = s.token.? } else .omit,
                },
                .extra_headers = &.{.{ .name = "Accept", .value = accept }},
            });
            defer req.deinit();
            try req.sendBodiless();
            var response = try req.receiveHead(&.{});
            if (response.head.status == .unauthorized and !authenticated) {
                var headers = response.head.iterateHeaders();
                const challenge = while (headers.next()) |header| {
                    if (std.ascii.eqlIgnoreCase(header.name, "www-authenticate")) break try s.a.dupe(u8, header.value);
                } else return error.RegistryAuthenticationRequired;
                try s.authenticate(challenge);
                authenticated = true;
                continue;
            }
            if (response.head.status.class() == .redirect) {
                const location = response.head.location orelse return error.RegistryRequestFailed;
                var space = try s.a.alloc(u8, location.len + 4096);
                @memcpy(space[0..location.len], location);
                const next = uri.resolveInPlace(location.len, &space) catch return error.RegistryRequestFailed;
                if (std.mem.eql(u8, uri.scheme, "https") and !std.mem.eql(u8, next.scheme, "https")) return error.RegistryRequestFailed;
                uri = next;
                continue;
            }
            switch (response.head.status) {
                .ok => {},
                .unauthorized, .forbidden, .not_found => return error.ImageNotFound,
                .too_many_requests => return error.RegistryRateLimit,
                else => return error.RegistryRequestFailed,
            }
            var transfer: [4096]u8 = undefined;
            const reader = response.reader(&transfer);
            var buffer: [64 * 1024]u8 = undefined;
            while (true) {
                const n = try reader.readSliceShort(&buffer);
                try sink.add(buffer[0..n]);
                if (n < buffer.len) return;
            }
        }
        return error.RegistryRequestFailed;
    }
    // Anonymous bearer flow: the registry names its token service in the challenge.
    fn authenticate(s: *Store, challenge: []const u8) !void {
        const realm = parameter(challenge, "realm") orelse return error.RegistryAuthenticationRequired;
        if (!std.mem.startsWith(u8, realm, "https://")) return error.RegistryAuthenticationRequired;
        const url = try std.fmt.allocPrint(s.a, "{s}?service={s}&scope={s}", .{ realm, parameter(challenge, "service") orelse "", parameter(challenge, "scope") orelse "" });
        var body: std.Io.Writer.Allocating = .init(s.a);
        const result = try s.client.fetch(.{ .location = .{ .url = url }, .response_writer = &body.writer, .headers = .{ .user_agent = .{ .override = "universe" } } });
        if (result.status != .ok) return error.RegistryAuthenticationRequired;
        const answer = std.json.parseFromSliceLeaky(struct { token: ?[]const u8 = null, access_token: ?[]const u8 = null }, s.a, body.written(), .{ .ignore_unknown_fields = true }) catch return error.InvalidRegistryAnswer;
        s.token = try std.fmt.allocPrint(s.a, "Bearer {s}", .{answer.token orelse answer.access_token orelse return error.InvalidRegistryAnswer});
    }
    fn parameter(challenge: []const u8, comptime name: []const u8) ?[]const u8 {
        const start = (std.mem.indexOf(u8, challenge, name ++ "=\"") orelse return null) + name.len + 2;
        return challenge[start .. std.mem.indexOfScalarPos(u8, challenge, start, '"') orelse return null];
    }
    const Document = struct {
        a: std.mem.Allocator,
        bytes: std.ArrayList(u8) = .empty,
        fn add(d: *Document, data: []const u8) !void {
            if (d.bytes.items.len + data.len > max_document) return error.InvalidRegistryAnswer;
            try d.bytes.appendSlice(d.a, data);
        }
    };
    const Download = struct {
        fd: c_int,
        hash: Sha256 = .init(.{}),
        fn add(d: *Download, data: []const u8) !void {
            d.hash.update(data);
            try host.output(d.fd, data);
        }
    };
    fn hex(bytes: [32]u8) [71]u8 {
        var result: [71]u8 = undefined;
        _ = std.fmt.bufPrint(&result, "sha256:{x}", .{&bytes}) catch unreachable;
        return result;
    }
    fn document(s: *Store, ref: Reference, kind: []const u8, name: []const u8, accept: []const u8) ![]const u8 {
        var d = Document{ .a = s.a };
        try s.request(ref, kind, name, accept, &d);
        if (std.mem.startsWith(u8, name, "sha256:")) {
            var digest: [32]u8 = undefined;
            Sha256.hash(d.bytes.items, &digest, .{});
            if (!std.mem.eql(u8, &hex(digest), name)) return error.DigestMismatch;
        }
        return d.bytes.items;
    }
    fn parse(s: *Store, comptime T: type, bytes: []const u8) !T {
        return std.json.parseFromSliceLeaky(T, s.a, bytes, .{ .ignore_unknown_fields = true }) catch error.InvalidRegistryAnswer;
    }

    /// Returns the cached image, pulling it when it is missing or `refresh` is set.
    pub fn image(s: *Store, name: []const u8, architecture: []const u8, refresh: bool) !Image {
        const ref = try Reference.parse(s.a, name);
        const alias = try s.path("refs/{s}/{s}/{s}-{s}", .{ ref.registry, ref.repository, if (ref.digest) |d| d[7..] else ref.tag, architecture });
        if (!refresh) if (host.readFile(s.a, alias)) |id| {
            if (validDigest(id)) if (s.open(id)) |ready| return ready else |_| {};
        } else |_| {};
        s.say("Pulling {s} (linux/{s})\n", .{ name, architecture });
        const accept = "application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json";
        var bytes = try s.document(ref, "manifests", ref.digest orelse ref.tag, accept);
        var manifest = try s.parse(Manifest, bytes);
        if (manifest.manifests) |list| {
            const choice = for (list) |entry| {
                const platform = entry.platform orelse continue;
                if (std.mem.eql(u8, platform.os, "linux") and std.mem.eql(u8, platform.architecture, architecture)) break entry.digest;
            } else {
                s.say("{s} has no linux/{s} build. Available:", .{ name, architecture });
                for (list) |entry| if (entry.platform) |p| if (std.mem.eql(u8, p.os, "linux")) s.say(" linux/{s}", .{p.architecture});
                s.say("\n", .{});
                return error.PlatformNotAvailable;
            };
            if (!validDigest(choice)) return error.InvalidRegistryAnswer;
            bytes = try s.document(ref, "manifests", choice, accept);
            manifest = try s.parse(Manifest, bytes);
        }
        var digest: [32]u8 = undefined;
        Sha256.hash(bytes, &digest, .{});
        const id = try s.a.dupe(u8, &hex(digest));
        if (s.open(id)) |_| {} else |_| try s.pull(ref, id, manifest);
        const ready = try s.open(id);
        try s.save(alias, id);
        return ready;
    }
    fn open(s: *Store, id: []const u8) !Image {
        const bytes = try host.readFile(s.a, try s.path("images/{s}/config.json", .{id[7..]}));
        const config = (try s.parse(Config, bytes)).config orelse return error.InvalidRegistryAnswer;
        return .{ .rootfs = try s.path("images/{s}/rootfs", .{id[7..]}), .entrypoint = config.Entrypoint orelse &.{}, .command = config.Cmd orelse &.{}, .env = config.Env orelse &.{}, .directory = if (config.WorkingDir) |d| if (d.len == 0) "/" else d else "/" };
    }
    fn pull(s: *Store, ref: Reference, id: []const u8, manifest: Manifest) !void {
        const layers = manifest.layers orelse return error.InvalidRegistryAnswer;
        const config = manifest.config orelse return error.InvalidRegistryAnswer;
        if (!validDigest(config.digest)) return error.InvalidRegistryAnswer;
        const config_bytes = try s.document(ref, "blobs", config.digest, "*/*");
        // Built aside and renamed at the end, so an interrupted pull never looks like a finished image.
        const staging = try s.path("images/.{s}-{d}", .{ id[7..23], c.getpid() });
        const cwd = std.Io.Dir.cwd();
        cwd.deleteTree(s.io, staging) catch {};
        errdefer cwd.deleteTree(s.io, staging) catch {};
        const rootfs = try std.fmt.allocPrintSentinel(s.a, "{s}/rootfs", .{staging}, 0);
        try cwd.createDirPath(s.io, rootfs);
        for (layers, 1..) |layer, position| {
            if (!validDigest(layer.digest)) return error.InvalidRegistryAnswer;
            s.say("  layer {d}/{d}  {s}  {d}.{d} MB\n", .{ position, layers.len, layer.digest[7..19], layer.size / 1_000_000, layer.size / 100_000 % 10 });
            const blob = try std.fmt.allocPrintSentinel(s.a, "{s}/layer", .{staging}, 0);
            const fd = c.open(blob.ptr, c.O_WRONLY | c.O_CREAT | c.O_TRUNC | c.O_CLOEXEC, @as(c_uint, 0o600));
            if (fd < 0) return error.CannotWriteImageCache;
            {
                defer _ = c.close(fd);
                var download = Download{ .fd = fd };
                try s.request(ref, "blobs", layer.digest, "*/*", &download);
                if (!std.mem.eql(u8, &hex(download.hash.finalResult()), layer.digest)) return error.DigestMismatch;
            }
            try s.extract(rootfs, blob);
            _ = c.unlink(blob.ptr);
        }
        try s.save(try std.fmt.allocPrintSentinel(s.a, "{s}/config.json", .{staging}, 0), config_bytes);
        const final = try s.path("images/{s}", .{id[7..]});
        cwd.deleteTree(s.io, final) catch {};
        if (c.rename(staging.ptr, final.ptr) != 0) return error.CannotWriteImageCache;
    }
    fn save(s: *Store, name: [:0]const u8, bytes: []const u8) !void {
        if (std.fs.path.dirnamePosix(name)) |parent| try std.Io.Dir.cwd().createDirPath(s.io, parent);
        const temporary = try std.fmt.allocPrintSentinel(s.a, "{s}.{d}", .{ name, c.getpid() }, 0);
        const fd = c.open(temporary.ptr, c.O_WRONLY | c.O_CREAT | c.O_TRUNC | c.O_CLOEXEC, @as(c_uint, 0o600));
        if (fd < 0) return error.CannotWriteImageCache;
        defer _ = c.close(fd);
        try host.output(fd, bytes);
        if (c.rename(temporary.ptr, name.ptr) != 0) return error.CannotWriteImageCache;
    }
    fn extract(s: *Store, rootfs: []const u8, blob: [:0]const u8) !void {
        const file = try std.Io.Dir.cwd().openFile(s.io, blob, .{});
        defer file.close(s.io);
        var input: [64 * 1024]u8 = undefined;
        var reader = file.reader(s.io, &input);
        const magic = try reader.interface.peek(4);
        if (std.mem.eql(u8, magic, "\x28\xb5\x2f\xfd")) {
            const window = try s.a.alloc(u8, std.compress.zstd.default_window_len + std.compress.zstd.block_size_max);
            var zstd = std.compress.zstd.Decompress.init(&reader.interface, window, .{});
            return unpack(s.a, rootfs, &zstd.reader);
        }
        if (magic[0] != 0x1f or magic[1] != 0x8b) return unpack(s.a, rootfs, &reader.interface);
        const window = try s.a.alloc(u8, std.compress.flate.max_window_len);
        var gzip = std.compress.flate.Decompress.init(&reader.interface, .gzip, window);
        return unpack(s.a, rootfs, &gzip.reader);
    }

    /// A private writable copy of the image, removed after the run. macOS clones the tree without copying file data.
    pub fn container(s: *Store, rootfs: [:0]const u8) ![:0]const u8 {
        const cwd = std.Io.Dir.cwd();
        const base = try s.path("run", .{});
        try cwd.createDirPath(s.io, base);
        s.sweep(base);
        const target = try s.path("run/{d}", .{c.getpid()});
        cwd.deleteTree(s.io, target) catch {};
        if (builtin.os.tag == .macos) if (c.clonefile(rootfs.ptr, target.ptr, 0) == 0) return target;
        try copyTree(s.a, rootfs, target);
        return target;
    }
    pub fn remove(s: *Store, target: []const u8) void {
        std.Io.Dir.cwd().deleteTree(s.io, target) catch {};
    }
    // A killed run leaves its copy behind; the next one removes it.
    fn sweep(s: *Store, base: []const u8) void {
        var dir = std.Io.Dir.cwd().openDir(s.io, base, .{ .iterate = true }) catch return;
        defer dir.close(s.io);
        var entries = dir.iterate();
        while (entries.next(s.io) catch null) |entry| {
            const pid = std.fmt.parseInt(c_int, entry.name, 10) catch continue;
            if (c.kill(pid, 0) != 0 and host.errno() == c.ESRCH) dir.deleteTree(s.io, entry.name) catch {};
        }
    }
};
fn copyTree(a: std.mem.Allocator, from: [:0]const u8, to: [:0]const u8) !void {
    const info = try host.lstat(from);
    if (info.mode & 0o170000 == 0o120000) {
        var target: [4096]u8 = undefined;
        const n = c.readlink(from.ptr, &target, target.len - 1);
        if (n < 0) return error.CannotCopyImage;
        target[@intCast(n)] = 0;
        if (c.symlink(@ptrCast(&target), to.ptr) != 0) return error.CannotCopyImage;
    } else if (host.isDirectory(info.mode)) {
        if (c.mkdir(to.ptr, 0o700) != 0) return error.CannotCopyImage;
        const dir = c.opendir(from.ptr) orelse return error.CannotCopyImage;
        defer _ = c.closedir(dir);
        while (std.c.readdir(@ptrCast(dir))) |entry| {
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            const source = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ from, name }, 0);
            defer a.free(source);
            const target = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ to, name }, 0);
            defer a.free(target);
            try copyTree(a, source, target);
        }
        _ = c.chmod(to.ptr, @intCast(info.mode & 0o7777));
    } else if (host.isRegular(info.mode)) {
        const input = c.open(from.ptr, c.O_RDONLY | c.O_CLOEXEC);
        if (input < 0) return error.CannotCopyImage;
        defer _ = c.close(input);
        const output = c.open(to.ptr, c.O_WRONLY | c.O_CREAT | c.O_EXCL | c.O_CLOEXEC, @as(c_uint, 0o600));
        if (output < 0) return error.CannotCopyImage;
        defer _ = c.close(output);
        var buffer: [64 * 1024]u8 = undefined;
        while (true) {
            const n = c.read(input, &buffer, buffer.len);
            if (n < 0) return error.CannotCopyImage;
            if (n == 0) break;
            try host.output(output, buffer[0..@intCast(n)]);
        }
        _ = c.fchmod(output, @intCast(info.mode & 0o7777));
    }
}

/// Applies one layer tar to `rootfs`: ustar, pax and GNU long names, hard links and whiteouts. Member and link
/// paths resolve as under chroot, so neither `..` nor an earlier absolute symlink can reach outside `rootfs`.
pub fn unpack(a: std.mem.Allocator, rootfs: []const u8, reader: *std.Io.Reader) !void {
    var scratch = std.heap.ArenaAllocator.init(a);
    defer scratch.deinit();
    var directories: std.ArrayList(struct { name: [:0]const u8, mode: u32 }) = .empty;
    defer directories.deinit(a);
    var long_name: ?[]const u8 = null;
    var long_link: ?[]const u8 = null;
    var pax_size: ?u64 = null;
    while (true) {
        var header: [512]u8 = undefined;
        const got = try reader.readSliceShort(&header);
        if (got == 0) break;
        if (got != 512) return error.InvalidLayer;
        if (std.mem.allEqual(u8, &header, 0)) break;
        var sum: u64 = 8 * ' ';
        for (header, 0..) |byte, n| if (n < 148 or n >= 156) {
            sum += byte;
        };
        if (sum != try number(header[148..156])) return error.InvalidLayer;
        const kind = header[156];
        const size = pax_size orelse try number(header[124..136]);
        const padding: usize = @intCast((512 - size % 512) % 512);
        const t = scratch.allocator();
        switch (kind) {
            'x', 'g', 'L', 'K' => {
                if (size > 1024 * 1024) return error.InvalidLayer;
                const body = try t.alloc(u8, @intCast(size));
                try reader.readSliceAll(body);
                try reader.discardAll(padding);
                if (kind == 'L') long_name = std.mem.sliceTo(body, 0);
                if (kind == 'K') long_link = std.mem.sliceTo(body, 0);
                if (kind != 'x') continue;
                var rest: []const u8 = body;
                while (std.mem.indexOfScalar(u8, rest, ' ')) |space| {
                    const length = std.fmt.parseInt(usize, rest[0..space], 10) catch return error.InvalidLayer;
                    if (length <= space + 1 or length > rest.len) return error.InvalidLayer;
                    const record = rest[space + 1 .. length - 1];
                    rest = rest[length..];
                    const equal = std.mem.indexOfScalar(u8, record, '=') orelse return error.InvalidLayer;
                    if (std.mem.eql(u8, record[0..equal], "path")) long_name = record[equal + 1 ..];
                    if (std.mem.eql(u8, record[0..equal], "linkpath")) long_link = record[equal + 1 ..];
                    if (std.mem.eql(u8, record[0..equal], "size")) pax_size = std.fmt.parseInt(u64, record[equal + 1 ..], 10) catch return error.InvalidLayer;
                }
                continue;
            },
            else => {},
        }
        const short = std.mem.sliceTo(header[0..100], 0);
        const prefix = if (std.mem.eql(u8, header[257..262], "ustar") and header[262] == 0) std.mem.sliceTo(header[345..500], 0) else "";
        const name = long_name orelse if (prefix.len == 0) short else try std.fmt.allocPrint(t, "{s}/{s}", .{ prefix, short });
        const link = long_link orelse std.mem.sliceTo(header[157..257], 0);
        const mode: u32 = @intCast(try number(header[100..108]) & 0o7777);
        try member(a, t, rootfs, reader, name, link, kind, size, mode, &directories);
        if (kind == '0' or kind == 0 or kind == '7') try reader.discardAll(padding) else try reader.discardAll64(size + padding);
        long_name = null;
        long_link = null;
        pax_size = null;
        _ = scratch.reset(.retain_capacity);
    }
    // Applied last: a read-only directory must still accept its own members. The owner keeps access for cleanup.
    for (directories.items) |entry| {
        _ = c.chmod(entry.name.ptr, @intCast(entry.mode | 0o700));
        a.free(entry.name);
    }
}
fn number(field: []const u8) !u64 {
    if (field[0] & 0x80 != 0) { // GNU base-256.
        var value: u64 = field[0] & 0x7f;
        for (field[1..]) |byte| value = (std.math.mul(u64, value, 256) catch return error.InvalidLayer) | byte;
        return value;
    }
    const text = std.mem.trim(u8, field, " \x00");
    return if (text.len == 0) 0 else std.fmt.parseInt(u64, text, 8) catch error.InvalidLayer;
}
fn member(a: std.mem.Allocator, t: std.mem.Allocator, rootfs: []const u8, reader: *std.Io.Reader, name: []const u8, link: []const u8, kind: u8, size: u64, mode: u32, directories: anytype) !void {
    const file = kind == '0' or kind == 0 or kind == '7';
    const guest = try std.fmt.allocPrint(t, "/{s}", .{std.mem.trimEnd(u8, name, "/")});
    const target = try chroot(t, rootfs, guest, false);
    const base = std.fs.path.basenamePosix(guest);
    if (std.mem.startsWith(u8, base, ".wh.")) {
        const parent = std.fs.path.dirnamePosix(target).?;
        const opaque_directory = std.mem.eql(u8, base, ".wh..wh..opq");
        if (!opaque_directory and (base.len == 4 or std.mem.eql(u8, base[4..], ".") or std.mem.eql(u8, base[4..], ".."))) return error.InvalidLayer;
        // shortcut: an opaque marker also hides entries this same layer already added; image builders write it first.
        const hidden = if (opaque_directory) try t.dupeZ(u8, parent) else try std.fmt.allocPrintSentinel(t, "{s}/{s}", .{ parent, base[4..] }, 0);
        try removeTree(t, hidden, !opaque_directory);
        if (file) try reader.discardAll64(size);
        return;
    }
    if (std.mem.eql(u8, std.mem.trimEnd(u8, target, "/"), std.mem.trimEnd(u8, rootfs, "/"))) {
        if (file) return error.InvalidLayer;
        return;
    }
    const existing = host.lstat(target) catch null;
    if (existing) |info| {
        if (kind == '5' and host.isDirectory(info.mode)) {
            try directories.append(a, .{ .name = try a.dupeZ(u8, target), .mode = mode });
            return;
        }
        try removeTree(t, target, true);
    } else try makeParents(t, rootfs, target);
    switch (kind) {
        '0', 0, '7' => {
            const fd = c.open(target.ptr, c.O_WRONLY | c.O_CREAT | c.O_EXCL | c.O_NOFOLLOW | c.O_CLOEXEC, @as(c_uint, 0o600));
            if (fd < 0) return error.CannotWriteImageCache;
            defer _ = c.close(fd);
            var remaining = size;
            var buffer: [64 * 1024]u8 = undefined;
            while (remaining != 0) {
                const n: usize = @intCast(@min(remaining, buffer.len));
                try reader.readSliceAll(buffer[0..n]);
                try host.output(fd, buffer[0..n]);
                remaining -= n;
            }
            _ = c.fchmod(fd, @intCast(mode | 0o600));
        },
        '1' => {
            const source = try chroot(t, rootfs, try std.fmt.allocPrint(t, "/{s}", .{link}), false);
            if (c.linkat(c.AT_FDCWD, source.ptr, c.AT_FDCWD, target.ptr, 0) != 0) return error.CannotWriteImageCache;
        },
        '2' => if (c.symlink((try t.dupeZ(u8, link)).ptr, target.ptr) != 0) return error.CannotWriteImageCache,
        '5' => {
            if (c.mkdir(target.ptr, 0o700) != 0) return error.CannotWriteImageCache;
            try directories.append(a, .{ .name = try a.dupeZ(u8, target), .mode = mode });
        },
        else => {}, // Device nodes and FIFOs: the runtime supplies its own /dev.
    }
}
fn makeParents(t: std.mem.Allocator, rootfs: []const u8, target: []const u8) !void {
    var at = rootfs.len + 1;
    while (std.mem.indexOfScalarPos(u8, target, at, '/')) |slash| : (at = slash + 1) {
        const parent = try t.dupeZ(u8, target[0..slash]);
        if (c.mkdir(parent.ptr, 0o755) != 0 and host.errno() != c.EEXIST) return error.CannotWriteImageCache;
    }
}
fn removeTree(t: std.mem.Allocator, target: [:0]const u8, itself: bool) !void {
    const info = host.lstat(target) catch return;
    if (host.isDirectory(info.mode)) {
        _ = c.chmod(target.ptr, 0o700);
        const dir = c.opendir(target.ptr) orelse return error.CannotWriteImageCache;
        var names: std.ArrayList([:0]const u8) = .empty;
        while (std.c.readdir(@ptrCast(dir))) |entry| {
            const name = std.mem.sliceTo(@as([*:0]const u8, @ptrCast(&entry.name)), 0);
            if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) continue;
            try names.append(t, try std.fmt.allocPrintSentinel(t, "{s}/{s}", .{ target, name }, 0));
        }
        _ = c.closedir(dir);
        for (names.items) |name| try removeTree(t, name, true);
        if (itself and c.rmdir(target.ptr) != 0) return error.CannotWriteImageCache;
    } else if (c.unlink(target.ptr) != 0) return error.CannotWriteImageCache;
}

test "layers apply links, long names and whiteouts without leaving the root" {
    const a = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(std.testing.io, ".", a);
    defer a.free(base);
    const rootfs = try std.fmt.allocPrintSentinel(a, "{s}/rootfs", .{base}, 0);
    defer a.free(rootfs);
    try std.testing.expectEqual(@as(c_int, 0), c.mkdir(rootfs.ptr, 0o755));
    const Entry = struct { name: []const u8, kind: u8 = '0', link: []const u8 = "", body: []const u8 = "", mode: u32 = 0o644 };
    const build = struct {
        fn build(out: *std.ArrayList(u8), gpa: std.mem.Allocator, entries: []const Entry) !void {
            for (entries) |e| {
                var h: [512]u8 = @splat(0);
                @memcpy(h[0..e.name.len], e.name);
                _ = try std.fmt.bufPrint(h[100..107], "{o:0>7}", .{e.mode});
                _ = try std.fmt.bufPrint(h[124..135], "{o:0>11}", .{e.body.len});
                h[156] = e.kind;
                @memcpy(h[157..][0..e.link.len], e.link);
                @memcpy(h[257..265], "ustar\x0000");
                @memset(h[148..156], ' ');
                var sum: u32 = 0;
                for (h) |b| sum += b;
                _ = try std.fmt.bufPrint(h[148..155], "{o:0>6}\x00", .{sum});
                try out.appendSlice(gpa, &h);
                try out.appendSlice(gpa, e.body);
                try out.appendNTimes(gpa, 0, (512 - e.body.len % 512) % 512);
            }
            try out.appendNTimes(gpa, 0, 1024);
        }
    }.build;
    const layers = [_][]const Entry{
        &.{
            .{ .name = "bin/", .kind = '5', .mode = 0o555 },
            .{ .name = "bin/tool", .body = "tool", .mode = 0o755 },
            .{ .name = "bin/alias", .kind = '1', .link = "bin/tool" },
            .{ .name = "escape", .kind = '2', .link = "/" },
            .{ .name = "escape/inside", .body = "kept inside" },
            .{ .name = "../../outside", .body = "clamped" },
            .{ .name = "x", .kind = 'x', .body = "22 path=pax/long-name\n" },
            .{ .name = "short", .body = "pax" },
            .{ .name = "gone/file", .body = "x" },
            .{ .name = "opaque/old", .body = "x" },
        },
        &.{ .{ .name = ".wh.gone" }, .{ .name = "opaque/.wh..wh..opq" }, .{ .name = "opaque/new", .body = "new" }, .{ .name = "bin/tool", .body = "tool2", .mode = 0o755 } },
    };
    for (layers) |entries| {
        var tar: std.ArrayList(u8) = .empty;
        defer tar.deinit(a);
        try build(&tar, a, entries);
        var reader = std.Io.Reader.fixed(tar.items);
        try unpack(a, rootfs, &reader);
    }
    for ([_][2][]const u8{ .{ "bin/tool", "tool2" }, .{ "bin/alias", "tool" }, .{ "inside", "kept inside" }, .{ "outside", "clamped" }, .{ "pax/long-name", "pax" }, .{ "opaque/new", "new" } }) |case| {
        const name = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ rootfs, case[0] }, 0);
        defer a.free(name);
        const bytes = try host.readFile(a, name);
        defer a.free(bytes);
        try std.testing.expectEqualStrings(case[1], bytes);
    }
    for ([_][]const u8{ "rootfs/gone", "rootfs/opaque/old", "outside", "inside" }) |missing| {
        const name = try std.fmt.allocPrintSentinel(a, "{s}/{s}", .{ base, missing }, 0);
        defer a.free(name);
        try std.testing.expect(c.access(name.ptr, c.F_OK) != 0);
    }
    var broken = std.Io.Reader.fixed("not a tar header" ** 32);
    try std.testing.expectError(error.InvalidLayer, unpack(a, rootfs, &broken));
}
