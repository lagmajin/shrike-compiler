// enum_shim.c - implementation of the isolated enumeration ABI shim.
// Self-contained like handles.c / gpu_shim.c: the Shrike-facing header
// (enum_shim.h) is intentionally not included to avoid quoted-include path
// variables; the flat prototypes below must match it. No SDK/stdlib dependency.
// A real adapter enumeration (DXGI/Vulkan/D3D12) would be wrapped behind these
// same two functions, with the heavy SDK include kept in this translation unit.

#define ENUM_ADAPTER_N 3

int enum_adapter_count(void) {
  return ENUM_ADAPTER_N;
}

int enum_adapter_fill(int *out, int cap) {
  int i;
  int n = ENUM_ADAPTER_N;
  if (!out || cap <= 0) return 0;
  if (n > cap) n = cap;
  // Deterministic stand-in for adapter LUIDs / ids an Enumerate* call returns.
  for (i = 0; i < n; i++) {
    out[i] = 100 + i;
  }
  return n;
}
