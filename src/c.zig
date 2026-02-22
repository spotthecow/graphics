const c = @cImport({
    @cInclude("dcimgui.h");
    @cInclude("SDL3/SDL.h");
    @cInclude("SDL3/SDL_vulkan.h");
    @cInclude("vk_mem_alloc.h");
    @cInclude("stb_image.h");
    @cInclude("tinyobj_loader_c.h");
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
    pub const getWindowSize = c.SDL_GetWindowSize;
    pub const init = c.SDL_Init;
    pub const pollEvent = c.SDL_PollEvent;
    pub const quit = c.SDL_Quit;
    pub const setWindowTitle = c.SDL_SetWindowTitle;
    pub const showWindow = c.SDL_ShowWindow;
    pub const vulkan_CreateSurface = c.SDL_Vulkan_CreateSurface;
    pub const vulkan_GetInstanceExtensions = c.SDL_Vulkan_GetInstanceExtensions;
    pub const vulkan_GetVkGetInstanceProcAddr = c.SDL_Vulkan_GetVkGetInstanceProcAddr;

    pub const EVENT_KEY_DOWN = c.SDL_EVENT_KEY_DOWN;
    pub const EVENT_KEY_UP = c.SDL_EVENT_KEY_UP;
    pub const EVENT_QUIT = c.SDL_EVENT_QUIT;
    pub const EVENT_WINDOW_MAXIMIZED = c.SDL_EVENT_WINDOW_MAXIMIZED;
    pub const EVENT_WINDOW_MINIMIZED = c.SDL_EVENT_WINDOW_MINIMIZED;
    pub const EVENT_WINDOW_RESIZED = c.SDL_EVENT_WINDOW_RESIZED;
    pub const FALSE = c.SDL_FALSE;
    pub const INIT_VIDEO = c.SDL_INIT_VIDEO;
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

    pub const createAllocator = c.vmaCreateAllocator;
    pub const destroyAllocator = c.vmaDestroyAllocator;
    pub const createBuffer = c.vmaCreateBuffer;
    pub const destroyBuffer = c.vmaDestroyBuffer;
    pub const createImage = c.vmaCreateImage;
    pub const destroyImage = c.vmaDestroyImage;
    pub const mapMemory = c.vmaMapMemory;
    pub const unmapMemory = c.vmaUnmapMemory;
    pub const flushAllocation = c.vmaFlushAllocation;

    pub const MEMORY_USAGE_CPU_TO_GPU = c.VMA_MEMORY_USAGE_CPU_TO_GPU;
    pub const MEMORY_USAGE_CPU_ONLY = c.VMA_MEMORY_USAGE_CPU_ONLY;
    pub const MEMORY_USAGE_GPU_ONLY = c.VMA_MEMORY_USAGE_GPU_ONLY;
};
