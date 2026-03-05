const std = @import("std");
const vk = @import("vulkan");

const c = @cImport({
    @cInclude("dcimgui.h");
    @cInclude("SDL3/SDL.h");
    @cInclude("SDL3/SDL_vulkan.h");
    @cInclude("vk_mem_alloc.h");
    @cInclude("stb_image.h");
    @cInclude("tinyobj_loader_c.h");
    @cInclude("ktx.h");
    @cInclude("ktxvulkan.h");
});

//
// SDL types
//

pub const sdl = struct {
    pub const Window = c.SDL_Window;
    pub const Event = c.SDL_Event;
    pub const Bool = c.SDL_bool;

    pub const createWindow = c.SDL_CreateWindow;
    pub const destroyWindow = c.SDL_DestroyWindow;
    pub const getError = c.SDL_GetError;
    pub const init = c.SDL_Init;
    pub const pollEvent = c.SDL_PollEvent;
    pub const quit = c.SDL_Quit;
    pub const setWindowTitle = c.SDL_SetWindowTitle;
    pub const showWindow = c.SDL_ShowWindow;
    pub const vulkan_GetInstanceExtensions = c.SDL_Vulkan_GetInstanceExtensions;
    pub const vulkan_GetVkGetInstanceProcAddr = c.SDL_Vulkan_GetVkGetInstanceProcAddr;
    pub const vulkan_GetPresentationSupport = c.SDL_Vulkan_GetPresentationSupport;
    pub const vulkan_LoadLibrary = c.SDL_Vulkan_LoadLibrary;
    pub const getTicks = c.SDL_GetTicks;
    pub const setWindowFullscreen = c.SDL_SetWindowFullscreen;

    pub fn getWindowSize(window: *Window) !struct { w: u32, h: u32 } {
        var w_out: c_int = 0;
        var h_out: c_int = 0;
        const success = c.SDL_GetWindowSize(window, &w_out, &h_out);
        if (success) {
            return .{ .w = @intCast(w_out), .h = @intCast(h_out) };
        } else {
            return error.SdlError;
        }
    }

    pub fn vulkan_CreateSurface(window: *Window, instance: vk.Instance, allocator: ?*const c.struct_VkAllocationCallbacks) !vk.SurfaceKHR {
        var out_surface: c.VkSurfaceKHR = undefined;
        const result: bool = c.SDL_Vulkan_CreateSurface(
            window,
            @ptrFromInt(@intFromEnum(instance)),
            allocator,
            &out_surface,
        );

        return if (result) @enumFromInt(@intFromPtr(out_surface.?)) else error.SdlCreateError;
    }

    pub const EVENT_KEY_DOWN = c.SDL_EVENT_KEY_DOWN;
    pub const EVENT_KEY_UP = c.SDL_EVENT_KEY_UP;
    pub const EVENT_QUIT = c.SDL_EVENT_QUIT;
    pub const EVENT_MOUSE_MOTION = c.SDL_EVENT_MOUSE_MOTION;
    pub const EVENT_MOUSE_WHEEL = c.SDL_EVENT_MOUSE_WHEEL;
    pub const EVENT_WINDOW_MAXIMIZED = c.SDL_EVENT_WINDOW_MAXIMIZED;
    pub const EVENT_WINDOW_MINIMIZED = c.SDL_EVENT_WINDOW_MINIMIZED;
    pub const EVENT_WINDOW_RESIZED = c.SDL_EVENT_WINDOW_RESIZED;
    pub const FALSE = c.SDL_FALSE;
    pub const INIT_VIDEO = c.SDL_INIT_VIDEO;
    pub const BUTTON_LEFT = c.SDL_BUTTON_LEFT;
    pub const SCANCODE_A = c.SDL_SCANCODE_A;
    pub const SCANCODE_D = c.SDL_SCANCODE_D;
    pub const SCANCODE_E = c.SDL_SCANCODE_E;
    pub const SCANCODE_ESCAPE = c.SDL_SCANCODE_ESCAPE;
    pub const SCANCODE_M = c.SDL_SCANCODE_M;
    pub const SCANCODE_Q = c.SDL_SCANCODE_Q;
    pub const SCANCODE_S = c.SDL_SCANCODE_S;
    pub const SCANCODE_SPACE = c.SDL_SCANCODE_SPACE;
    pub const SCANCODE_W = c.SDL_SCANCODE_W;
    pub const TRUE = c.SDL_TRUE;
    pub const WINDOW_FULLSCREEN = c.SDL_WINDOW_FULLSCREEN;
    pub const WINDOW_RESIZABLE = c.SDL_WINDOW_RESIZABLE;
    pub const WINDOW_VULKAN = c.SDL_WINDOW_VULKAN;
};

