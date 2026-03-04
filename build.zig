const std = @import("std");
const cimgui = @import("cimgui_zig");
const Renderer = cimgui.Renderer;
const Platform = cimgui.Platform;

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "graphics",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    // on macos some libraries live here
    exe.root_module.addLibraryPath(.{ .cwd_relative = "/usr/local/lib/" });
    exe.root_module.addIncludePath(.{ .cwd_relative = ("/usr/local/include") });

    // Vulkan zig bindings https://github.com/Snektron/vulkan-zig
    const vulkan = b.dependency("vulkan_zig", .{
        .registry = b.path("vendor/vk.xml"),
    }).module("vulkan-zig");
    exe.root_module.addImport("vulkan", vulkan);

    // zalgebra math library https://github.com/kooparse/zalgebra
    const zalgebra = b.dependency("zalgebra", .{}).module("zalgebra");
    exe.root_module.addImport("zalgebra", zalgebra);

    // cimgui.zig https://github.com/tiawl/cimgui.zig
    const cimgui_lib = b.dependency("cimgui_zig", .{
        .target = target,
        .optimize = optimize,
        .platforms = &[_]Platform{.SDL3},
        .renderers = &[_]Renderer{.Vulkan},
    }).artifact("cimgui");
    exe.root_module.linkLibrary(cimgui_lib);

    // VMA (needs vulkan system lib for linking)
    exe.root_module.addCSourceFile(.{ .file = b.path("src/vk_mem_alloc.cpp") });
    exe.root_module.linkSystemLibrary("vulkan", .{});
    exe.root_module.link_libcpp = true;

    // tinyobjloader-c https://github.com/syoyo/tinyobjloader-c
    exe.root_module.addCSourceFile(.{ .file = b.path("src/tinyobj_loader_c.c") });

    // stb_image https://github.com/nothings/stb/blob/master/stb_image.h
    exe.root_module.addCSourceFile(.{ .file = b.path("src/stb_image.c") });

    // libktx https://github.com/KhronosGroup/KTX-Software
    exe.root_module.linkSystemLibrary("ktx", .{});

    // Include vendored headers
    exe.root_module.addIncludePath(b.path("include/"));

    // libc
    exe.root_module.link_libc = true;

    // shaders
    var shader_dir = try b.build_root.handle.openDir("shaders/", .{ .iterate = true });
    defer shader_dir.close();

    var iter = shader_dir.iterate();
    while (try iter.next()) |shader| {
        if (shader.kind != .file) continue;
        if (!std.mem.endsWith(u8, shader.name, ".slang")) continue;

        const name = shader.name[0 .. shader.name.len - ".slang".len]; // strip ".slang"
        addShader(b, exe, name);
    }

    b.installArtifact(exe);

    // Run
    const run_step = b.step("run", "Run the app");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    // Tests
    const exe_tests = b.addTest(.{ .root_module = exe.root_module });
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&b.addRunArtifact(exe_tests).step);

    // Check step for zls build_on_save
    const check = b.step("check", "Check if compiles");
    check.dependOn(&exe.step);
}

fn addShader(b: *std.Build, exe: *std.Build.Step.Compile, name: []const u8) void {
    const source = std.fmt.allocPrint(b.allocator, "shaders/{s}.slang", .{name}) catch @panic("OOM");
    const outpath = std.fmt.allocPrint(b.allocator, "src/shaders/{s}.spv", .{name}) catch @panic("OOM");

    const shader_compilation = b.addSystemCommand(&.{"slangc"});
    shader_compilation.addFileArg(b.path(source));
    shader_compilation.addArg("-target");
    shader_compilation.addArg("spirv");
    shader_compilation.addArg("-o");
    shader_compilation.addArg(outpath);

    exe.step.dependOn(&shader_compilation.step);
}
