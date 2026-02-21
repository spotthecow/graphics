const std = @import("std");
const graphics = @import("graphics");
const c = @cImport({
    @cInclude("SDL3/SDL.h");
    @cInclude("SDL3/SDL_vulkan.h");
});
const stb = @cImport({
    @cDefine("STB_IMAGE_IMPLEMENTATION", {});
    @cInclude("stb_image.h");
});
const tobj = @cImport({
    @cDefine("TINYOBJ_LOADER_C_IMPLEMENTATION", {});
    @cInclude("tinyobj_loader_c.h");
});

pub fn main() !void {}
