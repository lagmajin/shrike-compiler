// gpu_shim.h - Phase 4 isolated C ABI shim template (COM/GPU-lite lifecycle).
//
// Heavy real SDK headers (d3d12.h / vulkan.h / COM interfaces / Qt / OpenCV)
// are included ONLY in the matching .c/.cpp behind this boundary. Shrike
// imports this tiny stable C interface, never the full SDK headers, so heavy
// C++ parsing stays cached on the shim side and is not re-parsed by every
// Shrike module. Opaque handle + flat functions (Vulkan C API / COM-lite
// style): factory writes the handle to an out pointer, methods take an
// explicit self, Release frees. HRESULT-style int: 0 = S_OK, negative = err.
#ifndef GPU_SHIM_H
#define GPU_SHIM_H

typedef struct GpuDevice_T *GpuDevice;

// Create a device of `kind`; writes opaque handle to *out. 0 ok, negative err.
int gpu_create_device(int kind, GpuDevice *out);

// Method-like call through explicit self (the flat-C equivalent of an
// interface method). Returns a deterministic compute result.
int gpu_device_compute(GpuDevice self, int n);

// COM-style Release: decrements refs, frees at zero. Returns remaining refs.
int gpu_device_release(GpuDevice self);

#endif
