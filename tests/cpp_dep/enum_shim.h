// enum_shim.h - Phase 4 isolated C ABI shim: GPU/COM-style enumeration.
//
// Real graphics/COM APIs (IDXGIFactory::EnumAdapters, vkEnumeratePhysicalDevices,
// vkEnumerateDeviceExtensionProperties, ID3D12 adapter/output enumeration) use a
// two-call pattern: first query the number of items, then fill a caller-provided
// array. Heavy SDK types and headers stay ONLY in enum_shim.c / a future real
// wrapper; Shrike imports this tiny SDK-free C ABI and never reparses the SDK.
#ifndef ENUM_SHIM_H
#define ENUM_SHIM_H

// Number of enumerable adapters/devices.
int enum_adapter_count(void);

// Fill up to `cap` adapter ids into caller-provided out[]. Returns the number
// written (<= cap). Mirrors count-then-fill Enumerate*/Enum* ABI with plain ints.
int enum_adapter_fill(int *out, int cap);

#endif
