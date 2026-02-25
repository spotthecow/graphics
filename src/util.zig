const za = @import("zalgebra");
const c = @import("c.zig");
const vk = @import("vulkan");

const vma = c.vma;

const Vec2 = za.Vec2;
const Vec3 = za.Vec3;
const Vec4 = za.Vec4;
const Mat4 = za.Mat4;

pub const Vertex = struct {
    pos: Vec3,
    normal: Vec3,
    uv: Vec2,
};

pub const ShaderData = struct {
    projection: Mat4,
    view: Mat4,
    model: [3]Mat4,
    light_pos: Vec4 = Vec4{ 0.0, -10.0, 10.0, 0.0 },
    selected: u32 = 1,
};

pub const ShaderDataBuffer = struct {
    allocation: vma.Allocation,
    allocation_info: vma.AllocationInfo,
    buffer: vk.Buffer,
    device_address: vk.DeviceAddress,
};
