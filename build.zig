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
    const protocols = b.option([]const u8, "protocol-headers", "Directory with generated Wayland protocol headers") orelse "/tmp/kairo-protocols";

    // `kairo screenshot` is a Wayland client (wlr-screencopy); like the bar it
    // is opt-in so the default build keeps its no-system-dependency guarantee.
    // The CLI learns whether it is built through generated build options.
    const build_screenshot = b.option(bool, "screenshot-bin", "Include kairo screenshot in the CLI") orelse false;
    const screenshot_step = b.step("screenshot", "Build the CLI with kairo screenshot");
    {
        const options = b.addOptions();
        options.addOption(bool, "screenshot", build_screenshot);
        exe.root_module.addOptions("build_options", options);
        if (build_screenshot) {
            exe.root_module.linkSystemLibrary("wayland-client", .{});
            exe.linkLibC();
            exe.root_module.addSystemIncludePath(.{ .cwd_relative = protocols });
            exe.addCSourceFiles(.{
                .root = .{ .cwd_relative = protocols },
                .files = &.{"wlr-screencopy-unstable-v1-protocol.c"},
                .flags = &.{"-std=c11"},
            });
            screenshot_step.dependOn(&exe.step);
        }
    }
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
        comp.root_module.addSystemIncludePath(.{ .cwd_relative = protocols });
        comp.addCSourceFile(.{
            .file = b.path("src/compositor/shim.c"),
            .flags = &.{ "-std=c11", "-DWLR_USE_UNSTABLE", "-Wall", "-Wextra" },
        });
        comp.addIncludePath(b.path("src/compositor"));
        b.installArtifact(comp);
        compositor_step.dependOn(&comp.step);
    }

    // kairo-bar is a pure Wayland client: no wlroots, but it needs the
    // generated client protocol headers (scripts/gen-protocols.sh) and
    // wayland-client. Opt-in like the compositor to keep `zig build`
    // dependency-free.
    const build_bar = b.option(bool, "bar-bin", "Include kairo-bar in the build") orelse false;
    const bar_step = b.step("bar", "Build kairo-bar (Wayland client)");
    if (build_bar) {
        const bar = b.addExecutable(.{
            .name = "kairo-bar",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/bar/main.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "kairo", .module = core }},
            }),
        });
        bar.root_module.linkSystemLibrary("wayland-client", .{});
        bar.linkLibC();
        bar.root_module.addSystemIncludePath(.{ .cwd_relative = protocols });
        bar.addCSourceFiles(.{
            .root = .{ .cwd_relative = protocols },
            .files = &.{
                "xdg-shell-protocol.c",
                "wlr-layer-shell-unstable-v1-protocol.c",
            },
            .flags = &.{"-std=c11"},
        });
        b.installArtifact(bar);
        bar_step.dependOn(&bar.step);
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
