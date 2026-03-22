const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const astm_dep = b.dependency("astm_parser", .{ .target = target, .optimize = optimize });
    const solver_dep = b.dependency("bin_packing_solver", .{ .target = target, .optimize = optimize });

    const astm_mod = astm_dep.module("astm_parser");
    const solver_mod = solver_dep.module("bin_packing_solver");

    const mod = b.addModule("nesting_pipeline", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .imports = &.{
            .{ .name = "astm_parser", .module = astm_mod },
            .{ .name = "bin_packing_solver", .module = solver_mod },
        },
    });

    const exe = b.addExecutable(.{
        .name = "nesting_pipeline",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "nesting_pipeline", .module = mod },
                .{ .name = "bin_packing_solver", .module = solver_mod },
            },
        }),
    });

    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| run_cmd.addArgs(args);

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    const mod_tests = b.addTest(.{ .root_module = mod });
    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{ .root_module = exe.root_module });
    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}