//
// VMA types
//

pub const vma = struct {
    pub const Allocator = c.VmaAllocator;
    pub const Allocation = c.VmaAllocation;
    pub const AllocatorCreateInfo = c.VmaAllocatorCreateInfo;
    pub const MemoryUsage = c.VmaMemoryUsage;
    pub const AllocationCreateInfo = c.VmaAllocationCreateInfo;
    pub const AllocationInfo = c.VmaAllocationInfo;
    pub const VulkanFunctions = c.VmaVulkanFunctions;

    pub fn createAllocator(create_info: *const vma.AllocatorCreateInfo) !vma.Allocator {
        var out_allocator: vma.Allocator = undefined;
        const result: vk.Result = @enumFromInt(c.vmaCreateAllocator(create_info, &out_allocator));
        return switch (result) {
            .success => out_allocator,
            else => error.VmaCreateFailed,
        };
    }
    pub const destroyAllocator = c.vmaDestroyAllocator;
    pub const flushAllocation = c.vmaFlushAllocation;
    pub fn createImage(
        allocator: vma.Allocator,
        image_ci: *const vk.ImageCreateInfo,
        alloc_ci: *const AllocationCreateInfo,
    ) !struct { image: vk.Image, allocation: Allocation, alloc_info: AllocationInfo } {
        var out_image: c.VkImage = undefined;
        var out_allocation: Allocation = undefined;
        var out_alloc_info: AllocationInfo = undefined;

        const result: vk.Result = @enumFromInt(c.vmaCreateImage(
            allocator,
            @ptrCast(image_ci),
            alloc_ci,
            &out_image,
            &out_allocation,
            &out_alloc_info,
        ));

        return switch (result) {
            .success => .{
                .image = @enumFromInt(@intFromPtr(out_image)),
                .allocation = out_allocation,
                .alloc_info = out_alloc_info,
            },
            else => error.VmaAllocationError,
        };
    }

    pub fn destroyImage(allocator: Allocator, image: vk.Image, allocation: Allocation) void {
        c.vmaDestroyImage(allocator, @ptrFromInt(@intFromEnum(image)), allocation);
    }

    pub fn createBuffer(
        allocator: Allocator,
        buffer_ci: vk.BufferCreateInfo,
        alloc_ci: AllocationCreateInfo,
    ) !struct { buffer: vk.Buffer, allocation: Allocation, allocation_info: AllocationInfo } {
        var buffer_out: c.VkBuffer = undefined;
        var allocation_out: Allocation = undefined;
        var allocation_info_out: AllocationInfo = undefined;

        const result: vk.Result = @enumFromInt(c.vmaCreateBuffer(
            allocator,
            @ptrCast(&buffer_ci),
            &alloc_ci,
            &buffer_out,
            &allocation_out,
            &allocation_info_out,
        ));

        return switch (result) {
            .success => .{
                .buffer = @enumFromInt(@intFromPtr(buffer_out)),
                .allocation = allocation_out,
                .allocation_info = allocation_info_out,
            },
            else => error.VmaBufferCreateError,
        };
    }

    pub fn destroyBuffer(allocator: Allocator, buffer: vk.Buffer, allocation: Allocation) void {
        c.vmaDestroyBuffer(allocator, @ptrFromInt(@intFromEnum(buffer)), allocation);
    }

    pub fn mapMemory(allocator: Allocator, allocation: Allocation) !*anyopaque {
        var data: ?*anyopaque = undefined;
        const result: vk.Result = @enumFromInt(c.vmaMapMemory(allocator, allocation, &data));

        return switch (result) {
            .success => data.?,
            else => error.VmaMemoryMapError,
        };
    }

    //pub extern fn vmaMapMemory(allocator: VmaAllocator, allocation: VmaAllocation, ppData: [*c]?*anyopaque) VkResult;

    pub const unmapMemory = c.vmaUnmapMemory;

    pub const MEMORY_USAGE_CPU_TO_GPU = c.VMA_MEMORY_USAGE_CPU_TO_GPU;
    pub const MEMORY_USAGE_CPU_ONLY = c.VMA_MEMORY_USAGE_CPU_ONLY;
    pub const MEMORY_USAGE_GPU_ONLY = c.VMA_MEMORY_USAGE_GPU_ONLY;
    pub const ALLOCATION_CREATE_DEDICATED_MEMORY_BIT = c.VMA_ALLOCATION_CREATE_DEDICATED_MEMORY_BIT;
    pub const MEMORY_USAGE_AUTO = c.VMA_MEMORY_USAGE_AUTO;
    pub const ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT = c.VMA_ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT;
    pub const ALLOCATION_CREATE_HOST_ACCESS_ALLOW_TRANSFER_INSTEAD_BIT = c.VMA_ALLOCATION_CREATE_HOST_ACCESS_ALLOW_TRANSFER_INSTEAD_BIT;
    pub const ALLOCATION_CREATE_MAPPED_BIT = c.VMA_ALLOCATION_CREATE_MAPPED_BIT;
    pub const ALLOCATOR_CREATE_BUFFER_DEVICE_ADDRESS_BIT = c.VMA_ALLOCATOR_CREATE_BUFFER_DEVICE_ADDRESS_BIT;
    pub const MEMORY_USAGE_GPU_LAZILY_ALLOCATED = c.VMA_MEMORY_USAGE_GPU_LAZILY_ALLOCATED;
};

