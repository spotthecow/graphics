const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const c = @import("c.zig");

const vma = c.vma;
const sdl = c.sdl;

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var args = try std.process.argsWithAllocator(allocator);
    _ = args.next();

    if (!sdl.init(sdl.INIT_VIDEO)) {
        @panic("failed to init sdl");
    }

    _ = sdl.createWindow("graphics", 640, 480, sdl.WINDOW_VULKAN) orelse @panic("failed to create sdl window");

    const app_info = vk.ApplicationInfo{
        .p_application_name = "graphics",
        .api_version = @bitCast(vk.API_VERSION_1_3),
        .application_version = 0,
        .engine_version = 0,
    };

    var instance_extensions_count: u32 = 0;
    const sdl_extensions = sdl.vulkan_GetInstanceExtensions(&instance_extensions_count);
    const sdl_ext_slice = @as([*]const [*:0]const u8, @ptrCast(sdl_extensions))[0..instance_extensions_count];

    var extensions = try std.ArrayList([*:0]const u8).initCapacity(allocator, instance_extensions_count + 1);
    try extensions.appendSlice(allocator, sdl_ext_slice);

    if (builtin.os.tag == .macos) {
        try extensions.append(allocator, "VK_KHR_portability_enumeration");
    }

    const instance_ci = vk.InstanceCreateInfo{
        .flags = if (builtin.os.tag == .macos) .{ .enumerate_portability_bit_khr = true } else .{},
        .p_application_info = &app_info,
        .enabled_extension_count = @intCast(extensions.items.len),
        .pp_enabled_extension_names = @ptrCast(extensions.items.ptr),
    };

    const get_proc_addr: vk.PfnGetInstanceProcAddr = @ptrCast(sdl.vulkan_GetVkGetInstanceProcAddr().?);
    const base_dispatch = vk.BaseWrapper.load(get_proc_addr);
    const instance = try base_dispatch.createInstance(&instance_ci, null);

    const instance_dispatch = vk.InstanceWrapper.load(instance, get_proc_addr);
    const devices = try instance_dispatch.enumeratePhysicalDevicesAlloc(instance, allocator);

    const device_index = if (args.next()) |device_idx_str|
        try std.fmt.parseInt(u32, device_idx_str, 10)
    else
        0;
    if (device_index >= devices.len) @panic("device index out of bounds");

    var device_properties = vk.PhysicalDeviceProperties2{ .properties = undefined };
    instance_dispatch.getPhysicalDeviceProperties2(devices[device_index], &device_properties);
    std.debug.print("Selected device: {s}\n", .{device_properties.properties.device_name});
}
