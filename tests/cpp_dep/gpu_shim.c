// gpu_shim.c - implementation of the isolated Phase 4 C ABI shim.
// Self-contained (mirrors handles.c): the heavy real SDK would be included
// here and wrapped behind these functions; this template keeps the SDK out of
// the Shrike-imported header entirely.
#include <stdlib.h>

struct GpuDevice_T {
  int kind;
  int refs;
  int calls;
};
typedef struct GpuDevice_T *GpuDevice;

int gpu_create_device(int kind, GpuDevice *out) {
  if (!out) return -1;                 // E_POINTER-ish
  struct GpuDevice_T *d =
      (struct GpuDevice_T *)malloc(sizeof(struct GpuDevice_T));
  if (!d) {
    *out = 0;
    return -2;                         // E_OUTOFMEMORY-ish
  }
  d->kind = kind;
  d->refs = 1;                         // COM starts with one reference
  d->calls = 0;
  *out = d;
  return 0;                            // S_OK
}

int gpu_device_compute(GpuDevice self, int n) {
  if (!self) return -1;
  self->calls++;
  return self->kind * 100 + n + self->calls;
}

int gpu_device_release(GpuDevice self) {
  if (!self) return 0;
  self->refs--;
  if (self->refs <= 0) {
    free(self);
    return 0;
  }
  return self->refs;
}