//
// tinyobj types
//

pub const tinyobj = struct {
    pub const Attrib = c.tinyobj_attrib_t;
    pub const Shape = c.tinyobj_shape_t;
    pub const Material = c.tinyobj_material_t;
    pub const Face = c.tinyobj_vertex_index_t;

    pub const attrib_free = c.tinyobj_attrib_free;

    pub fn shapes_free(shapes: []Shape) void {
        c.tinyobj_shapes_free(shapes.ptr, shapes.len);
    }

    pub fn materials_free(materials: []Material) void {
        c.tinyobj_materials_free(materials.ptr, materials.len);
    }

    fn fileReader(
        ctx: ?*anyopaque,
        filename: [*c]const u8,
        is_mtl: c_int,
        obj_filename: [*c]const u8,
        buf: [*c][*c]u8,
        len: [*c]usize,
    ) callconv(.c) void {
        _ = ctx;
        _ = is_mtl;
        _ = obj_filename;

        const alloc = std.heap.c_allocator;
        const data = std.fs.cwd().readFileAlloc(
            alloc,
            std.mem.span(filename),
            std.math.maxInt(usize),
        ) catch |err| {
            std.log.err("tinyobj filereader failed to read file: {}", .{err});
            return;
        };

        buf.* = data.ptr;
        len.* = data.len;
    }

    pub fn loadObjAlloc(path: [*:0]const u8) !struct { attrib: Attrib, shapes: []Shape, materials: ?[]Material } {
        var attrib_out: Attrib = undefined;
        var shapes_out: [*c]Shape = undefined;
        var num_shapes_out: usize = 0;
        var materials_out: [*c]Material = undefined;
        var num_materials_out: usize = 0;
        const flags = c.TINYOBJ_FLAG_TRIANGULATE;

        const result = c.tinyobj_parse_obj(
            &attrib_out,
            &shapes_out,
            &num_shapes_out,
            &materials_out,
            &num_materials_out,
            path,
            fileReader,
            null,
            flags,
        );

        return switch (result) {
            c.TINYOBJ_SUCCESS => .{
                .attrib = attrib_out,
                .shapes = shapes_out[0..num_shapes_out],
                .materials = if (materials_out) |materials| materials[0..num_materials_out] else null,
            },
            else => error.TinyObjLoadFailure,
        };
    }
};

