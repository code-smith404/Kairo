const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core = b.createModule(.{
        .root_source_file = b.path("src/kairo.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "kairo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kairo", .module = core }},
        }),
    });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.step.dependOn(b.getInstallStep());
    if (b.args) |args| run.addArgs(args);
    b.step("run", "Run the kairo command").dependOn(&run.step);

    const compositor_step = b.step("compositor", "Build kairo-compositor (wlroots)");
    const build_compositor = b.option(bool, "compositor-bin", "Include kairo-compositor in the default build") orelse false;
    if (build_compositor) {
        const comp = b.addExecutable(.{
            .name = "kairo-compositor",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/compositor/main.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "kairo", .module = core }},
            }),
        });
        comp.root_module.linkSystemLibrary("wlroots", .{});
        comp.root_module.linkSystemLibrary("wayland-server", .{});
        comp.root_module.linkSystemLibrary("xkbcommon", .{});
        comp.root_module.linkSystemLibrary("pixman-1", .{});
        comp.linkLibC();
        const protocols = b.option([]const u8, "protocol-headers", "Directory with generated Wayland protocol headers") orelse "/tmp/kairo-protocols";
        comp.root_module.addSystemIncludePath(.{ .cwd_relative = protocols });
        comp.addCSourceFile(.{
            .file = b.path("src/compositor/shim.c"),
            .flags = &.{ "-std=c11", "-DWLR_USE_UNSTABLE", "-Wall", "-Wextra" },
        });
        comp.addIncludePath(b.path("src/compositor"));
        b.installArtifact(comp);
        compositor_step.dependOn(&comp.step);
    }

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tests.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "kairo", .module = core }},
        }),
    });
    const run_tests = b.addRunArtifact(tests);
    run_tests.setCwd(b.path("."));
    b.step("test", "Run unit tests").dependOn(&run_tests.step);
}
