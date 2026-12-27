// sys_com.c - isolated implementation of the real COM-init shim.
// Self-contained like gpu_shim.c / handles.c: the Shrike-facing header
// (sys_com.h) is intentionally NOT included here to avoid quoted-include path
// variables; the flat signatures below must match it. The heavy Windows/COM SDK
// header is included only in this boundary translation unit, and the resulting
// obj links against ole32 (CoInitializeEx / CoUninitialize). This is the slot
// where a real d3d12/dxgi/Vulkan/COM wrapper would isolate its SDK include.
#include <objbase.h>

int sys_com_init(void) {
  HRESULT hr = CoInitializeEx(0, COINIT_MULTITHREADED);
  // S_OK (0) = initialized this call; S_FALSE (1) = already initialized on
  // this thread; both leave COM usable. Normalize both to 0 for the ABI.
  if (hr == S_OK || hr == S_FALSE) return 0;
  return (int)hr; // negative HRESULT on failure
}

int sys_com_shutdown(void) {
  CoUninitialize();
  return 0;
}
