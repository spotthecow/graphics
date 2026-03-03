const za = @import("zalgebra");
const c = @import("c.zig");
const vk = @import("vulkan");

const vma = c.vma;

const Vec2 = za.Vec2;
const Vec3 = za.Vec3;
const Vec4 = za.Vec4;
const Mat4 = za.Mat4;

pub const Vertex = extern struct {
    pos: Vec3,
    normal: Vec3,
    uv: Vec2,
};

pub const ShaderData = extern struct {
    projection: Mat4 = Mat4.zero(),
    view: Mat4 = Mat4.zero(),
    model: [3]Mat4 = .{ Mat4.zero(), Mat4.zero(), Mat4.zero() },
    light_pos: Vec4 = Vec4.new(0.0, -10.0, 10.0, 0.0),
    selected: u32 = 1,
};

pub const ShaderDataBuffer = struct {
    allocation: vma.Allocation,
    allocation_info: vma.AllocationInfo,
    buffer: vk.Buffer,
    device_address: vk.DeviceAddress,
};

pub const Texture = struct {
    allocation: vma.Allocation,
    image: vk.Image,
    view: vk.ImageView = .null_handle,
    sampler: vk.Sampler = .null_handle,
};

pub const component_identity = vk.ComponentMapping{
    .r = .identity,
    .b = .identity,
    .g = .identity,
    .a = .identity,
};
