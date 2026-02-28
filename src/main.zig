const std = @import("std");
const builtin = @import("builtin");
const vk = @import("vulkan");
const c = @import("c.zig");
const za = @import("zalgebra");
const util = @import("util.zig");

const vma = c.vma;
const sdl = c.sdl;
const tinyobj = c.tinyobj;
const ktx = c.ktx;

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

    const device_extensions = if (builtin.os.tag == .macos)
        [_][*:0]const u8{ vk.extensions.khr_swapchain.name, vk.extensions.khr_portability_subset.name }
    else
        [_][*:0]const u8{vk.extensions.khr_swapchain.name};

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
        .flags = vma.ALLOCATOR_CREATE_BUFFER_DEVICE_ADDRESS_BIT,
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
    const surface_fmts = try instance_dispatch.getPhysicalDeviceSurfaceFormatsAllocKHR(devices[device_index], surface, allocator);

    const image_fmt: vk.SurfaceFormatKHR = for (surface_fmts) |fmt| {
        if (fmt.color_space == .srgb_nonlinear_khr and fmt.format == .b8g8r8a8_srgb) {
            break fmt;
        }
    } else {
        @panic("wanted to use srgb_nonlinear_khr and b8g8r8a8_srgb but no surfaces found were able to support them.");
    };

    const swapchain_ci = vk.SwapchainCreateInfoKHR{
        .surface = surface,
        .min_image_count = surface_caps.min_image_count,
        .image_format = image_fmt.format,
        .image_color_space = image_fmt.color_space,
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
        .components = util.component_identity,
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

    var shader_data_buffers: [max_frames_in_flight]ShaderDataBuffer = undefined;
    var command_buffers: [max_frames_in_flight]vk.CommandBuffer = undefined;

    for (0..max_frames_in_flight) |i| {
        const u_buffer_ci = vk.BufferCreateInfo{
            .size = @sizeOf(ShaderData),
            .usage = .{ .shader_device_address_bit = true },
            .sharing_mode = .exclusive,
        };
        const u_buffer_alloc_ci = vma.AllocationCreateInfo{
            .flags = vma.ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT | vma.ALLOCATION_CREATE_HOST_ACCESS_ALLOW_TRANSFER_INSTEAD_BIT | vma.ALLOCATION_CREATE_MAPPED_BIT,
            .usage = vma.MEMORY_USAGE_AUTO,
        };
        const buf = try vma.createBuffer(vma_allocator, u_buffer_ci, u_buffer_alloc_ci);
        shader_data_buffers[i].buffer = buf.buffer;
        shader_data_buffers[i].allocation = buf.allocation;
        shader_data_buffers[i].allocation_info = buf.allocation_info;

        const u_buffer_bda_info = vk.BufferDeviceAddressInfo{
            .buffer = shader_data_buffers[i].buffer,
        };
        shader_data_buffers[i].device_address = device_dispatch.getBufferDeviceAddress(device, &u_buffer_bda_info);
    }

    defer for (shader_data_buffers) |buf| {
        vma.destroyBuffer(vma_allocator, buf.buffer, buf.allocation);
    };

    var fences: [max_frames_in_flight]vk.Fence = undefined;
    var present_semaphores: [max_frames_in_flight]vk.Semaphore = undefined;

    const semaphore_ci = vk.SemaphoreCreateInfo{};
    const fence_ci = vk.FenceCreateInfo{ .flags = .{ .signaled_bit = true } };
    for (0..max_frames_in_flight) |i| {
        fences[i] = try device_dispatch.createFence(device, &fence_ci, null);
        present_semaphores[i] = try device_dispatch.createSemaphore(device, &semaphore_ci, null);
    }

    defer for (0..max_frames_in_flight) |i| {
        device_dispatch.destroyFence(device, fences[i], null);
        device_dispatch.destroySemaphore(device, present_semaphores[i], null);
    };

    const render_semaphores = try allocator.alloc(vk.Semaphore, swapchain_images.len);
    for (render_semaphores) |*semaphore| {
        semaphore.* = try device_dispatch.createSemaphore(device, &semaphore_ci, null);
    }

    defer for (render_semaphores) |semaphore| {
        device_dispatch.destroySemaphore(device, semaphore, null);
    };

    const command_pool_ci = vk.CommandPoolCreateInfo{
        .flags = .{ .reset_command_buffer_bit = true },
        .queue_family_index = queue_family_index,
    };
    const command_pool = try device_dispatch.createCommandPool(device, &command_pool_ci, null);
    defer device_dispatch.destroyCommandPool(device, command_pool, null);

    const cmd_buf_alloc_ci = vk.CommandBufferAllocateInfo{
        .command_pool = command_pool,
        .command_buffer_count = max_frames_in_flight,
        .level = .primary,
    };
    // following line does not need to be freed. it should free when command pool destroys
    try device_dispatch.allocateCommandBuffers(device, &cmd_buf_alloc_ci, &command_buffers);

    const ktx_texture = try ktx.Texture.createFromNamedFile(
        "assets/spot_texture.ktx",
        .{ .load_image_data_bit = true },
    );
    defer ktx_texture.destroy();

    const tex_img_ci = vk.ImageCreateInfo{
        .image_type = vk.ImageType.@"2d",
        .format = ktx_texture.getVkFormat(),
        .extent = .{ .width = ktx_texture.handle.baseWidth, .height = ktx_texture.handle.baseHeight, .depth = 1 },
        .mip_levels = ktx_texture.handle.numLevels,
        .array_layers = 1,
        .samples = .{ .@"1_bit" = true },
        .tiling = .optimal,
        .usage = .{ .transfer_dst_bit = true, .sampled_bit = true },
        .initial_layout = .undefined,
        .sharing_mode = .exclusive,
    };
    const tex_img_alloc_ci = vma.AllocationCreateInfo{ .usage = vma.MEMORY_USAGE_AUTO };
    const tex_img = try vma.createImage(vma_allocator, &tex_img_ci, &tex_img_alloc_ci);
    var texture = util.Texture{
        .allocation = tex_img.allocation,
        .image = tex_img.image,
    };
    defer vma.destroyImage(vma_allocator, texture.image, texture.allocation);

    const tex_view_ci = vk.ImageViewCreateInfo{
        .image = texture.image,
        .view_type = .@"2d",
        .format = tex_img_ci.format,
        .components = util.component_identity,
        .subresource_range = .{
            .aspect_mask = .{ .color_bit = true },
            .level_count = ktx_texture.handle.numLevels,
            .layer_count = 1,
            .base_mip_level = 0,
            .base_array_layer = 0,
        },
    };

    texture.view = try device_dispatch.createImageView(device, &tex_view_ci, null);
    defer device_dispatch.destroyImageView(device, texture.view, null);

    const img_src_buffer_ci = vk.BufferCreateInfo{
        .size = @intCast(ktx_texture.handle.dataSize),
        .usage = .{ .transfer_src_bit = true },
        .sharing_mode = .exclusive,
    };
    const img_src_alloc_ci = vma.AllocationCreateInfo{
        .flags = vma.ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT | vma.ALLOCATION_CREATE_MAPPED_BIT,
        .usage = vma.MEMORY_USAGE_AUTO,
    };
    const img_src_buffer = try vma.createBuffer(vma_allocator, img_src_buffer_ci, img_src_alloc_ci);
    @memcpy(@as([*]u8, @ptrCast(img_src_buffer.allocation_info.pMappedData)), ktx_texture.handle.pData[0..ktx_texture.handle.dataSize]);
    defer vma.destroyBuffer(vma_allocator, img_src_buffer.buffer, img_src_buffer.allocation);

    const fence_one_time_ci = vk.FenceCreateInfo{};
    const fence_one_time = try device_dispatch.createFence(device, &fence_one_time_ci, null);
    const cb_one_time_ai = vk.CommandBufferAllocateInfo{
        .command_pool = command_pool,
        .command_buffer_count = 1,
        .level = .primary,
    };
    var cb_one_time: vk.CommandBuffer = undefined;
    try device_dispatch.allocateCommandBuffers(device, &cb_one_time_ai, @ptrCast(&cb_one_time));

    const cb_one_time_bi = vk.CommandBufferBeginInfo{
        .flags = .{ .one_time_submit_bit = true },
    };
    try device_dispatch.beginCommandBuffer(cb_one_time, &cb_one_time_bi);

    const barrier_tex_image = vk.ImageMemoryBarrier2{
        .dst_stage_mask = .{ .all_transfer_bit = true },
        .dst_access_mask = .{ .transfer_write_bit = true },
        .old_layout = .undefined,
        .new_layout = .transfer_dst_optimal,
        .image = texture.image,
        .src_queue_family_index = 0,
        .dst_queue_family_index = 0,
        .subresource_range = .{
            .aspect_mask = .{ .color_bit = true },
            .level_count = ktx_texture.handle.numLevels,
            .layer_count = 1,
            .base_mip_level = 0,
            .base_array_layer = 0,
        },
    };

    var barrier_tex_info = vk.DependencyInfo{
        .image_memory_barrier_count = 1,
        .p_image_memory_barriers = @ptrCast(&barrier_tex_image),
    };

    device_dispatch.cmdPipelineBarrier2(cb_one_time, &barrier_tex_info);
    const copy_regions = try allocator.alloc(vk.BufferImageCopy, ktx_texture.handle.numLevels);
    for (copy_regions, 0..copy_regions.len) |*region, i| {
        const mip_offset = try ktx_texture.getImageOffset(@intCast(i));
        region.* = vk.BufferImageCopy{
            .buffer_offset = mip_offset,
            .image_subresource = .{
                .aspect_mask = .{ .color_bit = true },
                .mip_level = @intCast(i),
                .layer_count = 1,
                .base_array_layer = 0,
            },
            .image_extent = .{
                .width = ktx_texture.handle.baseWidth >> @intCast(i),
                .height = ktx_texture.handle.baseHeight >> @intCast(i),
                .depth = 1,
            },
            .buffer_image_height = 0,
            .buffer_row_length = 0,
            .image_offset = .{ .x = 0, .y = 0, .z = 0 },
        };
    }

    device_dispatch.cmdCopyBufferToImage(
        cb_one_time,
        img_src_buffer.buffer,
        texture.image,
        .transfer_dst_optimal,
        @intCast(copy_regions.len),
        copy_regions.ptr,
    );

    const barrier_tex_read = vk.ImageMemoryBarrier2{
        .src_stage_mask = .{ .all_transfer_bit = true },
        .src_access_mask = .{ .transfer_write_bit = true },
        .dst_stage_mask = .{ .fragment_shader_bit = true },
        .dst_access_mask = .{ .shader_read_bit = true },
        .old_layout = .transfer_dst_optimal,
        .new_layout = .read_only_optimal,
        .image = texture.image,
        .subresource_range = .{
            .aspect_mask = .{ .color_bit = true },
            .level_count = ktx_texture.handle.numLevels,
            .layer_count = 1,
            .base_mip_level = 0,
            .base_array_layer = 0,
        },
        .dst_queue_family_index = 0,
        .src_queue_family_index = 0,
    };

    barrier_tex_info.p_image_memory_barriers = @ptrCast(&barrier_tex_read);
    device_dispatch.cmdPipelineBarrier2(cb_one_time, &barrier_tex_info);
    try device_dispatch.endCommandBuffer(cb_one_time);
    const one_time_si = vk.SubmitInfo{
        .command_buffer_count = 1,
        .p_command_buffers = @ptrCast(&cb_one_time),
    };
    try device_dispatch.queueSubmit(queue, 1, @ptrCast(&one_time_si), fence_one_time);
    _ = try device_dispatch.waitForFences(device, 1, @ptrCast(&fence_one_time), .true, std.math.maxInt(u64));

    _ = depth_image_view;
}
