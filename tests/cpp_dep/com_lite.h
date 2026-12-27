// com_lite.h - Phase 4 isolated C ABI shim: COM-lite object lifecycle.
//
// Extends the gpu_shim Create/Use/Release template with the COM reference
// counting / QueryInterface shape that real COM and d3d12/dxgi objects use,
// but as a flat dependency-free C ABI. Heavy real SDK headers (objbase.h,
// d3d12.h, vulkan.h, ...) stay ONLY in com_lite.c behind this boundary;
// Shrike imports this tiny stable header and never reparses the SDK.
//
// Opaque interface pointer + flat functions (the thin-wrapper pattern):
//   factory + out handle, AddRef, QueryInterface (out interface), Release.
// HRESULT-style int: 0 = S_OK, negative = error (E_POINTER/E_NOINTERFACE/...).
#ifndef COM_LITE_H
#define COM_LITE_H

typedef struct ComLiteObject_T *ComLiteObject;

// CoCreateInstance-like factory: refs starts at 1, handle via *out. 0 ok.
int com_create(int kind, ComLiteObject *out);

// IUnknown::AddRef equivalent. Returns the new reference count.
int com_addref(ComLiteObject self);

// IUnknown::QueryInterface equivalent. For supported iids (0 = IUnknown-like,
// 1 = IDevice-like) it AddRefs the returned interface and writes it to *out.
// Unsupported iid: *out = 0 and negative E_NOINTERFACE-like code (-2).
int com_query_interface(ComLiteObject self, int iid, ComLiteObject *out);

// Flat stand-in for an interface method (explicit self, no vtable/SDK types).
int com_device_method(ComLiteObject self, int x);

// IUnknown::Release equivalent: decrements refs, frees at zero. Returns the
// remaining reference count (0 after the final release/free).
int com_release(ComLiteObject self);

#endif
