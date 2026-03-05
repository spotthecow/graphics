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
    var surface_caps = try instance_dispatch.getPhysicalDeviceSurfaceCapabilitiesKHR(
        devices[device_index],
        surface,
    );
    const surface_fmts = try instance_dispatch.getPhysicalDeviceSurfaceFormatsAllocKHR(devices[device_index], surface, allocator);

    const present_modes = try instance_dispatch.getPhysicalDeviceSurfacePresentModesAllocKHR(devices[device_index], surface, allocator);
    for (present_modes) |mode| {
        std.log.debug("present mode: {}", .{mode});
    }

    var image_count = surface_caps.min_image_count + 1;
    if (surface_caps.max_image_count > 0) {
        image_count = @min(image_count, surface_caps.max_image_count);
    }
    std.log.debug("min_image_count: {}", .{image_count});

    const image_fmt: vk.SurfaceFormatKHR = for (surface_fmts) |fmt| {
        if (fmt.color_space == .srgb_nonlinear_khr and fmt.format == .b8g8r8a8_srgb) {
            break fmt;
        }
    } else {
        @panic("wanted to use srgb_nonlinear_khr and b8g8r8a8_srgb but no surfaces found were able to support them.");
    };

    var swapchain_ci = vk.SwapchainCreateInfoKHR{
        .surface = surface,
        .min_image_count = image_count,
        .image_format = image_fmt.format,
        .image_color_space = image_fmt.color_space,
        .image_extent = .{ .width = surface_caps.current_extent.width, .height = surface_caps.current_extent.height },
        .image_array_layers = 1,
        .image_usage = .{ .color_attachment_bit = true },
        .image_sharing_mode = .exclusive,
        .pre_transform = .{ .identity_bit_khr = true },
        .composite_alpha = .{ .opaque_bit_khr = true },
        .present_mode = .immediate_khr,
        .clipped = .true,
    };

    var swapchain = try device_dispatch.createSwapchainKHR(device, &swapchain_ci, null);
    var swapchain_images = try device_dispatch.getSwapchainImagesAllocKHR(
        device,
        swapchain,
        allocator,
    );
    var swapchain_image_views = try allocator.alloc(vk.ImageView, image_count);
    for (0..swapchain_image_views.len) |i| {
        const view_ci = vk.ImageViewCreateInfo{
            .image = swapchain_images[i],
            .view_type = .@"2d",
            .components = util.component_identity,
            .format = image_fmt.format,
            .subresource_range = .{
                .aspect_mask = .{ .color_bit = true },
                .layer_count = 1,
                .level_count = 1,
                .base_array_layer = 0,
                .base_mip_level = 0,
            },
        };
        swapchain_image_views[i] = try device_dispatch.createImageView(device, &view_ci, null);
    }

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

    const sdl_win_bounds = try sdl.getWindowSize(window);

    var depth_image_ci = vk.ImageCreateInfo{
        .image_type = .@"2d",
        .format = depth_format,
        .extent = .{ .width = sdl_win_bounds.w, .height = sdl_win_bounds.h, .depth = 1 },
        .mip_levels = 1,
        .samples = .{ .@"4_bit" = true },
        .tiling = .optimal,
        .usage = .{ .depth_stencil_attachment_bit = true, .transient_attachment_bit = true },
        .initial_layout = .undefined,
        .array_layers = 1,
        .sharing_mode = .exclusive,
    };

    var msaa_image_ci = vk.ImageCreateInfo{
        .image_type = .@"2d",
        .format = image_fmt.format,
        .extent = .{ .width = sdl_win_bounds.w, .height = sdl_win_bounds.h, .depth = 1 },
        .mip_levels = 1,
        .samples = .{ .@"4_bit" = true },
        .tiling = .optimal,
        .usage = .{ .color_attachment_bit = true, .transient_attachment_bit = true },
        .initial_layout = .undefined,
        .array_layers = 1,
        .sharing_mode = .exclusive,
    };

    const alloc_ci = vma.AllocationCreateInfo{
        .flags = vma.ALLOCATION_CREATE_DEDICATED_MEMORY_BIT,
        .usage = vma.MEMORY_USAGE_GPU_LAZILY_ALLOCATED,
    };

    var depth_image = try vma.createImage(vma_allocator, &depth_image_ci, &alloc_ci);
    defer vma.destroyImage(vma_allocator, depth_image.image, depth_image.allocation);

    var msaa_image = try vma.createImage(vma_allocator, &msaa_image_ci, &alloc_ci);
    defer vma.destroyImage(vma_allocator, msaa_image.image, msaa_image.allocation);

    var depth_view_ci = vk.ImageViewCreateInfo{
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
    var depth_image_view = try device_dispatch.createImageView(device, &depth_view_ci, null);

    var msaa_view_ci = vk.ImageViewCreateInfo{
        .image = msaa_image.image,
        .view_type = .@"2d",
        .format = image_fmt.format,
        .components = util.component_identity,
        .subresource_range = .{
            .aspect_mask = .{ .color_bit = true },
            .base_array_layer = 0,
            .base_mip_level = 0,
            .layer_count = 1,
            .level_count = 1,
        },
    };
    var msaa_image_view = try device_dispatch.createImageView(device, &msaa_view_ci, null);

    const spot = try tinyobj.loadObjAlloc("assets/spot_smooth.obj");
    defer tinyobj.attrib_free(@constCast(&spot.attrib));
    defer tinyobj.shapes_free(spot.shapes);
    defer if (spot.materials) |mats| tinyobj.materials_free(mats);

    const face_offset = spot.shapes[0].face_offset;
    const face_len = spot.shapes[0].length;
    const faces = spot.attrib.faces[face_offset .. face_offset + face_len * 3];

    var vertices = try std.ArrayList(Vertex).initCapacity(allocator, faces.len);
    var indices = try std.ArrayList(u16).initCapacity(allocator, faces.len);

    for (faces) |face| {
        const vi: usize = @intCast(face.v_idx);

        const pos = Vec3.new(spot.attrib.vertices[vi * 3], -spot.attrib.vertices[vi * 3 + 1], spot.attrib.vertices[vi * 3 + 2]);

        const normal = if (face.vn_idx >= 0) blk: {
            const ni: usize = if (face.vn_idx >= 0) @intCast(face.vn_idx) else 0;
            break :blk Vec3.new(spot.attrib.normals[ni * 3], -spot.attrib.normals[ni * 3 + 1], spot.attrib.normals[ni * 3 + 2]);
        } else Vec3.new(0, 0, 0);

        const uv = if (face.vt_idx >= 0) blk: {
            const ti: usize = if (face.vt_idx >= 0) @intCast(face.vt_idx) else 0;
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
        "assets/spot_mip.ktx",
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
    // this is either success or timeout and we passed timeout as u64 max so we just throw the result away.
    _ = try device_dispatch.waitForFences(device, 1, @ptrCast(&fence_one_time), .true, std.math.maxInt(u64));

    const sampler_ci = vk.SamplerCreateInfo{
        .mag_filter = .linear,
        .min_filter = .linear,
        .mipmap_mode = .linear,
        .anisotropy_enable = .true,
        .max_anisotropy = 8.0,
        .max_lod = vk.LOD_CLAMP_NONE,
        .address_mode_u = .repeat,
        .address_mode_v = .repeat,
        .address_mode_w = .repeat,
        .border_color = .float_transparent_black,
        .compare_enable = .false,
        .compare_op = .never,
        .min_lod = 0.0,
        .mip_lod_bias = 0.0,
        .unnormalized_coordinates = .false,
    };
    texture.sampler = try device_dispatch.createSampler(device, &sampler_ci, null);
    const texture_descriptor = vk.DescriptorImageInfo{
        .sampler = texture.sampler,
        .image_view = texture.view,
        .image_layout = .read_only_optimal,
    };

    const desc_variable_flag = vk.DescriptorBindingFlags{ .variable_descriptor_count_bit = true };
    const desc_binding_flags = vk.DescriptorSetLayoutBindingFlagsCreateInfo{
        .binding_count = 1,
        .p_binding_flags = @ptrCast(&desc_variable_flag),
    };
    const desc_layout_binding_tex = vk.DescriptorSetLayoutBinding{
        .descriptor_type = .combined_image_sampler,
        .descriptor_count = 1,
        .binding = 0,
        .stage_flags = .{ .fragment_bit = true },
    };
    const desc_layout_tex_ci = vk.DescriptorSetLayoutCreateInfo{
        .p_next = &desc_binding_flags,
        .binding_count = 1,
        .p_bindings = @ptrCast(&desc_layout_binding_tex),
    };
    const desc_set_layout_tex = try device_dispatch.createDescriptorSetLayout(
        device,
        &desc_layout_tex_ci,
        null,
    );

    const pool_size = vk.DescriptorPoolSize{ .descriptor_count = 1, .type = .combined_image_sampler };
    const desc_pool_ci = vk.DescriptorPoolCreateInfo{
        .max_sets = 1,
        .pool_size_count = 1,
        .p_pool_sizes = @ptrCast(&pool_size),
    };
    const descriptor_pool = try device_dispatch.createDescriptorPool(
        device,
        &desc_pool_ci,
        null,
    );

    const variable_desc_count: u32 = 1;
    const variable_desc_count_ai = vk.DescriptorSetVariableDescriptorCountAllocateInfo{
        .descriptor_set_count = 1,
        .p_descriptor_counts = @ptrCast(&variable_desc_count),
    };
    const tex_descs_set_alloc = vk.DescriptorSetAllocateInfo{
        .p_next = &variable_desc_count_ai,
        .descriptor_pool = descriptor_pool,
        .descriptor_set_count = 1,
        .p_set_layouts = @ptrCast(&desc_set_layout_tex),
    };
    var descriptor_set_tex: vk.DescriptorSet = undefined;
    try device_dispatch.allocateDescriptorSets(
        device,
        &tex_descs_set_alloc,
        @ptrCast(&descriptor_set_tex),
    );

    const write_desc_set = vk.WriteDescriptorSet{
        .dst_set = descriptor_set_tex,
        .dst_binding = 0,
        .descriptor_count = 1,
        .descriptor_type = .combined_image_sampler,
        .p_image_info = @ptrCast(&texture_descriptor),
        .dst_array_element = 0,
        .p_buffer_info = undefined,
        .p_texel_buffer_view = undefined,
    };
    device_dispatch.updateDescriptorSets(
        device,
        1,
        @ptrCast(&write_desc_set),
        0,
        null,
    );

    const shader = @embedFile("shaders/phong.spv");
    const shader_module_ci = vk.ShaderModuleCreateInfo{
        .code_size = shader.len,
        .p_code = @ptrCast(@alignCast(shader.ptr)),
    };
    const shader_module = try device_dispatch.createShaderModule(device, &shader_module_ci, null);

    const push_constant_range = vk.PushConstantRange{
        .stage_flags = .{ .vertex_bit = true },
        .offset = 0,
        .size = @sizeOf(vk.DeviceAddress),
    };
    const pipeline_layout_ci = vk.PipelineLayoutCreateInfo{
        .set_layout_count = 1,
        .p_set_layouts = @ptrCast(&desc_set_layout_tex),
        .push_constant_range_count = 1,
        .p_push_constant_ranges = @ptrCast(&push_constant_range),
    };
    const pipeline_layout = try device_dispatch.createPipelineLayout(device, &pipeline_layout_ci, null);

    const vertex_binding = vk.VertexInputBindingDescription{
        .binding = 0,
        .stride = @sizeOf(Vertex),
        .input_rate = .vertex,
    };

    const vertex_attributes = [_]vk.VertexInputAttributeDescription{
        .{ .location = 0, .binding = 0, .format = .r32g32b32_sfloat, .offset = @offsetOf(Vertex, "pos") },
        .{ .location = 1, .binding = 0, .format = .r32g32b32_sfloat, .offset = @offsetOf(Vertex, "normal") },
        .{ .location = 2, .binding = 0, .format = .r32g32_sfloat, .offset = @offsetOf(Vertex, "uv") },
    };

    const vertex_input_state = vk.PipelineVertexInputStateCreateInfo{
        .vertex_binding_description_count = 1,
        .p_vertex_binding_descriptions = @ptrCast(&vertex_binding),
        .vertex_attribute_description_count = 3,
        .p_vertex_attribute_descriptions = &vertex_attributes,
    };

    const input_assembly_state = vk.PipelineInputAssemblyStateCreateInfo{
        .topology = .triangle_list,
        .primitive_restart_enable = .false,
    };

    const shader_stages = [_]vk.PipelineShaderStageCreateInfo{
        .{
            .stage = .{ .vertex_bit = true },
            .module = shader_module,
            .p_name = "main",
        },
        .{
            .stage = .{ .fragment_bit = true },
            .module = shader_module,
            .p_name = "main",
        },
    };

    const viewport_state = vk.PipelineViewportStateCreateInfo{
        .viewport_count = 1,
        .scissor_count = 1,
    };
    const dynamic_states = [_]vk.DynamicState{ .viewport, .scissor };
    const dynamic_state = vk.PipelineDynamicStateCreateInfo{
        .dynamic_state_count = 2,
        .p_dynamic_states = &dynamic_states,
    };

    const depth_stencil_state = vk.PipelineDepthStencilStateCreateInfo{
        .depth_test_enable = .true,
        .depth_write_enable = .true,
        .depth_compare_op = .less_or_equal,
        .back = .{
            .compare_mask = 0,
            .compare_op = .never,
            .depth_fail_op = .keep,
            .fail_op = .keep,
            .pass_op = .keep,
            .reference = 0,
            .write_mask = 0,
        },
        .depth_bounds_test_enable = .false,
        .front = .{
            .compare_mask = 0,
            .compare_op = .never,
            .depth_fail_op = .keep,
            .fail_op = .keep,
            .pass_op = .keep,
            .reference = 0,
            .write_mask = 0,
        },
        .max_depth_bounds = 0,
        .min_depth_bounds = 0,
        .stencil_test_enable = .false,
    };

    const rendering_ci = vk.PipelineRenderingCreateInfo{
        .color_attachment_count = 1,
        .p_color_attachment_formats = @ptrCast(&image_fmt.format),
        .depth_attachment_format = depth_format,
        .stencil_attachment_format = .undefined,
        .view_mask = 0,
    };

    const blend_attachment = vk.PipelineColorBlendAttachmentState{
        .alpha_blend_op = .add,
        .blend_enable = .false,
        .color_blend_op = .add,
        .dst_alpha_blend_factor = .zero,
        .color_write_mask = .{
            .r_bit = true,
            .g_bit = true,
            .b_bit = true,
            .a_bit = true,
        },
        .dst_color_blend_factor = .zero,
        .src_alpha_blend_factor = .zero,
        .src_color_blend_factor = .zero,
    };
    const color_blend_state = vk.PipelineColorBlendStateCreateInfo{
        .attachment_count = 1,
        .p_attachments = @ptrCast(&blend_attachment),
        .blend_constants = [4]f32{ 0, 0, 0, 0 },
        .logic_op = .clear,
        .logic_op_enable = .false,
    };
    const rasterization_state = vk.PipelineRasterizationStateCreateInfo{
        .line_width = 1.0,
        .depth_bias_clamp = 0,
        .depth_bias_constant_factor = 0,
        .depth_bias_enable = .false,
        .depth_bias_slope_factor = 0,
        .depth_clamp_enable = .false,
        .front_face = .counter_clockwise,
        .polygon_mode = .fill,
        .rasterizer_discard_enable = .false,
    };
    const multisample_state = vk.PipelineMultisampleStateCreateInfo{
        .rasterization_samples = .{ .@"4_bit" = true },
        .alpha_to_coverage_enable = .false,
        .alpha_to_one_enable = .false,
        .min_sample_shading = 0,
        .sample_shading_enable = .false,
    };
    const pipeline_ci = vk.GraphicsPipelineCreateInfo{
        .p_next = &rendering_ci,
        .stage_count = 2,
        .p_stages = &shader_stages,
        .p_vertex_input_state = &vertex_input_state,
        .p_input_assembly_state = &input_assembly_state,
        .p_viewport_state = &viewport_state,
        .p_rasterization_state = &rasterization_state,
        .p_multisample_state = &multisample_state,
        .p_depth_stencil_state = &depth_stencil_state,
        .p_color_blend_state = &color_blend_state,
        .p_dynamic_state = &dynamic_state,
        .layout = pipeline_layout,
        .base_pipeline_index = 0,
        .subpass = 0,
    };
    var pipeline: vk.Pipeline = .null_handle;
    _ = try device_dispatch.createGraphicsPipelines(device, .null_handle, 1, @ptrCast(&pipeline_ci), null, @ptrCast(&pipeline));

    const last_time = sdl.getTicks();
    var quit = false;
    var frame_index: u32 = 0;

    var cam_pos = Vec3.new(0, 0, -6);
    var object_rotation = za.Vec3.zero();
    var update_swapchain = false;

    while (!quit) {
        // wait for fences
        _ = try device_dispatch.waitForFences(
            device,
            1,
            @ptrCast(&fences[frame_index]),
            .true,
            std.math.maxInt(u64),
        );
        try device_dispatch.resetFences(device, 1, @ptrCast(&fences[frame_index]));
        // acquire next image
        const image_index = try device_dispatch.acquireNextImageKHR(device, swapchain, std.math.maxInt(u64), present_semaphores[frame_index], .null_handle);

        // update shader data
        var shader_data = ShaderData{
            .projection = za.perspective(45.0, @as(f32, @floatFromInt(sdl_win_bounds.w)) / @as(f32, @floatFromInt(sdl_win_bounds.h)), 0.1, 32.0),
            .view = za.Mat4.identity().translate(cam_pos),
        };

        const instance_pos = za.Vec3.new(0.0, 0.0, 0.0);
        shader_data.model[0] = za.Mat4.identity().translate(instance_pos).mul(za.Quat.fromEulerAngles(object_rotation).toMat4());
        @memcpy(@as([*]u8, @ptrCast(@alignCast(shader_data_buffers[frame_index].allocation_info.pMappedData))), std.mem.asBytes(&shader_data));

        // record cmd buffer
        const cb = command_buffers[frame_index];
        try device_dispatch.resetCommandBuffer(cb, .{});

        const cb_bi = vk.CommandBufferBeginInfo{
            .flags = .{ .one_time_submit_bit = true },
        };
        try device_dispatch.beginCommandBuffer(cb, &cb_bi);

        const output_barriers: [3]vk.ImageMemoryBarrier2 = .{
            vk.ImageMemoryBarrier2{
                .src_stage_mask = .{ .color_attachment_output_bit = true },
                .src_access_mask = .{ .color_attachment_write_bit = true },
                .dst_stage_mask = .{ .color_attachment_output_bit = true },
                .dst_access_mask = .{ .color_attachment_write_bit = true },
                .old_layout = .undefined,
                .new_layout = .color_attachment_optimal,
                .image = msaa_image.image,
                .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
                .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
                .subresource_range = .{
                    .aspect_mask = .{ .color_bit = true },
                    .level_count = 1,
                    .layer_count = 1,
                    .base_mip_level = 0,
                    .base_array_layer = 0,
                },
            },
            vk.ImageMemoryBarrier2{
                .src_stage_mask = .{ .color_attachment_output_bit = true },
                .src_access_mask = .{},
                .dst_stage_mask = .{ .color_attachment_output_bit = true },
                .dst_access_mask = .{ .color_attachment_read_bit = true, .color_attachment_write_bit = true },
                .old_layout = .undefined,
                .new_layout = .attachment_optimal,
                .image = swapchain_images[image_index.image_index],
                .dst_queue_family_index = 0,
                .src_queue_family_index = 0,
                .subresource_range = .{
                    .aspect_mask = .{ .color_bit = true },
                    .level_count = 1,
                    .layer_count = 1,
                    .base_array_layer = 0,
                    .base_mip_level = 0,
                },
            },
            vk.ImageMemoryBarrier2{
                .src_stage_mask = .{ .early_fragment_tests_bit = true, .late_fragment_tests_bit = true },
                .src_access_mask = .{ .depth_stencil_attachment_write_bit = true },
                .dst_stage_mask = .{ .early_fragment_tests_bit = true, .late_fragment_tests_bit = true },
                .dst_access_mask = .{ .depth_stencil_attachment_write_bit = true },
                .old_layout = .undefined,
                .new_layout = .attachment_optimal,
                .image = depth_image.image,
                .dst_queue_family_index = 0,
                .src_queue_family_index = 0,
                .subresource_range = .{
                    .aspect_mask = .{ .depth_bit = true, .stencil_bit = true },
                    .level_count = 1,
                    .layer_count = 1,
                    .base_array_layer = 0,
                    .base_mip_level = 0,
                },
            },
        };
        const barrier_dependency_info = vk.DependencyInfo{
            .image_memory_barrier_count = output_barriers.len,
            .p_image_memory_barriers = @ptrCast(&output_barriers),
        };
        device_dispatch.cmdPipelineBarrier2(cb, &barrier_dependency_info);

        const color_attachment_info = vk.RenderingAttachmentInfo{
            .image_view = msaa_image_view,
            .image_layout = .color_attachment_optimal,
            .load_op = .clear,
            .store_op = .store,
            .resolve_image_layout = .color_attachment_optimal,
            .resolve_image_view = swapchain_image_views[image_index.image_index],
            .resolve_mode = .{ .average_bit = true },
            .clear_value = .{
                .color = .{
                    .float_32 = .{ 0.5, 0.5, 0.5, 1.0 },
                },
            },
        };
        const depth_attachment_info = vk.RenderingAttachmentInfo{
            .image_view = depth_image_view,
            .image_layout = .attachment_optimal,
            .load_op = .clear,
            .store_op = .dont_care,
            .resolve_image_layout = .color_attachment_optimal,
            .resolve_mode = .{},
            .clear_value = .{
                .depth_stencil = .{ .depth = 1, .stencil = 0 },
            },
        };

        const window_rect = try sdl.getWindowSize(window);

        const rendering_info = vk.RenderingInfo{
            .render_area = .{
                .extent = .{ .width = window_rect.w, .height = window_rect.h },
                .offset = .{ .x = 0, .y = 0 },
            },
            .layer_count = 1,
            .color_attachment_count = 1,
            .p_color_attachments = @ptrCast(&color_attachment_info),
            .p_depth_attachment = &depth_attachment_info,
            .view_mask = 0,
        };
        device_dispatch.cmdBeginRendering(cb, &rendering_info);

        const vp = vk.Viewport{
            .width = @floatFromInt(window_rect.w),
            .height = @floatFromInt(window_rect.h),
            .min_depth = 0,
            .max_depth = 1,
            .x = 0,
            .y = 0,
        };
        device_dispatch.cmdSetViewport(cb, 0, 1, @ptrCast(&vp));
        const scissor = vk.Rect2D{
            .extent = .{ .width = window_rect.w, .height = window_rect.h },
            .offset = .{ .x = 0, .y = 0 },
        };
        device_dispatch.cmdSetScissor(cb, 0, 1, @ptrCast(&scissor));

        device_dispatch.cmdBindPipeline(cb, .graphics, pipeline);
        const v_offset: vk.DeviceSize = 0;
        device_dispatch.cmdBindDescriptorSets(cb, .graphics, pipeline_layout, 0, 1, @ptrCast(&descriptor_set_tex), 0, null);
        device_dispatch.cmdBindVertexBuffers(cb, 0, 1, @ptrCast(&v_buffer.buffer), @ptrCast(&v_offset));
        device_dispatch.cmdBindIndexBuffer(cb, v_buffer.buffer, v_buf_size, .uint16);

        device_dispatch.cmdPushConstants(
            cb,
            pipeline_layout,
            .{ .vertex_bit = true },
            0,
            @sizeOf(vk.DeviceAddress),
            &shader_data_buffers[frame_index].device_address,
        );

        device_dispatch.cmdDrawIndexed(cb, @intCast(indices.items.len), 1, 0, 0, 0);
        device_dispatch.cmdEndRendering(cb);

        const barrier_present = vk.ImageMemoryBarrier2{
            .src_stage_mask = .{ .color_attachment_output_bit = true },
            .src_access_mask = .{ .color_attachment_write_bit = true },
            .dst_stage_mask = .{ .color_attachment_output_bit = true },
            .dst_access_mask = .{},
            .old_layout = .attachment_optimal,
            .new_layout = .present_src_khr,
            .image = swapchain_images[image_index.image_index],
            .dst_queue_family_index = 0,
            .src_queue_family_index = 0,
            .subresource_range = .{
                .aspect_mask = .{ .color_bit = true },
                .layer_count = 1,
                .level_count = 1,
                .base_array_layer = 0,
                .base_mip_level = 0,
            },
        };
        const barrier_present_dependency_info = vk.DependencyInfo{
            .image_memory_barrier_count = 1,
            .p_image_memory_barriers = @ptrCast(&barrier_present),
        };
        device_dispatch.cmdPipelineBarrier2(cb, &barrier_present_dependency_info);
        try device_dispatch.endCommandBuffer(cb);

        const wait_stages: vk.PipelineStageFlags = .{ .color_attachment_output_bit = true };
        const submit_info = vk.SubmitInfo{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = @ptrCast(&present_semaphores[frame_index]),
            .p_wait_dst_stage_mask = @ptrCast(&wait_stages),
            .command_buffer_count = 1,
            .p_command_buffers = @ptrCast(&cb),
            .signal_semaphore_count = 1,
            .p_signal_semaphores = @ptrCast(&render_semaphores[image_index.image_index]),
        };
        try device_dispatch.queueSubmit(queue, 1, @ptrCast(&submit_info), fences[frame_index]);

        frame_index = (frame_index + 1) % max_frames_in_flight;

        const present_info = vk.PresentInfoKHR{
            .wait_semaphore_count = 1,
            .p_wait_semaphores = @ptrCast(&render_semaphores[image_index.image_index]),
            .swapchain_count = 1,
            .p_swapchains = @ptrCast(&swapchain),
            .p_image_indices = @ptrCast(&image_index.image_index),
        };
        const queue_present_result = try device_dispatch.queuePresentKHR(queue, &present_info);
        if (queue_present_result == .suboptimal_khr) {
            std.log.err("queue present err: {}", .{queue_present_result});
        }

        //sdl event loop
        const elapsed_time = (@as(f32, @floatFromInt(sdl.getTicks())) - (@as(f32, @floatFromInt(last_time)))) / 1000.0;
        var event: sdl.Event = undefined;
        while (sdl.pollEvent(&event)) {
            if (event.type == sdl.EVENT_QUIT) {
                quit = true;
                break;
            }

            if (event.type == sdl.EVENT_MOUSE_MOTION) {
                if (event.button.button == sdl.BUTTON_LEFT) {
                    object_rotation.xMut().* -= event.motion.yrel * elapsed_time * 0.25;
                    object_rotation.yMut().* += event.motion.xrel * elapsed_time * 0.25;
                }
            }

            if (event.type == sdl.EVENT_MOUSE_WHEEL) {
                cam_pos.zMut().* += event.wheel.y * elapsed_time * 0.2;
            }

            if (event.type == sdl.EVENT_WINDOW_RESIZED) {
                update_swapchain = true;
            }

            if (update_swapchain) {
                const resized = try sdl.getWindowSize(window);
                update_swapchain = false;
                try device_dispatch.deviceWaitIdle(device);
                surface_caps = try instance_dispatch.getPhysicalDeviceSurfaceCapabilitiesKHR(
                    devices[device_index],
                    surface,
                );
                swapchain_ci.old_swapchain = swapchain;
                swapchain_ci.image_extent = .{ .width = resized.w, .height = resized.h };
                swapchain = try device_dispatch.createSwapchainKHR(device, &swapchain_ci, null);
                for (swapchain_image_views) |*view| {
                    device_dispatch.destroyImageView(device, view.*, null);
                }
                swapchain_images = try device_dispatch.getSwapchainImagesAllocKHR(device, swapchain, allocator);
                for (swapchain_images, 0..) |image, i| {
                    const view_ci = vk.ImageViewCreateInfo{
                        .image = image,
                        .view_type = .@"2d",
                        .format = image_fmt.format,
                        .components = util.component_identity,
                        .subresource_range = .{
                            .aspect_mask = .{ .color_bit = true },
                            .layer_count = 1,
                            .level_count = 1,
                            .base_array_layer = 0,
                            .base_mip_level = 0,
                        },
                    };
                    swapchain_image_views[i] = try device_dispatch.createImageView(device, &view_ci, null);
                }
                device_dispatch.destroySwapchainKHR(device, swapchain_ci.old_swapchain, null);

                vma.destroyImage(vma_allocator, depth_image.image, depth_image.allocation);
                vma.destroyImage(vma_allocator, msaa_image.image, msaa_image.allocation);

                device_dispatch.destroyImageView(device, depth_image_view, null);
                device_dispatch.destroyImageView(device, msaa_image_view, null);

                depth_image_ci.extent = .{ .width = resized.w, .height = resized.h, .depth = 1 };
                msaa_image_ci.extent = .{ .width = resized.w, .height = resized.h, .depth = 1 };

                const resized_alloc_ci = vma.AllocationCreateInfo{
                    .flags = vma.ALLOCATION_CREATE_DEDICATED_MEMORY_BIT,
                    .usage = vma.MEMORY_USAGE_GPU_LAZILY_ALLOCATED,
                };

                depth_image = try vma.createImage(vma_allocator, &depth_image_ci, &resized_alloc_ci);
                msaa_image = try vma.createImage(vma_allocator, &msaa_image_ci, &resized_alloc_ci);

                depth_view_ci.image = depth_image.image;
                msaa_view_ci.image = msaa_image.image;

                depth_image_view = try device_dispatch.createImageView(device, &depth_view_ci, null);
                msaa_image_view = try device_dispatch.createImageView(device, &msaa_view_ci, null);
            }
        }
    }

    // quit
    try device_dispatch.deviceWaitIdle(device);
}