//
// ktx types
//

pub const ktx = struct {
    pub const Handle = *c.ktxTexture;
    pub const Flags = u32;

    pub const Result = enum(c_uint) {
        success = 0, // operation was successful.
        file_data_error, // the data in the file is inconsistent with the spec.
        file_ispipe, // the file is a pipe or named pipe.
        file_open_failed, // the target file could not be opened.
        file_overflow, // the operation would exceed the max file size.
        file_read_error, // an error occurred while reading from the file.
        file_seek_error, // an error occurred while seeking in the file.
        file_unexpected_eof, // file does not have enough data to satisfy request.
        file_write_error, // an error occurred while writing to the file.
        gl_error, // gl operations resulted in an error.
        invalid_operation, // the operation is not allowed in the current state.
        invalid_value, // a parameter value was not valid.
        not_found, // requested metadata key or required dynamically loaded gpu function was not found.
        out_of_memory, // not enough memory to complete the operation.
        transcode_failed, // transcoding of block compressed texture failed.
        unknown_file_format, // the file not a ktx file
        unsupported_texture_type, // the ktx file specifies an unsupported texture type.
        unsupported_feature, // feature not included in in-use library or not yet implemented.
        library_not_linked, // library dependency (open_gl or vulkan) not linked into application.
        decompress_length_error, // decompressed byte count does not match expected byte size
        decompress_checksum_error, // checksum mismatch when decompressing
        // KTX_ERROR_MAX_ENUM = KTX_DECOMPRESS_CHECKSUM_ERROR, // For safety checks.
    };

    pub const TextureCreateFlags = packed struct(Flags) {
        load_image_data_bit: bool = false,
        raw_kvdata_bit: bool = false,
        skip_kvdata_bit: bool = false,
        check_gltf_basisu_bit: bool = false,
        _padding: u28 = 0,
    };

    pub const Texture = struct {
        handle: Handle,

        pub fn getVkFormat(self: Texture) vk.Format {
            const result: vk.Format = @enumFromInt(c.ktxTexture_GetVkFormat(self.handle));
            return result;
        }

        pub fn getImageOffset(self: Texture, level: u32) !usize {
            var offset_out: usize = undefined;
            const result: Result = @enumFromInt(self.handle.vtbl.*.GetImageOffset.?(self.handle, level, 0, 0, @ptrCast(&offset_out)));
            return switch (result) {
                .success => offset_out,
                else => error.KtxError,
            };
        }

        pub fn createFromNamedFile(filename: [:0]const u8, create_flags: TextureCreateFlags) !Texture {
            var handle: Handle = undefined;
            const result: Result = @enumFromInt(
                c.ktxTexture_CreateFromNamedFile(filename, @bitCast(create_flags), @ptrCast(&handle)),
            );

            return switch (result) {
                .success => Texture{ .handle = handle },
                else => {
                    std.log.err("ktx error: {}", .{result});
                    return error.KtxError;
                },
            };
        }

        pub fn destroy(self: Texture) void {
            self.handle.vtbl.*.Destroy.?(self.handle);
        }
    };
};
