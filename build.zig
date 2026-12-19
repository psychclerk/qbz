const std = @import("std");
const builtin = @import("builtin");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "qbz",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    exe.linkLibC();
    exe.addIncludePath(b.path("vendor/sqlite"));
    exe.addCSourceFile(.{
        .file = b.path("vendor/sqlite/sqlite3.c"),
        .flags = &.{"-DSQLITE_THREADSAFE=1"},
    });
    if (exe.root_module.resolved_target.?.result.os.tag == .windows) {
        exe.linkSystemLibrary("user32");
        exe.linkSystemLibrary("gdi32");
    }
    try wireGui(b, exe, target, optimize);
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| run_cmd.addArgs(args);
    const run_step = b.step("run", "Run the QBZ interpreter (pass -- args)");
    run_step.dependOn(&run_cmd.step);

    const unit_tests = b.addTest(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    unit_tests.linkLibC();
    unit_tests.addIncludePath(b.path("vendor/sqlite"));
    unit_tests.addCSourceFile(.{
        .file = b.path("vendor/sqlite/sqlite3.c"),
        .flags = &.{"-DSQLITE_THREADSAFE=1"},
    });
    try wireGui(b, unit_tests, target, optimize);
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_unit_tests.step);
}

/// Wires the GUI backend: DVUI (SDL2, compiled from source) on Windows when
/// built with Zig 0.13; raw Win32 elsewhere on Windows; console form runtime
/// on other platforms.
fn wireGui(
    b: *std.Build,
    artifact: *std.Build.Step.Compile,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) !void {
    const is_windows = target.result.os.tag == .windows;
    const is_zig_013 = builtin.zig_version.major == 0 and builtin.zig_version.minor == 13;
    const use_dvui = is_windows and is_zig_013;

    const gui_options = b.addOptions();
    gui_options.addOption(bool, "use_dvui", use_dvui);
    artifact.root_module.addOptions("gui_config", gui_options);

    if (use_dvui) {
        const dvui_dep = b.dependency("dvui", .{
            .target = target,
            .optimize = optimize,
        });
        artifact.root_module.addImport("dvui", dvui_dep.module("dvui_sdl"));
        artifact.root_module.addImport("backend", dvui_dep.module("backend_sdl"));
    }
}
