#include "nicemath.h"
#include "nm_bridge.h"

extern "C" {

float nm_dot3(float ax, float ay, float az, float bx, float by, float bz) {
    nm::float3 a{ax, ay, az};
    nm::float3 b{bx, by, bz};
    return nm::dot(a, b);
}

void nm_cross3(float ax, float ay, float az, float bx, float by, float bz,
               float *cx, float *cy, float *cz) {
    nm::float3 a{ax, ay, az};
    nm::float3 b{bx, by, bz};
    nm::float3 c = nm::cross(a, b);
    if (cx) *cx = c.x();
    if (cy) *cy = c.y();
    if (cz) *cz = c.z();
}

float nm_length3(float x, float y, float z) {
    nm::float3 v{x, y, z};
    return nm::length(v);
}

float nm_dot4(float ax, float ay, float az, float aw,
              float bx, float by, float bz, float bw) {
    nm::float4 a{ax, ay, az, aw};
    nm::float4 b{bx, by, bz, bw};
    return nm::dot(a, b);
}

float nm_det4_identity(void) {
    return nm::det(nm::float4x4::identity());
}

float nm_det4(const float *m) {
    nm::float4x4 M;
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            M.column[i].data[j] = m[i * 4 + j];
        }
    }
    return nm::det(M);
}

}
