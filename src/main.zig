const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const c = @import("c.zig");
const za = @import("zalgebra");
const util = @import("util.zig");

const vma = c.vma;
const sdl = c.sdl;
const tinyobj = c.tinyobj;

const Vertex = util.Vertex;
const ShaderData = util.ShaderData;
const ShaderDataBuffer = util.ShaderDataBuffer;
const Vec3 = za.Vec3;
const Vec2 = za.Vec2;

const max_frames_in_flight = 2;

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var args = try std.process.argsWithAllocator(allocator);
    _ = args.next();

    if (!sdl.init(sdl.INIT_VIDEO)) {
        @panic("failed to init sdl");
    }

    if (!sdl.vulkan_LoadLibrary(null)) @panic("failed to load sdl vulkan library");

    const app_info = vk.ApplicationInfo{
        .p_application_name = "graphics",
        .api_version = @bitCast(vk.API_VERSION_1_3),
        .application_version = 0,
        .engine_version = 0,
    };

    var instance_extensions_count: u32 = 0;
    const sdl_extensions = sdl.vulkan_GetInstanceExtensions(&instance_extensions_count);
    const sdl_ext_slice = @as([*]const [*:0]const u8, @ptrCast(sdl_extensions))[0..instance_extensions_count];

    var instance_extensions = try std.ArrayList([*:0]const u8).initCapacity(allocator, instance_extensions_count + 1);
    try instance_extensions.appendSlice(allocator, sdl_ext_slice);

    if (builtin.os.tag == .macos) {
        try instance_extensions.append(allocator, vk.extensions.khr_portability_enumeration.name);
    }

    const instance_ci = vk.InstanceCreateInfo{
        .flags = if (builtin.os.tag == .macos) .{ .enumerate_portability_bit_khr = true } else .{},
        .p_application_info = &app_info,
        .enabled_extension_count = @intCast(instance_extensions.items.len),
        .pp_enabled_extension_names = @ptrCast(instance_extensions.items.ptr),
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
    std.log.debug("Selected device: {s}", .{device_properties.properties.device_name});

    const queue_families =
        try instance_dispatch.getPhysicalDeviceQueueFamilyPropertiesAlloc(devices[device_index], allocator);

    const queue_family_index: u32 = for (queue_families, 0..) |family, i| {
        if (family.queue_flags.graphics_bit) break @intCast(i);
    } else @panic("no graphics queue family found");

    if (!sdl.vulkan_GetPresentationSupport(@ptrFromInt(@intFromEnum(instance)), @ptrFromInt(@intFromEnum(devices[device_index])), queue_family_index)) {
        @panic("selected device does not have presentation support");
    }

    const queue_priorities = [_]f32{1.0};
    const queue_ci = vk.DeviceQueueCreateInfo{
        .queue_family_index = queue_family_index,
        .queue_count = 1,
        .p_queue_priorities = &queue_priorities,
    };
    const queue_cis = [_]vk.DeviceQueueCreateInfo{queue_ci};
    const enabled_vk12_features = vk.PhysicalDeviceVulkan12Features{
        .descriptor_indexing = .true,
        .shader_sampled_image_array_non_uniform_indexing = .true,
        .descriptor_binding_variable_descriptor_count = .true,
        .runtime_descriptor_array = .true,
        .buffer_device_address = .true,
    };
    const enabled_vk13_features = vk.PhysicalDeviceVulkan13Features{
        .p_next = @ptrCast(@constCast(&enabled_vk12_features)),
        .synchronization_2 = .true,
        .dynamic_rendering = .true,
    };
    const enabled_vk10_features = vk.PhysicalDeviceFeatures{ .sampler_anisotropy = .true };

    const device_extensions = [_][*:0]const u8{vk.extensions.khr_swapchain.name};

    const device_ci = vk.DeviceCreateInfo{
        .p_next = @ptrCast(@constCast(&enabled_vk13_features)),
        .queue_create_info_count = queue_cis.len,
        .p_queue_create_infos = &queue_cis,
        .enabled_extension_count = @intCast(device_extensions.len),
        .pp_enabled_extension_names = &device_extensions,
        .p_enabled_features = &enabled_vk10_features,
    };

    const device = try instance_dispatch.createDevice(devices[device_index], &device_ci, null);
    const device_dispatch = vk.DeviceWrapper.load(device, instance_dispatch.dispatch.vkGetDeviceProcAddr.?);
    const queue = device_dispatch.getDeviceQueue(device, queue_family_index, 0);

    const allocator_ci = vma.AllocatorCreateInfo{
        .physicalDevice = @ptrFromInt(@intFromEnum(devices[device_index])),
        .device = @ptrFromInt(@intFromEnum(device)),
        .instance = @ptrFromInt(@intFromEnum(instance)),
    };

    const vma_allocator = try vma.createAllocator(&allocator_ci);
    defer vma.destroyAllocator(vma_allocator);

    const window = sdl.createWindow("graphics", 1280, 720, sdl.WINDOW_VULKAN | sdl.WINDOW_RESIZABLE) orelse
        @panic("failed to create sdl window");

    const surface = try sdl.vulkan_CreateSurface(window, instance, null);
    const surface_caps = try instance_dispatch.getPhysicalDeviceSurfaceCapabilitiesKHR(
        devices[device_index],
        surface,
    );

    const image_format: vk.Format = .r8g8b8a8_srgb;
    const swapchain_ci = vk.SwapchainCreateInfoKHR{
        .surface = surface,
        .min_image_count = surface_caps.min_image_count,
        .image_format = image_format,
        .image_color_space = .srgb_nonlinear_khr,
        .image_extent = .{ .width = surface_caps.current_extent.width, .height = surface_caps.current_extent.height },
        .image_array_layers = 1,
        .image_usage = .{ .color_attachment_bit = true },
        .image_sharing_mode = .exclusive,
        .pre_transform = .{ .identity_bit_khr = true },
        .composite_alpha = .{ .opaque_bit_khr = true },
        .present_mode = .fifo_khr,
        .clipped = .true,
    };

    const swapchain = try device_dispatch.createSwapchainKHR(device, &swapchain_ci, null);
    const swapchain_images = try device_dispatch.getSwapchainImagesAllocKHR(
        device,
        swapchain,
        allocator,
    );

    const depth_formats = [_]vk.Format{ .d32_sfloat_s8_uint, .d24_unorm_s8_uint };
    const depth_format: vk.Format = for (depth_formats) |format| {
        var format_props = vk.FormatProperties2{ .format_properties = .{} };
        instance_dispatch.getPhysicalDeviceFormatProperties2(
            devices[device_index],
            format,
            &format_props,
        );
        if (format_props.format_properties.optimal_tiling_features.depth_stencil_attachment_bit) {
            break format;
        }
    } else @panic("could not select depth format");

    var sdl_win_w: c_int = 0;
    var sdl_win_h: c_int = 0;
    if (!sdl.getWindowSize(window, &sdl_win_w, &sdl_win_h)) @panic("SDL failed to get window size");

    const depth_image_ci = vk.ImageCreateInfo{
        .image_type = .@"2d",
        .format = depth_format,
        .extent = .{ .width = @intCast(sdl_win_w), .height = @intCast(sdl_win_h), .depth = 1 },
        .mip_levels = 1,
        .samples = .{ .@"1_bit" = true },
        .tiling = .optimal,
        .usage = .{ .depth_stencil_attachment_bit = true },
        .initial_layout = .undefined,
        .array_layers = 1,
        .sharing_mode = .exclusive,
    };

    const alloc_ci = vma.AllocationCreateInfo{
        .flags = vma.ALLOCATION_CREATE_DEDICATED_MEMORY_BIT,
        .usage = vma.MEMORY_USAGE_AUTO,
    };

    const depth_image = try vma.createImage(
        vma_allocator,
        &depth_image_ci,
        &alloc_ci,
    );
    defer vma.destroyImage(vma_allocator, depth_image.image, depth_image.allocation);

    const depth_view_ci = vk.ImageViewCreateInfo{
        .image = depth_image.image,
        .view_type = .@"2d",
        .format = depth_format,
        .subresource_range = .{
            .aspect_mask = .{ .depth_bit = true },
            .level_count = 1,
            .layer_count = 1,
            .base_mip_level = 0,
            .base_array_layer = 0,
        },
        .components = .{
            .a = .identity,
            .b = .identity,
            .g = .identity,
            .r = .identity,
        },
    };

    const depth_image_view = try device_dispatch.createImageView(device, &depth_view_ci, null);

    const spot = try tinyobj.loadObjAlloc("assets/spot_triangulated.obj");
    defer tinyobj.attrib_free(@constCast(&spot.attrib));
    defer tinyobj.shapes_free(spot.shapes);
    defer if (spot.materials) |mats| tinyobj.materials_free(mats);

    const face_offset = spot.shapes[0].face_offset;
    const face_len = spot.shapes[0].length;
    const faces = spot.attrib.faces[face_offset .. face_offset + face_len];

    var vertices = try std.ArrayList(Vertex).initCapacity(allocator, faces.len);
    var indices = try std.ArrayList(u16).initCapacity(allocator, faces.len);

    for (faces) |face| {
        const vi: usize = @intCast(face.v_idx);

        const pos = Vec3.new(spot.attrib.vertices[vi * 3], -spot.attrib.vertices[vi * 3 + 1], spot.attrib.vertices[vi * 3 + 2]);

        const normal = if (face.vn_idx > 0) blk: {
            const ni: usize = if (face.vn_idx >= 0) @intCast(face.vn_idx) else 0;
            break :blk Vec3.new(spot.attrib.normals[ni * 3], -spot.attrib.normals[ni * 3 + 1], spot.attrib.normals[ni * 3 + 2]);
        } else Vec3.new(0, 0, 0);

        const uv = if (face.vt_idx > 0) blk: {
            const ti: usize = if (face.vn_idx >= 0) @intCast(face.vt_idx) else 0;
            break :blk Vec2.new(spot.attrib.texcoords[ti * 2], 1.0 - spot.attrib.texcoords[ti * 2 + 1]);
        } else Vec2.new(0, 0);

        const v = Vertex{ .pos = pos, .normal = normal, .uv = uv };

        try vertices.append(allocator, v);
        try indices.append(allocator, @intCast(indices.items.len));
    }

    const v_buf_size: vk.DeviceSize = @intCast(@sizeOf(Vertex) * vertices.items.len);
    const i_buf_size: vk.DeviceSize = @intCast(@sizeOf(u16) * indices.items.len);
    const buffer_ci = vk.BufferCreateInfo{
        .size = v_buf_size + i_buf_size,
        .usage = .{ .vertex_buffer_bit = true, .index_buffer_bit = true },
        .sharing_mode = .exclusive,
    };

    const buffer_alloc_ci = vma.AllocationCreateInfo{
        .flags = vma.ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT | vma.ALLOCATION_CREATE_HOST_ACCESS_ALLOW_TRANSFER_INSTEAD_BIT | vma.ALLOCATION_CREATE_MAPPED_BIT,
        .usage = vma.MEMORY_USAGE_AUTO,
    };

    const v_buffer = try vma.createBuffer(
        vma_allocator,
        buffer_ci,
        buffer_alloc_ci,
    );
    defer vma.destroyBuffer(vma_allocator, v_buffer.buffer, v_buffer.allocation);

    const buffer_ptr = try vma.mapMemory(vma_allocator, v_buffer.allocation);
    @memcpy(@as([*]u8, @ptrCast(buffer_ptr)), std.mem.sliceAsBytes(vertices.items));
    @memcpy(@as([*]u8, @ptrCast(buffer_ptr)) + v_buf_size, std.mem.sliceAsBytes(indices.items));
    vma.unmapMemory(vma_allocator, v_buffer.allocation);

    const shader_data_buffers: [max_frames_in_flight]ShaderDataBuffer = undefined;
    const command_buffers: [max_frames_in_flight]vk.CommandBuffer = undefined;

    _ = command_buffers;
    _ = shader_data_buffers;
    _ = depth_image_view;
    _ = swapchain_images;
    _ = queue;
}
