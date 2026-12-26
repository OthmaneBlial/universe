const std = @import("std");
pub fn build(b: *std.Build) void {
    const mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = b.standardTargetOptions(.{}),
        .optimize = b.standardOptimizeOption(.{}),
        .link_libc = true,
        .strip = b.option(bool, "strip", "Leave out debug information"),
    });
    const exe = b.addExecutable(.{ .name = "universe", .root_module = mod });
    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    if (b.args) |args| run.addArgs(args);
    b.step("run", "Run UNIVERSE").dependOn(&run.step);
    const tests = b.addRunArtifact(b.addTest(.{ .root_module = mod }));
    b.step("test", "Run unit and parser fuzz-seed tests").dependOn(&tests.step);
    const fuzz = b.addRunArtifact(b.addExecutable(.{ .name = "universe-fuzz", .root_module = b.createModule(.{ .root_source_file = b.path("src/fuzz_main.zig"), .target = mod.resolved_target.?, .optimize = .Debug, .link_libc = true }) }));
    if (b.args) |args| fuzz.addArgs(args);
    b.step("fuzz", "Run bounded parser/decoder/interpreter mutation checks").dependOn(&fuzz.step);

    // The same engine for a web page: site/playground.wasm.
    const headers = b.graph.zig_lib_directory.path.?;
    const browser = b.createModule(.{
        .root_source_file = b.path("src/wasm.zig"),
        .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding, .cpu_features_add = std.Target.wasm.featureSet(&.{ .bulk_memory, .simd128, .sign_ext, .nontrapping_fptoint }) }),
        .optimize = .ReleaseSafe,
        .strip = true,
    });
    // Musl's 32-bit Linux headers supply the constants and layouts; src/wasm.zig supplies the functions.
    for ([_][]const u8{ "x86-linux-musl", "generic-musl" }) |name| browser.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ headers, "libc", "include", name }) });
    const playground = b.addExecutable(.{ .name = "playground", .root_module = browser });
    playground.entry = .disabled;
    playground.rdynamic = true;
    playground.stack_size = 4 * 1024 * 1024;
    b.step("playground", "Build the browser engine").dependOn(&b.addInstallArtifact(playground, .{}).step);
}
